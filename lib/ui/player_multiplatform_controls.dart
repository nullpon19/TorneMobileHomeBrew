/// Reusable touch & desktop player controls and pure scrubbing/swipe helpers.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'live_channel_switch_policy.dart';

/// Maps a normalized `[0.0, 1.0]` seek bar fraction to a [Duration] within
/// `[Duration.zero, duration]`.
Duration scrubFractionToDuration(double fraction, Duration duration) {
  if (duration <= Duration.zero) return Duration.zero;
  final clamped = fraction.clamp(0.0, 1.0).toDouble();
  return Duration(milliseconds: (duration.inMilliseconds * clamped).round());
}

/// Maps a normalized tap/drag fraction on the Live timeshift bar to a target
/// position in mpv stream seconds, or `null` when timeshift range is unavailable.
double? resolveLiveTimeshiftTargetSeconds({
  required double fraction,
  required double liveEdgeFraction,
  required double playableStartFraction,
  required bool usesProgramTimeline,
  DateTime? programStart,
  DateTime? programEnd,
  DateTime? now,
  double? cacheStartSeconds,
  double? cacheEndSeconds,
}) {
  if (cacheStartSeconds == null ||
      cacheEndSeconds == null ||
      !cacheStartSeconds.isFinite ||
      !cacheEndSeconds.isFinite ||
      cacheEndSeconds <= cacheStartSeconds) {
    return null;
  }
  final minFrac = playableStartFraction.clamp(0.0, liveEdgeFraction).toDouble();
  final maxFrac = liveEdgeFraction.clamp(0.0, 1.0).toDouble();
  if (maxFrac <= minFrac + 1e-6) {
    return cacheEndSeconds;
  }
  final clampedFrac = fraction.clamp(minFrac, maxFrac).toDouble();
  if (usesProgramTimeline &&
      programStart != null &&
      programEnd != null &&
      programEnd.isAfter(programStart)) {
    final totalSec = programEnd.difference(programStart).inMilliseconds / 1000.0;
    final overshootSec = (now != null && now.isAfter(programEnd))
        ? now.difference(programEnd).inMilliseconds / 1000.0
        : 0.0;
    final lagSec = math.max(
      0.0,
      overshootSec + (maxFrac - clampedFrac) * totalSec,
    );
    return math.max(cacheStartSeconds, cacheEndSeconds - lagSec);
  }
  final normalized = ((clampedFrac - minFrac) / (maxFrac - minFrac))
      .clamp(0.0, 1.0)
      .toDouble();
  return cacheStartSeconds + (cacheEndSeconds - cacheStartSeconds) * normalized;
}

/// Two-step horizontal swipe action on touch live playback.
enum TouchChannelSwipeAction { showPreview, switchChannel, dismissPreview }

/// Edge zone fraction on each side within which horizontal swipes trigger
/// channel switching on touch devices, keeping center swipes free.
const double touchChannelSwipeEdgeFraction = 0.22;

/// Resolves a horizontal touch swipe on the video surface to a channel switch
/// direction (`previous` on right-ward swipe from the left edge, `next` on
/// left-ward swipe from the right edge). Center-origin swipes are ignored.
ChannelSwitchDirection? resolveTouchHorizontalSwipeDirection({
  required double dragDeltaX,
  double? primaryVelocity,
  required double startX,
  required double viewportWidth,
}) {
  if (viewportWidth > 0) {
    final edgeWidth = (viewportWidth * touchChannelSwipeEdgeFraction)
        .clamp(48.0, 140.0)
        .toDouble();
    final vel = primaryVelocity ?? 0.0;
    final isRightSwipe = dragDeltaX > 42.0 || (dragDeltaX > 18.0 && vel > 320.0);
    final isLeftSwipe = dragDeltaX < -42.0 || (dragDeltaX < -18.0 && vel < -320.0);
    if (isRightSwipe && startX <= edgeWidth) {
      return ChannelSwitchDirection.previous;
    }
    if (isLeftSwipe && startX >= viewportWidth - edgeWidth) {
      return ChannelSwitchDirection.next;
    }
    return null;
  }
  return null;
}

/// Returns true when an upward touch swipe on the live video surface should
/// open the torne-style all-channel mini-EPG strip.
bool isTouchSwipeUpToOpenMiniEpg({
  required double dragDeltaY,
  double? primaryVelocity,
}) {
  final vel = primaryVelocity ?? 0.0;
  return dragDeltaY <= -42.0 || (dragDeltaY <= -18.0 && vel < -320.0);
}

