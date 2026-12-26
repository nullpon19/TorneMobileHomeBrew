/// "おまかせ録画" (auto record) rules: pure rule model, JSON persistence,
/// matching, and candidate construction (plan 192 / 216).
library;

import 'dart:convert';

import '../core/core.dart';
import 'schedule_channel_selection.dart';

/// One auto-record rule. [id] is a stable local identifier.
class AutoRecordRule {
  const AutoRecordRule({
    required this.id,
    this.name = '',
    this.enabled = true,
    this.keyword = '',
    this.excludeKeywords = const [],
    this.genreLevel1,
    this.channelKey,
    this.channelLabel,
    this.weekdays = const {},
    this.startMinutes,
    this.endMinutes,
    this.onceOnly = false,
    this.qualityMode = 100,
  });

  final String id;
  final String name;
  final bool enabled;
  final String keyword;
  final List<String> excludeKeywords;
  final int? genreLevel1;
  final String? channelKey;
  final String? channelLabel;
  final Set<int> weekdays;
  final int? startMinutes;
  final int? endMinutes;
  final bool onceOnly;
  final int qualityMode;

  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : keyword.trim();

  AutoRecordRule copyWith({
    String? name,
    bool? enabled,
    String? keyword,
    List<String>? excludeKeywords,
    int? genreLevel1,
    bool clearGenre = false,
    String? channelKey,
    bool clearChannel = false,
    String? channelLabel,
    Set<int>? weekdays,
    int? startMinutes,
    bool clearStartMinutes = false,
    int? endMinutes,
    bool clearEndMinutes = false,
    bool? onceOnly,
    int? qualityMode,
  }) => AutoRecordRule(
    id: id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    keyword: keyword ?? this.keyword,
    excludeKeywords: excludeKeywords ?? this.excludeKeywords,
    genreLevel1: clearGenre ? null : (genreLevel1 ?? this.genreLevel1),
    channelKey: clearChannel ? null : (channelKey ?? this.channelKey),
    channelLabel: clearChannel
        ? null
        : (channelLabel ?? (clearChannel ? null : this.channelLabel)),
    weekdays: weekdays ?? this.weekdays,
    startMinutes: clearStartMinutes
        ? null
        : (startMinutes ?? this.startMinutes),
    endMinutes: clearEndMinutes ? null : (endMinutes ?? this.endMinutes),
    onceOnly: onceOnly ?? this.onceOnly,
    qualityMode: qualityMode ?? this.qualityMode,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'keyword': keyword,
    'excludeKeywords': excludeKeywords,
    if (genreLevel1 != null) 'genreLevel1': genreLevel1,
    if (channelKey != null) 'channelKey': channelKey,
    if (channelLabel != null) 'channelLabel': channelLabel,
    'weekdays': weekdays.toList()..sort(),
    if (startMinutes != null) 'startMinutes': startMinutes,
    if (endMinutes != null) 'endMinutes': endMinutes,
    'onceOnly': onceOnly,
    'qualityMode': qualityMode,
  };

  static AutoRecordRule? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    int? minutes(Object? v) {
      final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
      return (n != null && n >= 0 && n <= 1439) ? n : null;
    }

    final genre = value['genreLevel1'];
    final quality = value['qualityMode'];
    final weekdays = <int>{};
    for (final e in (value['weekdays'] as List? ?? const [])) {
      final n = e is num ? e.toInt() : int.tryParse('$e');
      if (n != null && n >= 1 && n <= 7) weekdays.add(n);
    }
    return AutoRecordRule(
      id: id,
      name: value['name']?.toString() ?? '',
      enabled: value['enabled'] != false,
      keyword: value['keyword']?.toString() ?? '',
      excludeKeywords: [
        for (final e in (value['excludeKeywords'] as List? ?? const []))
          if (e.toString().trim().isNotEmpty) e.toString().trim(),
      ],
      genreLevel1: genre is num
          ? genre.toInt()
          : int.tryParse('${genre ?? ''}'),
      channelKey: (value['channelKey']?.toString().isNotEmpty ?? false)
          ? value['channelKey'].toString()
          : null,
      channelLabel: value['channelLabel']?.toString(),
      weekdays: weekdays,
      startMinutes: minutes(value['startMinutes']),
      endMinutes: minutes(value['endMinutes']),
      onceOnly: value['onceOnly'] == true,
      qualityMode: (quality is num ? quality.toInt() : 100) == 230 ? 230 : 100,
    );
  }
}

String encodeAutoRecordRules(List<AutoRecordRule> rules) =>
    jsonEncode([for (final r in rules) r.toJson()]);

/// Returns null when [raw] is non-empty but corrupt (never overwrites).
List<AutoRecordRule>? tryParseAutoRecordRules(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    return List.unmodifiable([
      for (final e in decoded) ?AutoRecordRule.fromJson(e),
    ]);
  } catch (_) {
    return null;
  }
}

Map<String, String> parseAutoRecordConsumed(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const {};
    return Map.unmodifiable({
      for (final e in decoded.entries)
        if (e.key.toString().isNotEmpty && e.value.toString().isNotEmpty)
          e.key.toString(): e.value.toString(),
    });
  } catch (_) {
    return const {};
  }
}

String encodeAutoRecordConsumed(Map<String, String> consumed) =>
    jsonEncode(consumed);

String autoRecordEventKey(Channel channel, EpgEvent event) =>
    '${scheduleChannelKey(channel)}:${event.eventId}:'
    '${event.start.toUtc().toIso8601String()}';

DateTime _jstWall(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 9));

bool autoRecordRuleMatches(
  AutoRecordRule rule,
  Channel channel,
  EpgEvent event,
) {
  if (rule.channelKey != null &&
      rule.channelKey != scheduleChannelKey(channel)) {
    return false;
  }
  if (rule.genreLevel1 != null && event.genreLevel1 != rule.genreLevel1) {
    return false;
  }
  final wall = _jstWall(event.start);
  if (rule.weekdays.isNotEmpty && !rule.weekdays.contains(wall.weekday)) {
    return false;
  }
  final start = rule.startMinutes;
  final end = rule.endMinutes;
  if (start != null && end != null && start != end) {
    final minute = wall.hour * 60 + wall.minute;
    final inside = start < end
        ? (minute >= start && minute < end)
        : (minute >= start || minute < end);
    if (!inside) return false;
  }
  final haystack = [
    event.title,
    event.shortText,
    event.description,
    event.cast,
    channel.serviceName,
  ].whereType<String>().join('\n').toLowerCase();
  for (final excluded in rule.excludeKeywords) {
    final needle = excluded.trim().toLowerCase();
    if (needle.isNotEmpty && haystack.contains(needle)) return false;
  }
  final keyword = rule.keyword.trim().toLowerCase();
  if (keyword.isNotEmpty && !haystack.contains(keyword)) return false;
  return true;
}

NewRecordSchedule autoRecordCandidate(
  AutoRecordRule rule,
  Channel channel,
  EpgEvent event,
) => NewRecordSchedule(
  start: event.start,
  durationSeconds: event.duration.inSeconds,
  channel: ScheduleChannel(
    broadcastingType: channel.broadcastingType,
    channelType: channel.broadcastingType,
    serviceId: channel.serviceId,
  ),
  networkId: channel.networkId,
  eventId: event.eventId,
  desiredQualityMode: rule.qualityMode,
);
