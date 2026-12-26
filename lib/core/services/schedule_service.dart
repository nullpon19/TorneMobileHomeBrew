/// ScheduleService implementation over UPnP SOAP XSRS (plan 12.3).
library;

import '../diagnostics.dart';
import '../endpoints.dart';
import '../errors.dart';
import '../models/schedule.dart';
import '../parsing/xsrs.dart';
import '../transport/soap_transport.dart';
import 'interfaces.dart';
import 'paged_list.dart';

/// Extracts the event id element from a reservation's `desiredMatchingID`,
/// supporting both listed (`0x<net>,0x<ts>,0x<sid>,0x<eid>`) and send
/// (`,,0x<net>,0x<eid>`) forms.
int? scheduleEventIdOf(String desiredMatchingId) {
  final last = desiredMatchingId.split(',').last.trim();
  if (last.isEmpty) return null;
  try {
    return last.startsWith('0x') || last.startsWith('0X')
        ? int.parse(last.substring(2), radix: 16)
        : int.parse(last);
  } on FormatException {
    return null;
  }
}

/// Ids of ended one-off manual reservations (`eventId == 0`) that stay listed
/// after broadcast end and cause subsequent creates to fail with Fault 830.
/// Recurring and unknown-condition entries are never returned (plan 203).
List<String> expiredManualScheduleIds(
  List<RecordSchedule> schedules,
  DateTime now,
) => [
  for (final s in schedules)
    if (conditionIdKindOf(s.conditionId) == ConditionIdKind.oneOff &&
        scheduleEventIdOf(s.desiredMatchingId) == 0 &&
        !s.end.isAfter(now))
      s.id,
];

/// Assigns a deterministic, unused non-zero 16-bit event id (`1..0xFFFF`) for
/// a manual reservation candidate (`eventId == 0`) on its service (plan 197).
int uniqueManualEventId(
  NewRecordSchedule candidate,
  List<RecordSchedule> listed,
) {
  final used = <int>{
    for (final s in listed)
      if (s.channel.serviceId == candidate.channel.serviceId)
        ?scheduleEventIdOf(s.desiredMatchingId),
  };
  var value = candidate.start.millisecondsSinceEpoch ~/ 1000 % 0xFFFF;
  if (value == 0) value = 1;
  while (used.contains(value)) {
    value = value >= 0xFFFF ? 1 : value + 1;
  }
  return value;
}

/// Ids of ended one-off reservations eligible for automatic cleanup when
/// `X_CreateRecordSchedule` fails with Fault 830 (plan 194 / 197 / 203).
List<String> expiredBlockingScheduleIds(
  List<RecordSchedule> schedules,
  NewRecordSchedule candidate,
  DateTime now,
) {
  final ids = expiredManualScheduleIds(schedules, now).toSet();
  for (final s in schedules) {
    if (conditionIdKindOf(s.conditionId) == ConditionIdKind.oneOff &&
        !s.end.isAfter(now) &&
        s.channel.serviceId == candidate.channel.serviceId &&
        scheduleEventIdOf(s.desiredMatchingId) == candidate.eventId) {
      ids.add(s.id);
    }
  }
  return [
    for (final s in schedules)
      if (ids.contains(s.id)) s.id,
  ];
}

class SoapScheduleService implements ScheduleService {
  SoapScheduleService({
    required this._soap,
    required this._controlUrl,
    DiagLog? diagLog,
  }) : _diag = diagLog ?? const DiagLog.none();

  final SoapTransport _soap;
  final Uri _controlUrl;
  final DiagLog _diag;

  static const String _serviceType =
      'urn:schemas-xsrs-org:service:X_ScheduledRecording:2';

  Future<SoapResponse> _call(String action,
      [Map<String, String> args = const {}]) {
    SoapServices.scheduledRecording.action(action); // validates the name
    return _soap.call(
      controlUrl: _controlUrl,
      serviceType: _serviceType,
      action: action,
      args: args,
    );
  }

  Map<String, String> _listArgs(int startingIndex, int requestedCount) => {
        'SearchCriteria': '',
        'Filter': '*',
        'StartingIndex': '$startingIndex',
        'RequestedCount': '$requestedCount',
        'SortCriteria': '',
      };

  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async {
    final items = <RecordSchedule>[];
    await fetchAllListPages(
      initialStartingIndex: startingIndex,
      requestPage: (index) =>
          _call('X_GetRecordScheduleList', _listArgs(index, requestedCount)),
      consumePage: (resp) {
        final result = resp.result;
        if (result == null) {
          throw NasneError.parse(
            'soap:X_GetRecordScheduleList',
            cause: 'missing Result',
          );
        }
        final page = [
          for (final item in parseXsrsItems(
            result,
            'soap:X_GetRecordScheduleList',
          ))
            recordScheduleFromXsrs(
              item,
              source: 'soap:X_GetRecordScheduleList',
            ),
        ];
        items.addAll(page);
        return page.length;
      },
    );
    return items;
  }

  static String _candidateSummary(NewRecordSchedule s) =>
      'service=0x${s.channel.serviceId.toRadixString(16)} '
      'network=0x${s.networkId.toRadixString(16)} '
      'eventId=0x${s.eventId.toRadixString(16)} '
      'start=${s.start.toIso8601String()} '
      'duration=${s.durationSeconds}s';

