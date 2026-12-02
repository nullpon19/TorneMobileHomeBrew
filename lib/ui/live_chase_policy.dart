/// Policies and helpers for background-recorded Live chase playback
/// (追いかけ再生モード) and live instability detection.
library;

import 'dart:convert';

import '../core/core.dart';

/// User preference for handling the temporary background recording created
/// during Live chase-playback mode when stopping, switching channels, or
/// disabling chase mode.
enum ChaseRecordingRetentionPolicy {
  /// Always prompt the user whether to keep or delete the temporary recording.
  ask,

  /// Stop and automatically delete the temporary recording.
  autoDelete,

  /// Keep the temporary recording in the recorded library (only stop recording).
  alwaysKeep;

  String get storageValue => name;

  String get label => switch (this) {
    ChaseRecordingRetentionPolicy.ask => '毎回確認する',
    ChaseRecordingRetentionPolicy.autoDelete => '自動削除',
    ChaseRecordingRetentionPolicy.alwaysKeep => '必ず残す',
  };

  String get shortLabel => switch (this) {
    ChaseRecordingRetentionPolicy.ask => '毎回確認',
    ChaseRecordingRetentionPolicy.autoDelete => '自動削除',
    ChaseRecordingRetentionPolicy.alwaysKeep => '必ず残す',
  };

  String get description => switch (this) {
    ChaseRecordingRetentionPolicy.ask => '終了時・切替時に「残す / 削除する」を確認します（既定）',
    ChaseRecordingRetentionPolicy.autoDelete => '終了時・切替時に録画を停止して自動削除します',
    ChaseRecordingRetentionPolicy.alwaysKeep => '録画停止のみ行い、録画済み一覧に必ず残します',
  };

  static ChaseRecordingRetentionPolicy fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return ChaseRecordingRetentionPolicy.ask;
    for (final value in ChaseRecordingRetentionPolicy.values) {
      if (value.name == raw) return value;
    }
    return ChaseRecordingRetentionPolicy.ask;
  }
}

/// Persisted metadata for an in-flight temporary chase recording so unexpected
/// power loss (e.g. vehicle ignition off) can clean up orphaned auto-delete
/// recordings on the next launch.
class PendingChaseCleanupEntry {
  const PendingChaseCleanupEntry({
    required this.host,
    required this.scheduleId,
    this.titleId,
    required this.createdAtIso,
  });

  final String host;
  final String scheduleId;
  final String? titleId;
  final String createdAtIso;

  Map<String, dynamic> toJson() => {
    'host': host,
    'scheduleId': scheduleId,
    if (titleId != null && titleId!.isNotEmpty) 'titleId': titleId,
    'createdAtIso': createdAtIso,
  };

  static PendingChaseCleanupEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final host = raw['host'];
    final scheduleId = raw['scheduleId'];
    final createdAtIso = raw['createdAtIso'];
    if (host is! String ||
        host.isEmpty ||
        scheduleId is! String ||
        scheduleId.isEmpty) {
      return null;
    }
    final titleId = raw['titleId'] is String ? raw['titleId'] as String : null;
    return PendingChaseCleanupEntry(
      host: host,
      scheduleId: scheduleId,
      titleId: titleId,
      createdAtIso: createdAtIso is String ? createdAtIso : '',
    );
  }

  static List<PendingChaseCleanupEntry> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final item in decoded) ?fromJson(item)];
    } catch (_) {
      return const [];
    }
  }

  static String encodeList(List<PendingChaseCleanupEntry> entries) =>
      jsonEncode([for (final e in entries) e.toJson()]);
}

/// Minimum continuous rebuffer stall duration counted as a real instability
/// event so momentary <3s network fluctuations do not trigger chase banners.
const Duration kMinInstabilityRebufferDuration = Duration(seconds: 3);

/// Sliding-window detector that triggers a non-intrusive suggestion to switch
/// to chase-playback mode when normal Live playback experiences repeated
/// sustained stalls/interruptions over poor connections.
class LiveInstabilityDetector {
  LiveInstabilityDetector({
    this.window = const Duration(seconds: 90),
    this.threshold = 4,
  });

  final Duration window;
  final int threshold;
  final List<DateTime> _events = <DateTime>[];
  bool _dismissed = false;
  bool _suggested = false;

  bool get dismissed => _dismissed;
  bool get suggested => _suggested;

  void dismiss() {
    _dismissed = true;
    _suggested = false;
  }

  void reset() {
    _events.clear();
    _dismissed = false;
    _suggested = false;
  }

