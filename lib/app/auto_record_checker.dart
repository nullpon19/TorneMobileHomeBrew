/// Cross-device おまかせ録画 (auto record) checker (plan 192 / 216):
/// evaluates rules in priority order against the merged EPG of all registered
/// nasne units, suppresses cross-device duplicates, and allocates overlapping
/// programmes to another idle nasne before skipping as a conflict.
library;

import '../core/core.dart';
import '../ui/auto_record_policy.dart';
import 'recurring_schedule.dart';

class AutoRecordTarget {
  const AutoRecordTarget({
    required this.reg,
    required this.guides,
    required this.schedules,
  });

  final RegisteredNasne reg;
  final List<EpgGuide> guides;
  final ScheduleService schedules;
}

class AutoRecordCreated {
  const AutoRecordCreated({
    required this.host,
    required this.rule,
    required this.title,
    required this.start,
    required this.channelName,
  });

  final String host;
  final AutoRecordRule rule;
  final String? title;
  final DateTime start;
  final String channelName;
}

class AutoRecordFailure {
  const AutoRecordFailure({
    required this.host,
    required this.message,
    this.ruleName,
    this.title,
  });

  final String host;
  final String? ruleName;
  final String? title;
  final String message;
}

class AutoRecordDeviceResult {
  const AutoRecordDeviceResult({
    required this.host,
    required this.created,
    required this.capReached,
    this.error,
  });

  final String host;
  final int created;
  final bool capReached;
  final String? error;
}

class AutoRecordRunResult {
  const AutoRecordRunResult({
    required this.startedAt,
    required this.created,
    required this.failures,
    required this.devices,
    required this.consumedOnce,
    required this.skippedDuplicates,
    required this.skippedConflicts,
  });

  final DateTime startedAt;
  final List<AutoRecordCreated> created;
  final List<AutoRecordFailure> failures;
  final List<AutoRecordDeviceResult> devices;
  final Map<String, String> consumedOnce;
  final int skippedDuplicates;
  final int skippedConflicts;

  int get createdCount => created.length;
  bool get capReached => devices.any((d) => d.capReached);
  bool get hasFailures =>
      failures.isNotEmpty || devices.any((d) => d.error != null);

  String get summary {
    final parts = <String>['$createdCount件を予約'];
    if (skippedDuplicates > 0) parts.add('重複$skippedDuplicates件をスキップ');
    if (skippedConflicts > 0) {
      parts.add('時間帯重なり$skippedConflicts件をスキップ');
    }
    if (capReached) parts.add('予約上限に到達した機体あり');
    if (failures.isNotEmpty) parts.add('失敗${failures.length}件');
    final deviceErrors = devices.where((d) => d.error != null).length;
    if (deviceErrors > 0) parts.add('取得失敗$deviceErrors台');
    return parts.join('、');
  }
}

class _TargetState {
  _TargetState(this.target, this.existing, this.error);

  final AutoRecordTarget target;
  final List<RecordSchedule>? existing;
  final String? error;
  final List<NewRecordSchedule> planned = [];
  var created = 0;
  var capReached = false;

  String get host => target.reg.host;
  bool get usable => existing != null;
  bool get atCap =>
      usable && existing!.length + planned.length >= maxRecordSchedules;
}

enum _Outcome { created, duplicate, conflict, cap, failed }

bool _overlaps(
  DateTime aStart,
  DateTime aEnd,
  DateTime bStart,
  DateTime bEnd,
) => aStart.isBefore(bEnd) && bStart.isBefore(aEnd);

