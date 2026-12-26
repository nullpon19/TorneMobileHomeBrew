/// Programme guide screen (plan 21): seamless multi-day channel x time grid
/// in the official torne layout style — uniform glossy-black channel tabs,
/// left & right 3-hour rainbow hour rulers with cross-band recording red fill,
/// sharp square minute badges, 5-column symmetric top chrome keeping the date
/// dead-center, free inertial scrolling, tap reservation card, long-press right
/// action drawer, and shared `TorneDoubleRimDialog` programme detail modal.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'app_shell.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import 'epg_classic_view.dart';
import 'epg_genre.dart';
import 'epg_search_screen.dart';
import 'epg_subchannel_visibility.dart';
import 'epg_title_badges.dart';
import 'epg_torne_modals.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_channel_switch_policy.dart';
import 'live_recording_policy.dart';
import 'live_screen.dart';
import 'multi_nasne_policy.dart';
import 'recording_stop_action.dart';
import 'schedule_form.dart';
import 'schedules_screen.dart';
import 'torne_theme.dart';
import 'torne_widgets.dart';
import 'widgets.dart';

/// Vertical scale of the grid: pixels per broadcast minute.
const double _pxPerMinute = 2.4;

/// Computes the vertical pixel offset of the EPG "now" indicator inside
/// `[dayStart, dayEnd)`, or `null` if [now] falls outside that range.
double? computeEpgNowOffset({
  required DateTime now,
  required DateTime dayStart,
  required DateTime dayEnd,
  double pxPerMinute = _pxPerMinute,
}) {
  if (now.isBefore(dayStart) || !now.isBefore(dayEnd)) return null;
  final minutes =
      now.difference(dayStart).inMilliseconds /
      Duration.millisecondsPerMinute;
  return minutes * pxPerMinute;
}

/// Real-time horizontal red indicator line tracking the current time inside
/// the EPG grid without triggering full-grid rebuilds or disturbing focus.
class EpgNowIndicatorLine extends StatefulWidget {
  const EpgNowIndicatorLine({
    super.key,
    required this.dayStart,
    required this.dayEnd,
    required this.dayHeight,
    this.pxPerMinute = _pxPerMinute,
    this.tickInterval = const Duration(seconds: 15),
    this.nowProvider,
  });

  final DateTime dayStart;
  final DateTime dayEnd;
  final double dayHeight;
  final double pxPerMinute;
  final Duration tickInterval;
  final DateTime Function()? nowProvider;

  @override
  State<EpgNowIndicatorLine> createState() => _EpgNowIndicatorLineState();
}

