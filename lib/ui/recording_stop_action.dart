/// Unified recording-stop and post-stop refresh helpers shared across Live OSD,
/// Chase playback finalization, Recorded titles list, Schedules, and EPG.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';

/// Invalidates all schedule, recorded-title, title-count, and live-channel
/// providers for [reg] so every screen immediately reflects the state change.
void invalidateRecordingRelatedProviders(
  ProviderContainer container,
  RegisteredNasne reg,
) {
  container.invalidate(schedulesProvider(reg));
  container.invalidate(titlesProvider(reg));
  container.invalidate(titleCountsProvider(reg));
  container.invalidate(liveChannelsProvider(reg));
}

/// Deletes [scheduleId] on [reg] via `X_DeleteRecordSchedule` (stopping an
/// in-progress recording if active) and refreshes all related providers.
///
/// Errors are logged and rethrown so callers never fail silently without trace.
Future<void> stopRecordingScheduleAndRefresh({
  required ProviderContainer container,
  required RegisteredNasne reg,
  required String scheduleId,
  Duration? timeout,
}) async {
  try {
    final future = container
        .read(deviceServicesProvider(reg))
        .schedules
        .deleteSchedule(scheduleId);
    if (timeout != null) {
      await future.timeout(timeout);
    } else {
      await future;
    }
  } catch (e) {
    debugPrint(
      '[tmhb:rec-stop] deleteSchedule failed host=${reg.host} id=$scheduleId: $e',
    );
    rethrow;
  }

  invalidateRecordingRelatedProviders(container, reg);
}

/// Finds the currently active [RecordSchedule] corresponding to an in-progress
/// [RecordedTitle] (`recordingFlag == true`), or `null` if none matches.
RecordSchedule? findActiveScheduleForTitle(
  List<RecordSchedule> schedules,
  RecordedTitle title, {
  required DateTime now,
}) {
  const leadWindow = Duration(minutes: 2);
  const trailWindow = Duration(minutes: 2);
  final active = <RecordSchedule>[
    for (final s in schedules)
      if (s.durationSeconds > 0 &&
          !now.isBefore(s.start.subtract(leadWindow)) &&
          now.isBefore(s.end.add(trailWindow)))
        s,
  ];
  if (active.isEmpty) return null;

  final ch = title.channel;
  final start = title.scheduledStart;
  if (ch != null) {
    final sameChannel = [
      for (final s in active)
        if (s.channel.serviceId == ch.serviceId &&
            s.channel.broadcastingType == ch.broadcastingType)
          s,
    ];
    if (sameChannel.isNotEmpty) {
      if (start != null) {
        for (final s in sameChannel) {
          if ((s.start.difference(start).inMinutes).abs() <= 5) {
            return s;
          }
        }
      }
      return sameChannel.first;
    }
  }

  if (active.length == 1) {
    final only = active.single;
    final normTitle = normalizeBroadcastText(title.title);
    final normSched = normalizeBroadcastText(only.title ?? '');
    if (ch == null ||
        normTitle.isEmpty ||
        normSched.isEmpty ||
        normTitle == normSched) {
      return only;
    }
  }

  if (start != null) {
    for (final s in active) {
      if ((s.start.difference(start).inMinutes).abs() <= 2) {
        return s;
      }
    }
  }
  return null;
}

/// Polls [titles] briefly until [titleId] clears `recordingFlag` after stopping
/// its schedule, so UI lists see the finished state instead of a stale badge.
Future<void> waitUntilTitleStopped({
  required TitleCatalogService titles,
  required String titleId,
  int maxAttempts = 4,
  Duration retryDelay = const Duration(milliseconds: 500),
}) async {
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    if (attempt > 0 && retryDelay > Duration.zero) {
      await Future<void>.delayed(retryDelay);
    }
    try {
      final list = await titles
          .listTitles(withMetadata: false)
          .timeout(const Duration(seconds: 6));
      RecordedTitle? match;
      for (final t in list) {
        if (t.id == titleId) {
          match = t;
          break;
        }
      }
      if (match == null || !match.recordingFlag) return;
    } catch (_) {}
  }
}

/// Polls until [titleId] clears `recordingFlag` after stopping its schedule,
/// then deletes it via [titles.deleteTitle] (unless protected). Returns `true`
/// if deleted or already absent.
Future<bool> waitAndDeleteStoppedTitle({
  required TitleCatalogService titles,
  required String titleId,
  int maxAttempts = 6,
  Duration retryDelay = const Duration(milliseconds: 1200),
}) async {
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    if (attempt > 0 && retryDelay > Duration.zero) {
      await Future<void>.delayed(retryDelay);
    }
    try {
      final list = await titles
          .listTitles(withMetadata: false)
          .timeout(const Duration(seconds: 6));
      RecordedTitle? match;
      for (final t in list) {
        if (t.id == titleId) {
          match = t;
          break;
        }
      }
      if (match == null) return true;
      if (match.recordingFlag) continue;
      if (match.protectFlag) return false;
      await titles.deleteTitle(titleId).timeout(const Duration(seconds: 6));
      return true;
    } catch (e) {
      debugPrint(
        '[tmhb:rec-stop] waitAndDelete attempt=$attempt id=$titleId: $e',
      );
    }
  }
  return false;
}