bool _isSameProgramme(RecordSchedule existing, NewRecordSchedule candidate) {
  if (isExactScheduleDuplicate(existing, candidate)) return true;
  if (candidate.eventId == 0 ||
      candidate.eventId == weeklyTargetNotFoundEventId) {
    return false;
  }
  final eventId = scheduleEventIdOf(existing.desiredMatchingId);
  if (eventId == null ||
      eventId == 0 ||
      eventId == weeklyTargetNotFoundEventId ||
      eventId != candidate.eventId ||
      existing.channel.broadcastingType != candidate.channel.broadcastingType ||
      existing.channel.serviceId != candidate.channel.serviceId) {
    return false;
  }
  return _overlaps(
    existing.start,
    existing.end,
    candidate.start,
    candidate.start.add(Duration(seconds: candidate.durationSeconds)),
  );
}

bool _busyFor(_TargetState state, NewRecordSchedule candidate, DateTime now) {
  final start = candidate.start;
  final end = start.add(Duration(seconds: candidate.durationSeconds));
  for (final s in state.existing!) {
    if (!s.end.isAfter(now)) continue;
    if (_overlaps(s.start, s.end, start, end)) return true;
  }
  for (final p in state.planned) {
    if (_overlaps(
      p.start,
      p.start.add(Duration(seconds: p.durationSeconds)),
      start,
      end,
    )) {
      return true;
    }
  }
  return false;
}