class _EpgNowIndicatorLineState extends State<EpgNowIndicatorLine>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(widget.tickInterval, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant EpgNowIndicatorLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tickInterval != widget.tickInterval) {
      _startTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.nowProvider?.call() ?? DateTime.now();
    final offset = computeEpgNowOffset(
      now: now,
      dayStart: widget.dayStart,
      dayEnd: widget.dayEnd,
      pxPerMinute: widget.pxPerMinute,
    );
    if (offset == null || offset < 0 || offset > widget.dayHeight) {
      return const SizedBox.shrink();
    }
    return Stack(
      children: [
        Positioned(
          top: offset,
          left: 0,
          right: 0,
          child: Container(
            height: 2,
            decoration: const BoxDecoration(
              color: Color(0xFFEF4444),
              boxShadow: [
                BoxShadow(
                  color: Color(0x88EF4444),
                  blurRadius: 4,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

const double _defaultChannelWidth = 172;
const double _minFitChannelWidth = 156;
const double _maxFitChannelWidth = 210;
const double _rulerWidth = 16;
const double _headerHeight = 24;
const double _epgGutterBHalf = 1.0;
const double _epgGutterHairline = 0.5;
const double _epgGutterAWidth = 1.8;
const double _epgColSideInset =
    _epgGutterBHalf + _epgGutterHairline + _epgGutterAWidth;

// Optical-zoom reference constants (logical 1.0x == maximum 2-column phone zoom).
const double _epgOpticalLogicalPxPerMin = 1.60;
const double _epgOpticalMaxScaleRef = 1.50;
const double _epgOpticalLogicalTitleFontSize = 14.5;
const double _epgOpticalLogicalDescFontSize = 12.2;
const double _epgOpticalLogicalBadgeScale = 1.15;
const double _epgZoomMaxOverBounce = 0.30;
const double _epgZoomMaxUnderBounce = 0.11;

/// Applies gentle rubber-band resistance beyond `[epgMinZoomScale, epgMaxZoomScale]`
/// while keeping in-range zoom strictly 1:1.
double applyEpgZoomRubberBand(double rawZoom) {
  if (rawZoom > epgMaxZoomScale) {
    final excess = rawZoom - epgMaxZoomScale;
    final damped =
        (excess * _epgZoomMaxOverBounce) /
        (excess + _epgZoomMaxOverBounce * 1.8);
    return epgMaxZoomScale + damped;
  }
  if (rawZoom < epgMinZoomScale) {
    final under = epgMinZoomScale - rawZoom;
    final damped =
        (under * _epgZoomMaxUnderBounce) /
        (under + _epgZoomMaxUnderBounce * 1.8);
    return epgMinZoomScale - damped;
  }
  return rawZoom;
}

double _epgOpticalVisualScale(double zoomScale) =>
    (zoomScale / _epgOpticalMaxScaleRef).clamp(0.28, 1.32).toDouble();

double _epgOpticalPxPerMinute(double zoomScale) =>
    _epgOpticalLogicalPxPerMin * _epgOpticalVisualScale(zoomScale);

double _epgOpticalLogicalChannelWidth(double viewportWidth) {
  if (!viewportWidth.isFinite || viewportWidth <= 0) return 180.0;
  if (viewportWidth < 500.0) {
    // Logical 1.0x fits 2 full columns cleanly; 0.40x fits 5 columns.
    return (viewportWidth / 2.0).clamp(150.0, 240.0).toDouble();
  }
  return 192.0;
}

/// Solid red fill colour for reserved EPG tiles in Classic mode (both light and
/// dark themes) so reservations stand out distinctly from reddish genre tints.
const Color epgReservedFillColor = Color(0xFFC62828);

/// Merges all scheduled reservations and currently-recording titles across all
/// broadcasting bands (terrestrial / BS / CS) into clamped minute ranges in
/// `[dayStart, dayEnd)` for the left & right rainbow time rulers.
List<({double startMin, double endMin})> buildEpgRulerReservedSpans({
  required List<RecordSchedule> schedules,
  required DateTime dayStart,
  required DateTime dayEnd,
  List<RecordedTitle> recordingTitles = const [],
  DateTime? now,
}) {
  if (!dayEnd.isAfter(dayStart)) return const [];
  final raw = <({double startMin, double endMin})>[];
  final current = now ?? DateTime.now();

  void addInterval(DateTime start, DateTime end) {
    if (!end.isAfter(dayStart) || !start.isBefore(dayEnd)) return;
    final clippedStart = start.isBefore(dayStart) ? dayStart : start;
    final clippedEnd = end.isAfter(dayEnd) ? dayEnd : end;
    if (!clippedEnd.isAfter(clippedStart)) return;
    final startMin =
        clippedStart.difference(dayStart).inMilliseconds /
        Duration.millisecondsPerMinute;
    final endMin =
        clippedEnd.difference(dayStart).inMilliseconds /
        Duration.millisecondsPerMinute;
    raw.add((startMin: startMin, endMin: endMin));
  }

  for (final s in schedules) {
    if (s.durationSeconds <= 0) continue;
    addInterval(s.start, s.end);
  }
  for (final t in recordingTitles) {
    if (!t.recordingFlag) continue;
    final start = t.scheduledStart;
    if (start == null) continue;
    final durSec = t.scheduledDurationSeconds ?? 0;
    final DateTime end;
    if (durSec > 0) {
      end = start.add(Duration(seconds: durSec));
    } else {
      final elapsedSec = current.difference(start).inSeconds;
      end = start.add(Duration(seconds: math.max(60, elapsedSec)));
    }
    addInterval(start, end);
  }

  if (raw.isEmpty) return const [];
  raw.sort((a, b) => a.startMin.compareTo(b.startMin));
  final merged = <({double startMin, double endMin})>[raw.first];
  for (var i = 1; i < raw.length; i++) {
    final prev = merged.last;
    final next = raw[i];
    if (next.startMin <= prev.endMin) {
      merged[merged.length - 1] = (
        startMin: prev.startMin,
        endMin: math.max(prev.endMin, next.endMin),
      );
    } else {
      merged.add(next);
    }
  }
  return merged;
}

/// Computes the per-channel column width for an EPG grid of [viewportWidth].
double resolveEpgChannelWidth(double viewportWidth) {
  if (!viewportWidth.isFinite || viewportWidth <= 0) {
    return _defaultChannelWidth;
  }
  final cols = (viewportWidth / _minFitChannelWidth).floor();
  if (cols >= 2) {
    final candidate = viewportWidth / cols;
    if (candidate <= _maxFitChannelWidth) {
      return candidate * cols > viewportWidth
          ? (viewportWidth - 0.001) / cols
          : candidate;
    }
  }
  return _defaultChannelWidth;
}

/// Minimum allowed zoom scale factor for pinch-to-zoom on [EpgScreen].
const double epgMinZoomScale = 0.55;

/// Maximum allowed zoom scale factor for pinch-to-zoom on [EpgScreen].
const double epgMaxZoomScale = 1.65;

/// Computed layout & typography metrics derived from an EPG zoom scale factor.
class EpgZoomMetrics {
  const EpgZoomMetrics({
    required this.zoomScale,
    required this.pxPerMinute,
    required this.channelWidth,
    required this.timeFontSize,
    required this.titleFontSize,
    required this.headerFontSize,
    required this.titleLineHeightPx,
    required this.timeRowHeightPx,
    required this.badgeScale,
    required this.compactHeader,
  });

  final double zoomScale;
  final double pxPerMinute;
  final double channelWidth;
  final double timeFontSize;
  final double titleFontSize;
  final double headerFontSize;
  final double titleLineHeightPx;
  final double timeRowHeightPx;
  final double badgeScale;
  final bool compactHeader;
}

/// Computes EPG grid dimensions and typography sizes tuned for [zoomScale]
/// inside a viewport of [viewportWidth].
///
/// When [torneLayout] is true, base column widths target ~3 columns on phones
/// (`~118px`) and zoom out cleanly to ~5 compact logo-only columns (`~70px`).
EpgZoomMetrics computeEpgZoomMetrics({
  required double viewportWidth,
  required double zoomScale,
  bool torneLayout = false,
}) {
  final clamped = zoomScale.clamp(epgMinZoomScale, epgMaxZoomScale).toDouble();
  final double baseWidth;
  final double minColWidth;
  if (torneLayout && viewportWidth.isFinite && viewportWidth > 0) {
    if (viewportWidth < 500) {
      baseWidth = (viewportWidth / 3.0).clamp(106.0, 140.0).toDouble();
    } else {
      final cols = (viewportWidth / 138.0).floor().clamp(3, 8);
      baseWidth = (viewportWidth / cols).clamp(116.0, 168.0).toDouble();
    }
    minColWidth = 66.0;
  } else {
    baseWidth = resolveEpgChannelWidth(viewportWidth);
    minColWidth = 96.0;
  }
  final channelWidth = (clamped - 1.0).abs() < 0.0001
      ? baseWidth
      : (baseWidth * clamped).clamp(minColWidth, 340.0).toDouble();
  final pxPerMinute = _pxPerMinute * clamped;
  final timeFontSize = (11.0 * clamped.clamp(0.80, 1.35))
      .clamp(9.0, 15.0)
      .toDouble();
  final titleFontSize = (12.0 * clamped.clamp(0.78, 1.38))
      .clamp(9.5, 16.5)
      .toDouble();
  final headerFontSize = (12.0 * clamped.clamp(0.80, 1.30))
      .clamp(9.5, 15.0)
      .toDouble();
  final titleLineHeightPx = titleFontSize * 1.42;
  final timeRowHeightPx = timeFontSize * 1.45;
  final badgeScale = clamped.clamp(0.80, 1.25).toDouble();
  return EpgZoomMetrics(
    zoomScale: clamped,
    pxPerMinute: pxPerMinute,
    channelWidth: channelWidth,
    timeFontSize: timeFontSize,
    titleFontSize: titleFontSize,
    headerFontSize: headerFontSize,
    titleLineHeightPx: titleLineHeightPx,
    timeRowHeightPx: timeRowHeightPx,
    badgeScale: badgeScale,
    compactHeader: torneLayout ? channelWidth < 88.0 : channelWidth < 126.0,
  );
}

/// Computes the new scroll offset that keeps the grid point under [focalCoord]
/// anchored when scaling from [oldScale] to [newScale].
double computeZoomAnchoredOffset({
  required double currentOffset,
  required double focalCoord,
  required double oldScale,
  required double newScale,
  required double maxScrollExtent,
}) {
  if (oldScale <= 0 || newScale <= 0 || maxScrollExtent <= 0) return 0.0;
  final contentCoord = math.max(0.0, currentOffset) + math.max(0.0, focalCoord);
  final scaledCoord = contentCoord * (newScale / oldScale);
  final target = scaledCoord - math.max(0.0, focalCoord);
  return target.clamp(0.0, maxScrollExtent).toDouble();
}

/// Legacy snap target helper kept exported for compatibility.
double resolveEpgSnapTarget({
  required double pixels,
  required double channelWidth,
  required double minScrollExtent,
  required double maxScrollExtent,
}) {
  final gridSnap = ((pixels / channelWidth).round() * channelWidth).clamp(
    minScrollExtent,
    maxScrollExtent,
  );
  if ((maxScrollExtent - pixels).abs() <= (gridSnap - pixels).abs()) {
    return maxScrollExtent;
  }
  return gridSnap;
}

class _EpgScrollBehavior extends MaterialScrollBehavior {
  const _EpgScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

class _EpgGridScrollBehavior extends MaterialScrollBehavior {
  const _EpgGridScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{};

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      defaultTargetPlatform == TargetPlatform.macOS
          ? const <LogicalKeyboardKey>{}
          : super.pointerAxisModifiers;
}

/// ScrollController with synchronous single-frame offset commit during optical
/// pinch zoom: queues the target scroll offset before `setState` and applies it
/// inside [ScrollPosition.applyContentDimensions] prior to painting, preventing
/// both 1-frame jitter and viewport teardown/gray flashes.
class _EpgPinchScrollController extends ScrollController {
  _EpgPinchScrollController();

  double? _pendingOffset;

  double get effectiveOffset {
    if (_pendingOffset != null) return _pendingOffset!;
    return hasClients ? offset : initialScrollOffset;
  }

  void queuePinchOffset(double target) {
    _pendingOffset = target < 0.0 ? 0.0 : target;
  }

  double? takePendingPinchOffset() {
    final v = _pendingOffset;
    _pendingOffset = null;
    return v;
  }

  void flushPendingOffsetFallback() {
    final pending = takePendingPinchOffset();
    if (pending == null || !hasClients) return;
    final pos = position;
    final clamped = pending
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((pos.pixels - clamped).abs() > 0.5) {
      jumpTo(clamped);
    }
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _EpgPinchScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
      owner: this,
    );
  }
}

class _EpgPinchScrollPosition extends ScrollPositionWithSingleContext {
  _EpgPinchScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    required this.owner,
  });

  final _EpgPinchScrollController owner;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final pending = owner.takePendingPinchOffset();
    if (pending != null) {
      final clamped = pending
          .clamp(minScrollExtent, math.max(minScrollExtent, maxScrollExtent))
          .toDouble();
      if (!hasPixels || (pixels - clamped).abs() > 0.01) {
        correctPixels(clamped);
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

double _effectiveScrollOffset(ScrollController controller) {
  if (controller is _EpgPinchScrollController) {
    return controller.effectiveOffset;
  }
  return controller.hasClients ? controller.offset : 0.0;
}

typedef _PinchLiveUpdateCallback =
    void Function(
      double newZoom, {
      required double startZoom,
      required Offset startFocal,
      required Offset currentFocal,
      required double startGridOffset,
      required double startBodyOffset,
    });

/// Unified 2D diagonal drag + live optical pinch-zoom container.
/// Keeps the child scroll tree mounted continuously (never swapping wrappers)
/// and updates optical zoom + focal-anchored scroll positions in real time
/// against the pinch-start anchor so the grid stays fully rendered with zero
/// gray flashes or jitter.
class _GuideGridScroll extends StatefulWidget {
  const _GuideGridScroll({
    required this.gridController,
    required this.bodyController,
    required this.zoomScale,
    required this.onZoomUpdate,
    this.onPinchUpdate,
    this.onPinchEnd,
    required this.child,
  });

  final ScrollController gridController;
  final ScrollController bodyController;
  final double zoomScale;
  final void Function(double newZoom, Offset localFocalPoint) onZoomUpdate;
  final _PinchLiveUpdateCallback? onPinchUpdate;
  final VoidCallback? onPinchEnd;
  final Widget child;

  @override
  State<_GuideGridScroll> createState() => _GuideGridScrollState();
}

class _GuideGridScrollState extends State<_GuideGridScroll> {
  static const double _trackpadPinchThreshold = 0.001;

  Drag? _horizontalDrag;
  Drag? _verticalDrag;
  bool _pinching = false;
  double _pinchStartZoom = 1.0;
  double _pinchBaseScale = 1.0;
  double _pinchStartGridOffset = 0.0;
  double _pinchStartBodyOffset = 0.0;
  Offset _pinchStartFocal = Offset.zero;
  PointerDeviceKind? _activeKind;

  ScrollPosition? get _horizontalPosition =>
      widget.gridController.hasClients ? widget.gridController.position : null;

  ScrollPosition? get _verticalPosition =>
      widget.bodyController.hasClients ? widget.bodyController.position : null;

  @override
  void dispose() {
    _horizontalDrag?.cancel();
    _verticalDrag?.cancel();
    super.dispose();
  }

  void _disposeHorizontalDrag() => _horizontalDrag = null;
  void _disposeVerticalDrag() => _verticalDrag = null;

  void _startDrags(
    Offset globalPosition,
    Offset localPosition, {
    Duration? sourceTimeStamp,
    PointerDeviceKind? kind,
  }) {
    final details = DragStartDetails(
      sourceTimeStamp: sourceTimeStamp,
      globalPosition: globalPosition,
      localPosition: localPosition,
      kind: kind,
    );
    final horizontal = _horizontalPosition;
    if (horizontal != null && _horizontalDrag == null) {
      _horizontalDrag = horizontal.drag(details, _disposeHorizontalDrag);
    }
    final vertical = _verticalPosition;
    if (vertical != null && _verticalDrag == null) {
      _verticalDrag = vertical.drag(details, _disposeVerticalDrag);
    }
  }

  void _cancelDrags() {
    _horizontalDrag?.cancel();
    _horizontalDrag = null;
    _verticalDrag?.cancel();
    _verticalDrag = null;
  }

  void _beginPinch(double initialScale, Offset localFocalPoint) {
    _pinching = true;
    _pinchStartZoom = widget.zoomScale;
    _pinchBaseScale = initialScale > 0.01 ? initialScale : 1.0;
    _pinchStartGridOffset = _effectiveScrollOffset(widget.gridController);
    _pinchStartBodyOffset = _effectiveScrollOffset(widget.bodyController);
    _pinchStartFocal = localFocalPoint;
    _cancelDrags();
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _activeKind = details.kind;
    final isTrackpad = details.kind == PointerDeviceKind.trackpad;
    if (!isTrackpad && details.pointerCount >= 2) {
      _beginPinch(1.0, details.localFocalPoint);
      return;
    }
    _pinching = false;
    _startDrags(
      details.focalPoint,
      details.localFocalPoint,
      sourceTimeStamp: details.sourceTimeStamp,
      kind: details.kind,
    );
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    final isTrackpad = _activeKind == PointerDeviceKind.trackpad;
    final isTrackpadPinch =
        isTrackpad && (details.scale - 1.0).abs() > _trackpadPinchThreshold;
    final isMultiTouchPinch = !isTrackpad && details.pointerCount >= 2;

    if (isMultiTouchPinch || isTrackpadPinch) {
      if (!_pinching) {
        // Capture current scale as baseline so late 2nd-finger touch never jumps.
        _beginPinch(details.scale, details.localFocalPoint);
      }
      final relScale = details.scale / _pinchBaseScale;
      final rawZoom = _pinchStartZoom * relScale;

      if (widget.onPinchUpdate != null) {
        final nextZoom = applyEpgZoomRubberBand(rawZoom);
        widget.onPinchUpdate!(
          nextZoom,
          startZoom: _pinchStartZoom,
          startFocal: _pinchStartFocal,
          currentFocal: details.localFocalPoint,
          startGridOffset: _pinchStartGridOffset,
          startBodyOffset: _pinchStartBodyOffset,
        );
      } else {
        final nextZoom = rawZoom
            .clamp(epgMinZoomScale, epgMaxZoomScale)
            .toDouble();
        widget.onZoomUpdate(nextZoom, details.localFocalPoint);
      }
      return;
    }

    // Ignore trailing 1-finger frames while lifting fingers after a pinch.
    if (_pinching) return;

    if (_horizontalDrag == null && _verticalDrag == null) {
      _startDrags(
        details.focalPoint,
        details.localFocalPoint,
        sourceTimeStamp: details.sourceTimeStamp,
        kind: _activeKind,
      );
    }
    final d = details.focalPointDelta;
    _horizontalDrag?.update(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: Offset(d.dx, 0.0),
        primaryDelta: d.dx,
        globalPosition: details.focalPoint,
        localPosition: details.localFocalPoint,
      ),
    );
    _verticalDrag?.update(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: Offset(0.0, d.dy),
        primaryDelta: d.dy,
        globalPosition: details.focalPoint,
        localPosition: details.localFocalPoint,
      ),
    );
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    _activeKind = null;
    if (_pinching) {
      _pinching = false;
      widget.onPinchEnd?.call();
      return;
    }
    final velocity = details.velocity.pixelsPerSecond;
    _horizontalDrag?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(velocity.dx, 0.0)),
        primaryVelocity: velocity.dx,
      ),
    );
    _verticalDrag?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(0.0, velocity.dy)),
        primaryVelocity: velocity.dy,
      ),
    );
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScaleEvent && event.scale != 1.0) {
      final nextZoom = (widget.zoomScale * event.scale)
          .clamp(epgMinZoomScale, epgMaxZoomScale)
          .toDouble();
      widget.onZoomUpdate(nextZoom, event.localPosition);
      return;
    }
    if (event is PointerScrollEvent) {
      final dx = event.scrollDelta.dx;
      final dy = event.scrollDelta.dy;
      if (dx != 0.0 && dy != 0.0) {
        final horizontal = _horizontalPosition;
        if (horizontal != null && horizontal.hasPixels) {
          final target = (horizontal.pixels + dx).clamp(
            horizontal.minScrollExtent,
            horizontal.maxScrollExtent,
          );
          if (target != horizontal.pixels) {
            horizontal.jumpTo(target.toDouble());
          }
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: RawGestureDetector(
        gestures: <Type, GestureRecognizerFactory>{
          ScaleGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
                () => ScaleGestureRecognizer(
                  supportedDevices: const <PointerDeviceKind>{
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.stylus,
                    PointerDeviceKind.invertedStylus,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.unknown,
                  },
                  allowedButtonsFilter: (int buttons) =>
                      buttons == kPrimaryButton,
                ),
                (ScaleGestureRecognizer instance) {
                  instance
                    ..onStart = _handleScaleStart
                    ..onUpdate = _handleScaleUpdate
                    ..onEnd = _handleScaleEnd
                    ..dragStartBehavior = DragStartBehavior.start
                    ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                      context,
                    );
                },
              ),
        },
        child: ScrollConfiguration(
          behavior: const _EpgGridScrollBehavior(),
          child: SingleChildScrollView(
            controller: widget.gridController,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Legacy exported breakpoint constant kept for callers.
const double epgInlineBandBreakpoint = 600;

class EpgScreen extends ConsumerStatefulWidget {
  const EpgScreen({super.key});

  @override
  ConsumerState<EpgScreen> createState() => _EpgScreenState();
}

class _EpgScreenState extends ConsumerState<EpgScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  DateTime? _visibleDay;
  final ValueNotifier<DateTime?> _visibleDayNotifier = ValueNotifier<DateTime?>(
    null,
  );
  bool _scrolledToNow = false;
  int _selectedBand = terrestrialBroadcastingType;

  final _leftRulerController = _EpgPinchScrollController();
  final _rightRulerController = _EpgPinchScrollController();
  final _bodyController = _EpgPinchScrollController();
  final _gridController = _EpgPinchScrollController();
  final FocusNode _topBarFocusNode = FocusNode(debugLabel: 'epgTopBar');
  final FocusNode _gridFocusNode = FocusNode(debugLabel: 'epgGrid');
  final GlobalKey _gridViewportKey = GlobalKey();
  late final Map<int, bool Function()> _tabBackHandlers;
  late final Map<int, bool Function()> _tabInitialFocusHandlers;
  bool _pendingInitialGridFocus = false;
  bool _syncing = false;
  String? _pendingFocusTileKey;
  LiveWatchedChannelTarget? _pendingReturnTarget;
  double _lastChannelWidth = 180.0;
  double _lastLogicalTotalW = 0.0;
  double _lastLogicalTotalH = 0.0;
  double _zoomScale = 1.0;
  bool _showZoomBadge = false;
  Timer? _zoomBadgeTimer;
  int _headerDropEpoch = 0;

  late final AnimationController _zoomBounceController;
  double _bounceFromZoom = 1.0;
  double _bounceToZoom = 1.0;
  double _bounceStartGridOffset = 0.0;
  double _bounceStartBodyOffset = 0.0;
  Offset _bounceAnchorFocal = Offset.zero;
  Offset _lastPinchFocal = Offset.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _zoomBounceController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 260),
        )
          ..addListener(_handleZoomBounceTick)
          ..addStatusListener(_handleZoomBounceStatus);
    _linkBodyToRulers();
    _tabBackHandlers = ref.read(tabBackHandlersProvider);
    _tabInitialFocusHandlers = ref.read(tabInitialFocusHandlersProvider);
    _tabBackHandlers[AppTabs.epg] = _handleBackFromGrid;
    _tabInitialFocusHandlers[AppTabs.epg] = _focusInitialEpgTile;
  }

  void _linkBodyToRulers() {
    _bodyController.addListener(() {
      if (_syncing) return;
      _syncing = true;
      final offset = _bodyController.offset;
      if (_leftRulerController.hasClients &&
          (_leftRulerController.offset - offset).abs() > 0.5) {
        _leftRulerController.jumpTo(offset);
      }
      if (_rightRulerController.hasClients &&
          (_rightRulerController.offset - offset).abs() > 0.5) {
        _rightRulerController.jumpTo(offset);
      }
      _syncing = false;
    });
  }

  void _applyOpticalZoomStep(
    double targetZoom, {
    required double startZoom,
    required Offset startFocal,
    required Offset currentFocal,
    required double startGridOffset,
    required double startBodyOffset,
  }) {
    final bounded = targetZoom
        .clamp(
          epgMinZoomScale - _epgZoomMaxUnderBounce,
          epgMaxZoomScale + _epgZoomMaxOverBounce,
        )
        .toDouble();
    final startVisual = _epgOpticalVisualScale(startZoom);
    final newVisual = _epgOpticalVisualScale(bounded);
    final ratio = startVisual > 0 ? (newVisual / startVisual) : 1.0;

    final rawX =
        (math.max(0.0, startGridOffset) + math.max(0.0, startFocal.dx)) *
            ratio -
        math.max(0.0, currentFocal.dx);
    final rawY =
        (math.max(0.0, startBodyOffset) + math.max(0.0, startFocal.dy)) *
            ratio -
        math.max(0.0, currentFocal.dy);

    final double newMaxX;
    if (_gridController.hasClients) {
      final vpW = _gridController.position.viewportDimension;
      newMaxX = _lastLogicalTotalW > 0
          ? math.max(0.0, _lastLogicalTotalW * newVisual - vpW)
          : double.infinity;
    } else {
      newMaxX = double.infinity;
    }
    final double newMaxY;
    if (_bodyController.hasClients) {
      final vpH = _bodyController.position.viewportDimension;
      newMaxY = _lastLogicalTotalH > 0
          ? math.max(0.0, _lastLogicalTotalH * newVisual - vpH)
          : double.infinity;
    } else {
      newMaxY = double.infinity;
    }

    final targetX = rawX.clamp(0.0, newMaxX).toDouble();
    final targetY = rawY.clamp(0.0, newMaxY).toDouble();

    if ((bounded - _zoomScale).abs() < 0.0005) {
      if (_gridController.hasClients &&
          (_gridController.offset - targetX).abs() > 0.5) {
        _gridController.jumpTo(
          targetX.clamp(0.0, _gridController.position.maxScrollExtent),
        );
      }
      if (_bodyController.hasClients &&
          (_bodyController.offset - targetY).abs() > 0.5) {
        _bodyController.jumpTo(
          targetY.clamp(0.0, _bodyController.position.maxScrollExtent),
        );
      }
      return;
    }

    _gridController.queuePinchOffset(targetX);
    _bodyController.queuePinchOffset(targetY);
    _leftRulerController.queuePinchOffset(targetY);
    _rightRulerController.queuePinchOffset(targetY);
    setState(() {
      _zoomScale = bounded;
      _showZoomBadge = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _gridController.flushPendingOffsetFallback();
      _bodyController.flushPendingOffsetFallback();
      _leftRulerController.flushPendingOffsetFallback();
      _rightRulerController.flushPendingOffsetFallback();
    });
  }

  void _handlePinchLiveUpdate(
    double newZoom, {
    required double startZoom,
    required Offset startFocal,
    required Offset currentFocal,
    required double startGridOffset,
    required double startBodyOffset,
  }) {
    if (_zoomBounceController.isAnimating) {
      _zoomBounceController.stop();
    }
    _zoomBadgeTimer?.cancel();
    _lastPinchFocal = currentFocal;
    _applyOpticalZoomStep(
      newZoom,
      startZoom: startZoom,
      startFocal: startFocal,
      currentFocal: currentFocal,
      startGridOffset: startGridOffset,
      startBodyOffset: startBodyOffset,
    );
  }

  void _handleZoomBounceTick() {
    if (!mounted) return;
    final t = const Cubic(0.18, 0.89, 0.32, 1.0)
        .transform(_zoomBounceController.value);
    final interpZoom = _bounceFromZoom + (_bounceToZoom - _bounceFromZoom) * t;
    _applyOpticalZoomStep(
      interpZoom,
      startZoom: _bounceFromZoom,
      startFocal: _bounceAnchorFocal,
      currentFocal: _bounceAnchorFocal,
      startGridOffset: _bounceStartGridOffset,
      startBodyOffset: _bounceStartBodyOffset,
    );
  }

  void _handleZoomBounceStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    if ((_zoomScale - _bounceToZoom).abs() >= 0.0005) {
      _applyOpticalZoomStep(
        _bounceToZoom,
        startZoom: _bounceFromZoom,
        startFocal: _bounceAnchorFocal,
        currentFocal: _bounceAnchorFocal,
        startGridOffset: _bounceStartGridOffset,
        startBodyOffset: _bounceStartBodyOffset,
      );
    }
    _scheduleZoomBadgeHide();
  }

  void _scheduleZoomBadgeHide() {
    _zoomBadgeTimer?.cancel();
    _zoomBadgeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _showZoomBadge = false);
    });
  }

  void _handlePinchEnd() {
    if (_zoomScale > epgMaxZoomScale + 0.0005 ||
        _zoomScale < epgMinZoomScale - 0.0005) {
      _zoomBadgeTimer?.cancel();
      _bounceFromZoom = _zoomScale;
      _bounceToZoom = _zoomScale
          .clamp(epgMinZoomScale, epgMaxZoomScale)
          .toDouble();
      _bounceStartGridOffset = _effectiveScrollOffset(_gridController);
      _bounceStartBodyOffset = _effectiveScrollOffset(_bodyController);
      _bounceAnchorFocal = _lastPinchFocal;
      unawaited(_zoomBounceController.forward(from: 0.0));
      return;
    }
    _scheduleZoomBadgeHide();
  }

  void _handleZoomUpdate(double newZoom, Offset localFocalPoint) {
    final clamped = newZoom.clamp(epgMinZoomScale, epgMaxZoomScale).toDouble();
    _handlePinchLiveUpdate(
      clamped,
      startZoom: _zoomScale,
      startFocal: localFocalPoint,
      currentFocal: localFocalPoint,
      startGridOffset: _effectiveScrollOffset(_gridController),
      startBodyOffset: _effectiveScrollOffset(_bodyController),
    );
    _handlePinchEnd();
  }

  void _resetZoom() {
    if (_zoomBounceController.isAnimating) {
      _zoomBounceController.stop();
    }
    _zoomBadgeTimer?.cancel();
    if ((_zoomScale - 1.0).abs() < 0.002 && !_showZoomBadge) return;
    final oldVisual = _epgOpticalVisualScale(_zoomScale);
    final newVisual = _epgOpticalVisualScale(1.0);
    final oldGridOffset = _effectiveScrollOffset(_gridController);
    final oldBodyOffset = _effectiveScrollOffset(_bodyController);
    if ((oldVisual - newVisual).abs() >= 0.002) {
      if (_gridController.hasClients) {
        final vpW = _gridController.position.viewportDimension;
        final newMaxX = _lastLogicalTotalW > 0
            ? math.max(0.0, _lastLogicalTotalW * newVisual - vpW)
            : _gridController.position.maxScrollExtent;
        final targetX = computeZoomAnchoredOffset(
          currentOffset: oldGridOffset,
          focalCoord: vpW / 2,
          oldScale: oldVisual,
          newScale: newVisual,
          maxScrollExtent: newMaxX,
        );
        _gridController.queuePinchOffset(targetX);
      }
      if (_bodyController.hasClients) {
        final vpH = _bodyController.position.viewportDimension;
        final newMaxY = _lastLogicalTotalH > 0
            ? math.max(0.0, _lastLogicalTotalH * newVisual - vpH)
            : _bodyController.position.maxScrollExtent;
        final targetY = computeZoomAnchoredOffset(
          currentOffset: oldBodyOffset,
          focalCoord: vpH / 2,
          oldScale: oldVisual,
          newScale: newVisual,
          maxScrollExtent: newMaxY,
        );
        _bodyController.queuePinchOffset(targetY);
        _leftRulerController.queuePinchOffset(targetY);
        _rightRulerController.queuePinchOffset(targetY);
      }
    }
    setState(() {
      _zoomScale = 1.0;
      _showZoomBadge = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _gridController.flushPendingOffsetFallback();
      _bodyController.flushPendingOffsetFallback();
      _leftRulerController.flushPendingOffsetFallback();
      _rightRulerController.flushPendingOffsetFallback();
    });
  }

  Timer? _resumeRefreshTimer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        ref.read(tabIndexProvider) == AppTabs.epg) {
      _resumeRefreshTimer?.cancel();
      _resumeRefreshTimer = Timer(const Duration(milliseconds: 700), () {
        if (!mounted || ref.read(tabIndexProvider) != AppTabs.epg) return;
        _refreshOnReveal();
      });
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _resumeRefreshTimer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_tabBackHandlers[AppTabs.epg] == _handleBackFromGrid) {
      _tabBackHandlers.remove(AppTabs.epg);
    }
    if (_tabInitialFocusHandlers[AppTabs.epg] == _focusInitialEpgTile) {
      _tabInitialFocusHandlers.remove(AppTabs.epg);
    }
    _zoomBadgeTimer?.cancel();
    _zoomBounceController.dispose();
    _resumeRefreshTimer?.cancel();
    _topBarFocusNode.dispose();
    _gridFocusNode.dispose();
    _leftRulerController.dispose();
    _rightRulerController.dispose();
    _bodyController.dispose();
    _gridController.dispose();
    _visibleDayNotifier.dispose();
    super.dispose();
  }

  FutureProvider<EpgGuide> _guideProviderForBand(RegisteredNasne reg, int band) {
    return switch (band) {
      bsBroadcastingType => bsEpgGuideProvider(reg),
      csBroadcastingType => csEpgGuideProvider(reg),
      _ => epgGuideProvider(reg),
    };
  }

  Map<int, List<int>> _watchLogosForBand(RegisteredNasne reg, int band) =>
      switch (band) {
        bsBroadcastingType =>
          ref.watch(bsChannelLogosProvider(reg)).value ??
          const <int, List<int>>{},
        csBroadcastingType =>
          ref.watch(csChannelLogosProvider(reg)).value ??
          const <int, List<int>>{},
        _ =>
          ref.watch(channelLogosProvider(reg)).value ??
          const <int, List<int>>{},
      };

  void _invalidateBandForReg(
    RegisteredNasne reg,
    int band, {
    bool includeLogos = false,
  }) {
    switch (band) {
      case bsBroadcastingType:
        ref.invalidate(bsChannelsProvider(reg));
        ref.invalidate(bsEpgGuideProvider(reg));
      case csBroadcastingType:
        ref.invalidate(csChannelsProvider(reg));
        ref.invalidate(csEpgGuideProvider(reg));
      default:
        ref.invalidate(channelsProvider(reg));
        ref.invalidate(epgGuideProvider(reg));
    }
    if (includeLogos) {
      unawaited(
        invalidateChannelLogosWithCacheReset(
          ref,
          reg,
          broadcastingType: band,
        ),
      );
    }
  }

  bool _hasCsChannels(List<RegisteredNasne> activeRegs) {
    if (_selectedBand == csBroadcastingType) return true;
    for (final r in activeRegs) {
      final channels = ref.watch(csChannelsProvider(r)).value;
      if (channels != null && channels.isNotEmpty) return true;
    }
    return false;
  }

  Future<void> _refreshEpgBand(List<RegisteredNasne> activeRegs) async {
    final band = _selectedBand;
    for (final r in activeRegs) {
      ref.invalidate(schedulesProvider(r));
      _invalidateBandForReg(r, band, includeLogos: true);
    }
    await Future.wait([
      for (final r in activeRegs)
        ref
            .read(_guideProviderForBand(r, band).future)
            .then<void>((_) {}, onError: (_) {}),
    ]);
  }

  RegisteredNasne? _resolveActiveEpgReg(
    List<RegisteredNasne> regs,
    RegisteredNasne? selected,
  ) {
    if (regs.isEmpty) return selected;
    final band = _selectedBand;
    if (selected != null) {
      final async = ref.read(_guideProviderForBand(selected, band));
      if (!async.hasError) return selected;
    }
    for (final r in regs) {
      final async = ref.read(_guideProviderForBand(r, band));
      if (!async.hasError) return r;
    }
    return selected ?? regs.first;
  }

  void _refreshBandOnSwitch(int band) {
    final regs =
        ref.read(registrationsProvider).value ?? const <RegisteredNasne>[];
    final selected = ref.read(selectedRegistrationProvider);
    final activeRegs = regs.isNotEmpty
        ? regs
        : (selected != null ? [selected] : const <RegisteredNasne>[]);
    for (final r in activeRegs) {
      final sched = ref.read(schedulesProvider(r));
      if (sched.hasValue && !sched.isLoading) {
        ref.invalidate(schedulesProvider(r));
      }
    }
    final target = _resolveActiveEpgReg(activeRegs, selected);
    if (target == null) return;
    final provider = _guideProviderForBand(target, band);
    final current = ref.read(provider);
    if (current.hasValue && !current.isLoading) {
      ref.invalidate(provider);
    }
  }

  void _refreshOnReveal() => _refreshBandOnSwitch(_selectedBand);

  Future<void> _handleWatchFromGuide(
    RegisteredNasne guideReg,
    Channel channel,
  ) async {
    final returned = await openLiveChannelForEpg(
      context,
      ref,
      reg: guideReg,
      channel: channel,
    );
    if (!mounted) return;
    final regs =
        ref.read(registrationsProvider).value ?? const <RegisteredNasne>[];
    final selected = ref.read(selectedRegistrationProvider);
    final activeRegs = regs.isNotEmpty
        ? regs
        : (selected != null ? [selected] : const <RegisteredNasne>[]);
    for (final r in activeRegs) {
      final sched = ref.read(schedulesProvider(r));
      if (sched.hasValue && !sched.isLoading) {
        ref.invalidate(schedulesProvider(r));
      }
    }
    if (returned != null) {
      _applyLiveReturnTarget(returned);
    }
  }

  void _applyLiveReturnTarget(LiveWatchedChannelTarget target) {
    final bandType = target.bandType;
    if (bandType == terrestrialBroadcastingType ||
        bandType == bsBroadcastingType ||
        bandType == csBroadcastingType) {
      _selectedBand = bandType!;
    }
    _visibleDay = _jstDateOf(target.exitedAt);
    _visibleDayNotifier.value = _visibleDay;
    _scrolledToNow = true;
    _pendingReturnTarget = target;
    setState(() {});
  }

  void _scheduleLiveReturnCursorSync(
    EpgGuide visibleGuide,
    LiveWatchedChannelTarget target,
  ) {
    _pendingReturnTarget = null;
    final match = findEpgTileTargetForLiveChannel(
      guide: visibleGuide,
      targetChannel: target.channel,
      now: target.exitedAt,
    );
    if (match == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final from = visibleGuide.from;
      final to = visibleGuide.to;
      if (from != null && to != null && visibleGuide.services.isNotEmpty) {
        final firstDay = _jstDateOf(from);
        final timelineStart = _jstDayStart(firstDay);
        if (_gridController.hasClients) {
          final cw = _lastChannelWidth;
          final colOffset = match.serviceIndex * cw;
          final curOffset = _gridController.offset;
          final viewportW = _gridController.position.viewportDimension;
          if (colOffset < curOffset || colOffset + cw > curOffset + viewportW) {
            final centered = colOffset - math.max(0.0, (viewportW - cw) / 2);
            _gridController.jumpTo(
              centered.clamp(
                _gridController.position.minScrollExtent,
                _gridController.position.maxScrollExtent,
              ),
            );
          }
        }
        if (_bodyController.hasClients) {
          final startMin = math.max(
            0,
            match.event.start.difference(timelineStart).inMinutes,
          );
          final targetY = math.max(
            0.0,
            (startMin - 60) * _epgOpticalPxPerMinute(_zoomScale),
          );
          _bodyController.jumpTo(
            targetY.clamp(
              _bodyController.position.minScrollExtent,
              _bodyController.position.maxScrollExtent,
            ),
          );
        }
      }
      setState(() {
        _pendingFocusTileKey = match.tileKey;
      });
    });
  }

  List<FocusNode> _sortedFocusableDescendants(FocusNode root) {
    final targets = root.traversalDescendants
        .where(
          (n) => n.canRequestFocus && !n.skipTraversal && n.context != null,
        )
        .toList();
    targets.sort((a, b) => a.rect.center.dx.compareTo(b.rect.center.dx));
    return targets;
  }

  FocusNode _nearestHorizontally(List<FocusNode> targets, double targetDx) {
    var best = targets.first;
    var bestDist = (best.rect.center.dx - targetDx).abs();
    for (var i = 1; i < targets.length; i++) {
      final d = (targets[i].rect.center.dx - targetDx).abs();
      if (d < bestDist) {
        best = targets[i];
        bestDist = d;
      }
    }
    return best;
  }

  bool _focusLeftNavigationRail(double referenceY) {
    final epgBox = context.findRenderObject() as RenderBox?;
    if (epgBox == null || !epgBox.attached || !epgBox.hasSize) return false;
    final epgLeft = epgBox.localToGlobal(Offset.zero).dx;
    if (epgLeft <= 1.0) return false;
    final scope =
        FocusManager.instance.primaryFocus?.nearestScope ??
        _topBarFocusNode.nearestScope;
    if (scope == null) return false;
    final leftNodes = scope.traversalDescendants.where((n) {
      if (!n.canRequestFocus || n.skipTraversal || n.context == null) {
        return false;
      }
      final r = n.rect;
      return r.width > 0 && r.height > 0 && r.right <= epgLeft + 2.0;
    }).toList();
    if (leftNodes.isEmpty) return false;
    leftNodes.sort(
      (a, b) => (a.rect.center.dy - referenceY).abs().compareTo(
        (b.rect.center.dy - referenceY).abs(),
      ),
    );
    leftNodes.first.requestFocus();
    return true;
  }

  void _focusTopBar({double? preferredDx, bool preferLast = false}) {
    final targets = _sortedFocusableDescendants(_topBarFocusNode);
    if (targets.isEmpty) return;
    if (preferredDx == null) {
      (preferLast ? targets.last : targets.first).requestFocus();
      return;
    }
    _nearestHorizontally(targets, preferredDx).requestFocus();
  }

  bool _focusInitialEpgTile() {
    if (_focusVisibleGridTile()) {
      _pendingInitialGridFocus = false;
      return true;
    }
    _pendingInitialGridFocus = true;
    return false;
  }

  bool _focusVisibleGridTile({double? preferredDx}) {
    final vpBox =
        _gridViewportKey.currentContext?.findRenderObject() as RenderBox?;
    final Rect? vp = (vpBox != null && vpBox.attached && vpBox.hasSize)
        ? vpBox.localToGlobal(Offset.zero) & vpBox.size
        : null;
    final allNodes = _gridFocusNode.traversalDescendants
        .where(
          (n) => n.canRequestFocus && !n.skipTraversal && n.context != null,
        )
        .toList();
    if (allNodes.isEmpty) return false;
    final topSafe = vp != null ? vp.top + _headerHeight + 4.0 : 0.0;
    final visibleNodes = [
      for (final n in allNodes)
        if (() {
          final r = n.rect;
          if (r.width <= 0 || r.height <= 0) return false;
          if (vp != null) {
            return r.bottom > topSafe &&
                r.top < vp.bottom - 2.0 &&
                r.right > vp.left + 6.0 &&
                r.left < vp.right - 2.0;
          }
          return r.bottom > 0 && r.right > 0;
        }())
          n,
    ];
    final pool = visibleNodes.isNotEmpty ? visibleNodes : allNodes;
    final refDx = preferredDx ?? (vp != null ? vp.left : 0.0);
    var minColDx = double.infinity;
    for (final n in pool) {
      final d = (n.rect.center.dx - refDx).abs();
      if (d < minColDx) minColDx = d;
    }
    final columnTiles = pool
        .where((n) => (n.rect.center.dx - refDx).abs() <= minColDx + 16.0)
        .toList();
    columnTiles.sort((a, b) => a.rect.top.compareTo(b.rect.top));
    final chosen = columnTiles.first;
    chosen.requestFocus();
    if (vp != null && chosen.rect.top < topSafe && chosen.context != null) {
      unawaited(
        Scrollable.ensureVisible(
          chosen.context!,
          duration: const Duration(milliseconds: 120),
          alignment: 0.08,
        ),
      );
    }
    return true;
  }

  KeyEventResult _handleTopBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final targets = _sortedFocusableDescendants(_topBarFocusNode);
    if (targets.isEmpty) return KeyEventResult.ignored;
    final curIdx = targets.indexWhere((n) => n.hasPrimaryFocus || n.hasFocus);
    final cur = curIdx >= 0 ? targets[curIdx] : targets.first;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowRight) {
      if (curIdx < 0) {
        targets.first.requestFocus();
      } else if (curIdx + 1 < targets.length) {
        targets[curIdx + 1].requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (curIdx > 0) {
        targets[curIdx - 1].requestFocus();
      } else {
        _focusLeftNavigationRail(cur.rect.center.dy);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusVisibleGridTile(preferredDx: cur.rect.center.dx);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Fire TV Back handler for EPG:
  /// 1st Back (from programme grid) -> Search icon on top bar (Left steps
  /// across Band -> Date -> Now -> Refresh -> Left NavigationRail).
  /// 2nd Back (from top bar) -> returns false so AppShell focuses left rail.
  bool _handleBackFromGrid() {
    if (!_gridFocusNode.hasFocus) return false;
    _focusTopBar(preferLast: true);
    return true;
  }

  static DateTime _jstDateOf(DateTime instant) {
    final jst = instant.toUtc().add(const Duration(hours: 9));
    return DateTime.utc(jst.year, jst.month, jst.day);
  }

  static DateTime _jstDayStart(DateTime jstDate) =>
      jstDate.subtract(const Duration(hours: 9));

  static String _weekdayCharForJstDate(DateTime jstDate) {
    const chars = ['月', '火', '水', '木', '金', '土', '日'];
    return chars[(jstDate.weekday - 1).clamp(0, 6)];
  }

  String _bandShortLabel(int band) => switch (band) {
    bsBroadcastingType => 'BS',
    csBroadcastingType => 'CS',
    _ => '地上',
  };

  void _jumpToNow(List<DateTime> days) {
    if (!_bodyController.hasClients || days.isEmpty) return;
    final guideStart = _jstDayStart(days.first);
    final now = DateTime.now();
    final minutes = now.difference(guideStart).inMinutes - 60;
    final pxPerMin = _epgOpticalPxPerMinute(_zoomScale);
    final rawTarget = math.max(0.0, minutes * pxPerMin);
    final clamped = rawTarget.clamp(
      0.0,
      _bodyController.position.maxScrollExtent,
    );
    unawaited(
      _bodyController.animateTo(
        clamped,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
    final today = _jstDateOf(now);
    if (days.contains(today)) {
      _visibleDayNotifier.value = today;
      setState(() => _visibleDay = today);
    }
  }

  void _jumpToDay(DateTime day, DateTime firstDay) {
    _visibleDayNotifier.value = day;
    setState(() => _visibleDay = day);
    if (!_bodyController.hasClients) return;
    final dayIdx = day.difference(firstDay).inDays;
    final pxPerMin = _epgOpticalPxPerMinute(_zoomScale);
    final target = (dayIdx * 1440.0 * pxPerMin).clamp(
      0.0,
      _bodyController.position.maxScrollExtent,
    );
    unawaited(
      _bodyController.animateTo(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uiStyle = ref.watch(appUiStyleProvider);
    setAppTorneTypography(uiStyle.isTorne);
    if (uiStyle.isClassic) {
      return const EpgClassicView();
    }
    _tabBackHandlers[AppTabs.epg] = _handleBackFromGrid;
    _tabInitialFocusHandlers[AppTabs.epg] = _focusInitialEpgTile;
    ref.listen<int>(tabIndexProvider, (prev, next) {
      if (prev != AppTabs.epg && next == AppTabs.epg) {
        setState(() => _headerDropEpoch++);
        _refreshOnReveal();
      }
    });
    final reg = ref.watch(selectedRegistrationProvider);
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final activeRegs = regs.length > 1
        ? regs
        : (reg != null ? [reg] : const <RegisteredNasne>[]);
    final showCs = _hasCsChannels(activeRegs);
    final p = TornePalette.of(context);

    if (reg == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text('番組表', style: appDisplayHeadingTextStyle()),
        ),
        body: NoDeviceView(
          onRegister: () =>
              ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
        ),
      );
    }

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: p.canvasGradient),
        child: ScrollConfiguration(
          behavior: const _EpgScrollBehavior(),
          child: _buildBandGuide(reg, activeRegs, showCs: showCs),
        ),
      ),
    );
  }

  Widget _buildBandGuide(
    RegisteredNasne reg,
    List<RegisteredNasne> activeRegs, {
    required bool showCs,
  }) {
    final p = TornePalette.of(context);
    final band = _selectedBand;
    final isMultiNasne = activeRegs.length > 1;
    var guideReg = reg;
    var guideAsync = ref.watch(_guideProviderForBand(reg, band));
    if (isMultiNasne && guideAsync.hasError) {
      for (final candidate in activeRegs) {
        if (candidate.host == reg.host) continue;
        final candidateAsync = ref.watch(_guideProviderForBand(candidate, band));
        if (!candidateAsync.hasError) {
          guideReg = candidate;
          guideAsync = candidateAsync;
          break;
        }
      }
    }
    final ownedSchedules = <OwnedRecordSchedule>[
      for (final r in activeRegs)
        for (final s
            in (ref.watch(schedulesProvider(r)).value ??
                const <RecordSchedule>[]))
          OwnedRecordSchedule(reg: r, schedule: s),
    ];
    final recordingTitles = <RecordedTitle>[
      for (final r in activeRegs)
        if (ref.watch(titlesProvider(r).exists))
          ...(ref
                  .watch(titlesProvider(r))
                  .value
                  ?.titles
                  .where((t) => t.recordingFlag) ??
              const <RecordedTitle>[]),
    ];
    final reservedStyle = ref.watch(epgReservedStyleProvider);
    final logos = _watchLogosForBand(guideReg, band);
    final showSubchannels = ref.watch(showSubchannelsProvider);
    final hiddenGenres = ref.watch(hiddenEpgGenresProvider);

    final guideValue = guideAsync.value;
    final visibleGuide = guideValue != null
        ? guideWithSubchannelSetting(guideValue, showSubchannels)
        : null;

    final List<DateTime> days;
    if (visibleGuide != null &&
        visibleGuide.from != null &&
        visibleGuide.to != null &&
        visibleGuide.services.isNotEmpty) {
      final firstDay = _jstDateOf(visibleGuide.from!);
      final lastDay = _jstDateOf(
        visibleGuide.to!.subtract(const Duration(seconds: 1)),
      );
      days = <DateTime>[
        for (
          var d = firstDay;
          !d.isAfter(lastDay) && d.difference(firstDay).inDays < 366;
          d = d.add(const Duration(days: 1))
        )
          d,
      ];
    } else {
      days = const [];
    }

    final today = _jstDateOf(DateTime.now());
    final activeDay = days.isNotEmpty
        ? (_visibleDay != null && days.contains(_visibleDay)
              ? _visibleDay!
              : (days.contains(today) ? today : days.first))
        : today;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            unawaited(_refreshEpgBand(activeRegs)),
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): () =>
            unawaited(_refreshEpgBand(activeRegs)),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () =>
            unawaited(_refreshEpgBand(activeRegs)),
      },
      child: Column(
        children: [
          TorneHeaderDropEntrance(
            triggerEpoch: _headerDropEpoch,
            child: _buildSymmetricTopChrome(
              p: p,
              activeRegs: activeRegs,
              guideReg: guideReg,
              days: days,
              activeDay: activeDay,
              today: today,
              showCs: showCs,
            ),
          ),
          Expanded(
            child: guideAsync.when(
              skipLoadingOnReload: true,
              skipLoadingOnRefresh: guideAsync.hasValue,
              loading: () => const LoadingView(),
              error: (err, _) => ErrorView(
                message: userMessageForError(err),
                onRetry: () => _invalidateBandForReg(guideReg, band),
              ),
              data: (guide) {
                final resolved = visibleGuide!;
                if (days.isEmpty || resolved.services.isEmpty) {
                  return const Center(child: Text('番組データがありません。'));
                }
                if (_pendingReturnTarget != null) {
                  _scheduleLiveReturnCursorSync(
                    resolved,
                    _pendingReturnTarget!,
                  );
                }
                final pendingKey = _pendingFocusTileKey;
                return _ContinuousGuideView(
                  reg: guideReg,
                  ref: ref,
                  activeRegs: activeRegs,
                  guide: resolved,
                  days: days,
                  ownedSchedules: ownedSchedules,
                  isMultiNasne: isMultiNasne,
                  recordingTitles: recordingTitles,
                  reservedStyle: reservedStyle,
                  hiddenGenres: hiddenGenres,
                  onWatchEvent: (ch) =>
                      unawaited(_handleWatchFromGuide(guideReg, ch)),
                  logos: logos,
                  leftRulerController: _leftRulerController,
                  rightRulerController: _rightRulerController,
                  bodyController: _bodyController,
                  gridController: _gridController,
                  gridFocusNode: _gridFocusNode,
                  gridViewportKey: _gridViewportKey,
                  onJumpToTopBar: _focusTopBar,
                  onEscapeLeftToRail: _focusLeftNavigationRail,
                  scrolledToNow: _scrolledToNow,
                  onScrolledToNow: () {
                    _scrolledToNow = true;
                    if (_pendingInitialGridFocus &&
                        ref.read(uiControlModeProvider).isTv &&
                        ref.read(tabIndexProvider) == AppTabs.epg) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted || !_pendingInitialGridFocus) return;
                        if (_focusVisibleGridTile()) {
                          _pendingInitialGridFocus = false;
                        }
                      });
                    }
                  },
                  onVisibleDayChanged: (day) {
                    if (_visibleDayNotifier.value != day && mounted) {
                      _visibleDayNotifier.value = day;
                    }
                  },
                  onChannelWidthChanged: (w) => _lastChannelWidth = w,
                  onLogicalSizeChanged: (size) {
                    _lastLogicalTotalW = size.width;
                    _lastLogicalTotalH = size.height;
                  },
                  zoomScale: _zoomScale,
                  showZoomBadge: _showZoomBadge,
                  onZoomUpdate: _handleZoomUpdate,
                  onPinchUpdate: _handlePinchLiveUpdate,
                  onPinchEnd: _handlePinchEnd,
                  onResetZoom: _resetZoom,
                  onRefresh: () => _refreshEpgBand(activeRegs),
                  pendingFocusTileKey: pendingKey,
                  onPendingFocusClaimed: pendingKey == null
                      ? null
                      : () {
                          if (mounted && _pendingFocusTileKey == pendingKey) {
                            setState(() => _pendingFocusTileKey = null);
                          }
                        },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Symmetric 5-column EPG Top Chrome (`44px | 1fr | 1.15fr | 1fr | 44px`),
  /// keeping the active date mathematically dead-center on every viewport.
  Widget _buildSymmetricTopChrome({
    required TornePalette p,
    required List<RegisteredNasne> activeRegs,
    required RegisteredNasne guideReg,
    required List<DateTime> days,
    required DateTime activeDay,
    required DateTime today,
    required bool showCs,
  }) {
    final topInset = MediaQuery.paddingOf(context).top;
    final uiMode = ref.watch(uiControlModeProvider);
    String formatTopDate(DateTime day) =>
        '${day.day.toString().padLeft(2, '0')}日(${_weekdayCharForJstDate(day)})';

    Widget hairline() => Container(
      width: 1,
      height: double.infinity,
      color: p.isDark
          ? Colors.black.withValues(alpha: 0.36)
          : Colors.black.withValues(alpha: 0.12),
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          width: 0.5,
          color: p.isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.65),
        ),
      ),
    );

    return Focus(
      focusNode: _topBarFocusNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleTopBarKeyEvent,
      child: Container(
        height: topInset + 36,
        padding: EdgeInsets.only(top: topInset),
        decoration: BoxDecoration(
          gradient: p.chromeTopGradient,
          border: Border(
            bottom: BorderSide(color: p.epgDividerGold, width: 1.5),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Col 1 (44px): empty spacer on touch (pull-to-refresh), focusable
            // refresh icon on TV/desktop (balances Search on far right).
            SizedBox(
              width: 44,
              child: uiMode.isTouch
                  ? const SizedBox.shrink()
                  : _EpgTopIconButton(
                      icon: Icons.refresh,
                      tooltip: '更新',
                      onTap: () => unawaited(_refreshEpgBand(activeRegs)),
                    ),
            ),
            hairline(),
            // Col 2 (flex 100): 現在
            Expanded(
              flex: 100,
              child: _EpgTopSegButton(
                label: '現在',
                onTap: () => _jumpToNow(days),
              ),
            ),
            hairline(),
            // Col 3 (flex 115): Dead-center Date dropdown
            Expanded(
              flex: 115,
              child: ValueListenableBuilder<DateTime?>(
                valueListenable: _visibleDayNotifier,
                builder: (context, notifiedDay, _) {
                  final currentDay =
                      (days.isNotEmpty &&
                          notifiedDay != null &&
                          days.contains(notifiedDay))
                      ? notifiedDay
                      : activeDay;
                  return Builder(
                    builder: (btnCtx) => _EpgTopSegButton(
                      label: formatTopDate(currentDay),
                      isDate: true,
                      onTap: days.isEmpty
                          ? null
                          : () async {
                              final picked =
                                  await showTorneGoldDropdown<DateTime>(
                                    context: context,
                                    anchorContext: btnCtx,
                                    items: [
                                      for (final d in days)
                                        TorneDropdownItem(
                                          value: d,
                                          label:
                                              '${d.day}日(${_weekdayCharForJstDate(d)})',
                                        ),
                                    ],
                                    currentValue: currentDay,
                                  );
                              if (picked != null && mounted) {
                                _jumpToDay(picked, days.first);
                              }
                            },
                    ),
                  );
                },
              ),
            ),
            hairline(),
            // Col 4 (flex 100): 地上 / BS / CS dropdown
            Expanded(
              flex: 100,
              child: Builder(
                builder: (btnCtx) => _EpgTopSegButton(
                  label: _bandShortLabel(_selectedBand),
                  onTap: () async {
                    final picked = await showTorneGoldDropdown<int>(
                      context: context,
                      anchorContext: btnCtx,
                      items: [
                        const TorneDropdownItem(
                          value: terrestrialBroadcastingType,
                          label: '地上',
                        ),
                        const TorneDropdownItem(
                          value: bsBroadcastingType,
                          label: 'BS',
                        ),
                        if (showCs)
                          const TorneDropdownItem(
                            value: csBroadcastingType,
                            label: 'CS',
                          ),
                      ],
                      currentValue: _selectedBand,
                    );
                    if (picked != null && picked != _selectedBand && mounted) {
                      _visibleDayNotifier.value = null;
                      setState(() {
                        _selectedBand = picked;
                        _scrolledToNow = false;
                        _visibleDay = null;
                      });
                      _refreshBandOnSwitch(picked);
                    }
                  },
                ),
              ),
            ),
            hairline(),
            // Col 5 (44px): Search icon (focusable amber frame + tap ring)
            SizedBox(
              width: 44,
              child: _EpgTopIconButton(
                icon: Icons.search,
                tooltip: '番組検索',
                onTap: () {
                  final searchReg =
                      _resolveActiveEpgReg(activeRegs, guideReg) ?? guideReg;
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EpgSearchScreen(reg: searchReg),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EpgTopIconButton extends StatefulWidget {
  const _EpgTopIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_EpgTopIconButton> createState() => _EpgTopIconButtonState();
}

class _EpgTopIconButtonState extends State<_EpgTopIconButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Builder(
      builder: (tapCtx) {
        void activate() {
          showTorneTapRing(tapCtx, borderRadius: BorderRadius.circular(3));
          widget.onTap();
        }

        return FocusableActionDetector(
          onShowFocusHighlight: (v) {
            if (_focused != v) setState(() => _focused = v);
          },
          onShowHoverHighlight: (v) {
            if (_hovered != v) setState(() => _hovered = v);
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
                ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
                ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.numpadEnter,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.gameButtonA,
              includeRepeats: false,
            ): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                activate();
                return null;
              },
            ),
          },
          child: Tooltip(
            message: widget.tooltip,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: activate,
                child: Container(
                  decoration: BoxDecoration(
                    color: _hovered
                        ? Colors.white.withValues(alpha: p.isDark ? 0.06 : 0.32)
                        : Colors.transparent,
                    border: _focused
                        ? Border.all(color: p.focusAmber, width: 2.2)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Icon(widget.icon, size: 18, color: p.textSecondary),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _EpgTopSegButton extends StatefulWidget {
  const _EpgTopSegButton({
    required this.label,
    required this.onTap,
    this.isDate = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool isDate;

  @override
  State<_EpgTopSegButton> createState() => _EpgTopSegButtonState();
}

class _EpgTopSegButtonState extends State<_EpgTopSegButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Builder(
      builder: (tapCtx) {
        void activate() {
          if (widget.onTap == null) return;
          showTorneTapRing(tapCtx, borderRadius: BorderRadius.circular(3));
          widget.onTap!();
        }

        return FocusableActionDetector(
          enabled: widget.onTap != null,
          onShowFocusHighlight: (v) {
            if (_focused != v) setState(() => _focused = v);
          },
          onShowHoverHighlight: (v) {
            if (_hovered != v) setState(() => _hovered = v);
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
                ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
                ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.numpadEnter,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.gameButtonA,
              includeRepeats: false,
            ): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                activate();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap != null ? activate : null,
            child: Container(
              decoration: BoxDecoration(
                color: _hovered
                    ? Colors.white.withValues(alpha: p.isDark ? 0.06 : 0.32)
                    : Colors.transparent,
                border: _focused
                    ? Border.all(color: p.focusAmber, width: 2.2)
                    : null,
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: widget.isDate
                    ? appDateTimeTextStyle(
                        TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      )
                    : appGothicTextStyle(
                        TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Seamless multi-day continuous EPG grid with left & right rainbow hour
/// columns, 0:00 midnight day dividers, bidirectional visible-date syncing,
/// and lightweight ±12h window culling.
class _ContinuousGuideView extends StatefulWidget {
  const _ContinuousGuideView({
    required this.reg,
    required this.ref,
    required this.activeRegs,
    required this.guide,
    required this.days,
    required this.ownedSchedules,
    required this.isMultiNasne,
    required this.recordingTitles,
    required this.reservedStyle,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.logos,
    required this.leftRulerController,
    required this.rightRulerController,
    required this.bodyController,
    required this.gridController,
    required this.gridFocusNode,
    required this.gridViewportKey,
    required this.onJumpToTopBar,
    required this.onEscapeLeftToRail,
    required this.scrolledToNow,
    required this.onScrolledToNow,
    required this.onVisibleDayChanged,
    this.onChannelWidthChanged,
    this.onLogicalSizeChanged,
    this.zoomScale = 1.0,
    this.showZoomBadge = false,
    required this.onZoomUpdate,
    this.onPinchUpdate,
    this.onPinchEnd,
    required this.onResetZoom,
    this.onRefresh,
    this.pendingFocusTileKey,
    this.onPendingFocusClaimed,
  });

  final RegisteredNasne reg;
  final WidgetRef ref;
  final List<RegisteredNasne> activeRegs;
  final EpgGuide guide;
  final List<DateTime> days;
  final List<OwnedRecordSchedule> ownedSchedules;
  final bool isMultiNasne;
  final List<RecordedTitle> recordingTitles;
  final EpgReservedStyle reservedStyle;
  final Set<int> hiddenGenres;
  final void Function(Channel channel) onWatchEvent;
  final Map<int, List<int>> logos;
  final ScrollController leftRulerController;
  final ScrollController rightRulerController;
  final ScrollController bodyController;
  final ScrollController gridController;
  final FocusNode gridFocusNode;
  final GlobalKey gridViewportKey;
  final void Function({double? preferredDx}) onJumpToTopBar;
  final bool Function(double referenceY) onEscapeLeftToRail;
  final bool scrolledToNow;
  final VoidCallback onScrolledToNow;
  final ValueChanged<DateTime> onVisibleDayChanged;
  final ValueChanged<double>? onChannelWidthChanged;
  final ValueChanged<Size>? onLogicalSizeChanged;
  final double zoomScale;
  final bool showZoomBadge;
  final void Function(double newZoom, Offset localFocalPoint) onZoomUpdate;
  final _PinchLiveUpdateCallback? onPinchUpdate;
  final VoidCallback? onPinchEnd;
  final VoidCallback onResetZoom;
  final Future<void> Function()? onRefresh;
  final String? pendingFocusTileKey;
  final VoidCallback? onPendingFocusClaimed;

  @override
  State<_ContinuousGuideView> createState() => _ContinuousGuideViewState();
}

class _ContinuousGuideViewState extends State<_ContinuousGuideView> {
  int _windowChunk = 0;
  int _renderedStartCol = 0;
  int _renderedEndCol = 0;
  double _lastVpW = 0;
  double _lastVpH = 0;
  double _lastChW = 180.0;
  bool _didScrollToNow = false;

  Map<int, Uint8List> _normalizedLogos = const {};
  Map<int, List<OwnedRecordSchedule>> _schedulesByService = const {};
  final Map<String, ParsedBroadcastTitle> _parsedTitleCache = {};

  @override
  void initState() {
    super.initState();
    _rebuildLogoCache();
    _rebuildScheduleIndex();
    widget.bodyController.addListener(_handleBodyScroll);
    widget.gridController.addListener(_handleGridScroll);
  }

  @override
  void didUpdateWidget(covariant _ContinuousGuideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.logos, oldWidget.logos)) {
      _rebuildLogoCache();
    }
    if (!identical(widget.ownedSchedules, oldWidget.ownedSchedules)) {
      _rebuildScheduleIndex();
    }
    if (!identical(widget.guide, oldWidget.guide) &&
        _parsedTitleCache.length > 4000) {
      _parsedTitleCache.clear();
    }
    if (!widget.scrolledToNow &&
        (oldWidget.scrolledToNow || !identical(widget.guide, oldWidget.guide))) {
      _didScrollToNow = false;
    }
  }

  void _rebuildLogoCache() {
    if (widget.logos.isEmpty) {
      _normalizedLogos = const {};
      return;
    }
    final out = <int, Uint8List>{};
    for (final entry in widget.logos.entries) {
      final raw = entry.value;
      if (raw.isEmpty) continue;
      out[entry.key] = normalizeAribLogoPng(
        raw is Uint8List ? raw : Uint8List.fromList(raw),
      );
    }
    _normalizedLogos = out;
  }

  void _rebuildScheduleIndex() {
    if (widget.ownedSchedules.isEmpty) {
      _schedulesByService = const {};
      return;
    }
    final out = <int, List<OwnedRecordSchedule>>{};
    for (final owned in widget.ownedSchedules) {
      out.putIfAbsent(owned.schedule.channel.serviceId, () => []).add(owned);
    }
    _schedulesByService = out;
  }

  @override
  void dispose() {
    widget.bodyController.removeListener(_handleBodyScroll);
    widget.gridController.removeListener(_handleGridScroll);
    super.dispose();
  }

  void _handleBodyScroll() {
    if (!widget.bodyController.hasClients) return;
    final pxPerMin = _epgOpticalPxPerMinute(widget.zoomScale);
    final offset = widget.bodyController.offset;
    final chunkMinutes = widget.guide.services.length > 10 ? 90.0 : 120.0;
    final newChunk = math.max(0, (offset / (chunkMinutes * pxPerMin)).floor());
    if (newChunk != _windowChunk && mounted) {
      setState(() => _windowChunk = newChunk);
    }

    // Update top-bar active date when scrolling across 0:00 midnight
    final guideStart = _EpgScreenState._jstDayStart(widget.days.first);
    final minutes = math.max(0, ((offset + 48.0) / pxPerMin).round());
    final visibleDate = _EpgScreenState._jstDateOf(
      guideStart.add(Duration(minutes: minutes)),
    );
    if (widget.days.contains(visibleDate)) {
      widget.onVisibleDayChanged(visibleDate);
    }
  }

  void _handleGridScroll() {
    final svcCount = widget.guide.services.length;
    if (svcCount <= 1 || !widget.gridController.hasClients || _lastChW <= 0) {
      return;
    }
    final hOffset = widget.gridController.offset;
    final firstVisible = math.max(0, (hOffset / _lastChW).floor());
    final visibleCols = math.max(1, (_lastVpW / _lastChW).ceil());
    final rawStart = math.max(0, firstVisible - 1);
    final rawEnd = math.min(svcCount, firstVisible + visibleCols + 1);
    final expanded = expandColRangeForMultiChannelGroups(
      widget.guide.services,
      rawStart,
      rawEnd,
    );
    if ((expanded.startCol != _renderedStartCol ||
            expanded.endCol != _renderedEndCol) &&
        mounted) {
      setState(() {
        _renderedStartCol = expanded.startCol;
        _renderedEndCol = expanded.endCol;
      });
    }
  }

  KeyEventResult _handleGridKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.contextMenu ||
            event.logicalKey == LogicalKeyboardKey.info ||
            event.logicalKey == LogicalKeyboardKey.escape)) {
      widget.onJumpToTopBar();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary.context == null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final pRect = primary.rect;
    if (key == LogicalKeyboardKey.arrowUp) {
      final hasAboveInColumn = widget.gridFocusNode.traversalDescendants.any((n) {
        if (n == primary ||
            !n.canRequestFocus ||
            n.skipTraversal ||
            n.context == null) {
          return false;
        }
        final r = n.rect;
        if (r.width <= 0 || r.height <= 0) return false;
        final overlapsX = r.right > pRect.left + 4 && r.left < pRect.right - 4;
        return overlapsX && r.center.dy < pRect.top - 1.0;
      });
      if (!hasAboveInColumn) {
        widget.onJumpToTopBar(preferredDx: pRect.center.dx);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final scrolledLeft =
          widget.gridController.hasClients && widget.gridController.offset > 1.0;
      if (!scrolledLeft) {
        final hasLeftColumn = widget.gridFocusNode.traversalDescendants.any((n) {
          if (n == primary ||
              !n.canRequestFocus ||
              n.skipTraversal ||
              n.context == null) {
            return false;
          }
          final r = n.rect;
          return r.width > 0 && r.height > 0 && r.center.dx < pRect.left - 1.0;
        });
        if (!hasLeftColumn && widget.onEscapeLeftToRail(pRect.center.dy)) {
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.days;
    final guideStart = _EpgScreenState._jstDayStart(days.first);
    final guideEnd = _EpgScreenState._jstDayStart(
      days.last,
    ).add(const Duration(days: 1));

    final schedules = [for (final o in widget.ownedSchedules) o.schedule];
    final reservedSpans = buildEpgRulerReservedSpans(
      schedules: schedules,
      dayStart: guideStart,
      dayEnd: guideEnd,
      recordingTitles: widget.recordingTitles,
    );

    final visualScale = _epgOpticalVisualScale(widget.zoomScale);
    final scaledPxPerMinute = _epgOpticalLogicalPxPerMin * visualScale;
    // Hour-ruler digits keep a fixed 100%-scale size at every zoom level.
    const double rulerFontSize = 10.0;
    final isZoomed = (widget.zoomScale - 1.0).abs() >= 0.01;
    final totalHours = days.length * 24;
    final svcCount = widget.guide.services.length;
    final allChannels = [for (final s in widget.guide.services) s.channel];
    final subchannelIds = switch (widget.guide.broadcastingType) {
      terrestrialBroadcastingType => subchannelServiceIds(allChannels),
      bsBroadcastingType => bsSubchannelServiceIds(allChannels),
      _ => const <int>{},
    };

    final today = _EpgScreenState._jstDateOf(DateTime.now());
    if (!widget.scrolledToNow && !_didScrollToNow && days.contains(today)) {
      _didScrollToNow = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.bodyController.hasClients) {
          final now = DateTime.now();
          final minutes = now.difference(guideStart).inMinutes - 60;
          final target = math.max(0.0, minutes * scaledPxPerMinute);
          widget.bodyController.jumpTo(
            math.min(target, widget.bodyController.position.maxScrollExtent),
          );
        }
        widget.onScrolledToNow();
      });
    }

    // Frame-1 prediction avoids double mount/teardown when initial jump-to-now fires.
    final double curOffset;
    if (widget.bodyController.hasClients ||
        (widget.bodyController is _EpgPinchScrollController &&
            (widget.bodyController as _EpgPinchScrollController)
                    ._pendingOffset !=
                null)) {
      curOffset = _effectiveScrollOffset(widget.bodyController);
    } else if (!widget.scrolledToNow && days.contains(today)) {
      final initMin = math.max(
        0.0,
        (DateTime.now().difference(guideStart).inMinutes - 60).toDouble(),
      );
      curOffset = initMin * scaledPxPerMinute;
    } else {
      curOffset = 0.0;
    }
    final curMin = curOffset / scaledPxPerMinute;
    final visibleMins = _lastVpH > 0
        ? ((_lastVpH / scaledPxPerMinute).ceil())
        : 480;
    final backMin = 240;
    final aheadMin = visibleMins + 420;
    final windowStart = guideStart.add(
      Duration(minutes: math.max(0, (curMin - backMin).floor())),
    );
    final windowEnd = guideStart.add(
      Duration(minutes: math.min(totalHours * 60, (curMin + aheadMin).ceil())),
    );

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final totalW = outerConstraints.maxWidth;
        final vpW = math.max(1.0, totalW - _rulerWidth * 2);
        final vpH = outerConstraints.maxHeight;
        final logicalColW = _epgOpticalLogicalChannelWidth(vpW);
        final scaledColW = logicalColW * visualScale;
        final logicalMetrics = EpgZoomMetrics(
          zoomScale: 1.0,
          pxPerMinute: _epgOpticalLogicalPxPerMin,
          channelWidth: logicalColW,
          timeFontSize: 12.5,
          titleFontSize: _epgOpticalLogicalTitleFontSize,
          headerFontSize: 12.0,
          titleLineHeightPx: _epgOpticalLogicalTitleFontSize * 1.24,
          timeRowHeightPx: 18.0,
          badgeScale: _epgOpticalLogicalBadgeScale,
          compactHeader: scaledColW < 88.0,
        );
        _lastVpW = vpW;
        _lastVpH = vpH;
        _lastChW = scaledColW;
        widget.onChannelWidthChanged?.call(scaledColW);
        widget.onLogicalSizeChanged?.call(
          Size(
            logicalColW * svcCount,
            totalHours * 60.0 * _epgOpticalLogicalPxPerMin,
          ),
        );

        final int startCol;
        final int endCol;
        if (svcCount <= 1 || scaledColW <= 0) {
          startCol = 0;
          endCol = svcCount;
        } else {
          final hOffset = _effectiveScrollOffset(widget.gridController);
          final firstVisible = math.max(0, (hOffset / scaledColW).floor());
          final visibleCols = math.max(1, (vpW / scaledColW).ceil());
          final rawStart = math.max(0, firstVisible - 1);
          final rawEnd = math.min(svcCount, firstVisible + visibleCols + 1);
          final expanded = expandColRangeForMultiChannelGroups(
            widget.guide.services,
            rawStart,
            rawEnd,
          );
          startCol = expanded.startCol;
          endCol = expanded.endCol;
        }
        _renderedStartCol = startCol;
        _renderedEndCol = endCol;

        return Stack(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left 16px 3-hour glossy horizontal-gradient ruler (flush from top)
                SizedBox(
                  width: _rulerWidth,
                  child: RepaintBoundary(
                    child: _TorneRainbowHourRuler(
                      controller: widget.leftRulerController,
                      totalHours: totalHours,
                      pxPerMinute: scaledPxPerMinute,
                      fontSize: rulerFontSize,
                      isLeft: true,
                    ),
                  ),
                ),

                // Center optically-scaled 2D Grid with backdrop gutter/cream layer
                Expanded(
                  child: Focus(
                    focusNode: widget.gridFocusNode,
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _handleGridKeyEvent,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: RepaintBoundary(
                              child: _EpgBackdropLayer(
                                bodyController: widget.bodyController,
                                totalHours: totalHours,
                                pxPerMinute: scaledPxPerMinute,
                                guideStart: guideStart,
                                guideEnd: guideEnd,
                                reservedSpans: reservedSpans,
                                initialScrollOffset: curOffset,
                              ),
                            ),
                          ),
                        ),
                        _GuideGridScroll(
                          gridController: widget.gridController,
                          bodyController: widget.bodyController,
                          zoomScale: widget.zoomScale,
                          onZoomUpdate: widget.onZoomUpdate,
                          onPinchUpdate: widget.onPinchUpdate,
                          onPinchEnd: widget.onPinchEnd,
                          child: SizedBox(
                            width: scaledColW * svcCount,
                            height: vpH,
                            child: SizedBox.expand(
                              key: widget.gridViewportKey,
                              child: RepaintBoundary(
                                child: _ContinuousDayGrid(
                                  reg: widget.reg,
                                  ref: widget.ref,
                                  activeRegs: widget.activeRegs,
                                  services: widget.guide.services,
                                  startCol: startCol,
                                  endCol: endCol,
                                  logos: _normalizedLogos,
                                  schedulesByService: _schedulesByService,
                                  parsedTitleCache: _parsedTitleCache,
                                  isMultiNasne: widget.isMultiNasne,
                                  reservedStyle: widget.reservedStyle,
                                  hiddenGenres: widget.hiddenGenres,
                                  onWatchEvent: widget.onWatchEvent,
                                  guideStart: guideStart,
                                  guideEnd: guideEnd,
                                  days: days,
                                  windowStart: windowStart,
                                  windowEnd: windowEnd,
                                  controller: widget.bodyController,
                                  horizontalController: widget.gridController,
                                  logicalChannelWidth: logicalColW,
                                  visualScale: visualScale,
                                  metrics: logicalMetrics,
                                  pendingFocusTileKey:
                                      widget.pendingFocusTileKey,
                                  onRefresh: widget.onRefresh,
                                  onPendingFocusClaimed:
                                      widget.onPendingFocusClaimed,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Right 16px 3-hour glossy horizontal-gradient ruler (mirrored)
                SizedBox(
                  width: _rulerWidth,
                  child: RepaintBoundary(
                    child: _TorneRainbowHourRuler(
                      controller: widget.rightRulerController,
                      totalHours: totalHours,
                      pxPerMinute: scaledPxPerMinute,
                      fontSize: rulerFontSize,
                      isLeft: false,
                    ),
                  ),
                ),
              ],
            ),

            // Top floating channel tabs rendered ABOVE left/right rainbow hour rulers.
            // Extra 12px height accommodates the downward drop shadow without clipping
            // while leaving the shadow band pointer-transparent for the grid below.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: _headerHeight + 12.0,
              child: RepaintBoundary(
                child: _ChannelHeader(
                  services: widget.guide.services,
                  subchannelIds: subchannelIds,
                  logos: _normalizedLogos,
                  channelWidth: scaledColW,
                  horizontalController: widget.gridController,
                  viewportWidth: totalW,
                  rulerOffset: _rulerWidth,
                ),
              ),
            ),

            // Right-edge fade scrollbar with Saturday blue / Sunday pink gradient track
            Positioned(
              top: _headerHeight + 6,
              bottom: 6 + MediaQuery.paddingOf(context).bottom,
              right: _rulerWidth + 1,
              width: 24,
              child: _EpgFadeScrollbar(
                controller: widget.bodyController,
                days: days,
              ),
            ),

            // Live zoom percentage / reset pill
            if (widget.showZoomBadge || isZoomed)
              Positioned(
                top: _headerHeight + 8,
                right: _rulerWidth + 10,
                child: _EpgZoomResetBadge(
                  zoomScale: widget.zoomScale,
                  isZoomed: isZoomed,
                  onResetZoom: widget.onResetZoom,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _EpgZoomResetBadge extends StatefulWidget {
  const _EpgZoomResetBadge({
    required this.zoomScale,
    required this.isZoomed,
    required this.onResetZoom,
  });

  final double zoomScale;
  final bool isZoomed;
  final VoidCallback onResetZoom;

  @override
  State<_EpgZoomResetBadge> createState() => _EpgZoomResetBadgeState();
}

class _EpgZoomResetBadgeState extends State<_EpgZoomResetBadge> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false):
            ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onResetZoom();
            return null;
          },
        ),
      },
      child: Material(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const ValueKey('epg_zoom_badge'),
          borderRadius: BorderRadius.circular(16),
          onTap: widget.onResetZoom,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: _focused
                  ? Border.all(color: p.focusAmber, width: 2.0)
                  : null,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.zoom_in, color: Colors.white, size: 14),
                const SizedBox(width: 4),
                Text(
                  widget.isZoomed
                      ? '${(widget.zoomScale * 100).round()}% · リセット'
                      : '100%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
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

/// Floating hanging channel tabs rendered ABOVE the left & right rainbow
/// hour rulers, tracking horizontal scroll offset with lighter silver-gray
/// tabs for subchannels.
class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({
    required this.services,
    required this.subchannelIds,
    required this.logos,
    required this.channelWidth,
    required this.horizontalController,
    required this.viewportWidth,
    required this.rulerOffset,
  });

  final List<EpgServiceGuide> services;
  final Set<int> subchannelIds;
  final Map<int, Uint8List> logos;
  final double channelWidth;
  final ScrollController horizontalController;
  final double viewportWidth;
  final double rulerOffset;

  @override
  Widget build(BuildContext context) {
    final isCompact = channelWidth < 88.0;
    final isZoomIn = channelWidth >= 136.0;
    final tabW = isCompact
        ? (channelWidth - 8.0).clamp(44.0, 56.0)
        : isZoomIn
        ? (channelWidth - 16.0).clamp(112.0, 146.0)
        : (channelWidth - 10.0).clamp(80.0, 110.0);

    return ClipRect(
      child: AnimatedBuilder(
        animation: horizontalController,
        builder: (context, _) {
          final hOffset = _effectiveScrollOffset(horizontalController);
          final firstIdx = channelWidth > 0
              ? math.max(
                  0,
                  ((hOffset - rulerOffset) / channelWidth).floor() - 1,
                )
              : 0;
          final lastIdx = channelWidth > 0
              ? math.min(
                  services.length,
                  ((hOffset + viewportWidth) / channelWidth).ceil() + 1,
                )
              : services.length;

          return Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = firstIdx; i < lastIdx; i++)
                () {
                  final service = services[i];
                  final isSub = subchannelIds.contains(
                    service.channel.serviceId,
                  );
                  final logoBytes = logos[service.channel.serviceId];
                  final numberLabel = formatChannelNumber3Digit(
                    service.channel.channelNumber,
                  );
                  final toastLabel = [
                    ?numberLabel,
                    service.channel.serviceName,
                  ].join(' ');
                  final colLeft = rulerOffset + i * channelWidth - hOffset;
                  return Positioned(
                    top: 0,
                    left: colLeft,
                    width: channelWidth,
                    height: _headerHeight,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => showSnack(context, toastLabel),
                        child: TorneDarkTab(
                          width: tabW,
                          height: _headerHeight,
                          isSubchannel: isSub,
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 3 : 5,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (logoBytes != null) ...[
                                ChannelLogoPlate(
                                  bytes: logoBytes,
                                  width: 24,
                                  height: 14,
                                  darkSurface: !isSub,
                                  borderRadius: 2,
                                ),
                                if (!isCompact) const SizedBox(width: 4),
                              ],
                              if (isCompact && logoBytes == null)
                                Flexible(
                                  child: Text(
                                    numberLabel ?? service.channel.serviceName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: appChannelNumberTextStyle(
                                      const TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        height: 1.0,
                                      ),
                                    ),
                                  ),
                                )
                              else if (!isCompact) ...[
                                if (numberLabel != null) ...[
                                  Text(
                                    numberLabel,
                                    style: appChannelNumberTextStyle(
                                      const TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        height: 1.0,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                ],
                                Flexible(
                                  child: Text(
                                    service.channel.serviceName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: appGothicTextStyle(
                                      const TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        height: 1.05,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }(),
            ],
          );
        },
      ),
    );
  }
}

/// Right-edge fade scrollbar with Saturday blue / Sunday pink gradient track
/// and a draggable silver-gray pill thumb. Fades in almost instantaneously
/// (~70ms) on scroll/drag and fades out slowly (~700ms) after idle.
class _EpgFadeScrollbar extends StatefulWidget {
  const _EpgFadeScrollbar({
    required this.controller,
    required this.days,
  });

  final ScrollController controller;
  final List<DateTime> days;

  @override
  State<_EpgFadeScrollbar> createState() => _EpgFadeScrollbarState();
}

class _EpgFadeScrollbarState extends State<_EpgFadeScrollbar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fadeController;
  Timer? _hideTimer;
  bool _dragging = false;
  double _lastOffset = -1.0;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 70),
      reverseDuration: const Duration(milliseconds: 700),
    );
    widget.controller.addListener(_onScrollChanged);
  }

  @override
  void didUpdateWidget(covariant _EpgFadeScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScrollChanged);
      widget.controller.addListener(_onScrollChanged);
    }
  }

  void _showBriefly() {
    _hideTimer?.cancel();
    if (_fadeController.value < 1.0) {
      unawaited(
        _fadeController.animateTo(
          1.0,
          duration: const Duration(milliseconds: 70),
          curve: Curves.easeOut,
        ),
      );
    }
    if (!_dragging) {
      _hideTimer = Timer(const Duration(milliseconds: 1000), () {
        if (mounted && !_dragging) {
          unawaited(
            _fadeController.animateTo(
              0.0,
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeInOut,
            ),
          );
        }
      });
    }
  }

  void _onScrollChanged() {
    if (!mounted || !widget.controller.hasClients) return;
    final off = widget.controller.offset;
    if (_lastOffset < 0) {
      _lastOffset = off;
      return;
    }
    if ((off - _lastOffset).abs() > 0.5) {
      _lastOffset = off;
      _showBriefly();
    }
  }

  void _seekFromLocalY(double localY, double trackHeight) {
    if (!widget.controller.hasClients || trackHeight <= 0) return;
    final pos = widget.controller.position;
    final maxExt = pos.maxScrollExtent;
    if (maxExt <= 0) return;
    final thumbH = _computeThumbHeight(trackHeight, pos);
    final travel = math.max(1.0, trackHeight - thumbH);
    final fraction = ((localY - thumbH * 0.5) / travel).clamp(0.0, 1.0);
    widget.controller.jumpTo(fraction * maxExt);
  }

  static double _computeThumbHeight(double trackHeight, ScrollPosition pos) {
    final total = pos.maxScrollExtent + pos.viewportDimension;
    if (total <= 0) return 16.0;
    return (trackHeight * (pos.viewportDimension / total))
        .clamp(8.0, trackHeight)
        .toDouble();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_onScrollChanged);
    _fadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = TornePalette.of(context).isDark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackH = constraints.maxHeight;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: (d) {
            _dragging = true;
            _showBriefly();
            _seekFromLocalY(d.localPosition.dy, trackH);
          },
          onVerticalDragUpdate: (d) {
            _seekFromLocalY(d.localPosition.dy, trackH);
          },
          onVerticalDragEnd: (_) {
            _dragging = false;
            _showBriefly();
          },
          onVerticalDragCancel: () {
            _dragging = false;
            _showBriefly();
          },
          child: FadeTransition(
            opacity: _fadeController,
            child: CustomPaint(
              painter: _EpgScrollbarPainter(
                repaint: widget.controller,
                controller: widget.controller,
                days: widget.days,
                isDark: isDark,
              ),
              size: Size(constraints.maxWidth, trackH),
            ),
          ),
        );
      },
    );
  }
}

class _EpgScrollbarPainter extends CustomPainter {
  _EpgScrollbarPainter({
    required super.repaint,
    required this.controller,
    required this.days,
    required this.isDark,
  });

  final ScrollController controller;
  final List<DateTime> days;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height <= 8 || days.isEmpty) return;
    if (!controller.hasClients) return;
    final pos = controller.position;
    if (pos.maxScrollExtent <= 0) return;

    const double trackW = 2.8;
    final double trackLeft = size.width - trackW - 4.0;
    final trackRect = Rect.fromLTWH(trackLeft, 0, trackW, size.height);
    final trackRRect = RRect.fromRectAndRadius(
      trackRect,
      const Radius.circular(trackW / 2),
    );

    canvas.save();
    canvas.clipRRect(trackRRect);
    // Weekdays use one continuous flat gray track with no day breaks or gradient.
    canvas.drawRect(
      trackRect,
      Paint()
        ..color = isDark ? const Color(0xFF565A64) : const Color(0xFFD6D6DC),
    );
    // Saturday (blue) and Sunday (red-pink) segments only use vertical top-light -> bottom-dark gradients.
    final segH = size.height / days.length;
    for (var i = 0; i < days.length; i++) {
      final weekday = days[i].weekday;
      if (weekday != DateTime.saturday && weekday != DateTime.sunday) {
        continue;
      }
      final segRect = Rect.fromLTWH(
        trackLeft,
        i * segH,
        trackW,
        segH + 0.5,
      );
      final List<Color> colors = weekday == DateTime.saturday
          ? (isDark
                ? const [
                    Color(0xFF7CD4F8),
                    Color(0xFF4EAEE0),
                    Color(0xFF2D7EB0),
                  ]
                : const [
                    Color(0xFFC2F1FE),
                    Color(0xFF7ECEF5),
                    Color(0xFF42A6DC),
                  ])
          : (isDark
                ? const [
                    Color(0xFFF29AB4),
                    Color(0xFFD66A8A),
                    Color(0xFFA84262),
                  ]
                : const [
                    Color(0xFFFED2DF),
                    Color(0xFFF39AB5),
                    Color(0xFFD96488),
                  ]);
      canvas.drawRect(
        segRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ).createShader(segRect),
      );
    }
    canvas.restore();

    // Subtle track border
    canvas.drawRRect(
      trackRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = isDark ? const Color(0x44FFFFFF) : const Color(0x44000000),
    );

    // Slim draggable pill thumb matching the exact currently-visible viewport span
    final thumbH = _EpgFadeScrollbarState._computeThumbHeight(size.height, pos);
    final fraction = (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
    final thumbTop = fraction * math.max(0.0, size.height - thumbH);
    const double thumbW = 5.0;
    final double thumbLeft = trackLeft + (trackW - thumbW) * 0.5;
    final thumbRect = Rect.fromLTWH(thumbLeft, thumbTop, thumbW, thumbH);
    final thumbRRect = RRect.fromRectAndRadius(
      thumbRect,
      const Radius.circular(thumbW / 2),
    );

    // Soft drop shadow behind thumb
    canvas.drawRRect(
      thumbRRect.shift(const Offset(0, 0.9)),
      Paint()
        ..color = const Color(0x34000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.6),
    );
    canvas.drawRRect(
      thumbRRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.45, 1.0],
          colors: isDark
              ? const [Color(0xFFB4B8C2), Color(0xFF8C909C), Color(0xFF666A76)]
              : const [Color(0xFFFAFAFC), Color(0xFFE6E5E8), Color(0xFFC2C1C8)],
        ).createShader(thumbRect),
    );
    canvas.drawRRect(
      thumbRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..color = isDark ? const Color(0x66FFFFFF) : const Color(0x66808088),
    );
  }

  @override
  bool shouldRepaint(covariant _EpgScrollbarPainter old) =>
      old.days != days || old.isDark != isDark;
}

/// 16px 3-hour rainbow hour ruler rendered via clipped [CustomPainter]s on both
/// left and right edges with mirrored horizontal 3D gradients and centered hour labels.
class _TorneRainbowHourRuler extends StatelessWidget {
  const _TorneRainbowHourRuler({
    required this.controller,
    required this.totalHours,
    required this.pxPerMinute,
    required this.fontSize,
    required this.isLeft,
  });

  final ScrollController controller;
  final int totalHours;
  final double pxPerMinute;
  final double fontSize;
  final bool isLeft;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final bandH = 60.0 * pxPerMinute;
    final totalH = totalHours * bandH;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          right: isLeft
              ? BorderSide(color: p.epgCellBorder, width: 0.8)
              : BorderSide.none,
          left: !isLeft
              ? BorderSide(color: p.epgCellBorder, width: 0.8)
              : BorderSide.none,
        ),
      ),
      child: SingleChildScrollView(
        controller: controller,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: SizedBox(
          height: totalH,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _RainbowRulerBgPainter(
                    totalHours: totalHours,
                    bandH: bandH,
                    isLeft: isLeft,
                  ),
                ),
              ),

              // Mirrored vertical edge bevel matching 3D left/right rainbow columns
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: isLeft
                              ? Colors.black.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.24),
                          width: 0.8,
                        ),
                        right: BorderSide(
                          color: isLeft
                              ? Colors.white.withValues(alpha: 0.24)
                              : Colors.black.withValues(alpha: 0.18),
                          width: 0.8,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Crisp white standard-width hour digits vertically centered in each hour band
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _RainbowRulerLabelsPainter(
                      totalHours: totalHours,
                      bandH: bandH,
                      labelStyle: appDateTimeTextStyle(
                        TextStyle(
                          fontSize: fontSize,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          shadows: const [
                            Shadow(
                              color: Color(0x8C000000),
                              offset: Offset(0, 1),
                              blurRadius: 1,
                            ),
                          ],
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
    );
  }
}

class _RainbowRulerBgPainter extends CustomPainter {
  const _RainbowRulerBgPainter({
    required this.totalHours,
    required this.bandH,
    required this.isLeft,
  });

  final int totalHours;
  final double bandH;
  final bool isLeft;

  @override
  void paint(Canvas canvas, Size size) {
    if (bandH <= 0 || totalHours <= 0) return;
    final clip = canvas.getLocalClipBounds();
    final startH = (clip.top / bandH).floor().clamp(0, totalHours - 1);
    final endH = (clip.bottom / bandH).ceil().clamp(0, totalHours);
    final blockPaint = Paint()..style = PaintingStyle.fill;
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 0.75;
    final midnightPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.72)
      ..strokeWidth = 1.5;

    for (var h = startH; h < endH; h++) {
      final top = h * bandH;
      final rect = Rect.fromLTWH(0, top, size.width, bandH + 0.5);
      blockPaint.shader = epgHourRulerGradient(
        h % 24,
        isLeft: isLeft,
      ).createShader(rect);
      canvas.drawRect(rect, blockPaint);
      canvas.drawLine(
        Offset(0, top),
        Offset(size.width, top),
        (h > 0 && h % 24 == 0) ? midnightPaint : linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RainbowRulerBgPainter old) =>
      old.totalHours != totalHours ||
      old.bandH != bandH ||
      old.isLeft != isLeft;
}

class _RainbowRulerLabelsPainter extends CustomPainter {
  const _RainbowRulerLabelsPainter({
    required this.totalHours,
    required this.bandH,
    required this.labelStyle,
  });

  final int totalHours;
  final double bandH;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    if (bandH <= 0 || totalHours <= 0) return;
    final clip = canvas.getLocalClipBounds();
    final startH = (clip.top / bandH).floor().clamp(0, totalHours - 1);
    final endH = (clip.bottom / bandH).ceil().clamp(0, totalHours);
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    );
    for (var h = startH; h < endH; h++) {
      tp.text = TextSpan(text: '${h % 24}', style: labelStyle);
      tp.layout(minWidth: size.width, maxWidth: size.width);
      tp.paint(canvas, Offset(0, h * bandH + (bandH - tp.height) / 2));
    }
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _RainbowRulerLabelsPainter old) =>
      old.totalHours != totalHours ||
      old.bandH != bandH ||
      old.labelStyle != labelStyle;
}

/// Viewport-wide backdrop rendered behind the horizontal channel scroll view.
/// Visible through the inter-channel gutters (`B`), softly through translucent
/// channel edges (`A`), and across left/right horizontal bounce overscroll.
class _EpgBackdropLayer extends StatefulWidget {
  const _EpgBackdropLayer({
    required this.bodyController,
    required this.totalHours,
    required this.pxPerMinute,
    required this.guideStart,
    required this.guideEnd,
    required this.reservedSpans,
    required this.initialScrollOffset,
  });

  final ScrollController bodyController;
  final int totalHours;
  final double pxPerMinute;
  final DateTime guideStart;
  final DateTime guideEnd;
  final List<({double startMin, double endMin})> reservedSpans;
  final double initialScrollOffset;

  @override
  State<_EpgBackdropLayer> createState() => _EpgBackdropLayerState();
}

class _EpgBackdropLayerState extends State<_EpgBackdropLayer> {
  final ValueNotifier<int> _nowTick = ValueNotifier<int>(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) _nowTick.value++;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _nowTick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return CustomPaint(
      painter: _EpgBackdropPainter(
        repaint: Listenable.merge([widget.bodyController, _nowTick]),
        bodyController: widget.bodyController,
        initialScrollOffset: widget.initialScrollOffset,
        totalHours: widget.totalHours,
        pxPerMinute: widget.pxPerMinute,
        guideStart: widget.guideStart,
        guideEnd: widget.guideEnd,
        reservedSpans: widget.reservedSpans,
        baseColor: p.epgGutterBase,
        creamGradient: p.epgReservedCreamGradient,
        hourLineColor: p.isDark
            ? const Color(0x28FFFFFF)
            : const Color(0x28000000),
        midnightColor: p.epgDividerGold,
        nowLineColor: p.epgNowLineColor,
      ),
    );
  }
}

class _EpgBackdropPainter extends CustomPainter {
  _EpgBackdropPainter({
    required super.repaint,
    required this.bodyController,
    required this.initialScrollOffset,
    required this.totalHours,
    required this.pxPerMinute,
    required this.guideStart,
    required this.guideEnd,
    required this.reservedSpans,
    required this.baseColor,
    required this.creamGradient,
    required this.hourLineColor,
    required this.midnightColor,
    required this.nowLineColor,
  });

  final ScrollController bodyController;
  final double initialScrollOffset;
  final int totalHours;
  final double pxPerMinute;
  final DateTime guideStart;
  final DateTime guideEnd;
  final List<({double startMin, double endMin})> reservedSpans;
  final Color baseColor;
  final LinearGradient creamGradient;
  final Color hourLineColor;
  final Color midnightColor;
  final Color nowLineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final bandH = 60.0 * pxPerMinute;
    if (bandH <= 0 || totalHours <= 0 || size.isEmpty) return;
    final scrollY =
        (bodyController.hasClients ||
            (bodyController is _EpgPinchScrollController &&
                (bodyController as _EpgPinchScrollController)._pendingOffset !=
                    null))
        ? _effectiveScrollOffset(bodyController)
        : initialScrollOffset;

    // 1. Base gutter/overscroll tone
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = baseColor,
    );

    // 2. Reservation spans painted with warm cream vertical gradient
    if (reservedSpans.isNotEmpty) {
      final creamPaint = Paint()
        ..shader = creamGradient.createShader(Offset.zero & size);
      for (final span in reservedSpans) {
        final top = span.startMin * pxPerMinute - scrollY;
        final bottom = span.endMin * pxPerMinute - scrollY;
        if (bottom <= 0 || top >= size.height) continue;
        final visTop = math.max(0.0, top);
        final visBottom = math.min(size.height, bottom);
        if (visBottom > visTop) {
          canvas.drawRect(
            Rect.fromLTRB(0, visTop, size.width, visBottom),
            creamPaint,
          );
        }
      }
    }

    // 3. On-the-hour horizontal borders (and gold 0:00 midnight lines)
    final startH = (scrollY / bandH).floor().clamp(0, totalHours);
    final endH = math.min(
      totalHours,
      ((scrollY + size.height) / bandH).ceil(),
    );
    final hourPaint = Paint()
      ..color = hourLineColor
      ..strokeWidth = 0.8;
    final midnightPaint = Paint()
      ..color = midnightColor
      ..strokeWidth = 1.5;
    for (var h = startH; h <= endH; h++) {
      final y = h * bandH - scrollY;
      if (y < -2 || y > size.height + 2) continue;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        (h > 0 && h % 24 == 0) ? midnightPaint : hourPaint,
      );
    }

    // 4. Current-time thin red horizontal line (only on backdrop/gutters)
    final now = DateTime.now();
    if (!now.isBefore(guideStart) && !now.isAfter(guideEnd)) {
      final nowMin = now.difference(guideStart).inSeconds / 60.0;
      final nowY = nowMin * pxPerMinute - scrollY;
      if (nowY >= -2 && nowY <= size.height + 2) {
        canvas.drawLine(
          Offset(0, nowY),
          Offset(size.width, nowY),
          Paint()
            ..color = nowLineColor
            ..strokeWidth = 1.25,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EpgBackdropPainter old) =>
      old.totalHours != totalHours ||
      old.pxPerMinute != pxPerMinute ||
      old.guideStart != guideStart ||
      old.guideEnd != guideEnd ||
      old.reservedSpans != reservedSpans ||
      old.baseColor != baseColor ||
      old.creamGradient != creamGradient ||
      old.hourLineColor != hourLineColor ||
      old.midnightColor != midnightColor ||
      old.nowLineColor != nowLineColor ||
      old.initialScrollOffset != initialScrollOffset;
}

/// Paints each channel column's opaque interior background (past vs future +
/// hour borders) strictly inside the A/B gutters so empty time slots never leak
/// backdrop cream or red current-time lines across programme columns.
class _ChannelColumnBasePainter extends CustomPainter {
  const _ChannelColumnBasePainter({
    required this.totalHours,
    required this.bandH,
    required this.nowY,
    required this.pastBg,
    required this.futureBg,
    required this.lineColor,
    required this.midnightColor,
  });

  final int totalHours;
  final double bandH;
  final double nowY;
  final Color pastBg;
  final Color futureBg;
  final Color lineColor;
  final Color midnightColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (bandH <= 0 || totalHours <= 0) return;
    final clip = canvas.getLocalClipBounds();
    final clampedNow = nowY.clamp(0.0, size.height);
    if (clip.top < clampedNow) {
      final top = math.max(0.0, clip.top);
      final bottom = math.min(clampedNow, clip.bottom);
      if (bottom > top) {
        canvas.drawRect(
          Rect.fromLTRB(0, top, size.width, bottom),
          Paint()..color = pastBg,
        );
      }
    }
    if (clip.bottom > clampedNow) {
      final top = math.max(clampedNow, clip.top);
      final bottom = math.min(size.height, clip.bottom);
      if (bottom > top) {
        canvas.drawRect(
          Rect.fromLTRB(0, top, size.width, bottom),
          Paint()..color = futureBg,
        );
      }
    }
    final startH = (clip.top / bandH).floor().clamp(0, totalHours);
    final endH = math.min(totalHours, (clip.bottom / bandH).ceil());
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.75;
    final midnightPaint = Paint()
      ..color = midnightColor
      ..strokeWidth = 1.5;
    for (var h = startH; h <= endH; h++) {
      final y = h * bandH;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        (h > 0 && h % 24 == 0) ? midnightPaint : linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ChannelColumnBasePainter old) =>
      old.totalHours != totalHours ||
      old.bandH != bandH ||
      (old.nowY - nowY).abs() > 0.5 ||
      old.pastBg != pastBg ||
      old.futureBg != futureBg ||
      old.lineColor != lineColor ||
      old.midnightColor != midnightColor;
}

/// Paints each channel column's left & right translucent gray edge gradients (`A`)
/// and subtle groove shading (`B/2`) over the backdrop layer so reservation cream,
/// hour borders, and the current-time red line show clearly in `B` and softly
/// attenuated behind `A`.
class _ChannelGutterOverlayPainter extends CustomPainter {
  const _ChannelGutterOverlayPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final clip = canvas.getLocalClipBounds();
    final top = math.max(0.0, clip.top);
    final bottom = math.min(size.height, clip.bottom);
    if (bottom <= top || size.width <= _epgColSideInset * 2) return;

    final bHalf = _epgGutterBHalf;
    final hairline = _epgGutterHairline;
    final aWidth = _epgGutterAWidth;

    final leftB = Rect.fromLTRB(0, top, bHalf, bottom);
    final rightB = Rect.fromLTRB(size.width - bHalf, top, size.width, bottom);
    final leftA = Rect.fromLTRB(
      bHalf + hairline,
      top,
      bHalf + hairline + aWidth,
      bottom,
    );
    final rightA = Rect.fromLTRB(
      size.width - bHalf - hairline - aWidth,
      top,
      size.width - bHalf - hairline,
      bottom,
    );

    final bShadowColors = isDark
        ? const [Color(0x0A000000), Color(0x24000000)]
        : const [Color(0x06000000), Color(0x18000000)];
    final aColors = isDark
        ? const [Color(0x9420242D), Color(0x882A2E38), Color(0x92333844)]
        : const [Color(0x94D6D6DA), Color(0x86E7E7EB), Color(0x92F2F2F4)];

    canvas.drawRect(
      leftB,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: bShadowColors,
        ).createShader(leftB),
    );
    canvas.drawRect(
      rightB,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerRight,
          end: Alignment.centerLeft,
          colors: bShadowColors,
        ).createShader(rightB),
    );

    canvas.drawRect(
      leftA,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: const [0.0, 0.5, 1.0],
          colors: aColors,
        ).createShader(leftA),
    );
    canvas.drawRect(
      rightA,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerRight,
          end: Alignment.centerLeft,
          stops: const [0.0, 0.5, 1.0],
          colors: aColors,
        ).createShader(rightA),
    );

    final linePaint = Paint()
      ..color = isDark ? const Color(0x34FFFFFF) : const Color(0x34000000)
      ..strokeWidth = hairline;
    final leftLineX = bHalf + hairline * 0.5;
    final rightLineX = size.width - bHalf - hairline * 0.5;
    canvas.drawLine(Offset(leftLineX, top), Offset(leftLineX, bottom), linePaint);
    canvas.drawLine(
      Offset(rightLineX, top),
      Offset(rightLineX, bottom),
      linePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ChannelGutterOverlayPainter old) =>
      old.isDark != isDark;
}

OwnedRecordSchedule? _findMatchingOwnedInService(
  List<OwnedRecordSchedule>? list,
  Channel channel,
  EpgEvent event,
) {
  if (list == null || list.isEmpty) return null;
  for (final o in list) {
    final s = o.schedule;
    if (s.channel.broadcastingType != channel.broadcastingType ||
        s.channel.serviceId != channel.serviceId) {
      continue;
    }
    final eid = parseScheduleEventId(s.desiredMatchingId);
    if (eid == weeklyTargetNotFoundEventId) continue;
    if (eid != null &&
        eid == event.eventId &&
        s.start.isBefore(event.end) &&
        event.start.isBefore(s.end)) {
      return o;
    }
  }
  for (final o in list) {
    final s = o.schedule;
    if (s.channel.broadcastingType != channel.broadcastingType ||
        s.channel.serviceId != channel.serviceId) {
      continue;
    }
    if (parseScheduleEventId(s.desiredMatchingId) ==
        weeklyTargetNotFoundEventId) {
      continue;
    }
    final exactMatch =
        s.start.difference(event.start).abs() <= const Duration(minutes: 2) &&
        s.end.difference(event.end).abs() <= const Duration(minutes: 2);
    final partialStartMatch =
        s.end.difference(event.end).abs() <= const Duration(minutes: 2) &&
        !s.start.isBefore(event.start.subtract(const Duration(minutes: 2))) &&
        s.start.isBefore(event.end);
    if (exactMatch || partialStartMatch) {
      return o;
    }
  }
  return null;
}

bool _hasDistinctScheduleInRange(
  List<OwnedRecordSchedule>? list,
  Channel channel,
  DateTime start,
  DateTime end,
  OwnedRecordSchedule? mainOwned,
) {
  if (list == null || list.isEmpty) return false;
  for (final o in list) {
    final s = o.schedule;
    if (s.channel.broadcastingType != channel.broadcastingType ||
        s.channel.serviceId != channel.serviceId) {
      continue;
    }
    if (parseScheduleEventId(s.desiredMatchingId) ==
        weeklyTargetNotFoundEventId) {
      continue;
    }
    if (s.start.isBefore(end) && start.isBefore(s.end)) {
      if (mainOwned == null || o.schedule.id != mainOwned.schedule.id) {
        return true;
      }
    }
  }
  return false;
}

class _ContinuousDayGrid extends StatelessWidget {
  const _ContinuousDayGrid({
    required this.reg,
    required this.ref,
    required this.activeRegs,
    required this.services,
    required this.startCol,
    required this.endCol,
    required this.logos,
    required this.schedulesByService,
    required this.parsedTitleCache,
    required this.isMultiNasne,
    required this.reservedStyle,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.guideStart,
    required this.guideEnd,
    required this.days,
    required this.windowStart,
    required this.windowEnd,
    required this.controller,
    required this.horizontalController,
    required this.logicalChannelWidth,
    required this.visualScale,
    required this.metrics,
    this.onRefresh,
    this.pendingFocusTileKey,
    this.onPendingFocusClaimed,
  });

  final RegisteredNasne reg;
  final WidgetRef ref;
  final List<RegisteredNasne> activeRegs;
  final List<EpgServiceGuide> services;
  final int startCol;
  final int endCol;
  final Map<int, Uint8List> logos;
  final Map<int, List<OwnedRecordSchedule>> schedulesByService;
  final Map<String, ParsedBroadcastTitle> parsedTitleCache;
  final bool isMultiNasne;
  final EpgReservedStyle reservedStyle;
  final Set<int> hiddenGenres;
  final void Function(Channel channel) onWatchEvent;
  final DateTime guideStart;
  final DateTime guideEnd;
  final List<DateTime> days;
  final DateTime windowStart;
  final DateTime windowEnd;
  final ScrollController controller;
  final ScrollController horizontalController;
  final double logicalChannelWidth;
  final double visualScale;
  final EpgZoomMetrics metrics;
  final Future<void> Function()? onRefresh;
  final String? pendingFocusTileKey;
  final VoidCallback? onPendingFocusClaimed;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final pxPerMinute = metrics.pxPerMinute;
    final totalHours = days.length * 24;
    final logicalTotalW = services.length * logicalChannelWidth;
    final logicalTotalH = totalHours * 60.0 * pxPerMinute;
    final scaledTotalW = logicalTotalW * visualScale;
    final scaledTotalH = logicalTotalH * visualScale;
    final now = DateTime.now();
    final leftPad = startCol * logicalChannelWidth;
    final rightPad = math.max(0, services.length - endCol) * logicalChannelWidth;

    final nowY = now.isBefore(guideStart)
        ? 0.0
        : now.isAfter(guideEnd)
        ? logicalTotalH
        : (now.difference(guideStart).inSeconds / 60.0) * pxPerMinute;

    // Collect visible events per column so adjacent same-station multi-channel
    // simulcasts (empty subchannel slots or matching titles) merge seamlessly.
    final visibleEventsByCol = <int, List<EpgEvent>>{};
    for (var i = startCol; i < endCol; i++) {
      final svc = services[i];
      final vis = <EpgEvent>[];
      for (final event in svc.events) {
        if (event.end.isAfter(windowStart) &&
            event.start.isBefore(windowEnd) &&
            event.end.isAfter(guideStart) &&
            event.start.isBefore(guideEnd)) {
          vis.add(event);
        }
      }
      visibleEventsByCol[i] = vis;
    }

    final absorbed = <(int, int, int)>{};
    final singleColTiles = <int, List<Widget>>{};
    final mergedOverlayTiles = <Widget>[];

    for (var i = startCol; i < endCol; i++) {
      final svc = services[i];
      final chLogo = logos[svc.channel.serviceId];
      final chNum = formatChannelNumber3Digit(svc.channel.channelNumber);
      final svcSchedules = schedulesByService[svc.channel.serviceId];
      final colWidgets = <Widget>[];

      for (final event in visibleEventsByCol[i] ?? const <EpgEvent>[]) {
        final absorbKey = (
          i,
          event.eventId,
          event.start.microsecondsSinceEpoch,
        );
        if (absorbed.contains(absorbKey)) continue;

        final matchedOwned = _findMatchingOwnedInService(
          svcSchedules,
          svc.channel,
          event,
        );
        final rawTitle = event.title;
        final parsed = rawTitle == null
            ? null
            : (parsedTitleCache[rawTitle] ??= parseBroadcastTitleBadges(
                rawTitle,
              ));

        var spanCols = 1;
        if (parsed != null && parsed.cleanTitle.trim().isNotEmpty) {
          for (var nextCol = i + 1; nextCol < endCol; nextCol++) {
            final nextSvc = services[nextCol];
            if (!areSameStationMultiChannels(svc.channel, nextSvc.channel)) {
              break;
            }
            // Keep subchannel split when it carries a distinct reservation so
            // individual subchannel recordings are never hidden.
            if (_hasDistinctScheduleInRange(
              schedulesByService[nextSvc.channel.serviceId],
              nextSvc.channel,
              event.start,
              event.end,
              matchedOwned,
            )) {
              break;
            }
            final subVis = visibleEventsByCol[nextCol] ?? const <EpgEvent>[];
            if (!canMergeSimulcastSubchannelSlot(
              mainEvent: event,
              subEvents: subVis,
              mainCleanTitle: parsed.cleanTitle,
            )) {
              break;
            }
            spanCols++;
            for (final subEv in subVis) {
              if (subEv.end.isAfter(event.start) &&
                  subEv.start.isBefore(event.end)) {
                absorbed.add((
                  nextCol,
                  subEv.eventId,
                  subEv.start.microsecondsSinceEpoch,
                ));
              }
            }
          }
        }

        final tileKey = '${svc.channel.serviceId}-${event.eventId}-${event.start}';

        final tile = _EventTile(
          key: ValueKey(tileKey),
          ref: ref,
          event: event,
          parsedTitle: parsed,
          channel: svc.channel,
          channelName: svc.channel.serviceName,
          channelLogo: chLogo,
          channelNumber: chNum,
          reg: reg,
          activeRegs: activeRegs,
          guideStart: guideStart,
          guideEnd: guideEnd,
          metrics: metrics,
          visualScale: visualScale,
          logicalChannelWidth: logicalChannelWidth,
          now: now,
          verticalController: controller,
          sideInset: _epgColSideInset,
          leftOverride: spanCols > 1
              ? i * logicalChannelWidth + _epgColSideInset
              : null,
          widthOverride: spanCols > 1
              ? spanCols * logicalChannelWidth - _epgColSideInset * 2
              : null,
          suppressed: epgGenreSuppressed(event.genreLevel1, hiddenGenres),
          reservedStyle: reservedStyle,
          matchedOwnedSchedule: matchedOwned,
          showNasneOwnerName: isMultiNasne,
          onWatch: () => onWatchEvent(svc.channel),
          isPendingFocusTarget: pendingFocusTileKey == tileKey,
          onPendingFocusClaimed: onPendingFocusClaimed,
        );

        if (spanCols > 1) {
          mergedOverlayTiles.add(tile);
        } else {
          colWidgets.add(tile);
        }
      }
      singleColTiles[i] = colWidgets;
    }

    final logicalGrid = SizedBox(
      width: logicalTotalW,
      height: logicalTotalH,
      child: Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (leftPad > 0) SizedBox(width: leftPad),
              for (var i = startCol; i < endCol; i++)
                RepaintBoundary(
                  child: SizedBox(
                    width: logicalChannelWidth,
                    height: logicalTotalH,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _ChannelGutterOverlayPainter(
                                isDark: p.isDark,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: _epgColSideInset,
                          right: _epgColSideInset,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _ChannelColumnBasePainter(
                                totalHours: totalHours,
                                bandH: 60.0 * pxPerMinute,
                                nowY: nowY,
                                pastBg: p.epgPastBg,
                                futureBg: p.epgCellBg,
                                lineColor: p.epgCellBorder,
                                midnightColor: p.epgDividerGold,
                              ),
                            ),
                          ),
                        ),
                        ...?singleColTiles[i],
                      ],
                    ),
                  ),
                ),
              if (rightPad > 0) SizedBox(width: rightPad),
            ],
          ),

          // Multi-channel merged simulcast tiles rendered across column gutters
          ...mergedOverlayTiles,

          // 0:00 Midnight floating day markers tracking horizontal scroll left edge
          for (var dIdx = 1; dIdx < days.length; dIdx++)
            if (_EpgScreenState._jstDayStart(days[dIdx]).isAfter(
                  windowStart.subtract(const Duration(minutes: 60)),
                ) &&
                _EpgScreenState._jstDayStart(days[dIdx]).isBefore(windowEnd))
              AnimatedBuilder(
                animation: horizontalController,
                builder: (context, child) {
                  final hOff =
                      (horizontalController.hasClients ||
                          (horizontalController is _EpgPinchScrollController &&
                              (horizontalController as _EpgPinchScrollController)
                                      ._pendingOffset !=
                                  null))
                      ? math.max(0.0, _effectiveScrollOffset(horizontalController)) /
                          visualScale
                      : leftPad;
                  return Positioned(
                    top: dIdx * 1440.0 * pxPerMinute + 2,
                    left: hOff + 6,
                    child: child!,
                  );
                },
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: p.epgDividerGold.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      '${days[dIdx].month}/${days[dIdx].day}(${_EpgScreenState._weekdayCharForJstDate(days[dIdx])})',
                      style: appDateTimeTextStyle(
                        const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );

    final scrollChild = SingleChildScrollView(
      physics: onRefresh != null ? const AlwaysScrollableScrollPhysics() : null,
      controller: controller,
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: SizedBox(
        width: scaledTotalW,
        height: scaledTotalH,
        child: (logicalTotalW > 0 && logicalTotalH > 0)
            ? FittedBox(
                fit: BoxFit.fill,
                alignment: Alignment.topLeft,
                child: logicalGrid,
              )
            : const SizedBox.shrink(),
      ),
    );
    if (onRefresh == null) return scrollChild;
    return RefreshIndicator(
      onRefresh: onRefresh!,
      notificationPredicate: (n) =>
          n.metrics.axis == Axis.vertical && n.depth == 0,
      child: scrollChild,
    );
  }
}