/// Maps a touch horizontal swipe [swipeDirection] against the currently open
/// [currentPreviewDirection]: first swipe opens the preview card, second swipe
/// in the same direction switches channels, and opposite swipe dismisses it.
TouchChannelSwipeAction resolveTouchChannelSwipeAction({
  required ChannelSwitchDirection swipeDirection,
  required ChannelSwitchDirection? currentPreviewDirection,
}) {
  if (currentPreviewDirection == null) {
    return TouchChannelSwipeAction.showPreview;
  }
  if (currentPreviewDirection == swipeDirection) {
    return TouchChannelSwipeAction.switchChannel;
  }
  return TouchChannelSwipeAction.dismissPreview;
}

/// Computes symmetric left/right inset in touch landscape fullscreen so UI
/// overlays align with both the 16:9 video frame and notch / Dynamic Island safe
/// areas without asymmetric cropping.
double computeTouchLandscapeHorizontalInset({
  required Size viewportSize,
  required EdgeInsets safePadding,
  double videoAspectRatio = 16 / 9,
}) {
  final safeSide = math.max(safePadding.left, safePadding.right);
  final letterboxSide = math.max(
    0.0,
    (viewportSize.width - viewportSize.height * videoAspectRatio) / 2.0,
  );
  final maxAllowed = math.max(0.0, (viewportSize.width - 240.0) / 2.0);
  return math.max(safeSide, letterboxSide).clamp(0.0, maxAllowed).toDouble();
}

/// Center transport buttons (`-10秒`, `Play/Pause`, `+10秒`) shown on hover
/// (desktop) or tap (touch).
class PlayerCenterTransportOverlay extends StatelessWidget {
  const PlayerCenterTransportOverlay({
    super.key,
    required this.visible,
    required this.isPlaying,
    required this.canSeekBackward,
    required this.canSeekForward,
    required this.onRewind,
    required this.onTogglePlayPause,
    required this.onForward,
    this.compact = false,
  });