  static String _listedSummary(
    RecordSchedule s,
    NewRecordSchedule candidate,
    DateTime now,
  ) {
    final eventId = scheduleEventIdOf(s.desiredMatchingId);
    final sameKey = eventId == candidate.eventId &&
        s.channel.serviceId == candidate.channel.serviceId;
    final candidateEnd =
        candidate.start.add(Duration(seconds: candidate.durationSeconds));
    final overlaps =
        s.start.isBefore(candidateEnd) && candidate.start.isBefore(s.end);
    final zombie =
        conditionIdKindOf(s.conditionId) == ConditionIdKind.oneOff &&
        eventId == 0 &&
        !s.end.isAfter(now);
    return 'id=${s.id} service=0x${s.channel.serviceId.toRadixString(16)} '
        'eventId=${eventId == null ? '?' : '0x${eventId.toRadixString(16)}'} '
        'start=${s.start.toIso8601String()} end=${s.end.toIso8601String()} '
        'sameKey=$sameKey overlaps=$overlaps expiredManual=$zombie';
  }

  @override
  Future<String> createSchedule(NewRecordSchedule schedule) async {
    var effective = schedule;
    if (schedule.eventId == 0) {
      final assigned = uniqueManualEventId(schedule, await listSchedules());
      effective = schedule.copyWith(eventId: assigned);
      _diag(
        DiagCategory.reservation,
        'create: manual candidate assigned eventId '
        '0x${assigned.toRadixString(16)} '
        '(service=0x${schedule.channel.serviceId.toRadixString(16)})',
      );
    }
    try {
      return await _createOnce(effective);
    } on NasneError catch (e) {
      _diag(
        DiagCategory.reservation,
        'create failed: category=${e.category.name} code=${e.code} '
        'candidate ${_candidateSummary(effective)}',
      );
      if (e.category != NasneErrorCategory.soapFault || e.code != '830') {
        rethrow;
      }
      final listed = await listSchedules();
      final now = DateTime.now();
      for (final s in listed) {
        _diag(
          DiagCategory.reservation,
          'create blocked by Fault 830; listed: '
          '${_listedSummary(s, effective, now)}',
        );
      }
      final blockers = expiredBlockingScheduleIds(listed, effective, now);
      if (blockers.isEmpty) rethrow;
      for (final id in blockers) {
        await deleteSchedule(id);
      }
      _diag(
        DiagCategory.reservation,
        'create blocked by Fault 830; removed ended blocking '
        'reservations ${blockers.join(',')} and retrying',
      );
      try {
        return await _createOnce(effective);
      } on NasneError catch (retryError) {
        _diag(
          DiagCategory.reservation,
          'create retry after blocking-reservation removal failed: '
          'category=${retryError.category.name} code=${retryError.code} '
          'candidate ${_candidateSummary(effective)}',
        );
        rethrow;
      }
    }
  }

  Future<String> _createOnce(NewRecordSchedule schedule) async {
    final elements = buildXsrsDocument(buildCreateItemXml(schedule));
    final resp = await _call('X_CreateRecordSchedule', {'Elements': elements});
    final rawId = resp.values['RecordScheduleID'];
    if (rawId == null || rawId.isEmpty) {
      throw NasneError.parse('soap:X_CreateRecordSchedule',
          cause: 'missing RecordScheduleID in response');
    }
    // The response form carries a literal "0x" prefix over the decimal
    // list id and fails deletion with 803 (plan 11.7); keep only the
    // normalised form.
    return normalizeScheduleId(rawId);
  }

  @override
  Future<void> updateSchedule(ScheduleUpdate update) async {
    if (!update.hasChangeField) {
      // Measured rule (phase 1 update matrix): the device faults
      // priorityFlag-only updates with 853 and updates without
      // priorityFlag with 402, so require the mandatory priorityFlag
      // (in the model) plus at least one change field, client-side.
      throw NasneError.validation('soap:X_UpdateRecordSchedule',
          'update needs priorityFlag plus at least one change field');
    }
    final elements = buildXsrsDocument(buildUpdateItemXml(update));
    await _call('X_UpdateRecordSchedule', {'Elements': elements});
  }

  @override
  Future<void> deleteSchedule(String id) async {
    await _call('X_DeleteRecordSchedule', {'RecordScheduleID': id});
  }

  @override
  Future<List<RecordSchedule>> checkConflicts(
      NewRecordSchedule candidate) async {
    // Phase 1 re-confirmation (plan 13): the phase 0 Fault from this
    // action was NOT a reservation-count quirk. A variant matrix on
    // the real device isolated the cause: the phase 0 candidate used
    // the compact +0900 datetime notation, which the xsrs write-side
    // actions reject (Fault 402 without an item id attribute, 803
    // with id=""); the colon form +09:00 succeeds at any reservation
    // count, including zero. A Fault here is therefore a genuine
    // request-shape error and propagates unchanged.
    final elements = buildXsrsDocument(buildCreateItemXml(candidate));
    final resp = await _call('X_GetConflictList', {'Elements': elements});
    final result = resp.result;
    if (result == null) return const [];
    return [
      for (final item in parseXsrsItems(result, 'soap:X_GetConflictList'))
        recordScheduleFromXsrs(item, source: 'soap:X_GetConflictList'),
    ];
  }
}