/// Official torne-inspired 3-hour time-of-day colour for EPG minute badges.
Color epgHourBandColor(int hourJst, {required bool isDark}) =>
    torneEpgHourColor(hourJst);

class _EventTile extends StatefulWidget {
  const _EventTile({
    super.key,
    required this.ref,
    required this.event,
    required this.parsedTitle,
    required this.channel,
    required this.channelName,
    required this.channelLogo,
    required this.channelNumber,
    required this.reg,
    required this.activeRegs,
    required this.guideStart,
    required this.guideEnd,
    required this.metrics,
    required this.visualScale,
    required this.logicalChannelWidth,
    required this.now,
    required this.verticalController,
    this.sideInset = 0.0,
    this.leftOverride,
    this.widthOverride,
    required this.suppressed,
    required this.reservedStyle,
    this.matchedOwnedSchedule,
    this.showNasneOwnerName = false,
    required this.onWatch,
    this.isPendingFocusTarget = false,
    this.onPendingFocusClaimed,
  });

  final WidgetRef ref;
  final EpgEvent event;
  final ParsedBroadcastTitle? parsedTitle;
  final Channel channel;
  final String channelName;
  final Uint8List? channelLogo;
  final String? channelNumber;
  final RegisteredNasne reg;
  final List<RegisteredNasne> activeRegs;
  final DateTime guideStart;
  final DateTime guideEnd;
  final EpgZoomMetrics metrics;
  final double visualScale;
  final double logicalChannelWidth;
  final DateTime now;
  final ScrollController verticalController;
  final double sideInset;
  final double? leftOverride;
  final double? widthOverride;
  final bool suppressed;
  final EpgReservedStyle reservedStyle;
  final OwnedRecordSchedule? matchedOwnedSchedule;
  final bool showNasneOwnerName;
  final VoidCallback onWatch;
  final bool isPendingFocusTarget;
  final VoidCallback? onPendingFocusClaimed;