  final bool visible;
  final bool isPlaying;
  final bool canSeekBackward;
  final bool canSeekForward;
  final VoidCallback onRewind;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onForward;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final sideSize = compact ? 44.0 : 54.0;
    final playSize = compact ? 58.0 : 72.0;
    final gap = compact ? 18.0 : 28.0;
    return IgnorePointer(
      ignoring: !visible,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CircleTransportButton(
              key: const ValueKey('player_center_rewind'),
              size: sideSize,
              icon: Icons.replay_10,
              iconSize: compact ? 24 : 28,
              tooltip: '-10秒',
              enabled: canSeekBackward,
              onPressed: onRewind,
            ),
            SizedBox(width: gap),
            _CircleTransportButton(
              key: const ValueKey('player_center_play_pause'),
              size: playSize,
              icon: isPlaying ? Icons.pause : Icons.play_arrow,
              iconSize: compact ? 32 : 40,
              tooltip: isPlaying ? '一時停止' : '再生',
              enabled: true,
              emphasized: true,
              onPressed: onTogglePlayPause,
            ),
            SizedBox(width: gap),
            _CircleTransportButton(
              key: const ValueKey('player_center_forward'),
              size: sideSize,
              icon: Icons.forward_10,
              iconSize: compact ? 24 : 28,
              tooltip: '+10秒',
              enabled: canSeekForward,
              onPressed: onForward,
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleTransportButton extends StatelessWidget {
  const _CircleTransportButton({
    super.key,
    required this.size,
    required this.icon,
    required this.iconSize,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
    this.emphasized = false,
  });

  final double size;
  final IconData icon;
  final double iconSize;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: emphasized
            ? Colors.black.withValues(alpha: 0.68)
            : Colors.black.withValues(alpha: 0.52),
        shape: CircleBorder(
          side: BorderSide(
            color: enabled
                ? Colors.white.withValues(alpha: emphasized ? 0.55 : 0.3)
                : Colors.white12,
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: enabled ? Colors.white : Colors.white38,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact mute button + horizontal volume slider for PC and touch OSD bars.
class PlayerVolumeControl extends StatelessWidget {
  const PlayerVolumeControl({
    super.key,
    required this.volume,
    required this.muted,
    required this.onToggleMute,
    required this.onVolumeChanged,
    this.sliderWidth = 108.0,
  });

  final double volume;
  final bool muted;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;
  final double sliderWidth;

  @override
  Widget build(BuildContext context) {
    final effective = muted ? 0.0 : volume.clamp(0.0, 100.0);
    final IconData icon;
    if (muted || effective <= 0.1) {
      icon = Icons.volume_off;
    } else if (effective < 50.0) {
      icon = Icons.volume_down;
    } else {
      icon = Icons.volume_up;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        VideoOverlayIconButton(
          key: const ValueKey('player_mute_button'),
          icon: icon,
          tooltip: muted ? 'ミュート中 (ON)' : 'ミュート (OFF)',
          active: muted,
          activeColor: const Color(0xFFD32F2F),
          size: 36,
          iconSize: 19,
          onPressed: onToggleMute,
        ),
        SizedBox(
          width: sliderWidth,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              activeTrackColor: Colors.lightBlueAccent,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
            ),
            child: Slider(
              key: const ValueKey('player_volume_slider'),
              value: effective,
              min: 0.0,
              max: 100.0,
              onChanged: onVolumeChanged,
            ),
          ),
        ),
      ],
    );
  }
}

/// Left/right edge hover & click hit-zones on desktop live playback. Hovering
/// peeks the adjacent channel card; clicking expands the full preview card.
class DesktopChannelEdgeZones extends StatelessWidget {
  const DesktopChannelEdgeZones({
    super.key,
    required this.enabled,
    required this.hasPrevious,
    required this.hasNext,
    required this.onHoverDirection,
    required this.onClickDirection,
  });

  final bool enabled;
  final bool hasPrevious;
  final bool hasNext;
  final ValueChanged<ChannelSwitchDirection?> onHoverDirection;
  final ValueChanged<ChannelSwitchDirection> onClickDirection;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return const SizedBox.shrink();
    return Positioned.fill(
      top: 72,
      bottom: 220,
      child: Row(
        children: [
          if (hasPrevious)
            _EdgeHitStrip(
              key: const ValueKey('desktop_edge_previous'),
              onEnter: () => onHoverDirection(ChannelSwitchDirection.previous),
              onExit: () => onHoverDirection(null),
              onTap: () => onClickDirection(ChannelSwitchDirection.previous),
            )
          else
            const SizedBox(width: 96),
          const Spacer(),
          if (hasNext)
            _EdgeHitStrip(
              key: const ValueKey('desktop_edge_next'),
              onEnter: () => onHoverDirection(ChannelSwitchDirection.next),
              onExit: () => onHoverDirection(null),
              onTap: () => onClickDirection(ChannelSwitchDirection.next),
            )
          else
            const SizedBox(width: 96),
        ],
      ),
    );
  }
}

class _EdgeHitStrip extends StatelessWidget {
  const _EdgeHitStrip({
    super.key,
    required this.onEnter,
    required this.onExit,
    required this.onTap,
  });

  final VoidCallback onEnter;
  final VoidCallback onExit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onEnter(),
      onExit: (_) => onExit(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onTap,
        child: const SizedBox(width: 96, height: double.infinity),
      ),
    );
  }
}

/// Translucent circular/rounded overlay icon button with crisp visual ON/OFF
/// state for touch video surface controls (back, subtitles, audio, Jikkyo, PiP).
class VideoOverlayIconButton extends StatelessWidget {
  const VideoOverlayIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
    this.activeColor = const Color(0xFF1E88E5),
    this.size = 38.0,
    this.iconSize = 20.0,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;
  final Color activeColor;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final bgColor = active
        ? activeColor.withValues(alpha: 0.92)
        : Colors.black.withValues(alpha: 0.56);
    final borderColor = active
        ? Colors.white.withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.24);
    final fgColor = active ? Colors.white : Colors.white70;
    return Material(
      color: bgColor,
      shape: CircleBorder(side: BorderSide(color: borderColor, width: 1.2)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: size,
        height: size,
        child: IconButton(
          padding: EdgeInsets.zero,
          iconSize: iconSize,
          icon: Icon(icon, color: fgColor),
          tooltip: tooltip,
          onPressed: onPressed,
        ),
      ),
    );
  }
}

/// Top-right quick toggle bar shown inside the phone portrait video overlay:
/// `[字幕] [音声] [実況]`, hiding tracks the current stream does not carry.
class TouchPortraitTopRightOverlayBar extends StatelessWidget {
  const TouchPortraitTopRightOverlayBar({
    super.key,
    required this.showSubtitles,
    required this.subtitlesOn,
    required this.onToggleSubtitles,
    required this.showAudio,
    required this.subAudioSelected,
    required this.audioTooltip,
    required this.onCycleAudio,
    required this.jikkyoOn,
    required this.onToggleJikkyo,
  });