  /// Records a rebuffer/interruption event at [now] and returns `true` when
  /// the chase-mode suggestion should be shown.
  bool recordEvent(DateTime now) {
    if (_dismissed || _suggested) return false;
    final cutoff = now.subtract(window);
    _events.removeWhere((t) => t.isBefore(cutoff));
    _events.add(now);
    if (_events.length >= threshold) {
      _suggested = true;
      return true;
    }
    return false;
  }
}

/// Extracts the canonical XSRS title id from a ContentDirectory DIDL item id
/// (e.g. `0/video/all/pvr?id=179587...` -> `179587...`).
String extractCanonicalTitleIdFromDidlId(String didlId) {
  final i = didlId.indexOf('pvr?id=');
  if (i >= 0) {
    final rest = didlId.substring(i + 'pvr?id='.length);
    final amp = rest.indexOf('&');
    return amp >= 0 ? rest.substring(0, amp) : rest;
  }
  final uri = Uri.tryParse(didlId);
  final qid = uri?.queryParameters['id'];
  if (qid != null && qid.isNotEmpty) return qid;
  return didlId;
}

/// Finds a newly started (or currently recording) item in [items] by excluding
/// pre-existing [existingTitleIds] and ensuring a playable video resource is
/// present.
DidlItem? findMatchingChaseRecordingItem(
  List<DidlItem> items, {
  required Set<String> existingTitleIds,
  String? expectedChannelName,
  DateTime? startedAfter,
}) {
  final normalizedChannel = expectedChannelName?.trim();
  DidlItem? channelMatch;
  DidlItem? inProgressFallback;
  DidlItem? fallback;
  for (final item in items) {
    final canonicalId = item.titleId ?? extractCanonicalTitleIdFromDidlId(item.id);
    if (canonicalId.isEmpty || existingTitleIds.contains(canonicalId)) {
      continue;
    }
    final hasPlayable = item.res.any(isPlayableVideoRes);
    if (!hasPlayable) continue;
    final isInProgress = item.res.any(
      (r) => isPlayableVideoRes(r) && r.duration == null,
    );
    // When joining an existing schedule without baseline IDs, skip ancient
    // finished items whose dc:date is over 6 hours before startedAfter. For
    // newly created chase recordings (!existingTitleIds.contains(canonicalId)),
    // dc:date reflects the programme's scheduled start time rather than
    // recording start time, so never exclude new IDs by dc:date.
    if (existingTitleIds.isEmpty &&
        !isInProgress &&
        startedAfter != null &&
        item.date != null) {
      final parsed = parseJstDateTime(item.date);
      if (parsed != null &&
          parsed.isBefore(startedAfter.subtract(const Duration(hours: 6)))) {
        continue;
      }
    }
    final channelMatches =
        normalizedChannel != null &&
        normalizedChannel.isNotEmpty &&
        item.channelName?.trim() == normalizedChannel;
    if (isInProgress && channelMatches) {
      return item;
    }
    if (channelMatches) {
      channelMatch ??= item;
    }
    if (isInProgress) {
      inProgressFallback ??= item;
    }
    fallback ??= item;
  }
  return channelMatch ?? inProgressFallback ?? fallback;
}

/// Returns whether the single-item `BrowseMetadata` result still exposes a
/// playable video resource whose `duration` is unset (meaning nasne is still
/// recording the title).
bool isDidlItemStillRecording(DidlDocument doc) {
  if (doc.items.isEmpty) return false;
  return doc.items.first.res.any((r) => isPlayableVideoRes(r) && r.duration == null);
}

/// Builds a lightweight active-recording check callback for [DtcpProxy] using
/// single-item `BrowseMetadata` (`0/video/all/pvr?id=<titleId>`).
Future<bool> Function() buildNasneRecordingActiveChecker(
  MetadataService metadata,
  String titleId,
) {
  return () async {
    if (metadata is! CompositeMetadataService || titleId.isEmpty) {
      return false;
    }
    final doc = await metadata
        .browseMetadata('0/video/all/pvr?id=$titleId')
        .timeout(const Duration(seconds: 4));
    return isDidlItemStillRecording(doc);
  };
}

/// User-selected disposition for a temporary chase-playback recording when
/// exiting or switching away.
enum ChaseFinalizeAction { continueRecording, stopAndKeep, stopAndDelete }

/// Returns whether offering "このまま録画を続ける" is valid on chase exit/switch
/// (only when tuner rules permit keeping the recording and [scheduleEnd] has not
/// passed).
bool canOfferContinueChaseRecording({
  required bool allowContinueRecording,
  required DateTime? scheduleEnd,
  required DateTime now,
}) {
  if (!allowContinueRecording) return false;
  if (scheduleEnd == null) return true;
  return now.isBefore(scheduleEnd);
}