  @override
  State<_EventTile> createState() => _EventTileState();
}

class _EventTileState extends State<_EventTile> {
  static final RegExp _wsCollapseRe = RegExp(r'[\r\n\s\u3000]+');

  final FocusNode _focusNode = FocusNode(debugLabel: 'epgTile');
  bool _focused = false;
  Timer? _holdTimer;
  bool _holdingKey = false;
  bool _longPressFired = false;
  double _stickyDy = 0.0;
  String? _cachedExcerpt;
  String? _cachedTitleMeasureKey;
  double? _cachedTitleMeasureHeight;
  OverlayEntry? _shortTooltipEntry;
  bool _isHiddenBySpace = false;

  @override
  void initState() {
    super.initState();
    _cachedExcerpt = _computeExcerpt(widget.event);
    widget.verticalController.addListener(_handleVerticalScroll);
    _stickyDy = _computeStickyDy();
    if (widget.isPendingFocusTarget) {
      _claimPendingFocus();
    }
  }

  @override
  void didUpdateWidget(covariant _EventTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.event, widget.event)) {
      _cachedExcerpt = _computeExcerpt(widget.event);
    }
    if (oldWidget.verticalController != widget.verticalController) {
      oldWidget.verticalController.removeListener(_handleVerticalScroll);
      widget.verticalController.addListener(_handleVerticalScroll);
    }
    final nextDy = _computeStickyDy();
    if ((nextDy - _stickyDy).abs() > 0.5) {
      _stickyDy = nextDy;
    }
    if (widget.isPendingFocusTarget && !oldWidget.isPendingFocusTarget) {
      _claimPendingFocus();
    }
    if (_focused) {
      _scheduleShortTooltipSync();
    }
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdingKey = false;
    _longPressFired = false;
  }

  double _computeStickyDy() {
    // Only live or future programmes keep their title pinned below channel tabs;
    // ended programmes scroll away normally.
    final isReserved = widget.matchedOwnedSchedule != null;
    if (!widget.event.end.isAfter(widget.now)) return 0.0;
    if (widget.suppressed && !isReserved) return 0.0;
    if (!widget.verticalController.hasClients) return 0.0;

    final totalMin = widget.guideEnd.difference(widget.guideStart).inMinutes;
    final startMin = math.max(
      0,
      widget.event.start.difference(widget.guideStart).inMinutes,
    );
    final endMin = math.min(
      totalMin,
      widget.event.end.difference(widget.guideStart).inMinutes,
    );
    final m = widget.metrics;
    final tileTop = startMin * m.pxPerMinute;
    final tileHeight = math.max(2.0, (endMin - startMin) * m.pxPerMinute - 1);
    final minContentH = EpgMinuteBox.defaultHeight(m.badgeScale) + 0.5;
    if (tileHeight < minContentH) return 0.0;
    final stickyLineY =
        (math.max(0.0, _effectiveScrollOffset(widget.verticalController)) +
            _headerHeight) /
        widget.visualScale;
    final rawDy = stickyLineY - tileTop;
    if (rawDy <= 0.0) return 0.0;

    final minKeepH = math.min(
      tileHeight,
      math.max(EpgMinuteBox.defaultHeight(m.badgeScale), m.titleFontSize * 1.24) + 3.0,
    );
    final maxDy = math.max(0.0, tileHeight - minKeepH);
    return rawDy.clamp(0.0, maxDy).toDouble();
  }

  void _handleVerticalScroll() {
    if (!mounted) return;
    if (_shortTooltipEntry != null) {
      _shortTooltipEntry?.markNeedsBuild();
    }
    final nextDy = _computeStickyDy();
    if ((nextDy - _stickyDy).abs() > 0.5) {
      setState(() => _stickyDy = nextDy);
    }
  }

  void _removeShortTooltipOverlay() {
    _shortTooltipEntry?.remove();
    _shortTooltipEntry = null;
  }

  void _scheduleShortTooltipSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isReserved = widget.matchedOwnedSchedule != null;
      final hideContent = widget.suppressed && !isReserved;
      final shouldShow =
          _focused &&
          _isHiddenBySpace &&
          !hideContent &&
          widget.parsedTitle != null;
      if (!shouldShow) {
        _removeShortTooltipOverlay();
        return;
      }
      if (_shortTooltipEntry == null) {
        final overlay = Overlay.maybeOf(context);
        if (overlay == null) return;
        _shortTooltipEntry = OverlayEntry(
          builder: _buildShortTileTooltipOverlay,
        );
        overlay.insert(_shortTooltipEntry!);
      } else {
        _shortTooltipEntry!.markNeedsBuild();
      }
    });
  }

  Widget _buildShortTileTooltipOverlay(BuildContext overlayContext) {
    if (!mounted || !_focused || !_isHiddenBySpace) {
      return const SizedBox.shrink();
    }
    final anchorRect = _anchorGlobalRect();
    final parsedTitle = widget.parsedTitle;
    if (anchorRect == null || parsedTitle == null) {
      return const SizedBox.shrink();
    }

    final mq = MediaQuery.of(overlayContext);
    final screenSize = mq.size;
    final topSafe = mq.padding.top + 68.0;
    final p = TornePalette.of(context);
    final isDark = p.isDark;
    final isReserved = widget.matchedOwnedSchedule != null;
    final isPast = !isReserved && !widget.event.end.isAfter(widget.now);
    final jstStart = jstWallClock(widget.event.start);
    final minuteText = jstStart.minute.toString().padLeft(2, '0');
    final minuteBadgeBg = isPast
        ? p.epgPastMinuteBg
        : epgMinuteBoxColor(jstStart.hour);
    final isPaid = isPaidBroadcastEvent(
      widget.event,
      channel: widget.channel,
      parsed: parsedTitle,
    );
    final leadingAttrs = <String>[
      for (final tag in parsedTitle.attributeBadges)
        if (tag == '映') tag,
    ];
    final trailingAttrs = <String>[
      for (final tag in parsedTitle.attributeBadges)
        if (tag != '映') tag,
    ];
    final titleColor = isDark
        ? Colors.white.withValues(alpha: 0.96)
        : const Color(0xFF1D2028);
    final titleStyle = appProgramTitleTextStyle(
      TextStyle(
        fontSize: 13.0,
        color: titleColor,
        height: 1.24,
      ),
    );

    final children = <InlineSpan>[];
    if (isPaid) {
      children.add(
        const WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: EdgeInsets.only(right: 2.5),
            child: EpgPaidBroadcastBadge(
              inverted: false,
              mutedPast: false,
              compact: false,
              badgeScale: 1.0,
            ),
          ),
        ),
      );
    }
    for (final kind in parsedTitle.inlineBadges) {
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 2.5),
            child: EpgInlineTitleBadge(
              kind: kind,
              inverted: false,
              compact: false,
              badgeScale: 1.0,
              outlineOrangeStyle: true,
              mutedPast: isPast,
              isDark: isDark,
            ),
          ),
        ),
      );
    }
    for (final tag in leadingAttrs) {
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 2.5),
            child: EpgAttributeMiniBadge(
              label: tag,
              inverted: false,
              isDark: isDark,
              badgeScale: 1.0,
              torneAccent: true,
              mutedPast: isPast,
            ),
          ),
        ),
      );
    }
    children.add(TextSpan(text: parsedTitle.cleanTitle));
    for (final tag in trailingAttrs) {
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(left: 2.5),
            child: EpgAttributeMiniBadge(
              label: tag,
              inverted: false,
              isDark: isDark,
              badgeScale: 1.0,
              torneAccent: true,
              mutedPast: isPast,
            ),
          ),
        ),
      );
    }

    final maxTooltipW = math.min(340.0, screenSize.width - 20.0);
    final pointUp = anchorRect.top < topSafe + 54.0;
    final anchorCenterX = anchorRect.center.dx.clamp(
      14.0,
      screenSize.width - 14.0,
    );

    // Estimate pill width from text so left/right clamping & tail pointer stay centered
    // on the focused narrow cell even near screen edges.
    final tp = TextPainter(
      text: TextSpan(text: parsedTitle.cleanTitle, style: titleStyle),
      maxLines: 2,
      textDirection: TextDirection.ltr,
      textScaler: mq.textScaler,
    )..layout(maxWidth: maxTooltipW - 56.0);
    final badgeExtraW =
        (isPaid ? 18.0 : 0.0) +
        parsedTitle.inlineBadges.length * 16.0 +
        parsedTitle.attributeBadges.length * 16.0 +
        (isReserved ? 12.0 : 0.0);
    final estWidth = (tp.width + badgeExtraW + 56.0).clamp(
      96.0,
      maxTooltipW,
    );
    tp.dispose();

    final left = (anchorCenterX - estWidth * 0.5)
        .clamp(10.0, math.max(10.0, screenSize.width - estWidth - 10.0))
        .toDouble();
    final tailFraction = ((anchorCenterX - left) / estWidth)
        .clamp(0.14, 0.86)
        .toDouble();

    final tooltipWidget = IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxTooltipW),
          child: TorneEpgShortTileTooltip(
            key: const ValueKey('torne_epg_short_tile_tooltip'),
            isDark: isDark,
            tailCenterXFraction: tailFraction,
            pointUp: pointUp,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                EpgMinuteBox(
                  minuteText: minuteText,
                  backgroundColor: minuteBadgeBg,
                  badgeScale: 1.0,
                ),
                if (isReserved) ...[
                  const SizedBox(width: 4),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: Color(0xFFE53935),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                Flexible(
                  child: Text.rich(
                    TextSpan(style: titleStyle, children: children),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (pointUp) {
      return Positioned(
        left: left,
        top: anchorRect.bottom + 3.0,
        child: tooltipWidget,
      );
    }
    return Positioned(
      left: left,
      bottom: screenSize.height - anchorRect.top + 3.0,
      child: tooltipWidget,
    );
  }

  @override
  void dispose() {
    _removeShortTooltipOverlay();
    widget.verticalController.removeListener(_handleVerticalScroll);
    _cancelHold();
    _focusNode.dispose();
    super.dispose();
  }

  void _claimPendingFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focusNode.canRequestFocus) {
        _focusNode.requestFocus();
      }
      widget.onPendingFocusClaimed?.call();
    });
  }

  Rect? _anchorGlobalRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  Gradient? _resolveCellBgGradient(TornePalette p) {
    final isReserved = widget.matchedOwnedSchedule != null;
    if (isReserved) {
      return epgReservedHourGradient(
        epgReservedBandHourJst(widget.event.start, widget.event.end),
        isDark: p.isDark,
      );
    }
    final isPast = !widget.event.end.isAfter(widget.now);
    if (widget.suppressed || isPast) return null;
    return switch (widget.event.genreLevel1) {
      0x3 => p.epgDramaGradient,
      0x6 => p.epgMovieGradient,
      0x7 => p.epgAnimeGradient,
      _ => null,
    };
  }

  Color _resolveCellBgColor(TornePalette p) {
    final isReserved = widget.matchedOwnedSchedule != null;
    if (isReserved) {
      return torneEpgHourColor(
        epgReservedBandHourJst(widget.event.start, widget.event.end),
      );
    }
    final isPast = !widget.event.end.isAfter(widget.now);
    if (widget.suppressed) {
      return p.epgCellBg;
    } else if (isPast) {
      return p.epgPastBg;
    } else if (widget.event.genreLevel1 == 0x3) {
      return p.epgDramaBg;
    } else if (widget.event.genreLevel1 == 0x6) {
      return p.epgMovieBg;
    } else if (widget.event.genreLevel1 == 0x7) {
      return p.epgAnimeBg;
    }
    return p.epgCellBg;
  }

  static String? _computeExcerpt(EpgEvent event) {
    final raw = (event.shortText?.trim().isNotEmpty == true)
        ? event.shortText!.trim()
        : (event.description?.trim().isNotEmpty == true
              ? event.description!.trim()
              : null);
    return raw?.replaceAll(_wsCollapseRe, ' ');
  }

  String? _resolveExcerpt() => _cachedExcerpt;

  void _openDetail() {
    final matched = widget.matchedOwnedSchedule;
    final durMin = math.max(1, widget.event.duration.inMinutes);
    final unitIdx = matched != null
        ? (widget.activeRegs.indexWhere((r) => r.host == matched.reg.host) + 1)
        : 1;
    final qMode = matched?.schedule.desiredQualityMode ?? 230;
    final p = TornePalette.of(context);
    final m = widget.metrics;
    final isPast = matched == null && !widget.event.end.isAfter(widget.now);
    showEpgEventDetail(
      context,
      reg: widget.reg,
      ref: widget.ref,
      activeRegs: widget.activeRegs,
      matchedOwned: matched,
      channel: widget.channel,
      channelName: widget.channelName,
      event: widget.event,
      existingSchedule: matched?.schedule,
      existingScheduleReg: matched?.reg,
      reservedNasneName: widget.showNasneOwnerName && matched != null
          ? nasneDisplayLabel(matched.reg)
          : null,
      channelLogo: widget.channelLogo,
      channelNumber: widget.channelNumber,
      qualityMode: qMode,
      nasneUnitNumber: unitIdx > 0 ? unitIdx : 1,
      sizeLabel: matched != null
          ? estimateEpgRecordingSizeGb(Duration(minutes: durMin), qMode)
          : null,
      onWatch: widget.onWatch,
      anchorGlobalRect: _anchorGlobalRect(),
      cellBgColor: _resolveCellBgColor(p),
      cellBgGradient: _resolveCellBgGradient(p),
      isPast: isPast,
      titleFontSize: (m.titleFontSize * widget.visualScale).clamp(7.5, 16.0),
      minuteSqSize: (EpgMinuteBox.defaultSize(m.badgeScale) * widget.visualScale)
          .clamp(8.5, 22.0),
      minuteFontSize: (m.timeFontSize * 0.88 * widget.visualScale)
          .clamp(6.5, 13.0),
      badgeScale: (m.badgeScale * widget.visualScale).clamp(0.50, 1.35),
      excerpt: _resolveExcerpt(),
    );
  }

  void _openReserveCard() {
    final anchorRect = _anchorGlobalRect();
    final p = TornePalette.of(context);
    final m = widget.metrics;
    final isPast =
        widget.matchedOwnedSchedule == null &&
        !widget.event.end.isAfter(widget.now);
    unawaited(
      showTorneEpgReserveDialog(
        context: context,
        ref: widget.ref,
        reg: widget.reg,
        activeRegs: widget.activeRegs,
        channel: widget.channel,
        event: widget.event,
        channelLogo: widget.channelLogo,
        channelNumber: widget.channelNumber,
        matchedOwned: widget.matchedOwnedSchedule,
        onWatch: widget.onWatch,
        onOpenDetail: _openDetail,
        anchorGlobalRect: anchorRect,
        cellBgColor: _resolveCellBgColor(p),
        cellBgGradient: _resolveCellBgGradient(p),
        isPast: isPast,
        titleFontSize: (m.titleFontSize * widget.visualScale).clamp(7.5, 16.0),
        minuteSqSize:
            (EpgMinuteBox.defaultSize(m.badgeScale) * widget.visualScale)
                .clamp(8.5, 22.0),
        minuteFontSize: (m.timeFontSize * 0.88 * widget.visualScale)
            .clamp(6.5, 13.0),
        badgeScale: (m.badgeScale * widget.visualScale).clamp(0.50, 1.35),
        excerpt: _resolveExcerpt(),
      ),
    );
  }

  void _openDrawer() {
    final anchorRect = _anchorGlobalRect();
    final p = TornePalette.of(context);
    final m = widget.metrics;
    final isPast =
        widget.matchedOwnedSchedule == null &&
        !widget.event.end.isAfter(widget.now);
    unawaited(
      openTorneEpgActionDrawer(
        context: context,
        ref: widget.ref,
        reg: widget.reg,
        activeRegs: widget.activeRegs,
        channel: widget.channel,
        event: widget.event,
        channelLogo: widget.channelLogo,
        channelNumber: widget.channelNumber,
        matchedOwned: widget.matchedOwnedSchedule,
        onWatch: widget.onWatch,
        onOpenDetail: _openDetail,
        anchorGlobalRect: anchorRect,
        cellBgColor: _resolveCellBgColor(p),
        cellBgGradient: _resolveCellBgGradient(p),
        isPast: isPast,
        titleFontSize: (m.titleFontSize * widget.visualScale).clamp(7.5, 16.0),
        minuteSqSize:
            (EpgMinuteBox.defaultSize(m.badgeScale) * widget.visualScale)
                .clamp(8.5, 22.0),
        minuteFontSize: (m.timeFontSize * 0.88 * widget.visualScale)
            .clamp(6.5, 13.0),
        badgeScale: (m.badgeScale * widget.visualScale).clamp(0.50, 1.35),
        excerpt: _resolveExcerpt(),
      ),
    );
  }

  KeyEventResult _handleTileKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyM ||
        key == LogicalKeyboardKey.contextMenu) {
      if (event is KeyDownEvent) {
        _holdTimer?.cancel();
        _openDrawer();
      }
      return KeyEventResult.handled;
    }
    final isActivate =
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA;
    if (!isActivate) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      if (_holdingKey) return KeyEventResult.handled;
      _holdingKey = true;
      _longPressFired = false;
      _holdTimer?.cancel();
      _holdTimer = Timer(const Duration(milliseconds: 450), () {
        if (!mounted || !_holdingKey) return;
        _holdingKey = false;
        _longPressFired = true;
        _openDrawer();
      });
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is KeyUpEvent) {
      final wasHolding = _holdingKey;
      final fired = _longPressFired;
      _cancelHold();
      if (wasHolding && !fired) {
        _openReserveCard();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final theme = Theme.of(context);
    final isDark = p.isDark;
    final event = widget.event;
    final matchedOwned = widget.matchedOwnedSchedule;
    final isReserved = matchedOwned != null;
    final totalMin = widget.guideEnd.difference(widget.guideStart).inMinutes;
    final startMin = math.max(
      0,
      event.start.difference(widget.guideStart).inMinutes,
    );
    final endMin = math.min(
      totalMin,
      event.end.difference(widget.guideStart).inMinutes,
    );
    final m = widget.metrics;
    final top = startMin * m.pxPerMinute;
    final height = math.max(2.0, (endMin - startMin) * m.pxPerMinute - 1);
    final isPast = !isReserved && !event.end.isAfter(widget.now);

    final parsedTitle = widget.parsedTitle;
    final jstStart = jstWallClock(event.start);
    final minuteText = jstStart.minute.toString().padLeft(2, '0');
    // In this guide mode, reserved cells always fill with their latest time-band gradient.
    final useReservedFill = isReserved;
    // Minute box uses high-contrast start time band color (soft gray for ended programmes).
    final minuteBadgeBg = isPast
        ? p.epgPastMinuteBg
        : epgMinuteBoxColor(jstStart.hour);
    final isPaid = isPaidBroadcastEvent(
      event,
      channel: widget.channel,
      parsed: parsedTitle,
    );
    final titleColor = useReservedFill
        ? Colors.white
        : isPast
        ? p.epgPastText
        : (isDark
              ? Colors.white.withValues(alpha: 0.95)
              : const Color(0xFF1F1F1F));
    final titleStyle = appProgramTitleTextStyle(
      theme.textTheme.bodySmall?.copyWith(
        fontSize: m.titleFontSize,
        color: titleColor,
        height: 1.24,
      ),
    );
    final descFontSize = _epgOpticalLogicalDescFontSize;
    final descStyle = appDetailBodyTextStyle(
      TextStyle(
        fontSize: descFontSize,
        color: useReservedFill
            ? Colors.white.withValues(alpha: 0.90)
            : isPast
            ? p.epgPastText
            : p.textMuted,
        height: 1.25,
      ),
    );
    final excerpt = _resolveExcerpt();
    final minContentH = EpgMinuteBox.defaultHeight(m.badgeScale) + 0.5;
    final isHiddenBySpace = height < minContentH;
    _isHiddenBySpace = isHiddenBySpace;
    final hideContent = widget.suppressed && !useReservedFill;
    final effectiveStickyDy = hideContent || isPast || isHiddenBySpace
        ? 0.0
        : _stickyDy.clamp(0.0, math.max(0.0, height - 10.0)).toDouble();

    final leadingAttrs = parsedTitle == null
        ? const <String>[]
        : <String>[
            for (final tag in parsedTitle.attributeBadges)
              if (tag == '映') tag,
          ];
    final trailingAttrs = parsedTitle == null
        ? const <String>[]
        : <String>[
            for (final tag in parsedTitle.attributeBadges)
              if (tag != '映') tag,
          ];

    TextSpan buildTitleSpan(
      TextStyle effectiveTitleStyle, {
      required bool compact,
      List<PlaceholderDimensions>? outDims,
    }) {
      final paidSize = (compact ? 11.5 : 13.0) * m.badgeScale;
      final inlineSize = ((compact ? 10.6 : 12.4) * m.badgeScale).clamp(
        8.5,
        17.5,
      );
      final attrSize = (12.4 * m.badgeScale).clamp(9.5, 17.5);
      final padGap = 2.0 * m.badgeScale;
      final children = <InlineSpan>[];

      if (isPaid) {
        outDims?.add(
          PlaceholderDimensions(
            size: Size(paidSize + padGap, paidSize),
            alignment: PlaceholderAlignment.middle,
          ),
        );
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: padGap),
              child: EpgPaidBroadcastBadge(
                inverted: useReservedFill,
                mutedPast: isPast,
                compact: compact,
                badgeScale: m.badgeScale,
              ),
            ),
          ),
        );
      }
      for (final kind in parsedTitle!.inlineBadges) {
        outDims?.add(
          PlaceholderDimensions(
            size: Size(inlineSize + padGap, inlineSize),
            alignment: PlaceholderAlignment.middle,
          ),
        );
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: padGap),
              child: EpgInlineTitleBadge(
                kind: kind,
                inverted: useReservedFill,
                compact: compact,
                badgeScale: m.badgeScale,
                outlineOrangeStyle: true,
                mutedPast: isPast,
                isDark: isDark,
              ),
            ),
          ),
        );
      }
      for (final tag in leadingAttrs) {
        final w = tag.runes.length <= 2 ? attrSize : attrSize * 1.4;
        outDims?.add(
          PlaceholderDimensions(
            size: Size(w + padGap, attrSize),
            alignment: PlaceholderAlignment.middle,
          ),
        );
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: padGap),
              child: EpgAttributeMiniBadge(
                label: tag,
                inverted: useReservedFill,
                isDark: isDark,
                badgeScale: m.badgeScale,
                torneAccent: true,
                mutedPast: isPast,
              ),
            ),
          ),
        );
      }
      children.add(TextSpan(text: parsedTitle.cleanTitle));
      if (!compact) {
        for (final tag in trailingAttrs) {
          final w = tag.runes.length <= 2 ? attrSize : attrSize * 1.4;
          outDims?.add(
            PlaceholderDimensions(
              size: Size(w + padGap, attrSize),
              alignment: PlaceholderAlignment.middle,
            ),
          );
          children.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsets.only(left: padGap),
                child: EpgAttributeMiniBadge(
                  label: tag,
                  inverted: useReservedFill,
                  isDark: isDark,
                  badgeScale: m.badgeScale,
                  torneAccent: true,
                  mutedPast: isPast,
                ),
              ),
            ),
          );
        }
      }
      return TextSpan(style: effectiveTitleStyle, children: children);
    }

    Widget buildTitleWidget(int? maxLines) {
      if (parsedTitle == null) return const SizedBox.shrink();
      if (!isPaid &&
          parsedTitle.inlineBadges.isEmpty &&
          leadingAttrs.isEmpty &&
          trailingAttrs.isEmpty) {
        return Text(
          parsedTitle.cleanTitle,
          style: titleStyle,
          maxLines: maxLines,
          overflow: TextOverflow.clip,
        );
      }
      return Text.rich(
        buildTitleSpan(titleStyle, compact: false),
        style: titleStyle,
        maxLines: maxLines,
        overflow: TextOverflow.clip,
      );
    }

    double measureTitleHeight(double maxWidth) {
      if (parsedTitle == null || maxWidth <= 8.0) return 0.0;
      final textScaler = MediaQuery.textScalerOf(context);
      final key =
          '${parsedTitle.cleanTitle}|$isPaid|${parsedTitle.inlineBadges.length}|${leadingAttrs.length}|${trailingAttrs.length}|${maxWidth.toStringAsFixed(1)}|${titleStyle.fontSize}|${textScaler.scale(14.0).toStringAsFixed(2)}';
      if (_cachedTitleMeasureKey == key && _cachedTitleMeasureHeight != null) {
        return _cachedTitleMeasureHeight!;
      }
      final dims = <PlaceholderDimensions>[];
      final span = buildTitleSpan(titleStyle, compact: false, outDims: dims);
      final tp = TextPainter(
        text: span,
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      );
      if (dims.isNotEmpty) {
        tp.setPlaceholderDimensions(dims);
      }
      tp.layout(maxWidth: maxWidth);
      final h = tp.height;
      tp.dispose();
      _cachedTitleMeasureKey = key;
      _cachedTitleMeasureHeight = h;
      return h;
    }

    // Flush-top square minute box with condensed LogoTypeGothic digits
    final double minuteBoxW = EpgMinuteBox.defaultWidth(m.badgeScale);
    final Widget minuteBadge = EpgMinuteBox(
      minuteText: minuteText,
      backgroundColor: minuteBadgeBg,
      badgeScale: m.badgeScale,
    );

    const double rightPad = 3.5;
    final tileInnerW =
        widget.widthOverride ??
        math.max(20.0, widget.logicalChannelWidth - widget.sideInset * 2);
    final textColW = math.max(16.0, tileInnerW - minuteBoxW - 3.0 - rightPad);

    final Widget content = hideContent
        ? const SizedBox.expand()
        : isHiddenBySpace
        ? Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: minuteBoxW,
              height: height,
              child: ColoredBox(color: minuteBadgeBg),
            ),
          )
        : ClipRect(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                0,
                effectiveStickyDy,
                rightPad,
                2.0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  minuteBadge,
                  const SizedBox(width: 3),
                  if (parsedTitle != null)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 1.0),
                        child: () {
                          final availH = math.max(
                            0.0,
                            height - effectiveStickyDy - 3.0,
                          );
                          final titleLineH = m.titleFontSize * 1.24;
                          final descLineH = descFontSize * 1.25;
                          if (excerpt != null &&
                              excerpt.isNotEmpty &&
                              availH >= titleLineH + descLineH + 4.0) {
                            final titleH = measureTitleHeight(textColW);
                            final remH = availH - titleH - 3.5;
                            final descMaxLines = (remH / descLineH).floor();
                            if (descMaxLines >= 1) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  buildTitleWidget(null),
                                  Flexible(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        excerpt,
                                        style: descStyle,
                                        maxLines: descMaxLines,
                                        overflow: TextOverflow.clip,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            }
                          }
                          final maxTitleLines = math.max(
                            1,
                            (availH / titleLineH).floor(),
                          );
                          return buildTitleWidget(maxTitleLines);
                        }(),
                      ),
                    ),
                ],
              ),
            ),
          );

    // Drama (0x3), Movie (0x6), and Anime (0x7) use gentle vertical gradients;
    // reserved cells always use their latest time-band vertical gradient.
    final bgGradient = _resolveCellBgGradient(p);
    final bgColor = _resolveCellBgColor(p);
    final Widget tileBody = effectiveStickyDy > 0.0
        ? RepaintBoundary(child: content)
        : content;
    final Widget decoratedTile = Focus(
      focusNode: _focusNode,
      onFocusChange: (focused) {
        if (!focused) {
          _cancelHold();
          _removeShortTooltipOverlay();
        }
        if (_focused != focused) setState(() => _focused = focused);
        if (focused) {
          _scheduleShortTooltipSync();
        }
      },
      onKeyEvent: _handleTileKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openReserveCard,
        onLongPress: _openDrawer,
        onSecondaryTap: _openDrawer,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: bgGradient,
            color: bgGradient == null ? bgColor : null,
            border: Border(
              bottom: BorderSide(
                color: useReservedFill
                    ? Colors.black.withValues(alpha: 0.22)
                    : p.epgCellBorder,
                width: 0.7,
              ),
            ),
          ),
          child: _focused
              ? TorneEpgRainbowFocusOutline(
                  borderRadius: 1.5,
                  strokeWidth: 2.6,
                  child: tileBody,
                )
              : tileBody,
        ),
      ),
    );

    if (widget.leftOverride != null && widget.widthOverride != null) {
      return Positioned(
        top: top,
        left: widget.leftOverride,
        width: widget.widthOverride,
        height: height.toDouble(),
        child: RepaintBoundary(child: decoratedTile),
      );
    }

    return Positioned(
      top: top,
      left: widget.sideInset,
      right: widget.sideInset,
      height: height.toDouble(),
      child: decoratedTile,
    );
  }
}