  final bool showSubtitles;
  final bool subtitlesOn;
  final VoidCallback onToggleSubtitles;
  final bool showAudio;
  final bool subAudioSelected;
  final String audioTooltip;
  final VoidCallback onCycleAudio;
  final bool jikkyoOn;
  final VoidCallback onToggleJikkyo;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      if (showSubtitles)
        VideoOverlayIconButton(
          key: const ValueKey('touch_overlay_subtitle_button'),
          icon: subtitlesOn ? Icons.closed_caption : Icons.closed_caption_off,
          tooltip: subtitlesOn ? '字幕: ON' : '字幕: OFF',
          active: subtitlesOn,
          onPressed: onToggleSubtitles,
        ),
      if (showAudio)
        VideoOverlayIconButton(
          key: const ValueKey('touch_overlay_audio_button'),
          icon: subAudioSelected ? Icons.record_voice_over : Icons.audiotrack,
          tooltip: '音声: $audioTooltip',
          active: subAudioSelected,
          onPressed: onCycleAudio,
        ),
      VideoOverlayIconButton(
        key: const ValueKey('touch_overlay_jikkyo_button'),
        icon: jikkyoOn ? Icons.chat_bubble : Icons.chat_bubble_outline,
        tooltip: jikkyoOn ? '実況: ON' : '実況: OFF',
        active: jikkyoOn,
        onPressed: onToggleJikkyo,
      ),
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          children[i],
        ],
      ],
    );
  }
}

/// Bottom overlay control bar shown inside the touch split video area on tap:
/// volume/mute on the left, optional PinP + fullscreen on the right.
class TouchPortraitBottomOverlayBar extends StatelessWidget {
  const TouchPortraitBottomOverlayBar({
    super.key,
    required this.volume,
    required this.muted,
    required this.sliderWidth,
    this.showMiniEpg = false,
    this.miniEpgActive = false,
    this.onToggleMiniEpg,
    required this.showPip,
    this.pipActive = false,
    required this.onInteract,
    required this.onToggleMute,
    required this.onVolumeChanged,
    required this.onTogglePip,
    required this.onEnterFullscreen,
  });

  final double volume;
  final bool muted;
  final double sliderWidth;
  final bool showMiniEpg;
  final bool miniEpgActive;
  final VoidCallback? onToggleMiniEpg;
  final bool showPip;
  final bool pipActive;
  final VoidCallback onInteract;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onTogglePip;
  final VoidCallback onEnterFullscreen;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onInteract,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black87],
          ),
        ),
        child: Row(
          children: [
            PlayerVolumeControl(
              volume: volume,
              muted: muted,
              sliderWidth: sliderWidth,
              onToggleMute: () {
                onToggleMute();
                onInteract();
              },
              onVolumeChanged: (value) {
                onVolumeChanged(value);
                onInteract();
              },
            ),
            const Spacer(),
            if (showMiniEpg && onToggleMiniEpg != null) ...[
              VideoOverlayIconButton(
                key: const ValueKey('player_mini_epg_button'),
                icon: miniEpgActive
                    ? Icons.view_column
                    : Icons.view_column_outlined,
                tooltip: miniEpgActive ? '番組一覧: ON' : '全チャンネル番組表',
                active: miniEpgActive,
                size: 36,
                iconSize: 19,
                onPressed: onToggleMiniEpg!,
              ),
              const SizedBox(width: 6),
            ],
            if (showPip) ...[
              VideoOverlayIconButton(
                key: const ValueKey('player_pip_icon_button'),
                icon: Icons.picture_in_picture_alt,
                tooltip: pipActive ? 'PinP: ON' : 'PinP',
                active: pipActive,
                size: 36,
                iconSize: 19,
                onPressed: onTogglePip,
              ),
              const SizedBox(width: 6),
            ],
            VideoOverlayIconButton(
              key: const ValueKey('touch_portrait_fullscreen_overlay_button'),
              icon: Icons.fullscreen,
              tooltip: '全画面',
              active: false,
              size: 36,
              iconSize: 21,
              onPressed: onEnterFullscreen,
            ),
          ],
        ),
      ),
    );
  }
}
