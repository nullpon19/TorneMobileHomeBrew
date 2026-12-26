/// Playback screen (Phase 5, plan 26): plays the decrypted TS
/// stream from the DTCP-IP session's loopback proxy via media_kit
/// (mpv). AVPlayer cannot decode MPEG-2 TS on iOS, hence media_kit.
///
/// Plan 29: the player's state streams are mirrored into the
/// playback diagnostics category (playing / buffering transitions
/// and mpv errors), mpv errors are surfaced on screen instead of
/// an eternal spinner, and a start watchdog turns "nothing ever
/// plays" into a classified timeout error.
///
/// Plan 30: mpv's network timeout is raised from its 5 s default
/// to 30 s before opening. In the build-8 field test the player
/// failed with "Failed to open" about 5 s after the content GET
/// while the (then packet-at-a-time) proxy had not delivered a
/// single byte yet; the proxy now streams and prefetches, and the
/// longer timeout keeps a slow path from tripping mpv first.
///
/// Plan 32: while the player reports playing, a wakelock keeps
/// the device from idle-sleeping (the build-10 iPad field test
/// had the device try to sleep about five minutes into playback).
/// The lock follows the playing stream exactly and is released
/// on pause, stop, error and when this screen is disposed.
///
/// Plan 35: the screen no longer owns a private controller — it
/// opens a session on the app-wide [PlaybackWakelock], so two
/// overlapping player screens cannot drop the OS lock from under
/// each other (build-13 field log).
///
/// Plan 39: live viewing reuses this screen unchanged. Nothing
/// here seeks, resumes, or assumes a stream length (recordings
/// also arrive as an unbounded chunked stream), so an endless
/// broadcast needs no special case; leaving the screen stops
/// the session in dispose, which is what a channel switch is.
/// The wakelock follows the playing stream exactly as it does
/// for recordings.
///
/// Plan 42: for live viewing, mpv's "Cannot seek in this
/// stream." complaint no longer fails the start. mpv queues an
/// initial seek for streams whose timestamps do not start at
/// zero (observed with DR broadcasts on Android) and reports
/// the refusal at error level even though playback itself is
/// unaffected; the live stream is unseekable by design, so the
/// complaint is logged and ignored (see player_error_policy).
/// Recorded playback keeps the previous behaviour.
///
/// Plan 53: subtitle (caption) and sub-audio controls. Every
/// stream kind carries its ARIB caption as a separate subtitle
/// track (measured; see player_track_policy), so the caption
/// toggle is mpv's subtitle track selection — and because mpv
/// may auto-select a caption track matching the device
/// language, the default-off state is forced (sid=no before
/// open, re-applied when the track list settles) until the
/// user turns captions on. Dual-audio programmes carry a
/// second audio track; when two or more audio tracks exist an
/// audio switcher （主音声 / 副音声） is offered. Both selections
/// live only in this screen's state and nothing is persisted —
/// unlike the quality choice, which the detail screens keep
/// in the saved playback quality.
///
/// Plan 54 corrections, driven by the owner's build-20 device
/// log and desktop-mpv measurements on the same streams:
/// (1) media_kit's synthetic 'auto'/'no' list entries are no
/// longer counted as tracks — plan 53's menu sent "副音声" on
/// a single-audio stream to aid=no (silence). Real tracks
/// only; see player_track_policy.
/// (2) mpv's demuxer cache stalls audio track switching on
/// unseekable streams indefinitely (measured: still no audio
/// decode 30 s after a switch; the same switch from a file
/// settles in ~0.15 s, and with cache=no in ~2 s), so the
/// player disables mpv's cache before open. Jitter buffering
/// is the proxy prefetch queue's job, not mpv's cache.
/// (3) The caption toggle's selection is correct, but the
/// bundled ffmpeg builds carry no ARIB caption decoder
/// (plan 54; see player_track_policy), so captions cannot
/// render until the libmpv builds gain one.
///
/// Plan 86: a recording can open at the resume position the
/// nasne holds for it ([PlayerScreen.initialStart]); the title
/// detail asks whether to continue from there or start over.
/// Before this the position was fetched and displayed but never
/// used, so every viewing of a long programme restarted at the
/// beginning (plan 85 item 1).
///
/// Plan 102: the other half of that pair — leaving this screen
/// reports where the viewing stopped ([PlayerScreen
/// .onResumePosition]), because the unit does not learn a
/// position from being streamed to: its points stayed zero
/// through every HB playback until this write existed, so
/// "continue" could never be offered for them. The terms of
/// the report (nothing when playback never started, zero —
/// a cleared point — when it ran to the end) are
/// player_resume_policy's.
///
/// Plan 104: leaving the screen could fail to stop the
/// audio. The plan-102 report ran first in dispose and read
/// the diagnostics log through ref; Riverpod 3 forbids ref
/// once the widget is deactivating, so the read threw a
/// StateError that aborted dispose before the player was
/// disposed and the session stopped — the screen went back
/// to the list and mpv kept playing (field report). Live
/// viewing escaped only because it has no report to send.
/// Dispose now decides the report from the state's own
/// fields, reads no provider (the log is captured in a
/// field at initState), and runs every teardown step —
/// player stop and dispose, session stop, the report last —
/// unconditionally through player_teardown_policy, each
/// guarded so one failure cannot starve the rest.
///
/// Plan 86 (plan 85 item 7): recorded playback gains a speed
/// control in the app bar (1.0 / 1.25 / 1.5 / 2.0, applied via
/// mpv's rate with pitch-corrected audio). Live viewing is
/// excluded — a live stream has nothing to catch up from
/// (see player_speed_policy).
///
/// Plan 86 (plan 85 item 9): the start-failure view leads
/// with a plain explanation and what to do next; the raw
/// player error moves into a collapsed detail section,
/// matching the playback error dialog (playback_launcher).
///
/// Plan 80: the seek-freeze fixes. Recorded playback now
/// runs with mpv's cache on (see player_cache_policy) so
/// the demuxer's re-reads stop round-tripping the proxy.
/// And a playback that had started and then dies mid-stream
/// — a fatal error after the start, or the silent stall of
/// plan 78, where mpv stopped on the last frame with no
/// error at all — is surfaced as an interruption over the
/// frozen frame, with a resume action that re-opens the
/// same session stream in place, instead of the screen
/// failing wholesale as if the start had been bad.
///
/// Player UI follow-up (after 1.4.0), from the owner's
/// device feedback: the recorded screen's transport row
/// gains ±10 s skip buttons, and the seek bar gains a
/// taller touch target. The buttons follow mpv's own
/// `seekable` property and stay disabled while the stream
/// is not seekable — with the loopback proxy's chunked,
/// range-less responses that is today's steady state (see
/// player_seek_policy). The seek bar's stock Material
/// theme leaves it flush with the bottom edge outside
/// fullscreen (zero margin, and the controls take no
/// safe-area padding there), under the iPhone home
/// indicator where a thumb cannot reach it; the themes
/// below raise its container height and thumb size and
/// lift the non-fullscreen bar off the edge.
///
/// The fixed lift alone did not clear the indicator on
/// the owner's devices (plan 105): the bottom margins
/// of the seek bar and of the bottom button bar sharing
/// its stack now grow by the device's actual bottom
/// view padding, so the whole touch target and the
/// button row sit above the gesture area, and the
/// interruption banner pads itself the same way (see
/// player_safe_area_policy).
///
/// Plan 112: chapter skip for recordings. The points
/// are the unit's own silence-cut chapters, fetched
/// once as the screen opens ([PlayerScreen.loadChapters])
/// and validated on the way in (see the core chapter
/// parsing) — a title whose data is absent or broken
/// simply has no chapter controls, and no interval
/// fallback stands in for them. The transport rows
/// gain previous / next chapter buttons beside the
/// ±10 s skips, following the same seekable signal,
/// and the seek bar gains a tick at each point: the
/// bar is media_kit's, built inside its controls with
/// no slot for markers, so the ticks are an overlay
/// aligned to the bar from the same theme values the
/// controls lay it out with (see player_chapter_policy
/// and _ChapterTicksOverlay). Live viewing has no
/// chapters and is untouched.
library;

import 'dart:async';
import 'dart:convert' show jsonDecode, utf8;
import 'dart:io' show Directory, Platform;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/background_session_notifier.dart';
import '../app/desktop_window.dart';
import '../app/firetv_helper.dart';
import '../app/mpv_compat.dart';
import '../app/pip_controller.dart';
import '../app/playback_event_ring_log.dart';
import '../app/ui_control_mode.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import '../app/providers.dart';
import '../core/core.dart';
import '../core/dtcp/arib_ts_caption_tap.dart';
import 'epg_genre.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'home_assistant_overlay.dart';
import 'jikkyo_momentum_graph.dart';
import 'jikkyo_overlay.dart';
import 'live_channel_switch_policy.dart';
import 'live_chase_policy.dart';
import 'live_mini_epg_strip.dart';
import 'live_recording_policy.dart';
import 'multi_nasne_policy.dart';
import 'nasuka_pip_frame.dart';
import 'player_multiplatform_controls.dart';
import 'widgets.dart';
import 'antenna_signal_graph.dart';
import 'player_audio_policy.dart';
import 'player_cache_policy.dart';
import 'player_chapter_policy.dart';
import 'player_deinterlace_policy.dart';
import 'player_error_policy.dart';
import 'player_resume_policy.dart';
import 'player_seek_policy.dart';
import 'player_seek_preview.dart';
import 'player_speed_policy.dart';
import 'player_teardown_policy.dart';
import 'player_track_policy.dart';
import 'subtitle_overlay.dart';
import 'subtitle_style_policy.dart';

/// Accent color shared by the `録画タイムシフト` OSD badge and its seek bar.
const Color chasePlaybackAccentColor = Color(0xFF00796B);

/// Returns the seek bar / progress accent color for recorded vs chase playback.
Color resolveSeekProgressBarColor({required bool isChasePlayback}) =>
    isChasePlayback ? chasePlaybackAccentColor : Colors.lightBlueAccent;

/// Resolves initial [VideoControllerConfiguration.hwdec] for iOS so hardware
/// VideoToolbox decoding stays CPU-copyable for mid-stream software PiP.
@visibleForTesting
String? resolveInitialVideoControllerHwdec({
  required bool isIos,
  required VideoHwdecMode hwdecMode,
}) {
  if (!isIos) return null;
  if (hwdecMode == VideoHwdecMode.software) return 'no';
  return 'auto-copy';
}

/// Returns the overlay spinner caption while waiting for initial video frames
/// or recovering from mid-stream buffering, or `null` once ready/paused.
String? playerLoadingLabel({
  required bool interrupted,
  required bool hasVideoFrame,
  required bool playingStarted,
  required bool playingNow,
  required bool buffering,
  bool resuming = false,
}) {
  if (interrupted) return null;
  if (resuming) return '再接続中…';
  if (!hasVideoFrame || !playingStarted) return '読み込み中…';
  if (buffering && playingNow) return 'バッファリング中…';
  return null;
}

/// Returns whether the centered prominent "一時停止中 / ▶" overlay should be
/// shown so a user returning from background (or pausing) sees at a glance that
/// playback is paused rather than frozen.
bool shouldShowPausedCenterIndicator({
  required bool initialPlaybackStarted,
  required bool playingNow,
  required bool userPaused,
  required bool pausedByBackground,
  required bool osdOpen,
  required bool detailOpen,
  required bool interrupted,
  required bool hasError,
  required bool switchingChannel,
  required bool preBuffering,
  required bool osdBufferToppingUp,
  required bool inPipMode,
  required bool miniEpgOpen,
}) {
  return initialPlaybackStarted &&
      !playingNow &&
      (userPaused || pausedByBackground) &&
      !osdOpen &&
      !detailOpen &&
      !interrupted &&
      !hasError &&
      !switchingChannel &&
      !preBuffering &&
      !osdBufferToppingUp &&
      !inPipMode &&
      !miniEpgOpen;
}

/// Returns true when non-PiP background pause has exceeded [releaseMinutes].
bool shouldAutoReleaseForBackgroundElapsed({
  required DateTime? backgroundPausedAt,
  required DateTime now,
  required int releaseMinutes,
}) {
  if (releaseMinutes <= 0 || backgroundPausedAt == null) return false;
  return now.difference(backgroundPausedAt) >= Duration(minutes: releaseMinutes);
}

/// Computes whether the "Next Episode" countdown overlay card should be shown
/// during the final [leadSeconds] (default 15 s) of recorded series playback.
({bool visible, int remainingSeconds}) computeNextEpisodeCountdownState({
  required bool live,
  required bool enabled,
  required bool hasNextEpisode,
  required bool dismissed,
  required bool switchingChannel,
  required bool interrupted,
  required bool hasError,
  required Duration duration,
  required Duration position,
  int leadSeconds = 15,
  int minDurationSeconds = 45,
}) {
  if (live ||
      !enabled ||
      !hasNextEpisode ||
      dismissed ||
      switchingChannel ||
      interrupted ||
      hasError ||
      duration.inSeconds < minDurationSeconds) {
    return (visible: false, remainingSeconds: 0);
  }
  final remaining = duration - position;
  if (remaining <= Duration.zero ||
      remaining > Duration(seconds: leadSeconds)) {
    return (visible: false, remainingSeconds: 0);
  }
  final seconds = ((remaining.inMilliseconds + 999) ~/ 1000).clamp(
    1,
    leadSeconds,
  );
  return (visible: true, remainingSeconds: seconds);
}

/// Returns `true` only once actual playback frames are flowing, so a
/// premature `playing=true` emission before the first decoded video frame never
/// disarms the startup timeout watchdog.
bool shouldCancelStartWatchdog({
  required bool hasVideoFrame,
  required bool playingNow,
  required bool buffering,
  required bool initialPlaybackStarted,
}) => initialPlaybackStarted || (hasVideoFrame && playingNow && !buffering);

/// Returns `true` only when at least one frame has been rendered (or initial
/// playback latched); pre-frame stops belong to the startup failure/watchdog
/// path rather than the frozen-frame mid-stream interruption banner.
bool shouldSurfacePreFrameStopAsInterruption({
  required bool hasVideoFrame,
  required bool initialPlaybackStarted,
}) => hasVideoFrame || initialPlaybackStarted;

/// Formats an upstream error into a secret-free classification string for
/// release diagnostics (never includes URLs, keys, credentials, or IPs).
String describeStreamErrorSafely(Object? error) {
  if (error == null) return 'none';
  if (error is NasneError) {
    final code = error.code;
    return code != null && code.isNotEmpty
        ? '${error.category.name}($code)'
        : error.category.name;
  }
  return error.runtimeType.toString();
}

/// Combines [description] and [longDescription] for the in-player OSD detail
/// viewer, deduplicating identical or prefix-contained text.
String? formatProgramDetailBody({
  String? description,
  String? longDescription,
}) {
  final short = description?.trim() ?? '';
  final long = longDescription?.trim() ?? '';
  if (short.isEmpty && long.isEmpty) return null;
  if (short.isEmpty) return long;
  if (long.isEmpty) return short;
  if (long == short || long.startsWith(short)) return long;
  if (short.startsWith(long)) return short;
  return '$short\n\n$long';
}

/// Unified rectangular status badge used in the player OSD header so `録画中`,
/// `バッファ`, and `LIVE` share matching corner radius, padding, height, and font size.
Widget buildPlayerOsdStatusBadge({
  required String label,
  required Color color,
  IconData? icon,
  Color textColor = Colors.white,
  Border? border,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
      border: border,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 10, color: textColor),
          const SizedBox(width: 4),
        ],
        Text(
          label,
          style: TextStyle(
            color: textColor,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            height: 1.2,
          ),
        ),
      ],
    ),
  );
}

/// Returns the primary OSD header live status badge label and color for
/// real-time vs paused / delayed chase / playback after pausing.
({String label, Color color}) osdLiveStatusBadgeSpec({
  required bool liveDelayedByPause,
  required double liveCatchUpRate,
  bool isPaused = false,
  bool isRewoundPlayback = false,
}) {
  if (!liveDelayedByPause) {
    return (label: 'LIVE', color: Colors.redAccent);
  }
  if (isPaused) {
    return (label: '一時停止', color: const Color(0xFF2E7D32));
  }
  if (liveCatchUpRate > 1.0) {
    return (
      label: '追いかけ再生 ${playbackSpeedLabel(liveCatchUpRate)}',
      color: const Color(0xFFEF6C00),
    );
  }
  if (isRewoundPlayback) {
    return (label: 'プレイバック', color: const Color(0xFF0277BD));
  }
  return (label: '追いかけ再生', color: const Color(0xFFEF6C00));
}

/// Returns the ordered status badges and matching progress-bar accent color
/// for both the live OSD menu and the bottom seek HUD.
({
  List<({String label, Color color})> badges,
  Color barColor,
}) liveStatusPresentation({
  required bool liveDelayedByPause,
  required double liveCatchUpRate,
  bool isPaused = false,
  bool isRewoundPlayback = false,
}) {
  if (!liveDelayedByPause) {
    return (
      badges: const [(label: 'LIVE', color: Colors.redAccent)],
      barColor: Colors.redAccent,
    );
  }
  if (isPaused && isRewoundPlayback) {
    return (
      badges: const [
        (label: 'プレイバック', color: Color(0xFF0277BD)),
        (label: '一時停止', color: Color(0xFF2E7D32)),
      ],
      barColor: Colors.lightBlueAccent,
    );
  }
  if (isPaused) {
    return (
      badges: const [(label: '一時停止', color: Color(0xFF2E7D32))],
      barColor: const Color(0xFF66BB6A),
    );
  }
  if (isRewoundPlayback) {
    return (
      badges: const [(label: 'プレイバック', color: Color(0xFF0277BD))],
      barColor: Colors.lightBlueAccent,
    );
  }
  return (
    badges: [
      (
        label: liveCatchUpRate > 1.0
            ? '追いかけ再生 ${playbackSpeedLabel(liveCatchUpRate)}'
            : '追いかけ再生',
        color: const Color(0xFFEF6C00),
      ),
    ],
    barColor: Colors.orangeAccent,
  );
}

/// Returns whether D-pad left/right keys during live playback should switch
/// TV channels (true only while playing live at the real-time edge).
bool canSwitchLiveChannelOnDirectionKey({
  required bool live,
  required bool liveDelayedByPause,
  required bool playingNow,
}) =>
    live && !liveDelayedByPause && playingNow;

/// Signed relative seek delta (seconds) for D-pad left/right during live
/// pause/playback/chase mode.
double liveDirectionKeySeekDeltaSeconds({required bool forward}) => forward
    ? PlayerScreen.forwardStep.inSeconds.toDouble()
    : PlayerScreen.rewindStep.inSeconds.toDouble();

/// Builds the live recording confirmation dialog body text, appending a notice
/// when the viewer is currently paused or playing behind the live edge.
String buildLiveRecordingConfirmContent({
  required String titleText,
  required String qualityLabel,
  required bool liveDelayedByPause,
}) {
  final base = '番組: $titleText\n録画画質: $qualityLabel';
  if (!liveDelayedByPause) return base;
  return '$base\n\n※録画は現在の放送位置から開始されます（巻き戻し位置からは録画できません）';
}

/// Returns the OSD button label for toggling playback stream quality.
String osdQualityButtonLabel({required bool useMobile}) =>
    useMobile ? '画質: モバイル' : '画質: 元画質';

/// Returns the resolution-neutral OSD button icon for playback quality switch.
IconData osdQualityButtonIcon({required bool useMobile}) =>
    Icons.video_settings;

/// Returns whether the top-right corner notice overlay should be visible.
bool shouldShowPlayerCornerNotice({
  required LiveRecordingCornerNotice? cornerRecordingNotice,
  required String? customCornerNoticeText,
  required bool osdOpen,
  required bool detailOpen,
  required bool interrupted,
  required String? error,
  required bool switchingChannel,
}) =>
    (cornerRecordingNotice != null || customCornerNoticeText != null) &&
    !osdOpen &&
    !detailOpen &&
    !interrupted &&
    error == null &&
    !switchingChannel;

/// Reconciles the player's local reservation snapshot and stopped-id guard
/// after a live-OSD start or stop action so delayed nasne XSRS deletes never
/// resurrect stale active-recording badges.
({List<RecordSchedule> schedules, Set<String> stoppedIds})
reconcileLiveRecordingSchedules({
  required List<RecordSchedule> currentSchedules,
  required Set<String> currentStoppedIds,
  required bool isStopAction,
  required bool actionSucceeded,
  String? targetScheduleId,
  List<RecordSchedule>? updatedSchedules,
}) {
  final nextStopped = Set<String>.of(currentStoppedIds);
  if (isStopAction) {
    if (actionSucceeded && targetScheduleId != null) {
      nextStopped.add(targetScheduleId);
    }
    final nextList = schedulesExcludingIds(
      updatedSchedules ?? currentSchedules,
      nextStopped,
    );
    return (schedules: nextList, stoppedIds: nextStopped);
  }
  if (actionSucceeded && updatedSchedules != null) {
    for (final s in updatedSchedules) {
      nextStopped.remove(s.id);
    }
  }
  final nextList = updatedSchedules == null
      ? schedulesExcludingIds(currentSchedules, nextStopped)
      : schedulesExcludingIds(updatedSchedules, nextStopped);
  return (schedules: nextList, stoppedIds: nextStopped);
}

/// Returns whether a paused live stream can catch up to live edge seamlessly
/// within mpv's in-memory/disk demuxer cache without dropping to proxy reset.
bool canSeekWithinLiveCache({
  required bool useCache,
  required int configuredBufferSeconds,
  required double totalPauseLagSeconds,
  required double cacheDurationSeconds,
  required double cacheTimeSeconds,
  required double timePosSeconds,
}) {
  if (!useCache || configuredBufferSeconds <= 0) return false;
  if (!cacheDurationSeconds.isFinite ||
      !cacheTimeSeconds.isFinite ||
      !timePosSeconds.isFinite) {
    return false;
  }
  return cacheDurationSeconds >= 1.5 &&
      cacheTimeSeconds > timePosSeconds + 1.0 &&
      totalPauseLagSeconds <= configuredBufferSeconds;
}

/// Computes the seamless cache-seek target for jumping to the live edge
/// ("現在位置へ") while preserving the configured live buffer headroom
/// (`realtime - configuredBufferSeconds`) so mpv's `cache-pause-wait` does
/// not trigger a 0s/Ns rebuffering stall.
({
  bool canStayInCache,
  bool alreadyAtLiveTarget,
  double targetSeconds,
  double deltaSeconds,
})
resolveLiveCatchUpJumpTarget({
  required bool useCache,
  required int configuredBufferSeconds,
  required int cacheWindowSeconds,
  required double totalPauseLagSeconds,
  required double cacheStartSeconds,
  required double liveEdgeSeconds,
  required double currentPosSeconds,
  double? liveEdgeStalenessSeconds,
  bool cacheEof = false,
  double maxLiveEdgeStalenessSeconds = 20.0,
  double keyframeSafetyMarginSeconds = 1.5,
  double zeroBufferMarginSeconds = 0.5,
}) {
  if (!useCache ||
      cacheWindowSeconds <= 0 ||
      !totalPauseLagSeconds.isFinite ||
      !cacheStartSeconds.isFinite ||
      !liveEdgeSeconds.isFinite ||
      !currentPosSeconds.isFinite) {
    return (
      canStayInCache: false,
      alreadyAtLiveTarget: false,
      targetSeconds: currentPosSeconds,
      deltaSeconds: 0.0,
    );
  }
  if (cacheEof || liveEdgeSeconds <= cacheStartSeconds + 1.0) {
    return (
      canStayInCache: false,
      alreadyAtLiveTarget: false,
      targetSeconds: currentPosSeconds,
      deltaSeconds: 0.0,
    );
  }
  if (liveEdgeStalenessSeconds != null && liveEdgeStalenessSeconds.isFinite) {
    if (liveEdgeStalenessSeconds > maxLiveEdgeStalenessSeconds) {
      return (
        canStayInCache: false,
        alreadyAtLiveTarget: false,
        targetSeconds: currentPosSeconds,
        deltaSeconds: 0.0,
      );
    }
  } else if (totalPauseLagSeconds >
      math.max(
        cacheWindowSeconds.toDouble(),
        liveEdgeSeconds - cacheStartSeconds,
      )) {
    return (
      canStayInCache: false,
      alreadyAtLiveTarget: false,
      targetSeconds: currentPosSeconds,
      deltaSeconds: 0.0,
    );
  }
  final headroom = configuredBufferSeconds > 0
      ? configuredBufferSeconds + keyframeSafetyMarginSeconds
      : zeroBufferMarginSeconds;
  final minSafePos = math.min(liveEdgeSeconds, cacheStartSeconds + 0.5);
  final maxSafePos = math.max(
    minSafePos,
    liveEdgeSeconds - zeroBufferMarginSeconds,
  );
  final target = (liveEdgeSeconds - headroom)
      .clamp(minSafePos, maxSafePos)
      .toDouble();
  final delta = target - currentPosSeconds;
  if (delta <= 1.0) {
    return (
      canStayInCache: true,
      alreadyAtLiveTarget: true,
      targetSeconds: currentPosSeconds,
      deltaSeconds: 0.0,
    );
  }
  return (
    canStayInCache: true,
    alreadyAtLiveTarget: false,
    targetSeconds: target,
    deltaSeconds: delta,
  );
}

/// Top-right overlay notice for custom live messages or recording start/end.
class PlayerCornerNotice extends StatelessWidget {
  const PlayerCornerNotice({
    super.key,
    this.customText,
    this.recordingNotice,
  });

  final String? customText;
  final LiveRecordingCornerNotice? recordingNotice;

  @override
  Widget build(BuildContext context) {
    if (customText != null) {
      return Positioned(
        top: 16,
        right: 20,
        child: IgnorePointer(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xCC1E3A5F),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.swap_horiz, size: 14, color: Colors.white),
                const SizedBox(width: 4),
                Text(
                  customText!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final notice = recordingNotice;
    if (notice == null) return const SizedBox.shrink();
    final ended = notice == LiveRecordingCornerNotice.ended;
    return Positioned(
      top: 16,
      right: 20,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: ended ? const Color(0xCC263238) : const Color(0xFFC62828),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                ended ? Icons.stop : Icons.fiber_manual_record,
                size: 13,
                color: Colors.white,
              ),
              const SizedBox(width: 4),
              Text(
                ended ? '録画終了' : '録画中',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Prominent centered pause/resume card displayed when playback is paused
/// (especially after returning from background on iOS / iPadOS).
class PlayerPausedCenterIndicator extends StatelessWidget {
  const PlayerPausedCenterIndicator({
    super.key,
    required this.onResume,
    this.compact = false,
    this.uiMode = UiControlMode.touch,
  });

  final VoidCallback onResume;
  final bool compact;
  final UiControlMode uiMode;

  @override
  Widget build(BuildContext context) {
    final hint = uiMode.isTv
        ? '決定キーで再開'
        : (uiMode.isDesktop ? 'クリックで再開' : 'タップで再開');
    return Center(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('player_paused_center_indicator'),
          onTap: onResume,
          borderRadius: BorderRadius.circular(18),
          child: Ink(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white24),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 18 : 26,
              vertical: compact ? 12 : 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: compact ? 52 : 68,
                  height: compact ? 52 : 68,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white54, width: 1.5),
                  ),
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: compact ? 36 : 48,
                  ),
                ),
                SizedBox(height: compact ? 6 : 10),
                Text(
                  '一時停止中',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 14 : 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hint,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: compact ? 11.5 : 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Slide-in borderless card anchored flush to the left or right screen edge for
/// two-step D-pad channel switching during live TV playback.
class LiveChannelSwitchPreviewCard extends StatelessWidget {
  const LiveChannelSwitchPreviewCard({
    super.key,
    required this.direction,
    required this.visible,
    required this.entry,
    this.resolvedProgram,
    this.channelNumber,
    this.channelLogoBytes,
    required this.onTap,
    this.peeking = false,
    this.onPeekTap,
    this.uiMode = UiControlMode.tv,
    this.horizontalInset = 0.0,
    this.onHoverEnter,
    this.onHoverExit,
  });

  final ChannelSwitchDirection direction;
  final bool visible;
  final LiveChannelSwitchEntry? entry;
  final ResolvedLiveSwitchProgram? resolvedProgram;
  final String? channelNumber;
  final Uint8List? channelLogoBytes;
  final VoidCallback? onTap;
  final bool peeking;
  final VoidCallback? onPeekTap;
  final UiControlMode uiMode;
  final double horizontalInset;
  final VoidCallback? onHoverEnter;
  final VoidCallback? onHoverExit;

  @override
  Widget build(BuildContext context) {
    final isNext = direction == ChannelSwitchDirection.next;
    final alignment = isNext ? Alignment.centerRight : Alignment.centerLeft;
    final hiddenOffset = isNext ? const Offset(1.05, 0) : const Offset(-1.05, 0);
    final peekOffset = isNext ? const Offset(0.84, 0) : const Offset(-0.84, 0);
    final data = entry;
    final isPeeking = !visible && peeking && data != null;
    final showCard = visible || isPeeking;
    final targetOffset = visible
        ? Offset.zero
        : (isPeeking ? peekOffset : hiddenOffset);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xD90D1117) : const Color(0xF5FFFFFF);
    final accentColor = isDark ? Colors.amberAccent : const Color(0xFF3949AB);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final metaColor = isDark ? Colors.white70 : const Color(0xFF4B5563);
    final hintColor = isDark ? Colors.white60 : const Color(0xFF6B7280);
    final shadowColor = isDark ? Colors.black54 : Colors.black26;
    final cardKey = ValueKey(
      isNext ? 'live_channel_preview_next' : 'live_channel_preview_previous',
    );
    final timeRange = resolvedProgram != null
        ? resolvedProgram!.broadcastTimeRange
        : data?.broadcastTimeRange;
    final programTitle = resolvedProgram?.programTitle ?? data?.programTitle;
    final parsedProgramTitle = programTitle != null
        ? parseBroadcastTitleBadges(programTitle)
        : null;
    final progressFraction = resolvedProgram?.progressFraction;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !showCard,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalInset),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compactCard =
                  uiMode.isTouch &&
                  (constraints.maxWidth < 520 || constraints.maxHeight < 280);
              final radiusValue = compactCard ? 10.0 : 14.0;
              final cardRadius = isNext
                  ? BorderRadius.only(
                      topLeft: Radius.circular(radiusValue),
                      bottomLeft: Radius.circular(radiusValue),
                    )
                  : BorderRadius.only(
                      topRight: Radius.circular(radiusValue),
                      bottomRight: Radius.circular(radiusValue),
                    );
              final innerPadding = compactCard
                  ? (isNext
                        ? const EdgeInsets.fromLTRB(10, 8, 12, 8)
                        : const EdgeInsets.fromLTRB(12, 8, 10, 8))
                  : (isNext
                        ? const EdgeInsets.fromLTRB(18, 14, 22, 14)
                        : const EdgeInsets.fromLTRB(22, 14, 18, 14));
              final minCardWidth = compactCard ? 156.0 : 260.0;
              final maxCardWidth = compactCard
                  ? math.min(
                      210.0,
                      math.max(minCardWidth, constraints.maxWidth * 0.56),
                    )
                  : 340.0;
              final attrBadges = parsedProgramTitle == null
                  ? const <String>[]
                  : parsedProgramTitle.attributeBadges
                        .take(compactCard ? 3 : 5)
                        .toList(growable: false);
              return ClipRect(
                child: Align(
                  alignment: alignment,
                  child: AnimatedSlide(
                    offset: targetOffset,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: showCard && data != null
                          ? (visible ? 1.0 : 0.94)
                          : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: data == null
                          ? const SizedBox.shrink()
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: alignment,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minWidth: minCardWidth,
                                  maxWidth: maxCardWidth,
                                ),
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  onEnter: (_) => onHoverEnter?.call(),
                                  onExit: (_) => onHoverExit?.call(),
                                  child: GestureDetector(
                                    onTap: visible ? onTap : onPeekTap,
                                    child: Container(
                                      key: cardKey,
                                      decoration: BoxDecoration(
                                        color: progressFraction == null
                                            ? bgColor
                                            : null,
                                        borderRadius: cardRadius,
                                        boxShadow: [
                                          BoxShadow(
                                            color: shadowColor,
                                            blurRadius: compactCard ? 10 : 16,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: ClipRRect(
                                        borderRadius: cardRadius,
                                        child: Stack(
                                          children: [
                                            if (progressFraction != null)
                                              Positioned.fill(
                                                child: LayoutBuilder(
                                                  builder:
                                                      (context, pConstraints) {
                                                    final h =
                                                        pConstraints.maxHeight;
                                                    final p = progressFraction
                                                        .clamp(0.0, 1.0)
                                                        .toDouble();
                                                    final elapsedH = h * p;
                                                    final elapsedColor = isDark
                                                        ? const Color(
                                                            0x9E0D1117,
                                                          )
                                                        : const Color(
                                                            0xCFE8ECF4,
                                                          );
                                                    final remainingBase = isDark
                                                        ? const Color(
                                                            0xEB152036,
                                                          )
                                                        : const Color(
                                                            0xFAFFFFFF,
                                                          );
                                                    final remainingColor =
                                                        Color.alphaBlend(
                                                          accentColor
                                                              .withValues(
                                                                alpha: isDark
                                                                    ? 0.14
                                                                    : 0.10,
                                                              ),
                                                          remainingBase,
                                                        );
                                                    return Stack(
                                                      key: ValueKey(
                                                        isNext
                                                            ? 'live_channel_preview_next_progress'
                                                            : 'live_channel_preview_previous_progress',
                                                      ),
                                                      children: [
                                                        Positioned(
                                                          top: 0,
                                                          left: 0,
                                                          right: 0,
                                                          height: elapsedH,
                                                          child: ColoredBox(
                                                            color: elapsedColor,
                                                          ),
                                                        ),
                                                        Positioned(
                                                          top: elapsedH,
                                                          left: 0,
                                                          right: 0,
                                                          bottom: 0,
                                                          child: ColoredBox(
                                                            color:
                                                                remainingColor,
                                                          ),
                                                        ),
                                                      ],
                                                    );
                                                  },
                                                ),
                                              ),
                                            Padding(
                                              padding: innerPadding,
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      if (!isNext) ...[
                                                        Icon(
                                                          Icons.chevron_left,
                                                          size: compactCard
                                                              ? 13
                                                              : 16,
                                                          color: accentColor,
                                                        ),
                                                        const SizedBox(
                                                          width: 2,
                                                        ),
                                                      ],
                                                      Text(
                                                        isNext
                                                            ? '次のチャンネル'
                                                            : '前のチャンネル',
                                                        style: TextStyle(
                                                          color: accentColor,
                                                          fontSize: compactCard
                                                              ? 10
                                                              : 12,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                        ),
                                                      ),
                                                      if (isNext) ...[
                                                        const SizedBox(
                                                          width: 2,
                                                        ),
                                                        Icon(
                                                          Icons.chevron_right,
                                                          size: compactCard
                                                              ? 13
                                                              : 16,
                                                          color: accentColor,
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  SizedBox(
                                                    height: compactCard ? 4 : 6,
                                                  ),
                                                  Row(
                                                    children: [
                                                      if (channelLogoBytes !=
                                                          null) ...[
                                                        ChannelLogoPlate(
                                                          bytes:
                                                              channelLogoBytes!,
                                                          width: compactCard
                                                              ? 26
                                                              : 38,
                                                          height: compactCard
                                                              ? 15
                                                              : 22,
                                                          darkSurface: isDark,
                                                        ),
                                                        SizedBox(
                                                          width: compactCard
                                                              ? 4
                                                              : 6,
                                                        ),
                                                      ],
                                                      if (channelNumber !=
                                                          null) ...[
                                                        ChannelNumberBadge(
                                                          label: channelNumber!,
                                                          darkSurface: isDark,
                                                          compact: true,
                                                        ),
                                                        SizedBox(
                                                          width: compactCard
                                                              ? 4
                                                              : 6,
                                                        ),
                                                      ],
                                                      Expanded(
                                                        child: Text(
                                                          data.displayChannelName,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            color: titleColor,
                                                            fontSize:
                                                                compactCard
                                                                ? 13
                                                                : 17,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  SizedBox(
                                                    height: compactCard ? 2 : 4,
                                                  ),
                                                  EpgFormattedTitleText(
                                                    parsed: parsedProgramTitle!,
                                                    maxLines: 2,
                                                    badgeScale: compactCard
                                                        ? 0.9
                                                        : 1.05,
                                                    style: TextStyle(
                                                      color: titleColor,
                                                      fontSize: compactCard
                                                          ? 11.5
                                                          : 14,
                                                      height: compactCard
                                                          ? 1.22
                                                          : 1.3,
                                                    ),
                                                  ),
                                                  if (timeRange != null ||
                                                      attrBadges
                                                          .isNotEmpty) ...[
                                                    SizedBox(
                                                      height: compactCard
                                                          ? 2
                                                          : 4,
                                                    ),
                                                    Wrap(
                                                      spacing: 4,
                                                      runSpacing: 2,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        if (timeRange != null)
                                                          Text(
                                                            timeRange,
                                                            style:
                                                                appDateTimeTextStyle(
                                                                  TextStyle(
                                                                    color:
                                                                        metaColor,
                                                                    fontSize:
                                                                        compactCard
                                                                        ? 10
                                                                        : 12,
                                                                  ),
                                                                ),
                                                          ),
                                                        for (final tag
                                                            in attrBadges)
                                                          EpgAttributeMiniBadge(
                                                            label: tag,
                                                            isDark: isDark,
                                                            badgeScale:
                                                                compactCard
                                                                ? 0.85
                                                                : 1.0,
                                                          ),
                                                      ],
                                                    ),
                                                  ],
                                                  SizedBox(
                                                    height: compactCard ? 4 : 8,
                                                  ),
                                                  if (uiMode.isTv)
                                                    Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Text(
                                                          'もう一度 ',
                                                          style: TextStyle(
                                                            color: hintColor,
                                                            fontSize: 11,
                                                          ),
                                                        ),
                                                        if (isNext)
                                                          Icon(
                                                            Icons.play_arrow,
                                                            size: 12,
                                                            color: hintColor,
                                                          )
                                                        else
                                                          Transform.flip(
                                                            flipX: true,
                                                            child: Icon(
                                                              Icons.play_arrow,
                                                              size: 12,
                                                              color: hintColor,
                                                            ),
                                                          ),
                                                        Text(
                                                          ' / 決定 で切替',
                                                          style: TextStyle(
                                                            color: hintColor,
                                                            fontSize: 11,
                                                          ),
                                                        ),
                                                      ],
                                                    )
                                                  else
                                                    Text(
                                                      uiMode.isDesktop
                                                          ? 'クリックで切替'
                                                          : 'タップまたはもう一度スワイプで切替',
                                                      style: TextStyle(
                                                        color: hintColor,
                                                        fontSize: compactCard
                                                            ? 9.5
                                                            : 11,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

String _formatDurationHoursMinutes(Duration duration) {
  final totalMinutes = duration.inMinutes.clamp(0, 99 * 60 + 59);
  final hours = (totalMinutes ~/ 60).toString().padLeft(2, '0');
  final minutes = (totalMinutes % 60).toString().padLeft(2, '0');
  return '($hours時間$minutes分)';
}

/// Formats `HH:mm-HH:mm (HH時間MM分)` for the torne-style channel switching
/// interstitial from explicit [start]/[end] timestamps or a `HH:mm–HH:mm` label.
String? formatLiveSwitchingTimeRange({
  DateTime? start,
  DateTime? end,
  String? fallbackTimeRange,
}) {
  if (start != null && end != null && end.isAfter(start)) {
    final range = '${formatTimeJst(start)}-${formatTimeJst(end)}';
    return '$range ${_formatDurationHoursMinutes(end.difference(start))}';
  }
  final raw = fallbackTimeRange?.trim();
  if (raw == null || raw.isEmpty) return null;
  final match = RegExp(
    r'(\d{1,2}):(\d{2})\s*[-–〜~]\s*(\d{1,2}):(\d{2})',
  ).firstMatch(raw);
  if (match == null) return raw;
  final sh = int.parse(match.group(1)!).clamp(0, 23);
  final sm = int.parse(match.group(2)!).clamp(0, 59);
  final eh = int.parse(match.group(3)!).clamp(0, 23);
  final em = int.parse(match.group(4)!).clamp(0, 59);
  final startMin = sh * 60 + sm;
  var endMin = eh * 60 + em;
  if (endMin <= startMin) endMin += 24 * 60;
  final shStr = sh.toString().padLeft(2, '0');
  final smStr = sm.toString().padLeft(2, '0');
  final ehStr = eh.toString().padLeft(2, '0');
  final emStr = em.toString().padLeft(2, '0');
  return '$shStr:$smStr-$ehStr:$emStr '
      '${_formatDurationHoursMinutes(Duration(minutes: endMin - startMin))}';
}

/// Snapshot metadata shown on [LiveSwitchingChannelOverlay] while switching channels.
@immutable
class LiveSwitchingChannelMeta {
  const LiveSwitchingChannelMeta({
    required this.channelName,
    this.channelNumber,
    this.channelLogoBytes,
    this.programTitle,
    this.timeRangeWithDuration,
  });

  final String channelName;
  final String? channelNumber;
  final Uint8List? channelLogoBytes;
  final String? programTitle;
  final String? timeRangeWithDuration;
}

/// Centered torne-style black channel switching screen showing logo plate,
/// 3-digit channel number, channel name, programme title, and broadcast duration.
class LiveSwitchingChannelOverlay extends StatelessWidget {
  const LiveSwitchingChannelOverlay({super.key, required this.meta});

  final LiveSwitchingChannelMeta meta;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 520;
    final hasLogo =
        meta.channelLogoBytes != null && meta.channelLogoBytes!.isNotEmpty;
    final hasNumber =
        meta.channelNumber != null && meta.channelNumber!.trim().isNotEmpty;
    final hasTitle =
        meta.programTitle != null && meta.programTitle!.trim().isNotEmpty;
    final hasTime =
        meta.timeRangeWithDuration != null &&
        meta.timeRangeWithDuration!.trim().isNotEmpty;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (hasLogo) ...[
                    ChannelLogoPlate(
                      bytes: meta.channelLogoBytes!,
                      width: 32,
                      height: 18,
                      darkSurface: true,
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (hasNumber) ...[
                    Text(
                      meta.channelNumber!.trim(),
                      style: appChannelNumberTextStyle(
                        const TextStyle(color: Colors.white, fontSize: 15),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      meta.channelName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: appChannelNameTextStyle(
                        const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                  ),
                ],
              ),
              if (hasTitle) ...[
                const SizedBox(height: 14),
                BroadcastTitleLine(
                  rawTitle: meta.programTitle!,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 18 : 21,
                    height: 1.3,
                  ),
                  maxLines: 2,
                  darkSurface: true,
                  textAlign: TextAlign.center,
                  mainAxisAlignment: MainAxisAlignment.center,
                ),
              ],
              if (hasTime) ...[
                const SizedBox(height: 10),
                Text(
                  meta.timeRangeWithDuration!,
                  textAlign: TextAlign.center,
                  style: appDateTimeTextStyle(
                    const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white54,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// High-contrast button style for [PlayerOsdButtonBar] items so D-pad focus is
/// immediately visible over video playback.
ButtonStyle osdButtonStyle() {
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return Colors.amberAccent;
      }
      return Colors.white12;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return Colors.black;
      }
      return Colors.white;
    }),
    iconColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return Colors.black;
      }
      return Colors.white;
    }),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return const BorderSide(color: Colors.white, width: 2.5);
      }
      return const BorderSide(color: Colors.white38);
    }),
    elevation: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused) ? 4 : 0,
    ),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed)) return Colors.white24;
      return Colors.transparent;
    }),
  );
}

/// Label for the OSD button that dismisses only the OSD menu bar.
const String playerOsdCloseMenuLabel = 'メニューを閉じる';

/// Seekable demuxer cache bounds reported by mpv `demuxer-cache-state`.
class LiveDemuxerCacheRange {
  const LiveDemuxerCacheRange({
    required this.startSeconds,
    required this.endSeconds,
    this.cacheDurationSeconds,
    this.liveEdgeSeconds,
    this.earliestStartSeconds,
    this.fwBytes,
    this.eof = false,
  });

  final double startSeconds;
  final double endSeconds;
  final double? cacheDurationSeconds;
  final double? liveEdgeSeconds;
  final double? earliestStartSeconds;
  final int? fwBytes;
  final bool eof;

  double get spanSeconds => math.max(0.0, endSeconds - startSeconds);
}

double? _jsonFiniteDouble(Object? raw) {
  final double? value;
  if (raw is num) {
    value = raw.toDouble();
  } else if (raw is String) {
    value = double.tryParse(raw);
  } else {
    value = null;
  }
  return (value != null && value.isFinite) ? value : null;
}

/// Extracts `cache-duration` (in seconds) from mpv's JSON `demuxer-cache-state`
/// property, or returns `null` when unavailable or unparseable.
double? parseDemuxerCacheStateDuration(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) return null;
    final value = _jsonFiniteDouble(decoded['cache-duration']);
    if (value == null || value < 0) return null;
    return value;
  } catch (_) {
    return null;
  }
}

/// Extracts active `seekable-ranges` `[startSeconds, endSeconds]` and optional
/// `cache-duration` from mpv's JSON `demuxer-cache-state`.
LiveDemuxerCacheRange? parseDemuxerCacheStateRange(
  String raw, {
  double? currentPosSeconds,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) return null;
    final rawCacheDur = _jsonFiniteDouble(decoded['cache-duration']);
    final cacheDur =
        (rawCacheDur != null && rawCacheDur >= 0) ? rawCacheDur : null;
    final rawFwBytes = decoded['fw-bytes'];
    final fwBytes = rawFwBytes is num && rawFwBytes.isFinite
        ? rawFwBytes.toInt()
        : null;
    final eof = decoded['eof'] == true;
    final rawRanges = decoded['seekable-ranges'];
    if (rawRanges is! List || rawRanges.isEmpty) return null;
    final ranges = <({double start, double end})>[];
    for (final item in rawRanges) {
      if (item is! Map) continue;
      final start = _jsonFiniteDouble(item['start']);
      final end = _jsonFiniteDouble(item['end']);
      if (start == null || end == null || end < start) continue;
      ranges.add((start: start, end: end));
    }
    if (ranges.isEmpty) return null;
    var earliestStart = ranges.first.start;
    var latestEnd = ranges.first.end;
    for (final r in ranges) {
      if (r.start < earliestStart) earliestStart = r.start;
      if (r.end > latestEnd) latestEnd = r.end;
    }
    if (currentPosSeconds != null && currentPosSeconds.isFinite) {
      for (final r in ranges) {
        if (currentPosSeconds >= r.start - 1.0 &&
            currentPosSeconds <= r.end + 1.0) {
          return LiveDemuxerCacheRange(
            startSeconds: r.start,
            endSeconds: r.end,
            cacheDurationSeconds: cacheDur,
            liveEdgeSeconds: latestEnd,
            earliestStartSeconds: earliestStart,
            fwBytes: fwBytes,
            eof: eof,
          );
        }
      }
    }
    final chosen = ranges.last;
    return LiveDemuxerCacheRange(
      startSeconds: chosen.start,
      endSeconds: chosen.end,
      cacheDurationSeconds: cacheDur,
      liveEdgeSeconds: latestEnd,
      earliestStartSeconds: earliestStart,
      fwBytes: fwBytes,
      eof: eof,
    );
  } catch (_) {
    return null;
  }
}

/// Computes a clamped timeshift seek target inside the buffered live cache
/// `[cacheStartSeconds, cacheEndSeconds]` and reports whether the target hits
/// the cache head or reaches the live edge.
({double targetSeconds, bool hitStart, bool reachedLiveEdge})
resolveLiveTimeshiftSeekTarget({
  required double currentPosSeconds,
  required double deltaSeconds,
  required double cacheStartSeconds,
  required double cacheEndSeconds,
  double startMarginSeconds = 0.5,
  double liveEdgeMarginSeconds = 0.5,
  double liveEdgeSnapThresholdSeconds = 1.5,
}) {
  final minTarget = math.min(
    cacheEndSeconds,
    cacheStartSeconds + startMarginSeconds,
  );
  final maxTarget = math.max(
    minTarget,
    cacheEndSeconds - liveEdgeMarginSeconds,
  );
  final desired = currentPosSeconds + deltaSeconds;
  final target = desired.clamp(minTarget, maxTarget).toDouble();
  final hitStart = deltaSeconds < 0 && desired <= minTarget + 0.05;
  final reachedLiveEdge =
      deltaSeconds > 0 &&
      (cacheEndSeconds - target) <= liveEdgeSnapThresholdSeconds;
  return (
    targetSeconds: target,
    hitStart: hitStart,
    reachedLiveEdge: reachedLiveEdge,
  );
}

/// Resolves the live playback position inside mpv's `seekable-ranges` coordinate
/// space, preferring `playback-time` when `demuxer-start-time` shifts PTS away
/// from `0`, and falling back to `time-pos` or [fallbackSeconds].
double resolveLiveCacheCoordinatePos({
  required double? playbackTimeSeconds,
  required double? timePosSeconds,
  required double cacheStartSeconds,
  required double cacheEndSeconds,
  required double fallbackSeconds,
}) {
  bool inRange(double? v) =>
      v != null &&
      v.isFinite &&
      v >= cacheStartSeconds - 5.0 &&
      v <= cacheEndSeconds + 5.0;
  if (inRange(playbackTimeSeconds)) return playbackTimeSeconds!;
  if (inRange(timePosSeconds)) return timePosSeconds!;
  if (playbackTimeSeconds != null && playbackTimeSeconds.isFinite) {
    return playbackTimeSeconds;
  }
  if (timePosSeconds != null && timePosSeconds.isFinite) {
    return timePosSeconds;
  }
  return fallbackSeconds;
}

/// Immediately clamps an accumulated D-pad rewind/forward delta against the
/// currently buffered `[cacheStartSeconds, cacheEndSeconds]` window so rapid or
/// long-held presses never run past playable cache bounds.
({double clampedDelta, bool hitStart, bool hitEnd, bool hasCache})
clampLivePendingSeekDelta({
  required double basePosSeconds,
  required double desiredDeltaSeconds,
  required double? cacheStartSeconds,
  required double? cacheEndSeconds,
  double startMarginSeconds = 1.0,
  double liveEdgeMarginSeconds = 0.5,
}) {
  if (cacheStartSeconds == null ||
      cacheEndSeconds == null ||
      !cacheStartSeconds.isFinite ||
      !cacheEndSeconds.isFinite ||
      (cacheEndSeconds - cacheStartSeconds) <
          (startMarginSeconds + liveEdgeMarginSeconds + 0.5)) {
    return (
      clampedDelta: 0.0,
      hitStart: desiredDeltaSeconds < 0,
      hitEnd: desiredDeltaSeconds > 0,
      hasCache: false,
    );
  }
  final minTarget = cacheStartSeconds + startMarginSeconds;
  final maxTarget = math.max(minTarget, cacheEndSeconds - liveEdgeMarginSeconds);
  final desiredTarget = basePosSeconds + desiredDeltaSeconds;
  final clampedTarget = desiredTarget.clamp(minTarget, maxTarget).toDouble();
  return (
    clampedDelta: clampedTarget - basePosSeconds,
    hitStart: desiredDeltaSeconds < 0 && desiredTarget <= minTarget + 0.05,
    hitEnd: desiredDeltaSeconds > 0 && desiredTarget >= maxTarget - 0.05,
    hasCache: true,
  );
}

/// Returns whether the 1-second OSD clock timer should poll mpv cache bounds.
bool shouldPollLiveCacheOnOsdTick({
  required bool live,
  required bool osdOpen,
  required bool switchingChannel,
  required bool conflictHandled,
  required bool catchUpMonitorActive,
  bool initialPlaybackStarted = true,
  bool buffering = false,
}) =>
    live &&
    osdOpen &&
    initialPlaybackStarted &&
    !buffering &&
    !switchingChannel &&
    !conflictHandled &&
    !catchUpMonitorActive;

/// Merges [primary] EPG events with non-overlapping [fallback] history
/// entries so programme metadata observed earlier stays available on rewind.
List<EpgEvent> mergeLiveProgramEventLists(
  List<EpgEvent> primary,
  List<EpgEvent> fallback,
) {
  if (fallback.isEmpty) return primary;
  if (primary.isEmpty) return fallback;
  final merged = List<EpgEvent>.of(primary);
  for (final fb in fallback) {
    final overlaps = primary.any(
      (p) => fb.start.isBefore(p.end) && fb.end.isAfter(p.start),
    );
    if (!overlaps) {
      merged.add(fb);
    }
  }
  merged.sort((a, b) => a.start.compareTo(b.start));
  return merged;
}

int? _roundedCacheSpanSeconds(double? start, double? end) {
  if (start == null || end == null || !start.isFinite || !end.isFinite) {
    return null;
  }
  return math.max(0.0, end - start).round();
}

/// Returns whether any displayed live cache bound, playback position,
/// rewindable duration, or lag readout changed enough to warrant a rebuild.
bool hasLiveCacheRangeDisplayChanged({
  double? prevStart,
  double? prevEnd,
  double? prevPos,
  double? nextStart,
  double? nextEnd,
  double? nextPos,
}) {
  if (prevStart?.floor() != nextStart?.floor() ||
      prevEnd?.floor() != nextEnd?.floor() ||
      prevPos?.floor() != nextPos?.floor()) {
    return true;
  }
  if (_roundedCacheSpanSeconds(prevStart, prevEnd) !=
      _roundedCacheSpanSeconds(nextStart, nextEnd)) {
    return true;
  }
  if (_roundedCacheSpanSeconds(prevPos, prevEnd) !=
      _roundedCacheSpanSeconds(nextPos, nextEnd)) {
    return true;
  }
  return false;
}

/// Computes the active live playback delay (in seconds behind the live edge).
///
/// When [streamEpoch] and [now] are provided alongside a finite
/// [effectivePosSeconds], delay is measured directly against the fixed stream
/// epoch so paused playback stays locked on the paused programme even if mpv's
/// cache end stalls at buffer capacity or EOS.
double resolveLivePlaybackLagSeconds({
  required bool liveDelayedByPause,
  double? cacheStartSeconds,
  double? cacheEndSeconds,
  double? liveEdgeSeconds,
  double? effectivePosSeconds,
  double fallbackLagSeconds = 0.0,
  DateTime? streamEpoch,
  DateTime? now,
  double? bufferedAheadSeconds,
  bool isScrubbing = false,
}) {
  if (!liveDelayedByPause) return 0.0;
  if (streamEpoch != null &&
      now != null &&
      effectivePosSeconds != null &&
      effectivePosSeconds.isFinite) {
    final fromEpoch = streamEpoch.add(
      Duration(milliseconds: (effectivePosSeconds * 1000).round()),
    );
    final diff = now.difference(fromEpoch);
    if (diff >= const Duration(seconds: -10) &&
        diff <= const Duration(hours: 12)) {
      return math.max(0.0, diff.inMilliseconds / 1000.0);
    }
  }
  final effectiveLiveEdge = liveEdgeSeconds ?? cacheEndSeconds;
  final rewindableRaw =
      (cacheStartSeconds != null &&
          effectiveLiveEdge != null &&
          cacheStartSeconds.isFinite &&
          effectiveLiveEdge.isFinite &&
          effectiveLiveEdge > cacheStartSeconds)
      ? (effectiveLiveEdge - cacheStartSeconds)
      : 0.0;
  if (effectiveLiveEdge != null &&
      effectivePosSeconds != null &&
      effectiveLiveEdge.isFinite &&
      effectivePosSeconds.isFinite &&
      effectivePosSeconds <= effectiveLiveEdge + 5.0 &&
      (cacheStartSeconds == null ||
          !cacheStartSeconds.isFinite ||
          effectivePosSeconds >= cacheStartSeconds - 5.0)) {
    final rangeLag = (effectiveLiveEdge - effectivePosSeconds)
        .clamp(0.0, rewindableRaw > 0 ? rewindableRaw : double.infinity)
        .toDouble();
    if (!isScrubbing &&
        bufferedAheadSeconds != null &&
        bufferedAheadSeconds.isFinite &&
        bufferedAheadSeconds > rangeLag) {
      return math.max(rangeLag, bufferedAheadSeconds);
    }
    return rangeLag;
  }
  return math.max(0.0, fallbackLagSeconds);
}

/// Maps wall clock [now] and playback [lagSeconds] to the broadcast timestamp
/// of the video frame currently playing.
DateTime resolveLivePlaybackClock({
  required DateTime now,
  required double lagSeconds,
  DateTime? streamEpoch,
  double? effectivePosSeconds,
  bool liveDelayedByPause = true,
}) {
  if (!liveDelayedByPause) return now;
  if (streamEpoch != null &&
      effectivePosSeconds != null &&
      effectivePosSeconds.isFinite) {
    final fromEpoch = streamEpoch.add(
      Duration(milliseconds: (effectivePosSeconds * 1000).round()),
    );
    final diff = now.difference(fromEpoch);
    if (diff >= const Duration(seconds: -10) &&
        diff <= const Duration(hours: 12)) {
      return fromEpoch.isAfter(now) ? now : fromEpoch;
    }
  }
  if (!lagSeconds.isFinite || lagSeconds <= 0.5) return now;
  return now.subtract(Duration(milliseconds: (lagSeconds * 1000).round()));
}

/// Computes total Niconico Jikkyo delay seconds for live playback so comments
/// stay aligned with the video timeline even when a Live buffer delay (e.g.
/// 15s / 30s / 60s) is active.
///
/// While [liveDelayedByPause] is `true`, `effectivePlaybackClock` already
/// includes the full offset from the live edge (configured buffer plus any
/// pause/rewind lag), so only [baseLiveDelaySeconds] is returned to avoid
/// double-subtracting.
int resolveLiveJikkyoDelaySeconds({
  required int baseLiveDelaySeconds,
  required bool liveDelayedByPause,
  required int configuredLiveBufferSeconds,
  double? bufferedAheadSeconds,
}) {
  if (liveDelayedByPause || configuredLiveBufferSeconds <= 0) {
    return baseLiveDelaySeconds;
  }
  final configured = configuredLiveBufferSeconds.toDouble();
  final measured = bufferedAheadSeconds;
  final effectiveBufferDelay =
      (measured != null && measured.isFinite && measured > configured)
      ? math.min(measured, configured + 5.0).round()
      : configuredLiveBufferSeconds;
  return baseLiveDelaySeconds + effectiveBufferDelay;
}

/// Computes the wall-clock broadcast timestamp for Niconico Jikkyo during
/// chase playback (`recordingStartedAt + playbackPosition`), clamped to [now].
DateTime resolveChaseJikkyoPlaybackClock({
  required DateTime now,
  required DateTime? recordingStartedAt,
  required Duration playbackPosition,
}) {
  if (recordingStartedAt == null) return now;
  final computed = recordingStartedAt.add(playbackPosition);
  return computed.isAfter(now) ? now : computed;
}

/// Returns `true` when cached live EPG data in the player has exceeded [maxAge]
/// and should be silently refreshed on OSD open.
bool shouldRefreshPlayerLiveGuide({
  required DateTime? lastUpdatedAt,
  required DateTime now,
  Duration maxAge = const Duration(minutes: 10),
}) =>
    lastUpdatedAt != null && now.difference(lastUpdatedAt) >= maxAge;

/// Combined state for the single programme-total progress / timeshift bar,
/// mapping the real-time live edge, earliest rewindable cache position, and
/// active playback/seek cursor onto `[0.0, 1.0]`.
class LiveTimeshiftBarState {
  const LiveTimeshiftBarState({
    required this.liveEdgeFraction,
    required this.playableStartFraction,
    required this.playbackFraction,
    required this.rewindableSeconds,
    required this.lagSeconds,
    required this.isTimeshifting,
    required this.usesProgramTimeline,
  });

  final double liveEdgeFraction;
  final double playableStartFraction;
  final double playbackFraction;
  final int rewindableSeconds;
  final int lagSeconds;
  final bool isTimeshifting;
  final bool usesProgramTimeline;
}

/// Maps [info], cache bounds `[cacheStartSeconds, cacheEndSeconds]`, and
/// [effectivePosSeconds] at [now] onto a single unified [LiveTimeshiftBarState].
LiveTimeshiftBarState resolveLiveTimeshiftBarState({
  required LiveOsdProgramInfo? info,
  required DateTime now,
  double? cacheStartSeconds,
  double? cacheEndSeconds,
  double? liveEdgeSeconds,
  double? effectivePosSeconds,
  double fallbackLagSeconds = 0.0,
  required bool liveDelayedByPause,
  DateTime? streamEpoch,
  double? bufferedAheadSeconds,
  bool isScrubbing = false,
}) {
  final effectiveLiveEdge = liveEdgeSeconds ?? cacheEndSeconds;
  final rewindableRaw =
      (cacheStartSeconds != null &&
          effectiveLiveEdge != null &&
          cacheStartSeconds.isFinite &&
          effectiveLiveEdge.isFinite &&
          effectiveLiveEdge > cacheStartSeconds)
      ? (effectiveLiveEdge - cacheStartSeconds)
      : 0.0;
  final rawLag = resolveLivePlaybackLagSeconds(
    liveDelayedByPause: liveDelayedByPause,
    cacheStartSeconds: cacheStartSeconds,
    cacheEndSeconds: cacheEndSeconds,
    liveEdgeSeconds: liveEdgeSeconds,
    effectivePosSeconds: effectivePosSeconds,
    fallbackLagSeconds: fallbackLagSeconds,
    streamEpoch: streamEpoch,
    now: now,
    bufferedAheadSeconds: bufferedAheadSeconds,
    isScrubbing: isScrubbing,
  );

  final start = info?.currentStart;
  final end = info?.currentEnd;
  final double liveEdgeFrac;
  final double playableStartFrac;
  final double playbackFrac;
  final bool usesProgramTimeline;

  if (start != null && end != null && end.isAfter(start)) {
    final totalSec = end.difference(start).inMilliseconds / 1000.0;
    final elapsedSec = now.difference(start).inMilliseconds / 1000.0;
    liveEdgeFrac = (elapsedSec / totalSec).clamp(0.0, 1.0).toDouble();
    final effectiveWindow = math.max(rewindableRaw, rawLag);
    playableStartFrac = ((elapsedSec - effectiveWindow) / totalSec)
        .clamp(0.0, liveEdgeFrac)
        .toDouble();
    playbackFrac = ((elapsedSec - rawLag) / totalSec)
        .clamp(playableStartFrac, liveEdgeFrac)
        .toDouble();
    usesProgramTimeline = true;
  } else {
    liveEdgeFrac = 1.0;
    playableStartFrac = 0.0;
    final denom = math.max(rewindableRaw, rawLag);
    playbackFrac = denom > 0.5
        ? (1.0 - (rawLag / denom)).clamp(0.0, 1.0).toDouble()
        : 1.0;
    usesProgramTimeline = false;
  }

  return LiveTimeshiftBarState(
    liveEdgeFraction: liveEdgeFrac,
    playableStartFraction: playableStartFrac,
    playbackFraction: playbackFrac,
    rewindableSeconds: math.max(0, rewindableRaw.round()),
    lagSeconds: math.max(0, rawLag.round()),
    isTimeshifting: liveDelayedByPause,
    usesProgramTimeline: usesProgramTimeline,
  );
}

/// Returns `true` only once the initial playback has genuinely started and
/// exited mpv's initial pre-buffer pause after reaching [preBufferTargetSeconds]
/// (or filling the demuxer byte budget via [cacheFull]).
bool shouldLatchInitialPlaybackStarted({
  required bool hasVideoFrame,
  required bool playingNow,
  required bool buffering,
  Duration? positionAtFirstFrame,
  Duration currentPosition = Duration.zero,
  int preBufferTargetSeconds = 0,
  double preBufferCurrentSeconds = 0.0,
  bool cacheFull = false,
}) {
  if (!hasVideoFrame || !playingNow) return false;
  if (preBufferTargetSeconds > 0) {
    if (cacheFull) return true;
    return preBufferCurrentSeconds >= (preBufferTargetSeconds - 0.5);
  }
  if (!buffering) return true;
  if (positionAtFirstFrame != null &&
      currentPosition - positionAtFirstFrame >= const Duration(seconds: 1)) {
    return true;
  }
  return false;
}

String _formatOverlaySeconds(int seconds) {
  if (seconds <= 0) return '0秒';
  final min = seconds ~/ 60;
  final sec = seconds % 60;
  if (min > 0 && sec > 0) return '$min分$sec秒';
  if (min > 0) return '$min分';
  return '$sec秒';
}

/// Live programme progress and next-programme summary rendered inside the OSD.
class LiveOsdProgramInfo {
  const LiveOsdProgramInfo({
    required this.currentTitle,
    this.currentStart,
    this.currentEnd,
    this.progress,
    this.remainingMinutes,
    this.nextTitle,
    this.nextStart,
    this.nextEnd,
    this.currentEvent,
  });

  final String currentTitle;
  final DateTime? currentStart;
  final DateTime? currentEnd;
  final double? progress;
  final int? remainingMinutes;
  final String? nextTitle;
  final DateTime? nextStart;
  final DateTime? nextEnd;
  final EpgEvent? currentEvent;

  String? get currentTimeRange => (currentStart != null && currentEnd != null)
      ? '${formatTimeJst(currentStart!)}–${formatTimeJst(currentEnd!)}'
      : null;

  String? get nextTimeRange => (nextStart != null && nextEnd != null)
      ? '${formatTimeJst(nextStart!)}–${formatTimeJst(nextEnd!)}'
      : null;
}

/// Resolves the active live programme, its broadcast-time progress ratio, and
/// the upcoming programme from cached/loaded EPG events for [now].
LiveOsdProgramInfo resolveLiveOsdProgramInfo({
  required LiveChannel channel,
  required List<EpgEvent> guideEvents,
  required DateTime now,
}) {
  final sorted = sortEpgEventsByStart(guideEvents);
  final currentEv = findActiveEpgEvent(sorted, now);

  final fallbackTitle = channel.programTitle.trim().isNotEmpty
      ? channel.programTitle.trim()
      : (channel.channelName?.trim() ?? '');
  final currentTitle = (currentEv?.title?.trim().isNotEmpty == true)
      ? currentEv!.title!.trim()
      : fallbackTitle;
  final currentStart = currentEv?.start ?? channel.programStart;
  final currentEnd = currentEv?.end ?? channel.programEnd;

  double? progress;
  int? remainingMinutes;
  if (currentStart != null &&
      currentEnd != null &&
      currentEnd.isAfter(currentStart)) {
    final totalMs = currentEnd.difference(currentStart).inMilliseconds;
    final elapsedMs = now.difference(currentStart).inMilliseconds;
    progress = (elapsedMs / totalMs).clamp(0.0, 1.0).toDouble();
    final remSec = currentEnd.difference(now).inSeconds;
    remainingMinutes = remSec <= 0 ? 0 : ((remSec + 59) ~/ 60);
  }

  EpgEvent? nextEv;
  final anchorEnd = currentEnd;
  for (final ev in sorted) {
    final evTitle = ev.title?.trim() ?? '';
    if (evTitle.isEmpty || !ev.end.isAfter(now)) continue;
    if (currentEv != null &&
        ev.eventId == currentEv.eventId &&
        ev.start == currentEv.start) {
      continue;
    }
    if (currentEv != null) {
      if (!ev.start.isBefore(
        currentEv.end.subtract(const Duration(minutes: 1)),
      )) {
        nextEv = ev;
        break;
      }
    } else if (anchorEnd != null) {
      if (!ev.start.isBefore(
        anchorEnd.subtract(const Duration(minutes: 1)),
      )) {
        nextEv = ev;
        break;
      }
    } else if (ev.start.isAfter(now)) {
      nextEv = ev;
      break;
    }
  }

  return LiveOsdProgramInfo(
    currentTitle: currentTitle,
    currentStart: currentStart,
    currentEnd: currentEnd,
    progress: progress,
    remainingMinutes: remainingMinutes,
    nextTitle: nextEv?.title?.trim(),
    nextStart: nextEv?.start,
    nextEnd: nextEv?.end,
    currentEvent: currentEv,
  );
}

/// On-demand resolved content for the in-player OSD programme detail overlay.
class ResolvedProgramDetail {
  const ResolvedProgramDetail({
    required this.title,
    this.meta,
    this.body,
    this.programEnd,
    this.identityKey,
  });

  final String title;
  final String? meta;
  final String? body;
  final DateTime? programEnd;
  final String? identityKey;

  bool get hasBody => body != null && body!.trim().isNotEmpty;
}

/// Formats full programme detail text from an [EpgEvent] for the OSD viewer.
String? formatEpgEventDetailBody(EpgEvent event) {
  final sections = <String>[];
  final short = event.shortText?.trim() ?? '';
  final desc = event.description?.trim() ?? '';
  if (short.isNotEmpty &&
      (desc.isEmpty || (desc != short && !desc.startsWith(short)))) {
    sections.add(short);
  }
  if (desc.isNotEmpty) {
    sections.add('【番組内容】\n$desc');
  }
  final cast = event.cast?.trim() ?? '';
  if (cast.isNotEmpty) {
    sections.add('【出演者】\n$cast');
  }
  for (final item in event.extendedItems) {
    final val = item.value.trim();
    if (val.isEmpty) continue;
    final label = item.label.trim();
    sections.add(label.isNotEmpty ? '【$label】\n$val' : val);
  }
  final ext = event.extendedText?.trim() ?? '';
  if (ext.isNotEmpty) {
    sections.add(ext);
  }
  return sections.isEmpty ? null : sections.join('\n\n');
}

/// Formats single-line detail metadata (channel, broadcast range, genre) for
/// a [LiveChannel] snapshot.
String? formatLiveChannelDetailMeta(LiveChannel channel) {
  final parts = <String>[];
  final channelName = channel.channelName?.trim() ?? '';
  if (channelName.isNotEmpty) parts.add(channelName);
  final start = channel.programStart;
  final end = channel.programEnd;
  if (start != null && end != null) {
    parts.add('${formatDateTimeWithWeekdayJst(start)}–${formatTimeJst(end)}');
  }
  final genre = channel.genre?.trim() ?? '';
  if (genre.isNotEmpty) parts.add(genre);
  return parts.isEmpty ? null : parts.join(' ・ ');
}

/// Resolves programme detail metadata and body for a live broadcast at [now] on
/// demand, using the active EPG event when available and never leaking an
/// earlier programme's [fallbackBody] into a new event that lacks descriptions.
ResolvedProgramDetail resolveLiveProgramDetail({
  required LiveChannel channel,
  required List<EpgEvent> guideEvents,
  required DateTime now,
  String? fallbackTitle,
  String? fallbackMeta,
  String? fallbackBody,
}) {
  final info = resolveLiveOsdProgramInfo(
    channel: channel,
    guideEvents: guideEvents,
    now: now,
  );
  final currentEv = info.currentEvent;
  if (currentEv != null) {
    final evTitle = (currentEv.title ?? '').trim();
    final title = evTitle.isNotEmpty
        ? evTitle
        : (info.currentTitle.isNotEmpty
            ? info.currentTitle
            : (fallbackTitle ?? ''));
    final sameAsChannel =
        channel.programStart != null &&
        channel.programEnd != null &&
        channel.programStart!.isAtSameMomentAs(currentEv.start) &&
        channel.programEnd!.isAtSameMomentAs(currentEv.end);
    final channelName = channel.channelName?.trim() ?? '';
    final genre =
        epgGenreLabel(currentEv.genreLevel1) ??
        (sameAsChannel ? channel.genre?.trim() : null) ??
        '';
    final metaParts = <String>[
      if (channelName.isNotEmpty) channelName,
      '${formatDateTimeWithWeekdayJst(currentEv.start)}–'
          '${formatTimeJst(currentEv.end)}',
      if (genre.isNotEmpty) genre,
    ];
    final epgBody = formatEpgEventDetailBody(currentEv);
    final channelBody = formatProgramDetailBody(
      description: channel.description,
      longDescription: channel.longDescription,
    );
    final body =
        epgBody ?? (sameAsChannel ? (channelBody ?? fallbackBody) : null);
    return ResolvedProgramDetail(
      title: title,
      meta: metaParts.isEmpty ? null : metaParts.join(' ・ '),
      body: body,
      programEnd: currentEv.end,
      identityKey:
          'epg:${currentEv.eventId}:${currentEv.start.millisecondsSinceEpoch}',
    );
  }

  final channelBody = formatProgramDetailBody(
    description: channel.description,
    longDescription: channel.longDescription,
  );
  final channelMeta = formatLiveChannelDetailMeta(channel);
  final chTitle = channel.programTitle.trim();
  final chName = channel.channelName?.trim() ?? '';
  final resolvedTitle = chTitle.isNotEmpty
      ? chTitle
      : ((fallbackTitle?.trim().isNotEmpty ?? false)
          ? fallbackTitle!.trim()
          : chName);
  final chEnd = channel.programEnd;
  return ResolvedProgramDetail(
    title: resolvedTitle,
    meta: channelMeta ?? fallbackMeta,
    body: channelBody ?? fallbackBody,
    programEnd: (chEnd != null && chEnd.isAfter(now)) ? chEnd : null,
    identityKey:
        'ch:${channel.programStart?.millisecondsSinceEpoch ?? 0}:'
        '${channel.programEnd?.millisecondsSinceEpoch ?? 0}:'
        '${channel.programTitle}',
  );
}

/// Returns whether an open live programme detail panel has crossed a programme
/// boundary and should auto-close so reopening loads the new programme.
bool shouldCloseLiveDetailOnBoundary({
  required DateTime now,
  DateTime? openedProgramEnd,
  String? openedIdentityKey,
  required LiveOsdProgramInfo currentInfo,
}) {
  if (openedProgramEnd != null && !now.isBefore(openedProgramEnd)) {
    return true;
  }
  if (openedIdentityKey != null &&
      openedIdentityKey.startsWith('epg:') &&
      currentInfo.currentEvent != null) {
    final ev = currentInfo.currentEvent!;
    final curKey = 'epg:${ev.eventId}:${ev.start.millisecondsSinceEpoch}';
    if (curKey != openedIdentityKey) return true;
  }
  return false;
}

/// Minimum interval between OSD buffer-badge text refreshes while the OSD is open.
const Duration playerOsdBufferBadgeRefreshInterval = Duration(seconds: 3);

/// Returns whether the OSD buffer badge display should snapshot a new value.
bool shouldRefreshOsdBufferBadge({
  required DateTime? lastUpdatedAt,
  required DateTime now,
  required int displayedSeconds,
  required int actualSeconds,
}) {
  if (lastUpdatedAt == null) return true;
  if (displayedSeconds <= 0 && actualSeconds > 0) return true;
  return now.difference(lastUpdatedAt) >= playerOsdBufferBadgeRefreshInterval;
}

/// Computes soft wide centered shadows for [PlayerOsdClockOverlay], tuned lighter
/// and broader than subtitle [SubtitleEdgeStyle.thickShadow].
List<Shadow> resolveOsdClockTextShadows(double fontSize) {
  return [
    Shadow(
      color: const Color(0xCC000000),
      offset: Offset.zero,
      blurRadius: (fontSize * 0.16).clamp(4.0, 9.0).toDouble(),
    ),
    Shadow(
      color: const Color(0xA6000000),
      offset: Offset.zero,
      blurRadius: (fontSize * 0.34).clamp(8.0, 18.0).toDouble(),
    ),
    Shadow(
      color: const Color(0x80000000),
      offset: Offset.zero,
      blurRadius: (fontSize * 0.58).clamp(14.0, 30.0).toDouble(),
    ),
  ];
}

/// Top-left TV-style clock shown while the OSD is open without details.
class PlayerOsdClockOverlay extends StatelessWidget {
  const PlayerOsdClockOverlay({
    super.key,
    required this.now,
    this.opacity,
    this.top = 22.0,
    this.left = 28.0,
    this.fontSize = 44.0,
  });

  final DateTime now;
  final Animation<double>? opacity;
  final double top;
  final double left;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      formatTimeJst(now),
      style: TextStyle(
        fontFamily: 'GoogleSans',
        fontFamilyFallback: appRoundedFontFallback,
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.0,
        fontFeatures: const [FontFeature.tabularFigures()],
        shadows: resolveOsdClockTextShadows(fontSize),
      ),
    );
    return Positioned(
      top: top,
      left: left,
      child: IgnorePointer(
        child: opacity != null
            ? FadeTransition(opacity: opacity!, child: text)
            : text,
      ),
    );
  }
}

/// Single unified progress bar for Live playback and timeshift/playback seek,
/// showing programme total timeline, earliest rewindable boundary, real-time
/// live edge (red marker), and active playback position (white circle thumb).
class LiveProgramProgressBar extends StatelessWidget {
  const LiveProgramProgressBar({
    super.key,
    required this.state,
    this.showDetailsRow = false,
    this.barHeight = 6.0,
    this.accentColor = Colors.lightBlueAccent,
    this.interactive = false,
    this.onScrubFractionUpdate,
    this.onScrubFractionEnd,
  });

  final LiveTimeshiftBarState state;
  final bool showDetailsRow;
  final double barHeight;
  final Color accentColor;
  final bool interactive;
  final ValueChanged<double>? onScrubFractionUpdate;
  final ValueChanged<double>? onScrubFractionEnd;

  @override
  Widget build(BuildContext context) {
    final showTimeshiftOverlay =
        state.rewindableSeconds >= 2 || state.isTimeshifting;
    final canScrub = interactive && showTimeshiftOverlay;
    final thumbDiameter = barHeight + 6.0;
    final trackHeight = math.max(thumbDiameter + 4.0, canScrub ? 26.0 : 0.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: trackHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final liveFrac = state.liveEdgeFraction.clamp(0.0, 1.0);
              final playableStartFrac = state.playableStartFraction.clamp(
                0.0,
                liveFrac,
              );
              final playbackFrac = state.playbackFraction.clamp(
                playableStartFrac,
                liveFrac,
              );
              final playableStartX = width * playableStartFrac;
              final liveX = width * liveFrac;
              final thumbLeft = (width * playbackFrac - (thumbDiameter / 2))
                  .clamp(0.0, math.max(0.0, width - thumbDiameter))
                  .toDouble();
              final tickLeft = (playableStartX - 1.0)
                  .clamp(0.0, math.max(0.0, width - 2.0))
                  .toDouble();
              final liveMarkerLeft = (liveX - 1.5)
                  .clamp(0.0, math.max(0.0, width - 3.0))
                  .toDouble();
              final watchedWidth = math.max(
                0.0,
                width * (playbackFrac - playableStartFrac),
              );

              double clampFrac(double dx) {
                if (width <= 0) return playbackFrac;
                return (dx / width)
                    .clamp(playableStartFrac, liveFrac)
                    .toDouble();
              }

              final trackStack = Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(barHeight / 2),
                    child: Container(
                      height: barHeight,
                      width: width,
                      color: Colors.white24,
                    ),
                  ),
                  if (showTimeshiftOverlay) ...[
                    if (playableStartX > 0)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(barHeight / 2),
                        child: Container(
                          height: barHeight,
                          width: playableStartX,
                          color: accentColor.withValues(alpha: 0.32),
                        ),
                      ),
                    if (liveX > playableStartX)
                      Positioned(
                        left: playableStartX,
                        width: liveX - playableStartX,
                        height: barHeight,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(barHeight / 2),
                          child: Container(color: Colors.white54),
                        ),
                      ),
                    if (watchedWidth > 0)
                      Positioned(
                        left: playableStartX,
                        width: watchedWidth,
                        height: barHeight,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(barHeight / 2),
                          child: Container(color: accentColor),
                        ),
                      ),
                    Positioned(
                      left: tickLeft,
                      top: (trackHeight - (barHeight + 6)) / 2,
                      width: 2,
                      height: barHeight + 6,
                      child: const ColoredBox(color: Colors.white),
                    ),
                    Positioned(
                      left: liveMarkerLeft,
                      top: (trackHeight - (barHeight + 8)) / 2,
                      width: 3,
                      height: barHeight + 8,
                      child: const ColoredBox(color: Colors.redAccent),
                    ),
                  ] else
                    ClipRRect(
                      borderRadius: BorderRadius.circular(barHeight / 2),
                      child: Container(
                        height: barHeight,
                        width: liveX,
                        color: accentColor,
                      ),
                    ),
                  Positioned(
                    left: thumbLeft,
                    top: (trackHeight - thumbDiameter) / 2,
                    child: Container(
                      width: thumbDiameter,
                      height: thumbDiameter,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        border: Border.all(
                          color: accentColor,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ],
              );

              if (!canScrub) return trackStack;
              var lastFrac = playbackFrac;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) {
                  lastFrac = clampFrac(details.localPosition.dx);
                  onScrubFractionEnd?.call(lastFrac);
                },
                onHorizontalDragStart: (details) {
                  lastFrac = clampFrac(details.localPosition.dx);
                  onScrubFractionUpdate?.call(lastFrac);
                },
                onHorizontalDragUpdate: (details) {
                  lastFrac = clampFrac(details.localPosition.dx);
                  onScrubFractionUpdate?.call(lastFrac);
                },
                onHorizontalDragEnd: (_) {
                  onScrubFractionEnd?.call(lastFrac);
                },
                child: trackStack,
              );
            },
          ),
        ),
        if (showDetailsRow) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                state.rewindableSeconds >= 2
                    ? '戻れる範囲: 最大 -${_formatOverlaySeconds(state.rewindableSeconds)}'
                    : '戻れる範囲: キャッシュ蓄積中',
                style: appDateTimeTextStyle(
                  const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                  ),
                ),
              ),
              const Spacer(),
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.redAccent,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                state.lagSeconds <= 1
                    ? '現在位置 (LIVE)'
                    : '現在位置から -${_formatOverlaySeconds(state.lagSeconds)}',
                style: appDateTimeTextStyle(
                  TextStyle(
                    color: state.lagSeconds <= 1 ? Colors.redAccent : Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Live TV OSD panel displaying the current programme, broadcast-time progress
/// bar, remaining minutes, and the upcoming programme from EPG.
class LiveOsdProgramSection extends StatelessWidget {
  const LiveOsdProgramSection({
    super.key,
    required this.info,
    this.timeshift,
    this.accentColor = Colors.lightBlueAccent,
    this.interactive = false,
    this.compactWidth = false,
    this.showNextProgram = true,
    this.onScrubFractionUpdate,
    this.onScrubFractionEnd,
  });

  final LiveOsdProgramInfo info;
  final LiveTimeshiftBarState? timeshift;
  final Color accentColor;
  final bool interactive;
  final bool compactWidth;
  final bool showNextProgram;
  final ValueChanged<double>? onScrubFractionUpdate;
  final ValueChanged<double>? onScrubFractionEnd;

  @override
  Widget build(BuildContext context) {
    final effectiveTimeshift =
        timeshift ??
        (info.progress != null
            ? LiveTimeshiftBarState(
                liveEdgeFraction: info.progress!.clamp(0.0, 1.0),
                playableStartFraction: info.progress!.clamp(0.0, 1.0),
                playbackFraction: info.progress!.clamp(0.0, 1.0),
                rewindableSeconds: 0,
                lagSeconds: 0,
                isTimeshifting: false,
                usesProgramTimeline: true,
              )
            : null);
    final timeRangeLabel = info.currentTimeRange == null
        ? null
        : (info.remainingMinutes != null
              ? '${info.currentTimeRange}（残り ${info.remainingMinutes}分）'
              : info.currentTimeRange!);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compactWidth) ...[
          BroadcastTitleLine(
            rawTitle: info.currentTitle,
            maxLines: 2,
            darkSurface: true,
            badgeScale: 1.05,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
            ),
          ),
          if (timeRangeLabel != null) ...[
            const SizedBox(height: 3),
            Text(
              timeRangeLabel,
              style: appDateTimeTextStyle(
                const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ] else
          Row(
            children: [
              Expanded(
                child: BroadcastTitleLine(
                  rawTitle: info.currentTitle,
                  maxLines: 1,
                  darkSurface: true,
                  badgeScale: 1.1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                  ),
                ),
              ),
              if (timeRangeLabel != null) ...[
                const SizedBox(width: 12),
                Text(
                  timeRangeLabel,
                  style: appDateTimeTextStyle(
                    const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ],
          ),
        if (effectiveTimeshift != null) ...[
          const SizedBox(height: 6),
          LiveProgramProgressBar(
            state: effectiveTimeshift,
            showDetailsRow:
                effectiveTimeshift.isTimeshifting ||
                effectiveTimeshift.rewindableSeconds >= 2,
            barHeight: 6.0,
            accentColor: accentColor,
            interactive: interactive,
            onScrubFractionUpdate: onScrubFractionUpdate,
            onScrubFractionEnd: onScrubFractionEnd,
          ),
        ],
        if (showNextProgram && info.nextTitle != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1,
                ),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  '次',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (info.nextTimeRange != null) ...[
                Text(
                  info.nextTimeRange!,
                  style: appDateTimeTextStyle(
                    const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: BroadcastTitleLine(
                  rawTitle: info.nextTitle!,
                  maxLines: 1,
                  darkSurface: true,
                  badgeScale: 0.95,
                  maxAttributeBadges: 3,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Recorded playback OSD row matching [LiveOsdProgramSection]'s header line,
/// showing the programme title and original broadcast date/time range.
class RecordedOsdProgramSection extends StatelessWidget {
  const RecordedOsdProgramSection({
    super.key,
    required this.programTitle,
    this.broadcastTimeRange,
    this.compactWidth = false,
  });

  final String programTitle;
  final String? broadcastTimeRange;
  final bool compactWidth;

  @override
  Widget build(BuildContext context) {
    final hasRange =
        broadcastTimeRange != null && broadcastTimeRange!.trim().isNotEmpty;
    if (compactWidth) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BroadcastTitleLine(
            rawTitle: programTitle,
            maxLines: 2,
            darkSurface: true,
            badgeScale: 1.05,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
            ),
          ),
          if (hasRange) ...[
            const SizedBox(height: 3),
            Text(
              broadcastTimeRange!,
              style: appDateTimeTextStyle(
                const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: BroadcastTitleLine(
            rawTitle: programTitle,
            maxLines: 1,
            darkSurface: true,
            badgeScale: 1.1,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
            ),
          ),
        ),
        if (hasRange) ...[
          const SizedBox(width: 12),
          Text(
            broadcastTimeRange!,
            style: appDateTimeTextStyle(
              const TextStyle(
                color: Colors.white70,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Computes the spinner caption and progress bar state for the loading overlay.
/// When Live buffer is set (>= 5s), initial pre-buffering and mid-stream
/// rebuffering share `バッファ蓄積中… X秒 / Y秒` + progress bar; when Live buffer
/// is OFF (0s), it stays on a clean `読み込み中…` without seconds/bar.
({bool showProgressBar, double? progress, String caption})
liveLoadingOverlaySpec({
  required bool isLive,
  required bool isPreBuffering,
  required int targetSeconds,
  required int currentSeconds,
  required double bufferingPercentage,
  required String fallbackLabel,
  bool isTopUp = false,
}) {
  if (targetSeconds > 0 && (isPreBuffering || isLive || isTopUp)) {
    final progress = currentSeconds > 0
        ? (currentSeconds / targetSeconds).clamp(0.0, 1.0).toDouble()
        : (bufferingPercentage > 0
              ? (bufferingPercentage / 100.0).clamp(0.0, 1.0).toDouble()
              : 0.0);
    final prefix = isTopUp ? 'バッファ追加蓄積中…' : 'バッファ蓄積中…';
    return (
      showProgressBar: true,
      progress: progress,
      caption:
          '$prefix ${_formatOverlaySeconds(currentSeconds)} / '
          '${_formatOverlaySeconds(targetSeconds)}',
    );
  }
  if (isLive) {
    return (showProgressBar: false, progress: null, caption: '読み込み中…');
  }
  return (showProgressBar: false, progress: null, caption: fallbackLabel);
}

double _clampedStepSeconds(DateTime from, DateTime to) {
  final raw = to.difference(from).inMilliseconds / 1000.0;
  if (!raw.isFinite || raw <= 0) return 0.0;
  return raw > 2.0 ? 2.0 : raw;
}

/// Advances the fallback pre-buffer elapsed counter for unseekable live TS
/// streams only while decrypted bytes are actively flowing from the proxy.
({double accumulatedSeconds, int lastServedBytes, DateTime? lastTickAt})
advanceLiveTransferSeconds({
  required double currentAccumulatedSeconds,
  required int previousServedBytes,
  required DateTime? previousTickAt,
  required int servedBytes,
  required DateTime? firstByteServedAt,
  required DateTime? lastByteServedAt,
  required DateTime now,
  Duration stallGrace = const Duration(milliseconds: 2500),
}) {
  if (firstByteServedAt == null || servedBytes <= 0) {
    return (
      accumulatedSeconds: currentAccumulatedSeconds,
      lastServedBytes: servedBytes,
      lastTickAt: null,
    );
  }
  final bytesGrew = servedBytes > previousServedBytes;
  final recentlyActive =
      lastByteServedAt != null && now.difference(lastByteServedAt) <= stallGrace;
  if (!bytesGrew && !recentlyActive) {
    return (
      accumulatedSeconds: currentAccumulatedSeconds,
      lastServedBytes: servedBytes,
      lastTickAt: now,
    );
  }
  final stepSec = previousTickAt == null
      ? _clampedStepSeconds(firstByteServedAt, now)
      : _clampedStepSeconds(previousTickAt, now);
  return (
    accumulatedSeconds: currentAccumulatedSeconds + stepSec,
    lastServedBytes: servedBytes,
    lastTickAt: now,
  );
}

/// Computes accumulated pre-buffer seconds (clamped to `[0, targetSeconds]`)
/// from all available mpv cache signals, falling back to [liveTransferSeconds]
/// when mpv leaves all cache properties at zero on unseekable live TS streams.
int computePreBufferSeconds({
  required int targetSeconds,
  required double demuxerCacheDuration,
  required double bufferingPercentage,
  required double bufferDeltaSeconds,
  double liveTransferSeconds = 0.0,
}) {
  if (targetSeconds <= 0) return 0;
  final fromDuration =
      demuxerCacheDuration.isFinite && demuxerCacheDuration > 0
      ? demuxerCacheDuration
      : 0.0;
  final fromPercent =
      bufferingPercentage.isFinite && bufferingPercentage > 0
      ? (bufferingPercentage.clamp(0.0, 100.0) / 100.0) * targetSeconds
      : 0.0;
  final fromDelta = bufferDeltaSeconds.isFinite && bufferDeltaSeconds > 0
      ? bufferDeltaSeconds
      : 0.0;
  final mpvBest = math.max(fromDuration, math.max(fromPercent, fromDelta));
  final fallback = liveTransferSeconds.isFinite && liveTransferSeconds > 0
      ? liveTransferSeconds
      : 0.0;
  final best = mpvBest > 0 ? mpvBest : fallback;
  return best.clamp(0.0, targetSeconds.toDouble()).floor();
}

/// Computes sliding-window receive throughput in Mbps from monotonic byte
/// snapshots, returning `null` until at least [minSpan] has elapsed.
double? computeSlidingThroughputMbps(
  List<({DateTime at, int bytes})> samples, {
  Duration minSpan = const Duration(milliseconds: 800),
}) {
  if (samples.length < 2) return null;
  final first = samples.first;
  final last = samples.last;
  final elapsed = last.at.difference(first.at);
  if (elapsed < minSpan) return null;
  final deltaBytes = last.bytes - first.bytes;
  if (deltaBytes < 0) return null;
  final elapsedSec = elapsed.inMicroseconds / 1000000.0;
  if (!elapsedSec.isFinite || elapsedSec <= 0) return null;
  final mbps = (deltaBytes * 8.0) / (elapsedSec * 1000000.0);
  return mbps.isFinite && mbps >= 0 ? mbps : null;
}

/// Formats a measured receive bitrate for the OSD header badge, or `null` when
/// no valid measurement is available yet.
String? formatThroughputMbps(double? mbps) {
  if (mbps == null || !mbps.isFinite || mbps < 0) return null;
  return '受信 ${mbps.toStringAsFixed(1)} Mbps';
}

/// Outcome for resolving a system Back (`PopScope`) while the player is open.
enum PlayerBackOutcome {
  suppressed,
  closeDetail,
  closeOsd,
  closeChannelPreview,
  confirmExit,
  popPlayer,
}

/// Resolves what a platform Back invocation should do for the current overlay,
/// error state, exit-dialog state, and debounce-suppression state.
PlayerBackOutcome resolvePlayerBackOutcome({
  required bool detailOpen,
  required bool osdOpen,
  bool channelPreviewOpen = false,
  bool errorOpen = false,
  bool exitConfirmOpen = false,
  DateTime? suppressUntil,
  DateTime? now,
}) {
  if (exitConfirmOpen) return PlayerBackOutcome.suppressed;
  final current = now ?? DateTime.now();
  if (suppressUntil != null && current.isBefore(suppressUntil)) {
    return PlayerBackOutcome.suppressed;
  }
  if (detailOpen) return PlayerBackOutcome.closeDetail;
  if (osdOpen) return PlayerBackOutcome.closeOsd;
  if (channelPreviewOpen) return PlayerBackOutcome.closeChannelPreview;
  if (errorOpen) return PlayerBackOutcome.popPlayer;
  return PlayerBackOutcome.confirmExit;
}

/// Returns whether player interruption notices, auto-resume scheduling, and
/// background error banners must be suppressed (on completion or active
/// recording-conflict preemption / channel switch).
bool shouldSuppressPlayerInterruption({
  required bool completed,
  required bool conflictHandled,
  required bool switchingChannel,
}) => completed || conflictHandled || switchingChannel;

/// Prompts for confirmation before stopping active playback via Back, with the
/// default focus placed on keeping playback running so accidental presses cancel.
Future<bool> showPlayerExitConfirmDialog(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('再生を終了しますか？'),
      content: const Text('再生を終了して前の画面に戻ります。'),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('再生を続ける'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('終了する'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Formats the top-right 5-second notice shown after seamless live failover.
String buildLiveFailoverNotice({
  String? fromNasneName,
  required RegisteredNasne toRegistration,
}) =>
    '${fromNasneName ?? '他の nasne'} で録画開始のため ${nasneDisplayLabel(toRegistration)} へ切替';

/// Prompts when live TV playback cannot start or is interrupted because another
/// channel has claimed the single tuner for a scheduled recording. Returns
/// `true` to switch to the recording channel, or `false`/`null` to close/exit.
Future<bool?> showLiveRecordingConflictDialog(
  BuildContext context, {
  required LiveRecordingConflict conflict,
  required bool midStream,
}) {
  final targetCh = conflict.channelName;
  final baseDesc = (targetCh != null && targetCh.isNotEmpty)
      ? '$targetCh「${conflict.displayTitle}」'
      : '「${conflict.displayTitle}」';
  final targetDesc =
      (conflict.nasneName != null && conflict.nasneName!.isNotEmpty)
      ? '${conflict.nasneName}: $baseDesc'
      : baseDesc;
  final body = midStream
      ? '他チャンネルで録画（$targetDesc）が開始されたため、視聴が中断されました。'
      : '現在、他チャンネルで録画中（$targetDesc）のため、このチャンネルは視聴できません。';
  final hasSwitchTarget = conflict.liveChannel != null;
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(midStream ? '他チャンネルの録画が開始されました' : '他チャンネルで録画中です'),
      content: Text(body),
      actions: [
        TextButton(
          autofocus: !hasSwitchTarget,
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(midStream ? '視聴を終了する' : '閉じる'),
        ),
        if (hasSwitchTarget)
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(midStream ? '録画中のチャンネルに切り替える' : '録画中のチャンネルを視聴'),
          ),
      ],
    ),
  );
}

/// Traps D-pad directional focus within the OSD action bar and loops
/// horizontally between the first and last buttons so focus never escapes.
class PlayerOsdButtonBar extends StatelessWidget {
  const PlayerOsdButtonBar({
    super.key,
    required this.focusScopeNode,
    required this.children,
    required this.onClose,
    this.onInteraction,
  });

  final FocusScopeNode focusScopeNode;
  final List<Widget> children;
  final VoidCallback onClose;
  final VoidCallback? onInteraction;

  List<FocusNode> _buttons() => focusScopeNode.traversalDescendants
      .where((n) => n.canRequestFocus && !n.skipTraversal)
      .toList();

  FocusNode? _adjacentRowButton(
    List<FocusNode> buttons,
    FocusNode current, {
    required bool down,
  }) {
    final cur = current.rect.center;
    final candidates = buttons.where((b) {
      final cy = b.rect.center.dy;
      return down ? cy > cur.dy + 12 : cy < cur.dy - 12;
    }).toList();
    if (candidates.isEmpty) return null;
    final targetY = candidates
        .map((b) => b.rect.center.dy)
        .reduce(down ? math.min : math.max);
    final rowButtons = candidates
        .where((b) => (b.rect.center.dy - targetY).abs() <= 12)
        .toList();
    rowButtons.sort(
      (a, b) => (a.rect.center.dx - cur.dx).abs().compareTo(
        (b.rect.center.dx - cur.dx).abs(),
      ),
    );
    return rowButtons.first;
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: focusScopeNode,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        onInteraction?.call();
        if (event is KeyDownEvent &&
            (key == LogicalKeyboardKey.escape ||
                key == LogicalKeyboardKey.goBack)) {
          onClose();
          return KeyEventResult.handled;
        }
        final buttons = _buttons();
        if (buttons.isEmpty) return KeyEventResult.handled;
        final currentIdx = buttons.indexWhere(
          (n) => n.hasPrimaryFocus || n.hasFocus,
        );
        if (key == LogicalKeyboardKey.arrowRight) {
          final next = currentIdx < 0 ? 0 : (currentIdx + 1) % buttons.length;
          buttons[next].requestFocus();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft) {
          final prev = currentIdx < 0
              ? buttons.length - 1
              : (currentIdx - 1 + buttons.length) % buttons.length;
          buttons[prev].requestFocus();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowUp) {
          if (currentIdx < 0) {
            buttons.first.requestFocus();
            return KeyEventResult.handled;
          }
          final target = _adjacentRowButton(
            buttons,
            buttons[currentIdx],
            down: key == LogicalKeyboardKey.arrowDown,
          );
          (target ?? buttons[currentIdx]).requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Wrap(spacing: 10, runSpacing: 8, children: children),
    );
  }
}

/// Translucent upper-half overlay panel displaying full programme metadata and
/// descriptions during playback, with Fire TV D-pad scroll and close support.
class ProgramDetailOverlayPanel extends StatelessWidget {
  const ProgramDetailOverlayPanel({
    super.key,
    required this.title,
    this.meta,
    required this.body,
    required this.scrollController,
    required this.focusNode,
    required this.onClose,
    required this.onScrollDelta,
    this.uiMode = UiControlMode.tv,
  });

  final String title;
  final String? meta;
  final String body;
  final ScrollController scrollController;
  final FocusNode focusNode;
  final VoidCallback onClose;
  final void Function(double delta) onScrollDelta;
  final UiControlMode uiMode;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.45;
    return GestureDetector(
      onTap: () {},
      child: Focus(
        focusNode: focusNode,
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowDown) {
            onScrollDelta(88);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowUp) {
            onScrollDelta(-88);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.pageDown) {
            onScrollDelta(220);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.pageUp) {
            onScrollDelta(-220);
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              (key == LogicalKeyboardKey.escape ||
                  key == LogicalKeyboardKey.goBack ||
                  key == LogicalKeyboardKey.select ||
                  key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.numpadEnter ||
                  key == LogicalKeyboardKey.gameButtonA)) {
            onClose();
            return KeyEventResult.handled;
          }
          return KeyEventResult.handled;
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Container(
            key: const ValueKey('player_program_detail_panel'),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Colors.amberAccent.withValues(alpha: 0.85),
                width: 1.5,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          BroadcastTitleHeading(
                            rawTitle: title,
                            maxLines: 2,
                            darkSurface: true,
                            badgeScale: 1.15,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                            ),
                          ),
                          if (meta != null && meta!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              meta!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appDateTimeTextStyle(
                                const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    ExcludeFocus(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white38),
                        ),
                        onPressed: onClose,
                        icon: const Icon(Icons.close, size: 18),
                        label: const Text('閉じる'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  uiMode.isTv
                      ? '上下キーでスクロール ／ 決定・戻るキーで閉じる'
                      : (uiMode.isDesktop
                            ? 'ホイールでスクロール ／ Escで閉じる'
                            : 'スワイプでスクロール'),
                  style: const TextStyle(color: Colors.amberAccent, fontSize: 11),
                ),
                const Divider(color: Colors.white24, height: 14),
                Flexible(
                  child: Scrollbar(
                    controller: scrollController,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        body,
                        style: appDetailBodyTextStyle(
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Preserves active fullscreen/orientation state across in-playback
/// `pushReplacement` transitions (channel switch, quality switch, next
/// episode, failover), resetting when actually exiting playback.
class PlayerSessionFullscreenHandoff {
  static bool? touchFullscreenOverride;
  static bool touchLandscapeLocked = false;
  static bool desktopFullscreen = false;
  static bool desktopPip = false;

  static void reset() {
    touchFullscreenOverride = null;
    touchLandscapeLocked = false;
    desktopFullscreen = false;
    desktopPip = false;
  }
}

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.title,
    required this.session,
    this.live = false,
    this.initialStart,
    this.knownDuration,
    this.onResumePosition,
    this.loadChapters,
    this.seekThumbnailSource,
    this.programDetailTitle,
    this.programDetailMeta,
    this.programDetailBody,
    this.recordedChannelName,
    this.initialRecordedChannelNumber,
    this.initialRecordedChannelLogo,
    this.loadRecordedChannelMetadata,
    this.recordedBroadcastTimeRange,
    this.recordedScheduledStart,
    this.recordedBroadcastingType,
    this.recordedServiceId,
    this.currentLiveChannel,
    this.initialRecordingSchedules = const [],
    this.liveUseMobile = false,
    this.initialLiveGuideEvents = const [],
    this.loadLiveGuideEvents,
    this.initialLiveBandGuideEvents = const {},
    this.loadLiveBandGuideEvents,
    this.onRefreshLiveChannels,
    this.liveSwitchChannels = const [],
    this.currentLiveSwitchIndex = -1,
    this.initialLiveChannelNumbers = const {},
    this.initialLiveChannelLogos = const {},
    this.loadLiveChannelMetadata,
    this.initialAllBandsMiniEpg,
    this.loadAllBandsMiniEpg,
    this.onShowMiniEpgNextProgramDetail,
    this.onSwitchLiveChannel,
    this.onCheckRecordingConflict,
    this.onStartLiveAntennaMonitor,
    this.onDiagnoseLiveStartFailure,
    this.onBuildRecordingChannelPlayer,
    this.onBuildFailoverPlayer,
    this.onStartCurrentProgramRecording,
    this.onStopCurrentProgramRecording,
    this.canSwitchQuality = false,
    this.currentUseMobile = false,
    this.onSwitchQuality,
    this.nextEpisodeTitle,
    this.onPlayNextEpisode,
    this.onLivePlaybackFinished,
    this.isChasePlayback = false,
    this.isInProgressRecording = false,
    this.chaseRecordingStartedAt,
    this.onToggleChaseMode,
    this.onFinalizeChaseRecording,
    this.onRolloverChaseProgramme,
    this.initialCornerNotice,
    this.nowProvider,
  });

  /// Display heading: a recording's title, or a live channel's
  /// name (plan 39). The screen itself is source-agnostic — it
  /// plays the session's stream, finite or endless.
  final String title;
  final PlaybackSession session;

  /// Whether the session is a live broadcast (plan 43). A live
  /// stream is unseekable by design, so mpv's seek complaint is
  /// non-fatal there (see player_error_policy).
  final bool live;

  /// Where a recording starts playing (plan 86): the resume
  /// position the nasne recorded for the title, when the viewer
  /// chose to continue from it. Null (and always null for live)
  /// starts at the beginning. Handed to mpv as the open start,
  /// so the proxy's time-seek path establishes the stream at
  /// that position from the first byte.
  final Duration? initialStart;

  /// Total programme duration from nasne metadata, used as a fallback when
  /// mpv has not yet settled [PlayerState.duration] on stream start.
  final Duration? knownDuration;

  /// Where the position a recording was stopped at goes when
  /// this screen closes (plan 102): the unit is told, so its
  /// resume point — the value [initialStart] is later read
  /// from — follows the viewer. What is sent follows
  /// player_resume_policy: the stopped-at position, or zero
  /// (clearing the point) when playback ran to the end, and
  /// nothing at all when playback never started. Null (live
  /// viewing has no position to report) disables the report.
  ///
  /// The report is a notification to the unit, not local
  /// persistence: it is awaited inside its own task off the
  /// dispose path, and a failure is logged to the playback
  /// diagnostics and dropped — leaving the player must never
  /// fail or hang because a report did not land.
  ///
  /// Plan 104: the report is decided from the screen's own
  /// fields before teardown and sent as a guarded teardown
  /// step once the player's stop is under way; see
  /// player_teardown_policy for why dispose touches no ref
  /// and lets no step's failure starve the rest.
  final Future<void> Function(Duration position)? onResumePosition;

  /// Where this recording's chapter points come from
  /// (plan 112): called once as the screen opens and
  /// expected to answer the title's validated points.
  /// An empty answer — no chapters, or data that failed
  /// validation — simply leaves the screen without
  /// chapter controls. Null (live viewing has no
  /// chapters) disables the feature. The load runs
  /// beside the open, never before it, and a failure is
  /// logged and dropped: chapters decorate playback and
  /// must not delay or fail it.
  final Future<List<Duration>> Function()? loadChapters;

  /// Optional thumbnail map/frame source for seek-bar scrub previews on
  /// recorded playback. Null for live viewing or callers that do not wire it.
  final SeekThumbnailSource? seekThumbnailSource;

  /// Full programme heading shown in the OSD detail viewer (defaults to [title]).
  final String? programDetailTitle;

  /// Single-line metadata (broadcast time, channel, genre) shown above [programDetailBody].
  final String? programDetailMeta;

  /// Combined full programme description body shown when opening "番組詳細" in the OSD.
  final String? programDetailBody;

  /// Recorded channel label displayed in Row 1 of the recorded OSD header.
  final String? recordedChannelName;

  /// Pre-loaded 3-digit channel number for recorded OSD header.
  final String? initialRecordedChannelNumber;

  /// Pre-loaded station logo PNG bytes for recorded OSD header.
  final Uint8List? initialRecordedChannelLogo;

  /// Optional background loader for recorded channel number/logo when uncached.
  final Future<({String? number, Uint8List? logo})> Function()?
  loadRecordedChannelMetadata;

  /// Formatted recorded broadcast date/time range displayed beside the programme title.
  final String? recordedBroadcastTimeRange;

  /// Scheduled broadcast start time for recorded Niconico Jikkyo Kakolog sync.
  final DateTime? recordedScheduledStart;

  /// Recorded channel metadata for automatic/manual Niconico Jikkyo mapping.
  final int? recordedBroadcastingType;
  final int? recordedServiceId;

  /// Channel metadata for live viewing so same-channel recording status and
  /// other-channel recording conflicts can be detected.
  final LiveChannel? currentLiveChannel;

  /// Snapshot of reservations captured when opening live playback.
  final List<RecordSchedule> initialRecordingSchedules;

  /// Whether live playback is using the lower-bitrate mobile transcode.
  final bool liveUseMobile;

  /// Pre-loaded EPG events for the active live channel (optional).
  final List<EpgEvent> initialLiveGuideEvents;

  /// Background EPG loader for the active live channel when not cached yet.
  final Future<List<EpgEvent>> Function()? loadLiveGuideEvents;

  /// Pre-loaded EPG events keyed by [liveServiceKey] across the active live band.
  final Map<String, List<EpgEvent>> initialLiveBandGuideEvents;

  /// Background EPG loader across the active live band when not cached yet.
  final Future<Map<String, List<EpgEvent>>> Function()? loadLiveBandGuideEvents;

  /// Refreshes the active band's [LiveChannelSwitchEntry] snapshots when EPG is
  /// unavailable (such as CS) or existing programme snapshots have expired.
  final Future<List<LiveChannelSwitchEntry>> Function()? onRefreshLiveChannels;

  /// Ordered live channel entries within the current band for D-pad switching.
  final List<LiveChannelSwitchEntry> liveSwitchChannels;

  /// Index of [currentLiveChannel] inside [liveSwitchChannels].
  final int currentLiveSwitchIndex;

  /// Pre-loaded 3-digit channel numbers keyed by [liveServiceKey].
  final Map<String, String> initialLiveChannelNumbers;

  /// Pre-loaded channel logo PNG bytes keyed by [liveServiceKey].
  final Map<String, Uint8List> initialLiveChannelLogos;

  /// Optional background loader for channel numbers and logos when not cached.
  final Future<({Map<String, String> numbers, Map<String, Uint8List> logos})>
  Function()?
  loadLiveChannelMetadata;

  /// Pre-loaded all-band (terrestrial / BS / CS) snapshot for the torne-style
  /// live mini-EPG strip.
  final LiveMiniEpgSnapshot? initialAllBandsMiniEpg;

  /// Asynchronous all-band snapshot loader triggered when opening the live
  /// mini-EPG strip while other bands are still uncached. Emits progressive
  /// updates through [onPartial] as each band finishes loading.
  final Future<LiveMiniEpgSnapshot> Function({
    void Function(LiveMiniEpgSnapshot partial)? onPartial,
  })?
  loadAllBandsMiniEpg;

  /// Called when live playback actually exits (skipping `pushReplacement` hops
  /// such as channel/quality switches or failover), passing the last active channel.
  final void Function(LiveChannel? lastChannel)? onLivePlaybackFinished;

  /// Whether this player is running a background-recorded chase-playback
  /// session (`録画タイムシフト`).
  final bool isChasePlayback;

  /// Whether this recorded-title session is still actively recording on nasne.
  final bool isInProgressRecording;

  /// Actual start wall-clock timestamp of the chase recording on nasne, used to
  /// map playback offset to real-time Niconico Jikkyo timestamps.
  final DateTime? chaseRecordingStartedAt;

  /// Switches between normal Live and background-recorded chase playback while
  /// preserving the active channel and quality selection.
  final Future<Widget?> Function(
    BuildContext context,
    bool enableChase,
    Future<void> Function() stopCurrentSession,
  )?
  onToggleChaseMode;

  /// Finalizes any temporary background recording created for chase playback
  /// when exiting the player cleanly.
  final Future<void> Function(BuildContext context)? onFinalizeChaseRecording;

  /// Automatically advances chase playback to the next broadcast programme on
  /// the same channel once the current programme's recording completes.
  final Future<Widget?> Function(
    BuildContext context,
    Future<void> Function() stopCurrentSession,
  )?
  onRolloverChaseProgramme;

  /// Switches to another live channel, calling [stopCurrentSession] only after
  /// any conflict prompt is accepted so cancelled switches keep playing cleanly.
  final Future<Widget?> Function(
    BuildContext context,
    LiveChannelSwitchEntry target,
    Future<void> Function() stopCurrentSession,
  )?
  onSwitchLiveChannel;

  /// Called when live playback stalls/reconnects repeatedly to detect whether a
  /// scheduled recording on another channel claimed the single tuner.
  final Future<LiveRecordingConflict?> Function()? onCheckRecordingConflict;

  /// Called when live playback fails to start or cannot continue after the
  /// upstream stream has been suspended so the error view can display a
  /// continuous real-time antenna signal monitor (60s scrolling graph).
  final Future<void> Function(
    LiveChannel? channel,
    void Function(AntennaSignalMonitor monitor) onMonitorCreated,
    void Function(AntennaMonitorState state) onStateChanged,
  )? onStartLiveAntennaMonitor;

  /// Called when live playback fails to start (e.g. 45s timeout) after the
  /// upstream stream has been suspended so the error view can display a
  /// concrete two-stage cause diagnosis (network/B-CAS/tuner/antenna BER).
  final Future<LiveFailureDiagnosis?> Function(
    LiveChannel? channel, {
    void Function(String statusText)? onProgress,
    bool Function()? isCancelled,
  })? onDiagnoseLiveStartFailure;

  /// Builds the replacement [PlayerScreen] when switching to a recording channel.
  final Future<Widget> Function(LiveChannel target)?
      onBuildRecordingChannelPlayer;

  /// Builds the replacement [PlayerScreen] when automatically failing over to
  /// another registered nasne whose tuner is still free.
  final Future<Widget> Function(
    RegisteredNasne targetReg,
    LiveChannel targetChannel,
    String? notice,
  )?
  onBuildFailoverPlayer;

  /// Starts recording the programme currently playing in live mode.
  final Future<LiveRecordingActionResult> Function()?
  onStartCurrentProgramRecording;

  /// Stops an active live-channel recording reservation.
  final Future<LiveRecordingActionResult> Function(
    RecordSchedule activeSchedule,
  )?
  onStopCurrentProgramRecording;

  /// Optional 5-second top-right notice shown right after opening (e.g. after a
  /// multi-nasne auto-failover switch).
  final String? initialCornerNotice;

  /// Whether another quality tier (original <-> mobile) can be switched to
  /// directly from the OSD menu.
  final bool canSwitchQuality;

  /// Current quality tier of the playing stream (`true` for mobile transcode).
  final bool currentUseMobile;

  /// Switches playback stream quality in place, invoking [stopCurrentSession]
  /// before opening the replacement stream at [currentPosition].
  final Future<Widget?> Function(
    BuildContext context,
    bool nextUseMobile,
    Duration currentPosition,
    Future<void> Function() stopCurrentSession,
  )?
  onSwitchQuality;

  /// Title and launcher callback for auto-playing the next episode in a
  /// recorded series folder during the last 15 seconds of playback (Phase 41).
  final String? nextEpisodeTitle;
  final Future<Widget?> Function(
    BuildContext playerContext,
    Future<void> Function() stopCurrentSession,
  )?
  onPlayNextEpisode;

  final void Function(
    BuildContext playerContext,
    LiveChannelSwitchEntry entry,
    EpgEvent nextEvent,
  )?
  onShowMiniEpgNextProgramDetail;

  /// Injectable clock for testing same-channel recording notices.
  final DateTime Function()? nowProvider;

  static const Duration rewindStep = Duration(seconds: -10);
  static const Duration forwardStep = Duration(seconds: 10);

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final Player _player;
  late final VideoController _videoController;
  late final WakelockSession _wakelockSession;
  late final int? _androidSdkInt;
  late final bool _useLegacySyncMpvInit;
  late final VideoHwdecMode _hwdecMode;
  late final DeinterlaceMode _deinterlaceMode;
  final LiveAudioStartupRecovery _audioStartup = LiveAudioStartupRecovery();
  Timer? _audioStartupTimer;
  late final ChapterSeekCoalescer _chapterCoalescer;
  bool _decodeStatusLogged = false;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _watchdog;
  Timer? _startupTraceTimer;
  bool _startTraceCompleted = false;
  bool _playing = false;
  bool _buffering = true;
  bool _hasVideoFrame = false;
  String? _error;

  static int _mpvCacheSessionSeq = 0;
  bool _proxyReconnecting = false;
  int _stallDeferCount = 0;
  Timer? _proxyReconnectTimer;
  final List<({DateTime at, int bytes})> _throughputSamples = [];
  double? _recentThroughputMbps;
  Duration _timeSeekBaseOffset = Duration.zero;
  bool _timeSeeking = false;

  bool _readProxyReconnecting() {
    final s = widget.session;
    if (s is StreamDiagnosticMetrics) {
      return (s as StreamDiagnosticMetrics).isReconnectingUpstream;
    }
    return false;
  }

  bool _canAbsorbTransientInterruption() {
    return shouldDeferPlayerInterruption(
      playingNow: _playingNow,
      bufferedAheadSeconds: _bufferedAheadSeconds,
      bufferDeltaSeconds: _bufferDeltaSeconds,
      proxyReconnecting: _readProxyReconnecting() || _proxyReconnecting,
      buffering: _buffering,
    );
  }

  Duration get _effectiveRecordedPosition =>
      (!widget.live && widget.session is TimeSeekableSession)
      ? (_timeSeekBaseOffset + _lastPosition)
      : _lastPosition;

  /// Interruption state (plan 80): playback that had started
  /// stopped mid-stream — a fatal player error after the
  /// start, or the silent stall of plan 78 — and the notice
  /// with its resume action is showing over the frozen frame.
  bool _interrupted = false;
  String? _interruptDetail;
  Timer? _stallTimer;
  Timer? _autoResumeTimer;
  Timer? _resumeWatchdogTimer;
  int _autoResumeAttempts = 0;
  int _autoResumeCountdown = 0;
  bool _autoResumeDisabled = false;

  /// Live recording tracking (same-channel OSD/corner notice and other-channel
  /// tuner conflict preemption).
  late List<RecordSchedule> _recordingSchedules;
  final Set<String> _stoppedScheduleIds = <String>{};
  RecordSchedule? _activeSameChannelSchedule;
  bool _recordingActionBusy = false;
  bool _sameChannelRecording = false;
  bool? _lastSameChannelRecording;
  LiveRecordingCornerNotice? _cornerRecordingNotice;
  String? _customCornerNoticeText;
  Timer? _recordingStatusTimer;
  Timer? _cornerNoticeTimer;
  Timer? _customCornerNoticeTimer;
  bool _checkingConflict = false;
  bool _conflictHandled = false;
  bool _switchingChannel = false;
  bool _switchInFlight = false;
  bool _sessionPermanentlyStopped = false;
  bool _exitingPlayback = false;
  bool _resuming = false;
  bool _userPaused = false;
  bool _reanchorLiveEpochAfterReconnect = false;
  String? _switchingChannelLabel;
  LiveSwitchingChannelMeta? _switchingChannelMeta;
  Timer? _liveConflictPollTimer;
  DateTime? _livePausedAt;
  bool _liveDelayedByPause = false;
  bool _liveAutoCatchUpEnabled = true;
  bool _liveRewoundByUser = false;
  double _liveCatchUpRate = 1.0;
  double _liveEstimatedLagSeconds = 0.0;
  double? _liveCacheStartSec;
  double? _liveCacheEndSec;
  double? _liveCacheLiveEdgeSec;
  double? _liveTimePosSec;
  DateTime? _liveStreamEpoch;
  double? _liveMaxAdvancingCacheEndSec;
  double? _livePendingSeekBaseSec;
  double _livePendingSeekDeltaSec = 0.0;
  Timer? _liveSeekDebounceTimer;
  double? _liveCommittedSeekSec;
  Timer? _liveCommittedSeekHoldTimer;
  Timer? _liveCatchUpTimer;
  bool _suppressResumeReportOnDispose = false;
  bool _catchingUpLive = false;
  int _liveEdgeSeq = 0;
  ChannelSwitchDirection? _channelPreviewDirection;
  Timer? _channelPreviewTimer;
  Stopwatch? _openStartedAt;

  /// The latest value of the playing stream (unlike
  /// [_playing], which latches once playback has started),
  /// and the signals the interruption policy reads: mpv's
  /// end-of-stream flag, whether buffering was the last
  /// observed state while playing, and the last position a
  /// resume should return to.
  bool _playingNow = false;
  bool _completed = false;
  bool _autoPoppedOnComplete = false;
  bool _bufferingSincePlaying = false;
  Duration _lastPosition = Duration.zero;

  /// How long a mid-stream stop may last before it is
  /// surfaced as an interruption (plan 80): long enough for
  /// mpv's own recovery and a passing stall, short enough
  /// that a dead playback does not sit silent.
  static const Duration stallTimeout = Duration(seconds: 10);

  /// Tracks the demuxer currently reports, and the selection
  /// mpv currently holds (plan 53). Both start empty/'auto'
  /// and settle once the stream is being demuxed.
  Tracks _tracks = const Tracks();
  Track _selectedTrack = const Track();

  /// The demuxer's real audio tracks, without media_kit's
  /// synthetic 'auto'/'no' entries (plan 54).
  List<AudioTrack> get _realAudioTracks => [
    for (final track in _tracks.audio)
      if (isRealTrackId(track.id)) track,
  ];

  /// The demuxer's real subtitle tracks (plan 54).
  List<SubtitleTrack> get _realSubtitleTracks => [
    for (final track in _tracks.subtitle)
      if (isRealTrackId(track.id)) track,
  ];

  /// The caption toggle (persisted via [subtitlesEnabledProvider] across
  /// channel switches, recordings, and restarts).
  bool _subtitlesOn = false;
  final SubtitleActiveWindowTracker _subtitleTracker =
      SubtitleActiveWindowTracker();
  List<SubtitleCue> _visibleSubtitleCues = const [];
  List<String> _plainSubtitleLines = const [];
  String _rawAssSubtitle = '';
  double _assPlayResWidth = 960.0;
  double _assPlayResHeight = 540.0;
  bool _assExtradataLoaded = false;
  bool _loggedAssSample = false;
  Timer? _subtitleSyncTimer;
  Timer? _subtitleRetryTimer;
  bool _pollingSubtitleSync = false;
  bool _pendingImmediateSubtitleSync = false;
  int _subtitleMismatchRetries = 0;
  String _lastRenderedPlainCompact = '';
  String? _suppressedCaptionSignature;
  double? _lastSeenSubStartSeconds;
  Duration _subtitlePlaybackClock = Duration.zero;
  double? _aribPtsOffset;
  double? _demuxerStartTimeSeconds;
  bool _usingDirectAribCaptions = false;
  double? _activeSubStartSeconds;
  double? _lastPlaybackTimeSeconds;
  double? _activeClearAfterSeconds;
  DateTime? _lastAribDecoderResetAt;
  bool _resettingAribDecoder = false;
  Timer? _superimposeSyncTimer;
  List<SubtitleCue> _visibleSuperimposeCues = const [];
  int? _lastPlayedSuperimposeSoundSeq;
  bool _jikkyoOn = false;
  int _jikkyoManualOffsetSeconds = 0;
  final JikkyoDanmakuController _jikkyoOverlayController =
      JikkyoDanmakuController();
  JikkyoPlaybackController? _jikkyoController;
  JikkyoChannelMatch? _jikkyoMatch;
  Timer? _jikkyoSyncTimer;
  List<EpgEvent> _liveGuideEvents = const [];
  Map<String, List<EpgEvent>> _liveBandGuideEvents = const {};
  final Map<String, List<EpgEvent>> _liveChannelProgramHistory = {};
  LiveChannel? _currentLiveChannel;
  List<LiveChannelSwitchEntry> _liveSwitchChannels = const [];
  int _currentLiveSwitchIndex = -1;
  Map<String, String> _liveChannelNumbers = const {};
  Map<String, Uint8List> _liveChannelLogos = const {};
  bool _liveChannelMetaLoading = false;
  bool _miniEpgOpen = false;
  late final AnimationController _miniEpgAnimController;
  late final Animation<double> _miniEpgSlideAnimation;
  LiveMiniEpgSlot _miniEpgSlot = LiveMiniEpgSlot.now;
  int _miniEpgFocusedIndex = 0;
  LiveMiniEpgSnapshot? _allBandsMiniEpg;
  bool _loadingAllBandsMiniEpg = false;
  String? _recordedChannelNumber;
  Uint8List? _recordedChannelLogo;
  bool _recordedChannelMetaLoading = false;
  bool _liveGuideLoading = false;
  DateTime? _lastLiveGuideAttemptAt;
  bool _liveChannelsRefreshing = false;
  DateTime? _lastLiveChannelsRefreshAt;
  ResolvedProgramDetail? _openedLiveDetail;
  bool _liveDetailLoading = false;
  int _liveDetailRequestSeq = 0;
  bool _replacedByNextPlayer = false;
  bool _isTouchSplitActive = false;
  Timer? _osdClockTimer;

  /// The playback rate (plan 86, plan 85 item 7): 1.0 is
  /// normal speed. Offered for recordings only (see
  /// player_speed_policy); kept in this state only, like the
  /// caption and audio selections, and never persisted. mpv
  /// holds the rate on the player instance, so it carries
  /// over the in-place resume's re-open (plan 80) unchanged.
  double _playbackRate = 1.0;

  /// Whether mpv reports the current stream seekable,
  /// observed from its `seekable` property (player UI
  /// follow-up). Starts false — the skip buttons stay
  /// disabled until mpv gives a definite yes — and follows
  /// the property for the screen's lifetime. The buttons
  /// listen to this notifier directly, so no rebuild of
  /// this screen is involved when it flips. The property
  /// observation is registered on the player instance and
  /// dies with it; the notifier itself holds nothing that
  /// needs releasing.
  final ValueNotifier<bool> _seekable = ValueNotifier<bool>(false);

  /// The recording's chapter points (plan 112), loaded
  /// once as the screen opens (see [_loadChapters]).
  /// Empty — live viewing, a title without chapters, a
  /// load that failed — keeps the chapter buttons out
  /// of the transport rows and the ticks off the seek
  /// bar.
  List<Duration> _chapters = const [];

  /// How long playback may take to reach the playing state before
  /// the screen gives up with a timeout error (plan 29). Kept
  /// above mpv's network timeout (plan 30) so mpv's own classified
  /// error normally surfaces first and this stays a backstop.
  static const Duration startTimeout = Duration(seconds: 45);

  /// The diagnostics log and Fire TV helper, captured in [initState]
  /// (plan 104): dispose and the teardown it drives read no
  /// provider through ref — Riverpod 3 throws once the
  /// widget is deactivating, and a throw there aborts the
  /// teardown (see player_teardown_policy).
  late final DiagLog _diag;
  late final PlaybackEventRingLog? _ringLogSink;
  late final FireTvHelper _fireTvHelper;
  late final DesktopWindowController _desktopWindow;
  late final PipController _pipController;
  late final UiControlMode _initialUiMode;

  UiControlMode get _uiMode =>
      mounted ? ref.read(uiControlModeProvider) : _initialUiMode;

  static const MethodChannel _mediaKitVideoChannel = MethodChannel(
    'com.alexmercerind/media_kit_video',
  );

  bool _desktopFullscreen = false;
  bool _pipSupported = false;
  bool _inPipMode = false;
  bool _desktopPipHover = false;
  bool _lastAutoPipSent = false;
  bool _iosVideoOutputDetached = false;
  bool _pendingIosVideoOutputReattach = false;
  bool _iosPipStarting = false;
  bool _iosReattaching = false;
  final BackgroundSessionNotifier _bgNotifier = BackgroundSessionNotifier();
  bool _pausedByBackground = false;
  bool _releasedByBackgroundIdle = false;
  DateTime? _backgroundPausedAt;
  Timer? _backgroundIdleReleaseTimer;
  DateTime? _lastIosNowPlayingAt;
  String? _lastIosNowPlayingKey;
  StreamSubscription<bool>? _pipSubscription;
  bool _pointerOverControls = false;
  ChannelSwitchDirection? _hoveredChannelEdge;
  Timer? _desktopEdgeHideTimer;
  Duration? _scrubbingPosition;
  SeekPreviewController? _seekPreviewController;
  int? _seekPreviewEntry;
  Uint8List? _seekPreviewImage;
  bool _seekPreviewMapRetried = false;
  Timer? _orientationResetTimer;
  bool _touchPortraitOverlayOpen = false;
  Timer? _touchPortraitOverlayTimer;
  double _touchSwipeStartX = 0.0;
  double _touchSwipeDeltaX = 0.0;
  double _touchSwipeDeltaY = 0.0;
  bool? _touchFullscreenOverride;
  bool? _lastPhysicalLandscape;
  bool? _lastAppliedImmersive;

  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'playerRoot');
  final FocusScopeNode _osdFocusScopeNode = FocusScopeNode(
    debugLabel: 'playerOsdScope',
  );
  final FocusNode _osdFirstFocusNode = FocusNode(debugLabel: 'playerOsdFirst');
  final FocusNode _osdDetailButtonFocusNode = FocusNode(
    debugLabel: 'playerOsdDetailButton',
  );
  final FocusNode _detailFocusNode = FocusNode(debugLabel: 'playerDetail');
  final FocusNode _resumeButtonFocusNode = FocusNode(
    debugLabel: 'playerResumeButton',
  );
  final FocusNode _closeBannerFocusNode = FocusNode(
    debugLabel: 'playerCloseBannerButton',
  );
  final FocusNode _errorRetryFocusNode = FocusNode(
    debugLabel: 'playerErrorRetry',
  );
  final FocusNode _errorBackFocusNode = FocusNode(
    debugLabel: 'playerErrorBack',
  );
  final FocusNode _errorDiagnoseFocusNode = FocusNode(
    debugLabel: 'playerErrorDiagnose',
  );
  LiveFailureDiagnosis? _liveDiagnosis;
  bool _diagnosingLiveFailure = false;
  String? _liveDiagnosisProgress;
  int _liveDiagnosisSeq = 0;
  Future<void>? _activeDiagnosisFuture;
  AntennaSignalMonitor? _liveAntennaMonitor;
  AntennaMonitorState _antennaMonitorState = const AntennaMonitorState();
  bool _errorFromMidStream = false;
  Duration _lastLiveProgressPosition = Duration.zero;
  DateTime? _lastLiveProgressAt;
  int _liveSilentFreezeRecoveries = 0;
  DateTime? _lastLiveSilentFreezeRecoveryAt;
  final FocusNode _nextPlayNowFocusNode = FocusNode(
    debugLabel: 'nextEpPlayNow',
  );
  final FocusNode _nextCancelFocusNode = FocusNode(
    debugLabel: 'nextEpCancel',
  );
  final FocusNode _chaseSuggestSwitchFocusNode = FocusNode(
    debugLabel: 'chaseSuggestSwitch',
  );
  final FocusNode _chaseSuggestDismissFocusNode = FocusNode(
    debugLabel: 'chaseSuggestDismiss',
  );

  bool _nextEpisodeDismissed = false;
  bool _startingNextEpisode = false;
  int _lastRenderedNextCountdownSec = -1;

  bool _osdOpen = false;
  Timer? _osdTimer;
  late final AnimationController _osdFadeController;
  late final Animation<double> _osdFadeAnimation;
  int _displayedBufferAheadSeconds = 0;
  DateTime? _lastBufferBadgeUpdatedAt;
  bool _detailOpen = false;
  bool _exitConfirmOpen = false;
  DateTime? _suppressBackPopUntil;
  final ScrollController _detailScrollController = ScrollController();

  IconData? _hudIcon;
  String? _hudText;
  Timer? _hudTimer;

  bool _seekHudVisible = false;
  IconData? _seekHudIcon;
  String? _seekHudActionLabel;
  Timer? _seekHudTimer;

  Timer? _seekDebounceTimer;
  Duration _pendingSeekOffset = Duration.zero;
  Duration? _seekBasePosition;
  Duration? _committedSeekTarget;
  Timer? _committedSeekHoldTimer;

  Duration _duration = Duration.zero;
  Duration _bufferEndPosition = Duration.zero;
  Duration? _initialBufferPosition;
  double _bufferedAheadSeconds = 0.0;
  double _bufferingPercentage = 0.0;
  MpvBufferPlan? _bufferPlan;
  Directory? _usedDiskCacheDir;
  Timer? _preBufferPollTimer;
  bool _pollingBufferProps = false;
  bool _initialPlaybackStarted = false;
  Duration? _positionAtFirstFrame;
  int _lastObservedServedBytes = 0;
  DateTime? _lastLiveTransferTickAt;
  double _liveTransferAccumulatedSeconds = 0.0;
  int _demuxerFwBytes = 0;
  bool _preBufferingEnforcedPause = false;
  bool _osdBufferToppingUp = false;
  int _osdBufferTopUpTargetSeconds = 0;
  LiveRebufferRecoveryPolicy _liveRebufferRecovery = LiveRebufferRecoveryPolicy(
    configuredSeconds: 0,
  );
  bool _liveRebufferRecoveryInitialized = false;
  bool _isResumePreBuffering = false;
  bool _sustainedRebufferRecordedForCurrentStall = false;
  int _rebufferRecoveryActiveTargetSeconds = 0;
  bool _rebufferRecoveryToppingUp = false;
  DateTime? _lastStableRecoveryCheckAt;
  bool _checkingStableRecovery = false;
  int _startTimeoutDeferCount = 0;
  int _lastStartTimeoutServedBytes = 0;
  int _resumeWatchdogDeferCount = 0;
  int _lastResumeWatchdogServedBytes = 0;
  final LiveInstabilityDetector _liveInstabilityDetector =
      LiveInstabilityDetector();
  Timer? _rebufferInstabilityTimer;
  bool _showChaseSuggestionBanner = false;
  bool _chaseToggleInFlight = false;

  bool get _isNormalLive => widget.live && !widget.isChasePlayback;

  bool get _isAnyEnforcedBufferTopUp =>
      _osdBufferToppingUp || _rebufferRecoveryToppingUp;

  int get _activeRebufferWaitSeconds =>
      (_isNormalLive && _liveRebufferRecovery.enabled)
      ? _liveRebufferRecovery.targetWaitSeconds
      : (_bufferPlan?.rebufferWaitSeconds ?? 0);

  int get _activePreBufferWaitSeconds =>
      (_isResumePreBuffering && _isNormalLive && _liveRebufferRecovery.enabled)
      ? _liveRebufferRecovery.targetWaitSeconds
      : (_bufferPlan?.cachePauseWaitSeconds ?? 0);

  int _currentRebufferRecoverySeconds(int targetSeconds) =>
      computePreBufferSeconds(
        targetSeconds: targetSeconds,
        demuxerCacheDuration: _bufferedAheadSeconds,
        bufferingPercentage: _bufferingPercentage,
        bufferDeltaSeconds: _bufferDeltaSeconds,
        liveTransferSeconds: _liveTransferAccumulatedSeconds,
      );

  void _recordLiveRebufferRecovery(String source) {
    if (!_isNormalLive ||
        !_liveRebufferRecovery.enabled ||
        _userPaused ||
        _switchingChannel ||
        _conflictHandled ||
        _completed ||
        _sustainedRebufferRecordedForCurrentStall) {
      return;
    }
    _sustainedRebufferRecordedForCurrentStall = true;
    final res = _liveRebufferRecovery.recordSustainedRebuffer(_now());
    _lastStableRecoveryCheckAt = null;
    if (!res.escalated) return;
    _ringLog('rebuffer_escalate', {
      'level': res.level,
      'target': res.targetWaitSeconds,
      'countInWindow': res.countInWindow,
      'ahead': _bufferedAheadSeconds.toStringAsFixed(1),
      'reconn': _readProxyReconnecting(),
    });
    _showCustomCornerNotice(
      '回線が不安定なため、バッファ目標を${_formatOverlaySeconds(res.targetWaitSeconds)}に上げました',
    );
    final platform = _player.platform;
    if (platform is NativePlayer) {
      unawaited(
        platform.setProperty('cache-pause-wait', '${res.targetWaitSeconds}'),
      );
    }
    if (source == 'rebuffer_sustained' &&
        _buffering &&
        !_interrupted &&
        !_userPaused) {
      _rebufferRecoveryActiveTargetSeconds = res.targetWaitSeconds;
      _stallTimer?.cancel();
      _stallDeferCount = 0;
      _stallTimer = Timer(
        computeEffectiveStallTimeout(
          live: true,
          rebufferWaitSeconds: res.targetWaitSeconds,
        ),
        _onStallTimeout,
      );
      _startPreBufferPoller();
      if (mounted) setState(() {});
    }
  }

  bool _maybeEnforceRebufferRecoveryPause({required String where}) {
    if (!_isNormalLive ||
        !_initialPlaybackStarted ||
        _rebufferRecoveryActiveTargetSeconds <= 0 ||
        _rebufferRecoveryToppingUp ||
        _osdBufferToppingUp ||
        _userPaused ||
        _interrupted ||
        _conflictHandled ||
        _switchingChannel) {
      return false;
    }
    final target = _rebufferRecoveryActiveTargetSeconds;
    final curSec = _currentRebufferRecoverySeconds(target);
    if (curSec >= target - 1.0 || _isDemuxerCacheNearFull) {
      _rebufferRecoveryActiveTargetSeconds = 0;
      _ringLog('rebuffer_recovery_complete', {
        'level': _liveRebufferRecovery.level,
        'target': target,
        'cur': curSec,
        'enforcedPause': false,
        'cacheFull': _isDemuxerCacheNearFull,
      });
      return false;
    }
    _rebufferRecoveryToppingUp = true;
    _preBufferingEnforcedPause = true;
    _ringLog('rebuffer_recovery_enforced_pause', {
      'where': where,
      'level': _liveRebufferRecovery.level,
      'target': target,
      'cur': curSec,
      'ahead': _bufferedAheadSeconds.toStringAsFixed(1),
      'fwB': _demuxerFwBytes,
    });
    unawaited(_player.pause());
    _startPreBufferPoller();
    if (_stallTimer == null || !_stallTimer!.isActive) {
      _stallDeferCount = 0;
      _stallTimer = Timer(
        computeEffectiveStallTimeout(live: true, rebufferWaitSeconds: target),
        _onStallTimeout,
      );
    }
    if (mounted) setState(() {});
    return true;
  }

  void _checkLiveRebufferRecoveryStability(DateTime now) {
    if (!_isNormalLive ||
        !_liveRebufferRecovery.enabled ||
        _liveRebufferRecovery.level == 0) {
      _lastStableRecoveryCheckAt = null;
      return;
    }
    final stablePlaybackNow =
        _initialPlaybackStarted &&
        _playingNow &&
        !_buffering &&
        !_userPaused &&
        !_interrupted &&
        _error == null &&
        !_isPreBuffering &&
        !_isAnyEnforcedBufferTopUp;
    if (!stablePlaybackNow) {
      _liveRebufferRecovery.clearStableStreak();
      _lastStableRecoveryCheckAt = null;
      return;
    }
    final lastCheck = _lastStableRecoveryCheckAt;
    if (lastCheck != null &&
        now.difference(lastCheck) < const Duration(seconds: 60)) {
      return;
    }
    if (_checkingStableRecovery) return;
    _lastStableRecoveryCheckAt = now;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      _checkingStableRecovery = true;
      unawaited(
        platform
            .getProperty('demuxer-cache-duration')
            .then((rawDur) {
              final parsed = double.tryParse(rawDur);
              if (parsed != null && parsed.isFinite && parsed >= 0) {
                _bufferedAheadSeconds = parsed;
              }
            })
            .catchError((_) {})
            .whenComplete(() {
              _checkingStableRecovery = false;
              if (!mounted ||
                  !_isNormalLive ||
                  !_liveRebufferRecovery.enabled ||
                  _liveRebufferRecovery.level == 0 ||
                  !_initialPlaybackStarted ||
                  !_playingNow ||
                  _buffering ||
                  _userPaused ||
                  _interrupted ||
                  _error != null ||
                  _isPreBuffering ||
                  _isAnyEnforcedBufferTopUp ||
                  _switchingChannel ||
                  _conflictHandled) {
                return;
              }
              _applyLiveRebufferStabilityCheck(_now());
            }),
      );
      return;
    }
    _applyLiveRebufferStabilityCheck(now);
  }

  void _applyLiveRebufferStabilityCheck(DateTime checkNow) {
    final target = _liveRebufferRecovery.targetWaitSeconds;
    final ahead = math.max(_bufferedAheadSeconds, _bufferDeltaSeconds);
    final bufferAtTarget = ahead >= (target - liveRebufferStableMarginSeconds);
    final res = _liveRebufferRecovery.recordStablePlayback(
      checkNow,
      bufferAtTarget: bufferAtTarget,
    );
    if (!res.decayed) return;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      unawaited(
        platform.setProperty('cache-pause-wait', '${res.targetWaitSeconds}'),
      );
    }
    _ringLog('rebuffer_decay', {
      'level': res.level,
      'target': res.targetWaitSeconds,
      'stableSeconds': res.stableSeconds,
    });
  }

  void _ringLog(String event, [Map<String, Object?> fields = const {}]) {
    _ringLogSink?.record(event, fields);
  }

  bool get _isDemuxerCacheNearFull {
    final maxBytes = _bufferPlan?.demuxerMaxBytes ?? 0;
    if (maxBytes <= 0 || _demuxerFwBytes <= 0) return false;
    return _demuxerFwBytes >= ((maxBytes * 9) ~/ 10);
  }

  void _recordLiveInstability(String source) {
    if (!widget.live ||
        widget.isChasePlayback ||
        widget.onToggleChaseMode == null) {
      return;
    }
    if (_liveInstabilityDetector.recordEvent(_now())) {
      _ringLog('chase_suggest', {
        'source': source,
        'ahead': _bufferedAheadSeconds.toStringAsFixed(1),
      });
      if (mounted && !_showChaseSuggestionBanner) {
        setState(() => _showChaseSuggestionBanner = true);
        _focusChaseSuggestionBannerIfVisible();
      }
    }
  }

  void _focusChaseSuggestionBannerIfVisible() {
    if (!mounted || !_uiMode.isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_uiMode.isTv ||
          !_showChaseSuggestionBanner ||
          _osdOpen ||
          _detailOpen ||
          _interrupted ||
          _error != null ||
          _switchingChannel ||
          _conflictHandled) {
        return;
      }
      if (_chaseSuggestSwitchFocusNode.canRequestFocus) {
        _chaseSuggestSwitchFocusNode.requestFocus();
      }
    });
  }

  void _dismissChaseSuggestionBanner({bool fromBackKey = false}) {
    if (fromBackKey) {
      _suppressBackPopUntil = DateTime.now().add(
        const Duration(milliseconds: 450),
      );
    }
    _liveInstabilityDetector.dismiss();
    if (mounted) {
      setState(() => _showChaseSuggestionBanner = false);
    }
    if (_rootFocusNode.canRequestFocus) {
      _rootFocusNode.requestFocus();
    }
  }

  void _triggerChaseSuggestionSwitch() {
    if (mounted) {
      setState(() => _showChaseSuggestionBanner = false);
    }
    unawaited(_executeChaseModeToggle(true));
  }

  bool get _isPreBuffering {
    final plan = _bufferPlan;
    return plan != null &&
        plan.cachePauseInitial &&
        _activePreBufferWaitSeconds > 0 &&
        !_initialPlaybackStarted;
  }

  bool _maybeLatchInitialPlaybackStarted() {
    if (_initialPlaybackStarted) return false;
    final targetSec = (_bufferPlan?.cachePauseInitial == true)
        ? _activePreBufferWaitSeconds
        : 0;
    final ready = shouldLatchInitialPlaybackStarted(
      hasVideoFrame: _hasVideoFrame,
      playingNow: _playingNow,
      buffering: _buffering,
      positionAtFirstFrame: _positionAtFirstFrame,
      currentPosition: _effectiveRecordedPosition,
      preBufferTargetSeconds: targetSec,
      preBufferCurrentSeconds: _effectivePreBufferSeconds.toDouble(),
      cacheFull: _isDemuxerCacheNearFull,
    );
    if (!ready) return false;
    _initialPlaybackStarted = true;
    if (_audioStartup.onPlaybackStarted()) {
      _audioStartupTimer?.cancel();
      _audioStartupTimer = null;
      _diag(
        DiagCategory.playback,
        'player: recovered from transient startup AAC error',
      );
    }
    _isResumePreBuffering = false;
    _preBufferingEnforcedPause = false;
    _sustainedRebufferRecordedForCurrentStall = false;
    _lastStableRecoveryCheckAt = null;
    _maybeCancelStartWatchdog();
    _stopStartupTraceTimer();
    _startTraceCompleted = true;
    final plan = _bufferPlan;
    _ringLog('prebuf_complete', {
      'live': widget.live,
      'chase': widget.isChasePlayback,
      'target': targetSec,
      'cur': _effectivePreBufferSeconds,
      'fwB': _demuxerFwBytes,
      'cacheFull': _isDemuxerCacheNearFull,
    });
    final activeRebufferWait = _activeRebufferWaitSeconds;
    final platform = _player.platform;
    if (plan != null &&
        activeRebufferWait != targetSec &&
        platform is NativePlayer) {
      unawaited(
        platform.setProperty('cache-pause-wait', '$activeRebufferWait'),
      );
      _diag(
        DiagCategory.playback,
        'player: post-start cache-pause-wait -> ${activeRebufferWait}s',
      );
    }
    if (!_buffering) {
      _stopPreBufferPoller();
    }
    final startedAt = _openStartedAt;
    if (startedAt != null && startedAt.isRunning) {
      startedAt.stop();
      _diag(
        DiagCategory.playback,
        'player: initial playback started in ${startedAt.elapsedMilliseconds} ms '
        '(live=${widget.live}, mobile=${widget.liveUseMobile})',
      );
      _logPlaybackTrace(
        'started in ${startedAt.elapsedMilliseconds}ms (${_buildCompactDiagnosticsSummary()})',
      );
    }
    if (Platform.isIOS) {
      _syncIosNowPlaying(force: true);
    }
    return true;
  }

  void _maybeCancelStartWatchdog() {
    if (_isPreBuffering && !_initialPlaybackStarted) return;
    if (shouldCancelStartWatchdog(
      hasVideoFrame: _hasVideoFrame,
      playingNow: _playingNow,
      buffering: _buffering,
      initialPlaybackStarted: _initialPlaybackStarted,
    )) {
      _watchdog?.cancel();
    }
  }

  void _logPlaybackTrace(String message) {
    debugPrint('[tmhb:play] $message');
  }

  void _startStartupTraceTimer() {
    _startupTraceTimer?.cancel();
    _startTraceCompleted = false;
    _startupTraceTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _startTraceCompleted || _initialPlaybackStarted || _error != null) {
        _stopStartupTraceTimer();
        return;
      }
      final elapsedMs = _openStartedAt?.elapsedMilliseconds ?? 0;
      _logPlaybackTrace(
        'wait +${(elapsedMs / 1000).toStringAsFixed(1)}s ${_buildCompactDiagnosticsSummary()}',
      );
    });
  }

  void _stopStartupTraceTimer() {
    _startupTraceTimer?.cancel();
    _startupTraceTimer = null;
  }

  String _buildCompactDiagnosticsSummary() {
    var cipher = -1;
    var plain = -1;
    var served = -1;
    var reqs = -1;
    var reconnectErrs = 0;
    Object? rawUpstream;
    if (widget.session case final StreamTransferMetrics transfer) {
      served = transfer.servedBytes;
      reconnectErrs = transfer.consecutiveReconnectErrors;
    }
    if (widget.session case final StreamDiagnosticMetrics diagMetrics) {
      cipher = diagMetrics.cipherBytes;
      plain = diagMetrics.plaintextBytes;
      reqs = diagMetrics.downstreamRequestCount;
      rawUpstream = diagMetrics.lastUpstreamError;
    }
    final upstream = describeStreamErrorSafely(rawUpstream);
    return 'cipher=${cipher}B plain=${plain}B served=${served}B '
        'reqs=$reqs reconErr=$reconnectErrs up=$upstream '
        'playingNow=$_playingNow playing=$_playing buf=$_buffering frame=$_hasVideoFrame '
        'v=${_tracks.video.length} a=${_tracks.audio.length} s=${_tracks.subtitle.length}';
  }

  double get _bufferDeltaSeconds {
    if (_bufferEndPosition <= Duration.zero) return 0.0;
    final base = _effectiveRecordedPosition > Duration.zero
        ? _effectiveRecordedPosition
        : _initialBufferPosition;
    if (base == null) return 0.0;
    final diff = _bufferEndPosition - base;
    return diff > Duration.zero ? diff.inMilliseconds / 1000.0 : 0.0;
  }

  int get _effectivePreBufferSeconds {
    final target = _activePreBufferWaitSeconds;
    final transferFallback = widget.live
        ? _liveTransferAccumulatedSeconds
        : math.min(
            _liveTransferAccumulatedSeconds,
            math.max(0, target - 1).toDouble(),
          );
    return computePreBufferSeconds(
      targetSeconds: target,
      demuxerCacheDuration: _bufferedAheadSeconds,
      bufferingPercentage: _bufferingPercentage,
      bufferDeltaSeconds: _bufferDeltaSeconds,
      liveTransferSeconds: transferFallback,
    );
  }

  int get _effectiveLoadingCurrentSeconds {
    final activeTarget = _initialPlaybackStarted
        ? (_rebufferRecoveryActiveTargetSeconds > 0
              ? _rebufferRecoveryActiveTargetSeconds
              : _activeRebufferWaitSeconds)
        : _activePreBufferWaitSeconds;
    if (activeTarget > 0 && _isPreBuffering) {
      return _effectivePreBufferSeconds;
    }
    if (activeTarget > 0) {
      return computePreBufferSeconds(
        targetSeconds: activeTarget,
        demuxerCacheDuration: _bufferedAheadSeconds,
        bufferingPercentage: _bufferingPercentage,
        bufferDeltaSeconds: _bufferDeltaSeconds,
        liveTransferSeconds: widget.live ? _liveTransferAccumulatedSeconds : 0.0,
      );
    }
    final best = math.max(
      _bufferedAheadSeconds,
      math.max(
        _bufferDeltaSeconds,
        widget.live ? _liveTransferAccumulatedSeconds : 0.0,
      ),
    );
    return best.isFinite && best > 0 ? best.floor() : 0;
  }

  bool get _shouldPollLiveBuffering =>
      _isPreBuffering ||
      _isAnyEnforcedBufferTopUp ||
      _rebufferRecoveryActiveTargetSeconds > 0 ||
      _preBufferingEnforcedPause ||
      ((widget.live ||
              (!widget.isChasePlayback &&
                  !widget.isInProgressRecording &&
                  _activeRebufferWaitSeconds > 5)) &&
          _activePreBufferWaitSeconds > 0 &&
          (!_initialPlaybackStarted || _buffering));

  void _startPreBufferPoller() {
    if (_preBufferPollTimer != null) return;
    _preBufferPollTimer = Timer.periodic(const Duration(milliseconds: 500), (
      _,
    ) {
      if (!mounted || !_shouldPollLiveBuffering) {
        _stopPreBufferPoller();
        return;
      }
      unawaited(_pollMpvBufferProperties());
    });
    unawaited(_pollMpvBufferProperties());
  }

  void _stopPreBufferPoller() {
    _preBufferPollTimer?.cancel();
    _preBufferPollTimer = null;
  }

  Future<void> _pollMpvBufferProperties() async {
    if (_pollingBufferProps || !mounted) return;
    final platform = _player.platform;
    _pollingBufferProps = true;
    final prevLoadSec = _effectiveLoadingCurrentSeconds;
    final prevPct = _bufferingPercentage.round();
    final prevAheadFloor = _bufferedAheadSeconds.floor();
    final prevCacheStart = _liveCacheStartSec;
    final prevCacheEnd = _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
    final prevPos = _liveTimePosSec;
    try {
      if (platform is NativePlayer) {
        var parsedCacheDuration = 0.0;
        try {
          final rawDur = await platform.getProperty('demuxer-cache-duration');
          final parsed = double.tryParse(rawDur);
          if (parsed != null && parsed.isFinite && parsed >= 0) {
            parsedCacheDuration = parsed;
            _bufferedAheadSeconds = parsed;
          }
        } catch (_) {}
        double? polledPlaybackTime;
        double? polledTimePos;
        if (widget.live &&
            (_liveDelayedByPause || !_playingNow || _seekHudVisible || _osdOpen)) {
          try {
            final posProps = await Future.wait<String>([
              _safeGetProp(platform, 'playback-time'),
              _safeGetProp(platform, 'time-pos'),
            ]);
            final pb = double.tryParse(posProps[0]);
            if (pb != null && pb.isFinite) polledPlaybackTime = pb;
            final tp = double.tryParse(posProps[1]);
            if (tp != null && tp.isFinite) polledTimePos = tp;
            if (polledPlaybackTime != null || polledTimePos != null) {
              _liveTimePosSec = polledPlaybackTime ?? polledTimePos;
            }
          } catch (_) {}
        }
        try {
          final rawState = await platform.getProperty('demuxer-cache-state');
          final range = parseDemuxerCacheStateRange(
            rawState,
            currentPosSeconds:
                polledPlaybackTime ?? polledTimePos ?? _liveTimePosSec,
          );
          if (range != null) {
            if (range.fwBytes != null) {
              _demuxerFwBytes = range.fwBytes!;
            }
            final earliestStart =
                range.earliestStartSeconds ?? range.startSeconds;
            final liveEdge = range.liveEdgeSeconds ?? range.endSeconds;
            _liveCacheStartSec = earliestStart;
            _liveCacheEndSec = range.endSeconds;
            _liveCacheLiveEdgeSec = liveEdge;
            _updateLiveStreamEpochFromLiveEdge(liveEdge, _now());
            if (polledPlaybackTime != null ||
                polledTimePos != null ||
                _liveTimePosSec != null) {
              _liveTimePosSec = resolveLiveCacheCoordinatePos(
                playbackTimeSeconds: polledPlaybackTime ?? _liveTimePosSec,
                timePosSeconds: polledTimePos,
                cacheStartSeconds: earliestStart,
                cacheEndSeconds: liveEdge,
                fallbackSeconds: liveEdge,
              );
            }
            final aheadFromRange = _liveTimePosSec != null
                ? math.max(0.0, liveEdge - _liveTimePosSec!)
                : null;
            final stateDur = range.cacheDurationSeconds;
            if (stateDur != null &&
                (stateDur > _bufferedAheadSeconds || parsedCacheDuration <= 0)) {
              _bufferedAheadSeconds = stateDur;
            } else if (aheadFromRange != null && parsedCacheDuration <= 0) {
              _bufferedAheadSeconds = aheadFromRange;
            }
          } else {
            final parsed = parseDemuxerCacheStateDuration(rawState);
            if (parsed != null &&
                (parsed > _bufferedAheadSeconds || parsedCacheDuration <= 0)) {
              _bufferedAheadSeconds = parsed;
            }
          }
        } catch (_) {}
        try {
          final rawPct = await platform.getProperty('cache-buffering-state');
          final parsed = double.tryParse(rawPct);
          if (parsed != null && parsed.isFinite) {
            _bufferingPercentage = parsed.clamp(0.0, 100.0).toDouble();
          }
        } catch (_) {}
      }
      if (_shouldPollLiveBuffering) {
        if (widget.session case final StreamTransferMetrics metrics) {
          final next = advanceLiveTransferSeconds(
            currentAccumulatedSeconds: _liveTransferAccumulatedSeconds,
            previousServedBytes: _lastObservedServedBytes,
            previousTickAt: _lastLiveTransferTickAt,
            servedBytes: metrics.servedBytes,
            firstByteServedAt: metrics.firstByteServedAt,
            lastByteServedAt: metrics.lastByteServedAt,
            now: DateTime.now(),
          );
          _liveTransferAccumulatedSeconds = next.accumulatedSeconds;
          _lastObservedServedBytes = next.lastServedBytes;
          _lastLiveTransferTickAt = next.lastTickAt;
        }
      }
      if (!mounted) return;
      if (widget.live &&
          !_initialPlaybackStarted &&
          _isPreBuffering &&
          !_isAnyEnforcedBufferTopUp &&
          !_userPaused) {
        final targetSec = _activePreBufferWaitSeconds;
        final curSec = _effectivePreBufferSeconds;
        if (_playingNow && curSec < targetSec - 1 && !_isDemuxerCacheNearFull) {
          if (!_preBufferingEnforcedPause) {
            _preBufferingEnforcedPause = true;
            _ringLog('early_unpause_enforced_pause', {
              'where': 'poll',
              'target': targetSec,
              'cur': curSec,
              'fwB': _demuxerFwBytes,
            });
            unawaited(_player.pause());
          }
        } else if (_preBufferingEnforcedPause &&
            !_playingNow &&
            (curSec >= targetSec - 0.5 || _isDemuxerCacheNearFull)) {
          _preBufferingEnforcedPause = false;
          unawaited(_player.play());
        }
      }
      if (_osdBufferToppingUp) {
        final topTarget = _osdBufferTopUpTargetSeconds;
        final curTopUp = computePreBufferSeconds(
          targetSeconds: topTarget,
          demuxerCacheDuration: _bufferedAheadSeconds,
          bufferingPercentage: _bufferingPercentage,
          bufferDeltaSeconds: _bufferDeltaSeconds,
          liveTransferSeconds: _liveTransferAccumulatedSeconds,
        );
        if (curTopUp >= topTarget - 0.5 ||
            _isDemuxerCacheNearFull ||
            _userPaused) {
          _osdBufferToppingUp = false;
          _preBufferingEnforcedPause = false;
          if (platform is NativePlayer && _bufferPlan != null) {
            unawaited(
              platform.setProperty(
                'cache-pause-wait',
                '$_activeRebufferWaitSeconds',
              ),
            );
          }
          if (!_userPaused) {
            unawaited(_player.play());
            _showCustomCornerNotice(
              'バッファを ${_formatOverlaySeconds(topTarget)} まで蓄積しました',
            );
          }
          _ringLog('topup_complete', {
            'target': topTarget,
            'cur': curTopUp,
            'fwB': _demuxerFwBytes,
            'cacheFull': _isDemuxerCacheNearFull,
          });
        }
      }
      if (_rebufferRecoveryToppingUp) {
        final recTarget = _rebufferRecoveryActiveTargetSeconds;
        final curRec = _currentRebufferRecoverySeconds(recTarget);
        if (recTarget <= 0 ||
            curRec >= recTarget - 0.5 ||
            _isDemuxerCacheNearFull ||
            _userPaused) {
          _rebufferRecoveryToppingUp = false;
          _preBufferingEnforcedPause = false;
          _rebufferRecoveryActiveTargetSeconds = 0;
          _stallTimer?.cancel();
          _stallDeferCount = 0;
          _ringLog('rebuffer_recovery_complete', {
            'level': _liveRebufferRecovery.level,
            'target': recTarget,
            'cur': curRec,
            'enforcedPause': true,
            'cacheFull': _isDemuxerCacheNearFull,
          });
          if (!_userPaused) {
            _sustainedRebufferRecordedForCurrentStall = false;
            unawaited(_player.play());
          }
        }
      } else if (_rebufferRecoveryActiveTargetSeconds > 0 &&
          !_buffering &&
          _playingNow) {
        _maybeEnforceRebufferRecoveryPause(where: 'poll');
      }
      final latched = _maybeLatchInitialPlaybackStarted();
      final nextLoadSec = _effectiveLoadingCurrentSeconds;
      final nextPct = _bufferingPercentage.round();
      final liveRangeChanged = hasLiveCacheRangeDisplayChanged(
        prevStart: prevCacheStart,
        prevEnd: prevCacheEnd,
        prevPos: prevPos,
        nextStart: _liveCacheStartSec,
        nextEnd: _liveCacheLiveEdgeSec ?? _liveCacheEndSec,
        nextPos: _liveTimePosSec,
      );
      if (latched ||
          (_shouldPollLiveBuffering &&
              (nextLoadSec != prevLoadSec || nextPct != prevPct)) ||
          (_proxyReconnecting &&
              _bufferedAheadSeconds.floor() != prevAheadFloor) ||
          (_seekHudVisible &&
              (_bufferedAheadSeconds.floor() != prevAheadFloor ||
                  liveRangeChanged)) ||
          (_osdOpen && (_syncDisplayedBufferBadge() || liveRangeChanged))) {
        setState(() {});
      }
    } finally {
      _pollingBufferProps = false;
    }
  }

  static const Duration _rewindStep = PlayerScreen.rewindStep;
  static const Duration _forwardStep = PlayerScreen.forwardStep;
  static const List<int> _autoResumeBackoffSeconds = [3, 5, 8, 10];

  void _onVideoRectChanged() {
    final r = _videoController.rect.value;
    if (!_hasVideoFrame &&
        r != null &&
        r.width > 0 &&
        r.height > 0 &&
        mounted) {
      _logPlaybackTrace(
        'first frame rect=${r.width.toInt()}x${r.height.toInt()} at ${_openStartedAt?.elapsedMilliseconds ?? 0}ms',
      );
      setState(() {
        _hasVideoFrame = true;
        _positionAtFirstFrame ??= _lastPosition;
        _maybeLatchInitialPlaybackStarted();
      });
      _maybeCancelStartWatchdog();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _osdFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 160),
    )..addStatusListener((status) {
      if ((status == AnimationStatus.dismissed ||
              status == AnimationStatus.completed) &&
          mounted) {
        setState(() {});
      }
    });
    _osdFadeAnimation = CurvedAnimation(
      parent: _osdFadeController,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );
    _miniEpgAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
    )..addStatusListener((status) {
      if ((status == AnimationStatus.dismissed ||
              status == AnimationStatus.completed) &&
          mounted) {
        setState(() {});
      }
    });
    _miniEpgSlideAnimation = CurvedAnimation(
      parent: _miniEpgAnimController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _diag = ref.read(diagLogProvider);
    _ringLogSink = ref.read(playbackEventRingLogProvider);
    _fireTvHelper = ref.read(fireTvHelperProvider);
    _desktopWindow = ref.read(desktopWindowControllerProvider);
    _pipController = ref.read(pipControllerProvider);
    _bgNotifier.setOnStopRequested(
      () => unawaited(
        _releaseSessionForBackgroundIdle(fromNotificationAction: true),
      ),
    );
    if (Platform.isIOS) {
      unawaited(_bgNotifier.requestPermission());
    }
    _initialUiMode = ref.read(uiControlModeProvider);
    _androidSdkInt = ref.read(androidSdkIntProvider);
    _useLegacySyncMpvInit = shouldUseLegacySyncMpvInit(
      isAndroid: Platform.isAndroid,
      androidSdkInt: _androidSdkInt,
    );
    _hwdecMode = ref.read(videoHwdecModeProvider);
    _deinterlaceMode = ref.read(deinterlaceModeProvider);
    _chapterCoalescer = ChapterSeekCoalescer(
      (target) => unawaited(_commitChapterSeek(target)),
    );
    _subtitlesOn = ref.read(subtitlesEnabledProvider);
    _jikkyoOn = ref.read(jikkyoEnabledProvider);
    _currentLiveChannel = widget.currentLiveChannel;
    _liveSwitchChannels = List<LiveChannelSwitchEntry>.of(
      widget.liveSwitchChannels,
    );
    _currentLiveSwitchIndex = widget.currentLiveSwitchIndex;
    _liveChannelNumbers = Map<String, String>.of(
      widget.initialLiveChannelNumbers,
    );
    _liveChannelLogos = Map<String, Uint8List>.of(
      widget.initialLiveChannelLogos,
    );
    _allBandsMiniEpg = widget.initialAllBandsMiniEpg;
    if (widget.live &&
        widget.loadLiveChannelMetadata != null &&
        (_liveChannelNumbers.isEmpty || _liveChannelLogos.isEmpty)) {
      unawaited(_loadLiveChannelMetadata());
    }
    _recordedChannelNumber = widget.initialRecordedChannelNumber;
    _recordedChannelLogo = widget.initialRecordedChannelLogo;
    if (!widget.live &&
        widget.loadRecordedChannelMetadata != null &&
        (_recordedChannelNumber == null || _recordedChannelLogo == null)) {
      unawaited(_loadRecordedChannelMetadata());
    }
    _liveBandGuideEvents = {
      for (final entry in widget.initialLiveBandGuideEvents.entries)
        entry.key: List<EpgEvent>.of(entry.value),
    };
    _liveGuideEvents = List<EpgEvent>.of(widget.initialLiveGuideEvents);
    if (_liveGuideEvents.isEmpty && _currentLiveChannel != null) {
      final seeded = _liveBandGuideEvents[liveServiceKey(_currentLiveChannel!)];
      if (seeded != null && seeded.isNotEmpty) {
        _liveGuideEvents = List<EpgEvent>.of(seeded);
      }
    }
    _touchFullscreenOverride =
        PlayerSessionFullscreenHandoff.touchFullscreenOverride;
    _desktopFullscreen = PlayerSessionFullscreenHandoff.desktopFullscreen;
    _inPipMode = PlayerSessionFullscreenHandoff.desktopPip;
    unawaited(_initPip());
    _recordLiveChannelProgramSnapshot(_activeLiveChannel);
    if (_initialUiMode.isTouch &&
        !PlayerSessionFullscreenHandoff.touchLandscapeLocked) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    }
    if (_initialUiMode.isTv) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
      unawaited(_fireTvHelper.setMediaVolumeMax());
    } else if (_initialUiMode.isDesktop) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
    _player = _useLegacySyncMpvInit
        ? Player(configuration: const PlayerConfiguration(async: false))
        : Player();
    unawaited(_applyPlayerVolume());
    final iosInitialHwdec = resolveInitialVideoControllerHwdec(
      isIos: Platform.isIOS,
      hwdecMode: _hwdecMode,
    );
    _videoController = _hwdecMode == VideoHwdecMode.software
        ? VideoController(
            _player,
            configuration: const VideoControllerConfiguration(
              enableHardwareAcceleration: false,
            ),
          )
        : iosInitialHwdec != null
        ? VideoController(
            _player,
            configuration: VideoControllerConfiguration(hwdec: iosInitialHwdec),
          )
        : VideoController(_player);
    if (_useLegacySyncMpvInit) {
      unawaited(_kickLegacyMpvAfterInit());
    }
    _videoController.rect.addListener(_onVideoRectChanged);
    _wakelockSession = ref.read(playbackWakelockProvider).openSession();
    _watchdog = Timer(startTimeout, _onStartTimeout);
    _proxyReconnectTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) {
        if (!mounted || _conflictHandled || _switchingChannel) return;
        _sampleThroughputTick();
        final wasReconnecting = _proxyReconnecting;
        final next = _readProxyReconnecting();
        if (next != _proxyReconnecting) {
          setState(() => _proxyReconnecting = next);
        }
        if (wasReconnecting && !next && widget.live) {
          _reanchorLiveEpochAfterReconnect = true;
          unawaited(_pollMpvBufferProperties());
        } else if (next && _initialPlaybackStarted && !_interrupted) {
          unawaited(_pollMpvBufferProperties());
        }
        // Live silent-freeze watchdog: catch mpv freezing on a corrupted
        // MPEG-TS frame where playing=true & buffering=false yet position
        // stops advancing altogether.
        _checkLiveRebufferRecoveryStability(_now());
        if (widget.live &&
            _initialPlaybackStarted &&
            _playingNow &&
            !_buffering &&
            !_userPaused &&
            !_interrupted &&
            _error == null &&
            !_isPreBuffering &&
            !_isAnyEnforcedBufferTopUp) {
          final now = _now();
          final lastAdvance = _lastLiveProgressAt;
          if (lastAdvance == null) {
            _lastLiveProgressPosition = _lastPosition;
            _lastLiveProgressAt = now;
          } else if (now.difference(lastAdvance) >=
              const Duration(seconds: 12)) {
            _lastLiveProgressAt = now;
            final recentRecovery =
                _lastLiveSilentFreezeRecoveryAt != null &&
                now.difference(_lastLiveSilentFreezeRecoveryAt!) <
                    const Duration(seconds: 45);
            _diag(
              DiagCategory.playback,
              'player: live silent freeze detected (no position advance '
              'for >=12s while buffering=false, recoveries=$_liveSilentFreezeRecoveries)',
            );
            _ringLog('live_silent_freeze', {
              'posMs': _lastPosition.inMilliseconds,
              'recoveries': _liveSilentFreezeRecoveries,
            });
            if (!recentRecovery) {
              _liveSilentFreezeRecoveries = 1;
              _lastLiveSilentFreezeRecoveryAt = now;
              unawaited(_resume());
            } else {
              _liveSilentFreezeRecoveries++;
              _lastLiveSilentFreezeRecoveryAt = now;
              _enterInterruptedState('映像が停止したため再接続しています。');
            }
          }
        } else {
          _lastLiveProgressAt = null;
        }
      },
    );
    _superimposeSyncTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _syncSuperimposeTick(),
    );
    if (_jikkyoOn) {
      _startOrRestartJikkyo();
    }
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (_conflictHandled || _switchingChannel) return;
        _diag(DiagCategory.playback, 'player: playing=$playing');
        if (!_initialPlaybackStarted) {
          _logPlaybackTrace(
            'mpv playing=$playing buf=$_buffering frame=$_hasVideoFrame +${_openStartedAt?.elapsedMilliseconds ?? 0}ms',
          );
        }
        _wakelockSession.setPlaying(playing);
        final wasPlaying = _playingNow;
        var enforcedPauseNow = false;
        if (playing &&
            widget.live &&
            !_initialPlaybackStarted &&
            _isPreBuffering &&
            !_isAnyEnforcedBufferTopUp &&
            !_userPaused) {
          final targetSec = _activePreBufferWaitSeconds;
          final curSec = _effectivePreBufferSeconds;
          if (curSec < targetSec - 1 && !_isDemuxerCacheNearFull) {
            enforcedPauseNow = true;
            if (!_preBufferingEnforcedPause) {
              _preBufferingEnforcedPause = true;
              _ringLog('early_unpause_enforced_pause', {
                'where': 'playing_stream',
                'target': targetSec,
                'cur': curSec,
                'fwB': _demuxerFwBytes,
              });
              unawaited(_player.pause());
            }
          }
        } else if (playing &&
            _initialPlaybackStarted &&
            _rebufferRecoveryActiveTargetSeconds > 0 &&
            !_buffering &&
            !_isAnyEnforcedBufferTopUp) {
          enforcedPauseNow = _maybeEnforceRebufferRecoveryPause(
            where: 'playing_stream',
          );
        }
        if (widget.live && _playing) {
          if (!playing) {
            if (!_buffering &&
                !_interrupted &&
                _initialPlaybackStarted &&
                !_preBufferingEnforcedPause &&
                !_isAnyEnforcedBufferTopUp) {
              _markLivePaused(notify: false);
            } else if (_liveDelayedByPause) {
              _livePausedAt ??= _now();
            }
          } else if (!enforcedPauseNow && !_isAnyEnforcedBufferTopUp) {
            if (_livePausedAt != null) {
              if (_liveDelayedByPause) {
                final pauseDelta =
                    _now().difference(_livePausedAt!).inMilliseconds / 1000.0;
                if (pauseDelta > 0) {
                  _liveEstimatedLagSeconds += pauseDelta;
                }
              }
              _livePausedAt = null;
            }
          }
        }
        if (mounted) {
          setState(() {
            _playingNow = playing;
            if (playing && !enforcedPauseNow && !_isAnyEnforcedBufferTopUp) {
              _playing = true;
              _userPaused = false;
              _interrupted = false;
              _interruptDetail = null;
              if (!_buffering) _resuming = false;
            }
            _maybeLatchInitialPlaybackStarted();
          });
        } else {
          _playingNow = playing;
          if (playing && !enforcedPauseNow && !_isAnyEnforcedBufferTopUp) {
            _playing = true;
            _userPaused = false;
            if (!_buffering) _resuming = false;
          }
          _maybeLatchInitialPlaybackStarted();
        }
        if (Platform.isIOS) {
          if (_inPipMode) {
            unawaited(
              _pipController.updatePlaybackState(
                isPlaying: playing,
                isLive: widget.live,
              ),
            );
          }
          _syncIosNowPlaying(force: true);
        }
        if (playing && !enforcedPauseNow && !_isAnyEnforcedBufferTopUp) {
          _maybeCancelStartWatchdog();
          if (!_buffering) {
            _resumeWatchdogTimer?.cancel();
            _autoResumeAttempts = 0;
            _sustainedRebufferRecordedForCurrentStall = false;
          }
          _autoResumeTimer?.cancel();
          _autoResumeCountdown = 0;
          _autoResumeDisabled = false;
          // A (re)start clears any interruption state
          // (plan 80): playback is running again, whether it
          // recovered on its own or the user resumed it.
          _stallTimer?.cancel();
          _stallDeferCount = 0;
          _bufferingSincePlaying = false;
          if (widget.live && _liveDelayedByPause) {
            unawaited(_updateLiveCatchUpSpeed(immediate: true));
          }
        } else if (wasPlaying && !playing && !_rebufferRecoveryToppingUp) {
          _onPlaybackStopped();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (_conflictHandled || _switchingChannel) return;
        _diag(DiagCategory.playback, 'player: buffering=$buffering');
        if (!_initialPlaybackStarted) {
          _logPlaybackTrace(
            'mpv buffering=$buffering playingNow=$_playingNow frame=$_hasVideoFrame +${_openStartedAt?.elapsedMilliseconds ?? 0}ms',
          );
        }
        if (_playingNow) {
          // Buffering while mpv is trying to play is the
          // signature the plan-78 stalls left just before
          // mpv stopped (plan 80); buffering clearing again
          // while playing is a recovery and clears it.
          _bufferingSincePlaying = buffering;
        }
        if (!buffering) {
          _rebufferInstabilityTimer?.cancel();
          _rebufferInstabilityTimer = null;
          final enforcedRecovery = _maybeEnforceRebufferRecoveryPause(
            where: 'buffering_end',
          );
          if (!enforcedRecovery && !_rebufferRecoveryToppingUp) {
            _stallTimer?.cancel();
            _stallDeferCount = 0;
            if (_playingNow) {
              _resumeWatchdogTimer?.cancel();
              _resuming = false;
              _autoResumeAttempts = 0;
              _sustainedRebufferRecordedForCurrentStall = false;
              if (!_decodeStatusLogged) {
                _decodeStatusLogged = true;
                unawaited(_logDecodeStatus());
              }
            }
          }
        } else if (_playingNow &&
            _initialPlaybackStarted &&
            !_interrupted &&
            !_userPaused) {
          _ringLog('rebuffer_start', {
            'ahead': _bufferedAheadSeconds.toStringAsFixed(1),
            'reconn': _readProxyReconnecting(),
            'level': _liveRebufferRecovery.level,
            'target': _activeRebufferWaitSeconds,
          });
          if (_rebufferInstabilityTimer == null ||
              !_rebufferInstabilityTimer!.isActive) {
            _rebufferInstabilityTimer = Timer(
              kMinInstabilityRebufferDuration,
              () {
                if (!mounted ||
                    !_buffering ||
                    !_playingNow ||
                    _interrupted ||
                    _userPaused) {
                  return;
                }
                _recordLiveInstability('rebuffer_sustained');
                _recordLiveRebufferRecovery('rebuffer_sustained');
              },
            );
          }
          if (_stallTimer == null || !_stallTimer!.isActive) {
            final waitSec = _activeRebufferWaitSeconds;
            final timeout = computeEffectiveStallTimeout(
              live: widget.live,
              rebufferWaitSeconds: waitSec,
            );
            _stallTimer = Timer(timeout, _onStallTimeout);
          }
        }
        if (widget.live &&
            widget.onCheckRecordingConflict != null &&
            !_conflictHandled) {
          if (buffering) {
            _startLiveConflictPoller();
          } else {
            _stopLiveConflictPoller();
          }
        }
        final changed = _buffering != buffering;
        if (buffering && !_buffering && _initialPlaybackStarted && widget.live) {
          _liveTransferAccumulatedSeconds = 0.0;
          _lastLiveTransferTickAt = null;
          if (widget.session case final StreamTransferMetrics metrics) {
            _lastObservedServedBytes = metrics.servedBytes;
          }
        }
        _buffering = buffering;
        if (_shouldPollLiveBuffering) {
          _startPreBufferPoller();
        }
        final latched = _maybeLatchInitialPlaybackStarted();
        _maybeCancelStartWatchdog();
        if (mounted && (changed || latched)) {
          setState(() {});
        }
      }),
    );
    _subscriptions.add(
      _player.stream.width.listen((width) {
        if (!_hasVideoFrame && width != null && width > 0 && mounted) {
          _logPlaybackTrace(
            'first frame width=$width at ${_openStartedAt?.elapsedMilliseconds ?? 0}ms',
          );
          setState(() {
            _hasVideoFrame = true;
            _positionAtFirstFrame ??= _lastPosition;
            _maybeLatchInitialPlaybackStarted();
          });
          _maybeCancelStartWatchdog();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        _diag(DiagCategory.playback, 'player: completed=$completed');
        _completed = completed;
        if (completed && !widget.live && _playing) {
          _handleRecordedCompletion('mpv completed');
        }
      }),
    );
    _subscriptions.add(
      _player.stream.position.listen((position) {
        _lastPosition = position;
        if (widget.live &&
            _initialPlaybackStarted &&
            _playingNow &&
            !_buffering &&
            !_userPaused) {
          if (_lastLiveProgressAt == null ||
              (position - _lastLiveProgressPosition).abs() >=
                  const Duration(milliseconds: 250)) {
            _lastLiveProgressPosition = position;
            _lastLiveProgressAt = _now();
          }
        }
        if (widget.isChasePlayback) {
          if (widget.session case final ChasePositionTrackable trackable) {
            trackable.updatePlaybackPosition(_effectiveRecordedPosition);
          }
        }
        var shouldRebuild = false;
        if (!_initialPlaybackStarted &&
            _hasVideoFrame &&
            _maybeLatchInitialPlaybackStarted()) {
          shouldRebuild = true;
        }
        final committed = _committedSeekTarget;
        if (committed != null &&
            (_effectiveRecordedPosition - committed).abs() <=
                const Duration(seconds: 2)) {
          _committedSeekTarget = null;
          _committedSeekHoldTimer?.cancel();
          if (_seekHudVisible) shouldRebuild = true;
        }
        final countdown = _currentNextEpisodeCountdown();
        final nextSec = countdown.visible ? countdown.remainingSeconds : -1;
        if (nextSec != _lastRenderedNextCountdownSec) {
          _lastRenderedNextCountdownSec = nextSec;
          shouldRebuild = true;
        }
        if (shouldRebuild && mounted) setState(() {});
        if (Platform.isIOS) {
          _syncIosNowPlaying();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.duration.listen((duration) {
        if (duration > Duration.zero && duration != _duration) {
          if (mounted) {
            setState(() => _duration = duration);
          } else {
            _duration = duration;
          }
        }
      }),
    );
    _subscriptions.add(
      _player.stream.buffer.listen((bufferEnd) {
        final prevLoadSec = _effectiveLoadingCurrentSeconds;
        final prevDeltaFloor = _bufferDeltaSeconds.floor();
        if (bufferEnd > Duration.zero && _initialBufferPosition == null) {
          _initialBufferPosition = bufferEnd <= const Duration(seconds: 5)
              ? Duration.zero
              : bufferEnd;
        }
        if (bufferEnd != _bufferEndPosition) {
          _bufferEndPosition = bufferEnd;
          if (mounted &&
              ((_shouldPollLiveBuffering &&
                      _effectiveLoadingCurrentSeconds != prevLoadSec) ||
                  (_seekHudVisible &&
                      _bufferDeltaSeconds.floor() != prevDeltaFloor) ||
                  (_osdOpen && _syncDisplayedBufferBadge()))) {
            setState(() {});
          }
        }
      }),
    );
    _subscriptions.add(
      _player.stream.bufferingPercentage.listen((pct) {
        if (!pct.isFinite) return;
        final clamped = pct.clamp(0.0, 100.0).toDouble();
        final prevLoadSec = _effectiveLoadingCurrentSeconds;
        final prevPct = _bufferingPercentage.round();
        _bufferingPercentage = clamped;
        if (mounted &&
            _shouldPollLiveBuffering &&
            (_effectiveLoadingCurrentSeconds != prevLoadSec ||
                clamped.round() != prevPct)) {
          setState(() {});
        }
      }),
    );
    _subscriptions.add(
      _player.stream.tracks.listen((tracks) {
        if (!_initialPlaybackStarted) {
          _logPlaybackTrace(
            'mpv tracks v=${tracks.video.length} a=${tracks.audio.length} '
            's=${tracks.subtitle.length} +${_openStartedAt?.elapsedMilliseconds ?? 0}ms',
          );
        }
        _diag(
          DiagCategory.playback,
          'player: tracks: video=${tracks.video.length} '
          'audio=${tracks.audio.length} subtitle=${tracks.subtitle.length} '
          '(real audio='
          '${realTrackIds([for (final t in tracks.audio) t.id]).length} '
          'real subtitle='
          '${realTrackIds([for (final t in tracks.subtitle) t.id]).length})',
        );
        for (final track in tracks.audio) {
          _diag(
            DiagCategory.playback,
            'player: audio track: id=${track.id} codec=${track.codec} '
            'channels=${track.channelscount} language=${track.language}',
          );
        }
        for (final track in tracks.subtitle) {
          _diag(
            DiagCategory.playback,
            'player: subtitle track: id=${track.id} codec=${track.codec} '
            'language=${track.language}',
          );
        }
        if (mounted) setState(() => _tracks = tracks);
        if (!_decodeStatusLogged &&
            (realTrackIds([for (final t in tracks.video) t.id]).isNotEmpty ||
                realTrackIds([
                  for (final t in tracks.audio) t.id,
                ]).isNotEmpty)) {
          _decodeStatusLogged = true;
          unawaited(_logDecodeStatus());
        }
        // Re-resolve the caption selection against the settled
        // track list: applies the forced-off default, or the
        // track the user asked for before the list arrived.
        _applySubtitleSelection();
      }),
    );
    _subscriptions.add(
      _player.stream.track.listen((track) {
        if (mounted) setState(() => _selectedTrack = track);
      }),
    );
    _subscriptions.add(
      _player.stream.subtitle.listen((lines) {
        if (_conflictHandled || _switchingChannel) return;
        final nonEmpty = [
          for (final line in lines)
            if (line.trim().isNotEmpty) line,
        ];
        if (nonEmpty.isEmpty) {
          if (_usingDirectAribCaptions && _subtitlesOn) {
            _requestImmediateSubtitleSync();
          } else {
            _clearDisplayedSubtitles();
          }
          return;
        }
        if (!_subtitlesOn) return;
        if (_player.platform is NativePlayer) {
          _requestImmediateSubtitleSync();
        } else {
          _plainSubtitleLines = nonEmpty;
          _recomputeVisibleSubtitles();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.error.listen((error) {
        if (_conflictHandled || _switchingChannel) return;
        _diag(DiagCategory.playback, 'player: error: $error');
        final audioDecision = _audioStartup.onError(
          error,
          live: widget.live,
          alreadyPlaying: _playing || _initialPlaybackStarted,
          now: DateTime.now(),
        );
        if (audioDecision == LiveAudioStartupDecision.hold) {
          _diag(
            DiagCategory.playback,
            'player: holding transient startup AAC error for up to '
            '${liveAudioStartupRecoveryWindow.inSeconds}s',
          );
          _audioStartupTimer ??= Timer(liveAudioStartupRecoveryWindow, () {
            _audioStartupTimer = null;
            if (!mounted || !_audioStartup.onWindowExpired()) return;
            _watchdog?.cancel();
            _stopStartupTraceTimer();
            setState(() => _error = 'Error decoding audio.');
          });
          return;
        }
        final fatal = playerErrorIsFatal(
          error,
          live: widget.live,
          alreadyPlaying: _playing,
        );
        _logPlaybackTrace(
          'mpv error fatal=$fatal hasFrame=$_hasVideoFrame playing=$_playing: $error',
        );
        if (!fatal) {
          // A seek complaint the policy classes as benign
          // (plan 43, extended after 1.4.0): live viewing,
          // where the stream is unseekable by design, or any
          // playback already under way, where the complaint
          // can only be answering a seek and mpv keeps
          // playing. Leave the watchdog running as the
          // arbiter of a start that never reaches playback.
          _diag(
            DiagCategory.playback,
            'player: ignoring the seek complaint '
            '(live=${widget.live}, alreadyPlaying=$_playing)',
          );
          return;
        }
        _watchdog?.cancel();
        _stopStartupTraceTimer();
        if (!mounted) return;
        final hasStartedFrames = shouldSurfacePreFrameStopAsInterruption(
          hasVideoFrame: _hasVideoFrame,
          initialPlaybackStarted: _initialPlaybackStarted,
        );
        if (hasStartedFrames && _playing) {
          if (!widget.live && _isEffectivelyCompleted) {
            _wakelockSession.setPlaying(false);
            _handleRecordedCompletion('trailing error near end: $error');
            return;
          }
          if (_canAbsorbTransientInterruption()) {
            _diag(
              DiagCategory.playback,
              'player: deferring interruption to preserve buffer '
              '(ahead=${_bufferedAheadSeconds.toStringAsFixed(1)}s, '
              'reconnecting=${_readProxyReconnecting()})',
            );
            if (_stallTimer == null || !_stallTimer!.isActive) {
              final waitSec = _activeRebufferWaitSeconds;
              final timeout = computeEffectiveStallTimeout(
                live: widget.live,
                rebufferWaitSeconds: waitSec,
              );
              _stallTimer = Timer(timeout, _onStallTimeout);
            }
            return;
          }
          // The failure arrived after playback had started
          // (plan 80): an interruption, not a failed start.
          // Keep the frozen frame and offer the in-place
          // resume instead of replacing the screen with the
          // start-failure message.
          _wakelockSession.setPlaying(false);
          _enterInterruptedState(error);
        } else if (_error == null) {
          _wakelockSession.setPlaying(false);
          _setStartError('$error\n\n${_buildCompactDiagnosticsSummary()}');
        }
      }),
    );
    _observeSeekable();
    _observeCacheDuration();
    _observeAssSubtitle();
    _open();
    _loadChapters();
    _initSeekPreview();
    if (widget.live &&
        ((_liveBandGuideEvents.isEmpty && widget.loadLiveBandGuideEvents != null) ||
            (_liveGuideEvents.isEmpty && widget.loadLiveGuideEvents != null))) {
      unawaited(_loadLiveGuideEvents(force: true));
    }
    _recordingSchedules = List<RecordSchedule>.of(
      widget.initialRecordingSchedules,
    );
    if (widget.initialCornerNotice != null &&
        widget.initialCornerNotice!.isNotEmpty) {
      _showCustomCornerNotice(widget.initialCornerNotice!);
    }
    if ((widget.live || widget.isChasePlayback) && _activeLiveChannel != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateSameChannelRecordingStatus();
      });
      _recordingStatusTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _updateSameChannelRecordingStatus(),
      );
    }
  }

  bool get _isEffectivelyCompleted =>
      _completed ||
      isNearRecordedEnd(
        live: widget.live ||
            widget.isChasePlayback ||
            widget.isInProgressRecording,
        position: _effectiveRecordedPosition,
        duration: _effectiveDuration,
      );

  void _handleRecordedCompletion(String reason) {
    if (widget.live || !_playing) return;
    _completed = true;
    _stallTimer?.cancel();
    _autoResumeTimer?.cancel();
    _resumeWatchdogTimer?.cancel();
    _clearDisplayedSubtitles(stopTimer: true);
    _resetSubtitleTrackTracking();
    _wakelockSession.setPlaying(false);
    _diag(DiagCategory.playback, 'player: recorded playback finished ($reason)');
    if (mounted && (_interrupted || _autoResumeCountdown != 0 || _buffering)) {
      setState(() {
        _interrupted = false;
        _autoResumeCountdown = 0;
        _buffering = false;
      });
    }
    if (_autoPoppedOnComplete) return;
    if (widget.isChasePlayback &&
        widget.onRolloverChaseProgramme != null &&
        !_switchingChannel &&
        !_exitingPlayback &&
        !_exitConfirmOpen) {
      unawaited(_executeChaseProgrammeRollover());
      return;
    }
    _autoPoppedOnComplete = true;
    final canAutoNext =
        ref.read(autoPlayNextEpisodeProvider) &&
        widget.onPlayNextEpisode != null &&
        !_nextEpisodeDismissed &&
        !_exitConfirmOpen &&
        !_startingNextEpisode;
    if (canAutoNext) {
      unawaited(_executePlayNextEpisode());
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _exitingPlayback) return;
      final nav = Navigator.of(context);
      if (widget.isChasePlayback && widget.onFinalizeChaseRecording != null) {
        if (_exitConfirmOpen) {
          if (nav.canPop()) nav.pop(true);
          return;
        }
        unawaited(_exitPlaybackCleanly());
        return;
      }
      if (_exitConfirmOpen) {
        if (nav.canPop()) nav.pop(true);
        return;
      }
      if (nav.canPop()) {
        nav.pop();
      }
    });
  }

  Future<void> _executeChaseProgrammeRollover() async {
    final rollover = widget.onRolloverChaseProgramme;
    if (rollover == null ||
        _switchingChannel ||
        _exitingPlayback ||
        _exitConfirmOpen ||
        !mounted) {
      return;
    }
    setState(() {
      _switchingChannel = true;
      _switchingChannelLabel = '次の番組（録画タイムシフト）';
      _switchingChannelMeta = null;
      _error = null;
      _completed = false;
    });
    _suppressResumeReportOnDispose = true;

    var sessionStopped = false;
    Future<void> stopCurrentSession() async {
      if (sessionStopped) return;
      sessionStopped = true;
      await _stopPlaybackForReplacement();
    }

    try {
      final nextPlayer = await rollover(context, stopCurrentSession);
      if (!mounted) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        return;
      }
      if (nextPlayer != null) {
        try {
          await _pushReplacementPlayer(nextPlayer);
        } catch (_) {
          _stopOrphanedReplacementPlayer(nextPlayer);
          rethrow;
        }
        return;
      }
      if (mounted) {
        await _exitPlaybackCleanly();
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chase rollover failed: $e');
      if (!mounted) return;
      setState(() => _switchingChannel = false);
      _setStartError(
        '次の番組の録画タイムシフト開始に失敗しました: ${userMessageForError(e)}',
        allowAfterConflict: true,
      );
    }
  }

  ({bool visible, int remainingSeconds}) _currentNextEpisodeCountdown() =>
      computeNextEpisodeCountdownState(
        live: widget.live,
        enabled: ref.read(autoPlayNextEpisodeProvider),
        hasNextEpisode: widget.onPlayNextEpisode != null,
        dismissed: _nextEpisodeDismissed,
        switchingChannel: _switchingChannel || _startingNextEpisode,
        interrupted: _interrupted,
        hasError: _error != null,
        duration: _effectiveDuration,
        position: _effectiveRecordedPosition,
      );

  Future<void> _executePlayNextEpisode() async {
    final launcher = widget.onPlayNextEpisode;
    if (launcher == null ||
        _startingNextEpisode ||
        _switchingChannel ||
        !mounted) {
      return;
    }
    _startingNextEpisode = true;
    _suppressResumeReportOnDispose = true;
    _switchingChannelLabel = widget.nextEpisodeTitle ?? '次のエピソード';
    _switchingChannelMeta = null;

    var sessionStopped = false;
    Future<void> stopCurrentSession() async {
      if (sessionStopped) return;
      sessionStopped = true;
      await _stopPlaybackForReplacement();
    }

    try {
      final nextPlayer = await launcher(context, stopCurrentSession);
      if (!mounted) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        return;
      }
      if (nextPlayer != null) {
        try {
          await _pushReplacementPlayer(nextPlayer);
        } catch (_) {
          _stopOrphanedReplacementPlayer(nextPlayer);
          rethrow;
        }
        return;
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: next episode launch failed: $e');
    }
    if (mounted) {
      await _exitPlaybackCleanly();
    }
  }

  Future<void> _confirmExitPlayback() async {
    if (_exitConfirmOpen || !mounted) return;
    _exitConfirmOpen = true;
    var confirmed = false;
    try {
      confirmed = await showPlayerExitConfirmDialog(context);
    } finally {
      _exitConfirmOpen = false;
    }
    if (!mounted) return;
    if (confirmed) {
      await _exitPlaybackCleanly();
      return;
    }
    _suppressBackPopUntil = DateTime.now().add(
      const Duration(milliseconds: 300),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _interrupted ? _resumeButtonFocusNode : _rootFocusNode;
      if (target.canRequestFocus) {
        target.requestFocus();
      }
    });
  }

  Future<void> _suspendUpstreamOnStartError() async {
    if (widget.session case final UpstreamSuspendable suspendable) {
      try {
        await suspendable.suspendUpstream();
      } catch (e) {
        _diag(
          DiagCategory.playback,
          'player: suspendUpstream on start error failed: $e',
        );
      }
    }
    try {
      await _player
          .stop()
          .timeout(const Duration(milliseconds: 500), onTimeout: () {})
          .catchError((_) {});
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _backgroundIdleReleaseTimer?.cancel();
      _backgroundIdleReleaseTimer = null;
      unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
      unawaited(_bgNotifier.endBackgroundGraceTask());
      if (Platform.isIOS &&
          !_inPipMode &&
          !_iosPipStarting &&
          (_pendingIosVideoOutputReattach || _iosVideoOutputDetached)) {
        _pendingIosVideoOutputReattach = false;
        unawaited(_reattachIosVideoOutput());
      }
      if (!_releasedByBackgroundIdle &&
          !_inPipMode &&
          shouldAutoReleaseForBackgroundElapsed(
            backgroundPausedAt: _backgroundPausedAt,
            now: _now(),
            releaseMinutes: ref.read(backgroundIdleReleaseMinutesProvider),
          )) {
        unawaited(_releaseSessionForBackgroundIdle());
      } else if (_pausedByBackground && !_playingNow && mounted) {
        setState(() {});
      }
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      final monitor = _liveAntennaMonitor;
      if (monitor != null && monitor.state.isActive) {
        unawaited(
          monitor.stop(
            reason: 'バックグラウンド移行のため計測を停止しました（受信状態を再確認で再計測）',
          ),
        );
      }
      if ((state == AppLifecycleState.hidden ||
              state == AppLifecycleState.paused) &&
          !_inPipMode &&
          !_iosPipStarting &&
          !_conflictHandled &&
          !_switchingChannel &&
          !_interrupted &&
          _error == null &&
          !_sessionPermanentlyStopped &&
          !_exitingPlayback &&
          !_releasedByBackgroundIdle) {
        final autoPipEnabled = ref.read(autoPipOnBackgroundProvider);
        if (Platform.isIOS ||
            (Platform.isAndroid && (!autoPipEnabled || !_lastAutoPipSent))) {
          _enterBackgroundPausedState();
        }
      }
    }
  }

  Future<void> _cancelActiveLiveDiagnosis() async {
    _liveDiagnosisSeq++;
    final monitor = _liveAntennaMonitor;
    _liveAntennaMonitor = null;
    if (monitor != null) {
      try {
        await monitor.dispose().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    final pending = _activeDiagnosisFuture;
    if (pending != null) {
      try {
        await pending.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }

  Future<void> _toggleLiveAntennaMonitorFromError() async {
    final monitor = _liveAntennaMonitor;
    if (monitor != null && _antennaMonitorState.isActive) {
      await monitor.stop(reason: '手動で計測を停止しました（受信状態を再確認で再計測）');
      return;
    }
    await _runLiveStartFailureDiagnosis(refocusDiagnoseButton: true);
  }

  Future<void> _runLiveStartFailureDiagnosis({
    Future<void>? waitForUpstreamStop,
    bool refocusDiagnoseButton = false,
  }) async {
    final startMonitor = widget.onStartLiveAntennaMonitor;
    final diagnose = widget.onDiagnoseLiveStartFailure;
    if (!widget.live ||
        (startMonitor == null && diagnose == null) ||
        !mounted ||
        _conflictHandled) {
      return;
    }
    await _cancelActiveLiveDiagnosis();
    if (!mounted || _error == null || _conflictHandled) return;
    final seq = ++_liveDiagnosisSeq;
    if (startMonitor != null) {
      setState(() {
        _diagnosingLiveFailure = false;
        _liveDiagnosisProgress = null;
        _antennaMonitorState = const AntennaMonitorState(
          phase: AntennaMonitorPhase.checking,
        );
      });
      final runFuture = () async {
        if (waitForUpstreamStop != null) {
          try {
            await waitForUpstreamStop;
          } catch (_) {}
        }
        if (!mounted || _error == null || seq != _liveDiagnosisSeq) return;
        try {
          await startMonitor(
            _activeLiveChannel,
            (monitor) {
              if (!mounted || _error == null || seq != _liveDiagnosisSeq) {
                unawaited(monitor.dispose());
                return;
              }
              _liveAntennaMonitor = monitor;
            },
            (nextState) {
              if (!mounted || _error == null || seq != _liveDiagnosisSeq) return;
              setState(() => _antennaMonitorState = nextState);
            },
          );
        } catch (e) {
          _diag(
            DiagCategory.playback,
            'player: live antenna monitor failed: $e',
          );
        }
      }();
      _activeDiagnosisFuture = runFuture;
      try {
        await runFuture;
      } finally {
        if (identical(_activeDiagnosisFuture, runFuture)) {
          _activeDiagnosisFuture = null;
        }
      }
      return;
    }
    if (diagnose == null) return;
    setState(() {
      _diagnosingLiveFailure = true;
      _liveDiagnosisProgress = null;
    });
    final runFuture = () async {
      if (waitForUpstreamStop != null) {
        try {
          await waitForUpstreamStop;
        } catch (_) {}
      }
      if (!mounted || _error == null || seq != _liveDiagnosisSeq) return;
      LiveFailureDiagnosis? result;
      try {
        result = await diagnose(
          _activeLiveChannel,
          onProgress: (statusText) {
            if (!mounted || _error == null || seq != _liveDiagnosisSeq) return;
            setState(() => _liveDiagnosisProgress = statusText);
          },
          isCancelled: () => !mounted || _error == null || seq != _liveDiagnosisSeq,
        );
      } catch (e) {
        _diag(
          DiagCategory.playback,
          'player: live failure diagnosis failed: $e',
        );
      }
      if (!mounted || _error == null || seq != _liveDiagnosisSeq) return;
      setState(() {
        _diagnosingLiveFailure = false;
        _liveDiagnosisProgress = null;
        if (result != null) {
          _liveDiagnosis = result;
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _error == null) return;
        if (refocusDiagnoseButton && _errorDiagnoseFocusNode.canRequestFocus) {
          _errorDiagnoseFocusNode.requestFocus();
        } else if (!_errorRetryFocusNode.hasFocus &&
            !_errorDiagnoseFocusNode.hasFocus &&
            !_errorBackFocusNode.hasFocus) {
          if (_errorRetryFocusNode.canRequestFocus) {
            _errorRetryFocusNode.requestFocus();
          } else if (_errorBackFocusNode.canRequestFocus) {
            _errorBackFocusNode.requestFocus();
          }
        }
      });
    }();
    _activeDiagnosisFuture = runFuture;
    try {
      await runFuture;
    } finally {
      if (identical(_activeDiagnosisFuture, runFuture)) {
        _activeDiagnosisFuture = null;
      }
    }
  }

  void _setStartError(
    String error, {
    bool allowAfterConflict = false,
    bool fromMidStream = false,
  }) {
    _resuming = false;
    _watchdog?.cancel();
    _stallTimer?.cancel();
    _autoResumeTimer?.cancel();
    _resumeWatchdogTimer?.cancel();
    _stopPreBufferPoller();
    _stopStartupTraceTimer();
    _stopLiveConflictPoller();
    _logPlaybackTrace('start error (mid=$fromMidStream): $error');
    if (!mounted) return;
    if (!allowAfterConflict && (_conflictHandled || _switchingChannel)) return;
    final stopFuture = _suspendUpstreamOnStartError();
    unawaited(stopFuture);
    setState(() {
      _error = error;
      _errorFromMidStream = fromMidStream;
      _interrupted = false;
      _autoResumeCountdown = 0;
      _liveDiagnosis = null;
      _diagnosingLiveFailure = false;
      _liveDiagnosisProgress = null;
      _antennaMonitorState = const AntennaMonitorState();
    });
    if (widget.live &&
        (widget.onStartLiveAntennaMonitor != null ||
            widget.onDiagnoseLiveStartFailure != null) &&
        !_conflictHandled &&
        !_switchingChannel) {
      unawaited(_runLiveStartFailureDiagnosis(waitForUpstreamStop: stopFuture));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _error == null ||
          (!allowAfterConflict && (_conflictHandled || _switchingChannel))) {
        return;
      }
      if (_errorRetryFocusNode.canRequestFocus) {
        _errorRetryFocusNode.requestFocus();
      } else if (_errorBackFocusNode.canRequestFocus) {
        _errorBackFocusNode.requestFocus();
      }
    });
  }

  Future<void> _retryFromStartError() async {
    if (!mounted ||
        _conflictHandled ||
        _switchingChannel ||
        _sessionPermanentlyStopped) {
      return;
    }
    await _cancelActiveLiveDiagnosis();
    if (!mounted ||
        _conflictHandled ||
        _switchingChannel ||
        _sessionPermanentlyStopped) {
      return;
    }
    _watchdog?.cancel();
    _stopPreBufferPoller();
    _stopStartupTraceTimer();
    try {
      await _player.stop().catchError((_) {});
    } catch (_) {}
    await _deleteUsedDiskCacheDir();
    if (widget.live || widget.isChasePlayback) {
      if (widget.session case final LiveEdgeResettable resettable) {
        try {
          await resettable.resetToLiveEdge(forceReauthenticate: true);
        } catch (e) {
          _diag(
            DiagCategory.playback,
            'player: retry resetToLiveEdge failed: $e',
          );
        }
      }
    } else if (widget.session case final UpstreamSuspendable suspendable) {
      try {
        await suspendable.resumeUpstream(forceReauthenticate: true);
      } catch (e) {
        _diag(
          DiagCategory.playback,
          'player: retry resumeUpstream failed: $e',
        );
      }
    }
    if (!mounted ||
        _conflictHandled ||
        _switchingChannel ||
        _sessionPermanentlyStopped) {
      return;
    }
    setState(() {
      _error = null;
      _errorFromMidStream = false;
      _liveDiagnosis = null;
      _diagnosingLiveFailure = false;
      _liveDiagnosisProgress = null;
      _antennaMonitorState = const AntennaMonitorState();
      _autoResumeAttempts = 0;
      _liveSilentFreezeRecoveries = 0;
      _lastLiveProgressAt = null;
      _resuming = false;
      _playing = false;
      _playingNow = false;
      _completed = false;
      _buffering = true;
      _hasVideoFrame = false;
      _initialPlaybackStarted = false;
      _isResumePreBuffering = false;
      _preBufferingEnforcedPause = false;
      _osdBufferToppingUp = false;
      _rebufferRecoveryToppingUp = false;
      _rebufferRecoveryActiveTargetSeconds = 0;
      _sustainedRebufferRecordedForCurrentStall = false;
      _lastStableRecoveryCheckAt = null;
      _startTimeoutDeferCount = 0;
      _lastStartTimeoutServedBytes = 0;
      _demuxerFwBytes = 0;
      _positionAtFirstFrame = null;
      _bufferedAheadSeconds = 0.0;
      _bufferingPercentage = 0.0;
      _bufferEndPosition = Duration.zero;
      _initialBufferPosition = null;
      _lastObservedServedBytes = 0;
      _lastLiveTransferTickAt = null;
      _liveTransferAccumulatedSeconds = 0.0;
    });
    if (_rootFocusNode.canRequestFocus) {
      _rootFocusNode.requestFocus();
    }
    await _open(resetRecovery: true);
  }

  void _enterInterruptedState(String? detail) {
    _rebufferInstabilityTimer?.cancel();
    _rebufferInstabilityTimer = null;
    _resuming = false;
    _preBufferingEnforcedPause = false;
    _osdBufferToppingUp = false;
    _rebufferRecoveryToppingUp = false;
    _rebufferRecoveryActiveTargetSeconds = 0;
    _stopPreBufferPoller();
    _stopStartupTraceTimer();
    _ringLog('interrupted', {
      'live': widget.live,
      'chase': widget.isChasePlayback,
      'ahead': _bufferedAheadSeconds.toStringAsFixed(1),
      'attempts': _autoResumeAttempts,
    });
    _recordLiveInstability('interrupted');
    _recordLiveRebufferRecovery('interrupted');
    _logPlaybackTrace(
      'interrupted detail=${detail ?? 'stall'} ${_buildCompactDiagnosticsSummary()}',
    );
    if (!mounted ||
        shouldSuppressPlayerInterruption(
          completed: _completed,
          conflictHandled: _conflictHandled,
          switchingChannel: _switchingChannel,
        )) {
      return;
    }
    if (widget.live && widget.onCheckRecordingConflict != null) {
      unawaited(_handlePossibleLiveRecordingConflict());
    }
    // After 2 failed live auto-resumes, stop looping blindly and switch to the
    // real-time antenna reception monitor screen so the user can immediately
    // see why the signal dropped and retry once reception settles.
    if (widget.live &&
        !widget.isChasePlayback &&
        widget.onStartLiveAntennaMonitor != null &&
        _autoResumeAttempts >= 2) {
      _setStartError(
        detail ?? '自動再接続で復帰できませんでした。受信状態を確認しています。',
        fromMidStream: true,
      );
      return;
    }
    setState(() {
      _interrupted = true;
      if (detail != null) _interruptDetail = detail;
    });
    _scheduleAutoResume();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _interrupted &&
          !_conflictHandled &&
          !_switchingChannel &&
          _resumeButtonFocusNode.canRequestFocus) {
        _resumeButtonFocusNode.requestFocus();
      }
    });
  }

  void _scheduleAutoResume() {
    _autoResumeTimer?.cancel();
    if (_autoResumeDisabled ||
        !_interrupted ||
        _conflictHandled ||
        _switchingChannel ||
        !mounted) {
      return;
    }
    final delaySec = _autoResumeBackoffSeconds[
        math.min(_autoResumeAttempts, _autoResumeBackoffSeconds.length - 1)];
    _autoResumeAttempts++;
    setState(() => _autoResumeCountdown = delaySec);
    _diag(
      DiagCategory.playback,
      'player: scheduling auto-resume attempt $_autoResumeAttempts in ${delaySec}s',
    );
    _autoResumeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted ||
          !_interrupted ||
          _autoResumeDisabled ||
          _conflictHandled ||
          _switchingChannel) {
        timer.cancel();
        return;
      }
      if (_autoResumeCountdown <= 1) {
        timer.cancel();
        if (mounted) {
          setState(() => _autoResumeCountdown = 0);
        }
        unawaited(_resume());
      } else {
        setState(() => _autoResumeCountdown--);
      }
    });
  }

  void _onStartTimeout() {
    if (!mounted ||
        _initialPlaybackStarted ||
        _error != null ||
        _conflictHandled ||
        _switchingChannel) {
      return;
    }
    var served = 0;
    var recentTransfer = false;
    if (widget.session case final StreamTransferMetrics metrics) {
      served = metrics.servedBytes;
      final lastAt = metrics.lastByteServedAt;
      if (lastAt != null &&
          _now().difference(lastAt) < const Duration(seconds: 15)) {
        recentTransfer = true;
      }
    }
    final bytesGrew = served > _lastStartTimeoutServedBytes;
    final reconnectingPreBuffer =
        widget.live && _isPreBuffering && _readProxyReconnecting();
    if (_startTimeoutDeferCount < 24 &&
        (bytesGrew || recentTransfer || reconnectingPreBuffer)) {
      _lastStartTimeoutServedBytes = served;
      _startTimeoutDeferCount++;
      _ringLog('start_timeout_defer', {
        'count': _startTimeoutDeferCount,
        'servedB': served,
        'bufSec': _effectivePreBufferSeconds,
        'targetSec': _bufferPlan?.cachePauseWaitSeconds ?? 0,
      });
      _diag(
        DiagCategory.playback,
        'player: deferring start timeout #$_startTimeoutDeferCount '
        '(served=${served}B, buf=${_effectivePreBufferSeconds}s)',
      );
      _watchdog?.cancel();
      _watchdog = Timer(const Duration(seconds: 15), _onStartTimeout);
      return;
    }
    if (widget.live && widget.onCheckRecordingConflict != null) {
      unawaited(_handlePossibleLiveRecordingConflict());
    }
    final timeoutSec = _bufferPlan?.startTimeoutSeconds ?? startTimeout.inSeconds;
    final diagSummary = _buildCompactDiagnosticsSummary();
    _ringLog('start_timeout', {
      'timeoutSec': timeoutSec,
      'servedB': served,
      'bufSec': _effectivePreBufferSeconds,
      'targetSec': _bufferPlan?.cachePauseWaitSeconds ?? 0,
    });
    _diag(
      DiagCategory.playback,
      'player: no playback within $timeoutSec seconds; '
      'showing a timeout error ($diagSummary)',
    );
    _logPlaybackTrace('start timeout (${timeoutSec}s): $diagSummary');
    _setStartError(
      '再生が開始できませんでした ($timeoutSec 秒以内に映像が届きませんでした)。\n\n$diagSummary',
    );
  }

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  void _showCustomCornerNotice(
    String text, {
    Duration duration = const Duration(seconds: 5),
  }) {
    if (!mounted || text.isEmpty) return;
    _customCornerNoticeTimer?.cancel();
    setState(() => _customCornerNoticeText = text);
    _customCornerNoticeTimer = Timer(duration, () {
      if (!mounted) return;
      setState(() => _customCornerNoticeText = null);
    });
  }

  LiveChannel? get _activeLiveChannel =>
      _currentLiveChannel ?? widget.currentLiveChannel;

  void _recordLiveChannelProgramSnapshot(LiveChannel? ch) {
    if (!widget.live || ch == null) return;
    final start = ch.programStart;
    final end = ch.programEnd;
    final title = ch.programTitle.trim();
    if (start == null || end == null || !end.isAfter(start) || title.isEmpty) {
      return;
    }
    final key = liveServiceKey(ch);
    final list = _liveChannelProgramHistory.putIfAbsent(key, () => []);
    final duplicate = list.any(
      (e) =>
          e.start.isAtSameMomentAs(start) &&
          e.end.isAtSameMomentAs(end) &&
          e.title == title,
    );
    if (duplicate) return;
    list.add(
      EpgEvent(
        eventId: 0,
        start: start,
        duration: end.difference(start),
        title: title,
        shortText: ch.description,
        description: ch.longDescription,
      ),
    );
    list.sort((a, b) => a.start.compareTo(b.start));
    if (list.length > 8) {
      list.removeRange(0, list.length - 8);
    }
  }

  List<EpgEvent> _guideEventsForChannel(LiveChannel channel) {
    final key = liveServiceKey(channel);
    final history = _liveChannelProgramHistory[key] ?? const <EpgEvent>[];
    final bandEvents = _liveBandGuideEvents[key];
    if (bandEvents != null && bandEvents.isNotEmpty) {
      return mergeLiveProgramEventLists(bandEvents, history);
    }
    final active = _activeLiveChannel;
    if (active != null &&
        liveServiceKey(active) == key &&
        _liveGuideEvents.isNotEmpty) {
      return mergeLiveProgramEventLists(_liveGuideEvents, history);
    }
    return history;
  }

  void _updateSameChannelRecordingStatus() {
    final channel = _activeLiveChannel;
    if (!mounted || (!widget.live && !widget.isChasePlayback) || channel == null) {
      return;
    }
    final effectiveSchedules = schedulesExcludingIds(
      _recordingSchedules,
      _stoppedScheduleIds,
    );
    final active = findActiveSameChannelRecording(
      effectiveSchedules,
      currentChannel: channel,
      now: _now(),
    );
    final recordingNow = active != null;
    final notice = widget.isChasePlayback
        ? null
        : resolveLiveRecordingCornerNotice(
            previousRecording: _lastSameChannelRecording,
            currentRecording: recordingNow,
          );
    _lastSameChannelRecording = recordingNow;
    _activeSameChannelSchedule = active;
    if (_sameChannelRecording != recordingNow || notice != null) {
      setState(() {
        _sameChannelRecording = recordingNow;
        if (notice != null) {
          _cornerRecordingNotice = notice;
        }
      });
    }
    if (notice != null) {
      _cornerNoticeTimer?.cancel();
      _cornerNoticeTimer = Timer(liveRecordingCornerNoticeDuration, () {
        if (!mounted) return;
        setState(() => _cornerRecordingNotice = null);
      });
    }
  }

  void _restoreFocusAfterDialog() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _osdOpen ? _osdFirstFocusNode : _rootFocusNode;
      if (target.canRequestFocus) {
        target.requestFocus();
      }
    });
  }

  Future<void> _confirmAndStartLiveRecording() async {
    final startCallback = widget.onStartCurrentProgramRecording;
    if (startCallback == null ||
        _recordingActionBusy ||
        !mounted ||
        _conflictHandled) {
      return;
    }
    _osdTimer?.cancel();
    final quality = ref.read(defaultRecordingQualityProvider);
    final activeChannel = _activeLiveChannel;
    final resolvedTitle = activeChannel != null
        ? resolveLiveOsdProgramInfo(
            channel: activeChannel,
            guideEvents: _guideEventsForChannel(activeChannel),
            now: _now(),
          ).currentTitle
        : '';
    final titleText = resolvedTitle.isNotEmpty
        ? resolvedTitle
        : (widget.programDetailTitle ?? widget.title);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('この番組を録画しますか？'),
        content: Text(
          buildLiveRecordingConfirmContent(
            titleText: titleText,
            qualityLabel: qualityModeLabel(quality),
            liveDelayedByPause: _liveDelayedByPause,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('録画を開始'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _suppressBackPopUntil = DateTime.now().add(
      const Duration(milliseconds: 300),
    );
    if (confirmed != true) {
      if (_osdOpen) _resetOsdTimer();
      _restoreFocusAfterDialog();
      return;
    }
    setState(() => _recordingActionBusy = true);
    LiveRecordingActionResult result;
    try {
      result = await startCallback();
    } catch (e) {
      result = LiveRecordingActionResult(
        success: false,
        message: '録画を開始できませんでした: $e',
      );
    } finally {
      if (mounted) setState(() => _recordingActionBusy = false);
    }
    if (!mounted) return;
    final reconciled = reconcileLiveRecordingSchedules(
      currentSchedules: _recordingSchedules,
      currentStoppedIds: _stoppedScheduleIds,
      isStopAction: false,
      actionSucceeded: result.success,
      updatedSchedules: result.updatedSchedules,
    );
    _stoppedScheduleIds
      ..clear()
      ..addAll(reconciled.stoppedIds);
    _recordingSchedules = reconciled.schedules;
    final before = _sameChannelRecording;
    _updateSameChannelRecordingStatus();
    if (!result.success || _sameChannelRecording == before) {
      _showCustomCornerNotice(result.message);
    }
    if (_osdOpen) _resetOsdTimer();
    _restoreFocusAfterDialog();
  }

  Future<void> _confirmAndStopLiveRecording() async {
    final stopCallback = widget.onStopCurrentProgramRecording;
    final active = _activeSameChannelSchedule;
    if (stopCallback == null ||
        active == null ||
        _recordingActionBusy ||
        !mounted ||
        _conflictHandled) {
      return;
    }
    _osdTimer?.cancel();
    final confirmed = await confirmDialog(
      context,
      title: '録画を停止しますか？',
      message: '現在の録画を停止します。ここまでに録画された内容は録画済み一覧に残ります。',
      confirmLabel: '録画を停止',
    );
    if (!mounted) return;
    _suppressBackPopUntil = DateTime.now().add(
      const Duration(milliseconds: 300),
    );
    if (!confirmed) {
      if (_osdOpen) _resetOsdTimer();
      _restoreFocusAfterDialog();
      return;
    }
    setState(() => _recordingActionBusy = true);
    LiveRecordingActionResult result;
    try {
      result = await stopCallback(active);
    } catch (e) {
      result = LiveRecordingActionResult(
        success: false,
        message: '録画を停止できませんでした: $e',
      );
    } finally {
      if (mounted) setState(() => _recordingActionBusy = false);
    }
    if (!mounted) return;
    final reconciled = reconcileLiveRecordingSchedules(
      currentSchedules: _recordingSchedules,
      currentStoppedIds: _stoppedScheduleIds,
      isStopAction: true,
      actionSucceeded: result.success,
      targetScheduleId: active.id,
      updatedSchedules: result.updatedSchedules,
    );
    _stoppedScheduleIds
      ..clear()
      ..addAll(reconciled.stoppedIds);
    _recordingSchedules = reconciled.schedules;
    final before = _sameChannelRecording;
    _updateSameChannelRecordingStatus();
    if (!result.success || _sameChannelRecording == before) {
      _showCustomCornerNotice(result.message);
    }
    if (_osdOpen) _resetOsdTimer();
    _restoreFocusAfterDialog();
  }

  void _startLiveConflictPoller() {
    if (_liveConflictPollTimer != null ||
        _conflictHandled ||
        !widget.live ||
        widget.onCheckRecordingConflict == null) {
      return;
    }
    _liveConflictPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || _conflictHandled || !_buffering) {
        _stopLiveConflictPoller();
        return;
      }
      if (widget.session case final StreamTransferMetrics metrics) {
        if (metrics.consecutiveReconnectErrors >= 2) {
          unawaited(_handlePossibleLiveRecordingConflict());
        }
      }
    });
  }

  void _stopLiveConflictPoller() {
    _liveConflictPollTimer?.cancel();
    _liveConflictPollTimer = null;
  }

  Future<void> _handlePossibleLiveRecordingConflict() async {
    final check = widget.onCheckRecordingConflict;
    if (check == null ||
        _checkingConflict ||
        _conflictHandled ||
        !mounted ||
        !widget.live) {
      return;
    }
    _checkingConflict = true;
    LiveRecordingConflict? conflict;
    try {
      conflict = await check();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: conflict check failed: $e');
    } finally {
      _checkingConflict = false;
    }
    if (conflict == null || _conflictHandled || !mounted) return;

    _conflictHandled = true;
    _autoResumeDisabled = true;
    _stopLiveConflictPoller();
    _stopPreBufferPoller();
    _stopStartupTraceTimer();
    _stopSubtitleSyncTimer();
    _watchdog?.cancel();
    _stallTimer?.cancel();
    _autoResumeTimer?.cancel();
    _resumeWatchdogTimer?.cancel();
    _clearDisplayedSubtitles(stopTimer: true);
    _resetSubtitleTrackTracking();
    _resetLiveCatchUpState(resetPlayerRate: false);
    _stopJikkyo(clearOverlay: true);
    _cancelAuxTimersForTeardown();

    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();

    setState(() {
      _resuming = false;
      _interrupted = false;
      _pausedByBackground = false;
      _releasedByBackgroundIdle = false;
      _backgroundPausedAt = null;
      _interruptDetail = null;
      _autoResumeCountdown = 0;
      _osdOpen = false;
      _osdFadeController.value = 0.0;
      _detailOpen = false;
      _openedLiveDetail = null;
      _liveDetailLoading = false;
      _liveDetailRequestSeq++;
      _hudText = null;
      _cornerRecordingNotice = null;
      _customCornerNoticeText = null;
    });

    _sessionPermanentlyStopped = true;
    await _player.stop().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    ).catchError((_) {});
    await widget.session.stop().timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    ).catchError((_) {});
    await _deleteUsedDiskCacheDir();
    if (!mounted) return;

    final failoverReg = conflict.failoverRegistration;
    final failoverCh = conflict.failoverChannel;
    final buildFailover = widget.onBuildFailoverPlayer;
    if (failoverReg != null && failoverCh != null && buildFailover != null) {
      final notice = buildLiveFailoverNotice(
        fromNasneName: conflict.nasneName,
        toRegistration: failoverReg,
      );
      setState(() {
        _switchingChannel = true;
        _error = null;
      });
      try {
        final nextPlayer = await buildFailover(failoverReg, failoverCh, notice);
        if (!mounted) {
          _stopOrphanedReplacementPlayer(nextPlayer);
          return;
        }
        try {
          await _pushReplacementPlayer(nextPlayer);
        } catch (_) {
          _stopOrphanedReplacementPlayer(nextPlayer);
          rethrow;
        }
        return;
      } catch (e) {
        _diag(
          DiagCategory.playback,
          'player: failover switch failed, falling back to conflict dialog: $e',
        );
        if (!mounted) return;
        setState(() => _switchingChannel = false);
      }
    }
    if (!mounted) return;

    final shouldSwitch = await showLiveRecordingConflictDialog(
      context,
      conflict: conflict,
      midStream: true,
    );
    if (!mounted) return;

    final target = conflict.liveChannel;
    final buildNext = widget.onBuildRecordingChannelPlayer;
    if (shouldSwitch == true && target != null && buildNext != null) {
      setState(() {
        _switchingChannel = true;
        _error = null;
      });
      try {
        final nextPlayer = await buildNext(target);
        if (!mounted) {
          _stopOrphanedReplacementPlayer(nextPlayer);
          return;
        }
        try {
          await _pushReplacementPlayer(nextPlayer);
        } catch (_) {
          _stopOrphanedReplacementPlayer(nextPlayer);
          rethrow;
        }
      } catch (e) {
        _diag(
          DiagCategory.playback,
          'player: recording channel switch failed: $e',
        );
        if (!mounted) return;
        setState(() => _switchingChannel = false);
        _setStartError(
          '録画中のチャンネルへの切り替えに失敗しました。録画終了後に再度お試しください。',
          allowAfterConflict: true,
        );
      }
      return;
    }

    await _exitPlaybackCleanly();
  }

  /// A playing→stopped transition (plan 80): when the
  /// policy classes it as a mid-stream death, give mpv a
  /// grace period to recover on its own before surfacing
  /// anything.
  void _onPlaybackStopped() {
    if (_conflictHandled || _switchingChannel || _userPaused) return;
    if (!shouldSurfacePreFrameStopAsInterruption(
      hasVideoFrame: _hasVideoFrame,
      initialPlaybackStarted: _initialPlaybackStarted,
    )) {
      var served = -1;
      Object? upstreamErr;
      if (widget.session case final StreamTransferMetrics transfer) {
        served = transfer.servedBytes;
      }
      if (widget.session case final StreamDiagnosticMetrics diagMetrics) {
        upstreamErr = diagMetrics.lastUpstreamError;
      }
      _logPlaybackTrace(
        'pre-frame stop: ${_buildCompactDiagnosticsSummary()}',
      );
      if (served == 0 && upstreamErr != null) {
        _watchdog?.cancel();
        _setStartError(
          'ストリームを受信できませんでした (${describeStreamErrorSafely(upstreamErr)})。\n\n'
          '${_buildCompactDiagnosticsSummary()}',
        );
      }
      return;
    }
    if (!playbackStoppedEarly(
      alreadyPlaying: _playing,
      completed: _completed,
      bufferedBeforeStop: _bufferingSincePlaying,
    )) {
      return;
    }
    if (!widget.live && _isEffectivelyCompleted) {
      _handleRecordedCompletion('stopped after buffering near end');
      return;
    }
    final waitSec = _activeRebufferWaitSeconds;
    final effectiveStallTimeout =
        (_bufferPlan != null && (widget.live || waitSec > 0))
        ? computeEffectiveStallTimeout(
            live: widget.live,
            rebufferWaitSeconds: waitSec,
          )
        : stallTimeout;
    _diag(
      DiagCategory.playback,
      'player: playback stopped after buffering without '
      'completing; watching for a recovery for '
      '${effectiveStallTimeout.inSeconds} seconds (plan 80)',
    );
    _stallDeferCount = 0;
    _stallTimer?.cancel();
    _stallTimer = Timer(effectiveStallTimeout, _onStallTimeout);
  }

  void _onStallTimeout() {
    if (!mounted ||
        (_playingNow && !_buffering) ||
        _userPaused ||
        _completed ||
        _error != null ||
        _conflictHandled ||
        _switchingChannel) {
      return;
    }
    if (!widget.live && _isEffectivelyCompleted) {
      _handleRecordedCompletion('stall timeout near end');
      return;
    }
    var recentTransfer = false;
    if (widget.session case final StreamTransferMetrics metrics) {
      final lastAt = metrics.lastByteServedAt;
      if (lastAt != null &&
          _now().difference(lastAt) < const Duration(seconds: 15)) {
        recentTransfer = true;
      }
    }
    final maxDefers =
        (widget.live && (_buffering || _rebufferRecoveryToppingUp)) ? 2 : 12;
    final canDefer =
        _stallDeferCount < maxDefers &&
        (_canAbsorbTransientInterruption() || recentTransfer);
    if (canDefer) {
      _stallDeferCount++;
      _ringLog('stall_defer', {
        'count': _stallDeferCount,
        'ahead': _bufferedAheadSeconds.toStringAsFixed(1),
        'reconn': _readProxyReconnecting(),
      });
      _diag(
        DiagCategory.playback,
        'player: deferring stall timeout #$_stallDeferCount '
        '(ahead=${_bufferedAheadSeconds.toStringAsFixed(1)}s, '
        'reconnecting=${_readProxyReconnecting()}, recent=$recentTransfer)',
      );
      _stallTimer?.cancel();
      _stallTimer = Timer(const Duration(seconds: 10), _onStallTimeout);
      return;
    }
    _diag(
      DiagCategory.playback,
      'player: playback did not recover; showing the '
      'interruption notice (plan 80)',
    );
    _enterInterruptedState(null);
  }

  Future<void> _resume() async {
    if (!mounted || _conflictHandled || _switchingChannel) return;
    final wasReleasedByBackground = _releasedByBackgroundIdle;
    _diag(
      DiagCategory.playback,
      'player: resuming after an interruption at '
      '${_lastPosition.inSeconds}s (live=${widget.live})',
    );
    _isResumePreBuffering = _isNormalLive && _liveRebufferRecovery.enabled;
    final resumeTargetWaitSec = _activePreBufferWaitSeconds > 0
        ? _activePreBufferWaitSeconds
        : _activeRebufferWaitSeconds;
    _ringLog('resume_start', {
      'live': widget.live,
      'chase': widget.isChasePlayback,
      'attempt': _autoResumeAttempts,
      'targetSec': resumeTargetWaitSec,
      'level': _liveRebufferRecovery.level,
    });
    _stallTimer?.cancel();
    _autoResumeTimer?.cancel();
    _resumeWatchdogTimer?.cancel();
    _clearDisplayedSubtitles(stopTimer: true);
    _resetSubtitleTrackTracking();
    if (widget.live) {
      _resetLiveCatchUpState(resetPlayerRate: true);
    }
    setState(() {
      _resuming = true;
      _userPaused = false;
      _autoResumeDisabled = false;
      _autoResumeCountdown = 0;
      _interrupted = false;
      _pausedByBackground = false;
      _releasedByBackgroundIdle = false;
      _backgroundPausedAt = null;
      _interruptDetail = null;
      _initialPlaybackStarted = false;
      _preBufferingEnforcedPause = false;
      _osdBufferToppingUp = false;
      _rebufferRecoveryToppingUp = false;
      _rebufferRecoveryActiveTargetSeconds = 0;
      _lastStableRecoveryCheckAt = null;
      _resumeWatchdogDeferCount = 0;
      _lastResumeWatchdogServedBytes = 0;
      _demuxerFwBytes = 0;
      _buffering = true;
      _bufferingPercentage = 0.0;
      _bufferedAheadSeconds = 0.0;
      _bufferEndPosition = Duration.zero;
      _initialBufferPosition = null;
      _liveCacheStartSec = null;
      _liveCacheEndSec = null;
      _liveCacheLiveEdgeSec = null;
      _liveTimePosSec = null;
      _liveStreamEpoch = null;
      _liveMaxAdvancingCacheEndSec = null;
      _livePendingSeekBaseSec = null;
      _livePendingSeekDeltaSec = 0.0;
      _liveSeekDebounceTimer?.cancel();
      _liveCommittedSeekSec = null;
      _liveCommittedSeekHoldTimer?.cancel();
      _positionAtFirstFrame = null;
      _lastObservedServedBytes = 0;
      _lastLiveTransferTickAt = null;
      _liveTransferAccumulatedSeconds = 0.0;
    });
    if (_shouldPollLiveBuffering) {
      _startPreBufferPoller();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_conflictHandled &&
          !_switchingChannel &&
          _rootFocusNode.canRequestFocus) {
        _rootFocusNode.requestFocus();
      }
    });
    final resumeTimeout = computeResumeWatchdogTimeout(
      live: widget.live,
      rebufferWaitSeconds: resumeTargetWaitSec,
    );
    void scheduleResumeWatchdog(Duration timeout) {
      _resumeWatchdogTimer?.cancel();
      _resumeWatchdogTimer = Timer(timeout, () {
        if (!mounted ||
            (_playingNow && !_buffering && !_isPreBuffering) ||
            _completed ||
            _interrupted ||
            _error != null ||
            _conflictHandled ||
            _switchingChannel) {
          return;
        }
        if (!widget.live && _isEffectivelyCompleted) {
          _handleRecordedCompletion('resume watchdog near end');
          return;
        }
        var served = 0;
        var recentTransfer = false;
        if (widget.session case final StreamTransferMetrics metrics) {
          served = metrics.servedBytes;
          final lastAt = metrics.lastByteServedAt;
          if (lastAt != null &&
              _now().difference(lastAt) < const Duration(seconds: 15)) {
            recentTransfer = true;
          }
        }
        final maxResumeDefers =
            (widget.live && !_isPreBuffering) ? 2 : 24;
        if (_resumeWatchdogDeferCount < maxResumeDefers &&
            (served > _lastResumeWatchdogServedBytes ||
                recentTransfer ||
                _readProxyReconnecting())) {
          _lastResumeWatchdogServedBytes = served;
          _resumeWatchdogDeferCount++;
          _ringLog('resume_watchdog_defer', {
            'count': _resumeWatchdogDeferCount,
            'servedB': served,
            'bufSec': _effectivePreBufferSeconds,
          });
          scheduleResumeWatchdog(const Duration(seconds: 15));
          return;
        }
        _enterInterruptedState('再接続がタイムアウトしました。電波状況を確認して再試行します。');
      });
    }

    scheduleResumeWatchdog(resumeTimeout);
    try {
      await _applyPlayerVolume();
      if (!mounted || _conflictHandled || _switchingChannel) return;
      final platform = _player.platform;
      final plan = _bufferPlan;
      if (platform is NativePlayer && plan != null && plan.useCache) {
        final resumeWait = _activePreBufferWaitSeconds;
        await platform.setProperty(
          'cache-pause-initial',
          (plan.cachePauseInitial && resumeWait > 0) ? 'yes' : 'no',
        );
        if (resumeWait > 0) {
          await platform.setProperty('cache-pause-wait', '$resumeWait');
        }
      }
      var resumeUri = widget.session.mediaUri;
      if (widget.live) {
        if (widget.session case final LiveEdgeResettable resettable) {
          var forceReauth = _autoResumeAttempts >= 1 || wasReleasedByBackground;
          if (widget.session case final StreamTransferMetrics metrics) {
            if (metrics.consecutiveReconnectErrors > 0) forceReauth = true;
          }
          if (widget.session case final StreamDiagnosticMetrics diagMetrics) {
            if (diagMetrics.lastUpstreamError != null) forceReauth = true;
          }
          await resettable.resetToLiveEdge(forceReauthenticate: forceReauth);
        }
        if (!mounted || _conflictHandled || _switchingChannel) return;
        resumeUri = resumeUri.replace(
          queryParameters: {'live_edge': '${++_liveEdgeSeq}'},
        );
      } else if (widget.session case final UpstreamSuspendable suspendable) {
        await suspendable.resumeUpstream(
          forceReauthenticate: wasReleasedByBackground,
        );
        if (!mounted || _conflictHandled || _switchingChannel) return;
      }
      var resumeStart = (!widget.live && _effectiveRecordedPosition > Duration.zero)
          ? _effectiveRecordedPosition
          : null;
      if (resumeStart != null && widget.session is TimeSeekableSession) {
        _timeSeekBaseOffset = resumeStart;
        _lastPosition = Duration.zero;
        await (widget.session as TimeSeekableSession).seekToTime(resumeStart);
        resumeStart = null;
      }
      if (!widget.live &&
          (resumeStart != null ||
              widget.isChasePlayback ||
              widget.isInProgressRecording ||
              widget.session is TimeSeekableSession)) {
        resumeUri = resumeUri.replace(
          queryParameters: {
            ...resumeUri.queryParameters,
            'resume_seq': '${++_liveEdgeSeq}',
          },
        );
      }
      await _player.open(
        Media(
          resumeUri.toString(),
          start: resumeStart,
        ),
      );
      if (!mounted || _conflictHandled || _switchingChannel) return;
      await _applyPlayerVolume();
      await _applySubtitleSelection();
      _diag(DiagCategory.playback, 'player: resume open completed');
    } catch (e) {
      if (!mounted || _conflictHandled || _switchingChannel) return;
      _diag(DiagCategory.playback, 'player: resume failed: $e');
      _resumeWatchdogTimer?.cancel();
      _enterInterruptedState('$e');
    }
  }

  void _stopSubtitleSyncTimer() {
    _subtitleSyncTimer?.cancel();
    _subtitleSyncTimer = null;
    _subtitleRetryTimer?.cancel();
    _subtitleRetryTimer = null;
  }

  void _startSubtitleSyncTimer() {
    if (_subtitleSyncTimer != null) return;
    _subtitleSyncTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => unawaited(_syncSubtitleTick()),
    );
  }

  void _requestImmediateSubtitleSync() {
    if (!mounted || !_subtitlesOn) return;
    if (_pollingSubtitleSync) {
      _pendingImmediateSubtitleSync = true;
      return;
    }
    unawaited(_syncSubtitleTick(advanceClock: false));
  }

  Future<String> _safeGetProp(NativePlayer platform, String name) async {
    try {
      return await platform.getProperty(name);
    } catch (_) {
      return '';
    }
  }

  void _resetSubtitleTrackTracking() {
    _aribPtsOffset = null;
    _demuxerStartTimeSeconds = null;
    _usingDirectAribCaptions = false;
    _suppressedCaptionSignature = null;
    _lastSeenSubStartSeconds = null;
    _lastPlaybackTimeSeconds = null;
  }

  void _clearDisplayedSubtitles({bool notify = true, bool stopTimer = false}) {
    if (stopTimer || !_subtitlesOn) {
      _stopSubtitleSyncTimer();
    } else {
      _subtitleRetryTimer?.cancel();
      _subtitleRetryTimer = null;
    }
    _subtitleTracker.reset();
    _plainSubtitleLines = const [];
    _rawAssSubtitle = '';
    _activeSubStartSeconds = null;
    _activeClearAfterSeconds = null;
    _subtitleMismatchRetries = 0;
    _lastRenderedPlainCompact = '';
    if (_visibleSubtitleCues.isEmpty) return;
    _visibleSubtitleCues = const [];
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _recomputeVisibleSubtitles({bool atomicSnapshot = false}) {
    if (!_subtitlesOn) {
      _clearDisplayedSubtitles(stopTimer: true);
      return;
    }
    final rawCues = resolveRawSubtitleCues(
      rawAss: _rawAssSubtitle,
      plainLines: _plainSubtitleLines,
      playResWidth: _assPlayResWidth,
      playResHeight: _assPlayResHeight,
      atomicSnapshot: atomicSnapshot,
    );
    var nextCues = _subtitleTracker.update(
      rawCues,
      _subtitlePlaybackClock,
      mpvSubStartSeconds: _activeSubStartSeconds,
    );
    if (nextCues.isNotEmpty) {
      _startSubtitleSyncTimer();
      final layoutSource = widget.session is AribCaptionLayoutSource
          ? widget.session as AribCaptionLayoutSource
          : null;
      final ptsRef = _activeSubStartSeconds ?? _lastPlaybackTimeSeconds;
      if (layoutSource != null && ptsRef != null) {
        final events = layoutSource.aribCaptionEvents;
        _aribPtsOffset = resolveAribPtsOffset(
          events: events,
          mpvSubStartSeconds: ptsRef,
          firstStreamPtsSeconds: layoutSource.firstStreamPtsSeconds,
          currentOffset: _aribPtsOffset,
        );
        if (_aribPtsOffset != null) {
          final matched = findMatchingAribLayoutEvent(
            events: events,
            mpvSubStartSeconds: ptsRef,
            ptsOffset: _aribPtsOffset!,
          );
          if (matched != null) {
            _activeClearAfterSeconds = matched.clearAfterSeconds;
            nextCues = applyAribLayoutToCues(cues: nextCues, layout: matched);
          }
        }
      }
    }
    final changed = !_cuesEqual(_visibleSubtitleCues, nextCues);
    _visibleSubtitleCues = nextCues;
    if (changed && mounted) {
      setState(() {});
    }
  }

  Future<void> _resetAribSubtitleDecoder(NativePlayer platform) async {
    if (_resettingAribDecoder || !mounted || !_subtitlesOn) return;
    _resettingAribDecoder = true;
    _lastAribDecoderResetAt = _now();
    _diag(
      DiagCategory.playback,
      'player: resetting libaribb24 decoder to clear accumulated timing buffer',
    );
    try {
      await platform.setProperty('sid', 'no');
      final id = subtitleTrackIdToSelect(
        subtitlesOn: _subtitlesOn,
        subtitleTrackIds: [for (final track in _realSubtitleTracks) track.id],
      );
      if (mounted && _subtitlesOn && id != null) {
        await platform.setProperty('sid', id);
      }
      if (mounted) {
        _resetSubtitleTrackTracking();
        _clearDisplayedSubtitles(stopTimer: false);
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: arib decoder reset failed: $e');
    } finally {
      _resettingAribDecoder = false;
    }
  }

  bool _cuesEqual(List<SubtitleCue> a, List<SubtitleCue> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].dedupeKey != b[i].dedupeKey ||
          a[i].backgroundColorOverride != b[i].backgroundColorOverride) {
        return false;
      }
      final sa = a[i].spans;
      final sb = b[i].spans;
      if (sa.length != sb.length) return false;
      for (var j = 0; j < sa.length; j++) {
        if (sa[j].text != sb[j].text ||
            sa[j].color != sb[j].color ||
            sa[j].scale != sb[j].scale ||
            sa[j].drcsGlyph != sb[j].drcsGlyph) {
          return false;
        }
      }
    }
    return true;
  }

  void _syncSuperimposeTick() {
    if (!mounted || _conflictHandled || _switchingChannel || _error != null) {
      return;
    }
    final enabled = ref.read(superimposeEnabledProvider);
    if (!enabled) {
      if (_visibleSuperimposeCues.isNotEmpty) {
        setState(() => _visibleSuperimposeCues = const []);
      }
      return;
    }
    if (widget.session case final AribCaptionLayoutSource source) {
      final events = source.aribSuperimposeEvents;
      if (events.isEmpty) {
        if (_visibleSuperimposeCues.isNotEmpty) {
          setState(() => _visibleSuperimposeCues = const []);
        }
        return;
      }

      final ptsOffset =
          _aribPtsOffset ??
          (_demuxerStartTimeSeconds != null
              ? -_demuxerStartTimeSeconds!
              : (source.firstStreamPtsSeconds != null
                    ? -source.firstStreamPtsSeconds!
                    : 0.0));
      final playbackTime =
          _lastPlaybackTimeSeconds ??
          (_effectiveRecordedPosition.inMilliseconds / 1000.0);
      final now = _now();
      var liveBufferDelaySeconds = 0.0;
      if (widget.live) {
        final inputs = _currentLiveSeekInputs(now);
        final lag = resolveLivePlaybackLagSeconds(
          liveDelayedByPause: _liveDelayedByPause,
          cacheStartSeconds: _liveCacheStartSec,
          cacheEndSeconds: _liveCacheEndSec,
          liveEdgeSeconds: _liveCacheLiveEdgeSec,
          effectivePosSeconds: inputs.effectivePos,
          fallbackLagSeconds: inputs.fallbackLag,
          streamEpoch: _liveStreamEpoch,
          now: now,
          bufferedAheadSeconds: _bufferedAheadSeconds,
          isScrubbing: _livePendingSeekBaseSec != null,
        );
        final configured = (_bufferPlan?.configuredSeconds ?? 0).toDouble();
        liveBufferDelaySeconds = lag > configured ? lag : configured;
      }
      final resolved = resolveActiveSuperimposeCues(
        events: events,
        isLive: widget.live,
        now: now,
        currentPlaybackMpvPts: playbackTime,
        ptsOffset: ptsOffset,
        liveBufferDelaySeconds: liveBufferDelaySeconds,
      );
      if (!_cuesEqual(_visibleSuperimposeCues, resolved.cues)) {
        setState(() => _visibleSuperimposeCues = resolved.cues);
      }

      final seq = resolved.soundSequence;
      final soundId = resolved.builtinSoundId;
      if (seq != null &&
          soundId != null &&
          seq != _lastPlayedSuperimposeSoundSeq) {
        _lastPlayedSuperimposeSoundSeq = seq;
        if (ref.read(superimposeSoundEnabledProvider) &&
            _playingNow &&
            !_buffering &&
            !(_seekDebounceTimer?.isActive ?? false) &&
            !(_liveSeekDebounceTimer?.isActive ?? false)) {
          unawaited(
            ref
                .read(aribSoundPlayerProvider)
                .playAribBuiltinSound(
                  soundId,
                  urgent: resolved.isUrgent,
                ),
          );
        }
      }
    }
  }

  JikkyoChannelMatch _resolveCurrentJikkyoMatch(JikkyoSettings settings) {
    if (widget.live || widget.isChasePlayback) {
      final ch = _activeLiveChannel;
      final chNum = ch != null ? _liveChannelNumbers[liveServiceKey(ch)] : null;
      return resolveJikkyoChannel(
        settings: settings,
        bandId: ch?.bandId,
        networkId: ch?.networkId,
        serviceId: ch?.serviceId,
        channelNumber: chNum,
        channelName: ch?.channelName ?? widget.title,
      );
    }
    return resolveJikkyoChannel(
      settings: settings,
      broadcastingType: widget.recordedBroadcastingType,
      serviceId: widget.recordedServiceId,
      channelName: widget.recordedChannelName,
    );
  }

  void _startOrRestartJikkyo() {
    _stopJikkyo(clearOverlay: true);
    if (!_jikkyoOn || !mounted) return;
    final settings = ref.read(jikkyoSettingsProvider);
    final match = _resolveCurrentJikkyoMatch(settings);
    _jikkyoMatch = match;
    if (!match.hasChannel) {
      if (mounted) setState(() {});
      return;
    }

    final controller = JikkyoPlaybackController(
      client: ref.read(jikkyoClientProvider),
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );
    _jikkyoController = controller;
    if (widget.live || widget.isChasePlayback) {
      final ch = _activeLiveChannel;
      final now = _now();
      final clock = widget.isChasePlayback
          ? resolveChaseJikkyoPlaybackClock(
              now: now,
              recordingStartedAt:
                  widget.chaseRecordingStartedAt ??
                  widget.recordedScheduledStart,
              playbackPosition: _effectiveRecordedPosition,
            )
          : _effectiveLivePlaybackClock(now);
      final liveTitle = ch != null
          ? resolveLiveOsdProgramInfo(
              channel: ch,
              guideEvents: _guideEventsForChannel(ch),
              now: clock,
            ).currentTitle
          : widget.title;
      controller.startLive(jkId: match.jkId!, initialNasneTitle: liveTitle);
    } else {
      final start = widget.recordedScheduledStart;
      if (start != null) {
        final dur = _effectiveDuration > Duration.zero
            ? _effectiveDuration
            : (widget.knownDuration ?? const Duration(minutes: 60));
        controller.startRecorded(
          jkId: match.jkId!,
          scheduledStart: start,
          duration: dur,
        );
      }
    }

    _jikkyoSyncTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _syncJikkyoTick(),
    );
    if (mounted) setState(() {});
  }

  void _stopJikkyo({bool clearOverlay = true}) {
    _jikkyoSyncTimer?.cancel();
    _jikkyoSyncTimer = null;
    _jikkyoController?.dispose();
    _jikkyoController = null;
    if (clearOverlay) {
      _jikkyoOverlayController.clear();
    }
  }

  void _syncJikkyoTick() {
    if (!mounted ||
        !_jikkyoOn ||
        _conflictHandled ||
        _switchingChannel ||
        _error != null) {
      return;
    }
    final controller = _jikkyoController;
    if (controller == null) return;
    final settings = ref.read(jikkyoSettingsProvider);

    if (widget.live || widget.isChasePlayback) {
      final now = _now();
      final playbackClock = widget.isChasePlayback
          ? resolveChaseJikkyoPlaybackClock(
              now: now,
              recordingStartedAt:
                  widget.chaseRecordingStartedAt ??
                  widget.recordedScheduledStart,
              playbackPosition: _effectiveRecordedPosition,
            )
          : _effectiveLivePlaybackClock(now);
      final ch = _activeLiveChannel;
      if (ch != null) {
        final currentTitle = resolveLiveOsdProgramInfo(
          channel: ch,
          guideEvents: _guideEventsForChannel(ch),
          now: playbackClock,
        ).currentTitle;
        controller.updateLiveProgramTitle(currentTitle);
      }
      if (!_playingNow || _buffering || _interrupted) return;
      final delaySeconds = widget.isChasePlayback
          ? settings.liveDelaySeconds
          : resolveLiveJikkyoDelaySeconds(
              baseLiveDelaySeconds: settings.liveDelaySeconds,
              liveDelayedByPause: _liveDelayedByPause,
              configuredLiveBufferSeconds: _bufferPlan?.configuredSeconds ?? 0,
              bufferedAheadSeconds: _bufferedAheadSeconds,
            );
      final incoming = controller.pollLiveComments(
        effectivePlaybackClock: playbackClock,
        delaySeconds: delaySeconds,
        manualOffsetSeconds: _jikkyoManualOffsetSeconds,
      );
      if (incoming.isNotEmpty) {
        _jikkyoOverlayController.enqueue(incoming);
      }
      return;
    }

    if (!_playingNow || _buffering || _interrupted) return;
    final incoming = controller.pollRecordedComments(
      position: _effectiveRecordedPosition,
      offsetSeconds: _jikkyoManualOffsetSeconds,
    );
    if (incoming.isNotEmpty) {
      _jikkyoOverlayController.enqueue(incoming);
    }
  }

  void _toggleJikkyo() {
    final next = !_jikkyoOn;
    setState(() => _jikkyoOn = next);
    unawaited(ref.read(jikkyoEnabledProvider.notifier).set(next));
    if (next) {
      _startOrRestartJikkyo();
      _showHudMessage(Icons.chat_bubble, 'ニコニコ実況 ON');
    } else {
      _stopJikkyo(clearOverlay: true);
      _showHudMessage(Icons.chat_bubble_outline, 'ニコニコ実況 OFF');
    }
  }

  Widget _buildJikkyoOsdStatusRow() {
    final match = _jikkyoMatch;
    final controller = _jikkyoController;
    final offsetSuffix = _jikkyoManualOffsetSeconds == 0
        ? ''
        : ' / 補正 ${_jikkyoManualOffsetSeconds > 0 ? '+$_jikkyoManualOffsetSeconds' : '$_jikkyoManualOffsetSeconds'}秒';
    final String statusText;
    if (match == null) {
      statusText = '実況: 準備中…';
    } else if (match.isDisabled) {
      statusText = '実況: このチャンネルは無効（「実況調整」から変更可）';
    } else if (!match.hasChannel) {
      statusText = '実況: 対応チャンネル未割当（「実況調整」から選択可）';
    } else {
      final chLabel = match.channelDef?.displayLabel ?? match.jkId!;
      if (widget.live || widget.isChasePlayback) {
        final jkTitle = controller?.jikkyoProgramTitle;
        if (jkTitle != null && jkTitle.isNotEmpty) {
          statusText = '実況: $chLabel「$jkTitle」$offsetSuffix';
        } else if (controller?.liveConnected == true) {
          statusText = '実況: $chLabel（接続中）$offsetSuffix';
        } else {
          statusText = '実況: $chLabel（番組情報取得中…）$offsetSuffix';
        }
      } else {
        if (widget.recordedScheduledStart == null) {
          statusText = '実況: $chLabel（放送日時不明のため過去ログ非対応）';
        } else if (controller?.recordedLoadedAny == true) {
          final count = controller!.totalCommentCount;
          statusText = '実況: $chLabel（過去ログ $count件）$offsetSuffix';
        } else {
          statusText = '実況: $chLabel（過去ログ取得中…）$offsetSuffix';
        }
      }
    }
    final showMismatch =
        (widget.live || widget.isChasePlayback) &&
        (controller?.isProgramLikelyDifferent ?? false);
    return Row(
      children: [
        const Icon(Icons.chat_bubble_outline, color: Colors.white70, size: 14),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            statusText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: appDateTimeTextStyle(
              const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
        ),
        if (showMismatch) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFF57C00).withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: Colors.amberAccent, width: 1),
            ),
            child: const Text(
              '別番組の可能性',
              style: TextStyle(
                color: Colors.amberAccent,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _openJikkyoQuickDialog() async {
    _osdTimer?.cancel();
    if (!mounted) return;
    final settingsNotifier = ref.read(jikkyoSettingsProvider.notifier);
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final currentSettings = ref.read(jikkyoSettingsProvider);
            final currentMatch = _resolveCurrentJikkyoMatch(currentSettings);
            final currentChText = currentMatch.isDisabled
                ? 'このチャンネルは無効'
                : (currentMatch.channelDef?.displayLabel ?? '自動判定なし（未割当）');
            final sourceHint = switch (currentMatch.source) {
              JikkyoMatchSource.manual => '手動設定',
              JikkyoMatchSource.disabled => '手動無効',
              JikkyoMatchSource.unmatched => '未一致',
              _ => '自動判定',
            };
            return AlertDialog(
              title: const Text('ニコニコ実況調整'),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('現在の参照チャンネル: $currentChText（$sourceHint）'),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.tv),
                      label: const Text('チャンネルを変更 / 無効化'),
                      onPressed: () async {
                        final selected = await _pickJikkyoChannelDialog(
                          dialogCtx,
                          currentMatch: currentMatch,
                        );
                        if (selected == null) return;
                        if (selected == '__auto__') {
                          await settingsNotifier.removeChannelOverride(
                            currentMatch.overrideKey,
                          );
                        } else {
                          await settingsNotifier.setChannelOverride(
                            currentMatch.overrideKey,
                            selected,
                            label: currentMatch.displayLabel,
                          );
                        }
                        if (mounted) {
                          _startOrRestartJikkyo();
                          setDialogState(() {});
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '表示タイミング補正: '
                      '${_jikkyoManualOffsetSeconds == 0 ? '±0秒' : '${_jikkyoManualOffsetSeconds > 0 ? '+$_jikkyoManualOffsetSeconds' : '$_jikkyoManualOffsetSeconds'}秒'}',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final delta in const [-10, -1, 0, 1, 10])
                          OutlinedButton(
                            onPressed: () {
                              setState(() {
                                if (delta == 0) {
                                  _jikkyoManualOffsetSeconds = 0;
                                } else {
                                  _jikkyoManualOffsetSeconds =
                                      (_jikkyoManualOffsetSeconds + delta)
                                          .clamp(-300, 300);
                                }
                              });
                              setDialogState(() {});
                            },
                            child: Text(
                              delta == 0
                                  ? '0秒'
                                  : (delta > 0 ? '+$delta秒' : '$delta秒'),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('閉じる'),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted) {
      _resetOsdTimer();
    }
  }

  Future<String?> _pickJikkyoChannelDialog(
    BuildContext parentCtx, {
    required JikkyoChannelMatch currentMatch,
  }) {
    return showDialog<String>(
      context: parentCtx,
      builder: (ctx) {
        return AlertDialog(
          title: Text('${currentMatch.displayLabel} の実況先'),
          content: SizedBox(
            width: 420,
            height: 360,
            child: ListView(
              children: [
                ListTile(
                  leading: const Icon(Icons.auto_fix_high),
                  title: const Text('自動判定に戻す'),
                  onTap: () => Navigator.of(ctx).pop('__auto__'),
                ),
                ListTile(
                  leading: const Icon(Icons.block),
                  title: const Text('このチャンネルは実況しない（無効）'),
                  selected: currentMatch.isDisabled,
                  onTap: () => Navigator.of(ctx).pop(kJikkyoDisabledId),
                ),
                const Divider(),
                for (final ch in kJikkyoChannels)
                  ListTile(
                    title: Text(ch.displayLabel),
                    selected: currentMatch.jkId == ch.id,
                    trailing: currentMatch.jkId == ch.id
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(ch.id),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _ensureAssExtradataLoaded(NativePlayer platform) async {
    if (_assExtradataLoaded) return;
    _assExtradataLoaded = true;
    try {
      final extradata = await platform.getProperty('sub-ass-extradata');
      final res = parseAssPlayRes(extradata);
      _assPlayResWidth = res.width;
      _assPlayResHeight = res.height;
    } catch (_) {}
  }

  Future<void> _observeAssSubtitle() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('sub-text-ass', (value) async {
        if (!mounted || _conflictHandled || _switchingChannel) return;
        await _ensureAssExtradataLoaded(platform);
        if (!_loggedAssSample && value.trim().isNotEmpty) {
          _loggedAssSample = true;
          _diag(
            DiagCategory.playback,
            'player: ass subtitle sample '
            '(${_assPlayResWidth.toInt()}x${_assPlayResHeight.toInt()}): '
            '${value.replaceAll('\n', ' | ')}',
          );
        }
        if (!_subtitlesOn) return;
        if (value.trim().isEmpty && _plainSubtitleLines.isEmpty) {
          if (_usingDirectAribCaptions) {
            _requestImmediateSubtitleSync();
          } else {
            _clearDisplayedSubtitles();
          }
          return;
        }
        _requestImmediateSubtitleSync();
      });
    } catch (e) {
      _diag(DiagCategory.playback, 'player: sub-text-ass observation failed: $e');
    }
  }

  Future<void> _syncSubtitleTick({bool advanceClock = true}) async {
    if (_pollingSubtitleSync) {
      if (!advanceClock) _pendingImmediateSubtitleSync = true;
      return;
    }
    if (!mounted || !_subtitlesOn) {
      if (!_subtitlesOn) _stopSubtitleSyncTimer();
      return;
    }
    _pollingSubtitleSync = true;
    try {
      if (advanceClock && _playingNow && !_buffering) {
        _subtitlePlaybackClock += const Duration(milliseconds: 250);
      }
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await _ensureAssExtradataLoaded(platform);
        final props = await Future.wait<String>([
          _safeGetProp(platform, 'sub-text'),
          _safeGetProp(platform, 'sub-text-ass'),
          _safeGetProp(platform, 'sub-start'),
          _safeGetProp(platform, 'sub-end'),
          _safeGetProp(platform, 'playback-time'),
          _safeGetProp(platform, 'demuxer-start-time'),
        ]);
        if (!mounted || !_subtitlesOn) return;
        final plainNow = props[0];
        final rawAssNow = props[1];
        final subStart = double.tryParse(props[2]);
        final subEnd = double.tryParse(props[3]);
        final playbackTime = double.tryParse(props[4]);
        final demuxStart = double.tryParse(props[5]);
        if (demuxStart != null && demuxStart.isFinite) {
          _demuxerStartTimeSeconds = demuxStart;
        }
        if (playbackTime != null && playbackTime.isFinite) {
          _lastPlaybackTimeSeconds = playbackTime;
        }
        if (!_loggedAssSample && rawAssNow.trim().isNotEmpty) {
          _loggedAssSample = true;
          _diag(
            DiagCategory.playback,
            'player: ass subtitle sample '
            '(${_assPlayResWidth.toInt()}x${_assPlayResHeight.toInt()}): '
            '${rawAssNow.replaceAll('\n', ' | ')}',
          );
        }

        final directSource = widget.session is AribCaptionLayoutSource
            ? widget.session as AribCaptionLayoutSource
            : null;
        if (directSource != null && playbackTime != null) {
          final prevOffset = _aribPtsOffset;
          _aribPtsOffset = resolveDirectAribPtsOffset(
            events: directSource.aribCaptionEvents,
            playbackTimeSeconds: playbackTime,
            mpvSubStartSeconds: subStart,
            demuxerStartTimeSeconds: _demuxerStartTimeSeconds,
            firstStreamPtsSeconds: directSource.firstStreamPtsSeconds,
            currentOffset: _aribPtsOffset,
          );
          if (_aribPtsOffset != null &&
              (prevOffset == null ||
                  (_aribPtsOffset! - prevOffset).abs() > 1.0)) {
            _diag(
              DiagCategory.playback,
              'player: direct ARIB offset=$_aribPtsOffset '
              't=$playbackTime demux=$_demuxerStartTimeSeconds '
              'firstPts=${directSource.firstStreamPtsSeconds} '
              'events=${directSource.aribCaptionEvents.length}',
            );
          }
          if (_aribPtsOffset != null) {
            final direct = resolveDirectAribTsSubtitleCues(
              events: directSource.aribCaptionEvents,
              currentPlaybackMpvPts: playbackTime,
              ptsOffset: _aribPtsOffset!,
            );
            if (direct.handled) {
              _usingDirectAribCaptions = true;
              _subtitleMismatchRetries = 0;
              _suppressedCaptionSignature = null;
              if (subStart != null) {
                _lastSeenSubStartSeconds = subStart;
              }
              final changed = !_cuesEqual(_visibleSubtitleCues, direct.cues);
              _visibleSubtitleCues = direct.cues;
              if (changed && mounted) {
                setState(() {});
              }
              return;
            }
          }
        }
        _usingDirectAribCaptions = false;

        final nextPlain = [
          for (final line in plainNow.split('\n'))
            if (line.trim().isNotEmpty) line,
        ];
        if (nextPlain.isEmpty && rawAssNow.trim().isEmpty) {
          _suppressedCaptionSignature = null;
          _clearDisplayedSubtitles(stopTimer: false);
          return;
        }

        if (canResetAribSubtitleDecoderSafely(
              live: widget.live,
              configuredLiveBufferSeconds: _bufferPlan?.configuredSeconds ?? 0,
              liveDelayedByPause: _liveDelayedByPause,
              bufferedAheadSeconds: _bufferedAheadSeconds,
            ) &&
            shouldResetAribSubtitleDecoder(
              subStartSeconds: subStart,
              subEndSeconds: subEnd,
              playbackTimeSeconds: playbackTime,
              plainUtf8Bytes: utf8.encode(plainNow).length,
              assUtf8Bytes: utf8.encode(rawAssNow).length,
            ) &&
            !_resettingAribDecoder &&
            (_lastAribDecoderResetAt == null ||
                _now().difference(_lastAribDecoderResetAt!) >=
                    const Duration(seconds: 8))) {
          await _resetAribSubtitleDecoder(platform);
          return;
        }

        final nextPlainCompact = normalizeAribSubtitleSymbols(
          nextPlain.join(),
        ).replaceAll(RegExp(r'[\s\u00A0]+'), '');
        final captionSig = subtitleCaptionSignature(
          subStartSeconds: subStart,
          plainCompact: nextPlainCompact,
        );
        if (shouldSuppressClearedSubtitle(
          suppressedSignature: _suppressedCaptionSignature,
          currentSignature: captionSig,
        )) {
          return;
        }
        _suppressedCaptionSignature = null;

        final assMatches = subtitleTextMatchesAss(
          rawAss: rawAssNow,
          plainLines: nextPlain,
          playResWidth: _assPlayResWidth,
          playResHeight: _assPlayResHeight,
        );
        final textChanged =
            nextPlainCompact != _lastRenderedPlainCompact &&
            nextPlainCompact.isNotEmpty;
        final subStartStale =
            textChanged &&
            subStart != null &&
            _lastSeenSubStartSeconds != null &&
            (subStart - _lastSeenSubStartSeconds!).abs() < 0.05;

        final layoutSource = widget.session is AribCaptionLayoutSource
            ? widget.session as AribCaptionLayoutSource
            : null;
        final ptsRef = subStart ?? playbackTime;
        AribCaptionLayoutEvent? matchedLayout;
        if (layoutSource != null && ptsRef != null) {
          _aribPtsOffset = resolveAribPtsOffset(
            events: layoutSource.aribCaptionEvents,
            mpvSubStartSeconds: ptsRef,
            firstStreamPtsSeconds: layoutSource.firstStreamPtsSeconds,
            currentOffset: _aribPtsOffset,
          );
          if (_aribPtsOffset != null) {
            matchedLayout = findMatchingAribLayoutEvent(
              events: layoutSource.aribCaptionEvents,
              mpvSubStartSeconds: ptsRef,
              ptsOffset: _aribPtsOffset!,
            );
          }
        }
        final waitingForTsLayout =
            layoutSource != null &&
            layoutSource.aribCaptionEvents.isNotEmpty &&
            matchedLayout == null;

        if (((rawAssNow.trim().isNotEmpty && !assMatches) ||
                (rawAssNow.trim().isEmpty && _subtitleMismatchRetries == 0) ||
                subStartStale ||
                waitingForTsLayout) &&
            _subtitleMismatchRetries < 3) {
          _subtitleMismatchRetries++;
          _subtitleRetryTimer?.cancel();
          _subtitleRetryTimer = Timer(
            const Duration(milliseconds: 45),
            _requestImmediateSubtitleSync,
          );
          return;
        }
        _subtitleMismatchRetries = 0;

        if (layoutSource != null &&
            _aribPtsOffset != null &&
            ptsRef != null &&
            playbackTime != null &&
            hasAribClearSinceCaption(
              events: layoutSource.aribCaptionEvents,
              activeCaptionMpvPts: ptsRef,
              currentPlaybackMpvPts: playbackTime,
              ptsOffset: _aribPtsOffset!,
              activeClearAfterSeconds:
                  matchedLayout?.clearAfterSeconds ?? _activeClearAfterSeconds,
            )) {
          _suppressedCaptionSignature = captionSig;
          _clearDisplayedSubtitles(stopTimer: false);
          return;
        }

        _lastRenderedPlainCompact = nextPlainCompact;
        if (subStart != null) {
          _lastSeenSubStartSeconds = subStart;
        }
        _activeSubStartSeconds = ptsRef;
        _plainSubtitleLines = nextPlain;
        _rawAssSubtitle = rawAssNow;
      }
      _recomputeVisibleSubtitles(atomicSnapshot: true);
    } finally {
      _pollingSubtitleSync = false;
      if (_pendingImmediateSubtitleSync && mounted && _subtitlesOn) {
        _pendingImmediateSubtitleSync = false;
        unawaited(_syncSubtitleTick(advanceClock: false));
      }
    }
  }

  /// Applies the caption selection for the current toggle
  /// state (plan 53): the first caption track when on, and
  /// mpv's no-track selection when off — the off case is what
  /// keeps mpv's language-based auto-selection from turning
  /// captions on by itself.
  Future<void> _applySubtitleSelection() async {
    final id = subtitleTrackIdToSelect(
      subtitlesOn: _subtitlesOn,
      subtitleTrackIds: [for (final track in _realSubtitleTracks) track.id],
    );
    final currentId = _selectedTrack.subtitle.id;
    try {
      if (id == null) {
        _clearDisplayedSubtitles(stopTimer: !_subtitlesOn);
        if (currentId != 'no') {
          await _player.setSubtitleTrack(SubtitleTrack.no());
        }
      } else {
        _startSubtitleSyncTimer();
        final alreadySelected =
            currentId == id ||
            (currentId == 'auto' &&
                _realSubtitleTracks.isNotEmpty &&
                _realSubtitleTracks.first.id == id);
        if (!alreadySelected) {
          _assExtradataLoaded = false;
          await _player.setSubtitleTrack(
            _realSubtitleTracks.firstWhere((track) => track.id == id),
          );
        }
        Future.delayed(const Duration(milliseconds: 250), () {
          if (mounted && _subtitlesOn) {
            unawaited(_syncSubtitleTick());
          }
        });
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: subtitle selection failed: $e');
    }
  }

  void _toggleSubtitles() {
    setState(() => _subtitlesOn = !_subtitlesOn);
    _diag(
      DiagCategory.playback,
      'player: subtitles ${_subtitlesOn ? 'on' : 'off'} (user toggle)',
    );
    unawaited(ref.read(subtitlesEnabledProvider.notifier).set(_subtitlesOn));
    if (!_subtitlesOn) {
      _resetSubtitleTrackTracking();
      _clearDisplayedSubtitles(stopTimer: true);
    }
    _applySubtitleSelection();
  }

  Future<void> _selectAudioTrack(int index) async {
    if (index < 0 || index >= _realAudioTracks.length) return;
    final track = _realAudioTracks[index];
    _diag(
      DiagCategory.playback,
      'player: audio track -> ${audioTrackLabel(index)} (id=${track.id})',
    );
    try {
      await _player.setAudioTrack(track);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: audio selection failed: $e');
    }
  }

  /// Applies a user-chosen playback rate (plan 86, plan 85
  /// item 7). mpv pitch-corrects the audio at these rates,
  /// so speech stays intelligible; the proxy and the stream
  /// are untouched — the demuxer just consumes faster.
  Future<void> _selectPlaybackRate(double rate) async {
    if (rate == _playbackRate) return;
    setState(() => _playbackRate = rate);
    _diag(
      DiagCategory.playback,
      'player: playback rate -> ${playbackSpeedLabel(rate)} '
      '(user selection)',
    );
    try {
      await _player.setRate(rate);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: rate change failed: $e');
    }
  }

  int get _selectedAudioIndex => selectedAudioIndex(
    selectedId: _selectedTrack.audio.id,
    trackIds: [for (final track in _realAudioTracks) track.id],
  );

  /// Follows mpv's `seekable` property into [_seekable]
  /// (player UI follow-up): the recorded screen's skip
  /// buttons' enable signal. mpv re-evaluates the property
  /// as the demuxer settles, so this is an observation,
  /// not a one-shot read.
  Future<void> _observeSeekable() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('seekable', (value) async {
        final seekable = isSeekablePropertyValue(value);
        if (seekable != _seekable.value) {
          _diag(
            DiagCategory.playback,
            'player: seekable=$value; skip buttons '
            '${seekable ? 'enabled' : 'disabled'}',
          );
          _seekable.value = seekable;
        }
      });
    } catch (e) {
      _diag(DiagCategory.playback, 'player: seekable observation failed: $e');
    }
  }

  Future<void> _observeCacheDuration() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('demuxer-cache-duration', (value) async {
        final parsed = double.tryParse(value);
        if (parsed == null || parsed.isNaN || parsed.isInfinite) return;
        final clamped = math.max(0.0, parsed);
        final prevPreSec = _effectivePreBufferSeconds;
        final prevFloor = _bufferedAheadSeconds.floor();
        _bufferedAheadSeconds = clamped;
        final waitingForInitial = _isPreBuffering;
        if (mounted &&
            ((waitingForInitial && _effectivePreBufferSeconds != prevPreSec) ||
                (_proxyReconnecting && clamped.floor() != prevFloor) ||
                (_seekHudVisible && clamped.floor() != prevFloor) ||
                (_osdOpen && _syncDisplayedBufferBadge()))) {
          setState(() {});
        }
      });
    } catch (e) {
      _diag(
        DiagCategory.playback,
        'player: demuxer-cache-duration observation failed: $e',
      );
    }
  }

  Future<void> _loadLiveGuideEvents({bool force = false}) async {
    if (!widget.live || _liveGuideLoading) return;
    final bandLoader = widget.loadLiveBandGuideEvents;
    final singleLoader = widget.loadLiveGuideEvents;
    if (bandLoader == null && singleLoader == null) return;
    final now = _now();
    if (!force &&
        _lastLiveGuideAttemptAt != null &&
        now.difference(_lastLiveGuideAttemptAt!) <
            const Duration(seconds: 30)) {
      return;
    }
    _liveGuideLoading = true;
    _lastLiveGuideAttemptAt = now;
    try {
      if (bandLoader != null) {
        final map = await bandLoader();
        if (mounted && map.isNotEmpty) {
          final active = _activeLiveChannel;
          setState(() {
            final nextBand = <String, List<EpgEvent>>{
              for (final entry in _liveBandGuideEvents.entries)
                entry.key: List<EpgEvent>.of(entry.value),
            };
            for (final entry in map.entries) {
              nextBand[entry.key] = mergeLiveProgramEventLists(
                List<EpgEvent>.of(entry.value),
                nextBand[entry.key] ?? const [],
              );
            }
            _liveBandGuideEvents = nextBand;
            if (active != null) {
              final activeEvents = nextBand[liveServiceKey(active)];
              if (activeEvents != null && activeEvents.isNotEmpty) {
                _liveGuideEvents = mergeLiveProgramEventLists(
                  activeEvents,
                  _liveGuideEvents,
                );
              }
            }
          });
        }
      }
      if (singleLoader != null &&
          (_liveGuideEvents.isEmpty || (force && bandLoader == null))) {
        final events = await singleLoader();
        if (mounted && events.isNotEmpty) {
          final active = _activeLiveChannel;
          setState(() {
            final mergedSingle = mergeLiveProgramEventLists(
              List<EpgEvent>.of(events),
              _liveGuideEvents,
            );
            _liveGuideEvents = mergedSingle;
            if (active != null) {
              final key = liveServiceKey(active);
              _liveBandGuideEvents = {
                ..._liveBandGuideEvents,
                key: mergeLiveProgramEventLists(
                  mergedSingle,
                  _liveBandGuideEvents[key] ?? const [],
                ),
              };
            }
          });
        }
      }
    } catch (_) {
    } finally {
      _liveGuideLoading = false;
    }
  }

  Future<void> _loadLiveChannelMetadata() async {
    final loader = widget.loadLiveChannelMetadata;
    if (!widget.live || loader == null || _liveChannelMetaLoading) return;
    _liveChannelMetaLoading = true;
    try {
      final loaded = await loader();
      if (!mounted) return;
      if (loaded.numbers.isNotEmpty || loaded.logos.isNotEmpty) {
        setState(() {
          if (loaded.numbers.isNotEmpty) {
            _liveChannelNumbers = {
              ..._liveChannelNumbers,
              ...loaded.numbers,
            };
          }
          if (loaded.logos.isNotEmpty) {
            _liveChannelLogos = {
              ..._liveChannelLogos,
              ...loaded.logos,
            };
          }
        });
      }
    } catch (_) {
    } finally {
      _liveChannelMetaLoading = false;
    }
  }

  Future<void> _loadRecordedChannelMetadata() async {
    final loader = widget.loadRecordedChannelMetadata;
    if (widget.live || loader == null || _recordedChannelMetaLoading) return;
    _recordedChannelMetaLoading = true;
    try {
      final loaded = await loader();
      if (!mounted) return;
      final nextNumber = loaded.number ?? _recordedChannelNumber;
      final nextLogo = loaded.logo ?? _recordedChannelLogo;
      if (nextNumber != _recordedChannelNumber ||
          nextLogo != _recordedChannelLogo) {
        setState(() {
          _recordedChannelNumber = nextNumber;
          _recordedChannelLogo = nextLogo;
        });
      }
    } catch (_) {
    } finally {
      _recordedChannelMetaLoading = false;
    }
  }

  Future<void> _refreshLiveChannelSnapshots({bool force = false}) async {
    final refresher = widget.onRefreshLiveChannels;
    if (!widget.live || refresher == null || _liveChannelsRefreshing) return;
    final now = _now();
    if (!force &&
        _lastLiveChannelsRefreshAt != null &&
        now.difference(_lastLiveChannelsRefreshAt!) <
            const Duration(seconds: 20)) {
      return;
    }
    _liveChannelsRefreshing = true;
    _lastLiveChannelsRefreshAt = now;
    try {
      final refreshed = await refresher();
      if (!mounted || refreshed.isEmpty) return;
      final cur = _activeLiveChannel;
      final curKey = cur != null ? liveServiceKey(cur) : null;
      final nextIdx = cur == null
          ? -1
          : refreshed.indexWhere(
              (e) =>
                  liveServiceKey(e.channel) == curKey || e.channel.id == cur.id,
            );
      setState(() {
        _liveSwitchChannels = refreshed;
        if (nextIdx >= 0 && cur != null) {
          _currentLiveSwitchIndex = nextIdx;
          final entry = refreshed[nextIdx];
          var matched = entry.channel;
          for (final c in entry.candidates) {
            if (c.channel.id == cur.id) {
              matched = c.channel;
              break;
            }
          }
          _currentLiveChannel = matched;
          _recordLiveChannelProgramSnapshot(matched);
        }
      });
    } catch (_) {
    } finally {
      _liveChannelsRefreshing = false;
    }
  }

  /// Loads the recording's chapter points once (plan
  /// 112). Runs beside the open, not before it: playback
  /// starts without waiting, and the chapter controls
  /// join the transport rows when the points land. Any
  /// failure — including a synchronous throw from the
  /// loader resolving the unit's services through the
  /// caller's ref — is logged and dropped.
  Future<void> _loadChapters() async {
    final loader = widget.loadChapters;
    if (loader == null || widget.live) return;
    try {
      final chapters = await loader();
      _diag(
        DiagCategory.playback,
        'player: chapters: ${chapters.length} points loaded (plan 112)',
      );
      if (mounted && chapters.isNotEmpty) {
        setState(() => _chapters = chapters);
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chapter load failed: $e');
    }
  }

  /// Seeks to the next or previous chapter point (plan
  /// 112), chosen from the player's current position by
  /// player_chapter_policy. Reached only through the
  /// chapter buttons, which exist only when the title
  /// has points and follow the same seekable signal as
  /// the skip buttons; a side with no point is a no-op.
  Future<void> _seekToChapter({required bool forward}) async {
    final position =
        _chapterCoalescer.pendingTarget ?? _effectiveRecordedPosition;
    final target = forward
        ? nextChapterTarget(chapters: _chapters, position: position)
        : previousChapterTarget(chapters: _chapters, position: position);
    if (target == null) {
      _diag(
        DiagCategory.playback,
        'player: chapter seek ${forward ? 'next' : 'previous'}: '
        'no point from ${position.inSeconds}s (plan 112)',
      );
      return;
    }
    _diag(
      DiagCategory.playback,
      'player: chapter seek ${forward ? 'next' : 'previous'} '
      'queued to ${target.inSeconds}s (plan 112)',
    );
    _committedSeekTarget = target;
    _committedSeekHoldTimer?.cancel();
    _committedSeekHoldTimer = Timer(const Duration(milliseconds: 700), () {
      _committedSeekTarget = null;
      if (_seekHudVisible && mounted) setState(() {});
    });
    _showSeekHud(
      forward ? Icons.fast_forward : Icons.fast_rewind,
      forward ? '次チャプター' : '前チャプター',
    );
    _chapterCoalescer.request(target);
  }

  Future<void> _commitChapterSeek(Duration target) async {
    if (!mounted) return;
    _clearDisplayedSubtitles();
    _resetSubtitleTrackTracking();
    try {
      if (widget.session is TimeSeekableSession && !_seekable.value) {
        await _performTimeSeek(target);
      } else {
        await _player.seek(target);
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chapter seek failed: $e');
    }
  }

  Future<void> _kickLegacyMpvAfterInit() async {
    try {
      final handle = await _player.handle;
      if (!mounted) return;
      final kicked = kickMpvEventLoop(handle);
      _diag(
        DiagCategory.playback,
        'player: legacy mpv wakeup kick ok=$kicked (sdk=$_androidSdkInt)',
      );
    } catch (e) {
      _diag(DiagCategory.playback, 'player: legacy mpv wakeup kick failed: $e');
    }
  }

  Future<void> _logDecodeStatus() async {
    final platform = _player.platform;
    if (platform is! NativePlayer || !mounted) return;
    Future<String> safeProp(String key) async {
      try {
        final v = (await platform.getProperty(key)).trim();
        return v.isEmpty ? '(empty)' : v;
      } catch (_) {
        return '(err)';
      }
    }

    final hwdecCurrent = await safeProp('hwdec-current');
    if (!mounted) return;
    final videoCodec = await safeProp('video-codec');
    if (!mounted) return;
    final voConfigured = await safeProp('vo-configured');
    if (!mounted) return;
    _diag(
      DiagCategory.playback,
      'player: decode status: mode=${_hwdecMode.name} '
      'hwdec-current=$hwdecCurrent codec=$videoCodec vo=$voConfigured',
    );
  }

  Future<void> _open({bool resetRecovery = false}) async {
    _userPaused = false;
    _openStartedAt = Stopwatch()..start();
    _diag(DiagCategory.playback, 'player: opening ${widget.session.mediaUri}');
    try {
      final bufferSeconds = !widget.live
          ? ref.read(recordedBufferSecondsProvider)
          : ref.read(liveBufferSecondsProvider);
      final cacheDir = ref.read(mpvCacheDirectoryProvider);
      final availableDiskBytes =
          ((widget.live || bufferSeconds >= 60) && Platform.isAndroid)
          ? await _fireTvHelper.getCacheAvailableBytes()
          : null;
      if (!mounted || _conflictHandled || _switchingChannel || _exitingPlayback) {
        return;
      }
      final recordedPreBufferWaitSeconds = ref.read(
        recordedPreBufferWaitSecondsProvider,
      );
      final plan = computeMpvBufferPlan(
        live: widget.live,
        bufferSeconds: bufferSeconds,
        isAndroid: Platform.isAndroid,
        availableDiskBytes: availableDiskBytes,
        cacheDirPath: cacheDir?.path,
        liveUseMobile: widget.liveUseMobile,
        isChaseOrInProgress:
            widget.isChasePlayback || widget.isInProgressRecording,
        recordedPreBufferWaitSeconds: recordedPreBufferWaitSeconds,
      );
      if (!mounted) return;
      _logPlaybackTrace(
        'open live=${widget.live} chase=${widget.isChasePlayback} '
        'inProg=${widget.isInProgressRecording} mobile=${widget.liveUseMobile} '
        'bufSec=$bufferSeconds waitSec=${plan.cachePauseWaitSeconds} '
        'initPause=${plan.cachePauseInitial} disk=${plan.useDiskCache} '
        'hwdec=${_hwdecMode.name} sdk=$_androidSdkInt legacySync=$_useLegacySyncMpvInit',
      );
      _ringLog('open', {
        'live': widget.live,
        'chase': widget.isChasePlayback,
        'mobile': widget.liveUseMobile,
        'bufSec': bufferSeconds,
        'disk': plan.useDiskCache,
        'maxB': plan.demuxerMaxBytes,
        'waitSec': plan.cachePauseWaitSeconds,
        'availMB': availableDiskBytes == null
            ? -1
            : (availableDiskBytes ~/ (1024 * 1024)),
      });
      _startStartupTraceTimer();
      _bufferPlan = plan;
      if (!_liveRebufferRecoveryInitialized || resetRecovery) {
        _liveRebufferRecovery = LiveRebufferRecoveryPolicy(
          configuredSeconds: _isNormalLive ? plan.configuredSeconds : 0,
        );
        _liveRebufferRecoveryInitialized = true;
      } else {
        _liveRebufferRecovery = _liveRebufferRecovery.reconfigure(
          _isNormalLive ? plan.configuredSeconds : 0,
        );
      }
      _isResumePreBuffering = false;
      _initialPlaybackStarted = false;
      _preBufferingEnforcedPause = false;
      _osdBufferToppingUp = false;
      _rebufferRecoveryToppingUp = false;
      _rebufferRecoveryActiveTargetSeconds = 0;
      _sustainedRebufferRecordedForCurrentStall = false;
      _lastStableRecoveryCheckAt = null;
      _startTimeoutDeferCount = 0;
      _lastStartTimeoutServedBytes = 0;
      _demuxerFwBytes = 0;
      _positionAtFirstFrame = null;
      _lastObservedServedBytes = 0;
      _lastLiveTransferTickAt = null;
      _liveTransferAccumulatedSeconds = 0.0;
      _bufferingPercentage = 0.0;
      _bufferedAheadSeconds = 0.0;
      _bufferEndPosition = Duration.zero;
      _initialBufferPosition = null;
      _liveCacheStartSec = null;
      _liveCacheEndSec = null;
      _liveCacheLiveEdgeSec = null;
      _liveTimePosSec = null;
      _liveStreamEpoch = null;
      _liveMaxAdvancingCacheEndSec = null;
      _livePendingSeekBaseSec = null;
      _livePendingSeekDeltaSec = 0.0;
      _liveSeekDebounceTimer?.cancel();
      _liveCommittedSeekSec = null;
      _liveCommittedSeekHoldTimer?.cancel();
      Directory? sessionCacheDir;
      if (plan.useDiskCache && cacheDir != null) {
        final seq = ++_mpvCacheSessionSeq;
        sessionCacheDir = Directory(
          '${cacheDir.path}/s_${DateTime.now().microsecondsSinceEpoch}_$seq',
        );
        try {
          await sessionCacheDir.create(recursive: true);
        } catch (_) {
          sessionCacheDir = cacheDir;
        }
      }
      if (!mounted || _conflictHandled || _switchingChannel || _exitingPlayback) {
        if (sessionCacheDir != null &&
            sessionCacheDir.parent.path.endsWith('mpv_cache')) {
          try {
            if (await sessionCacheDir.exists()) {
              await sessionCacheDir.delete(recursive: true);
            }
          } catch (_) {}
        }
        return;
      }
      _usedDiskCacheDir = sessionCacheDir;
      _watchdog?.cancel();
      _watchdog = Timer(
        Duration(seconds: plan.startTimeoutSeconds),
        _onStartTimeout,
      );

      final platform = _player.platform;
      _decodeStatusLogged = false;
      if (platform is NativePlayer) {
        _diag(
          DiagCategory.playback,
          'player: awaiting mpv init (sdk=$_androidSdkInt, '
          'legacySync=$_useLegacySyncMpvInit, hwdec=${_hwdecMode.name})',
        );
        final initWatch = Stopwatch()..start();
        await platform.setProperty(
          'network-timeout',
          '${plan.networkTimeoutSeconds}',
        );
        _diag(
          DiagCategory.playback,
          'player: mpv init ready in ${initWatch.elapsedMilliseconds} ms',
        );
        _logPlaybackTrace(
          'mpv init ready in ${initWatch.elapsedMilliseconds}ms',
        );
        if (_useLegacySyncMpvInit) {
          try {
            final handle = await _player.handle;
            final kicked = kickMpvEventLoop(handle);
            _diag(
              DiagCategory.playback,
              'player: legacy pre-open wakeup kick=$kicked',
            );
          } catch (e) {
            _diag(
              DiagCategory.playback,
              'player: legacy pre-open wakeup kick failed: $e',
            );
          }
        }
        if (_hwdecMode == VideoHwdecMode.software) {
          await platform.setProperty('hwdec', 'no');
          _diag(DiagCategory.playback, 'player: hwdec=no (software)');
        } else {
          if (Platform.isIOS) {
            await platform.setProperty('hwdec', 'auto-copy');
            _diag(DiagCategory.playback, 'player: hwdec=auto-copy (iOS PiP)');
          }
          if (_hwdecMode == VideoHwdecMode.mpeg2Software) {
            await platform.setProperty('hwdec-codecs', mpeg2SoftwareHwdecCodecs);
            _diag(
              DiagCategory.playback,
              'player: hwdec-codecs=$mpeg2SoftwareHwdecCodecs',
            );
          }
        }
        final deinterlaceValue = deinterlacePropertyFor(_deinterlaceMode);
        await platform.setProperty('deinterlace', deinterlaceValue);
        _diag(DiagCategory.playback, 'player: deinterlace=$deinterlaceValue');
        final audioOptions = android9LiveAudioOptions(
          isAndroid: Platform.isAndroid,
          live: widget.live,
          tvVariant: _initialUiMode.isTv,
          androidSdkInt: _androidSdkInt,
        );
        for (final option in audioOptions.entries) {
          await platform.setProperty(option.key, option.value);
        }
        if (audioOptions.isNotEmpty) {
          _diag(
            DiagCategory.playback,
            'player: android 9 live audio options applied: $audioOptions',
          );
        }
        await platform.setProperty('sid', _subtitlesOn ? 'auto' : 'no');
        await platform.setProperty('sub-ass', 'yes');
        await platform.setProperty('sub-visibility', 'no');
        await platform.setProperty('sub-fix-timing', 'no');
        await platform.setProperty('sub-clear-on-seek', 'yes');
        if (widget.live) {
          final probeSize = liveDemuxerProbeSizeBytes(
            useMobile: widget.liveUseMobile,
          );
          await platform.setProperty(
            'demuxer-lavf-analyzeduration',
            '$liveDemuxerAnalyzeDurationSeconds',
          );
          await platform.setProperty('demuxer-lavf-probesize', '$probeSize');
        } else {
          final probeSize = recordedDemuxerProbeSizeBytes(
            useMobile: widget.currentUseMobile,
          );
          await platform.setProperty(
            'demuxer-lavf-analyzeduration',
            '$liveDemuxerAnalyzeDurationSeconds',
          );
          await platform.setProperty('demuxer-lavf-probesize', '$probeSize');
        }
        await platform.setProperty('cache', plan.useCache ? 'yes' : 'no');
        if (plan.useCache) {
          await platform.setProperty(
            'demuxer-max-bytes',
            '${plan.demuxerMaxBytes}',
          );
          await platform.setProperty(
            'demuxer-max-back-bytes',
            '${plan.demuxerMaxBackBytes}',
          );
          await platform.setProperty(
            'demuxer-readahead-secs',
            '${plan.readaheadSeconds}',
          );
          await platform.setProperty(
            'cache-pause',
            plan.cachePause ? 'yes' : 'no',
          );
          await platform.setProperty(
            'cache-pause-initial',
            plan.cachePauseInitial ? 'yes' : 'no',
          );
          if (plan.cachePauseWaitSeconds > 0) {
            await platform.setProperty(
              'cache-pause-wait',
              '${plan.cachePauseWaitSeconds}',
            );
          }
          if (widget.live) {
            await platform.setProperty('force-seekable', 'yes');
            await platform.setProperty('demuxer-seekable-cache', 'yes');
          }
          final cachePath = _usedDiskCacheDir?.path ?? plan.cacheDirPath;
          if (plan.useDiskCache && cachePath != null) {
            await platform.setProperty('demuxer-cache-dir', cachePath);
            await platform.setProperty('cache-on-disk', 'yes');
          } else {
            await platform.setProperty('cache-on-disk', 'no');
          }
        }
        _diag(
          DiagCategory.playback,
          'player: mpv buffer plan: target=${plan.configuredSeconds}s '
          'cache=${plan.useCache} disk=${plan.useDiskCache} '
          'seekableCache=${widget.live} '
          'maxBytes=${plan.demuxerMaxBytes} back=${plan.demuxerMaxBackBytes} '
          'wait=${plan.cachePauseWaitSeconds}s netTimeout=${plan.networkTimeoutSeconds}s',
        );
      }
      if (mounted) {
        setState(() {});
        if (_shouldPollLiveBuffering) {
          _startPreBufferPoller();
        }
      }
      final rawStart =
          (!widget.live &&
              widget.initialStart != null &&
              widget.initialStart! > Duration.zero)
          ? widget.initialStart
          : null;
      var openMediaStart = rawStart;
      if (rawStart != null && widget.session is TimeSeekableSession) {
        _timeSeekBaseOffset = rawStart;
        await (widget.session as TimeSeekableSession).seekToTime(rawStart);
        openMediaStart = null;
      }
      if (rawStart != null) {
        _diag(
          DiagCategory.playback,
          'player: opening at the resume position ${rawStart.inSeconds}s '
          '(plan 86)',
        );
      }
      await _applyPlayerVolume();
      if (!mounted || _conflictHandled || _switchingChannel || _exitingPlayback) {
        return;
      }
      await _player.open(
        Media(widget.session.mediaUri.toString(), start: openMediaStart),
      );
      await _applyPlayerVolume();
      _diag(DiagCategory.playback, 'player: open completed');
      _logPlaybackTrace(
        'player.open completed at ${_openStartedAt?.elapsedMilliseconds ?? 0}ms',
      );
      await _applySubtitleSelection();
      if (_subtitlesOn && mounted) {
        _startSubtitleSyncTimer();
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: open failed: $e');
      _logPlaybackTrace('player.open caught: $e');
      if (!playerErrorIsFatal('$e', live: widget.live)) {
        // Same seek complaint as the error-stream path, thrown
        // through open() instead (plan 43): not a failed start.
        _diag(
          DiagCategory.playback,
          'player: ignoring the seek complaint for live viewing',
        );
        return;
      }
      _watchdog?.cancel();
      _setStartError('$e');
    }
  }

  /// The position leaving this screen reports to the unit,
  /// or null when nothing is to be reported (plan 102; the
  /// terms are player_resume_policy's). Decided from this
  /// state's own fields — deliberately nothing through ref:
  /// dispose runs while the widget is deactivating, where
  /// Riverpod 3 forbids ref (plan 104).
  Duration? _resumePositionToReport() {
    if (_suppressResumeReportOnDispose || widget.onResumePosition == null) {
      return null;
    }
    return resumePositionToReport(
      started: _playing,
      completed: _completed,
      position: _effectiveRecordedPosition,
    );
  }

  /// Sends the resume report (plan 102) as the last teardown
  /// step: the player's stop is already under way, and
  /// nothing about leaving waits on the report landing. The
  /// sink invocation sits inside the try because the sink
  /// resolves the unit's services through the caller's ref
  /// before its future exists — a synchronous throw there is
  /// a failed report, not a failed teardown (plan 104).
  void _reportResumePosition(Duration position) {
    final sink = widget.onResumePosition;
    if (sink == null) return;
    _diag(
      DiagCategory.playback,
      'player: reporting the resume position '
      '${position.inSeconds}s to the unit (plan 102)',
    );
    try {
      unawaited(
        sink(position).then(
          (_) {},
          onError: (Object e) {
            _diag(
              DiagCategory.playback,
              'player: resume position report failed: $e',
            );
          },
        ),
      );
    } catch (e) {
      _diag(DiagCategory.playback, 'player: resume position report failed: $e');
    }
  }

  /// Stops the player and then disposes it (plan 104): the
  /// explicit stop silences mpv first, and the dispose runs
  /// even when the stop fails — media_kit's own dispose also
  /// stops internally, but leaving must not depend on a
  /// single call landing.
  Future<void> _deleteUsedDiskCacheDir() async {
    final cacheDir = _usedDiskCacheDir;
    _usedDiskCacheDir = null;
    if (cacheDir == null) return;
    try {
      if (await cacheDir.exists()) {
        if (cacheDir.parent.path.endsWith('mpv_cache')) {
          await cacheDir.delete(recursive: true);
        } else {
          await for (final entry in cacheDir.list()) {
            await entry.delete(recursive: true);
          }
        }
      }
    } catch (_) {}
  }

  void _cancelAuxTimersForTeardown() {
    _superimposeSyncTimer?.cancel();
    _proxyReconnectTimer?.cancel();
    _recordingStatusTimer?.cancel();
    _cornerNoticeTimer?.cancel();
    _customCornerNoticeTimer?.cancel();
    _channelPreviewTimer?.cancel();
    _osdTimer?.cancel();
    _osdClockTimer?.cancel();
    _osdClockTimer = null;
    _touchPortraitOverlayTimer?.cancel();
    _orientationResetTimer?.cancel();
    _desktopEdgeHideTimer?.cancel();
    _hudTimer?.cancel();
    _seekHudTimer?.cancel();
    _seekDebounceTimer?.cancel();
    _committedSeekHoldTimer?.cancel();
    _liveSeekDebounceTimer?.cancel();
    _liveCommittedSeekHoldTimer?.cancel();
    _livePendingSeekBaseSec = null;
    _livePendingSeekDeltaSec = 0.0;
    _liveCommittedSeekSec = null;
  }

  void _stopOrphanedReplacementPlayer(Widget? candidate) {
    if (candidate is PlayerScreen) {
      unawaited(candidate.session.stop().catchError((_) {}));
    }
  }

  Future<void> _exitPlaybackCleanly() async {
    if (_exitingPlayback || !mounted) return;
    _exitingPlayback = true;
    _exitConfirmOpen = false;
    _backgroundIdleReleaseTimer?.cancel();
    _backgroundIdleReleaseTimer = null;
    unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
    unawaited(_bgNotifier.endBackgroundGraceTask());
    await _cancelActiveLiveDiagnosis();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel().catchError((_) {}));
    }
    _subscriptions.clear();
    unawaited(_player.stop().catchError((_) {}));
    await _stopSession().timeout(
      const Duration(milliseconds: 1500),
      onTimeout: () {},
    );
    if (!mounted) return;
    if (widget.isChasePlayback && widget.onFinalizeChaseRecording != null) {
      await widget.onFinalizeChaseRecording!(context);
      if (!mounted) return;
    }
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
  }

  Future<void> _stopAndDisposePlayer() async {
    if (Platform.isIOS && (_inPipMode || _iosVideoOutputDetached)) {
      try {
        await _pipController.exitPip();
      } catch (e) {
        _diag(DiagCategory.playback, 'player: iOS PiP exit on leaving failed: $e');
      }
      _iosVideoOutputDetached = false;
      _pendingIosVideoOutputReattach = false;
    }
    try {
      await _player.stop();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: stop on leaving failed: $e');
    }
    try {
      await _player.dispose();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: dispose on leaving failed: $e');
    }
    await _deleteUsedDiskCacheDir();
  }

  Future<void>? _sessionStopFuture;

  /// Stops the playback session (plan 104): closes the
  /// loopback proxy and the DTCP session behind it. Idempotent
  /// across confirm-exit and [dispose] so callers can await it
  /// before leaving without double-stopping. A failure is logged
  /// inside and dropped; the session's stop can never hold up
  /// the rest of the teardown.
  Future<void> _stopSession() {
    return _sessionStopFuture ??= _runStopSession();
  }

  Future<void> _runStopSession() async {
    final sw = Stopwatch()..start();
    try {
      await widget.session.stop();
    } catch (e) {
      _diag(
        DiagCategory.playback,
        'player: session stop on leaving failed: $e',
      );
    } finally {
      sw.stop();
      _logPlaybackTrace('session stopped in ${sw.elapsedMilliseconds}ms');
    }
  }

  @override
  void dispose() {
    _logPlaybackTrace('dispose ${_buildCompactDiagnosticsSummary()}');
    // What leaving reports to the unit is decided first,
    // from plain fields, before anything is torn down
    // (plan 104).
    final resumePosition = _resumePositionToReport();
    // Every step runs unconditionally (plan 104; see
    // player_teardown_policy): a failure in one is logged
    // and dropped, so the rest — above all the player's
    // stop — always run, whichever exit path got here.
    runTeardownSteps(
      [
        (
          name: 'lifecycle observer',
          run: () => WidgetsBinding.instance.removeObserver(this),
        ),
        (
          name: 'live diagnosis',
          run: () {
            _liveDiagnosisSeq++;
            final monitor = _liveAntennaMonitor;
            _liveAntennaMonitor = null;
            if (monitor != null) {
              unawaited(monitor.dispose());
            }
          },
        ),
        (name: 'watchdog', run: () => _watchdog?.cancel()),
        (
          name: 'audio startup recovery',
          run: () {
            _audioStartupTimer?.cancel();
            _audioStartupTimer = null;
            _audioStartup.reset();
          },
        ),
        (name: 'chapter coalescer', run: () => _chapterCoalescer.cancel()),
        (name: 'startup trace timer', run: () => _stopStartupTraceTimer()),
        (
          name: 'proxy reconnect timer',
          run: () => _proxyReconnectTimer?.cancel(),
        ),
        (name: 'stall timer', run: () => _stallTimer?.cancel()),
        (name: 'auto resume timer', run: () => _autoResumeTimer?.cancel()),
        (name: 'resume watchdog', run: () => _resumeWatchdogTimer?.cancel()),
        (name: 'pre-buffer poller', run: () => _preBufferPollTimer?.cancel()),
        (
          name: 'recording status timer',
          run: () => _recordingStatusTimer?.cancel(),
        ),
        (name: 'corner notice timer', run: () => _cornerNoticeTimer?.cancel()),
        (
          name: 'custom corner notice timer',
          run: () => _customCornerNoticeTimer?.cancel(),
        ),
        (
          name: 'channel preview timer',
          run: () => _channelPreviewTimer?.cancel(),
        ),
        (
          name: 'live conflict poller',
          run: () => _liveConflictPollTimer?.cancel(),
        ),
        (
          name: 'live catch-up monitor',
          run: () => _liveCatchUpTimer?.cancel(),
        ),
        (
          name: 'subtitle sync timer',
          run: () => _stopSubtitleSyncTimer(),
        ),
        (
          name: 'superimpose sync timer',
          run: () => _superimposeSyncTimer?.cancel(),
        ),
        (
          name: 'jikkyo session',
          run: () {
            _stopJikkyo(clearOverlay: false);
            _jikkyoOverlayController.dispose();
          },
        ),
        (name: 'osd timer', run: () => _osdTimer?.cancel()),
        (name: 'osd clock timer', run: () => _osdClockTimer?.cancel()),
        (
          name: 'rebuffer instability timer',
          run: () => _rebufferInstabilityTimer?.cancel(),
        ),
        (
          name: 'touch portrait overlay timer',
          run: () => _touchPortraitOverlayTimer?.cancel(),
        ),
        (
          name: 'orientation reset timer',
          run: () => _orientationResetTimer?.cancel(),
        ),
        (
          name: 'desktop edge hide timer',
          run: () => _desktopEdgeHideTimer?.cancel(),
        ),
        (name: 'hud timer', run: () => _hudTimer?.cancel()),
        (name: 'seek hud timer', run: () => _seekHudTimer?.cancel()),
        (name: 'seek debounce timer', run: () => _seekDebounceTimer?.cancel()),
        (
          name: 'seek hold timer',
          run: () => _committedSeekHoldTimer?.cancel(),
        ),
        (
          name: 'live seek debounce timer',
          run: () => _liveSeekDebounceTimer?.cancel(),
        ),
        (
          name: 'live seek hold timer',
          run: () => _liveCommittedSeekHoldTimer?.cancel(),
        ),
        (
          name: 'focus nodes',
          run: () {
            _rootFocusNode.dispose();
            _osdFocusScopeNode.dispose();
            _osdFirstFocusNode.dispose();
            _osdDetailButtonFocusNode.dispose();
            _detailFocusNode.dispose();
            _detailScrollController.dispose();
            _resumeButtonFocusNode.dispose();
            _closeBannerFocusNode.dispose();
            _errorRetryFocusNode.dispose();
            _errorBackFocusNode.dispose();
            _errorDiagnoseFocusNode.dispose();
            _nextPlayNowFocusNode.dispose();
            _nextCancelFocusNode.dispose();
            _chaseSuggestSwitchFocusNode.dispose();
            _chaseSuggestDismissFocusNode.dispose();
            _seekable.dispose();
            _osdFadeController.dispose();
            _miniEpgAnimController.dispose();
          },
        ),
        (
          name: 'system ui restore',
          run: () {
            if (_replacedByNextPlayer) return;
            PlayerSessionFullscreenHandoff.reset();
            unawaited(
              SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
            );
            if (_initialUiMode.isTouch) {
              unawaited(SystemChrome.setPreferredOrientations(const []));
            }
            if (_initialUiMode.isDesktop && _desktopFullscreen) {
              unawaited(_desktopWindow.setFullscreen(false));
            }
            _lastAutoPipSent = false;
            _backgroundIdleReleaseTimer?.cancel();
            _backgroundIdleReleaseTimer = null;
            _bgNotifier.setOnStopRequested(null);
            unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
            unawaited(_bgNotifier.endBackgroundGraceTask());
            _pipController.setNativeCommandHandler();
            unawaited(_pipController.setAutoPipEnabled(false));
            if (Platform.isIOS) {
              unawaited(_pipController.clearNowPlaying());
            }
            if (_initialUiMode.isDesktop && _inPipMode) {
              unawaited(_pipController.exitPip());
            }
          },
        ),
        (name: 'wakelock', run: () => _wakelockSession.release()),
        (
          name: 'subscriptions',
          run: () {
            final pipSub = _pipSubscription;
            _pipSubscription = null;
            if (pipSub != null) {
              unawaited(pipSub.cancel().catchError((_) {}));
            }
            for (final subscription in _subscriptions) {
              subscription.cancel();
            }
          },
        ),
        (
          name: 'video rect listener',
          run: () => _videoController.rect.removeListener(_onVideoRectChanged),
        ),
        (name: 'player', run: () => unawaited(_stopAndDisposePlayer())),
        (name: 'session', run: () => unawaited(_stopSession())),
        if (resumePosition != null)
          (
            name: 'resume report',
            run: () => _reportResumePosition(resumePosition),
          ),
        (
          name: 'live finish callback',
          run: () {
            if (widget.live && !_replacedByNextPlayer) {
              widget.onLivePlaybackFinished?.call(_activeLiveChannel);
            }
          },
        ),
      ],
      onFailure: (name, error) {
        _diag(
          DiagCategory.playback,
          'player: leaving: the $name step failed: $error',
        );
      },
    );
    super.dispose();
  }

  String _formatClock(Duration d) {
    final total = d.isNegative ? 0 : d.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  void _showHudMessage(IconData icon, String text) {
    _hudTimer?.cancel();
    setState(() {
      _hudIcon = icon;
      _hudText = text;
    });
    _hudTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _hudIcon = null;
          _hudText = null;
        });
      }
    });
  }

  bool get _hasProgramDetail => widget.live
      ? (_activeLiveChannel != null ||
            (widget.programDetailBody?.trim().isNotEmpty ?? false))
      : (widget.programDetailBody?.trim().isNotEmpty ?? false);

  ResolvedProgramDetail _resolveLiveDetailSnapshot(
    LiveChannel ch,
    DateTime now,
  ) {
    final isInitialFresh =
        identical(ch, widget.currentLiveChannel) &&
        (ch.programEnd == null || ch.programEnd!.isAfter(now));
    return resolveLiveProgramDetail(
      channel: ch,
      guideEvents: _guideEventsForChannel(ch),
      now: now,
      fallbackTitle: widget.programDetailTitle ?? widget.title,
      fallbackMeta: isInitialFresh ? widget.programDetailMeta : null,
      fallbackBody: isInitialFresh ? widget.programDetailBody : null,
    );
  }

  void _openDetail() {
    if (!_hasProgramDetail) return;
    _osdTimer?.cancel();
    if (!widget.live) {
      setState(() => _detailOpen = true);
    } else {
      final reqSeq = ++_liveDetailRequestSeq;
      final ch = _activeLiveChannel;
      if (ch == null) {
        setState(() {
          _detailOpen = true;
          _openedLiveDetail = ResolvedProgramDetail(
            title: widget.programDetailTitle ?? widget.title,
            meta: widget.programDetailMeta,
            body: widget.programDetailBody,
          );
          _liveDetailLoading = false;
        });
      } else {
        final playbackNow = _effectiveLivePlaybackClock(_now());
        final guideEvents = _guideEventsForChannel(ch);
        final info = resolveLiveOsdProgramInfo(
          channel: ch,
          guideEvents: guideEvents,
          now: playbackNow,
        );
        final detail = _resolveLiveDetailSnapshot(ch, playbackNow);
        final hasRefresher =
            widget.loadLiveBandGuideEvents != null ||
            widget.loadLiveGuideEvents != null ||
            widget.onRefreshLiveChannels != null;
        final isSnapshotExpired =
            ch.programEnd != null && !ch.programEnd!.isAfter(playbackNow);
        final needsFetch =
            hasRefresher &&
            info.currentEvent == null &&
            (isSnapshotExpired || !detail.hasBody);
        final initialOpened = (needsFetch && isSnapshotExpired)
            ? ResolvedProgramDetail(
                title: detail.title,
                meta: detail.meta,
                body: null,
                programEnd: null,
                identityKey: detail.identityKey,
              )
            : detail;
        setState(() {
          _detailOpen = true;
          _openedLiveDetail = initialOpened;
          _liveDetailLoading = needsFetch;
        });
        if (needsFetch) {
          unawaited(_loadLiveDetailOnDemand(reqSeq));
        }
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_detailOpen) return;
      if (_detailScrollController.hasClients) {
        _detailScrollController.jumpTo(0);
      }
      if (_detailFocusNode.canRequestFocus) {
        _detailFocusNode.requestFocus();
      }
    });
  }

  Future<void> _loadLiveDetailOnDemand(int reqSeq) async {
    try {
      if (widget.loadLiveBandGuideEvents != null ||
          widget.loadLiveGuideEvents != null) {
        await _loadLiveGuideEvents(force: true);
      }
      if (!mounted || !_detailOpen || _liveDetailRequestSeq != reqSeq) return;
      final chAfterGuide = _activeLiveChannel;
      var stillMissingEvent = true;
      if (chAfterGuide != null) {
        final playbackNow = _effectiveLivePlaybackClock(_now());
        final infoAfterGuide = resolveLiveOsdProgramInfo(
          channel: chAfterGuide,
          guideEvents: _guideEventsForChannel(chAfterGuide),
          now: playbackNow,
        );
        stillMissingEvent = infoAfterGuide.currentEvent == null;
      }
      if (stillMissingEvent && widget.onRefreshLiveChannels != null) {
        await _refreshLiveChannelSnapshots(force: true);
      }
    } finally {
      if (mounted && _detailOpen && _liveDetailRequestSeq == reqSeq) {
        final ch = _activeLiveChannel;
        final updated = ch != null
            ? _resolveLiveDetailSnapshot(ch, _effectiveLivePlaybackClock(_now()))
            : _openedLiveDetail;
        setState(() {
          _openedLiveDetail = updated;
          _liveDetailLoading = false;
        });
      }
    }
  }

  void _closeDetail({bool fromBackKey = false}) {
    if (fromBackKey) {
      _suppressBackPopUntil = DateTime.now().add(
        const Duration(milliseconds: 450),
      );
    }
    if (!_detailOpen) return;
    _liveDetailRequestSeq++;
    setState(() {
      _detailOpen = false;
      _openedLiveDetail = null;
      _liveDetailLoading = false;
    });
    if (_osdOpen) {
      _resetOsdTimer();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_osdOpen) return;
        if (_osdDetailButtonFocusNode.canRequestFocus) {
          _osdDetailButtonFocusNode.requestFocus();
        } else if (_osdFirstFocusNode.canRequestFocus) {
          _osdFirstFocusNode.requestFocus();
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _rootFocusNode.canRequestFocus) {
          _rootFocusNode.requestFocus();
        }
      });
    }
  }

  void _scrollDetailBy(double delta) {
    if (!_detailScrollController.hasClients) return;
    final pos = _detailScrollController.position;
    final target = (pos.pixels + delta)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if (target == pos.pixels) return;
    unawaited(
      _detailScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
      ),
    );
  }

  void _sampleThroughputTick() {
    int? currentBytes;
    if (widget.session case final StreamDiagnosticMetrics diagMetrics) {
      if (diagMetrics.cipherBytes > 0) {
        currentBytes = diagMetrics.cipherBytes;
      }
    }
    if (currentBytes == null) {
      if (widget.session case final StreamTransferMetrics transfer) {
        if (transfer.servedBytes > 0) {
          currentBytes = transfer.servedBytes;
        }
      }
    }
    if (currentBytes == null) return;
    final now = _now();
    if (_throughputSamples.isNotEmpty &&
        currentBytes < _throughputSamples.last.bytes) {
      _throughputSamples.clear();
    }
    _throughputSamples.add((at: now, bytes: currentBytes));
    final cutoff = now.subtract(const Duration(seconds: 5));
    while (_throughputSamples.length > 2 &&
        _throughputSamples.first.at.isBefore(cutoff)) {
      _throughputSamples.removeAt(0);
    }
    _recentThroughputMbps = computeSlidingThroughputMbps(_throughputSamples);
  }

  bool _syncDisplayedBufferBadge({bool force = false}) {
    final actualSec = math
        .max(_bufferedAheadSeconds, _bufferDeltaSeconds)
        .floor();
    final now = _now();
    if (!force &&
        !shouldRefreshOsdBufferBadge(
          lastUpdatedAt: _lastBufferBadgeUpdatedAt,
          now: now,
          displayedSeconds: _displayedBufferAheadSeconds,
          actualSeconds: actualSec,
        )) {
      return false;
    }
    _displayedBufferAheadSeconds = actualSec;
    _lastBufferBadgeUpdatedAt = now;
    return true;
  }

  Future<void> _applyPlayerVolume() async {
    final muted = mounted ? ref.read(playerMutedProvider) : false;
    final volume = mounted ? ref.read(playerVolumeProvider) : 100.0;
    try {
      await _player.setVolume(muted ? 0.0 : volume.clamp(0.0, 100.0).toDouble());
    } catch (_) {
      // Ignore if player is already disposing.
    }
  }

  void _setPlayerVolume(double value) {
    final clamped = value.clamp(0.0, 100.0).toDouble();
    unawaited(ref.read(playerVolumeProvider.notifier).set(clamped));
    if (clamped > 0 && ref.read(playerMutedProvider)) {
      unawaited(ref.read(playerMutedProvider.notifier).set(false));
    }
    unawaited(_applyPlayerVolume());
    _resetOsdTimer();
  }

  void _togglePlayerMute() {
    final nextMuted = !ref.read(playerMutedProvider);
    unawaited(ref.read(playerMutedProvider.notifier).set(nextMuted));
    unawaited(_applyPlayerVolume());
    _showHudMessage(
      nextMuted ? Icons.volume_off : Icons.volume_up,
      nextMuted ? 'ミュート' : 'ミュート解除',
    );
    _resetOsdTimer();
  }

  void _adjustPlayerVolume(double delta) {
    final current = ref.read(playerVolumeProvider);
    final next = (current + delta).clamp(0.0, 100.0).toDouble();
    unawaited(ref.read(playerVolumeProvider.notifier).set(next));
    if (next > 0 && ref.read(playerMutedProvider)) {
      unawaited(ref.read(playerMutedProvider.notifier).set(false));
    }
    unawaited(_applyPlayerVolume());
    _showHudMessage(
      next <= 0 ? Icons.volume_off : Icons.volume_up,
      '音量 ${next.round()}%',
    );
    _resetOsdTimer();
  }

  void _onDesktopEdgeHoverEnter(ChannelSwitchDirection dir) {
    _desktopEdgeHideTimer?.cancel();
    if (_hoveredChannelEdge != dir) {
      setState(() => _hoveredChannelEdge = dir);
    }
  }

  void _onDesktopEdgeHoverExit() {
    _desktopEdgeHideTimer?.cancel();
    _desktopEdgeHideTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted && _hoveredChannelEdge != null) {
        setState(() => _hoveredChannelEdge = null);
      }
    });
  }

  Future<void> _toggleDesktopFullscreen() async {
    final next = await _desktopWindow.toggleFullscreen();
    PlayerSessionFullscreenHandoff.desktopFullscreen = next;
    if (!mounted) return;
    setState(() => _desktopFullscreen = next);
    _resetOsdTimer();
  }

  Future<void> _setDesktopFullscreen(bool target) async {
    final next = await _desktopWindow.setFullscreen(target);
    PlayerSessionFullscreenHandoff.desktopFullscreen = next;
    if (!mounted) return;
    setState(() => _desktopFullscreen = next);
  }

  Future<void> _initPip() async {
    final supported = await _pipController.isSupported();
    if (!mounted) return;
    setState(() => _pipSupported = supported);
    if (!supported) return;
    if (Platform.isIOS || Platform.isAndroid) {
      _pipController.setNativeCommandHandler(
        onSetPlaying: (playing) {
          if (!mounted) return;
          if (playing != _playingNow) {
            _togglePlayPauseWithHud();
          }
        },
        onSkipByInterval: (deltaSeconds) {
          if (!mounted || deltaSeconds == 0) return;
          if (widget.live) {
            _queueLiveRelativeSeek(deltaSeconds.toDouble());
          } else {
            _queueRelativeSeek(Duration(seconds: deltaSeconds));
          }
        },
        onClosedInBackground: () async {
          if (!mounted) return;
          await _releaseSessionForBackgroundIdle(fromPipClose: true);
        },
      );
    }
    _syncAutoPipState();
    _pipSubscription = _pipController.onPipModeChanged.listen((inPip) {
      if (!mounted) return;
      if (_uiMode.isDesktop) {
        PlayerSessionFullscreenHandoff.desktopPip = inPip;
      }
      if (Platform.isIOS) {
        if (!inPip && _iosVideoOutputDetached) {
          final lifecycle = WidgetsBinding.instance.lifecycleState;
          if (lifecycle == null || lifecycle == AppLifecycleState.resumed) {
            unawaited(_reattachIosVideoOutput());
          } else {
            _pendingIosVideoOutputReattach = true;
          }
        }
        _syncIosNowPlaying(force: true);
      }
      setState(() {
        _inPipMode = inPip;
        if (inPip) {
          _desktopPipHover = false;
          _osdOpen = false;
          _osdFadeController.value = 0.0;
          _detailOpen = false;
          _channelPreviewDirection = null;
          _touchPortraitOverlayOpen = false;
        }
      });
    });
  }

  void _syncAutoPipState() {
    if (Platform.isIOS) return;
    final autoPipEnabled = ref.read(autoPipOnBackgroundProvider);
    final wantAutoPip =
        _pipSupported &&
        autoPipEnabled &&
        _playingNow &&
        !_userPaused &&
        !_interrupted &&
        _error == null &&
        !_switchingChannel &&
        !_inPipMode &&
        !_iosPipStarting &&
        !_iosVideoOutputDetached;
    if (wantAutoPip != _lastAutoPipSent) {
      _lastAutoPipSent = wantAutoPip;
      unawaited(_pipController.setAutoPipEnabled(wantAutoPip));
    }
  }

  String _currentSessionNotificationSummary() {
    if (widget.live) {
      final ch = _activeLiveChannel;
      if (ch != null) {
        final info = resolveLiveOsdProgramInfo(
          channel: ch,
          guideEvents: _guideEventsForChannel(ch),
          now: _effectiveLivePlaybackClock(_now()),
        );
        final chLabel = ch.channelName?.isNotEmpty == true
            ? ch.channelName!
            : widget.title;
        final prog = info.currentTitle.isNotEmpty
            ? info.currentTitle
            : ch.programTitle;
        return prog.isNotEmpty ? '$chLabel：$prog' : chLabel;
      }
    }
    return widget.programDetailTitle ?? widget.title;
  }

  void _enterBackgroundPausedState() {
    if (!mounted ||
        _pausedByBackground ||
        _releasedByBackgroundIdle ||
        _inPipMode ||
        _iosPipStarting ||
        _interrupted ||
        _error != null ||
        _switchingChannel ||
        _conflictHandled ||
        _sessionPermanentlyStopped ||
        _exitingPlayback) {
      return;
    }
    if (_playingNow) {
      _rebufferInstabilityTimer?.cancel();
      _rebufferInstabilityTimer = null;
      _bufferingSincePlaying = false;
      _stallTimer?.cancel();
      unawaited(_player.pause());
      if (widget.live) {
        _markLivePaused(notify: false);
      }
    }
    _pausedByBackground = true;
    final pausedAt = _now();
    _backgroundPausedAt = pausedAt;
    final releaseMinutes = ref.read(backgroundIdleReleaseMinutesProvider);
    final label = _currentSessionNotificationSummary();
    final baseTitle = widget.live
        ? 'TV 視聴を一時停止中（nasne 接続維持）'
        : '録画再生を一時停止中（nasne 接続維持）';
    final payload = buildBackgroundCountdownNotificationPayload(
      baseTitle: baseTitle,
      summary: label,
      pausedAt: pausedAt,
      releaseMinutes: releaseMinutes,
    );
    unawaited(_bgNotifier.beginBackgroundGraceTask());
    unawaited(
      _bgNotifier.showBackgroundSessionNotification(
        title: baseTitle,
        body: payload.initialBody,
        releaseMinutes: releaseMinutes,
        countdownUpdates: payload.countdownUpdates,
        releasedTitle: payload.releasedTitle,
        releasedBody: payload.releasedBody,
      ),
    );
    _backgroundIdleReleaseTimer?.cancel();
    if (releaseMinutes > 0) {
      _backgroundIdleReleaseTimer = Timer(
        Duration(minutes: releaseMinutes),
        () => unawaited(_releaseSessionForBackgroundIdle()),
      );
    }
  }

  Future<void> _releaseSessionForBackgroundIdle({
    bool fromNotificationAction = false,
    bool fromPipClose = false,
  }) async {
    _backgroundIdleReleaseTimer?.cancel();
    _backgroundIdleReleaseTimer = null;
    if (!mounted ||
        _releasedByBackgroundIdle ||
        _conflictHandled ||
        _switchingChannel ||
        _exitingPlayback ||
        (!fromPipClose && _inPipMode)) {
      return;
    }
    _releasedByBackgroundIdle = true;
    _pausedByBackground = false;
    _backgroundPausedAt = null;
    _autoResumeDisabled = true;
    _autoResumeCountdown = 0;
    _autoResumeTimer?.cancel();
    _autoResumeTimer = null;
    _stallTimer?.cancel();
    _rebufferInstabilityTimer?.cancel();
    await _suspendUpstreamOnStartError();
    if (Platform.isIOS) {
      unawaited(_pipController.clearNowPlaying());
    }
    if (fromNotificationAction || fromPipClose) {
      unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
    }
    unawaited(_bgNotifier.endBackgroundGraceTask());
    final releaseMinutes = ref.read(backgroundIdleReleaseMinutesProvider);
    final detail = fromPipClose
        ? 'ピクチャ イン ピクチャを閉じたため、nasne との接続を解放しました。'
        : (fromNotificationAction
              ? '通知から視聴を終了し、nasne との接続を解放しました。'
              : 'バックグラウンド一時停止が $releaseMinutes 分を超えたため、nasne との接続を自動解放しました。');
    if (mounted) {
      setState(() {
        _interrupted = true;
        _playingNow = false;
        _buffering = false;
        _interruptDetail = detail;
      });
      _syncAutoPipState();
    }
  }

  Future<void> _recoverIosVideoOutputAfterPipFailure() async {
    final contextBusy = await _pipController.wasLastStartContextBusy();
    if (contextBusy) {
      // The previous GL TextureHW still owns mpv_render_context; never
      // call VideoOutputManager.Create again or MPVHelpers.checkError
      // will terminate the app. Resume vid on the existing output.
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('vid', 'auto');
      }
      if (mounted) {
        setState(() => _iosVideoOutputDetached = false);
      } else {
        _iosVideoOutputDetached = false;
      }
      return;
    }
    await _reattachIosVideoOutput();
  }

  Future<bool> _runIosPipStart({
    required Future<bool> Function(int handle, String pipHwdec) startAction,
    required bool waitForEndOfFrame,
    required Duration preDisposeDelay,
    required Duration postDisposeDelay,
    required bool silentOnFailure,
    required String logPrefix,
  }) async {
    if (!_pipSupported || !mounted || _iosPipStarting) return false;
    _iosPipStarting = true;
    try {
      final handle = await _player.handle;
      final platform = _player.platform;
      final pipHwdec = _hwdecMode == VideoHwdecMode.software
          ? 'no'
          : 'auto-copy';
      // Stop video decoding into TextureHW first (while keeping audio alive)
      // so its Worker queue drains cleanly before VideoOutputManager.Dispose.
      if (platform is NativePlayer) {
        await platform.setProperty('vid', 'no');
      }
      setState(() => _iosVideoOutputDetached = true);
      if (waitForEndOfFrame) {
        await WidgetsBinding.instance.endOfFrame;
      }
      await Future<void>.delayed(preDisposeDelay);
      if (!mounted) return false;
      await _mediaKitVideoChannel.invokeMethod<void>(
        'VideoOutputManager.Dispose',
        {'handle': handle.toString()},
      );
      await Future<void>.delayed(postDisposeDelay);
      if (!mounted) return false;
      final entered = await startAction(handle, pipHwdec);
      if (!mounted) return false;
      if (!entered) {
        await _recoverIosVideoOutputAfterPipFailure();
        if (!mounted) return false;
        if (!silentOnFailure) {
          _showHudMessage(
            Icons.picture_in_picture_alt,
            'ピクチャ イン ピクチャを開始できませんでした',
          );
        }
        return false;
      }
      setState(() => _inPipMode = true);
      return true;
    } catch (e) {
      _diag(DiagCategory.playback, '$logPrefix: $e');
      await _recoverIosVideoOutputAfterPipFailure();
      if (mounted && !silentOnFailure) {
        _showHudMessage(
          Icons.picture_in_picture_alt,
          'ピクチャ イン ピクチャを開始できませんでした',
        );
      }
      return false;
    } finally {
      _iosPipStarting = false;
    }
  }

  void _syncIosNowPlaying({bool force = false}) {
    if (!Platform.isIOS || !mounted || _conflictHandled) return;
    final ch = widget.live ? _activeLiveChannel : null;
    final resolvedLiveInfo = (widget.live && ch != null)
        ? resolveLiveOsdProgramInfo(
            channel: ch,
            guideEvents: _guideEventsForChannel(ch),
            now: _effectiveLivePlaybackClock(_now()),
          )
        : null;
    final resolvedTitle = widget.live
        ? (resolvedLiveInfo?.currentTitle.isNotEmpty == true
              ? resolvedLiveInfo!.currentTitle
              : (ch?.programTitle ?? widget.title))
        : (widget.programDetailTitle ?? widget.title);
    final resolvedSubtitle = widget.live
        ? (ch?.channelName ?? widget.title)
        : (widget.programDetailMeta ?? '');
    final key =
        '$resolvedTitle|$resolvedSubtitle|${_playingNow ? 1 : 0}|${widget.live ? 1 : 0}';
    final now = DateTime.now();
    if (!force &&
        key == _lastIosNowPlayingKey &&
        _lastIosNowPlayingAt != null &&
        now.difference(_lastIosNowPlayingAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastIosNowPlayingKey = key;
    _lastIosNowPlayingAt = now;
    unawaited(
      _pipController.updateNowPlaying(
        title: resolvedTitle,
        subtitle: resolvedSubtitle,
        isPlaying: _playingNow,
        isLive: widget.live,
        duration: widget.live ? null : _effectiveDuration,
        position: widget.live ? null : _effectiveRecordedPosition,
      ),
    );
  }

  Future<void> _reattachIosVideoOutput() async {
    if (!Platform.isIOS ||
        !_iosVideoOutputDetached ||
        _iosReattaching ||
        !mounted) {
      return;
    }
    _iosReattaching = true;
    _pendingIosVideoOutputReattach = false;
    void Function()? detachListener;
    try {
      // Allow UIKit PiP restore animation and application active transition to
      // finish before initializing the new OpenGL ES TextureHW context.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted || !_iosVideoOutputDetached || _inPipMode) return;

      final handle = await _player.handle;
      final oldTextureId = _videoController.id.value;
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('vid', 'no');
        await platform.setProperty('vo', 'libmpv');
        if (_hwdecMode == VideoHwdecMode.software) {
          await platform.setProperty('hwdec', 'no');
        } else if (_hwdecMode == VideoHwdecMode.mpeg2Software) {
          await platform.setProperty('hwdec', 'auto-copy');
          await platform.setProperty(
            'hwdec-codecs',
            mpeg2SoftwareHwdecCodecs,
          );
        } else {
          await platform.setProperty('hwdec', 'auto-copy');
        }
        await platform.setProperty(
          'deinterlace',
          deinterlacePropertyFor(_deinterlaceMode),
        );
      }

      final idCompleter = Completer<void>();
      void onIdChanged() {
        final nextId = _videoController.id.value;
        if (!idCompleter.isCompleted &&
            nextId != null &&
            nextId != oldTextureId) {
          idCompleter.complete();
        }
      }

      _videoController.id.addListener(onIdChanged);
      detachListener = () => _videoController.id.removeListener(onIdChanged);

      await _mediaKitVideoChannel.invokeMethod<void>(
        'VideoOutputManager.Create',
        {
          'handle': handle.toString(),
          'configuration': {
            'width': 'null',
            'height': 'null',
            'enableHardwareAcceleration':
                _hwdecMode != VideoHwdecMode.software,
          },
        },
      );
      await idCompleter.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      detachListener();
      detachListener = null;

      if (!mounted) return;
      if (platform is NativePlayer) {
        await platform.setProperty('vid', 'auto');
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;
      final rect = _videoController.rect.value;
      final pw = _player.state.width;
      final ph = _player.state.height;
      if ((rect == null || rect.width <= 1 || rect.height <= 1) &&
          pw != null &&
          ph != null &&
          pw > 0 &&
          ph > 0) {
        await _mediaKitVideoChannel.invokeMethod<void>(
          'VideoOutputManager.SetSize',
          {
            'handle': handle.toString(),
            'width': pw.toString(),
            'height': ph.toString(),
          },
        );
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: iOS VideoOutput reattach failed: $e');
    } finally {
      detachListener?.call();
      _iosReattaching = false;
    }
    if (mounted) {
      setState(() {
        _iosVideoOutputDetached = false;
      });
    } else {
      _iosVideoOutputDetached = false;
    }
  }

  Future<void> _togglePip({bool silentOnFailure = false}) async {
    if (!_pipSupported || !mounted || _iosPipStarting) return;
    if (_inPipMode) {
      final exited = await _pipController.exitPip();
      if (!mounted) return;
      if (exited && _uiMode.isDesktop) {
        PlayerSessionFullscreenHandoff.desktopPip = false;
        setState(() => _inPipMode = false);
      }
      return;
    }
    _closeOsd();
    _dismissChannelPreview();
    _closeDetail();

    if (Platform.isIOS) {
      await _runIosPipStart(
        waitForEndOfFrame: true,
        preDisposeDelay: const Duration(milliseconds: 120),
        postDisposeDelay: const Duration(milliseconds: 80),
        silentOnFailure: silentOnFailure,
        logPrefix: 'player: iOS PiP start failed',
        startAction: (handle, pipHwdec) => _pipController.enterPip(
          aspectWidth: 16,
          aspectHeight: 9,
          mpvHandle: handle,
          isPlaying: _playingNow,
          isLive: widget.live,
          hwdec: pipHwdec,
        ),
      );
      return;
    }

    final entered = await _pipController.enterPip(
      aspectWidth: 16,
      aspectHeight: 9,
    );
    if (!mounted) return;
    if (!entered) {
      if (!silentOnFailure) {
        _showHudMessage(
          Icons.picture_in_picture_alt,
          'ピクチャ イン ピクチャを開始できませんでした',
        );
      }
      return;
    }
    if (_uiMode.isDesktop) {
      PlayerSessionFullscreenHandoff.desktopPip = true;
      setState(() {
        _inPipMode = true;
        _desktopFullscreen = false;
        PlayerSessionFullscreenHandoff.desktopFullscreen = false;
      });
    }
  }

  void _toggleTouchFullscreen(bool currentlyFullscreen) {
    _orientationResetTimer?.cancel();
    final isTablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    if (!currentlyFullscreen) {
      PlayerSessionFullscreenHandoff.touchFullscreenOverride = true;
      if (!isTablet) {
        PlayerSessionFullscreenHandoff.touchLandscapeLocked = true;
      }
      setState(() {
        _touchFullscreenOverride = true;
        _touchPortraitOverlayOpen = false;
      });
      if (!isTablet) {
        // Keep landscape orientation locked while in user-requested fullscreen
        // so devices with portrait orientation lock enabled do not snap back.
        unawaited(
          SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]),
        );
      }
      return;
    }
    PlayerSessionFullscreenHandoff.touchFullscreenOverride = false;
    PlayerSessionFullscreenHandoff.touchLandscapeLocked = false;
    setState(() {
      _touchFullscreenOverride = false;
      _osdOpen = false;
      _osdFadeController.value = 0.0;
    });
    if (!isTablet) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
      _orientationResetTimer = Timer(const Duration(seconds: 2), () {
        if (!mounted || !_uiMode.isTouch) return;
        unawaited(
          SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.portraitUp,
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]),
        );
      });
    }
  }

  void _handleTouchHorizontalSwipe(ChannelSwitchDirection dir) {
    switch (resolveTouchChannelSwipeAction(
      swipeDirection: dir,
      currentPreviewDirection: _channelPreviewDirection,
    )) {
      case TouchChannelSwipeAction.showPreview:
        if (_osdOpen) {
          _closeOsd();
        }
        _showChannelPreview(dir);
        return;
      case TouchChannelSwipeAction.switchChannel:
        final target = _previewTargetFor(dir);
        if (target != null) {
          unawaited(_executeLiveChannelSwitch(target));
        }
        return;
      case TouchChannelSwipeAction.dismissPreview:
        _dismissChannelPreview();
        return;
    }
  }

  void _onDesktopHover() {
    if (!_uiMode.isDesktop ||
        _detailOpen ||
        _miniEpgOpen ||
        _interrupted ||
        _error != null) {
      return;
    }
    if (!_osdOpen) {
      _openOsd(requestFocus: false);
    } else {
      _resetOsdTimer();
    }
  }

  void _resetTouchPortraitOverlayTimer() {
    _touchPortraitOverlayTimer?.cancel();
    _touchPortraitOverlayTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _touchPortraitOverlayOpen) {
        setState(() => _touchPortraitOverlayOpen = false);
      }
    });
  }

  void _toggleTouchPortraitOverlay() {
    setState(() => _touchPortraitOverlayOpen = !_touchPortraitOverlayOpen);
    if (_touchPortraitOverlayOpen) {
      _resetTouchPortraitOverlayTimer();
    } else {
      _touchPortraitOverlayTimer?.cancel();
    }
  }

  void _initSeekPreview() {
    if (widget.live) return;
    final source = widget.seekThumbnailSource;
    if (source == null) return;
    final controller = SeekPreviewController(source, _diag);
    _seekPreviewController = controller;
    unawaited(controller.ensureMap());
  }

  void _followSeekPreview(Duration target) {
    final controller = _seekPreviewController;
    if (controller == null) return;
    final entry = controller.entryFor(target);
    if (entry == null) {
      if (controller.positions == null && !_seekPreviewMapRetried) {
        _seekPreviewMapRetried = true;
        unawaited(
          controller.ensureMap().then((_) {
            if (mounted && _scrubbingPosition != null) {
              _followSeekPreview(_scrubbingPosition!);
            }
          }),
        );
      }
      return;
    }
    if (entry == _seekPreviewEntry) return;
    _seekPreviewEntry = entry;
    final cached = controller.cachedEntry(entry);
    if (cached != null) {
      setState(() => _seekPreviewImage = cached);
      return;
    }
    unawaited(
      controller.entryImage(entry).then((bytes) {
        if (!mounted || bytes == null) return;
        if (_seekPreviewEntry != entry || _scrubbingPosition == null) return;
        setState(() => _seekPreviewImage = bytes);
      }),
    );
  }

  void _clearSeekPreview() {
    _seekPreviewEntry = null;
    _seekPreviewImage = null;
    _seekPreviewMapRetried = false;
  }

  void _onRecordedScrubUpdate(double fraction) {
    final dur = _effectiveDuration;
    if (dur <= Duration.zero) return;
    final target = scrubFractionToDuration(fraction, dur);
    setState(() => _scrubbingPosition = target);
    _followSeekPreview(target);
    _resetOsdTimer();
  }

  void _onRecordedScrubCancel() {
    if (_scrubbingPosition == null && _seekPreviewEntry == null) return;
    setState(() {
      _scrubbingPosition = null;
      _clearSeekPreview();
    });
  }

  Future<void> _performTimeSeek(Duration target) async {
    if (widget.live || widget.session is! TimeSeekableSession) return;
    final dur = _effectiveDuration;
    final clamped = target.isNegative
        ? Duration.zero
        : (dur > Duration.zero && target > dur ? dur : target);
    if (_timeSeeking) return;
    _timeSeeking = true;
    try {
      setState(() {
        _timeSeekBaseOffset = clamped;
        _lastPosition = Duration.zero;
        _buffering = true;
        _bufferedAheadSeconds = 0.0;
        _bufferEndPosition = Duration.zero;
      });
      final timeSeekable = widget.session as TimeSeekableSession;
      await timeSeekable.seekToTime(clamped);
      if (!mounted || _conflictHandled || _switchingChannel) return;
      await _player.open(
        Media(
          widget.session.mediaUri
              .replace(queryParameters: {'t': '${clamped.inMilliseconds}'})
              .toString(),
        ),
      );
      if (!mounted) return;
      await _applyPlayerVolume();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: time seek failed: $e');
    } finally {
      _timeSeeking = false;
    }
  }

  void _onRecordedScrubEnd(double fraction) {
    final dur = _effectiveDuration;
    if (dur <= Duration.zero) {
      if (_scrubbingPosition != null || _seekPreviewEntry != null) {
        setState(() {
          _scrubbingPosition = null;
          _clearSeekPreview();
        });
      }
      return;
    }
    final target = scrubFractionToDuration(fraction, dur);
    _seekBasePosition = null;
    _pendingSeekOffset = Duration.zero;
    _seekDebounceTimer?.cancel();
    _committedSeekTarget = target;
    _committedSeekHoldTimer?.cancel();
    _committedSeekHoldTimer = Timer(const Duration(milliseconds: 700), () {
      _committedSeekTarget = null;
      if (mounted) setState(() {});
    });
    setState(() {
      _scrubbingPosition = null;
      _clearSeekPreview();
    });
    _clearDisplayedSubtitles();
    _resetSubtitleTrackTracking();
    if (widget.session is TimeSeekableSession && !_seekable.value) {
      unawaited(_performTimeSeek(target));
    } else {
      unawaited(_player.seek(target));
    }
    _resetOsdTimer();
  }

  void _onLiveScrubUpdate(double fraction, LiveTimeshiftBarState barState) {
    _resetOsdTimer();
    if (_liveCacheStartSec == null || _liveCacheEndSec == null) return;
    final ch = _activeLiveChannel;
    final now = _now();
    final info = ch != null
        ? resolveLiveOsdProgramInfo(
            channel: ch,
            guideEvents: _guideEventsForChannel(ch),
            now: _effectiveLivePlaybackClock(now),
          )
        : null;
    final targetSec = resolveLiveTimeshiftTargetSeconds(
      fraction: fraction,
      liveEdgeFraction: barState.liveEdgeFraction,
      playableStartFraction: barState.playableStartFraction,
      usesProgramTimeline: barState.usesProgramTimeline,
      programStart: info?.currentStart,
      programEnd: info?.currentEnd,
      now: now,
      cacheStartSeconds: _liveCacheStartSec,
      cacheEndSeconds: _liveCacheLiveEdgeSec ?? _liveCacheEndSec,
    );
    if (targetSec == null) return;
    final current =
        _liveCommittedSeekSec ??
        _liveTimePosSec ??
        _liveCacheLiveEdgeSec ??
        _liveCacheEndSec;
    if (current == null) return;
    setState(() {
      _livePendingSeekBaseSec = current;
      _livePendingSeekDeltaSec = targetSec - current;
    });
  }

  void _onLiveScrubEnd(double fraction, LiveTimeshiftBarState barState) {
    _resetOsdTimer();
    if (fraction >= barState.liveEdgeFraction - 0.005) {
      _livePendingSeekBaseSec = null;
      _livePendingSeekDeltaSec = 0.0;
      _liveSeekDebounceTimer?.cancel();
      if (_liveDelayedByPause) {
        unawaited(_catchUpToLiveEdge());
      }
      return;
    }
    final ch = _activeLiveChannel;
    final now = _now();
    final info = ch != null
        ? resolveLiveOsdProgramInfo(
            channel: ch,
            guideEvents: _guideEventsForChannel(ch),
            now: _effectiveLivePlaybackClock(now),
          )
        : null;
    final targetSec = resolveLiveTimeshiftTargetSeconds(
      fraction: fraction,
      liveEdgeFraction: barState.liveEdgeFraction,
      playableStartFraction: barState.playableStartFraction,
      usesProgramTimeline: barState.usesProgramTimeline,
      programStart: info?.currentStart,
      programEnd: info?.currentEnd,
      now: now,
      cacheStartSeconds: _liveCacheStartSec,
      cacheEndSeconds: _liveCacheLiveEdgeSec ?? _liveCacheEndSec,
    );
    if (targetSec == null) return;
    final current =
        _liveCommittedSeekSec ??
        _liveTimePosSec ??
        _liveCacheLiveEdgeSec ??
        _liveCacheEndSec;
    if (current == null) return;
    _livePendingSeekBaseSec = current;
    _livePendingSeekDeltaSec = 0.0;
    _queueLiveRelativeSeek(targetSec - current);
  }

  void _openOsd({bool requestFocus = true}) {
    _channelPreviewTimer?.cancel();
    _syncDisplayedBufferBadge(force: true);
    setState(() {
      _channelPreviewDirection = null;
      _miniEpgOpen = false;
      _osdOpen = true;
    });
    if (widget.live && _activeLiveChannel != null) {
      final cur = _activeLiveChannel!;
      final now = _now();
      final playbackNow = _effectiveLivePlaybackClock(now);
      final info = resolveLiveOsdProgramInfo(
        channel: cur,
        guideEvents: _guideEventsForChannel(cur),
        now: playbackNow,
      );
      if (info.currentEvent == null) {
        unawaited(_loadLiveGuideEvents());
        if (cur.programEnd == null || !cur.programEnd!.isAfter(now)) {
          unawaited(_refreshLiveChannelSnapshots());
        }
      }
    }
    _osdFadeController.forward();
    _startOsdClockTimer();
    unawaited(_pollMpvBufferProperties());
    _resetOsdTimer();
    if (requestFocus && _uiMode.isTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _osdFirstFocusNode.canRequestFocus) {
          _osdFirstFocusNode.requestFocus();
        }
      });
    }
  }

  void _startOsdClockTimer() {
    _osdClockTimer?.cancel();
    _osdClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final active = _osdOpen || _miniEpgOpen || _isTouchSplitActive;
      if (!mounted || !active) return;
      _syncDisplayedBufferBadge();
      if (shouldPollLiveCacheOnOsdTick(
        live: widget.live,
        osdOpen: active,
        switchingChannel: _switchingChannel,
        conflictHandled: _conflictHandled,
        catchUpMonitorActive: _liveCatchUpTimer != null,
        initialPlaybackStarted: _initialPlaybackStarted,
        buffering: _buffering,
      )) {
        unawaited(_pollMpvBufferProperties());
      }
      if (_osdOpen && widget.live && _activeLiveChannel != null) {
        final cur = _activeLiveChannel!;
        final now = _now();
        final playbackNow = _effectiveLivePlaybackClock(now);
        final info = resolveLiveOsdProgramInfo(
          channel: cur,
          guideEvents: _guideEventsForChannel(cur),
          now: playbackNow,
        );
        if (_detailOpen &&
            _openedLiveDetail != null &&
            shouldCloseLiveDetailOnBoundary(
              now: playbackNow,
              openedProgramEnd: _openedLiveDetail!.programEnd,
              openedIdentityKey: _openedLiveDetail!.identityKey,
              currentInfo: info,
            )) {
          _closeDetail();
          return;
        }
        if (info.currentEvent == null &&
            (cur.programEnd == null || !cur.programEnd!.isAfter(now))) {
          unawaited(_refreshLiveChannelSnapshots());
        }
      }
      setState(() {});
    });
  }

  void _closeOsd({bool fromBackKey = false}) {
    if (fromBackKey) {
      _suppressBackPopUntil = DateTime.now().add(
        const Duration(milliseconds: 450),
      );
    }
    _osdTimer?.cancel();
    if (!_isTouchSplitActive && !_miniEpgOpen) {
      _osdClockTimer?.cancel();
      _osdClockTimer = null;
    }
    if (!_osdOpen && !_detailOpen) return;
    _liveDetailRequestSeq++;
    setState(() {
      _osdOpen = false;
      _detailOpen = false;
      _openedLiveDetail = null;
      _liveDetailLoading = false;
    });
    _osdFadeController.reverse();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_uiMode.isTv &&
          _showChaseSuggestionBanner &&
          !_osdOpen &&
          !_detailOpen &&
          !_interrupted &&
          _error == null &&
          !_switchingChannel &&
          !_conflictHandled &&
          _chaseSuggestSwitchFocusNode.canRequestFocus) {
        _chaseSuggestSwitchFocusNode.requestFocus();
      } else if (_rootFocusNode.canRequestFocus) {
        _rootFocusNode.requestFocus();
      }
    });
  }

  LiveMiniEpgSnapshot get _effectiveMiniEpgSnapshot {
    final multi = _allBandsMiniEpg;
    if (multi != null && multi.entries.isNotEmpty) {
      if (!_loadingAllBandsMiniEpg) return multi;
      return LiveMiniEpgSnapshot(
        entries: multi.entries,
        guideEventsByServiceKey: multi.guideEventsByServiceKey,
        channelNumbers: multi.channelNumbers,
        channelLogos: multi.channelLogos,
        loadingOtherBands: true,
      );
    }
    return LiveMiniEpgSnapshot(
      entries: _liveSwitchChannels,
      guideEventsByServiceKey: _liveBandGuideEvents,
      channelNumbers: _liveChannelNumbers,
      channelLogos: _liveChannelLogos,
      loadingOtherBands: _loadingAllBandsMiniEpg,
    );
  }

  bool get _canOpenMiniEpg =>
      widget.live && _effectiveMiniEpgSnapshot.entries.isNotEmpty;

  void _openMiniEpg() {
    final entries = _effectiveMiniEpgSnapshot.entries;
    if (!widget.live || entries.isEmpty) return;
    _channelPreviewTimer?.cancel();
    final activeKey = _activeLiveChannel != null
        ? liveServiceKey(_activeLiveChannel!)
        : null;
    final matchedIdx = activeKey == null
        ? -1
        : entries.indexWhere((e) => liveServiceKey(e.channel) == activeKey);
    final initialIdx = matchedIdx >= 0
        ? matchedIdx
        : (_currentLiveSwitchIndex >= 0 &&
                  _currentLiveSwitchIndex < entries.length
              ? _currentLiveSwitchIndex
              : 0);
    setState(() {
      _channelPreviewDirection = null;
      _miniEpgFocusedIndex = initialIdx;
      _miniEpgOpen = true;
      _miniEpgAnimController.forward();
      if (!_isTouchSplitActive && _osdOpen) {
        _osdOpen = false;
        _detailOpen = false;
        _osdTimer?.cancel();
        _osdFadeController.reverse();
      }
    });
    _startOsdClockTimer();
    if (widget.loadAllBandsMiniEpg != null && !_loadingAllBandsMiniEpg) {
      unawaited(_refreshAllBandsMiniEpg());
    }
  }

  void _applyAllBandsMiniEpgSnapshot(
    LiveMiniEpgSnapshot loaded, {
    required bool finished,
  }) {
    if (!mounted) return;
    final activeKey = _activeLiveChannel != null
        ? liveServiceKey(_activeLiveChannel!)
        : null;
    final prevEntries = _effectiveMiniEpgSnapshot.entries;
    final focusedKey =
        (_miniEpgFocusedIndex >= 0 &&
            _miniEpgFocusedIndex < prevEntries.length)
        ? liveServiceKey(prevEntries[_miniEpgFocusedIndex].channel)
        : activeKey;
    final nextEntries = loaded.entries;
    var nextIdx = focusedKey == null
        ? -1
        : nextEntries.indexWhere(
            (e) => liveServiceKey(e.channel) == focusedKey,
          );
    if (nextIdx < 0 && nextEntries.isNotEmpty) {
      nextIdx = _miniEpgFocusedIndex.clamp(0, nextEntries.length - 1);
    }
    setState(() {
      _allBandsMiniEpg = loaded;
      if (finished) _loadingAllBandsMiniEpg = false;
      if (nextIdx >= 0) _miniEpgFocusedIndex = nextIdx;
    });
  }

  Future<void> _refreshAllBandsMiniEpg() async {
    final loader = widget.loadAllBandsMiniEpg;
    if (loader == null || _loadingAllBandsMiniEpg) return;
    _loadingAllBandsMiniEpg = true;
    if (mounted) setState(() {});
    try {
      final loaded = await loader(
        onPartial: (partial) =>
            _applyAllBandsMiniEpgSnapshot(partial, finished: false),
      );
      _applyAllBandsMiniEpgSnapshot(loaded, finished: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingAllBandsMiniEpg = false;
          if (_allBandsMiniEpg != null) {
            _allBandsMiniEpg = LiveMiniEpgSnapshot(
              entries: _allBandsMiniEpg!.entries,
              guideEventsByServiceKey: _allBandsMiniEpg!.guideEventsByServiceKey,
              channelNumbers: _allBandsMiniEpg!.channelNumbers,
              channelLogos: _allBandsMiniEpg!.channelLogos,
              loadingOtherBands: false,
            );
          }
        });
      }
    }
  }

  void _closeMiniEpg({bool fromBackKey = false}) {
    if (fromBackKey) {
      _suppressBackPopUntil = DateTime.now().add(
        const Duration(milliseconds: 450),
      );
    }
    if (!_miniEpgOpen) return;
    setState(() => _miniEpgOpen = false);
    _miniEpgAnimController.reverse();
    if (!_osdOpen && !_isTouchSplitActive) {
      _osdClockTimer?.cancel();
      _osdClockTimer = null;
    }
  }

  void _toggleMiniEpg() {
    if (_miniEpgOpen) {
      _closeMiniEpg();
    } else {
      _openMiniEpg();
    }
  }

  void _moveMiniEpgFocus(int delta) {
    final count = _effectiveMiniEpgSnapshot.entries.length;
    if (count <= 0) return;
    setState(() {
      _miniEpgFocusedIndex = (_miniEpgFocusedIndex + delta + count) % count;
    });
  }

  void _selectMiniEpgChannel(LiveChannelSwitchEntry target) {
    final activeKey = _activeLiveChannel != null
        ? liveServiceKey(_activeLiveChannel!)
        : null;
    _closeMiniEpg();
    if (activeKey != null && liveServiceKey(target.channel) == activeKey) {
      return;
    }
    unawaited(_executeLiveChannelSwitch(target));
  }

  void _selectMiniEpgNextProgram(
    LiveChannelSwitchEntry entry,
    EpgEvent? nextEvent,
  ) {
    final handler = widget.onShowMiniEpgNextProgramDetail;
    if (nextEvent == null || handler == null) {
      _showHudMessage(Icons.info_outline, 'この番組の詳細情報はまだありません');
      return;
    }
    handler(context, entry, nextEvent);
  }

  bool get _shouldRenderMiniEpgStrip =>
      _miniEpgOpen ||
      _miniEpgAnimController.status != AnimationStatus.dismissed;

  Widget _buildAnimatedLiveMiniEpgStrip({
    required bool compact,
    bool sizeTransition = false,
  }) {
    Widget child = SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(_miniEpgSlideAnimation),
      child: FadeTransition(
        opacity: _miniEpgSlideAnimation,
        child: _buildLiveMiniEpgStripWidget(compact: compact),
      ),
    );
    if (sizeTransition) {
      child = SizeTransition(
        sizeFactor: _miniEpgSlideAnimation,
        alignment: Alignment.topCenter,
        child: child,
      );
    }
    return IgnorePointer(
      ignoring: !_miniEpgOpen,
      child: ClipRect(child: child),
    );
  }

  Widget _buildLiveMiniEpgStripWidget({bool compact = false}) {
    final snap = _effectiveMiniEpgSnapshot;
    final activeKey = _activeLiveChannel != null
        ? liveServiceKey(_activeLiveChannel!)
        : null;
    return LiveMiniEpgStrip(
      snapshot: snap,
      currentServiceKey: activeKey,
      focusedIndex: _miniEpgFocusedIndex,
      slot: _miniEpgSlot,
      now: _now(),
      isTvMode: _uiMode.isTv,
      compact: compact,
      onSelectSlot: (slot) {
        if (_miniEpgSlot != slot) setState(() => _miniEpgSlot = slot);
      },
      onFocusIndexChanged: (idx) {
        if (_miniEpgFocusedIndex != idx) {
          setState(() => _miniEpgFocusedIndex = idx);
        }
      },
      onSelectChannel: _selectMiniEpgChannel,
      onSelectNextProgram: _selectMiniEpgNextProgram,
      onClose: () => _closeMiniEpg(),
    );
  }

  void _toggleOsd() {
    if (_osdOpen) {
      _closeOsd();
    } else {
      _openOsd();
    }
  }

  void _resetOsdTimer() {
    _osdTimer?.cancel();
    if (_uiMode.isDesktop && _pointerOverControls) return;
    final timeout = _uiMode.isTv
        ? const Duration(seconds: 5)
        : const Duration(milliseconds: 3500);
    _osdTimer = Timer(timeout, () {
      if (mounted &&
          _osdOpen &&
          !_detailOpen &&
          !(_uiMode.isDesktop && _pointerOverControls)) {
        _closeOsd();
      }
    });
  }

  Duration get _effectiveDuration =>
      _duration > Duration.zero ? _duration : (widget.knownDuration ?? Duration.zero);

  Duration? get _seekHudPositionOverride {
    if (_scrubbingPosition != null) return _scrubbingPosition;
    if (_seekBasePosition != null) {
      return skipSeekTarget(
        position: _seekBasePosition!,
        offset: _pendingSeekOffset,
        duration: _effectiveDuration,
      );
    }
    return _committedSeekTarget;
  }

  String _formatSeekDelta(int totalSec) {
    final sign = totalSec >= 0 ? '+' : '-';
    final absSec = totalSec.abs();
    final min = absSec ~/ 60;
    final sec = absSec % 60;
    if (min > 0 && sec > 0) return '$sign$min分$sec秒';
    if (min > 0) return '$sign$min分';
    return '$sign$absSec秒';
  }

  void _showSeekHud(IconData icon, String actionLabel) {
    _seekHudTimer?.cancel();
    unawaited(_pollMpvBufferProperties());
    setState(() {
      _seekHudVisible = true;
      _seekHudIcon = icon;
      _seekHudActionLabel = actionLabel;
    });
    _seekHudTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _seekHudVisible = false;
          _seekHudIcon = null;
          _seekHudActionLabel = null;
        });
      }
    });
  }

  void _setLivePlaybackPaused(bool paused) {
    if (!widget.live) return;
    if (paused) {
      _rebufferInstabilityTimer?.cancel();
      _rebufferInstabilityTimer = null;
      _liveRebufferRecovery.clearStableStreak();
      _lastStableRecoveryCheckAt = null;
      if (_rebufferRecoveryToppingUp) {
        _rebufferRecoveryToppingUp = false;
        _rebufferRecoveryActiveTargetSeconds = 0;
        _preBufferingEnforcedPause = false;
      }
      _userPaused = true;
      _bufferingSincePlaying = false;
      _stallTimer?.cancel();
      unawaited(_player.pause());
      _markLivePaused();
      unawaited(_pollMpvBufferProperties());
      _showSeekHud(Icons.pause, '一時停止');
      return;
    }
    _userPaused = false;
    _pausedByBackground = false;
    _releasedByBackgroundIdle = false;
    _backgroundPausedAt = null;
    _backgroundIdleReleaseTimer?.cancel();
    _backgroundIdleReleaseTimer = null;
    if (_osdBufferToppingUp) {
      _osdBufferToppingUp = false;
      _preBufferingEnforcedPause = false;
    }
    unawaited(_resumeLivePlayback());
  }

  Future<void> _resumeLivePlayback() async {
    if (!mounted || !widget.live || _switchingChannel || _conflictHandled) {
      return;
    }
    _userPaused = false;
    _pausedByBackground = false;
    _releasedByBackgroundIdle = false;
    _backgroundPausedAt = null;
    _backgroundIdleReleaseTimer?.cancel();
    _backgroundIdleReleaseTimer = null;
    if (_liveSeekDebounceTimer?.isActive == true ||
        _livePendingSeekDeltaSec != 0.0) {
      _liveSeekDebounceTimer?.cancel();
      await _commitPendingLiveSeek();
      if (!mounted || _switchingChannel || _conflictHandled) return;
    }
    final effectivePos = _liveCommittedSeekSec ?? _liveTimePosSec;
    final liveEdge = _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
    final atLiveEdge =
        liveEdge != null &&
        effectivePos != null &&
        (liveEdge - effectivePos) <= 1.5;
    await _player.play();
    if (!mounted) return;
    if (_liveDelayedByPause && atLiveEdge) {
      await _finishLiveCatchUp(showHud: true);
    } else if (_liveRewoundByUser) {
      _liveAutoCatchUpEnabled = false;
      _liveCatchUpRate = 1.0;
      await _player.setRate(1.0);
      if (mounted) _showSeekHud(Icons.play_arrow, 'プレイバック再生 (等速)');
    } else if (_liveDelayedByPause) {
      _showSeekHud(Icons.play_arrow, '追いかけ再生');
    } else {
      _showHudMessage(Icons.play_arrow, '再生');
    }
  }

  void _togglePlayPauseWithHud() {
    final willPlay = !_playingNow;
    if (widget.live) {
      _setLivePlaybackPaused(!willPlay);
    } else {
      _userPaused = !willPlay;
      if (!willPlay) {
        _bufferingSincePlaying = false;
        _stallTimer?.cancel();
      } else {
        _pausedByBackground = false;
        _releasedByBackgroundIdle = false;
        _backgroundPausedAt = null;
        _backgroundIdleReleaseTimer?.cancel();
        _backgroundIdleReleaseTimer = null;
      }
      unawaited(_player.playOrPause());
      _showSeekHud(
        willPlay ? Icons.play_arrow : Icons.pause,
        willPlay ? '再生' : '一時停止',
      );
    }
  }

  void _queueLiveRelativeSeek(double deltaSec) {
    if (!widget.live || _switchingChannel || _conflictHandled || _catchingUpLive) {
      return;
    }
    final effectiveLiveEdge = _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
    final base =
        _livePendingSeekBaseSec ??
        _liveCommittedSeekSec ??
        _liveTimePosSec ??
        effectiveLiveEdge ??
        (_lastPosition.inMilliseconds / 1000.0);
    final clamped = clampLivePendingSeekDelta(
      basePosSeconds: base,
      desiredDeltaSeconds: _livePendingSeekDeltaSec + deltaSec,
      cacheStartSeconds: _liveCacheStartSec,
      cacheEndSeconds: effectiveLiveEdge,
    );
    if (!clamped.hasCache) {
      _livePendingSeekBaseSec = null;
      _livePendingSeekDeltaSec = 0.0;
      _liveSeekDebounceTimer?.cancel();
      unawaited(_pollMpvBufferProperties());
      _showSeekHud(Icons.info_outline, '戻れるキャッシュ蓄積中');
      return;
    }
    _liveDelayedByPause = true;
    _startLiveCatchUpMonitor();
    if (deltaSec < 0) {
      _liveRewoundByUser = true;
      _liveAutoCatchUpEnabled = false;
      if (_liveCatchUpRate != 1.0) {
        _liveCatchUpRate = 1.0;
        unawaited(_player.setRate(1.0));
      }
    }
    if (clamped.clampedDelta == 0.0) {
      _livePendingSeekBaseSec = null;
      _livePendingSeekDeltaSec = 0.0;
    } else {
      _livePendingSeekBaseSec = base;
      _livePendingSeekDeltaSec = clamped.clampedDelta;
    }
    if (deltaSec < 0 && clamped.hitStart) {
      final maxBack = effectiveLiveEdge != null
          ? math.max(
              0,
              (effectiveLiveEdge - (base + clamped.clampedDelta)).round(),
            )
          : 0;
      _showSeekHud(
        Icons.first_page,
        'これ以上戻れません (-${_formatOverlaySeconds(maxBack)})',
      );
    } else if (deltaSec > 0 && clamped.hitEnd) {
      _liveRewoundByUser = false;
      _liveAutoCatchUpEnabled = true;
      if (clamped.clampedDelta == 0.0 && _playingNow) {
        unawaited(_finishLiveCatchUp(showHud: true));
      } else {
        _showSeekHud(Icons.live_tv, '現在位置 (LIVE)');
      }
    } else {
      _showSeekHud(
        _livePendingSeekDeltaSec < 0 ? Icons.replay_10 : Icons.forward_10,
        _formatSeekDelta(_livePendingSeekDeltaSec.round()),
      );
    }
    _liveSeekDebounceTimer?.cancel();
    if (_livePendingSeekDeltaSec != 0.0) {
      _liveSeekDebounceTimer = Timer(const Duration(milliseconds: 250), () {
        unawaited(_commitPendingLiveSeek());
      });
    }
  }

  Future<void> _commitPendingLiveSeek() async {
    final base = _livePendingSeekBaseSec;
    final offsetSec = _livePendingSeekDeltaSec;
    _livePendingSeekBaseSec = null;
    _livePendingSeekDeltaSec = 0.0;
    if (!mounted ||
        !widget.live ||
        base == null ||
        offsetSec == 0.0 ||
        _switchingChannel ||
        _conflictHandled) {
      return;
    }
    final platform = _player.platform;
    double? cacheStart = _liveCacheStartSec;
    double? cacheEnd = _liveCacheEndSec;
    double? currentPos = _liveTimePosSec;
    if (platform is NativePlayer) {
      try {
        final props = await Future.wait<String>([
          _safeGetProp(platform, 'demuxer-cache-state'),
          _safeGetProp(platform, 'demuxer-cache-time'),
          _safeGetProp(platform, 'playback-time'),
          _safeGetProp(platform, 'time-pos'),
          _safeGetProp(platform, 'demuxer-cache-duration'),
        ]);
        final playbackTime = double.tryParse(props[2]);
        final timePos = double.tryParse(props[3]);
        final cacheTime = double.tryParse(props[1]);
        final cacheDur = double.tryParse(props[4]);
        final range = parseDemuxerCacheStateRange(
          props[0],
          currentPosSeconds: playbackTime ?? timePos ?? _liveTimePosSec,
        );
        if (range != null) {
          cacheStart = range.earliestStartSeconds ?? range.startSeconds;
          cacheEnd = range.liveEdgeSeconds ?? range.endSeconds;
          currentPos = resolveLiveCacheCoordinatePos(
            playbackTimeSeconds: playbackTime,
            timePosSeconds: timePos,
            cacheStartSeconds: cacheStart,
            cacheEndSeconds: cacheEnd,
            fallbackSeconds: currentPos ?? cacheEnd,
          );
          _liveTimePosSec = currentPos;
        } else {
          if (playbackTime != null && playbackTime.isFinite) {
            currentPos = playbackTime;
          } else if (timePos != null && timePos.isFinite) {
            currentPos = timePos;
          }
          if (currentPos != null) _liveTimePosSec = currentPos;
          if (cacheTime != null &&
              cacheTime.isFinite &&
              cacheDur != null &&
              cacheDur.isFinite) {
            cacheStart ??= math.max(0.0, cacheTime - cacheDur);
            cacheEnd ??= cacheTime;
          }
        }
      } catch (e) {
        _diag(DiagCategory.playback, 'player: live seek probe failed: $e');
      }
    }
    if (!mounted) return;
    if (cacheStart == null || cacheEnd == null || (cacheEnd - cacheStart) < 1.5) {
      _showSeekHud(Icons.info_outline, '戻れるキャッシュ範囲がありません');
      return;
    }
    final resolvedCurrent = currentPos ?? base;
    final anchorPos =
        (base - resolvedCurrent).abs() > 30.0 ? resolvedCurrent : base;
    final res = resolveLiveTimeshiftSeekTarget(
      currentPosSeconds: anchorPos,
      deltaSeconds: offsetSec,
      cacheStartSeconds: cacheStart,
      cacheEndSeconds: cacheEnd,
      startMarginSeconds: 1.0,
      liveEdgeMarginSeconds: 0.5,
    );
    final actualDelta = res.targetSeconds - resolvedCurrent;
    _liveCacheStartSec = cacheStart;
    _liveCacheEndSec = cacheEnd;
    _liveCacheLiveEdgeSec = cacheEnd;
    _updateLiveStreamEpochFromLiveEdge(cacheEnd, _now());
    _liveCommittedSeekSec = res.targetSeconds;
    _liveTimePosSec = res.targetSeconds;
    _liveCommittedSeekHoldTimer?.cancel();
    _liveCommittedSeekHoldTimer = Timer(const Duration(milliseconds: 1500), () {
      _liveCommittedSeekSec = null;
      if ((_seekHudVisible || _osdOpen) && mounted) setState(() {});
    });
    final targetBufferFloor = (_bufferPlan?.configuredSeconds ?? 0).toDouble();
    final rawLag = math.max(0.0, cacheEnd - res.targetSeconds);
    _bufferedAheadSeconds = rawLag;
    _liveEstimatedLagSeconds = math.max(0.0, rawLag - targetBufferFloor);
    _diag(
      DiagCategory.playback,
      'player: live timeshift seek before=${resolvedCurrent.toStringAsFixed(2)} '
      'offset=${offsetSec.toStringAsFixed(1)} delta=${actualDelta.toStringAsFixed(2)} '
      'target=${res.targetSeconds.toStringAsFixed(2)} '
      'range=[${cacheStart.toStringAsFixed(1)}..${cacheEnd.toStringAsFixed(1)}]',
    );
    _clearDisplayedSubtitles();
    if (actualDelta.abs() >= 0.2) {
      try {
        if (platform is NativePlayer) {
          await platform.command([
            'seek',
            actualDelta.toStringAsFixed(3),
            'relative+keyframes',
          ]);
          final afterProps = await Future.wait<String>([
            _safeGetProp(platform, 'playback-time'),
            _safeGetProp(platform, 'time-pos'),
          ]);
          _diag(
            DiagCategory.playback,
            'player: live timeshift seek settled '
            'pb=${afterProps[0]} pos=${afterProps[1]}',
          );
        } else {
          await _player.seek(
            Duration(
              milliseconds: math.max(0, (res.targetSeconds * 1000).round()),
            ),
          );
        }
      } catch (e) {
        _diag(DiagCategory.playback, 'player: live timeshift seek failed: $e');
        return;
      }
    }
    if (!mounted) return;
    if (res.reachedLiveEdge && _playingNow) {
      await _finishLiveCatchUp(showHud: true);
    } else if (res.hitStart) {
      _showSeekHud(
        Icons.first_page,
        'これ以上戻れません (-${_formatOverlaySeconds((cacheEnd - res.targetSeconds).round())})',
      );
    } else if (res.reachedLiveEdge && !_playingNow) {
      _liveRewoundByUser = false;
      _showSeekHud(Icons.live_tv, '現在位置（再開で通常視聴）');
    } else {
      setState(() {});
    }
  }

  void _queueRelativeSeek(Duration delta) {
    if (widget.live) return;
    _seekBasePosition ??= _committedSeekTarget ?? _effectiveRecordedPosition;
    _pendingSeekOffset += delta;
    _showSeekHud(
      _pendingSeekOffset.isNegative ? Icons.replay_10 : Icons.forward_10,
      _formatSeekDelta(_pendingSeekOffset.inSeconds),
    );
    _seekDebounceTimer?.cancel();
    _seekDebounceTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_commitPendingSeek());
    });
  }

  Future<void> _commitPendingSeek() async {
    final base = _seekBasePosition;
    final offset = _pendingSeekOffset;
    _seekBasePosition = null;
    _pendingSeekOffset = Duration.zero;
    if (base == null || offset == Duration.zero) return;
    final target = skipSeekTarget(
      position: base,
      offset: offset,
      duration: _effectiveDuration,
    );
    _committedSeekTarget = target;
    _committedSeekHoldTimer?.cancel();
    _committedSeekHoldTimer = Timer(const Duration(milliseconds: 700), () {
      _committedSeekTarget = null;
      if (_seekHudVisible && mounted) setState(() {});
    });
    _diag(
      DiagCategory.playback,
      'player: dpad seek by ${offset.inSeconds}s to ${target.inSeconds}s',
    );
    _clearDisplayedSubtitles();
    _resetSubtitleTrackTracking();
    try {
      if (widget.session is TimeSeekableSession && !_seekable.value) {
        await _performTimeSeek(target);
      } else {
        await _player.seek(target);
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: dpad seek failed: $e');
    }
  }

  bool get _canSwitchLiveChannel =>
      (widget.live || widget.isChasePlayback) &&
      widget.onSwitchLiveChannel != null &&
      _liveSwitchChannels.length > 1 &&
      _currentLiveSwitchIndex >= 0 &&
      _currentLiveSwitchIndex < _liveSwitchChannels.length;

  LiveChannelSwitchEntry? _previewTargetFor(ChannelSwitchDirection? dir) {
    if (dir == null || !_canSwitchLiveChannel) return null;
    final idx = adjacentLiveChannelIndex(
      currentIndex: _currentLiveSwitchIndex,
      count: _liveSwitchChannels.length,
      direction: dir,
    );
    if (idx < 0 || idx >= _liveSwitchChannels.length) return null;
    return _liveSwitchChannels[idx];
  }

  void _showChannelPreview(ChannelSwitchDirection direction) {
    if (!_canSwitchLiveChannel) {
      _showHudMessage(Icons.live_tv, '切り替え可能なチャンネルがありません');
      return;
    }
    _channelPreviewTimer?.cancel();
    setState(() => _channelPreviewDirection = direction);
    final now = _now();
    final prevEntry = _previewTargetFor(ChannelSwitchDirection.previous);
    final nextEntry = _previewTargetFor(ChannelSwitchDirection.next);
    final prevResolved = prevEntry == null
        ? null
        : resolveLiveSwitchEntryProgram(
            entry: prevEntry,
            guideEvents: _guideEventsForChannel(prevEntry.channel),
            now: now,
          );
    final nextResolved = nextEntry == null
        ? null
        : resolveLiveSwitchEntryProgram(
            entry: nextEntry,
            guideEvents: _guideEventsForChannel(nextEntry.channel),
            now: now,
          );
    if (_liveBandGuideEvents.isEmpty && widget.loadLiveBandGuideEvents != null) {
      unawaited(_loadLiveGuideEvents());
    }
    if ((prevResolved?.isStale ?? false) || (nextResolved?.isStale ?? false)) {
      unawaited(_refreshLiveChannelSnapshots());
    }
    _channelPreviewTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _channelPreviewDirection != null) {
        setState(() => _channelPreviewDirection = null);
      }
    });
  }

  void _dismissChannelPreview({bool fromBackKey = false}) {
    if (fromBackKey) {
      _suppressBackPopUntil = DateTime.now().add(
        const Duration(milliseconds: 300),
      );
    }
    _channelPreviewTimer?.cancel();
    if (_channelPreviewDirection == null) return;
    setState(() => _channelPreviewDirection = null);
  }

  Future<void> _stopPlaybackForReplacement() async {
    _autoResumeDisabled = true;
    _stopLiveCatchUpMonitor();
    _stopLiveConflictPoller();
    _stopPreBufferPoller();
    _stopStartupTraceTimer();
    _stallTimer?.cancel();
    _autoResumeTimer?.cancel();
    _resumeWatchdogTimer?.cancel();
    _clearDisplayedSubtitles(notify: false, stopTimer: true);
    _resetSubtitleTrackTracking();
    _stopJikkyo(clearOverlay: true);
    _cancelAuxTimersForTeardown();

    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();

    if (mounted) {
      setState(() {
        _switchingChannel = true;
        _audioStartupTimer?.cancel();
        _audioStartupTimer = null;
        _audioStartup.reset();
        _resuming = false;
        _error = null;
        _interrupted = false;
        _interruptDetail = null;
        _autoResumeCountdown = 0;
        _osdOpen = false;
        _osdFadeController.value = 0.0;
        _detailOpen = false;
        _openedLiveDetail = null;
        _liveDetailLoading = false;
        _liveDetailRequestSeq++;
        _hudText = null;
        _cornerRecordingNotice = null;
        _customCornerNoticeText = null;
      });
    }

    _sessionPermanentlyStopped = true;
    await _player.stop().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    ).catchError((_) {});
    await widget.session.stop().timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    ).catchError((_) {});
    await _deleteUsedDiskCacheDir();
  }

  Future<void> _pushReplacementPlayer(Widget nextPlayer) async {
    _replacedByNextPlayer = true;
    try {
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => nextPlayer),
      );
    } catch (_) {
      _replacedByNextPlayer = false;
      rethrow;
    }
  }

  Future<void> _executeLiveChannelSwitch(LiveChannelSwitchEntry target) async {
    final switcher = widget.onSwitchLiveChannel;
    if (switcher == null ||
        !mounted ||
        _switchInFlight ||
        _switchingChannel ||
        _conflictHandled) {
      return;
    }
    _switchInFlight = true;
    _dismissChannelPreview();
    _switchingChannelLabel = target.displayChannelName;
    final resolvedSwitchProgram = resolveLiveSwitchEntryProgram(
      entry: target,
      guideEvents: _guideEventsForChannel(target.channel),
      now: DateTime.now(),
    );
    final targetKey = liveServiceKey(target.channel);
    _switchingChannelMeta = LiveSwitchingChannelMeta(
      channelName: target.displayChannelName,
      channelNumber: _liveChannelNumbers[targetKey],
      channelLogoBytes: _liveChannelLogos[targetKey],
      programTitle: resolvedSwitchProgram.programTitle,
      timeRangeWithDuration: formatLiveSwitchingTimeRange(
        start:
            resolvedSwitchProgram.event?.start ?? target.channel.programStart,
        end: resolvedSwitchProgram.event?.end ?? target.channel.programEnd,
        fallbackTimeRange:
            resolvedSwitchProgram.broadcastTimeRange ??
            target.broadcastTimeRange,
      ),
    );

    var sessionStopped = false;
    Future<void> stopCurrentSession() async {
      if (sessionStopped) return;
      sessionStopped = true;
      await _stopPlaybackForReplacement();
    }

    try {
      final nextPlayer = await switcher(context, target, stopCurrentSession);
      if (!mounted) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        return;
      }
      if (nextPlayer == null) {
        _switchingChannelLabel = null;
        _switchingChannelMeta = null;
        return;
      }
      try {
        await _pushReplacementPlayer(nextPlayer);
      } catch (_) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        rethrow;
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: live channel switch failed: $e');
      if (!mounted) return;
      if (sessionStopped) {
        setState(() {
          _switchingChannel = false;
          _switchingChannelMeta = null;
        });
        _setStartError(
          '${target.displayChannelName} への切り替えに失敗しました。',
          allowAfterConflict: true,
        );
      } else {
        _switchingChannelLabel = null;
        _switchingChannelMeta = null;
        _showCustomCornerNotice('チャンネルを切り替えできませんでした');
      }
    } finally {
      _switchInFlight = false;
    }
  }

  Future<void> _executeQualitySwitch() async {
    final switcher = widget.onSwitchQuality;
    if (switcher == null ||
        !mounted ||
        _switchInFlight ||
        _switchingChannel ||
        _conflictHandled) {
      return;
    }
    _switchInFlight = true;
    _closeOsd();
    final nextUseMobile = !widget.currentUseMobile;
    final resumeFrom = _effectiveRecordedPosition > Duration.zero
        ? _effectiveRecordedPosition
        : (widget.initialStart ?? Duration.zero);
    _switchingChannelLabel = nextUseMobile ? 'モバイル画質' : '元画質';
    _switchingChannelMeta = null;

    var sessionStopped = false;
    Future<void> stopCurrentSession() async {
      if (sessionStopped) return;
      sessionStopped = true;
      _suppressResumeReportOnDispose = true;
      await _stopPlaybackForReplacement();
    }

    try {
      final nextPlayer = await switcher(
        context,
        nextUseMobile,
        resumeFrom,
        stopCurrentSession,
      );
      if (!mounted) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        return;
      }
      if (nextPlayer == null) {
        if (!sessionStopped) {
          _suppressResumeReportOnDispose = false;
          _switchingChannelLabel = null;
        }
        return;
      }
      try {
        await _pushReplacementPlayer(nextPlayer);
      } catch (_) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        rethrow;
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: quality switch failed: $e');
      if (!mounted) return;
      if (sessionStopped) {
        setState(() => _switchingChannel = false);
        _setStartError(
          '画質の切り替えに失敗しました。',
          allowAfterConflict: true,
        );
      } else {
        _suppressResumeReportOnDispose = false;
        _switchingChannelLabel = null;
        _showCustomCornerNotice('画質を切り替えできませんでした');
      }
    } finally {
      _switchInFlight = false;
    }
  }

  Future<void> _executeChaseModeToggle(bool enableChase) async {
    final toggler = widget.onToggleChaseMode;
    if (toggler == null ||
        !mounted ||
        _chaseToggleInFlight ||
        _switchInFlight ||
        _switchingChannel ||
        _conflictHandled) {
      return;
    }
    _chaseToggleInFlight = true;
    _closeOsd();
    _switchingChannelLabel =
        enableChase ? '録画タイムシフト' : '通常Live';
    _switchingChannelMeta = null;
    _ringLog('chase_toggle', {'enable': enableChase});

    var sessionStopped = false;
    Future<void> stopCurrentSession() async {
      if (sessionStopped) return;
      sessionStopped = true;
      _suppressResumeReportOnDispose = true;
      await _stopPlaybackForReplacement();
    }

    try {
      final nextPlayer = await toggler(context, enableChase, stopCurrentSession);
      if (!mounted) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        return;
      }
      if (nextPlayer == null) {
        if (!sessionStopped) {
          _suppressResumeReportOnDispose = false;
          _switchingChannelLabel = null;
        }
        return;
      }
      try {
        await _pushReplacementPlayer(nextPlayer);
      } catch (_) {
        _stopOrphanedReplacementPlayer(nextPlayer);
        rethrow;
      }
    } catch (e) {
      debugPrint('[tmhb:play] chase toggle failed: $e');
      _diag(DiagCategory.playback, 'player: chase toggle failed: $e');
      _ringLog('chase_toggle_error', {'enable': enableChase, 'error': '$e'});
      if (!mounted) return;
      final detail = userMessageForError(e);
      if (sessionStopped) {
        setState(() => _switchingChannel = false);
        _setStartError(
          enableChase
              ? '録画タイムシフトの開始に失敗しました。\n$detail'
              : '通常 Live 視聴への切り替えに失敗しました。\n$detail',
          allowAfterConflict: true,
        );
      } else {
        _suppressResumeReportOnDispose = false;
        _switchingChannelLabel = null;
        _showCustomCornerNotice(
          enableChase
              ? '録画タイムシフトを開始できませんでした'
              : '通常 Live 視聴に切り替えできませんでした',
        );
      }
    } finally {
      _chaseToggleInFlight = false;
    }
  }

  Future<void> _openLiveBufferQuickDialog() async {
    if (!widget.live || widget.isChasePlayback || !mounted) return;
    _osdTimer?.cancel();
    final current = ref.read(liveBufferSecondsProvider);
    final availableBytes = Platform.isAndroid
        ? await _fireTvHelper.getCacheAvailableBytes()
        : null;
    if (!mounted) return;
    final evals = evaluateBufferOptions(
      options: liveBufferOptionsSeconds,
      live: true,
      availableDiskBytes: availableBytes,
    );
    final chosen = await showDialog<int>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Live バッファ時間（設定と連動）'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '変更内容は設定画面にも保存されます。増やした場合は今のバッファを保持したまま差分を追加蓄積します。',
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                if (availableBytes != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '端末の空き容量: ${formatStorageBytes(availableBytes)}'
                    '（安全のため 1.0 GB 以上を残します）',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          for (final eval in evals)
            ListTile(
              enabled: eval.selectable,
              autofocus: eval.seconds == current,
              leading: Icon(
                eval.seconds == current
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: eval.selectable ? null : Theme.of(dialogContext).disabledColor,
              ),
              title: Text(formatBufferDurationLabel(eval.seconds)),
              subtitle: !eval.selectable
                  ? Text('空き容量不足（必要約 ${formatStorageBytes(eval.estimatedDiskBytes)}）')
                  : (eval.isRecommended ? const Text('低遅延・安定推奨') : null),
              onTap: eval.selectable
                  ? () => Navigator.of(dialogContext).pop(eval.seconds)
                  : null,
            ),
        ],
      ),
    );
    if (!mounted) return;
    _suppressBackPopUntil = DateTime.now().add(
      const Duration(milliseconds: 300),
    );
    if (chosen == null || chosen == current) {
      if (_osdOpen) _resetOsdTimer();
      _restoreFocusAfterDialog();
      return;
    }

    await ref.read(liveBufferSecondsProvider.notifier).set(chosen);
    if (!mounted) return;
    final cacheDir = ref.read(mpvCacheDirectoryProvider) ?? _usedDiskCacheDir?.parent;
    final nextPlan = computeMpvBufferPlan(
      live: true,
      bufferSeconds: chosen,
      isAndroid: Platform.isAndroid,
      availableDiskBytes: availableBytes,
      cacheDirPath: cacheDir?.path,
      liveUseMobile: widget.liveUseMobile,
    );
    final platform = _player.platform;
    if (platform is NativePlayer && nextPlan.useCache) {
      await platform.setProperty(
        'demuxer-max-bytes',
        '${nextPlan.demuxerMaxBytes}',
      );
      await platform.setProperty(
        'demuxer-max-back-bytes',
        '${nextPlan.demuxerMaxBackBytes}',
      );
      await platform.setProperty(
        'network-timeout',
        '${nextPlan.networkTimeoutSeconds}',
      );
      await platform.setProperty(
        'cache-pause',
        nextPlan.cachePause ? 'yes' : 'no',
      );
      await platform.setProperty(
        'cache-pause-initial',
        nextPlan.cachePauseInitial ? 'yes' : 'no',
      );
    }
    if (!mounted) return;
    final ahead = math.max(_bufferedAheadSeconds, _bufferDeltaSeconds);
    final needsTopUp = chosen > 0 && ahead < (chosen - 1.0);
    _bufferPlan = nextPlan;
    if (_isNormalLive) {
      _liveRebufferRecovery = _liveRebufferRecovery.reconfigure(chosen);
      _rebufferRecoveryActiveTargetSeconds = 0;
      _rebufferRecoveryToppingUp = false;
      _lastStableRecoveryCheckAt = null;
    }
    _ringLog('osd_buf_change', {
      'from': current,
      'to': chosen,
      'ahead': ahead.toStringAsFixed(1),
      'topUp': needsTopUp,
      'maxB': nextPlan.demuxerMaxBytes,
    });
    if (needsTopUp) {
      if (platform is NativePlayer) {
        await platform.setProperty(
          'cache-pause-wait',
          '${nextPlan.cachePauseWaitSeconds}',
        );
      }
      _closeOsd();
      setState(() {
        _osdBufferToppingUp = true;
        _osdBufferTopUpTargetSeconds = chosen;
        _preBufferingEnforcedPause = true;
        _userPaused = false;
      });
      unawaited(_player.pause());
      _startPreBufferPoller();
      return;
    }

    _osdBufferToppingUp = false;
    _osdBufferTopUpTargetSeconds = 0;
    _preBufferingEnforcedPause = false;
    if (platform is NativePlayer) {
      final targetWait = _initialPlaybackStarted
          ? _activeRebufferWaitSeconds
          : _activePreBufferWaitSeconds;
      await platform.setProperty('cache-pause-wait', '$targetWait');
    }
    if (!_playingNow && !_userPaused) {
      unawaited(_player.play());
    }
    _closeOsd();
    _showCustomCornerNotice(
      'Live バッファを ${formatBufferDurationLabel(chosen)} に変更しました',
    );
  }

  Future<void> _openLiveChannelQuickDialog() async {
    if (!_canSwitchLiveChannel || !mounted) return;
    _osdTimer?.cancel();
    final chosen = await showDialog<LiveChannelSwitchEntry>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('チャンネルを選択'),
        children: [
          for (var i = 0; i < _liveSwitchChannels.length; i++)
            ListTile(
              autofocus: i == _currentLiveSwitchIndex,
              leading: Icon(
                i == _currentLiveSwitchIndex
                    ? Icons.radio_button_checked
                    : Icons.live_tv,
              ),
              title: Text(_liveSwitchChannels[i].displayChannelName),
              subtitle: _liveSwitchChannels[i].channel.programTitle.isNotEmpty
                  ? Text(
                      _liveSwitchChannels[i].channel.programTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              onTap: () =>
                  Navigator.of(dialogContext).pop(_liveSwitchChannels[i]),
            ),
        ],
      ),
    );
    if (!mounted) return;
    _suppressBackPopUntil = DateTime.now().add(
      const Duration(milliseconds: 300),
    );
    if (chosen == null ||
        chosen.channel.id == _activeLiveChannel?.id &&
            chosen.primaryReg.host ==
                _liveSwitchChannels[_currentLiveSwitchIndex].primaryReg.host) {
      if (_osdOpen) _resetOsdTimer();
      _restoreFocusAfterDialog();
      return;
    }
    _closeOsd();
    await _executeLiveChannelSwitch(chosen);
  }

  void _resetLiveCatchUpState({required bool resetPlayerRate}) {
    _stopLiveCatchUpMonitor();
    _liveSeekDebounceTimer?.cancel();
    _liveCommittedSeekHoldTimer?.cancel();
    _livePendingSeekBaseSec = null;
    _livePendingSeekDeltaSec = 0.0;
    _liveCommittedSeekSec = null;
    _livePausedAt = null;
    _liveEstimatedLagSeconds = 0.0;
    _liveDelayedByPause = false;
    _liveAutoCatchUpEnabled = true;
    _liveRewoundByUser = false;
    final prevRate = _liveCatchUpRate;
    _liveCatchUpRate = 1.0;
    _liveMaxAdvancingCacheEndSec = _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
    if (resetPlayerRate && prevRate != 1.0) {
      unawaited(_player.setRate(1.0));
    }
  }

  void _updateLiveStreamEpochFromLiveEdge(double liveEdgeSec, DateTime now) {
    if (!widget.live || !liveEdgeSec.isFinite) return;
    if (_liveStreamEpoch == null || _reanchorLiveEpochAfterReconnect) {
      _reanchorLiveEpochAfterReconnect = false;
      _liveMaxAdvancingCacheEndSec = liveEdgeSec;
      _liveStreamEpoch = now.subtract(
        Duration(milliseconds: (liveEdgeSec * 1000).round()),
      );
      return;
    }
    if (liveEdgeSec >
        (_liveMaxAdvancingCacheEndSec ?? -double.infinity) + 0.5) {
      _liveMaxAdvancingCacheEndSec = liveEdgeSec;
      if (!_liveDelayedByPause) {
        _liveStreamEpoch = now.subtract(
          Duration(milliseconds: (liveEdgeSec * 1000).round()),
        );
      }
    }
  }

  void _markLivePaused({bool notify = true}) {
    if (!widget.live) return;
    final wasDelayed = _liveDelayedByPause;
    _channelPreviewTimer?.cancel();
    _channelPreviewDirection = null;
    if (_liveStreamEpoch == null) {
      final anchorPos =
          _liveTimePosSec ?? _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
      if (anchorPos != null && anchorPos.isFinite) {
        _liveStreamEpoch = _now().subtract(
          Duration(milliseconds: (anchorPos * 1000).round()),
        );
        _liveMaxAdvancingCacheEndSec ??= anchorPos;
      } else {
        unawaited(_pollMpvBufferProperties());
      }
    }
    _livePausedAt ??= _now();
    _liveDelayedByPause = true;
    if (!wasDelayed) {
      _liveAutoCatchUpEnabled = true;
    }
    _startLiveCatchUpMonitor();
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _startLiveCatchUpMonitor() {
    if (_liveCatchUpTimer != null) return;
    _liveCatchUpTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) {
        if (!mounted ||
            !widget.live ||
            !_liveDelayedByPause ||
            _switchingChannel ||
            _conflictHandled) {
          _stopLiveCatchUpMonitor();
          return;
        }
        unawaited(_pollMpvBufferProperties());
        if (_playingNow && !_buffering) {
          final reduction = math.max(0.0, (_liveCatchUpRate - 1.0) * 0.5);
          _liveEstimatedLagSeconds = math.max(
            0.0,
            _liveEstimatedLagSeconds - reduction,
          );
          unawaited(_updateLiveCatchUpSpeed(immediate: false));
        }
      },
    );
  }

  void _stopLiveCatchUpMonitor() {
    _liveCatchUpTimer?.cancel();
    _liveCatchUpTimer = null;
  }

  Future<void> _finishLiveCatchUp({required bool showHud}) async {
    _stopLiveCatchUpMonitor();
    _liveSeekDebounceTimer?.cancel();
    _liveCommittedSeekHoldTimer?.cancel();
    _livePendingSeekBaseSec = null;
    _livePendingSeekDeltaSec = 0.0;
    _liveCommittedSeekSec = null;
    _livePausedAt = null;
    _liveEstimatedLagSeconds = 0.0;
    final changed =
        _liveDelayedByPause || _liveCatchUpRate != 1.0 || _liveRewoundByUser;
    _liveDelayedByPause = false;
    _liveAutoCatchUpEnabled = true;
    _liveRewoundByUser = false;
    final prevRate = _liveCatchUpRate;
    _liveCatchUpRate = 1.0;
    _liveMaxAdvancingCacheEndSec = _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
    if (prevRate != 1.0) {
      try {
        await _player.setRate(1.0);
      } catch (e) {
        _diag(DiagCategory.playback, 'player: reset catch-up rate failed: $e');
      }
    }
    if (mounted && changed) {
      setState(() {});
      if (_osdOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _osdOpen && _osdFirstFocusNode.canRequestFocus) {
            _osdFirstFocusNode.requestFocus();
          }
        });
      }
    }
    if (showHud && mounted) {
      _showHudMessage(Icons.live_tv, '現在位置に追いつきました');
    }
  }

  Future<void> _updateLiveCatchUpSpeed({required bool immediate}) async {
    if (!mounted ||
        !widget.live ||
        !_liveDelayedByPause ||
        _switchingChannel ||
        _conflictHandled ||
        _livePendingSeekDeltaSec != 0.0 ||
        _liveCommittedSeekSec != null ||
        !_liveAutoCatchUpEnabled) {
      return;
    }
    final targetBufferFloor = (_bufferPlan?.configuredSeconds ?? 0).toDouble();
    final liveEdge = _liveCacheLiveEdgeSec ?? _liveCacheEndSec;
    final measuredAhead = (liveEdge != null && _liveTimePosSec != null)
        ? math.max(
            _bufferedAheadSeconds,
            math.max(0.0, liveEdge - _liveTimePosSec!),
          )
        : _bufferedAheadSeconds;
    final excessBuffered = math.max(
      0.0,
      measuredAhead - targetBufferFloor,
    );
    final effectiveLag = math.max(excessBuffered, _liveEstimatedLagSeconds);
    if (!immediate &&
        _playingNow &&
        !_buffering &&
        excessBuffered <= 1.5 &&
        _liveEstimatedLagSeconds <= 2.0) {
      await _finishLiveCatchUp(showHud: true);
      return;
    }
    if (!_playingNow) return;
    final nextRate = liveCatchUpSpeedForLagSeconds(
      effectiveLag,
      currentRate: immediate ? null : _liveCatchUpRate,
    );
    if (nextRate != _liveCatchUpRate) {
      final wasNormal = _liveCatchUpRate == 1.0;
      _liveCatchUpRate = nextRate;
      if (mounted) setState(() {});
      try {
        await _player.setRate(nextRate);
      } catch (e) {
        _diag(DiagCategory.playback, 'player: live catch-up rate failed: $e');
      }
      if ((immediate || wasNormal) && nextRate > 1.0 && mounted) {
        _showHudMessage(
          Icons.speed,
          '追いかけ再生 (${playbackSpeedLabel(nextRate)})',
        );
      }
    } else if (immediate && nextRate > 1.0 && mounted) {
      _showHudMessage(
        Icons.speed,
        '追いかけ再生 (${playbackSpeedLabel(nextRate)})',
      );
    }
  }

  void _toggleLiveAutoCatchUp() {
    if (!widget.live || !_liveDelayedByPause) return;
    _liveAutoCatchUpEnabled = !_liveAutoCatchUpEnabled;
    _resetOsdTimer();
    if (!_liveAutoCatchUpEnabled) {
      _liveCatchUpRate = 1.0;
      setState(() {});
      unawaited(_player.setRate(1.0));
      _showHudMessage(
        Icons.speed,
        _liveRewoundByUser ? '等速 (1.0x) でプレイバック' : '等速 (1.0x) で追いかけ再生',
      );
    } else {
      _liveRewoundByUser = false;
      setState(() {});
      unawaited(_updateLiveCatchUpSpeed(immediate: true));
      if (!_playingNow) {
        _showHudMessage(Icons.speed, '再開時に倍速で追いつきます');
      }
    }
  }

  Future<void> _catchUpToLiveEdge() async {
    if (!widget.live || !mounted || _catchingUpLive || _switchingChannel) return;
    _userPaused = false;
    _catchingUpLive = true;
    _clearDisplayedSubtitles();
    _closeOsd();
    _liveSeekDebounceTimer?.cancel();
    _livePendingSeekBaseSec = null;
    _livePendingSeekDeltaSec = 0.0;
    _showHudMessage(Icons.skip_next, '現在位置へ移動しています…');
    try {
      if (_liveCatchUpRate != 1.0) {
        _liveCatchUpRate = 1.0;
        try {
          await _player.setRate(1.0);
        } catch (_) {}
      }
      final plan = _bufferPlan;
      final platform = _player.platform;
      final activePause = _livePausedAt == null
          ? 0.0
          : math.max(
              0.0,
              _now().difference(_livePausedAt!).inMilliseconds / 1000.0,
            );
      if (plan != null && plan.useCache && platform is NativePlayer) {
        try {
          final props = await Future.wait<String>([
            _safeGetProp(platform, 'demuxer-cache-state'),
            _safeGetProp(platform, 'demuxer-cache-duration'),
            _safeGetProp(platform, 'demuxer-cache-time'),
            _safeGetProp(platform, 'playback-time'),
            _safeGetProp(platform, 'time-pos'),
          ]);
          final cacheDur = double.tryParse(props[1]);
          final cacheTime = double.tryParse(props[2]);
          final playbackTime = double.tryParse(props[3]);
          final timePos = double.tryParse(props[4]);
          final range = parseDemuxerCacheStateRange(
            props[0],
            currentPosSeconds: playbackTime ?? timePos ?? _liveTimePosSec,
          );
          double? cacheStart;
          double? liveEdge;
          if (range != null) {
            cacheStart = range.earliestStartSeconds ?? range.startSeconds;
            liveEdge = range.liveEdgeSeconds ?? range.endSeconds;
          } else if (cacheTime != null &&
              cacheTime.isFinite &&
              cacheDur != null &&
              cacheDur.isFinite) {
            cacheStart = math.max(0.0, cacheTime - cacheDur);
            liveEdge = cacheTime;
          }
          if (cacheStart != null && liveEdge != null) {
            final currentPos = resolveLiveCacheCoordinatePos(
              playbackTimeSeconds: playbackTime,
              timePosSeconds: timePos,
              cacheStartSeconds: cacheStart,
              cacheEndSeconds: liveEdge,
              fallbackSeconds: _liveTimePosSec ?? liveEdge,
            );
            final measuredLagBeyondBuffer = math.max(
              0.0,
              (liveEdge - currentPos) - plan.configuredSeconds,
            );
            final totalLagSec = math.max(
              _liveEstimatedLagSeconds + activePause,
              measuredLagBeyondBuffer,
            );
            final effectiveWindowSeconds = math.max(
              plan.configuredSeconds,
              math.max(
                (liveEdge - cacheStart).floor(),
                plan.useDiskCache
                    ? math.max(plan.readaheadSeconds, livePauseTimeshiftSeconds)
                    : 0,
              ),
            );
            final now = _now();
            double? liveEdgeStalenessSeconds;
            final epoch = _liveStreamEpoch;
            if (epoch != null) {
              final expectedLiveEdge =
                  now.difference(epoch).inMilliseconds / 1000.0;
              if (expectedLiveEdge.isFinite &&
                  expectedLiveEdge >= -10.0 &&
                  expectedLiveEdge <= 43200.0) {
                liveEdgeStalenessSeconds = math.max(
                  0.0,
                  expectedLiveEdge - liveEdge,
                );
              }
            }
            final cacheEof = range?.eof ?? false;
            final jump = resolveLiveCatchUpJumpTarget(
              useCache: plan.useCache,
              configuredBufferSeconds: plan.configuredSeconds,
              cacheWindowSeconds: effectiveWindowSeconds,
              totalPauseLagSeconds: totalLagSec,
              cacheStartSeconds: cacheStart,
              liveEdgeSeconds: liveEdge,
              currentPosSeconds: currentPos,
              liveEdgeStalenessSeconds: liveEdgeStalenessSeconds,
              cacheEof: cacheEof,
            );
            _logPlaybackTrace(
              'live catch-up stayInCache=${jump.canStayInCache} '
              'already=${jump.alreadyAtLiveTarget} '
              'pos=${currentPos.toStringAsFixed(1)} '
              'edge=${liveEdge.toStringAsFixed(1)} '
              'span=${(liveEdge - cacheStart).toStringAsFixed(1)} '
              'stale=${liveEdgeStalenessSeconds?.toStringAsFixed(1) ?? '-'} '
              'eof=$cacheEof '
              'target=${jump.targetSeconds.toStringAsFixed(1)}',
            );
            if (jump.canStayInCache) {
              if (!jump.alreadyAtLiveTarget) {
                await platform.command([
                  'seek',
                  jump.deltaSeconds.toStringAsFixed(3),
                  'relative+keyframes',
                ]);
              }
              _liveCacheStartSec = cacheStart;
              _liveCacheEndSec = liveEdge;
              _liveCacheLiveEdgeSec = liveEdge;
              _updateLiveStreamEpochFromLiveEdge(liveEdge, now);
              _liveTimePosSec = jump.targetSeconds;
              _bufferedAheadSeconds = math.max(
                0.0,
                liveEdge - jump.targetSeconds,
              );
              await _player.play();
              await _finishLiveCatchUp(showHud: false);
              if (mounted) {
                _showHudMessage(Icons.skip_next, '現在位置へ移動しました');
              }
              return;
            }
          }
        } catch (e) {
          _diag(
            DiagCategory.playback,
            'player: seamless live catch-up unavailable, falling back: $e',
          );
        }
      }

      if (widget.session case final LiveEdgeResettable resettable) {
        _resetSubtitleTrackTracking();
        await resettable.resetToLiveEdge();
      }
      await _finishLiveCatchUp(showHud: false);
      if (!mounted) return;
      setState(() {
        _buffering = true;
        _bufferingPercentage = 0.0;
        _bufferedAheadSeconds = 0.0;
        _bufferEndPosition = Duration.zero;
        _initialBufferPosition = null;
        _liveCacheStartSec = null;
        _liveCacheEndSec = null;
        _liveCacheLiveEdgeSec = null;
        _liveTimePosSec = null;
        _liveStreamEpoch = null;
        _liveMaxAdvancingCacheEndSec = null;
        _livePendingSeekBaseSec = null;
        _livePendingSeekDeltaSec = 0.0;
        _liveCommittedSeekSec = null;
        _positionAtFirstFrame = null;
        _lastObservedServedBytes = 0;
        _lastLiveTransferTickAt = null;
        _liveTransferAccumulatedSeconds = 0.0;
      });
      if (_shouldPollLiveBuffering) {
        _startPreBufferPoller();
      }
      final uri = widget.session.mediaUri.replace(
        queryParameters: {'live_edge': '${++_liveEdgeSeq}'},
      );
      await _player.open(Media(uri.toString()));
      if (!mounted) return;
      await _applyPlayerVolume();
      await _player.play();
      await _applySubtitleSelection();
      if (mounted) {
        _showHudMessage(Icons.skip_next, '現在位置へ移動しました');
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: live catch-up failed: $e');
      if (mounted) {
        _showCustomCornerNotice('現在位置への移動に失敗しました');
      }
    } finally {
      _catchingUpLive = false;
    }
  }

  void _cyclePlaybackRate() {
    if (!canChangePlaybackSpeed(live: widget.live)) return;
    final idx = playbackSpeeds.indexOf(_playbackRate);
    final next = playbackSpeeds[(idx + 1) % playbackSpeeds.length];
    unawaited(_selectPlaybackRate(next));
    _resetOsdTimer();
  }

  void _cycleAudioTrack() {
    if (!canSwitchAudio(_realAudioTracks.length)) return;
    final next = (_selectedAudioIndex + 1) % _realAudioTracks.length;
    unawaited(_selectAudioTrack(next));
    _resetOsdTimer();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_interrupted) {
      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.gameButtonA ||
              key == LogicalKeyboardKey.mediaPlayPause)) {
        if (!_closeBannerFocusNode.hasFocus) {
          unawaited(_resume());
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }
    if (_detailOpen) {
      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.escape ||
              key == LogicalKeyboardKey.goBack ||
              (_uiMode.isDesktop && key == LogicalKeyboardKey.keyI))) {
        _closeDetail(fromBackKey: true);
      }
      return KeyEventResult.handled;
    }
    if (_miniEpgOpen) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _moveMiniEpgFocus(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _moveMiniEpgFocus(1);
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent) {
        if (key == LogicalKeyboardKey.arrowDown) {
          if (_miniEpgSlot != LiveMiniEpgSlot.next) {
            setState(() => _miniEpgSlot = LiveMiniEpgSlot.next);
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          if (_miniEpgSlot != LiveMiniEpgSlot.now) {
            setState(() => _miniEpgSlot = LiveMiniEpgSlot.now);
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.gameButtonA) {
          final entries = _effectiveMiniEpgSnapshot.entries;
          if (entries.isNotEmpty) {
            final idx = _miniEpgFocusedIndex.clamp(0, entries.length - 1);
            final entry = entries[idx];
            if (_miniEpgSlot == LiveMiniEpgSlot.next) {
              final key = liveServiceKey(entry.channel);
              final events =
                  _effectiveMiniEpgSnapshot.guideEventsByServiceKey[key] ??
                  const <EpgEvent>[];
              final nextResolved = resolveLiveNextProgram(
                guideEvents: events,
                now: _now(),
                currentProgramEnd: entry.channel.programEnd,
              );
              _selectMiniEpgNextProgram(entry, nextResolved?.event);
            } else {
              _selectMiniEpgChannel(entry);
            }
          } else {
            _closeMiniEpg();
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.contextMenu) {
          _closeMiniEpg(fromBackKey: true);
          return KeyEventResult.handled;
        }
        if (_uiMode.isDesktop && key == LogicalKeyboardKey.keyG) {
          _closeMiniEpg();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.handled;
    }
    if (_uiMode.isDesktop) {
      if (event is KeyDownEvent) {
        if (key == LogicalKeyboardKey.keyG && _canOpenMiniEpg) {
          _toggleMiniEpg();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyF) {
          unawaited(_toggleDesktopFullscreen());
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyP && _pipSupported) {
          unawaited(_togglePip());
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyM) {
          _togglePlayerMute();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyK ||
            key == LogicalKeyboardKey.space) {
          _togglePlayPauseWithHud();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyJ) {
          if (widget.live) {
            _queueLiveRelativeSeek(
              liveDirectionKeySeekDeltaSeconds(forward: false),
            );
          } else {
            _queueRelativeSeek(_rewindStep);
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyL) {
          if (widget.live) {
            if (_liveDelayedByPause) {
              _queueLiveRelativeSeek(
                liveDirectionKeySeekDeltaSeconds(forward: true),
              );
            }
          } else {
            _queueRelativeSeek(_forwardStep);
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyC &&
            canToggleSubtitles(_realSubtitleTracks.length)) {
          _toggleSubtitles();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyN) {
          _toggleJikkyo();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyI && _hasProgramDetail) {
          _openDetail();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyS &&
            canChangePlaybackSpeed(live: widget.live)) {
          _cyclePlaybackRate();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyA &&
            canSwitchAudio(_realAudioTracks.length)) {
          _cycleAudioTrack();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.bracketLeft ||
            key == LogicalKeyboardKey.pageUp) {
          if ((widget.live || widget.isChasePlayback) && _canSwitchLiveChannel) {
            final target = _previewTargetFor(ChannelSwitchDirection.previous);
            if (target != null) unawaited(_executeLiveChannelSwitch(target));
          } else if (!widget.live && _chapters.isNotEmpty) {
            unawaited(_seekToChapter(forward: false));
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.bracketRight ||
            key == LogicalKeyboardKey.pageDown) {
          if ((widget.live || widget.isChasePlayback) && _canSwitchLiveChannel) {
            final target = _previewTargetFor(ChannelSwitchDirection.next);
            if (target != null) unawaited(_executeLiveChannelSwitch(target));
          } else if (!widget.live && _chapters.isNotEmpty) {
            unawaited(_seekToChapter(forward: true));
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.backspace) {
          unawaited(_exitPlaybackCleanly());
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.escape) {
          if (_inPipMode) {
            unawaited(_togglePip());
          } else if (_desktopFullscreen) {
            unawaited(_setDesktopFullscreen(false));
          } else if (_channelPreviewDirection != null) {
            _dismissChannelPreview(fromBackKey: true);
          } else {
            unawaited(_exitPlaybackCleanly());
          }
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _adjustPlayerVolume(5.0);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _adjustPlayerVolume(-5.0);
        return KeyEventResult.handled;
      }
    }
    if (_osdOpen && _uiMode.isTv) {
      if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
        _closeOsd(fromBackKey: true);
        return KeyEventResult.handled;
      }
      _resetOsdTimer();
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        if (_osdFirstFocusNode.canRequestFocus) {
          _osdFirstFocusNode.requestFocus();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_osdOpen && _uiMode.isTouch) {
      if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
        _closeOsd(fromBackKey: true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.space) {
        _togglePlayPauseWithHud();
        return KeyEventResult.handled;
      }
    }
    final isRepeat = event is KeyRepeatEvent;
    if (_channelPreviewDirection != null &&
        !isRepeat &&
        (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack)) {
      _dismissChannelPreview(fromBackKey: true);
      return KeyEventResult.handled;
    }
    final nextCountdown = _currentNextEpisodeCountdown();
    final nextCardActive =
        nextCountdown.visible && !_osdOpen && !_detailOpen && !_seekHudVisible;
    final nextCardFocused =
        _nextPlayNowFocusNode.hasFocus || _nextCancelFocusNode.hasFocus;
    if (nextCardFocused) {
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack) {
        setState(() => _nextEpisodeDismissed = true);
        _rootFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _rootFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        return KeyEventResult.ignored;
      }
    }
    if (nextCardActive &&
        !isRepeat &&
        (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack)) {
      setState(() => _nextEpisodeDismissed = true);
      _rootFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (nextCardActive &&
        !isRepeat &&
        key == LogicalKeyboardKey.arrowDown &&
        !nextCardFocused) {
      _nextPlayNowFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    final chaseBannerActive =
        _showChaseSuggestionBanner &&
        !_osdOpen &&
        !_detailOpen &&
        !_interrupted &&
        _error == null &&
        !_switchingChannel &&
        !_conflictHandled;
    final chaseBannerFocused =
        _chaseSuggestSwitchFocusNode.hasFocus ||
        _chaseSuggestDismissFocusNode.hasFocus;
    if (chaseBannerFocused) {
      if (!isRepeat &&
          (key == LogicalKeyboardKey.escape ||
              key == LogicalKeyboardKey.goBack)) {
        _dismissChaseSuggestionBanner(fromBackKey: true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        if (_rootFocusNode.canRequestFocus) {
          _rootFocusNode.requestFocus();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (_chaseSuggestDismissFocusNode.canRequestFocus) {
          _chaseSuggestDismissFocusNode.requestFocus();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (_chaseSuggestSwitchFocusNode.canRequestFocus) {
          _chaseSuggestSwitchFocusNode.requestFocus();
        }
        return KeyEventResult.handled;
      }
      if (!isRepeat &&
          (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.gameButtonA)) {
        if (_chaseSuggestDismissFocusNode.hasFocus) {
          _dismissChaseSuggestionBanner();
        } else {
          _triggerChaseSuggestionSwitch();
        }
        return KeyEventResult.handled;
      }
      if (isRepeat) return KeyEventResult.handled;
    }
    if (chaseBannerActive &&
        !isRepeat &&
        (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack)) {
      _dismissChaseSuggestionBanner(fromBackKey: true);
      return KeyEventResult.handled;
    }
    if (chaseBannerActive &&
        !isRepeat &&
        key == LogicalKeyboardKey.arrowDown &&
        !chaseBannerFocused) {
      if (_chaseSuggestSwitchFocusNode.canRequestFocus) {
        _chaseSuggestSwitchFocusNode.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (!isRepeat &&
        _canSwitchLiveChannel &&
        (key == LogicalKeyboardKey.channelUp ||
            key == LogicalKeyboardKey.channelDown)) {
      final dir = key == LogicalKeyboardKey.channelUp
          ? ChannelSwitchDirection.next
          : ChannelSwitchDirection.previous;
      final target = _previewTargetFor(dir);
      if (target != null) unawaited(_executeLiveChannelSwitch(target));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.mediaRewind) {
      if (widget.live) {
        if (canSwitchLiveChannelOnDirectionKey(
          live: widget.live,
          liveDelayedByPause: _liveDelayedByPause,
          playingNow: _playingNow,
        )) {
          if (!isRepeat) {
            if (_channelPreviewDirection == ChannelSwitchDirection.previous) {
              final target = _previewTargetFor(ChannelSwitchDirection.previous);
              if (target != null) unawaited(_executeLiveChannelSwitch(target));
            } else {
              _showChannelPreview(ChannelSwitchDirection.previous);
            }
          }
        } else {
          _dismissChannelPreview();
          _queueLiveRelativeSeek(liveDirectionKeySeekDeltaSeconds(forward: false));
        }
      } else {
        _queueRelativeSeek(_rewindStep);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaFastForward) {
      if (widget.live) {
        if (canSwitchLiveChannelOnDirectionKey(
          live: widget.live,
          liveDelayedByPause: _liveDelayedByPause,
          playingNow: _playingNow,
        )) {
          if (!isRepeat) {
            if (_channelPreviewDirection == ChannelSwitchDirection.next) {
              final target = _previewTargetFor(ChannelSwitchDirection.next);
              if (target != null) unawaited(_executeLiveChannelSwitch(target));
            } else {
              _showChannelPreview(ChannelSwitchDirection.next);
            }
          }
        } else {
          _dismissChannelPreview();
          _queueLiveRelativeSeek(liveDirectionKeySeekDeltaSeconds(forward: true));
        }
      } else {
        _queueRelativeSeek(_forwardStep);
      }
      return KeyEventResult.handled;
    }
    if (isRepeat) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (_channelPreviewDirection != null &&
          canSwitchLiveChannelOnDirectionKey(
            live: widget.live,
            liveDelayedByPause: _liveDelayedByPause,
            playingNow: _playingNow,
          ) &&
          key != LogicalKeyboardKey.space &&
          key != LogicalKeyboardKey.mediaPlayPause) {
        final target = _previewTargetFor(_channelPreviewDirection);
        if (target != null) {
          unawaited(_executeLiveChannelSwitch(target));
          return KeyEventResult.handled;
        }
      }
      _togglePlayPauseWithHud();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      if (widget.live) {
        _setLivePlaybackPaused(false);
      } else {
        _userPaused = false;
        _pausedByBackground = false;
        _releasedByBackgroundIdle = false;
        _backgroundPausedAt = null;
        _backgroundIdleReleaseTimer?.cancel();
        _backgroundIdleReleaseTimer = null;
        unawaited(_player.play());
        _showSeekHud(Icons.play_arrow, '再生');
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPause) {
      if (widget.live) {
        _setLivePlaybackPaused(true);
      } else {
        unawaited(_player.pause());
        _showSeekHud(Icons.pause, '一時停止');
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown &&
        widget.live &&
        _canOpenMiniEpg) {
      _openMiniEpg();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info) {
      _openOsd();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final uiMode = ref.watch(uiControlModeProvider);
    ref.watch(autoPipOnBackgroundProvider);
    _syncAutoPipState();
    final mediaSize = MediaQuery.sizeOf(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final isLandscape = mediaSize.width >= mediaSize.height;
    if (uiMode.isTouch && isLandscape != _lastPhysicalLandscape) {
      if (_lastPhysicalLandscape != null) {
        _touchFullscreenOverride = null;
        PlayerSessionFullscreenHandoff.touchFullscreenOverride = null;
        if (!isLandscape) {
          PlayerSessionFullscreenHandoff.touchLandscapeLocked = false;
        }
      }
      _lastPhysicalLandscape = isLandscape;
    }
    final isTouchFullscreen =
        uiMode.isTouch && (_touchFullscreenOverride ?? isLandscape);
    final isTouchSplit = uiMode.isTouch && !isTouchFullscreen;
    if (isTouchSplit != _isTouchSplitActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _isTouchSplitActive = isTouchSplit;
        if (isTouchSplit) {
          _startOsdClockTimer();
          unawaited(_pollMpvBufferProperties());
        } else if (!_osdOpen) {
          _osdClockTimer?.cancel();
          _osdClockTimer = null;
        }
      });
    }
    if (uiMode.isTouch && isTouchFullscreen != _lastAppliedImmersive) {
      _lastAppliedImmersive = isTouchFullscreen;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          SystemChrome.setEnabledSystemUIMode(
            isTouchFullscreen
                ? SystemUiMode.immersiveSticky
                : SystemUiMode.edgeToEdge,
          ),
        );
      });
    }
    final isCompactTouchLandscape =
        uiMode.isTouch && isTouchFullscreen && mediaSize.height < 500;
    final touchHorizontalInset = uiMode.isTouch && isTouchFullscreen
        ? computeTouchLandscapeHorizontalInset(
            viewportSize: mediaSize,
            safePadding: mediaPadding,
          )
        : 0.0;
    final loadingLabel = playerLoadingLabel(
      interrupted: _interrupted,
      hasVideoFrame: _hasVideoFrame,
      playingStarted: _playing,
      playingNow: _playingNow,
      buffering: _buffering,
      resuming: _resuming,
    );
    final canLiveSwitch =
        (widget.live || widget.isChasePlayback) &&
        !_detailOpen &&
        !_interrupted &&
        _error == null &&
        !_switchingChannel &&
        _canSwitchLiveChannel &&
        (widget.isChasePlayback ||
            canSwitchLiveChannelOnDirectionKey(
              live: widget.live,
              liveDelayedByPause: _liveDelayedByPause,
              playingNow: _playingNow,
            ));
    final canTouchSwipeChannels = canLiveSwitch;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_inPipMode && uiMode.isDesktop) {
          unawaited(_togglePip());
          return;
        }
        if (_miniEpgOpen && !_detailOpen) {
          _closeMiniEpg(fromBackKey: true);
          return;
        }
        if (uiMode.isDesktop &&
            _desktopFullscreen &&
            !_detailOpen &&
            !_osdOpen &&
            _channelPreviewDirection == null) {
          unawaited(_setDesktopFullscreen(false));
          return;
        }
        if (_showChaseSuggestionBanner &&
            !_detailOpen &&
            !_osdOpen &&
            _channelPreviewDirection == null &&
            _error == null &&
            !_interrupted &&
            !_switchingChannel &&
            !_conflictHandled) {
          final suppress = _suppressBackPopUntil;
          if (suppress != null && DateTime.now().isBefore(suppress)) {
            return;
          }
          _dismissChaseSuggestionBanner(fromBackKey: true);
          return;
        }
        switch (resolvePlayerBackOutcome(
          detailOpen: _detailOpen,
          osdOpen: _osdOpen,
          channelPreviewOpen: _channelPreviewDirection != null,
          errorOpen: _error != null,
          exitConfirmOpen: _exitConfirmOpen,
          suppressUntil: _suppressBackPopUntil,
        )) {
          case PlayerBackOutcome.suppressed:
            return;
          case PlayerBackOutcome.closeDetail:
            _closeDetail(fromBackKey: true);
            return;
          case PlayerBackOutcome.closeOsd:
            _closeOsd(fromBackKey: true);
            return;
          case PlayerBackOutcome.closeChannelPreview:
            _dismissChannelPreview(fromBackKey: true);
            return;
          case PlayerBackOutcome.confirmExit:
            if (uiMode.isTv) {
              unawaited(_confirmExitPlayback());
            } else {
              unawaited(_exitPlaybackCleanly());
            }
            return;
          case PlayerBackOutcome.popPlayer:
            unawaited(_exitPlaybackCleanly());
            return;
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _switchingChannel
            ? (_switchingChannelMeta != null
                  ? LiveSwitchingChannelOverlay(
                      key: const ValueKey('live_switching_channel_overlay'),
                      meta: _switchingChannelMeta!,
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(color: Colors.white),
                          const SizedBox(height: 16),
                          Text(
                            '${_switchingChannelLabel ?? '録画中のチャンネル'}に切り替えています…',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ))
            : _error != null
            ? Center(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: EdgeInsets.all(
                      widget.live &&
                              (_liveAntennaMonitor != null ||
                                  _antennaMonitorState.phase !=
                                      AntennaMonitorPhase.idle)
                          ? 14
                          : 24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.live &&
                            (_liveAntennaMonitor != null ||
                                _antennaMonitorState.phase !=
                                    AntennaMonitorPhase.idle))
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                size: 26,
                                color: Colors.redAccent,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _errorFromMidStream
                                      ? '視聴を続けられませんでした。'
                                      : '視聴を開始できませんでした。',
                                  key: const ValueKey('player_error_title'),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(color: Colors.white),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          )
                        else ...[
                          const Icon(
                            Icons.error_outline,
                            size: 48,
                            color: Colors.redAccent,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            widget.live
                                ? (_errorFromMidStream
                                      ? '視聴を続けられませんでした。'
                                      : '視聴を開始できませんでした。')
                                : (_errorFromMidStream
                                      ? '再生を続けられませんでした。'
                                      : '再生を開始できませんでした。'),
                            key: const ValueKey('player_error_title'),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: Colors.white),
                            textAlign: TextAlign.center,
                          ),
                        ],
                        const SizedBox(height: 8),
                        if (widget.live &&
                            (_liveAntennaMonitor != null ||
                                _antennaMonitorState.phase !=
                                    AntennaMonitorPhase.idle))
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 660),
                            child: AntennaSignalPanel(
                              state: _antennaMonitorState,
                              compact: true,
                              chartHeight: 88,
                              forceDark: true,
                              channelSubtitle: _activeLiveChannel?.channelName,
                            ),
                          )
                        else if (_diagnosingLiveFailure)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.amberAccent,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    _liveDiagnosisProgress ??
                                        '原因・受信状態を診断しています…',
                                    key: const ValueKey(
                                      'live_failure_diagnosis_progress',
                                    ),
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (_liveDiagnosis != null)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Container(
                              key: const ValueKey('live_failure_diagnosis_box'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: _liveDiagnosis!.cause ==
                                          LiveFailureCause.antennaSignalPoor
                                      ? Colors.amberAccent.withValues(
                                          alpha: 0.75,
                                        )
                                      : Colors.white24,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _liveDiagnosis!.headline,
                                    style: const TextStyle(
                                      color: Colors.amberAccent,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  if (_liveDiagnosis!.measurement != null) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _liveDiagnosis!
                                            .measurement!
                                            .formattedSummary,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                    _liveDiagnosis!.guidance,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          const Text(
                            'nasne との接続やネットワークの状態を確認して、'
                            'もう一度お試しください。',
                            style: TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            if (!_sessionPermanentlyStopped && !_conflictHandled)
                              FilledButton.icon(
                                focusNode: _errorRetryFocusNode,
                                autofocus: true,
                                onPressed: _retryFromStartError,
                                icon: const Icon(Icons.refresh),
                                label: const Text('再試行'),
                              ),
                            if (widget.live &&
                                (widget.onStartLiveAntennaMonitor != null ||
                                    widget.onDiagnoseLiveStartFailure != null) &&
                                !_conflictHandled)
                              OutlinedButton.icon(
                                key: const ValueKey(
                                  'error_recheck_reception_button',
                                ),
                                focusNode: _errorDiagnoseFocusNode,
                                onPressed: widget.onStartLiveAntennaMonitor != null
                                    ? () => unawaited(
                                        _toggleLiveAntennaMonitorFromError(),
                                      )
                                    : (_diagnosingLiveFailure
                                          ? null
                                          : () => unawaited(
                                              _runLiveStartFailureDiagnosis(
                                                refocusDiagnoseButton: true,
                                              ),
                                            )),
                                icon: Icon(
                                  _antennaMonitorState.isActive
                                      ? Icons.stop_circle_outlined
                                      : Icons.settings_input_antenna,
                                ),
                                label: Text(
                                  _antennaMonitorState.isActive
                                      ? '計測を停止'
                                      : '受信状態を再確認',
                                ),
                              ),
                            OutlinedButton.icon(
                              focusNode: _errorBackFocusNode,
                              autofocus:
                                  _sessionPermanentlyStopped ||
                                  _conflictHandled,
                              onPressed: () =>
                                  unawaited(_exitPlaybackCleanly()),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('戻る'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        ExpansionTile(
                          collapsedTextColor: Colors.white70,
                          textColor: Colors.white,
                          iconColor: Colors.white70,
                          collapsedIconColor: Colors.white70,
                          title: const Text('詳細'),
                          children: [
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: Colors.white70),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : ((_inPipMode && !Platform.isIOS) ||
                    (Platform.isIOS &&
                        (_inPipMode || _iosVideoOutputDetached) &&
                        !isTouchSplit))
            ? _buildPipLayout(uiMode)
            : isTouchSplit
            ? _buildTouchSplitLayout(
                loadingLabel: loadingLabel,
                canSwipeChannels: canTouchSwipeChannels,
                iosPipActive:
                    Platform.isIOS && (_inPipMode || _iosVideoOutputDetached),
              )
            : Focus(
                focusNode: _rootFocusNode,
                autofocus: true,
                onKeyEvent: _handleKeyEvent,
                child: MouseRegion(
                  onHover: uiMode.isDesktop ? (_) => _onDesktopHover() : null,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _miniEpgOpen ? () => _closeMiniEpg() : _toggleOsd,
                    onDoubleTap: uiMode.isDesktop
                        ? () => unawaited(_toggleDesktopFullscreen())
                        : null,
                    onHorizontalDragStart:
                        uiMode.isTouch && canTouchSwipeChannels
                        ? (details) {
                            _touchSwipeStartX = details.localPosition.dx;
                            _touchSwipeDeltaX = 0.0;
                          }
                        : null,
                    onHorizontalDragUpdate:
                        uiMode.isTouch && canTouchSwipeChannels
                        ? (details) {
                            _touchSwipeDeltaX += details.delta.dx;
                          }
                        : null,
                    onHorizontalDragEnd:
                        uiMode.isTouch && canTouchSwipeChannels
                        ? (details) {
                            final dir = resolveTouchHorizontalSwipeDirection(
                              dragDeltaX: _touchSwipeDeltaX,
                              primaryVelocity: details.primaryVelocity,
                              startX: _touchSwipeStartX,
                              viewportWidth: mediaSize.width,
                            );
                            if (dir != null) _handleTouchHorizontalSwipe(dir);
                          }
                        : null,
                    onVerticalDragStart:
                        uiMode.isTouch &&
                            _canOpenMiniEpg &&
                            !_miniEpgOpen &&
                            !_detailOpen &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel
                        ? (_) => _touchSwipeDeltaY = 0.0
                        : null,
                    onVerticalDragUpdate:
                        uiMode.isTouch &&
                            _canOpenMiniEpg &&
                            !_miniEpgOpen &&
                            !_detailOpen &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel
                        ? (details) => _touchSwipeDeltaY += details.delta.dy
                        : null,
                    onVerticalDragEnd:
                        uiMode.isTouch &&
                            _canOpenMiniEpg &&
                            !_miniEpgOpen &&
                            !_detailOpen &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel
                        ? (details) {
                            if (isTouchSwipeUpToOpenMiniEpg(
                              dragDeltaY: _touchSwipeDeltaY,
                              primaryVelocity: details.primaryVelocity,
                            )) {
                              _openMiniEpg();
                            }
                          }
                        : null,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Video(
                          controller: _videoController,
                          controls: NoVideoControls,
                          subtitleViewConfiguration:
                              const SubtitleViewConfiguration(visible: false),
                        ),
                        if (_jikkyoOn && !_switchingChannel && _error == null)
                          Positioned.fill(
                            child: JikkyoDanmakuOverlay(
                              controller: _jikkyoOverlayController,
                              settings: ref.watch(jikkyoSettingsProvider),
                              isPlaying:
                                  _playingNow && !_buffering && !_interrupted,
                              playbackRate: widget.live
                                  ? _liveCatchUpRate
                                  : _playbackRate,
                              avoidBottomSubtitles:
                                  (_subtitlesOn &&
                                      _visibleSubtitleCues.isNotEmpty) ||
                                  (ref.watch(superimposeEnabledProvider) &&
                                      _visibleSuperimposeCues.isNotEmpty),
                            ),
                          ),
                        if (_subtitlesOn &&
                            _visibleSubtitleCues.isNotEmpty &&
                            !_switchingChannel &&
                            _error == null)
                          PlayerSubtitleOverlay(
                            settings: ref.watch(subtitleSettingsProvider),
                            cues: _visibleSubtitleCues,
                            bottomSafePadding: _osdOpen
                                ? (widget.live ? 250.0 : 176.0)
                                : (_seekHudVisible ? 116.0 : 24.0),
                          ),
                        if (ref.watch(superimposeEnabledProvider) &&
                            _visibleSuperimposeCues.isNotEmpty &&
                            !_switchingChannel &&
                            _error == null)
                          PlayerSubtitleOverlay(
                            settings: ref.watch(subtitleSettingsProvider),
                            cues: _visibleSuperimposeCues,
                            bottomSafePadding: _osdOpen
                                ? (widget.live ? 250.0 : 176.0)
                                : (_seekHudVisible ? 116.0 : 24.0),
                          ),
                        if (!_conflictHandled &&
                            (loadingLabel != null ||
                                (!_interrupted &&
                                    (_isPreBuffering ||
                                        _isAnyEnforcedBufferTopUp))))
                          _buildLoadingOverlay(loadingLabel ?? '読み込み中…'),
                        if (_hudText != null && !_osdOpen) _buildStatusHud(),
                        if (shouldShowPlayerCornerNotice(
                          cornerRecordingNotice: _cornerRecordingNotice,
                          customCornerNoticeText: _customCornerNoticeText,
                          osdOpen: _osdOpen,
                          detailOpen: _detailOpen,
                          interrupted: _interrupted,
                          error: _error,
                          switchingChannel: _switchingChannel,
                        ))
                          PlayerCornerNotice(
                            customText: _customCornerNoticeText,
                            recordingNotice: _cornerRecordingNotice,
                          ),
                        if (_proxyReconnecting &&
                            _initialPlaybackStarted &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel)
                          _buildReconnectPill(
                            belowCornerNotice: shouldShowPlayerCornerNotice(
                              cornerRecordingNotice: _cornerRecordingNotice,
                              customCornerNoticeText: _customCornerNoticeText,
                              osdOpen: _osdOpen,
                              detailOpen: _detailOpen,
                              interrupted: _interrupted,
                              error: _error,
                              switchingChannel: _switchingChannel,
                            ),
                          ),
                        if (uiMode.isDesktop && canLiveSwitch)
                          DesktopChannelEdgeZones(
                            enabled: true,
                            hasPrevious:
                                _previewTargetFor(
                                  ChannelSwitchDirection.previous,
                                ) !=
                                null,
                            hasNext:
                                _previewTargetFor(
                                  ChannelSwitchDirection.next,
                                ) !=
                                null,
                            onHoverDirection: (dir) {
                              if (dir != null) {
                                _onDesktopEdgeHoverEnter(dir);
                              } else {
                                _onDesktopEdgeHoverExit();
                              }
                            },
                            onClickDirection: _showChannelPreview,
                          ),
                        if ((uiMode.isDesktop && canLiveSwitch) ||
                            canTouchSwipeChannels)
                          ..._buildChannelSwitchPreviewCards(
                            horizontalInset: touchHorizontalInset,
                          ),
                        if (_seekHudVisible && !_osdOpen) _buildSeekHud(),
                        if (shouldShowPausedCenterIndicator(
                          initialPlaybackStarted: _initialPlaybackStarted,
                          playingNow: _playingNow,
                          userPaused: _userPaused,
                          pausedByBackground: _pausedByBackground,
                          osdOpen: _osdOpen,
                          detailOpen: _detailOpen,
                          interrupted: _interrupted,
                          hasError: _error != null,
                          switchingChannel: _switchingChannel,
                          preBuffering: _isPreBuffering,
                          osdBufferToppingUp: _isAnyEnforcedBufferTopUp,
                          inPipMode: _inPipMode,
                          miniEpgOpen: _miniEpgOpen,
                        ))
                          PlayerPausedCenterIndicator(
                            compact: isCompactTouchLandscape,
                            uiMode: uiMode,
                            onResume: () {
                              if (widget.live) {
                                _setLivePlaybackPaused(false);
                              } else {
                                _togglePlayPauseWithHud();
                              }
                            },
                          ),
                        if (!uiMode.isTv &&
                            _osdOpen &&
                            !_detailOpen &&
                            !_interrupted &&
                            _error == null)
                          PlayerCenterTransportOverlay(
                            visible: true,
                            compact: isCompactTouchLandscape,
                            isPlaying: _playingNow,
                            canSeekBackward: true,
                            canSeekForward:
                                !widget.live || _liveDelayedByPause,
                            onRewind: () {
                              if (widget.live) {
                                _queueLiveRelativeSeek(
                                  liveDirectionKeySeekDeltaSeconds(
                                    forward: false,
                                  ),
                                );
                              } else {
                                _queueRelativeSeek(_rewindStep);
                              }
                              _resetOsdTimer();
                            },
                            onTogglePlayPause: () {
                              _togglePlayPauseWithHud();
                              _resetOsdTimer();
                            },
                            onForward: () {
                              if (widget.live) {
                                _queueLiveRelativeSeek(
                                  liveDirectionKeySeekDeltaSeconds(
                                    forward: true,
                                  ),
                                );
                              } else {
                                _queueRelativeSeek(_forwardStep);
                              }
                              _resetOsdTimer();
                            },
                          ),
                        if (!uiMode.isTv &&
                            !isCompactTouchLandscape &&
                            !_detailOpen &&
                            (_osdOpen ||
                                _osdFadeController.status !=
                                    AnimationStatus.dismissed))
                          Positioned(
                            top: mediaPadding.top + 14,
                            left: touchHorizontalInset + 18,
                            child: IgnorePointer(
                              ignoring: !_osdOpen,
                              child: MouseRegion(
                                onEnter: uiMode.isDesktop
                                    ? (_) {
                                        _pointerOverControls = true;
                                        _osdTimer?.cancel();
                                      }
                                    : null,
                                onExit: uiMode.isDesktop
                                    ? (_) {
                                        _pointerOverControls = false;
                                        _resetOsdTimer();
                                      }
                                    : null,
                                child: FadeTransition(
                                  opacity: _osdFadeAnimation,
                                  child: FilledButton.tonalIcon(
                                    key: const ValueKey(
                                      'player_top_back_button',
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.black.withValues(
                                        alpha: 0.62,
                                      ),
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(
                                        color: Colors.white24,
                                      ),
                                    ),
                                    onPressed: () =>
                                        unawaited(_exitPlaybackCleanly()),
                                    icon: const Icon(
                                      Icons.arrow_back,
                                      size: 18,
                                    ),
                                    label: const Text('戻る'),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (_osdOpen ||
                            _osdFadeController.status !=
                                AnimationStatus.dismissed) ...[
                          if (!_detailOpen)
                            uiMode.isTv
                                ? _buildOsdClockOverlay()
                                : isCompactTouchLandscape
                                ? _buildOsdClockOverlay(
                                    top: mediaPadding.top + 56,
                                    left: touchHorizontalInset + 12,
                                    fontSize: 26,
                                  )
                                : _buildOsdClockOverlay(
                                    top: mediaPadding.top + 62,
                                    left: touchHorizontalInset + 18,
                                    fontSize: 40,
                                  ),
                          if (uiMode.isTv)
                            _buildRemoteOsd()
                          else if (isCompactTouchLandscape) ...[
                            if (!_detailOpen)
                              _buildCompactTouchLandscapeTopBar(
                                topSafePadding: mediaPadding.top,
                                horizontalInset: touchHorizontalInset,
                              ),
                            _buildCompactTouchLandscapeOsd(
                              bottomSafePadding: mediaPadding.bottom,
                              horizontalInset: touchHorizontalInset,
                            ),
                          ] else
                            _buildMultiplatformFullscreenOsd(
                              isDesktop: uiMode.isDesktop,
                              horizontalInset: touchHorizontalInset,
                            ),
                        ],
                        if (_shouldRenderMiniEpgStrip &&
                            !_detailOpen &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel) ...[
                          if (_miniEpgOpen && !uiMode.isTv)
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: () => _closeMiniEpg(),
                              ),
                            ),
                          Positioned(
                            left: touchHorizontalInset,
                            right: touchHorizontalInset,
                            bottom: mediaPadding.bottom,
                            child: _buildAnimatedLiveMiniEpgStrip(
                              compact: false,
                            ),
                          ),
                        ],
                        if (_detailOpen && _hasProgramDetail)
                          Positioned(
                            top: 20,
                            left: touchHorizontalInset > 0
                                ? touchHorizontalInset + 16
                                : 28,
                            right: touchHorizontalInset > 0
                                ? touchHorizontalInset + 16
                                : 28,
                            child: Builder(
                              builder: (_) {
                                if (!widget.live) {
                                  return ProgramDetailOverlayPanel(
                                    title:
                                        widget.programDetailTitle ??
                                        widget.title,
                                    meta: widget.programDetailMeta,
                                    body: widget.programDetailBody!,
                                    scrollController: _detailScrollController,
                                    focusNode: _detailFocusNode,
                                    uiMode: uiMode,
                                    onClose: () =>
                                        _closeDetail(fromBackKey: true),
                                    onScrollDelta: _scrollDetailBy,
                                  );
                                }
                                final opened = _openedLiveDetail;
                                final detailBody =
                                    (_liveDetailLoading &&
                                        !(opened?.hasBody ?? false))
                                    ? '番組詳細を読み込み中…'
                                    : ((opened?.hasBody ?? false)
                                          ? opened!.body!
                                          : '番組詳細情報はありません');
                                return ProgramDetailOverlayPanel(
                                  title:
                                      opened?.title ??
                                      widget.programDetailTitle ??
                                      widget.title,
                                  meta: opened != null
                                      ? opened.meta
                                      : widget.programDetailMeta,
                                  body: detailBody,
                                  scrollController: _detailScrollController,
                                  focusNode: _detailFocusNode,
                                  uiMode: uiMode,
                                  onClose: () =>
                                      _closeDetail(fromBackKey: true),
                                  onScrollDelta: _scrollDetailBy,
                                );
                              },
                            ),
                          ),
                        if (_interrupted &&
                            !_conflictHandled &&
                            !_switchingChannel)
                          _buildInterruptionBanner(),
                        if (_showChaseSuggestionBanner &&
                            !_osdOpen &&
                            !_detailOpen &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel &&
                            !_conflictHandled)
                          _buildChaseSuggestionCard(),
                        if (_currentNextEpisodeCountdown().visible &&
                            !_osdOpen &&
                            !_detailOpen &&
                            !_seekHudVisible &&
                            !_switchingChannel)
                          _buildNextEpisodeCountdownCard(
                            _currentNextEpisodeCountdown().remainingSeconds,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildPipLayout(UiControlMode uiMode) {
    if (Platform.isIOS && (_inPipMode || _iosVideoOutputDetached)) {
      return SafeArea(
        child: Container(
          key: const ValueKey('player_pip_surface'),
          color: Colors.black,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.picture_in_picture_alt,
                color: Colors.white70,
                size: 48,
              ),
              const SizedBox(height: 12),
              const Text(
                'ピクチャ イン ピクチャで再生中',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('player_pip_exit_button'),
                onPressed: () => unawaited(_togglePip()),
                icon: const Icon(Icons.open_in_full),
                label: const Text('通常表示に戻す'),
              ),
            ],
          ),
        ),
      );
    }
    final nasukaEnabled = ref.watch(homeAssistantProvider).enabled;
    final videoSurface = Stack(
      fit: StackFit.expand,
      children: [
        Video(
          controller: _videoController,
          controls: NoVideoControls,
          subtitleViewConfiguration: const SubtitleViewConfiguration(
            visible: false,
          ),
        ),
        if (_jikkyoOn && !_switchingChannel && _error == null)
          Positioned.fill(
            child: JikkyoDanmakuOverlay(
              controller: _jikkyoOverlayController,
              settings: ref.watch(jikkyoSettingsProvider),
              isPlaying: _playingNow && !_buffering && !_interrupted,
              playbackRate: widget.live ? _liveCatchUpRate : _playbackRate,
              avoidBottomSubtitles:
                  (_subtitlesOn && _visibleSubtitleCues.isNotEmpty) ||
                  (ref.watch(superimposeEnabledProvider) &&
                      _visibleSuperimposeCues.isNotEmpty),
            ),
          ),
        if (_subtitlesOn &&
            _visibleSubtitleCues.isNotEmpty &&
            !_switchingChannel &&
            _error == null)
          PlayerSubtitleOverlay(
            settings: ref.watch(subtitleSettingsProvider),
            cues: _visibleSubtitleCues,
            bottomSafePadding: 8.0,
            minFontSize: 9.0,
          ),
        if (ref.watch(superimposeEnabledProvider) &&
            _visibleSuperimposeCues.isNotEmpty &&
            !_switchingChannel &&
            _error == null)
          PlayerSubtitleOverlay(
            settings: ref.watch(subtitleSettingsProvider),
            cues: _visibleSuperimposeCues,
            bottomSafePadding: 8.0,
            minFontSize: 9.0,
          ),
      ],
    );

    final stack = Stack(
      key: const ValueKey('player_pip_surface'),
      fit: StackFit.expand,
      children: [
        if (nasukaEnabled)
          NasukaPipFrame(
            key: const ValueKey('nasuka_pip_frame'),
            videoChild: videoSurface,
          )
        else
          videoSurface,
        if (uiMode.isDesktop && _desktopPipHover) ...[
          Positioned(
            top: 8,
            right: 8,
            child: Material(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(20),
              child: IconButton(
                key: const ValueKey('player_pip_exit_button'),
                icon: const Icon(
                  Icons.open_in_full,
                  color: Colors.white,
                  size: 18,
                ),
                tooltip: '元に戻す',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(_togglePip()),
              ),
            ),
          ),
          Center(
            child: Material(
              color: Colors.black.withValues(alpha: 0.68),
              shape: const CircleBorder(),
              child: IconButton(
                key: const ValueKey('player_pip_play_pause_button'),
                icon: Icon(
                  _playingNow ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                  size: 28,
                ),
                tooltip: _playingNow ? '一時停止' : '再生',
                onPressed: _togglePlayPauseWithHud,
              ),
            ),
          ),
        ],
      ],
    );
    if (!uiMode.isDesktop) return stack;
    return Focus(
      focusNode: _rootFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: MouseRegion(
        onEnter: (_) => setState(() => _desktopPipHover = true),
        onExit: (_) => setState(() => _desktopPipHover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () => unawaited(_togglePip()),
          child: stack,
        ),
      ),
    );
  }

  Widget _buildTouchSplitLayout({
    required String? loadingLabel,
    required bool canSwipeChannels,
    bool iosPipActive = false,
  }) {
    final mediaSize = MediaQuery.sizeOf(context);
    final isLandscape = mediaSize.width >= mediaSize.height;
    final isSideBySide = mediaSize.width >= 760 && isLandscape;
    final isPhonePortrait = !isLandscape && mediaSize.shortestSide < 600;
    final compactPanelWidth = isSideBySide || mediaSize.width < 600;
    final videoSurface = iosPipActive
        ? Container(
            key: const ValueKey('player_pip_surface'),
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.picture_in_picture_alt,
                        color: Colors.white70,
                        size: 32,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'ピクチャ イン ピクチャで再生中',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        key: const ValueKey('player_pip_exit_button'),
                        onPressed: () => unawaited(_togglePip()),
                        icon: const Icon(Icons.open_in_full, size: 18),
                        label: const Text('通常表示に戻す'),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: CircleAvatar(
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      key: const ValueKey('touch_portrait_back_button'),
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      tooltip: '戻る',
                      onPressed: () => unawaited(_exitPlaybackCleanly()),
                    ),
                  ),
                ),
              ],
            ),
          )
        : Container(
            color: Colors.black,
            child: LayoutBuilder(
        builder: (context, constraints) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _miniEpgOpen
              ? () => _closeMiniEpg()
              : _toggleTouchPortraitOverlay,
          onHorizontalDragStart: canSwipeChannels
              ? (details) {
                  _touchSwipeStartX = details.localPosition.dx;
                  _touchSwipeDeltaX = 0.0;
                }
              : null,
          onHorizontalDragUpdate: canSwipeChannels
              ? (details) {
                  _touchSwipeDeltaX += details.delta.dx;
                }
              : null,
          onHorizontalDragEnd: canSwipeChannels
              ? (details) {
                  final dir = resolveTouchHorizontalSwipeDirection(
                    dragDeltaX: _touchSwipeDeltaX,
                    primaryVelocity: details.primaryVelocity,
                    startX: _touchSwipeStartX,
                    viewportWidth: constraints.maxWidth,
                  );
                  if (dir != null) _handleTouchHorizontalSwipe(dir);
                }
              : null,
          onVerticalDragStart: _canOpenMiniEpg && !_miniEpgOpen
              ? (_) => _touchSwipeDeltaY = 0.0
              : null,
          onVerticalDragUpdate: _canOpenMiniEpg && !_miniEpgOpen
              ? (details) => _touchSwipeDeltaY += details.delta.dy
              : null,
          onVerticalDragEnd: _canOpenMiniEpg && !_miniEpgOpen
              ? (details) {
                  if (isTouchSwipeUpToOpenMiniEpg(
                    dragDeltaY: _touchSwipeDeltaY,
                    primaryVelocity: details.primaryVelocity,
                  )) {
                    _openMiniEpg();
                  }
                }
              : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                controller: _videoController,
                controls: NoVideoControls,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  visible: false,
                ),
              ),
              if (_jikkyoOn && !_switchingChannel && _error == null)
                Positioned.fill(
                  child: JikkyoDanmakuOverlay(
                    controller: _jikkyoOverlayController,
                    settings: ref.watch(jikkyoSettingsProvider),
                    isPlaying: _playingNow && !_buffering && !_interrupted,
                    playbackRate: widget.live
                        ? _liveCatchUpRate
                        : _playbackRate,
                    avoidBottomSubtitles:
                        (_subtitlesOn && _visibleSubtitleCues.isNotEmpty) ||
                        (ref.watch(superimposeEnabledProvider) &&
                            _visibleSuperimposeCues.isNotEmpty),
                  ),
                ),
              if (_subtitlesOn &&
                  _visibleSubtitleCues.isNotEmpty &&
                  !_switchingChannel &&
                  _error == null)
                PlayerSubtitleOverlay(
                  settings: ref.watch(subtitleSettingsProvider),
                  cues: _visibleSubtitleCues,
                  bottomSafePadding: 12.0,
                  minFontSize: 10.0,
                ),
              if (ref.watch(superimposeEnabledProvider) &&
                  _visibleSuperimposeCues.isNotEmpty &&
                  !_switchingChannel &&
                  _error == null)
                PlayerSubtitleOverlay(
                  settings: ref.watch(subtitleSettingsProvider),
                  cues: _visibleSuperimposeCues,
                  bottomSafePadding: 12.0,
                  minFontSize: 10.0,
                ),
              if (!_conflictHandled &&
                  (loadingLabel != null ||
                      (!_interrupted &&
                          (_isPreBuffering || _isAnyEnforcedBufferTopUp))))
                _buildLoadingOverlay(loadingLabel ?? '読み込み中…'),
              if (_hudText != null) _buildStatusHud(),
              if (shouldShowPlayerCornerNotice(
                cornerRecordingNotice: _cornerRecordingNotice,
                customCornerNoticeText: _customCornerNoticeText,
                osdOpen: false,
                detailOpen: false,
                interrupted: _interrupted,
                error: _error,
                switchingChannel: _switchingChannel,
              ))
                PlayerCornerNotice(
                  customText: _customCornerNoticeText,
                  recordingNotice: _cornerRecordingNotice,
                ),
              if (_proxyReconnecting &&
                  _initialPlaybackStarted &&
                  !_interrupted &&
                  _error == null &&
                  !_switchingChannel)
                _buildReconnectPill(
                  belowCornerNotice: shouldShowPlayerCornerNotice(
                    cornerRecordingNotice: _cornerRecordingNotice,
                    customCornerNoticeText: _customCornerNoticeText,
                    osdOpen: false,
                    detailOpen: false,
                    interrupted: _interrupted,
                    error: _error,
                    switchingChannel: _switchingChannel,
                  ),
                ),
              if (canSwipeChannels) ..._buildChannelSwitchPreviewCards(),
              if (_touchPortraitOverlayOpen &&
                  !_interrupted &&
                  _error == null) ...[
                Positioned(
                  top: 8,
                  left: 8,
                  child: CircleAvatar(
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      key: const ValueKey('touch_portrait_back_button'),
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      tooltip: '戻る',
                      onPressed: () => unawaited(_exitPlaybackCleanly()),
                    ),
                  ),
                ),
                if (isPhonePortrait)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: TouchPortraitTopRightOverlayBar(
                      key: const ValueKey('touch_portrait_top_right_overlay_bar'),
                      showSubtitles: canToggleSubtitles(
                        _realSubtitleTracks.length,
                      ),
                      subtitlesOn: _subtitlesOn,
                      onToggleSubtitles: () {
                        _toggleSubtitles();
                        _resetTouchPortraitOverlayTimer();
                      },
                      showAudio: canSwitchAudio(_realAudioTracks.length),
                      subAudioSelected: _selectedAudioIndex > 0,
                      audioTooltip: audioTrackLabel(_selectedAudioIndex),
                      onCycleAudio: () {
                        _cycleAudioTrack();
                        _resetTouchPortraitOverlayTimer();
                      },
                      jikkyoOn: _jikkyoOn,
                      onToggleJikkyo: () {
                        _toggleJikkyo();
                        _resetTouchPortraitOverlayTimer();
                      },
                    ),
                  ),
                PlayerCenterTransportOverlay(
                  visible: true,
                  compact: true,
                  isPlaying: _playingNow,
                  canSeekBackward: true,
                  canSeekForward: !widget.live || _liveDelayedByPause,
                  onRewind: () {
                    if (widget.live) {
                      _queueLiveRelativeSeek(
                        liveDirectionKeySeekDeltaSeconds(forward: false),
                      );
                    } else {
                      _queueRelativeSeek(_rewindStep);
                    }
                    _resetTouchPortraitOverlayTimer();
                  },
                  onTogglePlayPause: () {
                    _togglePlayPauseWithHud();
                    _resetTouchPortraitOverlayTimer();
                  },
                  onForward: () {
                    if (widget.live) {
                      _queueLiveRelativeSeek(
                        liveDirectionKeySeekDeltaSeconds(forward: true),
                      );
                    } else {
                      _queueRelativeSeek(_forwardStep);
                    }
                    _resetTouchPortraitOverlayTimer();
                  },
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: TouchPortraitBottomOverlayBar(
                    key: const ValueKey('touch_portrait_bottom_overlay_bar'),
                    volume: ref.watch(playerVolumeProvider),
                    muted: ref.watch(playerMutedProvider),
                    sliderWidth: constraints.maxWidth < 400 ? 84.0 : 108.0,
                    showMiniEpg: _canOpenMiniEpg,
                    miniEpgActive: _miniEpgOpen,
                    onToggleMiniEpg: () {
                      _toggleMiniEpg();
                      _resetTouchPortraitOverlayTimer();
                    },
                    showPip: _pipSupported,
                    pipActive: _inPipMode,
                    onInteract: _resetTouchPortraitOverlayTimer,
                    onToggleMute: _togglePlayerMute,
                    onVolumeChanged: _setPlayerVolume,
                    onTogglePip: () => unawaited(_togglePip()),
                    onEnterFullscreen: () => _toggleTouchFullscreen(false),
                  ),
                ),
              ],
              if (shouldShowPausedCenterIndicator(
                initialPlaybackStarted: _initialPlaybackStarted,
                playingNow: _playingNow,
                userPaused: _userPaused,
                pausedByBackground: _pausedByBackground,
                osdOpen: _touchPortraitOverlayOpen,
                detailOpen: _detailOpen,
                interrupted: _interrupted,
                hasError: _error != null,
                switchingChannel: _switchingChannel,
                preBuffering: _isPreBuffering,
                osdBufferToppingUp: _isAnyEnforcedBufferTopUp,
                inPipMode: _inPipMode,
                miniEpgOpen: _miniEpgOpen,
              ))
                PlayerPausedCenterIndicator(
                  compact: true,
                  uiMode: _uiMode,
                  onResume: () {
                    if (widget.live) {
                      _setLivePlaybackPaused(false);
                    } else {
                      _togglePlayPauseWithHud();
                    }
                  },
                ),
              if (_interrupted && !_conflictHandled && !_switchingChannel)
                _buildInterruptionBanner(),
              if (_showChaseSuggestionBanner &&
                  !_osdOpen &&
                  !_detailOpen &&
                  !_interrupted &&
                  _error == null &&
                  !_switchingChannel &&
                  !_conflictHandled)
                _buildChaseSuggestionCard(),
              if (_currentNextEpisodeCountdown().visible && !_switchingChannel)
                _buildNextEpisodeCountdownCard(
                  _currentNextEpisodeCountdown().remainingSeconds,
                ),
            ],
          ),
        ),
      ),
    );
    final rawOsdPanel = _buildTouchSplitPanel(
      compactWidth: compactPanelWidth,
      hideTopRightMappedButtons: isPhonePortrait,
    );
    final osdPanel = _miniEpgOpen
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _closeMiniEpg(),
            child: IgnorePointer(child: rawOsdPanel),
          )
        : rawOsdPanel;
    return SafeArea(
      child: isSideBySide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    color: Colors.black,
                    child: Column(
                      children: [
                        Expanded(
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: videoSurface,
                            ),
                          ),
                        ),
                        if (_shouldRenderMiniEpgStrip &&
                            !_interrupted &&
                            _error == null &&
                            !_switchingChannel)
                          _buildAnimatedLiveMiniEpgStrip(
                            compact: true,
                            sizeTransition: true,
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: 360, child: osdPanel),
              ],
            )
          : Column(
              children: [
                AspectRatio(aspectRatio: 16 / 9, child: videoSurface),
                if (_shouldRenderMiniEpgStrip &&
                    !_interrupted &&
                    _error == null &&
                    !_switchingChannel)
                  _buildAnimatedLiveMiniEpgStrip(
                    compact: true,
                    sizeTransition: true,
                  ),
                Expanded(child: osdPanel),
              ],
            ),
    );
  }

  Widget _buildTouchSplitPanel({
    required bool compactWidth,
    bool hideTopRightMappedButtons = false,
  }) {
    final activeChannel = widget.live ? _activeLiveChannel : null;
    final liveStatus = widget.live
        ? liveStatusPresentation(
            liveDelayedByPause: _liveDelayedByPause,
            liveCatchUpRate: _liveCatchUpRate,
            isPaused: !_playingNow || _livePausedAt != null,
            isRewoundPlayback: _liveRewoundByUser,
          )
        : null;
    final now = _now();
    final ResolvedProgramDetail? portraitDetail;
    if (!widget.live) {
      portraitDetail = _hasProgramDetail
          ? ResolvedProgramDetail(
              title: widget.programDetailTitle ?? widget.title,
              meta: widget.programDetailMeta,
              body: widget.programDetailBody,
            )
          : null;
    } else if (activeChannel != null) {
      portraitDetail = _resolveLiveDetailSnapshot(
        activeChannel,
        _effectiveLivePlaybackClock(now),
      );
    } else {
      portraitDetail = null;
    }

    return Container(
      key: const ValueKey('touch_portrait_osd_panel'),
      width: double.infinity,
      color: const Color(0xFF101318),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildOsdHeaderRow(
              liveStatus: liveStatus,
              compactWidth: compactWidth,
            ),
            if (widget.live &&
                (_activeLiveChannel != null || _liveDelayedByPause)) ...[
              const SizedBox(height: 8),
              _buildLiveOsdProgramSection(
                accentColor: liveStatus?.barColor ?? Colors.lightBlueAccent,
                interactive: true,
                compactWidth: compactWidth,
              ),
            ] else if (!widget.live) ...[
              if ((widget.recordedChannelName != null &&
                      widget.recordedChannelName!.trim().isNotEmpty) ||
                  (widget.recordedBroadcastTimeRange != null &&
                      widget.recordedBroadcastTimeRange!
                          .trim()
                          .isNotEmpty)) ...[
                const SizedBox(height: 6),
                RecordedOsdProgramSection(
                  programTitle: widget.title,
                  broadcastTimeRange: widget.recordedBroadcastTimeRange,
                  compactWidth: compactWidth,
                ),
              ],
              const SizedBox(height: 8),
              _buildSeekBarSection(
                isSeekingPreview: false,
                interactive: true,
              ),
            ],
            if (_jikkyoOn) ...[
              const SizedBox(height: 8),
              _buildJikkyoOsdStatusRow(),
            ],
            const SizedBox(height: 10),
            Builder(
              builder: (context) {
                final splitButtons = _buildOsdButtonsList(
                  tvMode: false,
                  includeCloseButton: false,
                  includeDetailButton: false,
                  includeTransportButtons: false,
                  includePipButton: false,
                  includeAudioButton: !hideTopRightMappedButtons,
                  includeSubtitleButton: !hideTopRightMappedButtons,
                  includeJikkyoToggleButton: !hideTopRightMappedButtons,
                  compact: compactWidth,
                );
                if (compactWidth) {
                  return _buildCompactTwoColumnButtonGrid(splitButtons);
                }
                return Wrap(spacing: 8, runSpacing: 8, children: splitButtons);
              },
            ),
            if (portraitDetail != null) ...[
              const SizedBox(height: 16),
              const Divider(color: Colors.white24),
              const SizedBox(height: 8),
              Text(
                '番組詳細',
                style: appDetailHeadingTextStyle(
                  const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
              const SizedBox(height: 6),
              if (portraitDetail.meta != null &&
                  portraitDetail.meta!.trim().isNotEmpty) ...[
                Text(
                  portraitDetail.meta!,
                  style: appDateTimeTextStyle(
                    const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (portraitDetail.hasBody)
                Text(
                  portraitDetail.body!,
                  style: appDetailBodyTextStyle(
                    const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.5,
                    ),
                  ),
                )
              else
                const Text(
                  '番組詳細情報はありません',
                  style: TextStyle(color: Colors.white54, fontSize: 13),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCompactTwoColumnButtonGrid(List<Widget> buttons) {
    final rows = <Widget>[];
    for (var i = 0; i < buttons.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 8));
      final left = buttons[i];
      final right = i + 1 < buttons.length
          ? buttons[i + 1]
          : const SizedBox.shrink();
      rows.add(
        Row(
          children: [
            Expanded(child: left),
            const SizedBox(width: 8),
            Expanded(child: right),
          ],
        ),
      );
    }
    return Column(
      key: const ValueKey('touch_split_compact_button_grid'),
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }

  Widget _buildChaseSuggestionCard() {
    final hint = _uiMode.isTv
        ? '左右キーで選択・決定 / 戻るで閉じる'
        : '操作を選択するか閉じてください';
    return Positioned(
      left: 24,
      bottom: 24,
      child: Container(
        width: 380,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.amberAccent, width: 1.5),
          boxShadow: const [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.history, color: Colors.amberAccent, size: 18),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '受信・回線が不安定です',
                      style: TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '回線の途切れが原因の場合、裏録画の「録画タイムシフト」に切り替えると欠けずに補充できます（※アンテナ受信不良時は録画側も途切れます）。',
                style: TextStyle(color: Colors.white, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                hint,
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    key: const ValueKey('chase_suggest_dismiss_button'),
                    focusNode: _chaseSuggestDismissFocusNode,
                    style: ButtonStyle(
                      foregroundColor: const WidgetStatePropertyAll(
                        Colors.white,
                      ),
                      backgroundColor: WidgetStateProperty.resolveWith((states) {
                        if (states.contains(WidgetState.focused)) {
                          return Colors.white.withValues(alpha: 0.22);
                        }
                        return Colors.transparent;
                      }),
                      side: WidgetStateProperty.resolveWith((states) {
                        if (states.contains(WidgetState.focused)) {
                          return const BorderSide(
                            color: Colors.amberAccent,
                            width: 2.5,
                          );
                        }
                        return const BorderSide(color: Colors.white54);
                      }),
                    ),
                    onPressed: _dismissChaseSuggestionBanner,
                    child: const Text('このまま続ける'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const ValueKey('chase_suggest_switch_button'),
                    focusNode: _chaseSuggestSwitchFocusNode,
                    autofocus: _uiMode.isTv,
                    style: ButtonStyle(
                      side: WidgetStateProperty.resolveWith((states) {
                        if (states.contains(WidgetState.focused)) {
                          return const BorderSide(
                            color: Colors.white,
                            width: 2.5,
                          );
                        }
                        return BorderSide.none;
                      }),
                    ),
                    onPressed: _triggerChaseSuggestionSwitch,
                    icon: const Icon(Icons.history, size: 18),
                    label: const Text('切り替える'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNextEpisodeCountdownCard(int remainingSeconds) {
    return Positioned(
      right: 28,
      bottom: 28,
      child: Container(
        width: 340,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.lightBlueAccent, width: 1.5),
          boxShadow: const [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.skip_next,
                    color: Colors.lightBlueAccent,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '次のエピソード（あと $remainingSeconds秒）',
                    style: appDateTimeTextStyle(
                      const TextStyle(
                        color: Colors.lightBlueAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              BroadcastTitleLine(
                rawTitle: widget.nextEpisodeTitle ?? '次の話',
                maxLines: 2,
                darkSurface: true,
                badgeScale: 1.0,
                maxAttributeBadges: 3,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '下キーでボタン操作 / 戻るでキャンセル',
                style: TextStyle(color: Colors.white60, fontSize: 11),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    focusNode: _nextCancelFocusNode,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: () {
                      setState(() => _nextEpisodeDismissed = true);
                      _rootFocusNode.requestFocus();
                    },
                    child: const Text('キャンセル'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    focusNode: _nextPlayNowFocusNode,
                    onPressed: () => unawaited(_executePlayNextEpisode()),
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('今すぐ再生'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatShortDurationSeconds(int seconds) {
    if (seconds <= 0) return '0秒';
    final min = seconds ~/ 60;
    final sec = seconds % 60;
    if (min > 0 && sec > 0) return '$min分$sec秒';
    if (min > 0) return '$min分';
    return '$sec秒';
  }

  Widget _buildReconnectPill({required bool belowCornerNotice}) {
    final aheadSec = math.max(_bufferedAheadSeconds, _bufferDeltaSeconds).floor();
    final showRemainingBuffer = _playingNow && !_buffering && aheadSec >= 1;
    final baseLabel = widget.live ? '映像を再接続中…' : '再接続中…';
    final label = showRemainingBuffer
        ? '$baseLabel（バッファ残 ${_formatShortDurationSeconds(aheadSec)}）'
        : baseLabel;
    return Positioned(
      top: belowCornerNotice ? 52 : 16,
      right: 20,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xCC262218),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.amberAccent.withValues(alpha: 0.7),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.sync, size: 13, color: Colors.amberAccent),
              const SizedBox(width: 5),
              Text(
                label,
                style: appDateTimeTextStyle(
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingOverlay(String fallbackLabel) {
    final targetSeconds = _osdBufferToppingUp
        ? _osdBufferTopUpTargetSeconds
        : ((_rebufferRecoveryToppingUp ||
                  _rebufferRecoveryActiveTargetSeconds > 0)
              ? _rebufferRecoveryActiveTargetSeconds
              : (_initialPlaybackStarted
                    ? _activeRebufferWaitSeconds
                    : _activePreBufferWaitSeconds));
    final currentSeconds = _isAnyEnforcedBufferTopUp
        ? _currentRebufferRecoverySeconds(targetSeconds)
        : _effectiveLoadingCurrentSeconds;
    final spec = liveLoadingOverlaySpec(
      isLive: widget.live,
      isPreBuffering:
          _isPreBuffering ||
          _isAnyEnforcedBufferTopUp ||
          (!widget.live && _buffering && targetSeconds > 5),
      targetSeconds: targetSeconds,
      currentSeconds: currentSeconds,
      bufferingPercentage: _bufferingPercentage,
      fallbackLabel: fallbackLabel,
      isTopUp: _osdBufferToppingUp,
    );
    final nasukaEnabled = ref.watch(homeAssistantProvider).enabled;
    final progressColor = resolveSeekProgressBarColor(
      isChasePlayback: widget.isChasePlayback,
    );
    final compactLoading = MediaQuery.sizeOf(context).shortestSide < 520;
    return IgnorePointer(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (nasukaEnabled)
              NasukaLoadingCompanion(
                key: const ValueKey('nasuka_loading_companion'),
                isBuffering: spec.showProgressBar || _buffering,
                isChasePlayback: widget.isChasePlayback,
                compact: compactLoading,
              ),
            DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          spec.caption,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                    if (spec.showProgressBar) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: 220,
                        child: LinearProgressIndicator(
                          value: spec.progress,
                          backgroundColor: Colors.white24,
                          color: progressColor,
                          minHeight: 5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBufferBadge() {
    final plan = _bufferPlan;
    final aheadSec = _lastBufferBadgeUpdatedAt != null
        ? _displayedBufferAheadSeconds
        : math.max(_bufferedAheadSeconds, _bufferDeltaSeconds).floor();
    final targetSec = plan?.configuredSeconds ?? 0;
    if (aheadSec <= 0 && targetSec <= 0) return const SizedBox.shrink();
    final text = targetSec > 0
        ? 'バッファ: ${_formatShortDurationSeconds(aheadSec)} / 設定 ${_formatShortDurationSeconds(targetSec)}'
        : 'バッファ: ${_formatShortDurationSeconds(aheadSec)}';
    return buildPlayerOsdStatusBadge(
      label: text,
      color: const Color(0xB3000000),
      textColor: Colors.white,
    );
  }

  Widget _buildThroughputBadge() {
    if (!_osdOpen) return const SizedBox.shrink();
    final label = formatThroughputMbps(_recentThroughputMbps);
    if (label == null) return const SizedBox.shrink();
    return buildPlayerOsdStatusBadge(
      label: label,
      color: const Color(0xB3000000),
      textColor: Colors.lightBlueAccent,
    );
  }

  List<Widget> _buildChannelSwitchPreviewCards({double horizontalInset = 0.0}) {
    final now = _now();
    final prevEntry = _previewTargetFor(ChannelSwitchDirection.previous);
    final nextEntry = _previewTargetFor(ChannelSwitchDirection.next);
    final prevResolved = prevEntry == null
        ? null
        : resolveLiveSwitchEntryProgram(
            entry: prevEntry,
            guideEvents: _guideEventsForChannel(prevEntry.channel),
            now: now,
          );
    final nextResolved = nextEntry == null
        ? null
        : resolveLiveSwitchEntryProgram(
            entry: nextEntry,
            guideEvents: _guideEventsForChannel(nextEntry.channel),
            now: now,
          );
    final prevKey = prevEntry != null ? liveServiceKey(prevEntry.channel) : null;
    final nextKey = nextEntry != null ? liveServiceKey(nextEntry.channel) : null;
    final isDesktop = _uiMode.isDesktop;
    return [
      LiveChannelSwitchPreviewCard(
        direction: ChannelSwitchDirection.previous,
        visible:
            _channelPreviewDirection == ChannelSwitchDirection.previous ||
            (isDesktop &&
                _hoveredChannelEdge == ChannelSwitchDirection.previous),
        uiMode: _uiMode,
        horizontalInset: horizontalInset,
        entry: prevEntry,
        resolvedProgram: prevResolved,
        channelNumber: prevKey != null ? _liveChannelNumbers[prevKey] : null,
        channelLogoBytes: prevKey != null ? _liveChannelLogos[prevKey] : null,
        onHoverEnter: isDesktop
            ? () => _onDesktopEdgeHoverEnter(ChannelSwitchDirection.previous)
            : null,
        onHoverExit: isDesktop ? _onDesktopEdgeHoverExit : null,
        onTap: prevEntry == null
            ? null
            : () => unawaited(_executeLiveChannelSwitch(prevEntry)),
      ),
      LiveChannelSwitchPreviewCard(
        direction: ChannelSwitchDirection.next,
        visible:
            _channelPreviewDirection == ChannelSwitchDirection.next ||
            (isDesktop && _hoveredChannelEdge == ChannelSwitchDirection.next),
        uiMode: _uiMode,
        horizontalInset: horizontalInset,
        entry: nextEntry,
        resolvedProgram: nextResolved,
        channelNumber: nextKey != null ? _liveChannelNumbers[nextKey] : null,
        channelLogoBytes: nextKey != null ? _liveChannelLogos[nextKey] : null,
        onHoverEnter: isDesktop
            ? () => _onDesktopEdgeHoverEnter(ChannelSwitchDirection.next)
            : null,
        onHoverExit: isDesktop ? _onDesktopEdgeHoverExit : null,
        onTap: nextEntry == null
            ? null
            : () => unawaited(_executeLiveChannelSwitch(nextEntry)),
      ),
    ];
  }

  Widget _buildSeekProgressTrack({
    required double posFraction,
    double? bufferFraction,
    List<double> tickFractions = const [],
    bool interactive = false,
    Color barColor = Colors.lightBlueAccent,
    ValueChanged<double>? onScrubUpdate,
    ValueChanged<double>? onScrubEnd,
    VoidCallback? onScrubCancel,
    Duration? previewPosition,
    Uint8List? previewImage,
  }) {
    final clampedPos = posFraction.clamp(0.0, 1.0);
    final clampedBuf = bufferFraction?.clamp(clampedPos, 1.0);
    final trackHeight = interactive ? 26.0 : 18.0;
    final thumbTop = (trackHeight - 14.0) / 2.0;
    final tickTop = (trackHeight - 12.0) / 2.0;
    return SizedBox(
      height: trackHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final thumbLeft = (width * clampedPos - 7)
              .clamp(0.0, math.max(0.0, width - 14))
              .toDouble();
          double fractionForDx(double dx) {
            if (width <= 0) return clampedPos;
            return (dx / width).clamp(0.0, 1.0).toDouble();
          }

          final stack = Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  height: 8,
                  width: width,
                  color: Colors.white24,
                ),
              ),
              if (clampedBuf != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    height: 8,
                    width: width * clampedBuf,
                    color: Colors.white54,
                  ),
                ),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  height: 8,
                  width: width * clampedPos,
                  color: barColor,
                ),
              ),
              for (final tick in tickFractions)
                Positioned(
                  left: (width * tick - 1)
                      .clamp(0.0, math.max(0.0, width - 2))
                      .toDouble(),
                  top: tickTop,
                  width: 2,
                  height: 12,
                  child: const ColoredBox(color: Colors.white70),
                ),
              Positioned(
                left: thumbLeft,
                top: thumbTop,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(color: barColor, width: 2.5),
                  ),
                ),
              ),
              if (previewPosition != null)
                Positioned(
                  left: seekPreviewCardLeft(
                    thumbX: width * clampedPos,
                    areaWidth: width,
                  ),
                  bottom: trackHeight + 8,
                  child: IgnorePointer(
                    child: SeekPreviewCard(
                      image: previewImage,
                      position: previewPosition,
                    ),
                  ),
                ),
            ],
          );

          if (!interactive) return stack;
          var lastFrac = clampedPos;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              lastFrac = fractionForDx(details.localPosition.dx);
              onScrubEnd?.call(lastFrac);
            },
            onHorizontalDragStart: (details) {
              lastFrac = fractionForDx(details.localPosition.dx);
              onScrubUpdate?.call(lastFrac);
            },
            onHorizontalDragUpdate: (details) {
              lastFrac = fractionForDx(details.localPosition.dx);
              onScrubUpdate?.call(lastFrac);
            },
            onHorizontalDragEnd: (_) {
              onScrubEnd?.call(lastFrac);
            },
            onHorizontalDragCancel: () {
              onScrubCancel?.call();
            },
            child: stack,
          );
        },
      ),
    );
  }

  Widget _buildSeekBarSection({
    required bool isSeekingPreview,
    bool interactive = false,
  }) {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      initialData: _lastPosition,
      builder: (context, snapshot) {
        final dur = _effectiveDuration;
        final rawStreamPos = snapshot.data ?? _lastPosition;
        final effectivePos =
            (!widget.live && widget.session is TimeSeekableSession)
            ? (_timeSeekBaseOffset + rawStreamPos)
            : rawStreamPos;
        final pos = _seekHudPositionOverride ?? effectivePos;
        final clampedPos = dur > Duration.zero && pos > dur
            ? dur
            : (pos.isNegative ? Duration.zero : pos);
        final posFraction = dur > Duration.zero
            ? (clampedPos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
            : 0.0;
        final aheadMillis =
            effectivePos.inMilliseconds +
            (_bufferedAheadSeconds * 1000).round();
        final maxBufferMillis = math.max(
          _bufferEndPosition.inMilliseconds,
          aheadMillis,
        );
        final bufferFraction = dur > Duration.zero
            ? (maxBufferMillis / dur.inMilliseconds).clamp(posFraction, 1.0)
            : posFraction;
        final ticks = chapterTickFractions(chapters: _chapters, duration: dur);
        final remaining = dur > clampedPos ? dur - clampedPos : Duration.zero;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.live &&
                _jikkyoOn &&
                (_jikkyoController?.momentumBuckets.isNotEmpty ?? false)) ...[
              JikkyoMomentumGraph(
                buckets: _jikkyoController!.momentumBuckets,
                posFraction: posFraction,
                loading: _jikkyoController!.momentumLoading,
              ),
              const SizedBox(height: 2),
            ],
            _buildSeekProgressTrack(
              posFraction: posFraction,
              bufferFraction: bufferFraction,
              tickFractions: ticks,
              interactive: interactive && dur > Duration.zero,
              barColor: resolveSeekProgressBarColor(
                isChasePlayback: widget.isChasePlayback,
              ),
              onScrubUpdate: _onRecordedScrubUpdate,
              onScrubEnd: _onRecordedScrubEnd,
              onScrubCancel: _onRecordedScrubCancel,
              previewPosition:
                  (!widget.live &&
                      interactive &&
                      _seekPreviewController != null &&
                      dur > Duration.zero)
                  ? _scrubbingPosition
                  : null,
              previewImage: _seekPreviewImage,
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  dur > Duration.zero
                      ? '${_formatClock(clampedPos)} / ${_formatClock(dur)}'
                      : _formatClock(clampedPos),
                  style: appDateTimeTextStyle(
                    const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Spacer(),
                if (dur > Duration.zero)
                  Text(
                    '残り -${_formatClock(remaining)}',
                    style: appDateTimeTextStyle(
                      const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  ({double? effectivePos, double fallbackLag}) _currentLiveSeekInputs(
    DateTime now,
  ) {
    final activePause = _livePausedAt == null
        ? 0.0
        : math.max(
            0.0,
            now.difference(_livePausedAt!).inMilliseconds / 1000.0,
          );
    final fallbackLag = math.max(
      _liveEstimatedLagSeconds + activePause,
      _bufferedAheadSeconds,
    );
    final effectivePos = _livePendingSeekBaseSec != null
        ? (_livePendingSeekBaseSec! + _livePendingSeekDeltaSec)
        : (_liveCommittedSeekSec ?? _liveTimePosSec);
    return (effectivePos: effectivePos, fallbackLag: fallbackLag);
  }

  DateTime _effectiveLivePlaybackClock(DateTime now) {
    if (!widget.live) return now;
    final inputs = _currentLiveSeekInputs(now);
    final lagSeconds = resolveLivePlaybackLagSeconds(
      liveDelayedByPause: _liveDelayedByPause,
      cacheStartSeconds: _liveCacheStartSec,
      cacheEndSeconds: _liveCacheEndSec,
      liveEdgeSeconds: _liveCacheLiveEdgeSec,
      effectivePosSeconds: inputs.effectivePos,
      fallbackLagSeconds: inputs.fallbackLag,
      streamEpoch: _liveStreamEpoch,
      now: now,
      bufferedAheadSeconds: _bufferedAheadSeconds,
      isScrubbing: _livePendingSeekBaseSec != null,
    );
    return resolveLivePlaybackClock(
      now: now,
      lagSeconds: lagSeconds,
      streamEpoch: _liveStreamEpoch,
      effectivePosSeconds: inputs.effectivePos,
      liveDelayedByPause: _liveDelayedByPause,
    );
  }

  LiveTimeshiftBarState _currentLiveTimeshiftBarState(
    LiveOsdProgramInfo? info,
    DateTime now,
  ) {
    final inputs = _currentLiveSeekInputs(now);
    return resolveLiveTimeshiftBarState(
      info: info,
      now: now,
      cacheStartSeconds: _liveCacheStartSec,
      cacheEndSeconds: _liveCacheEndSec,
      liveEdgeSeconds: _liveCacheLiveEdgeSec,
      effectivePosSeconds: inputs.effectivePos,
      fallbackLagSeconds: inputs.fallbackLag,
      liveDelayedByPause: _liveDelayedByPause,
      streamEpoch: _liveStreamEpoch,
      bufferedAheadSeconds: _bufferedAheadSeconds,
      isScrubbing: _livePendingSeekBaseSec != null,
    );
  }

  Widget _buildSeekHud() {
    final now = _now();
    final playbackNow = _effectiveLivePlaybackClock(now);
    final activeChannel = widget.live ? _activeLiveChannel : null;
    final liveInfo = activeChannel != null
        ? resolveLiveOsdProgramInfo(
            channel: activeChannel,
            guideEvents: _guideEventsForChannel(activeChannel),
            now: playbackNow,
          )
        : null;
    final liveTimeshift = widget.live
        ? _currentLiveTimeshiftBarState(liveInfo, now)
        : null;
    final liveStatus = widget.live
        ? liveStatusPresentation(
            liveDelayedByPause: _liveDelayedByPause,
            liveCatchUpRate: _liveCatchUpRate,
            isPaused: !_playingNow || _livePausedAt != null,
            isRewoundPlayback: _liveRewoundByUser,
          )
        : null;
    final seekAccentColor = liveStatus?.barColor ?? Colors.lightBlueAccent;
    final headline = (liveInfo != null && liveInfo.currentTitle.isNotEmpty)
        ? liveInfo.currentTitle
        : widget.title;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 24),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black87, Colors.black],
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: seekAccentColor),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_seekHudIcon != null) ...[
                          Icon(
                            _seekHudIcon,
                            color: seekAccentColor,
                            size: 20,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          _seekHudActionLabel ?? '',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: BroadcastTitleLine(
                      rawTitle: headline,
                      maxLines: 1,
                      darkSurface: true,
                      badgeScale: 1.1,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (liveInfo?.currentTimeRange != null) ...[
                    const SizedBox(width: 12),
                    Text(
                      liveInfo!.remainingMinutes != null
                          ? '${liveInfo.currentTimeRange}（残り ${liveInfo.remainingMinutes}分）'
                          : liveInfo.currentTimeRange!,
                      style: appDateTimeTextStyle(
                        const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  _buildBufferBadge(),
                  if (liveStatus != null)
                    for (final badge in liveStatus.badges) ...[
                      const SizedBox(width: 8),
                      buildPlayerOsdStatusBadge(
                        label: badge.label,
                        color: badge.color,
                      ),
                    ],
                ],
              ),
              const SizedBox(height: 10),
              if (liveTimeshift != null)
                LiveProgramProgressBar(
                  state: liveTimeshift,
                  showDetailsRow: true,
                  barHeight: 8.0,
                  accentColor: seekAccentColor,
                )
              else
                _buildSeekBarSection(isSeekingPreview: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusHud() {
    return Positioned(
      top: 24,
      left: 24,
      right: 24,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_hudIcon != null) ...[
                  Icon(_hudIcon, color: Colors.white, size: 28),
                  const SizedBox(width: 12),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _hudText ?? '',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOsdClockOverlay({
    double top = 22.0,
    double left = 28.0,
    double fontSize = 44.0,
  }) => PlayerOsdClockOverlay(
    now: _now(),
    opacity: _osdFadeAnimation,
    top: top,
    left: left,
    fontSize: fontSize,
  );

  Widget _buildLiveOsdProgramSection({
    Color accentColor = Colors.lightBlueAccent,
    bool interactive = false,
    bool compactWidth = false,
    bool showNextProgram = true,
  }) {
    final now = _now();
    final playbackNow = _effectiveLivePlaybackClock(now);
    final channel = _activeLiveChannel;
    if (channel == null) {
      if (!_liveDelayedByPause) return const SizedBox.shrink();
      final barState = _currentLiveTimeshiftBarState(null, now);
      return LiveProgramProgressBar(
        state: barState,
        showDetailsRow: true,
        barHeight: 6.0,
        accentColor: accentColor,
        interactive: interactive,
        onScrubFractionUpdate: interactive
            ? (frac) => _onLiveScrubUpdate(frac, barState)
            : null,
        onScrubFractionEnd: interactive
            ? (frac) => _onLiveScrubEnd(frac, barState)
            : null,
      );
    }
    final info = resolveLiveOsdProgramInfo(
      channel: channel,
      guideEvents: _guideEventsForChannel(channel),
      now: playbackNow,
    );
    final barState = _currentLiveTimeshiftBarState(info, now);
    return LiveOsdProgramSection(
      info: info,
      timeshift: barState,
      accentColor: accentColor,
      interactive: interactive,
      compactWidth: compactWidth,
      showNextProgram: showNextProgram,
      onScrubFractionUpdate: interactive
          ? (frac) => _onLiveScrubUpdate(frac, barState)
          : null,
      onScrubFractionEnd: interactive
          ? (frac) => _onLiveScrubEnd(frac, barState)
          : null,
    );
  }

  Widget _buildOsdHeaderRow({
    ({List<({String label, Color color})> badges, Color barColor})? liveStatus,
    bool compactWidth = false,
  }) {
    final activeChannel =
        (widget.live || widget.isChasePlayback) ? _activeLiveChannel : null;
    final activeServiceKey = activeChannel != null
        ? liveServiceKey(activeChannel)
        : null;
    final activeLogoBytes = (widget.live || widget.isChasePlayback)
        ? (activeServiceKey != null ? _liveChannelLogos[activeServiceKey] : null)
        : _recordedChannelLogo;
    final activeChannelNumber = (widget.live || widget.isChasePlayback)
        ? (activeServiceKey != null
              ? _liveChannelNumbers[activeServiceKey]
              : null)
        : _recordedChannelNumber;
    final channelLabel =
        (!widget.live &&
            !widget.isChasePlayback &&
            widget.recordedChannelName != null &&
            widget.recordedChannelName!.trim().isNotEmpty)
        ? widget.recordedChannelName!.trim()
        : (activeChannel?.channelName ?? widget.title);
    final statusBadges = <Widget>[
      _buildBufferBadge(),
      if (_osdOpen && formatThroughputMbps(_recentThroughputMbps) != null)
        _buildThroughputBadge(),
      if (widget.isChasePlayback)
        buildPlayerOsdStatusBadge(
          label: '録画タイムシフト',
          color: chasePlaybackAccentColor,
          icon: Icons.history,
        ),
      if (widget.live && _sameChannelRecording)
        buildPlayerOsdStatusBadge(
          label: '録画中',
          color: const Color(0xFFC62828),
          icon: Icons.fiber_manual_record,
        ),
      if (liveStatus != null)
        for (final badge in liveStatus.badges)
          buildPlayerOsdStatusBadge(
            label: badge.label,
            color: badge.color,
          ),
    ];
    if (compactWidth) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (activeLogoBytes != null) ...[
                ChannelLogoPlate(
                  bytes: activeLogoBytes,
                  width: 38,
                  height: 22,
                  darkSurface: true,
                ),
                const SizedBox(width: 6),
              ],
              if (activeChannelNumber != null) ...[
                ChannelNumberBadge(
                  label: activeChannelNumber,
                  darkSurface: true,
                  compact: true,
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  channelLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: statusBadges),
        ],
      );
    }
    return Row(
      children: [
        if (activeLogoBytes != null) ...[
          ChannelLogoPlate(
            bytes: activeLogoBytes,
            width: 42,
            height: 24,
            darkSurface: true,
          ),
          const SizedBox(width: 8),
        ],
        if (activeChannelNumber != null) ...[
          ChannelNumberBadge(
            label: activeChannelNumber,
            darkSurface: true,
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            channelLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        for (final badge in statusBadges) ...[
          const SizedBox(width: 8),
          badge,
        ],
      ],
    );
  }

  List<Widget> _buildOsdButtonsList({
    required bool tvMode,
    required bool includeCloseButton,
    required bool includeDetailButton,
    bool includeTransportButtons = true,
    bool includePipButton = true,
    bool includeAudioButton = true,
    bool includeSubtitleButton = true,
    bool includeJikkyoToggleButton = true,
    bool compact = false,
  }) {
    void onInteraction() {
      if (tvMode) {
        _resetOsdTimer();
      } else {
        _resetOsdTimer();
        _resetTouchPortraitOverlayTimer();
      }
    }

    return [
      if (includeTransportButtons)
        _osdButton(
          focusNode: tvMode ? _osdFirstFocusNode : null,
          autofocus: tvMode,
          icon: _playingNow ? Icons.pause : Icons.play_arrow,
          label: _playingNow ? '一時停止' : '再生',
          compact: compact,
          onPressed: () {
            _togglePlayPauseWithHud();
            onInteraction();
          },
        ),
      if (widget.live && _liveDelayedByPause) ...[
        if (includeTransportButtons) ...[
          _osdButton(
            icon: Icons.replay_10,
            label: '-10秒',
            compact: compact,
            onPressed: () {
              _queueLiveRelativeSeek(
                liveDirectionKeySeekDeltaSeconds(forward: false),
              );
              onInteraction();
            },
          ),
          _osdButton(
            icon: Icons.forward_10,
            label: '+10秒',
            compact: compact,
            onPressed: () {
              _queueLiveRelativeSeek(
                liveDirectionKeySeekDeltaSeconds(forward: true),
              );
              onInteraction();
            },
          ),
        ],
        _osdButton(
          icon: Icons.skip_next,
          label: '現在位置へ',
          compact: compact,
          onPressed: _catchingUpLive
              ? null
              : () => unawaited(_catchUpToLiveEdge()),
        ),
        _osdButton(
          icon: Icons.speed,
          label: _liveAutoCatchUpEnabled ? '等速に戻す' : '倍速追いかけ',
          compact: compact,
          onPressed: _catchingUpLive ? null : _toggleLiveAutoCatchUp,
        ),
      ],
      if (!widget.live) ...[
        if (includeTransportButtons) ...[
          _osdButton(
            icon: Icons.replay_10,
            label: '-10秒',
            compact: compact,
            onPressed: () {
              _queueRelativeSeek(_rewindStep);
              onInteraction();
            },
          ),
          _osdButton(
            icon: Icons.forward_10,
            label: '+10秒',
            compact: compact,
            onPressed: () {
              _queueRelativeSeek(_forwardStep);
              onInteraction();
            },
          ),
        ],
        if (_chapters.isNotEmpty) ...[
          _osdButton(
            icon: Icons.fast_rewind,
            label: '前チャプター',
            compact: compact,
            onPressed: () {
              unawaited(_seekToChapter(forward: false));
              onInteraction();
            },
          ),
          _osdButton(
            icon: Icons.fast_forward,
            label: '次チャプター',
            compact: compact,
            onPressed: () {
              unawaited(_seekToChapter(forward: true));
              onInteraction();
            },
          ),
        ],
      ],
      if (canChangePlaybackSpeed(live: widget.live))
        _osdButton(
          icon: Icons.speed,
          label: '速度 ${playbackSpeedLabel(_playbackRate)}',
          compact: compact,
          onPressed: _cyclePlaybackRate,
        ),
      if (includeAudioButton && canSwitchAudio(_realAudioTracks.length))
        _osdButton(
          icon: Icons.audiotrack,
          label: audioTrackLabel(_selectedAudioIndex),
          compact: compact,
          onPressed: _cycleAudioTrack,
        ),
      if (includeSubtitleButton &&
          canToggleSubtitles(_realSubtitleTracks.length))
        _osdButton(
          icon: _subtitlesOn
              ? Icons.closed_caption
              : Icons.closed_caption_off,
          label: _subtitlesOn ? '字幕 ON' : '字幕 OFF',
          compact: compact,
          onPressed: () {
            _toggleSubtitles();
            onInteraction();
          },
        ),
      if (includeJikkyoToggleButton)
        _osdButton(
          icon: _jikkyoOn ? Icons.chat_bubble : Icons.chat_bubble_outline,
          label: _jikkyoOn ? '実況 ON' : '実況 OFF',
          compact: compact,
          onPressed: () {
            _toggleJikkyo();
            onInteraction();
          },
        ),
      if (_jikkyoOn)
        _osdButton(
          icon: Icons.tune,
          label: '実況調整',
          compact: compact,
          onPressed: () => unawaited(_openJikkyoQuickDialog()),
        ),
      if (widget.canSwitchQuality && widget.onSwitchQuality != null)
        _osdButton(
          icon: osdQualityButtonIcon(useMobile: widget.currentUseMobile),
          label: osdQualityButtonLabel(useMobile: widget.currentUseMobile),
          compact: compact,
          onPressed: _switchingChannel
              ? null
              : () => unawaited(_executeQualitySwitch()),
        ),
      if (widget.live && !widget.isChasePlayback)
        _osdButton(
          icon: Icons.hourglass_bottom,
          label:
              'バッファ: ${formatBufferDurationLabel(ref.watch(liveBufferSecondsProvider))}',
          compact: compact,
          onPressed: _switchingChannel
              ? null
              : () => unawaited(_openLiveBufferQuickDialog()),
        ),
      if (widget.onToggleChaseMode != null)
        _osdButton(
          icon: widget.isChasePlayback
              ? Icons.history
              : Icons.history_toggle_off,
          label: widget.isChasePlayback ? '録画タイムシフト ON' : '録画タイムシフト OFF',
          compact: compact,
          onPressed: (_switchingChannel || _chaseToggleInFlight)
              ? null
              : () => unawaited(
                  _executeChaseModeToggle(!widget.isChasePlayback),
                ),
        ),
      if (widget.isChasePlayback && _canSwitchLiveChannel)
        _osdButton(
          icon: Icons.live_tv,
          label: 'チャンネル',
          compact: compact,
          onPressed: _switchingChannel
              ? null
              : () => unawaited(_openLiveChannelQuickDialog()),
        ),
      if ((widget.live || widget.isChasePlayback) &&
          _sameChannelRecording &&
          _activeSameChannelSchedule != null &&
          widget.onStopCurrentProgramRecording != null)
        _osdButton(
          icon: Icons.stop_circle_outlined,
          label: '録画を停止',
          compact: compact,
          onPressed: _recordingActionBusy
              ? null
              : () => unawaited(_confirmAndStopLiveRecording()),
        )
      else if (widget.live &&
          !_sameChannelRecording &&
          widget.onStartCurrentProgramRecording != null)
        _osdButton(
          icon: Icons.fiber_manual_record,
          label: 'この番組を録画',
          compact: compact,
          onPressed: _recordingActionBusy
              ? null
              : () => unawaited(_confirmAndStartLiveRecording()),
        ),
      if (includePipButton && _pipSupported)
        _osdButton(
          key: const ValueKey('player_pip_button'),
          icon: Icons.picture_in_picture_alt,
          label: 'PinP',
          compact: compact,
          onPressed: () => unawaited(_togglePip()),
        ),
      if (includeDetailButton && _hasProgramDetail)
        _osdButton(
          focusNode: tvMode ? _osdDetailButtonFocusNode : null,
          icon: Icons.info_outline,
          label: _detailOpen ? '詳細を閉じる' : '番組詳細',
          compact: compact,
          onPressed: () => _detailOpen ? _closeDetail() : _openDetail(),
        ),
      if (includeCloseButton)
        _osdButton(
          icon: Icons.close,
          label: playerOsdCloseMenuLabel,
          compact: compact,
          onPressed: _closeOsd,
        ),
    ];
  }

  Widget _buildCompactTouchLandscapeTopBar({
    required double topSafePadding,
    required double horizontalInset,
  }) {
    final now = _now();
    final playbackNow = _effectiveLivePlaybackClock(now);
    final activeChannel =
        (widget.live || widget.isChasePlayback) ? _activeLiveChannel : null;
    final activeServiceKey = activeChannel != null
        ? liveServiceKey(activeChannel)
        : null;
    final activeLogoBytes = (widget.live || widget.isChasePlayback)
        ? (activeServiceKey != null ? _liveChannelLogos[activeServiceKey] : null)
        : _recordedChannelLogo;
    final activeChannelNumber = (widget.live || widget.isChasePlayback)
        ? (activeServiceKey != null
              ? _liveChannelNumbers[activeServiceKey]
              : null)
        : _recordedChannelNumber;
    final channelLabel =
        (!widget.live &&
            !widget.isChasePlayback &&
            widget.recordedChannelName != null &&
            widget.recordedChannelName!.trim().isNotEmpty)
        ? widget.recordedChannelName!.trim()
        : (activeChannel?.channelName ?? widget.title);
    final liveInfo = activeChannel != null
        ? resolveLiveOsdProgramInfo(
            channel: activeChannel,
            guideEvents: _guideEventsForChannel(activeChannel),
            now: playbackNow,
          )
        : null;
    final programHeadline = widget.live
        ? (liveInfo != null && liveInfo.currentTitle.isNotEmpty
              ? liveInfo.currentTitle
              : widget.title)
        : widget.title;
    final liveStatus = widget.live
        ? liveStatusPresentation(
            liveDelayedByPause: _liveDelayedByPause,
            liveCatchUpRate: _liveCatchUpRate,
            isPaused: !_playingNow || _livePausedAt != null,
            isRewoundPlayback: _liveRewoundByUser,
          )
        : null;
    return Positioned(
      top: 0,
      left: horizontalInset,
      right: horizontalInset,
      child: IgnorePointer(
        ignoring: !_osdOpen,
        child: ExcludeFocus(
          excluding: !_osdOpen,
          child: FadeTransition(
            opacity: _osdFadeAnimation,
            child: Container(
              key: const ValueKey('compact_touch_landscape_top_bar'),
              padding: EdgeInsets.fromLTRB(12, topSafePadding + 8, 12, 16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black87, Colors.black54, Colors.transparent],
                ),
              ),
              child: Row(
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('player_top_back_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.62),
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => unawaited(_exitPlaybackCleanly()),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('戻る', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  if (activeLogoBytes != null) ...[
                    ChannelLogoPlate(
                      bytes: activeLogoBytes,
                      width: 34,
                      height: 20,
                      darkSurface: true,
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (activeChannelNumber != null) ...[
                    ChannelNumberBadge(
                      label: activeChannelNumber,
                      darkSurface: true,
                      compact: true,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      '$channelLabel  $programHeadline',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildBufferBadge(),
                  if (widget.isChasePlayback) ...[
                    const SizedBox(width: 6),
                    buildPlayerOsdStatusBadge(
                      label: '録画タイムシフト',
                      color: chasePlaybackAccentColor,
                      icon: Icons.history,
                    ),
                  ],
                  if (widget.live && _sameChannelRecording) ...[
                    const SizedBox(width: 6),
                    buildPlayerOsdStatusBadge(
                      label: '録画中',
                      color: const Color(0xFFC62828),
                      icon: Icons.fiber_manual_record,
                    ),
                  ],
                  if (liveStatus != null)
                    for (final badge in liveStatus.badges) ...[
                      const SizedBox(width: 6),
                      buildPlayerOsdStatusBadge(
                        label: badge.label,
                        color: badge.color,
                      ),
                    ],
                  if (_canOpenMiniEpg) ...[
                    const SizedBox(width: 6),
                    VideoOverlayIconButton(
                      key: const ValueKey('player_mini_epg_button'),
                      icon: _miniEpgOpen
                          ? Icons.view_column
                          : Icons.view_column_outlined,
                      tooltip: '全チャンネル番組表',
                      active: _miniEpgOpen,
                      size: 32,
                      iconSize: 18,
                      onPressed: () {
                        _toggleMiniEpg();
                        _resetOsdTimer();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactTouchLandscapeOsd({
    required double bottomSafePadding,
    required double horizontalInset,
  }) {
    final now = _now();
    final playbackNow = _effectiveLivePlaybackClock(now);
    final channel = _activeLiveChannel;
    final liveInfo = widget.live && channel != null
        ? resolveLiveOsdProgramInfo(
            channel: channel,
            guideEvents: _guideEventsForChannel(channel),
            now: playbackNow,
          )
        : null;
    final liveStatus = widget.live
        ? liveStatusPresentation(
            liveDelayedByPause: _liveDelayedByPause,
            liveCatchUpRate: _liveCatchUpRate,
            isPaused: !_playingNow || _livePausedAt != null,
            isRewoundPlayback: _liveRewoundByUser,
          )
        : null;
    final accentColor = liveStatus?.barColor ?? Colors.lightBlueAccent;
    final liveBarState = widget.live && (channel != null || _liveDelayedByPause)
        ? _currentLiveTimeshiftBarState(liveInfo, now)
        : null;
    final volume = ref.watch(playerVolumeProvider);
    final muted = ref.watch(playerMutedProvider);
    final buttons = _buildOsdButtonsList(
      tvMode: false,
      includeCloseButton: false,
      includeDetailButton: true,
      includeTransportButtons: false,
      includePipButton: false,
      compact: true,
    );
    return Positioned(
      left: horizontalInset,
      right: horizontalInset,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_osdOpen,
        child: ExcludeFocus(
          excluding: !_osdOpen,
          child: FadeTransition(
            opacity: _osdFadeAnimation,
            child: Container(
              key: const ValueKey('compact_touch_landscape_osd'),
              padding: EdgeInsets.fromLTRB(
                12,
                10,
                12,
                math.max(bottomSafePadding, 8.0),
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87, Colors.black],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (liveBarState != null)
                    LiveProgramProgressBar(
                      state: liveBarState,
                      showDetailsRow:
                          liveBarState.isTimeshifting ||
                          liveBarState.rewindableSeconds >= 2,
                      barHeight: 5.0,
                      accentColor: accentColor,
                      interactive: true,
                      onScrubFractionUpdate: (frac) =>
                          _onLiveScrubUpdate(frac, liveBarState),
                      onScrubFractionEnd: (frac) =>
                          _onLiveScrubEnd(frac, liveBarState),
                    )
                  else if (!widget.live)
                    _buildSeekBarSection(
                      isSeekingPreview: false,
                      interactive: true,
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              PlayerVolumeControl(
                                volume: volume,
                                muted: muted,
                                sliderWidth: 78,
                                onToggleMute: _togglePlayerMute,
                                onVolumeChanged: _setPlayerVolume,
                              ),
                              for (final btn in buttons) ...[
                                const SizedBox(width: 6),
                                btn,
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (_pipSupported)
                        IconButton(
                          key: const ValueKey('player_pip_icon_button'),
                          icon: const Icon(
                            Icons.picture_in_picture_alt,
                            color: Colors.white,
                            size: 20,
                          ),
                          tooltip: 'ピクチャ イン ピクチャ',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => unawaited(_togglePip()),
                        ),
                      IconButton(
                        key: const ValueKey('player_fullscreen_button'),
                        icon: const Icon(
                          Icons.fullscreen_exit,
                          color: Colors.white,
                          size: 22,
                        ),
                        tooltip: '全画面解除',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _toggleTouchFullscreen(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMultiplatformFullscreenOsd({
    required bool isDesktop,
    double horizontalInset = 0.0,
  }) {
    final liveStatus = widget.live
        ? liveStatusPresentation(
            liveDelayedByPause: _liveDelayedByPause,
            liveCatchUpRate: _liveCatchUpRate,
            isPaused: !_playingNow || _livePausedAt != null,
            isRewoundPlayback: _liveRewoundByUser,
          )
        : null;
    final volume = ref.watch(playerVolumeProvider);
    final muted = ref.watch(playerMutedProvider);
    return Positioned(
      left: horizontalInset,
      right: horizontalInset,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_osdOpen,
        child: ExcludeFocus(
          excluding: !_osdOpen,
          child: MouseRegion(
            onEnter: isDesktop
                ? (_) {
                    _pointerOverControls = true;
                    _osdTimer?.cancel();
                  }
                : null,
            onExit: isDesktop
                ? (_) {
                    _pointerOverControls = false;
                    _resetOsdTimer();
                  }
                : null,
            child: FadeTransition(
              opacity: _osdFadeAnimation,
              child: Container(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87, Colors.black],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildOsdHeaderRow(liveStatus: liveStatus),
                    if (widget.live &&
                        (_activeLiveChannel != null ||
                            _liveDelayedByPause)) ...[
                      const SizedBox(height: 6),
                      _buildLiveOsdProgramSection(
                        accentColor:
                            liveStatus?.barColor ?? Colors.lightBlueAccent,
                        interactive: true,
                      ),
                    ] else if (!widget.live) ...[
                      if ((widget.recordedChannelName != null &&
                              widget.recordedChannelName!.trim().isNotEmpty) ||
                          (widget.recordedBroadcastTimeRange != null &&
                              widget.recordedBroadcastTimeRange!
                                  .trim()
                                  .isNotEmpty)) ...[
                        const SizedBox(height: 4),
                        RecordedOsdProgramSection(
                          programTitle: widget.title,
                          broadcastTimeRange: widget.recordedBroadcastTimeRange,
                        ),
                      ],
                      const SizedBox(height: 8),
                      _buildSeekBarSection(
                        isSeekingPreview: false,
                        interactive: true,
                      ),
                    ],
                    if (_jikkyoOn) ...[
                      const SizedBox(height: 6),
                      _buildJikkyoOsdStatusRow(),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        PlayerVolumeControl(
                          volume: volume,
                          muted: muted,
                          onToggleMute: _togglePlayerMute,
                          onVolumeChanged: _setPlayerVolume,
                        ),
                        const Spacer(),
                        if (_canOpenMiniEpg)
                          IconButton(
                            key: const ValueKey('player_mini_epg_button'),
                            icon: Icon(
                              _miniEpgOpen
                                  ? Icons.view_column
                                  : Icons.view_column_outlined,
                              color: _miniEpgOpen
                                  ? Colors.cyanAccent
                                  : Colors.white,
                            ),
                            tooltip: '全チャンネル番組表',
                            onPressed: _toggleMiniEpg,
                          ),
                        if (_pipSupported)
                          IconButton(
                            key: const ValueKey('player_pip_icon_button'),
                            icon: const Icon(
                              Icons.picture_in_picture_alt,
                              color: Colors.white,
                            ),
                            tooltip: 'ピクチャ イン ピクチャ',
                            onPressed: () => unawaited(_togglePip()),
                          ),
                        IconButton(
                          key: const ValueKey('player_fullscreen_button'),
                          icon: Icon(
                            isDesktop
                                ? (_desktopFullscreen
                                      ? Icons.fullscreen_exit
                                      : Icons.fullscreen)
                                : Icons.fullscreen_exit,
                            color: Colors.white,
                          ),
                          tooltip: isDesktop
                              ? (_desktopFullscreen ? '全画面解除' : '全画面')
                              : '全画面解除',
                          onPressed: () {
                            if (isDesktop) {
                              unawaited(_toggleDesktopFullscreen());
                            } else {
                              _toggleTouchFullscreen(true);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _buildOsdButtonsList(
                        tvMode: false,
                        includeCloseButton: false,
                        includeDetailButton: true,
                        includePipButton: false,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRemoteOsd() {
    final liveStatus = widget.live
        ? liveStatusPresentation(
            liveDelayedByPause: _liveDelayedByPause,
            liveCatchUpRate: _liveCatchUpRate,
            isPaused: !_playingNow || _livePausedAt != null,
            isRewoundPlayback: _liveRewoundByUser,
          )
        : null;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_osdOpen,
        child: ExcludeFocus(
          excluding: !_osdOpen,
          child: FadeTransition(
            opacity: _osdFadeAnimation,
            child: Container(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87, Colors.black],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildOsdHeaderRow(liveStatus: liveStatus),
                  if (widget.live &&
                      (_activeLiveChannel != null || _liveDelayedByPause)) ...[
                    const SizedBox(height: 6),
                    _buildLiveOsdProgramSection(
                      accentColor:
                          liveStatus?.barColor ?? Colors.lightBlueAccent,
                    ),
                  ] else if (!widget.live) ...[
                    if ((widget.recordedChannelName != null &&
                            widget.recordedChannelName!.trim().isNotEmpty) ||
                        (widget.recordedBroadcastTimeRange != null &&
                            widget.recordedBroadcastTimeRange!
                                .trim()
                                .isNotEmpty)) ...[
                      const SizedBox(height: 4),
                      RecordedOsdProgramSection(
                        programTitle: widget.title,
                        broadcastTimeRange: widget.recordedBroadcastTimeRange,
                      ),
                    ],
                    const SizedBox(height: 8),
                    _buildSeekBarSection(isSeekingPreview: false),
                  ],
                  if (_jikkyoOn) ...[
                    const SizedBox(height: 6),
                    _buildJikkyoOsdStatusRow(),
                  ],
                  const SizedBox(height: 12),
                  PlayerOsdButtonBar(
                    focusScopeNode: _osdFocusScopeNode,
                    onClose: () => _closeOsd(fromBackKey: true),
                    onInteraction: _resetOsdTimer,
                    children: _buildOsdButtonsList(
                      tvMode: true,
                      includeCloseButton: true,
                      includeDetailButton: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _osdButton({
    Key? key,
    FocusNode? focusNode,
    bool autofocus = false,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool compact = false,
  }) {
    final style = compact
        ? osdButtonStyle().copyWith(
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            ),
            minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : osdButtonStyle();
    return OutlinedButton.icon(
      key: key,
      focusNode: focusNode,
      autofocus: autofocus,
      style: style,
      onPressed: onPressed,
      icon: Icon(icon, size: compact ? 16 : 20),
      label: Text(
        label,
        maxLines: compact ? 1 : null,
        overflow: compact ? TextOverflow.ellipsis : null,
        softWrap: compact ? false : null,
        style: compact ? const TextStyle(fontSize: 12) : null,
      ),
    );
  }

  /// The interruption notice (plan 80): shown over the
  /// frozen frame when playback that had started dies
  /// mid-stream. Resume re-establishes the stream in place
  /// (see [_resume]); the close button dismisses the notice
  /// and leaves the stopped frame as it is.
  Widget _buildInterruptionBanner() {
    final uiMode = _uiMode;
    final resumeHint = uiMode.isTv
        ? '電波復帰を待っています…（決定キーで今すぐ再開）'
        : (uiMode.isDesktop
              ? '電波復帰を待っています…（クリックで今すぐ再開）'
              : '電波復帰を待っています…（タップで今すぐ再開）');
    final releasedIdle = _releasedByBackgroundIdle;
    final countdownText = releasedIdle
        ? '「今すぐ再開」を押すと nasne に再接続して再開できます'
        : (!_autoResumeDisabled && _autoResumeCountdown > 0
              ? 'あと $_autoResumeCountdown 秒で自動再接続します…（$_autoResumeAttempts回目）'
              : resumeHint);
    final leadingIcon = Icon(
      releasedIdle ? Icons.link_off : Icons.wifi_off,
      color: Colors.amberAccent,
    );
    final textColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          releasedIdle
              ? '接続を解放しました'
              : (widget.live ? '視聴が中断されました' : '再生が中断されました'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          countdownText,
          style: appDateTimeTextStyle(
            const TextStyle(
              color: Colors.amberAccent,
              fontSize: 13,
            ),
          ),
        ),
        if (_interruptDetail != null)
          Text(
            _interruptDetail!,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
    final actionButtons = <Widget>[
      FilledButton.icon(
        focusNode: _resumeButtonFocusNode,
        autofocus: true,
        onPressed: _resume,
        icon: const Icon(Icons.refresh),
        label: const Text('今すぐ再開'),
      ),
      if (!releasedIdle &&
          widget.live &&
          (widget.onStartLiveAntennaMonitor != null ||
              widget.onDiagnoseLiveStartFailure != null))
        OutlinedButton.icon(
          key: const ValueKey('interrupt_check_reception_button'),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF4DD0E1),
            side: const BorderSide(color: Color(0xFF4DD0E1)),
          ),
          onPressed: () {
            _autoResumeTimer?.cancel();
            _setStartError(
              _interruptDetail ?? '視聴が中断されたため受信状態を確認しています。',
              fromMidStream: true,
            );
          },
          icon: const Icon(Icons.settings_input_antenna, size: 18),
          label: const Text('受信状態を確認'),
        ),
      if (!releasedIdle &&
          widget.live &&
          !widget.isChasePlayback &&
          widget.onToggleChaseMode != null)
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.amberAccent,
            side: const BorderSide(color: Colors.amberAccent),
          ),
          onPressed: () => unawaited(_executeChaseModeToggle(true)),
          icon: const Icon(Icons.history, size: 18),
          label: const Text('録画タイムシフトで開く'),
        ),
      OutlinedButton.icon(
        focusNode: _closeBannerFocusNode,
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: const BorderSide(color: Colors.white54),
        ),
        onPressed: () {
          _autoResumeTimer?.cancel();
          setState(() {
            _autoResumeDisabled = true;
            _autoResumeCountdown = 0;
            _interrupted = false;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _rootFocusNode.canRequestFocus) {
              _rootFocusNode.requestFocus();
            }
          });
        },
        icon: const Icon(Icons.close, size: 18),
        label: const Text('閉じる'),
      ),
    ];
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 560;
          if (isCompact) {
            return Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                key: const ValueKey('player_interruption_banner'),
                width: double.infinity,
                color: Colors.black87,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight > 0
                        ? constraints.maxHeight
                        : double.infinity,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: leadingIcon,
                            ),
                            const SizedBox(width: 10),
                            Expanded(child: textColumn),
                          ],
                        ),
                        const SizedBox(height: 10),
                        FocusTraversalGroup(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: actionButtons,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }
          return Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              key: const ValueKey('player_interruption_banner'),
              width: double.infinity,
              color: Colors.black87,
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 14,
              ),
              child: Row(
                children: [
                  leadingIcon,
                  const SizedBox(width: 12),
                  Expanded(child: textColumn),
                  const SizedBox(width: 12),
                  Flexible(
                    child: FocusTraversalGroup(
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: actionButtons,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