/// Parses EIT `event_id` from XSRS `desiredMatchingID`.
int? parseScheduleEventId(String desiredMatchingId) {
  final parts = desiredMatchingId.split(',');
  if (parts.length < 4) return null;
  final raw = parts[3].trim();
  if (raw.isEmpty) return null;
  final parsed = (raw.startsWith('0x') || raw.startsWith('0X'))
      ? int.tryParse(raw.substring(2), radix: 16)
      : int.tryParse(raw);
  if (parsed == null || parsed <= 0) return null;
  return parsed;
}

/// Finds an active reservation matching [event] on [channel].
RecordSchedule? findMatchingSchedule(
  List<RecordSchedule> schedules,
  Channel channel,
  EpgEvent event,
) {
  for (final s in schedules) {
    if (s.channel.broadcastingType != channel.broadcastingType ||
        s.channel.serviceId != channel.serviceId) {
      continue;
    }
    final eid = parseScheduleEventId(s.desiredMatchingId);
    if (eid == weeklyTargetNotFoundEventId) continue;
    if (eid != null &&
        eid == event.eventId &&
        s.start.isBefore(event.end) &&
        event.start.isBefore(s.end)) {
      return s;
    }
  }
  for (final s in schedules) {
    if (s.channel.broadcastingType != channel.broadcastingType ||
        s.channel.serviceId != channel.serviceId) {
      continue;
    }
    if (parseScheduleEventId(s.desiredMatchingId) ==
        weeklyTargetNotFoundEventId) {
      continue;
    }
    final exactMatch =
        s.start.difference(event.start).abs() <= const Duration(minutes: 2) &&
        s.end.difference(event.end).abs() <= const Duration(minutes: 2);
    final partialStartMatch =
        s.end.difference(event.end).abs() <= const Duration(minutes: 2) &&
        !s.start.isBefore(event.start.subtract(const Duration(minutes: 2))) &&
        s.start.isBefore(event.end);
    if (exactMatch || partialStartMatch) {
      return s;
    }
  }
  return null;
}

