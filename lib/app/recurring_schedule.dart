/// Device-native recurring reservations (plan 200 / 201) and shared
/// reservation-list helpers for auto-record allocation.
///
/// A recurring reservation is a single list entry whose
/// `scheduledConditionID` carries the recurrence rule (`d` daily,
/// `w15` Mon–Fri, `w16` Mon–Sat, `w1`..`w7` weekly). The device rolls
/// the entry forward after each broadcast.
library;

import '../core/core.dart';

/// Measured nasne reservation cap: the 101st reservation is refused.
const int maxRecordSchedules = 100;

/// A recurrence choice for a programme-linked reservation, in the order
/// offered by the official torne app.
enum ScheduleRecurrence { once, daily, weekdays, mondayToSaturday, weekly }

/// The `scheduledConditionID` sent on create for [recurrence].
String recurrenceConditionId(ScheduleRecurrence recurrence, DateTime start) {
  return switch (recurrence) {
    ScheduleRecurrence.once => '',
    ScheduleRecurrence.daily => 'd',
    ScheduleRecurrence.weekdays => 'w15',
    ScheduleRecurrence.mondayToSaturday => 'w16',
    ScheduleRecurrence.weekly => 'w${_jstWeekday(start)}',
  };
}

/// The weekday of [instant] in JST (UTC+9, no DST), Monday 1 .. Sunday 7.
int _jstWeekday(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 9)).weekday;

/// Decodes a listed reservation's `scheduledConditionID` into a known
/// recurrence, or returns null for one-off / unknown values.
ScheduleRecurrence? recurrenceOfConditionId(String conditionId) {
  switch (conditionId) {
    case 'd':
      return ScheduleRecurrence.daily;
    case 'w15':
      return ScheduleRecurrence.weekdays;
    case 'w16':
      return ScheduleRecurrence.mondayToSaturday;
  }
  if (conditionId.length == 2 && conditionId.startsWith('w')) {
    final day = int.tryParse(conditionId.substring(1));
    if (day != null && day >= 1 && day <= 7) {
      return ScheduleRecurrence.weekly;
    }
  }
  return null;
}

/// Whether [conditionId] marks a device-native recurring reservation.
bool isRecurrenceConditionId(String conditionId) =>
    recurrenceOfConditionId(conditionId) != null;

/// Viewer-facing label of a recurrence choice.
String recurrenceLabel(ScheduleRecurrence recurrence) => switch (recurrence) {
  ScheduleRecurrence.once => '一回録画',
  ScheduleRecurrence.daily => '毎日',
  ScheduleRecurrence.weekdays => '月〜金',
  ScheduleRecurrence.mondayToSaturday => '月〜土',
  ScheduleRecurrence.weekly => '毎週',
};

/// Viewer-facing label of a listed reservation's condition id:
/// '' for one-off, the rule label for a known recurrence, or '条件不明'
/// for an unmeasured value (plan 203).
String recurrenceConditionLabel(String conditionId) {
  final recurrence = recurrenceOfConditionId(conditionId);
  if (recurrence != null) return recurrenceLabel(recurrence);
  return isUnknownConditionId(conditionId) ? '条件不明' : '';
}

/// Reads the full reservation list from [schedules], deduplicating by id.
Future<List<RecordSchedule>> listAllSchedules(ScheduleService schedules) async {
  final all = await schedules.listSchedules();
  final seen = <String>{};
  return [
    for (final s in all)
      if (seen.add(s.id)) s,
  ];
}

/// Whether [existing] occupies the exact same broadcast slot (band, service,
/// start instant, and duration) as [candidate].
bool isExactScheduleDuplicate(
  RecordSchedule existing,
  NewRecordSchedule candidate,
) =>
    existing.channel.broadcastingType == candidate.channel.broadcastingType &&
    existing.channel.serviceId == candidate.channel.serviceId &&
    existing.start.millisecondsSinceEpoch ==
        candidate.start.millisecondsSinceEpoch &&
    existing.durationSeconds == candidate.durationSeconds;