Future<AutoRecordRunResult> runAutoRecordCheck({
  required List<AutoRecordRule> rules,
  required Map<String, String> consumedOnce,
  required List<AutoRecordTarget> targets,
  required DateTime now,
  DiagLog diag = const DiagLog.none(),
}) async {
  final consumed = {...consumedOnce};
  final createdAll = <AutoRecordCreated>[];
  final failures = <AutoRecordFailure>[];
  var skippedDuplicates = 0;
  var skippedConflicts = 0;

  final states = <_TargetState>[];
  for (final target in targets) {
    try {
      states.add(
        _TargetState(target, await listAllSchedules(target.schedules), null),
      );
    } on NasneError catch (e) {
      diag(
        DiagCategory.autoRecord,
        'list failed: host=${target.reg.host} error=$e',
      );
      states.add(_TargetState(target, null, '$e'));
    }
  }
  final usable = [
    for (final s in states)
      if (s.usable) s,
  ];

  final eventsByKey = <String, (Channel, EpgEvent)>{};
  for (final state in usable) {
    for (final guide in state.target.guides) {
      for (final service in guide.services) {
        for (final event in service.events) {
          if (!event.end.isAfter(now)) continue;
          eventsByKey.putIfAbsent(
            autoRecordEventKey(service.channel, event),
            () => (service.channel, event),
          );
        }
      }
    }
  }
  final events = eventsByKey.values.toList()
    ..sort((a, b) {
      final byStart = a.$2.start.compareTo(b.$2.start);
      if (byStart != 0) return byStart;
      return autoRecordEventKey(
        a.$1,
        a.$2,
      ).compareTo(autoRecordEventKey(b.$1, b.$2));
    });

  final enabledRules = [
    for (final rule in rules)
      if (rule.enabled && !consumed.containsKey(rule.id)) rule,
  ];

  final handled = <String, _Outcome>{};

  for (final rule in enabledRules) {
    if (consumed.containsKey(rule.id)) continue;
    for (final (channel, event) in events) {
      if (!autoRecordRuleMatches(rule, channel, event)) continue;
      final key = autoRecordEventKey(channel, event);
      final prior = handled[key];
      if (prior != null) {
        if (prior == _Outcome.created || prior == _Outcome.duplicate) {
          skippedDuplicates++;
          if (rule.onceOnly) {
            consumed[rule.id] = key;
            break;
          }
        }
        continue;
      }
      final candidate = autoRecordCandidate(rule, channel, event);

      if (usable.any(
        (s) => s.existing!.any((e) => _isSameProgramme(e, candidate)),
      )) {
        handled[key] = _Outcome.duplicate;
        skippedDuplicates++;
        diag(
          DiagCategory.autoRecord,
          'duplicate skipped: rule=${rule.id} title=${event.title ?? ''}',
        );
        if (rule.onceOnly) {
          consumed[rule.id] = key;
          diag(
            DiagCategory.autoRecord,
            'once rule consumed by existing reservation: rule=${rule.id}',
          );
          break;
        }
        continue;
      }

      var sawBusy = false;
      var sawCap = false;
      NasneError? lastError;
      String? lastErrorHost;
      var placed = false;
      for (final state in usable) {
        if (state.atCap) {
          if (!state.capReached) {
            state.capReached = true;
            diag(
              DiagCategory.autoRecord,
              'reservation cap reached: host=${state.host}',
            );
          }
          sawCap = true;
          continue;
        }
        if (_busyFor(state, candidate, now)) {
          sawBusy = true;
          continue;
        }
        try {
          final conflicts = await state.target.schedules.checkConflicts(
            candidate,
          );
          if (conflicts.any((s) => _isSameProgramme(s, candidate))) {
            handled[key] = _Outcome.duplicate;
            skippedDuplicates++;
            placed = true;
            diag(
              DiagCategory.autoRecord,
              'duplicate skipped via conflict list: host=${state.host} '
              'rule=${rule.id} title=${event.title ?? ''}',
            );
            if (rule.onceOnly) consumed[rule.id] = key;
            break;
          }
          if (conflicts.isNotEmpty) {
            sawBusy = true;
            continue;
          }
          await state.target.schedules.createSchedule(candidate);
        } on NasneError catch (e) {
          if (e.code == '830') {
            sawBusy = true;
            diag(
              DiagCategory.autoRecord,
              'create refused as conflict (830): host=${state.host} '
              'rule=${rule.id} title=${event.title ?? ''}',
            );
            continue;
          }
          lastError = e;
          lastErrorHost = state.host;
          diag(
            DiagCategory.autoRecord,
            'create failed: host=${state.host} rule=${rule.id} error=$e',
          );
          continue;
        }
        state.planned.add(candidate);
        state.created++;
        createdAll.add(
          AutoRecordCreated(
            host: state.host,
            rule: rule,
            title: event.title,
            start: event.start,
            channelName: channel.serviceName,
          ),
        );
        diag(
          DiagCategory.autoRecord,
          'created: host=${state.host} rule=${rule.id} '
          'title=${event.title ?? ''}',
        );
        handled[key] = _Outcome.created;
        placed = true;
        if (rule.onceOnly) consumed[rule.id] = key;
        break;
      }
      if (placed) {
        if (rule.onceOnly && consumed.containsKey(rule.id)) break;
        continue;
      }

      if (lastError != null) {
        handled[key] = _Outcome.failed;
        failures.add(
          AutoRecordFailure(
            host: lastErrorHost ?? '',
            ruleName: rule.displayName,
            title: event.title,
            message: '$lastError',
          ),
        );
      } else if (sawBusy) {
        handled[key] = _Outcome.conflict;
        skippedConflicts++;
        diag(
          DiagCategory.autoRecord,
          'overlap skipped: rule=${rule.id} title=${event.title ?? ''}',
        );
      } else if (sawCap) {
        handled[key] = _Outcome.cap;
      } else {
        handled[key] = _Outcome.failed;
      }
    }
  }

  diag(
    DiagCategory.autoRecord,
    'check done: created=${createdAll.length} '
    'duplicates=$skippedDuplicates conflicts=$skippedConflicts '
    'failures=${failures.length} devices=${states.length}',
  );
  return AutoRecordRunResult(
    startedAt: now,
    created: List.unmodifiable(createdAll),
    failures: List.unmodifiable(failures),
    devices: List.unmodifiable([
      for (final s in states)
        AutoRecordDeviceResult(
          host: s.host,
          created: s.created,
          capReached: s.capReached,
          error: s.error,
        ),
    ]),
    consumedOnce: Map.unmodifiable(consumed),
    skippedDuplicates: skippedDuplicates,
    skippedConflicts: skippedConflicts,
  );
}