/// Resolves the EPG column index, active broadcast [EpgEvent], and corresponding
/// tile key matching [targetChannel] at [now] inside [guide].
({int serviceIndex, EpgEvent event, String tileKey})?
findEpgTileTargetForLiveChannel({
  required EpgGuide guide,
  required LiveChannel targetChannel,
  required DateTime now,
}) {
  final sid = targetChannel.serviceId;
  if (sid == null) return null;
  final nid = targetChannel.networkId;
  final tsid = targetChannel.transportStreamId;
  var serviceIdx = guide.services.indexWhere(
    (s) =>
        s.channel.serviceId == sid &&
        (nid == null || s.channel.networkId == nid),
  );
  if (serviceIdx < 0 && nid != null && tsid != null) {
    serviceIdx = guide.services.indexWhere(
      (s) => s.channel.networkId == nid && s.channel.transportStreamId == tsid,
    );
  }
  if (serviceIdx < 0) return null;
  final svc = guide.services[serviceIdx];
  final ev = findActiveEpgEvent(sortEpgEventsByStart(svc.events), now);
  if (ev == null) return null;
  return (
    serviceIndex: serviceIdx,
    event: ev,
    tileKey: '${svc.channel.serviceId}-${ev.eventId}-${ev.start}',
  );
}

/// Variant of [findMatchingSchedule] that retains the owning nasne record.
OwnedRecordSchedule? findMatchingOwnedSchedule(
  List<OwnedRecordSchedule> ownedSchedules,
  Channel channel,
  EpgEvent event,
) {
  final raw = [for (final o in ownedSchedules) o.schedule];
  final matched = findMatchingSchedule(raw, channel, event);
  if (matched == null) return null;
  for (final o in ownedSchedules) {
    if (identical(o.schedule, matched)) return o;
  }
  return null;
}

/// Shared EPG programme detail modal (`番組情報を見る`), styled with
/// `TorneDoubleRimDialog`, overhanging red clock badge when reserved, and
/// preserving Classic AlertDialog behavior when Classic mode is active.
void showEpgEventDetail(
  BuildContext context, {
  required RegisteredNasne reg,
  WidgetRef? ref,
  List<RegisteredNasne>? activeRegs,
  OwnedRecordSchedule? matchedOwned,
  required Channel channel,
  required String channelName,
  required EpgEvent event,
  RecordSchedule? existingSchedule,
  RegisteredNasne? existingScheduleReg,
  String? reservedNasneName,
  Uint8List? channelLogo,
  String? channelNumber,
  int? qualityMode,
  int? nasneUnitNumber,
  String? sizeLabel,
  VoidCallback? onWatch,
  Rect? anchorGlobalRect,
  Color? cellBgColor,
  Gradient? cellBgGradient,
  bool isPast = false,
  double titleFontSize = 11.5,
  double minuteSqSize = 15.0,
  double minuteFontSize = 9.5,
  double badgeScale = 1.0,
  String? excerpt,
}) {
  final now = DateTime.now();
  final useTorne = isAppTorneTypographyEnabled;
  final watchable = useTorne
      ? onWatch != null
      : (onWatch != null && !event.start.isAfter(now) && event.end.isAfter(now));
  final recordingNow =
      existingSchedule != null &&
      event.end.isAfter(now) &&
      isScheduleCurrentlyRecording(existingSchedule, now: now);
  final ownerReg = existingScheduleReg ?? reg;
  final resolvedActiveRegs = activeRegs ?? <RegisteredNasne>[reg];
  final resolvedMatched =
      matchedOwned ??
      (existingSchedule != null
          ? OwnedRecordSchedule(reg: ownerReg, schedule: existingSchedule)
          : null);
  var actionInFlight = false;

  void openReserveModalFromDetail() {
    if (ref != null && context.mounted) {
      unawaited(
        showTorneEpgReserveDialog(
          context: context,
          ref: ref,
          reg: reg,
          activeRegs: resolvedActiveRegs,
          channel: channel,
          event: event,
          channelLogo: channelLogo,
          channelNumber: channelNumber,
          matchedOwned: resolvedMatched,
          onWatch: onWatch,
          onOpenDetail: () {},
          anchorGlobalRect: anchorGlobalRect,
          cellBgColor: cellBgColor,
          cellBgGradient: cellBgGradient,
          isPast: isPast,
          titleFontSize: titleFontSize,
          minuteSqSize: minuteSqSize,
          minuteFontSize: minuteFontSize,
          badgeScale: badgeScale,
          excerpt: excerpt,
        ),
      );
      return;
    }
    if (!context.mounted) return;
    if (existingSchedule != null) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ScheduleDetailPage(
            reg: ownerReg,
            scheduleId: existingSchedule.id,
            autofocusEdit: true,
          ),
        ),
      );
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ScheduleFormPage.fromEpg(
            reg,
            channel: channel,
            event: event,
          ),
        ),
      );
    }
  }

  final isPaid = isPaidBroadcastEvent(event, channel: channel);

  Widget buildDialog(
    BuildContext dialogContext, {
    Animation<double>? cardScaleAnimation,
    bool includeBackdropChrome = true,
  }) => EpgEventDetailDialog(
    event: event,
    channelName: channelName,
    isPaid: isPaid,
    reservedNasneName: reservedNasneName,
    isRecordingNow: recordingNow,
    channelLogo: channelLogo,
    channelNumber: channelNumber,
    qualityMode: qualityMode ?? existingSchedule?.desiredQualityMode,
    nasneUnitNumber: nasneUnitNumber,
    sizeLabel: sizeLabel,
    cardScaleAnimation: cardScaleAnimation,
    includeBackdropChrome: includeBackdropChrome,
    onDeleteReservation: existingSchedule != null && !recordingNow
        ? () async {
            if (actionInFlight) return;
            actionInFlight = true;
            try {
              final titleText =
                  event.title ?? existingSchedule.title ?? 'この番組';
              final ok = await confirmDialog(
                dialogContext,
                title: '予約を削除しますか？',
                message: '「$titleText」の予約を削除します。',
                confirmLabel: '予約を削除',
              );
              if (!ok) return;
              final scopeContext = context.mounted ? context : dialogContext;
              if (!scopeContext.mounted) return;
              final container = ProviderScope.containerOf(scopeContext);
              try {
                await container
                    .read(deviceServicesProvider(ownerReg))
                    .schedules
                    .deleteSchedule(existingSchedule.id);
                container.invalidate(schedulesProvider(ownerReg));
              } catch (e) {
                if (context.mounted) {
                  showSnack(context, userMessageForError(e));
                }
                return;
              }
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              if (context.mounted) showSnack(context, '予約を削除しました');
            } finally {
              actionInFlight = false;
            }
          }
        : null,
    onEditSchedule: existingSchedule != null
        ? () {
            if (actionInFlight) return;
            actionInFlight = true;
            Navigator.of(dialogContext).pop();
            if (useTorne) {
              openReserveModalFromDetail();
              return;
            }
            if (!context.mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ScheduleDetailPage(
                  reg: ownerReg,
                  scheduleId: existingSchedule.id,
                  autofocusEdit: true,
                ),
              ),
            );
          }
        : null,
    onStopRecording: recordingNow
        ? () async {
            if (actionInFlight) return;
            actionInFlight = true;
            try {
              final titleText =
                  event.title ?? existingSchedule.title ?? 'この番組';
              final ok = await confirmDialog(
                dialogContext,
                title: '録画を停止しますか？',
                message:
                    '「$titleText」の録画を停止します。'
                    'ここまでに録画された内容は録画済み一覧に残ります。',
                confirmLabel: '録画を停止',
              );
              if (!ok) return;
              final scopeContext = context.mounted ? context : dialogContext;
              if (!scopeContext.mounted) return;
              final container = ProviderScope.containerOf(scopeContext);
              try {
                await stopRecordingScheduleAndRefresh(
                  container: container,
                  reg: ownerReg,
                  scheduleId: existingSchedule.id,
                );
              } catch (e) {
                if (context.mounted) {
                  showSnack(context, userMessageForError(e));
                }
                return;
              }
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              if (context.mounted) showSnack(context, '録画を停止しました');
            } finally {
              actionInFlight = false;
            }
          }
        : null,
    onReserve: existingSchedule == null && event.end.isAfter(now)
        ? () {
            if (actionInFlight) return;
            actionInFlight = true;
            Navigator.of(dialogContext).pop();
            if (useTorne) {
              openReserveModalFromDetail();
              return;
            }
            if (!context.mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ScheduleFormPage.fromEpg(
                  reg,
                  channel: channel,
                  event: event,
                ),
              ),
            );
          }
        : null,
    onWatch: watchable
        ? () {
            if (actionInFlight) return;
            actionInFlight = true;
            Navigator.of(dialogContext).pop();
            if (!context.mounted) return;
            onWatch();
          }
        : null,
  );

  if (!useTorne) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => buildDialog(dialogContext),
    );
    return;
  }

  unawaited(
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '番組情報を閉じる',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 185),
      pageBuilder: (dialogCtx, anim, _) {
        final p = TornePalette.of(dialogCtx);
        final jstStart = jstWallClock(event.start);
        final focusPreview = buildFloatingEpgFocusPreview(
          context: dialogCtx,
          anchorGlobalRect: anchorGlobalRect,
          event: event,
          isReserved: existingSchedule != null,
          startHourJst: jstStart.hour,
          startMinute: jstStart.minute,
          isDark: p.isDark,
          channel: channel,
          cellBgColor: cellBgColor,
          cellBgGradient: cellBgGradient,
          isPast: isPast,
          titleFontSize: titleFontSize,
          minuteSqSize: minuteSqSize,
          minuteFontSize: minuteFontSize,
          badgeScale: badgeScale,
          excerpt: excerpt,
        );
        final backdropColor = anchorGlobalRect != null
            ? (p.isDark ? const Color(0x850A0C10) : const Color(0x8FFFFFFF))
            : const Color(0x7A000000);
        final cardScale = Tween<double>(begin: 0.95, end: 1.0).animate(
          CurvedAnimation(
            parent: anim,
            curve: const Cubic(0.22, 1.0, 0.36, 1.0),
          ),
        );
        return Material(
          type: MaterialType.transparency,
          child: FocusScope(
            autofocus: true,
            onKeyEvent: swallowActivateRepeatKeyEvent,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(dialogCtx).pop(),
                    child: FadeTransition(
                      opacity: anim,
                      child: ColoredBox(color: backdropColor),
                    ),
                  ),
                ),
                ?focusPreview,
                Positioned(
                  left: 16,
                  bottom: MediaQuery.paddingOf(dialogCtx).bottom + 22,
                  child: FadeTransition(
                    opacity: anim,
                    child: TorneCloseFab(
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                    ),
                  ),
                ),
                buildDialog(
                  dialogCtx,
                  cardScaleAnimation: cardScale,
                  includeBackdropChrome: false,
                ),
              ],
            ),
          ),
        );
      },
      transitionBuilder: (_, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(opacity: curved, child: child);
      },
    ),
  );
}

class EpgEventDetailDialog extends StatefulWidget {
  const EpgEventDetailDialog({
    super.key,
    required this.event,
    required this.channelName,
    this.isPaid = false,
    this.reservedNasneName,
    this.isRecordingNow = false,
    this.channelLogo,
    this.channelNumber,
    this.qualityMode,
    this.nasneUnitNumber,
    this.sizeLabel,
    this.onReserve,
    this.onDeleteReservation,
    this.onEditSchedule,
    this.onStopRecording,
    this.onWatch,
    this.cardScaleAnimation,
    this.includeBackdropChrome = true,
  });

  final EpgEvent event;
  final String channelName;
  final bool isPaid;
  final String? reservedNasneName;
  final bool isRecordingNow;
  final Uint8List? channelLogo;
  final String? channelNumber;
  final int? qualityMode;
  final int? nasneUnitNumber;
  final String? sizeLabel;
  final VoidCallback? onReserve;
  final VoidCallback? onDeleteReservation;
  final VoidCallback? onEditSchedule;
  final VoidCallback? onStopRecording;
  final VoidCallback? onWatch;
  final Animation<double>? cardScaleAnimation;
  final bool includeBackdropChrome;

  @override
  State<EpgEventDetailDialog> createState() => _EpgEventDetailDialogState();
}

class _EpgEventDetailDialogState extends State<EpgEventDetailDialog> {
  final ScrollController _scrollController = ScrollController();
  bool _bodyFocused = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  KeyEventResult _handleBodyKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_scrollController.hasClients) return KeyEventResult.ignored;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent <= 0) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (pos.pixels < pos.maxScrollExtent - 1.0) {
        final next = (pos.pixels + 72.0).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        unawaited(
          _scrollController.animateTo(
            next,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeOut,
          ),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (pos.pixels > pos.minScrollExtent + 1.0) {
        final next = (pos.pixels - 72.0).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        unawaited(
          _scrollController.animateTo(
            next,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeOut,
          ),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final theme = Theme.of(context);
    final genreLabel = epgGenreLabel(event.genreLevel1);
    final focusPrimaryReserve = widget.onReserve != null;
    final focusPrimaryEdit =
        !focusPrimaryReserve && widget.onEditSchedule != null;
    final focusPrimaryWatch =
        !focusPrimaryReserve && !focusPrimaryEdit && widget.onWatch != null;
    final focusClose =
        !focusPrimaryReserve && !focusPrimaryEdit && !focusPrimaryWatch;
    final reservedText = widget.reservedNasneName != null
        ? '録画予約済み（${widget.reservedNasneName}）'
        : '録画予約済み';

    if (!isAppTorneTypographyEnabled) {
      final isDark = theme.brightness == Brightness.dark;
      final reservedColor = isDark
          ? Colors.redAccent
          : const Color(0xFFD32F2F);
      return AlertDialog(
        title: BroadcastTitleHeading(
          rawTitle: event.title ?? '番組情報なし',
          style: theme.textTheme.headlineSmall,
          darkSurface: isDark,
          isPaid: widget.isPaid,
        ),
        content: Focus(
          onFocusChange: (focused) {
            if (_bodyFocused != focused) setState(() => _bodyFocused = focused);
          },
          onKeyEvent: _handleBodyKeyEvent,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: _bodyFocused
                  ? Border.all(
                      color: isDark ? Colors.amberAccent : Colors.amber,
                      width: 2,
                    )
                  : null,
            ),
            child: SingleChildScrollView(
              controller: _scrollController,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.channelName,
                    style: appChannelNameTextStyle(theme.textTheme.bodySmall),
                  ),
                  if (genreLabel != null)
                    Text(
                      'ジャンル: $genreLabel',
                      style: appDetailBodyTextStyle(theme.textTheme.bodySmall),
                    ),
                  Text(
                    '${formatDateTimeWithWeekdayJst(event.start)} 〜 '
                    '${formatTimeJst(event.end)}'
                    '（${event.duration.inMinutes}分）',
                    style: appDateTimeTextStyle(theme.textTheme.bodyMedium),
                  ),
                  if (widget.onEditSchedule != null ||
                      widget.isRecordingNow) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.onEditSchedule != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.fiber_manual_record,
                                size: 12,
                                color: reservedColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                reservedText,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: reservedColor,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        if (widget.isRecordingNow)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFC62828),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              '録画中',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (event.shortText != null &&
                      event.shortText!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(event.shortText!, style: appDetailBodyTextStyle()),
                  ],
                  if (event.description != null &&
                      event.description!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      '番組内容',
                      style: appDetailHeadingTextStyle(
                        theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(event.description!, style: appDetailBodyTextStyle()),
                  ],
                  if (event.cast != null && event.cast!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      '出演者',
                      style: appDetailHeadingTextStyle(
                        theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(event.cast!, style: appDetailBodyTextStyle()),
                  ],
                  for (final item in event.extendedItems) ...[
                    const SizedBox(height: 12),
                    Text(
                      item.label,
                      style: appDetailHeadingTextStyle(
                        theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(item.value, style: appDetailBodyTextStyle()),
                  ],
                  if (event.extendedText != null &&
                      event.extendedText!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(event.extendedText!, style: appDetailBodyTextStyle()),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            autofocus: focusClose,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
          if (widget.onWatch != null)
            FilledButton.icon(
              autofocus: focusPrimaryWatch,
              onPressed: widget.onWatch,
              icon: const Icon(Icons.live_tv, size: 18),
              label: const Text('試聴'),
            ),
          if (widget.onStopRecording != null)
            OutlinedButton.icon(
              onPressed: widget.onStopRecording,
              icon: const Icon(Icons.stop_circle_outlined, size: 18),
              label: const Text('録画を停止'),
            ),
          if (widget.onDeleteReservation != null)
            OutlinedButton.icon(
              onPressed: widget.onDeleteReservation,
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('予約を削除'),
            ),
          if (widget.onEditSchedule != null)
            FilledButton.icon(
              autofocus: focusPrimaryEdit,
              onPressed: widget.onEditSchedule,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('予約を編集'),
            )
          else if (widget.onReserve != null)
            FilledButton.icon(
              autofocus: focusPrimaryReserve,
              onPressed: widget.onReserve,
              icon: const Icon(Icons.fiber_manual_record, size: 18),
              label: const Text('録画予約'),
            ),
        ],
      );
    }

    final p = TornePalette.of(context);
    final mq = MediaQuery.of(context);
    final isDark = p.isDark;
    final now = DateTime.now();
    final isLive = !event.start.isAfter(now) && event.end.isAfter(now);
    final isReserved = widget.onEditSchedule != null || widget.isRecordingNow;
    final torneGenre = torneEpgGenreLabel(event.genreLevel1);

    final timeBase = formatTorneEpgDateTimeRange(event.start, event.end);
    final timeStr = (isReserved && widget.sizeLabel != null)
        ? '$timeBase ${widget.sizeLabel}'
        : timeBase;

    final hasRightAction =
        widget.onEditSchedule != null || widget.onReserve != null;

    Widget dialogCard = Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 64),
      child: TorneDoubleRimDialog(
        maxWidth: 360,
        maxHeight: math.min(mq.size.height * 0.86, 610),
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        showReservedClockBadge: isReserved,
        isRecordingBadge: widget.isRecordingNow,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Station row + quality/nasne icons (nasne icon always visible)
            Row(
              children: [
                if (widget.channelLogo != null) ...[
                  ChannelLogoPlate(
                    bytes: widget.channelLogo!,
                    width: 26,
                    height: 15,
                    darkSurface: isDark,
                    borderRadius: 2,
                  ),
                  const SizedBox(width: 5),
                ],
                if (widget.channelNumber != null) ...[
                  Text(
                    widget.channelNumber!,
                    style: appChannelNumberTextStyle(
                      TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    widget.channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: appChannelNameTextStyle(
                      TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                ),
                if (isReserved) ...[
                  TorneReserveModeBadge(
                    label: widget.qualityMode == 100 ? 'DR' : '3倍',
                  ),
                  const SizedBox(width: 5),
                ],
                TorneNasneIcon(
                  unitNumber: widget.nasneUnitNumber ?? 1,
                  color: const Color(0xFF9A9C9F),
                ),
              ],
            ),
            const SizedBox(height: 4),

            BroadcastTitleHeading(
              rawTitle: event.title ?? '番組情報なし',
              style: TextStyle(
                fontSize: 14,
                color: p.textPrimary,
                height: 1.3,
              ),
              darkSurface: isDark,
              isPaid: widget.isPaid,
            ),
            const SizedBox(height: 5),

            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 3,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : Colors.black.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                timeStr,
                style: appDateTimeTextStyle(
                  TextStyle(fontSize: 11, color: p.textSecondary),
                ),
              ),
            ),
            const SizedBox(height: 6),

            // Scrollable detail inner box with recessed shadow lip
            Flexible(
              child: Focus(
                onFocusChange: (focused) {
                  if (_bodyFocused != focused) {
                    setState(() => _bodyFocused = focused);
                  }
                },
                onKeyEvent: _handleBodyKeyEvent,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1B1E25)
                          : const Color(0xFFF8F8F9),
                      borderRadius: BorderRadius.circular(4),
                      border: _bodyFocused
                          ? Border.all(
                              color: isDark ? Colors.amberAccent : Colors.amber,
                              width: 2,
                            )
                          : Border.all(
                              color: isDark
                                  ? Colors.black.withValues(alpha: 0.55)
                                  : Colors.black.withValues(alpha: 0.16),
                              width: 1.0,
                            ),
                    ),
                    child: Stack(
                      children: [
                        SingleChildScrollView(
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (event.shortText != null &&
                                  event.shortText!.isNotEmpty) ...[
                                Text(
                                  event.shortText!,
                                  style: appDetailBodyTextStyle(
                                    TextStyle(
                                      fontSize: 12,
                                      height: 1.5,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (event.description != null &&
                                  event.description!.isNotEmpty) ...[
                                Text(
                                  '番組内容',
                                  style: appDetailHeadingTextStyle(
                                    theme.textTheme.titleSmall?.copyWith(
                                      fontSize: 11,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  event.description!,
                                  style: appDetailBodyTextStyle(
                                    TextStyle(
                                      fontSize: 12,
                                      height: 1.54,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (event.cast != null &&
                                  event.cast!.isNotEmpty) ...[
                                Text(
                                  '出演者',
                                  style: appDetailHeadingTextStyle(
                                    theme.textTheme.titleSmall?.copyWith(
                                      fontSize: 11,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  event.cast!,
                                  style: appDetailBodyTextStyle(
                                    TextStyle(
                                      fontSize: 12,
                                      height: 1.54,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (torneGenre != null) ...[
                                Text(
                                  'ジャンル',
                                  style: appDetailHeadingTextStyle(
                                    theme.textTheme.titleSmall?.copyWith(
                                      fontSize: 11,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  torneGenre,
                                  style: appDetailBodyTextStyle(
                                    TextStyle(
                                      fontSize: 12,
                                      height: 1.5,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              for (final item in event.extendedItems) ...[
                                Text(
                                  item.label,
                                  style: appDetailHeadingTextStyle(
                                    theme.textTheme.titleSmall?.copyWith(
                                      fontSize: 11,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.value,
                                  style: appDetailBodyTextStyle(
                                    TextStyle(
                                      fontSize: 12,
                                      height: 1.5,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (event.extendedText != null &&
                                  event.extendedText!.isNotEmpty)
                                Text(
                                  event.extendedText!,
                                  style: appDetailBodyTextStyle(
                                    TextStyle(
                                      fontSize: 12,
                                      height: 1.5,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // Top inner recessed lip shadow
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: 6,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.black.withValues(
                                      alpha: isDark ? 0.36 : 0.14,
                                    ),
                                    Colors.transparent,
                                  ],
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
            ),

            if (widget.onWatch != null || hasRightAction) ...[
              const SizedBox(height: 8),
              // HTML 1fr 1fr 2-button pill footer
              Row(
                children: [
                  if (widget.onWatch != null)
                    Expanded(
                      child: Torne3DButton(
                        height: 34,
                        borderRadius: 999,
                        innerRadius: 999,
                        autofocus: focusPrimaryWatch,
                        onPressed: widget.onWatch,
                        child: Text(isLive ? '視聴する' : '選局する'),
                      ),
                    ),
                  if (widget.onWatch != null && hasRightAction)
                    const SizedBox(width: 8),
                  if (widget.onEditSchedule != null)
                    Expanded(
                      child: Torne3DButton(
                        height: 34,
                        borderRadius: 999,
                        innerRadius: 999,
                        autofocus: focusPrimaryEdit,
                        onPressed: widget.onEditSchedule,
                        child: const Text('予約の設定変更'),
                      ),
                    )
                  else if (widget.onReserve != null)
                    Expanded(
                      child: Torne3DButton(
                        height: 34,
                        borderRadius: 999,
                        innerRadius: 999,
                        autofocus: focusPrimaryReserve,
                        onPressed: widget.onReserve,
                        child: Text(isLive ? '録画する' : '録画予約する'),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    if (widget.cardScaleAnimation != null) {
      dialogCard = ScaleTransition(
        scale: widget.cardScaleAnimation!,
        child: dialogCard,
      );
    }

    if (!widget.includeBackdropChrome) {
      return Center(child: dialogCard);
    }

    return Material(
      type: MaterialType.transparency,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: swallowActivateRepeatKeyEvent,
        child: Stack(
          children: [
            Positioned(
              left: 16,
              bottom: mq.padding.bottom + 22,
              child: TorneCloseFab(
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Center(child: dialogCard),
          ],
        ),
      ),
    );
  }
}
