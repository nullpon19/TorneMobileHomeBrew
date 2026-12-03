/// Programme guide screen (plan 21): the channel x time grid for
/// terrestrial broadcasts, in the official torne layout style —
/// channels as columns, time flowing downwards, one day at a time.
/// Data comes from MetadataService.getProgrammeGuide (the EPGGet
/// dataset behind the MetadataService boundary, plan 12.8); the
/// screen only slices and renders it.
///
/// Plan 86 (plan 85 item 8): the app bar gains a programme
/// search entry point (epg_search_screen), which searches the
/// same held dataset by keyword and genre; its results open
/// the shared event detail dialog ([showEpgEventDetail]).
library;

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../app/bs_epg_providers.dart';
import '../core/core.dart';
import 'app_shell.dart';
import 'channel_badge.dart';
import 'epg_genre.dart';
import 'epg_search_screen.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_channel_switch_policy.dart';
import 'live_recording_policy.dart';
import 'live_screen.dart';
import 'multi_nasne_policy.dart';
import 'recording_stop_action.dart';
import 'schedule_form.dart';
import 'schedules_screen.dart';
import 'epg_subchannel_visibility.dart';
import 'widgets.dart';

/// Vertical scale of the grid: pixels per broadcast minute.
const double _pxPerMinute = 2.4;

/// Computes the vertical pixel offset of the EPG "now" indicator inside
/// `[dayStart, dayEnd)`, or `null` if [now] falls outside that day.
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
          child: Container(height: 2, color: Colors.red),
        ),
      ],
    );
  }
}
const double _defaultChannelWidth = 172;
const double _minFitChannelWidth = 156;
const double _maxFitChannelWidth = 210;
const double _rulerWidth = 40;
const double _headerHeight = 54;

/// Shared solid red fill colour for reserved EPG tiles in both light and dark
/// themes so reservations stand out distinctly from reddish genre tints.
const Color epgReservedFillColor = Color(0xFFC62828);

/// Merges all scheduled reservations and currently-recording titles across all
/// broadcasting bands (terrestrial / BS / CS) into clamped minute ranges in
/// `[dayStart, dayEnd)` for the left-edge time ruler indicator.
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
/// Chooses an exact divisor of [viewportWidth] near 172dp (down to 156dp)
/// so an integer number of columns fills the viewport edge-to-edge without
/// clipping the rightmost column (e.g., 5 full columns on Fire TV 960dp).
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
const double epgMinZoomScale = 0.65;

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
/// inside a viewport of [viewportWidth]. At `1.0` it matches the unzoomed
/// defaults identically.
EpgZoomMetrics computeEpgZoomMetrics({
  required double viewportWidth,
  required double zoomScale,
}) {
  final clamped = zoomScale.clamp(epgMinZoomScale, epgMaxZoomScale).toDouble();
  final baseWidth = resolveEpgChannelWidth(viewportWidth);
  final channelWidth = (clamped - 1.0).abs() < 0.0001
      ? baseWidth
      : (baseWidth * clamped).clamp(96.0, 340.0).toDouble();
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
    compactHeader: channelWidth < 126.0,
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

/// Resolves the horizontal snap target for [pixels] given [channelWidth] and
/// bounds `[minScrollExtent, maxScrollExtent]`, treating [maxScrollExtent]
/// as a valid snap stop so right-edge remainders never bounce back left.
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

/// Scroll physics that always settles with the grid aligned to a
/// channel-column boundary (or [ScrollMetrics.maxScrollExtent] at the right
/// end). Without it the horizontal scroll can rest a few pixels into a column,
/// leaving the leftmost visible column clipped by the viewport edge (plan 22).
class _ChannelSnapPhysics extends ScrollPhysics {
  const _ChannelSnapPhysics({required this.channelWidth, super.parent});

  final double channelWidth;

  @override
  _ChannelSnapPhysics applyTo(ScrollPhysics? ancestor) => _ChannelSnapPhysics(
    channelWidth: channelWidth,
    parent: buildParent(ancestor),
  );

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final double nearest = resolveEpgSnapTarget(
      pixels: position.pixels,
      channelWidth: channelWidth,
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
    );
    if (velocity.abs() < tolerance.velocity &&
        (position.pixels - nearest).abs() < tolerance.distance) {
      // Already at rest on a boundary: defer to the parent physics,
      // whose simulation is null in this state, so the position goes
      // idle. Returning another spring simulation here would loop
      // forever: BallisticScrollActivity re-enters goBallistic(0) when
      // its simulation completes, so a degenerate start == end spring
      // is recreated endlessly, the position never goes idle, and
      // pointer input to the grid stops being delivered (plan 23).
      return super.createBallisticSimulation(position, velocity);
    }
    if (velocity.abs() < tolerance.velocity) {
      // Slow or finished drag: settle to the nearest boundary.
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        nearest,
        velocity,
        tolerance: tolerance,
      );
    }
    // Fling: continue to the next boundary in the fling direction.
    final double target = velocity > 0
        ? (position.pixels / channelWidth).ceil() * channelWidth
        : (position.pixels / channelWidth).floor() * channelWidth;
    if (target == position.pixels) {
      return super.createBallisticSimulation(position, velocity);
    }
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      velocity,
      tolerance: tolerance,
    );
  }
}

/// Scroll behaviour for the programme guide: on top of the
/// default drag devices, a pressed mouse button also drags, so
/// desktop users can pull scrollable parts of this screen
/// around the way touch users swipe them (5ch request,
/// 2026-11-21). Applied only around the guide body of this
/// screen; the rest of the app keeps the standard desktop
/// behaviour. The grid itself is the exception: it overrides
/// this with [_EpgGridScrollBehavior] and takes its drags
/// through [_GuideGridScroll], so that one drag can move both
/// axes at once. Event tiles still take plain clicks: the
/// gesture arena only turns a press into a drag once it moves
/// past the slop, so a click that does not move lands on the
/// tile exactly as before.
class _EpgScrollBehavior extends MaterialScrollBehavior {
  const _EpgScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

/// Scroll behaviour for the guide grid subtree: no drag devices
/// at all. [_GuideGridScroll] drives both of the grid's scroll
/// positions from one pan recogniser; the scroll views' own
/// drag recognisers must stay out of the gesture arena
/// entirely, or they would lock each drag to a single axis
/// again.
class _EpgGridScrollBehavior extends MaterialScrollBehavior {
  const _EpgGridScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{};
}

/// The guide grid: the horizontal channel scroll view around
/// the vertical day grid, with drags driven by a single pan
/// recogniser instead of the two scroll views' own drag
/// recognisers.
///
/// A horizontal and a vertical drag recogniser in the same
/// gesture arena lock a drag to whichever axis crosses the
/// touch slop first, so a diagonal pull only ever scrolled one
/// way (reported from the Windows build, 2026-11-21: start
/// pulling vertically and only vertical moves, start
/// horizontally and only horizontal moves). Here the grid
/// subtree's [ScrollConfiguration] offers no drag devices (see
/// [_EpgGridScrollBehavior]), and one [PanGestureRecognizer]
/// forwards every update to both scroll positions through the
/// same hold/drag/end hand-off [Scrollable] itself uses — the
/// arrangement the framework's two-dimensional scrolling uses
/// for DiagonalDragBehavior.free. Each position keeps its own
/// physics, so a released fling still settles the channel axis
/// on a column boundary, the time ruler stays in step through
/// the existing controller link, and plain clicks still land
/// on the event tiles: the pan recogniser only claims a press
/// once it moves past the slop.
class _GuideGridScroll extends StatefulWidget {
  const _GuideGridScroll({
    required this.gridController,
    required this.bodyController,
    required this.channelWidth,
    required this.zoomScale,
    required this.onZoomUpdate,
    required this.child,
  });

  /// Horizontal (channel axis) scroll of the grid.
  final ScrollController gridController;

  /// Vertical (time axis) scroll of the day grid.
  final ScrollController bodyController;

  /// Resolved width of a single channel column.
  final double channelWidth;

  /// Current zoom scale factor applied to the EPG grid.
  final double zoomScale;

  /// Called as the user pinches (touch 2-finger or trackpad) with the new
  /// zoom scale and local focal coordinate relative to this viewport.
  final void Function(double newZoom, Offset localFocalPoint) onZoomUpdate;

  final Widget child;

  @override
  State<_GuideGridScroll> createState() => _GuideGridScrollState();
}

class _GuideGridScrollState extends State<_GuideGridScroll> {
  Drag? _horizontalDrag;
  Drag? _verticalDrag;
  bool _pinching = false;
  double _pinchStartZoom = 1.0;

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

  void _startDrags(Offset globalPosition, Offset localPosition) {
    final details = DragStartDetails(
      globalPosition: globalPosition,
      localPosition: localPosition,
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

  void _handleScaleStart(ScaleStartDetails details) {
    if (details.pointerCount >= 2) {
      _pinching = true;
      _pinchStartZoom = widget.zoomScale;
      _cancelDrags();
      return;
    }
    _pinching = false;
    _startDrags(details.focalPoint, details.localFocalPoint);
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2 || (_pinching && details.scale != 1.0)) {
      if (!_pinching) {
        _pinching = true;
        _pinchStartZoom = widget.zoomScale;
        _cancelDrags();
      }
      final nextZoom = (_pinchStartZoom * details.scale)
          .clamp(epgMinZoomScale, epgMaxZoomScale)
          .toDouble();
      widget.onZoomUpdate(nextZoom, details.localFocalPoint);
      return;
    }
    if (_pinching) return;
    if (_horizontalDrag == null && _verticalDrag == null) {
      _startDrags(details.focalPoint, details.localFocalPoint);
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
    if (_pinching) {
      _pinching = false;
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

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScaleEvent && event.scale != 1.0) {
          final nextZoom = (widget.zoomScale * event.scale)
              .clamp(epgMinZoomScale, epgMaxZoomScale)
              .toDouble();
          widget.onZoomUpdate(nextZoom, event.localPosition);
        }
      },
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
            physics: _ChannelSnapPhysics(channelWidth: widget.channelWidth),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Screen width at or above which the 地デジ/BS selector is placed inline inside
/// the AppBar alongside the Search and Refresh actions.
const double epgInlineBandBreakpoint = 600;

class EpgScreen extends ConsumerStatefulWidget {
  const EpgScreen({super.key});

  @override
  ConsumerState<EpgScreen> createState() => _EpgScreenState();
}

class _EpgScreenState extends ConsumerState<EpgScreen>
    with WidgetsBindingObserver {
  /// Selected day as a JST calendar date (stored as a UTC-midnight
  /// DateTime of the JST date fields, like format.dart's helpers).
  DateTime? _selectedDay;
  bool _scrolledToNow = false;
  int _selectedBand = terrestrialBroadcastingType;

  final _rulerController = ScrollController();
  final _bodyController = ScrollController();
  final _gridController = ScrollController();
  final FocusNode _topBarFocusNode = FocusNode(debugLabel: 'epgTopBar');
  final FocusNode _daySelectorFocusNode = FocusNode(
    debugLabel: 'epgDaySelector',
  );
  final FocusNode _gridFocusNode = FocusNode(debugLabel: 'epgGrid');
  final GlobalKey _gridViewportKey = GlobalKey();
  late final Map<int, bool Function()> _tabBackHandlers;
  bool _syncing = false;
  String? _pendingFocusTileKey;
  LiveWatchedChannelTarget? _pendingReturnTarget;
  double _lastChannelWidth = 180.0;
  double _zoomScale = 1.0;
  bool _showZoomBadge = false;
  Timer? _zoomBadgeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _link(_rulerController, _bodyController);
    _link(_bodyController, _rulerController);
    _tabBackHandlers = ref.read(tabBackHandlersProvider);
    _tabBackHandlers[AppTabs.epg] = _handleBackFromGrid;
  }

  void _handleZoomUpdate(double newZoom, Offset localFocalPoint) {
    final clamped = newZoom.clamp(epgMinZoomScale, epgMaxZoomScale).toDouble();
    final oldZoom = _zoomScale;
    if ((clamped - oldZoom).abs() < 0.002) return;
    final oldGridOffset =
        _gridController.hasClients ? _gridController.offset : 0.0;
    final oldBodyOffset =
        _bodyController.hasClients ? _bodyController.offset : 0.0;
    final focalX = localFocalPoint.dx;
    final focalY = math.max(0.0, localFocalPoint.dy - _headerHeight);
    _zoomBadgeTimer?.cancel();
    setState(() {
      _zoomScale = clamped;
      _showZoomBadge = true;
    });
    _zoomBadgeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _showZoomBadge = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_gridController.hasClients) {
        final pos = _gridController.position;
        final targetX = computeZoomAnchoredOffset(
          currentOffset: oldGridOffset,
          focalCoord: focalX,
          oldScale: oldZoom,
          newScale: clamped,
          maxScrollExtent: pos.maxScrollExtent,
        );
        if ((pos.pixels - targetX).abs() > 0.5) {
          _gridController.jumpTo(targetX);
        }
      }
      if (_bodyController.hasClients) {
        final pos = _bodyController.position;
        final targetY = computeZoomAnchoredOffset(
          currentOffset: oldBodyOffset,
          focalCoord: focalY,
          oldScale: oldZoom,
          newScale: clamped,
          maxScrollExtent: pos.maxScrollExtent,
        );
        if ((pos.pixels - targetY).abs() > 0.5) {
          _bodyController.jumpTo(targetY);
        }
      }
    });
  }

  void _resetZoom() {
    _zoomBadgeTimer?.cancel();
    if ((_zoomScale - 1.0).abs() < 0.002 && !_showZoomBadge) return;
    final oldZoom = _zoomScale;
    final oldGridOffset =
        _gridController.hasClients ? _gridController.offset : 0.0;
    final oldBodyOffset =
        _bodyController.hasClients ? _bodyController.offset : 0.0;
    setState(() {
      _zoomScale = 1.0;
      _showZoomBadge = false;
    });
    if ((oldZoom - 1.0).abs() >= 0.002) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_gridController.hasClients) {
          final pos = _gridController.position;
          final targetX = computeZoomAnchoredOffset(
            currentOffset: oldGridOffset,
            focalCoord: pos.viewportDimension / 2,
            oldScale: oldZoom,
            newScale: 1.0,
            maxScrollExtent: pos.maxScrollExtent,
          );
          _gridController.jumpTo(targetX);
        }
        if (_bodyController.hasClients) {
          final pos = _bodyController.position;
          final targetY = computeZoomAnchoredOffset(
            currentOffset: oldBodyOffset,
            focalCoord: pos.viewportDimension / 2,
            oldScale: oldZoom,
            newScale: 1.0,
            maxScrollExtent: pos.maxScrollExtent,
          );
          _bodyController.jumpTo(targetY);
        }
      });
    }
  }

  void _link(ScrollController from, ScrollController to) {
    from.addListener(() {
      if (_syncing || !to.hasClients) return;
      _syncing = true;
      if ((to.offset - from.offset).abs() > 0.5) to.jumpTo(from.offset);
      _syncing = false;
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
    _zoomBadgeTimer?.cancel();
    _resumeRefreshTimer?.cancel();
    _topBarFocusNode.dispose();
    _daySelectorFocusNode.dispose();
    _gridFocusNode.dispose();
    _rulerController.dispose();
    _bodyController.dispose();
    _gridController.dispose();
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
    _selectedDay = _jstDateOf(target.exitedAt);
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
        final lastDay = _jstDateOf(to.subtract(const Duration(seconds: 1)));
        final targetDay = _selectedDay ?? _jstDateOf(target.exitedAt);
        final day =
            !targetDay.isBefore(firstDay) && !targetDay.isAfter(lastDay)
            ? targetDay
            : firstDay;
        final dayStart = _jstDayStart(day);
        if (_gridController.hasClients) {
          final cw = _lastChannelWidth;
          final colOffset = match.serviceIndex * cw;
          final curOffset = _gridController.offset;
          final viewportW = _gridController.position.viewportDimension;
          if (colOffset < curOffset || colOffset + cw > curOffset + viewportW) {
            final centered = colOffset - math.max(0.0, (viewportW - cw) / 2);
            final snapped = resolveEpgSnapTarget(
              pixels: centered.clamp(
                _gridController.position.minScrollExtent,
                _gridController.position.maxScrollExtent,
              ),
              channelWidth: cw,
              minScrollExtent: _gridController.position.minScrollExtent,
              maxScrollExtent: _gridController.position.maxScrollExtent,
            );
            _gridController.jumpTo(
              snapped.clamp(
                _gridController.position.minScrollExtent,
                _gridController.position.maxScrollExtent,
              ),
            );
          }
        }
        if (_bodyController.hasClients) {
          final startMin = math.max(
            0,
            match.event.start.difference(dayStart).inMinutes,
          );
          final targetY = math.max(
            0.0,
            (startMin - 60) * _pxPerMinute * _zoomScale,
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

  void _focusTopBar({double? preferredDx}) {
    final targets = _sortedFocusableDescendants(_topBarFocusNode);
    if (targets.isEmpty) return;
    if (preferredDx == null) {
      targets.first.requestFocus();
      return;
    }
    _nearestHorizontally(targets, preferredDx).requestFocus();
  }

  bool _focusDaySelector({double? preferredDx}) {
    final targets = _sortedFocusableDescendants(_daySelectorFocusNode);
    if (targets.isEmpty) return false;
    final target = preferredDx == null
        ? targets.first
        : _nearestHorizontally(targets, preferredDx);
    target.requestFocus();
    final ctx = target.context;
    if (ctx != null) {
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 120),
          alignment: 0.5,
        ),
      );
    }
    return true;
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
    final visibleNodes = [
      for (final n in allNodes)
        if (() {
          final r = n.rect;
          if (r.width <= 0 || r.height <= 0) return false;
          if (vp != null) {
            return r.bottom > vp.top + 6.0 &&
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
    if (vp != null && chosen.rect.top < vp.top && chosen.context != null) {
      unawaited(
        Scrollable.ensureVisible(
          chosen.context!,
          duration: const Duration(milliseconds: 120),
          alignment: 0.05,
        ),
      );
    }
    return true;
  }

  KeyEventResult _handleTopBarKeyEvent(
    FocusNode node,
    KeyEvent event, {
    required bool inlineBand,
  }) {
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
      final dx = cur.rect.center.dx;
      if (!_focusDaySelector(preferredDx: dx)) {
        _focusVisibleGridTile(preferredDx: dx);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && inlineBand) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _handleBackFromGrid() {
    if (!_gridFocusNode.hasFocus) return false;
    _focusTopBar();
    return true;
  }

  /// The JST calendar date (as UTC fields) containing [instant].
  static DateTime _jstDateOf(DateTime instant) {
    final jst = instant.toUtc().add(const Duration(hours: 9));
    return DateTime.utc(jst.year, jst.month, jst.day);
  }

  /// The instant a JST calendar date starts.
  static DateTime _jstDayStart(DateTime jstDate) =>
      jstDate.subtract(const Duration(hours: 9));

  Widget _buildBandSelector({required bool showCs}) {
    return SegmentedButton<int>(
      segments: [
        const ButtonSegment<int>(
          value: terrestrialBroadcastingType,
          label: Text('地デジ'),
        ),
        const ButtonSegment<int>(
          value: bsBroadcastingType,
          label: Text('BS'),
        ),
        if (showCs)
          const ButtonSegment<int>(
            value: csBroadcastingType,
            label: Text('CS'),
          ),
      ],
      selected: {_selectedBand},
      onSelectionChanged: (selection) {
        final nextBand = selection.first;
        setState(() {
          _selectedBand = nextBand;
          _scrolledToNow = false;
        });
        _refreshBandOnSwitch(nextBand);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(tabIndexProvider, (prev, next) {
      if (prev != AppTabs.epg && next == AppTabs.epg) {
        _refreshOnReveal();
      }
    });
    final reg = ref.watch(selectedRegistrationProvider);
    final uiMode = ref.watch(uiControlModeProvider);
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final activeRegs = regs.length > 1
        ? regs
        : (reg != null ? [reg] : const <RegisteredNasne>[]);
    final showCs = _hasCsChannels(activeRegs);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inlineBand = constraints.maxWidth >= epgInlineBandBreakpoint;
        final showHint = constraints.maxWidth >= 760;
        final actionsRow = reg == null
            ? null
            : Focus(
                focusNode: inlineBand ? _topBarFocusNode : null,
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) =>
                    _handleTopBarKeyEvent(node, event, inlineBand: inlineBand),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (inlineBand) ...[
                      Center(child: _buildBandSelector(showCs: showCs)),
                      const SizedBox(width: 8),
                    ],
                    IconButton(
                      icon: const Icon(Icons.search),
                      tooltip: '番組検索',
                      onPressed: () {
                        final searchReg =
                            _resolveActiveEpgReg(activeRegs, reg) ?? reg;
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => EpgSearchScreen(reg: searchReg),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: '更新',
                      onPressed: () => unawaited(_refreshEpgBand(activeRegs)),
                    ),
                  ],
                ),
              );

        return Scaffold(
          appBar: AppBar(
            title: inlineBand && showHint && reg != null && uiMode.isTv
                ? Row(
                    children: [
                      const Text('番組表'),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          '戻る / メニューで上部へ',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ],
                  )
                : const Text('番組表'),
            actions: [?actionsRow],
          ),
          body: reg == null
              ? NoDeviceView(
                  onRegister: () => ref
                      .read(tabIndexProvider.notifier)
                      .select(AppTabs.settings),
                )
              : ScrollConfiguration(
                  behavior: const _EpgScrollBehavior(),
                  child: _buildBandGuide(
                    reg,
                    showBandRow: !inlineBand,
                    showCs: showCs,
                  ),
                ),
        );
      },
    );
  }

  Widget _buildBandGuide(
    RegisteredNasne reg, {
    required bool showBandRow,
    required bool showCs,
  }) {
    final band = _selectedBand;
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final activeRegs = regs.length > 1 ? regs : <RegisteredNasne>[reg];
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

    return Column(
      children: [
        if (showBandRow)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Focus(
              focusNode: _topBarFocusNode,
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (node, event) =>
                  _handleTopBarKeyEvent(node, event, inlineBand: false),
              child: _buildBandSelector(showCs: showCs),
            ),
          ),
        Expanded(
          child: guideAsync.when(
            skipLoadingOnReload: true,
            skipLoadingOnRefresh: guideAsync.hasValue,
            skipError: guideAsync.hasValue,
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(
              message: userMessageForError(e),
              onRetry: () {
                for (final r in activeRegs) {
                  _invalidateBandForReg(r, band);
                }
              },
            ),
            data: (guide) {
              final visibleGuide = guideWithSubchannelSetting(
                guide,
                ref.watch(showSubchannelsProvider),
              );
              final pendingTarget = _pendingReturnTarget;
              if (pendingTarget != null) {
                if (pendingTarget.bandType == null ||
                    pendingTarget.bandType == _selectedBand) {
                  _scheduleLiveReturnCursorSync(visibleGuide, pendingTarget);
                } else if (pendingTarget.bandType !=
                        terrestrialBroadcastingType &&
                    pendingTarget.bandType != bsBroadcastingType &&
                    pendingTarget.bandType != csBroadcastingType) {
                  _pendingReturnTarget = null;
                }
              }
              return _GuideView(
                reg: guideReg,
                guide: visibleGuide,
                ownedSchedules: ownedSchedules,
                isMultiNasne: isMultiNasne,
                recordingTitles: recordingTitles,
                reservedStyle: reservedStyle,
                hiddenGenres: ref.watch(hiddenEpgGenresProvider),
                onWatchEvent: (channel) =>
                    unawaited(_handleWatchFromGuide(guideReg, channel)),
                logos: logos,
                selectedDay: _selectedDay,
                onSelectDay: (day) => setState(() {
                  _selectedDay = day;
                  _scrolledToNow = false;
                }),
                rulerController: _rulerController,
                bodyController: _bodyController,
                gridController: _gridController,
                daySelectorFocusNode: _daySelectorFocusNode,
                gridFocusNode: _gridFocusNode,
                gridViewportKey: _gridViewportKey,
                onJumpToTopBar: ({double? preferredDx}) =>
                    _focusTopBar(preferredDx: preferredDx),
                onJumpToDaySelector: ({double? preferredDx}) =>
                    _focusDaySelector(preferredDx: preferredDx),
                onJumpToVisibleGrid: ({double? preferredDx}) =>
                    _focusVisibleGridTile(preferredDx: preferredDx),
                onEscapeLeftToRail: _focusLeftNavigationRail,
                scrolledToNow: _scrolledToNow,
                onScrolledToNow: () => _scrolledToNow = true,
                onChannelWidthChanged: (w) => _lastChannelWidth = w,
                zoomScale: _zoomScale,
                showZoomBadge: _showZoomBadge,
                onZoomUpdate: _handleZoomUpdate,
                onResetZoom: _resetZoom,
                pendingFocusTileKey: _pendingFocusTileKey,
                onRefresh: () => _refreshEpgBand(activeRegs),
                onPendingFocusClaimed: () {
                  if (mounted && _pendingFocusTileKey != null) {
                    setState(() => _pendingFocusTileKey = null);
                  }
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _GuideView extends StatelessWidget {
  const _GuideView({
    required this.reg,
    required this.guide,
    required this.ownedSchedules,
    required this.isMultiNasne,
    required this.recordingTitles,
    required this.reservedStyle,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.logos,
    required this.selectedDay,
    required this.onSelectDay,
    required this.rulerController,
    required this.bodyController,
    required this.gridController,
    required this.daySelectorFocusNode,
    required this.gridFocusNode,
    required this.gridViewportKey,
    required this.onJumpToTopBar,
    required this.onJumpToDaySelector,
    required this.onJumpToVisibleGrid,
    required this.onEscapeLeftToRail,
    required this.scrolledToNow,
    required this.onScrolledToNow,
    this.onChannelWidthChanged,
    this.zoomScale = 1.0,
    this.showZoomBadge = false,
    required this.onZoomUpdate,
    required this.onResetZoom,
    this.onRefresh,
    this.pendingFocusTileKey,
    this.onPendingFocusClaimed,
  });

  final RegisteredNasne reg;
  final EpgGuide guide;
  final List<OwnedRecordSchedule> ownedSchedules;
  final bool isMultiNasne;
  final List<RecordedTitle> recordingTitles;
  final EpgReservedStyle reservedStyle;

  /// Genres the viewer marked as not watched (plan 95):
  /// their tiles paint blank.
  final Set<int> hiddenGenres;

  /// Opens live viewing for a guide channel (plan 95);
  /// offered from the event detail while the event is on air.
  final void Function(Channel channel) onWatchEvent;
  final Map<int, List<int>> logos;
  final DateTime? selectedDay;
  final ValueChanged<DateTime> onSelectDay;
  final ScrollController rulerController;
  final ScrollController bodyController;
  final ScrollController gridController;
  final FocusNode daySelectorFocusNode;
  final FocusNode gridFocusNode;
  final GlobalKey gridViewportKey;
  final void Function({double? preferredDx}) onJumpToTopBar;
  final bool Function({double? preferredDx}) onJumpToDaySelector;
  final bool Function({double? preferredDx}) onJumpToVisibleGrid;
  final bool Function(double referenceY) onEscapeLeftToRail;
  final bool scrolledToNow;
  final VoidCallback onScrolledToNow;
  final ValueChanged<double>? onChannelWidthChanged;
  final double zoomScale;
  final bool showZoomBadge;
  final void Function(double newZoom, Offset localFocalPoint) onZoomUpdate;
  final VoidCallback onResetZoom;
  final Future<void> Function()? onRefresh;
  final String? pendingFocusTileKey;
  final VoidCallback? onPendingFocusClaimed;

  KeyEventResult _handleGridKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.contextMenu ||
            event.logicalKey == LogicalKeyboardKey.info ||
            event.logicalKey == LogicalKeyboardKey.escape)) {
      onJumpToTopBar();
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
      final hasAboveInColumn = gridFocusNode.traversalDescendants.any((n) {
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
        if (!onJumpToDaySelector(preferredDx: pRect.center.dx)) {
          onJumpToTopBar(preferredDx: pRect.center.dx);
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final scrolledLeft = gridController.hasClients && gridController.offset > 1.0;
      if (!scrolledLeft) {
        final hasLeftColumn = gridFocusNode.traversalDescendants.any((n) {
          if (n == primary ||
              !n.canRequestFocus ||
              n.skipTraversal ||
              n.context == null) {
            return false;
          }
          final r = n.rect;
          return r.width > 0 && r.height > 0 && r.center.dx < pRect.left - 1.0;
        });
        if (!hasLeftColumn && onEscapeLeftToRail(pRect.center.dy)) {
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final from = guide.from;
    final to = guide.to;
    if (from == null || to == null || guide.services.isEmpty) {
      return const Center(child: Text('番組データがありません。'));
    }
    final firstDay = _EpgScreenState._jstDateOf(from);
    final lastDay = _EpgScreenState._jstDateOf(
      to.subtract(const Duration(seconds: 1)),
    );
    final days = <DateTime>[
      for (
        var d = firstDay;
        !d.isAfter(lastDay) &&
            d.difference(firstDay).inDays < 366;
        d = d.add(const Duration(days: 1))
      )
        d,
    ];
    if (days.isEmpty) {
      return const Center(child: Text('番組データがありません。'));
    }
    final today = _EpgScreenState._jstDateOf(DateTime.now());
    final day = selectedDay != null && days.contains(selectedDay)
        ? selectedDay!
        : (days.contains(today) ? today : days.first);
    final dayStart = _EpgScreenState._jstDayStart(day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final schedules = [for (final o in ownedSchedules) o.schedule];
    final reservedSpans = buildEpgRulerReservedSpans(
      schedules: schedules,
      dayStart: dayStart,
      dayEnd: dayEnd,
      recordingTitles: recordingTitles,
    );

    // Initial position: one hour before "now" when today is shown.
    if (!scrolledToNow && day == today) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (bodyController.hasClients) {
          final now = DateTime.now();
          final minutes = now.difference(dayStart).inMinutes - 60;
          // Clamp to the scrollable range: late in the evening the
          // raw target exceeds the maximum extent, and an out-of-range
          // rest position leaves the grid in a corrected state that
          // does not accept drags cleanly (plan 23).
          final target = math.max(
            0,
            minutes * _pxPerMinute * zoomScale,
          ).toDouble();
          bodyController.jumpTo(
            math.min(target, bodyController.position.maxScrollExtent),
          );
        }
        onScrolledToNow();
      });
    }

    final rulerPxPerMinute = _pxPerMinute * zoomScale;
    final rulerFontSize = (11.0 * zoomScale.clamp(0.80, 1.35))
        .clamp(9.0, 15.0)
        .toDouble();
    final isZoomed = (zoomScale - 1.0).abs() >= 0.01;

    return Column(
      children: [
        _DaySelector(
          days: days,
          selected: day,
          onSelect: onSelectDay,
          focusNode: daySelectorFocusNode,
          onJumpUpToTopBar: (dx) => onJumpToTopBar(preferredDx: dx),
          onJumpDownToGrid: (dx) => onJumpToVisibleGrid(preferredDx: dx),
          onEscapeLeftToRail: onEscapeLeftToRail,
        ),
        const Divider(height: 1),
        Expanded(
          child: Stack(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _rulerWidth,
                    child: Column(
                      children: [
                        const SizedBox(height: _headerHeight),
                        Expanded(
                          child: _TimeRuler(
                            controller: rulerController,
                            reservedSpans: reservedSpans,
                            pxPerMinute: rulerPxPerMinute,
                            fontSize: rulerFontSize,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Focus(
                      focusNode: gridFocusNode,
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _handleGridKeyEvent,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final metrics = computeEpgZoomMetrics(
                            viewportWidth: constraints.maxWidth,
                            zoomScale: zoomScale,
                          );
                          final channelWidth = metrics.channelWidth;
                          onChannelWidthChanged?.call(channelWidth);
                          return _GuideGridScroll(
                            gridController: gridController,
                            bodyController: bodyController,
                            channelWidth: channelWidth,
                            zoomScale: zoomScale,
                            onZoomUpdate: onZoomUpdate,
                            child: SizedBox(
                              width: channelWidth * guide.services.length,
                              child: Column(
                                children: [
                                  _ChannelHeader(
                                    services: guide.services,
                                    logos: logos,
                                    channelWidth: channelWidth,
                                    metrics: metrics,
                                  ),
                                  Expanded(
                                    key: gridViewportKey,
                                    child: _DayGrid(
                                      reg: reg,
                                      services: guide.services,
                                      ownedSchedules: ownedSchedules,
                                      isMultiNasne: isMultiNasne,
                                      reservedStyle: reservedStyle,
                                      hiddenGenres: hiddenGenres,
                                      onWatchEvent: onWatchEvent,
                                      dayStart: dayStart,
                                      dayEnd: dayEnd,
                                      controller: bodyController,
                                      channelWidth: channelWidth,
                                      metrics: metrics,
                                      pendingFocusTileKey: pendingFocusTileKey,
                                      onRefresh: onRefresh,
                                      onPendingFocusClaimed:
                                          onPendingFocusClaimed,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
              if (showZoomBadge || isZoomed)
                Positioned(
                  top: _headerHeight + 8,
                  right: 12,
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      key: const ValueKey('epg_zoom_badge'),
                      borderRadius: BorderRadius.circular(16),
                      onTap: onResetZoom,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.zoom_in,
                              color: Colors.white,
                              size: 14,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isZoomed
                                  ? '${(zoomScale * 100).round()}% · リセット'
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
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DaySelector extends StatelessWidget {
  const _DaySelector({
    required this.days,
    required this.selected,
    required this.onSelect,
    required this.focusNode,
    required this.onJumpUpToTopBar,
    required this.onJumpDownToGrid,
    required this.onEscapeLeftToRail,
  });

  final List<DateTime> days;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;
  final FocusNode focusNode;
  final void Function(double preferredDx) onJumpUpToTopBar;
  final void Function(double preferredDx) onJumpDownToGrid;
  final bool Function(double referenceY) onEscapeLeftToRail;

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final targets = focusNode.traversalDescendants
        .where(
          (n) => n.canRequestFocus && !n.skipTraversal && n.context != null,
        )
        .toList()
      ..sort((a, b) => a.rect.center.dx.compareTo(b.rect.center.dx));
    if (targets.isEmpty) return KeyEventResult.ignored;
    final curIdx = targets.indexWhere((n) => n.hasPrimaryFocus || n.hasFocus);
    final cur = curIdx >= 0 ? targets[curIdx] : targets.first;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowUp) {
      onJumpUpToTopBar(cur.rect.center.dx);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      onJumpDownToGrid(cur.rect.center.dx);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (curIdx >= 0 && curIdx + 1 < targets.length) {
        final next = targets[curIdx + 1];
        next.requestFocus();
        if (next.context != null) {
          unawaited(
            Scrollable.ensureVisible(
              next.context!,
              duration: const Duration(milliseconds: 120),
              alignment: 0.5,
            ),
          );
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (curIdx > 0) {
        final prev = targets[curIdx - 1];
        prev.requestFocus();
        if (prev.context != null) {
          unawaited(
            Scrollable.ensureVisible(
              prev.context!,
              duration: const Duration(milliseconds: 120),
              alignment: 0.5,
            ),
          );
        }
      } else {
        onEscapeLeftToRail(cur.rect.center.dy);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final today = _EpgScreenState._jstDateOf(DateTime.now());
    return Focus(
      focusNode: focusNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleKeyEvent,
      child: SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          children: [
            for (final day in days)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(
                    day == today
                        ? '今日 ${day.month}/${day.day}'
                        : '${day.month}/${day.day} (${formatWeekdayJst(day.add(const Duration(hours: 9)))})',
                  ),
                  selected: day == selected,
                  onSelected: (_) => onSelect(day),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({
    required this.services,
    required this.logos,
    required this.channelWidth,
    required this.metrics,
  });

  final List<EpgServiceGuide> services;
  final Map<int, List<int>> logos;
  final double channelWidth;
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = metrics.compactHeader;
    final logoW = compact ? 28.0 : 38.0;
    final logoH = compact ? 16.0 : 22.0;
    return SizedBox(
      height: _headerHeight,
      child: Row(
        children: [
          for (final service in services)
            () {
              final rawLogo = logos[service.channel.serviceId];
              final logoBytes = rawLogo == null || rawLogo.isEmpty
                  ? null
                  : (rawLogo is Uint8List
                        ? rawLogo
                        : Uint8List.fromList(rawLogo));
              final numberLabel = formatChannelNumber3Digit(
                service.channel.channelNumber,
              );
              return SizedBox(
                width: channelWidth,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 3 : 6,
                    vertical: 3,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (logoBytes != null || numberLabel != null) ...[
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (logoBytes != null)
                                ChannelLogoPlate(
                                  bytes: logoBytes,
                                  width: logoW,
                                  height: logoH,
                                ),
                              if (logoBytes != null && numberLabel != null)
                                SizedBox(width: compact ? 3 : 6),
                              if (numberLabel != null)
                                ChannelNumberBadge(
                                  label: numberLabel,
                                  compact: true,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        service.channel.serviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: metrics.headerFontSize,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}

class _TimeRuler extends StatelessWidget {
  const _TimeRuler({
    required this.controller,
    this.reservedSpans = const [],
    this.pxPerMinute = _pxPerMinute,
    this.fontSize = 12.0,
  });

  final ScrollController controller;
  final List<({double startMin, double endMin})> reservedSpans;
  final double pxPerMinute;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final barColor = isDark ? Colors.redAccent : const Color(0xFFD32F2F);
    return SingleChildScrollView(
      controller: controller,
      physics: const NeverScrollableScrollPhysics(),
      child: SizedBox(
        height: 24 * 60 * pxPerMinute,
        child: Stack(
          children: [
            for (final span in reservedSpans)
              Positioned(
                top: span.startMin * pxPerMinute,
                right: 0,
                width: 4,
                height: math.max(
                  4.0,
                  (span.endMin - span.startMin) * pxPerMinute,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            for (var hour = 0; hour < 24; hour++)
              Positioned(
                top: hour * 60 * pxPerMinute + 2,
                left: 0,
                right: 5,
                child: Text(
                  '$hour',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: fontSize),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DayGrid extends StatelessWidget {
  const _DayGrid({
    required this.reg,
    required this.services,
    required this.ownedSchedules,
    required this.isMultiNasne,
    required this.reservedStyle,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.dayStart,
    required this.dayEnd,
    required this.controller,
    required this.channelWidth,
    required this.metrics,
    this.onRefresh,
    this.pendingFocusTileKey,
    this.onPendingFocusClaimed,
  });

  final RegisteredNasne reg;
  final List<EpgServiceGuide> services;
  final List<OwnedRecordSchedule> ownedSchedules;
  final bool isMultiNasne;
  final EpgReservedStyle reservedStyle;
  final Set<int> hiddenGenres;
  final void Function(Channel channel) onWatchEvent;
  final DateTime dayStart;
  final DateTime dayEnd;
  final ScrollController controller;
  final double channelWidth;
  final EpgZoomMetrics metrics;
  final Future<void> Function()? onRefresh;
  final String? pendingFocusTileKey;
  final VoidCallback? onPendingFocusClaimed;

  @override
  Widget build(BuildContext context) {
    final pxPerMinute = metrics.pxPerMinute;
    final dayHeight = 24 * 60 * pxPerMinute;
    final scrollChild = SingleChildScrollView(
      physics: onRefresh != null ? const AlwaysScrollableScrollPhysics() : null,
      controller: controller,
      child: SizedBox(
        height: dayHeight,
        child: Stack(
          children: [
            // Hour gridlines.
            for (var hour = 0; hour <= 24; hour++)
              Positioned(
                top: hour * 60 * pxPerMinute,
                left: 0,
                right: 0,
                child: const Divider(height: 1),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < services.length; i++)
                  SizedBox(
                    width: channelWidth,
                    height: dayHeight,
                    child: Stack(
                      children: [
                        for (final event in services[i].events.where(
                          (e) =>
                              e.end.isAfter(dayStart) &&
                              e.start.isBefore(dayEnd),
                        ))
                          () {
                            final tileKey =
                                '${services[i].channel.serviceId}-${event.eventId}-${event.start}';
                            return _EventTile(
                              key: ValueKey(tileKey),
                              event: event,
                              channel: services[i].channel,
                              channelName: services[i].channel.serviceName,
                              reg: reg,
                              dayStart: dayStart,
                              metrics: metrics,
                              suppressed: epgGenreSuppressed(
                                event.genreLevel1,
                                hiddenGenres,
                              ),
                              reservedStyle: reservedStyle,
                              matchedOwnedSchedule: findMatchingOwnedSchedule(
                                ownedSchedules,
                                services[i].channel,
                                event,
                              ),
                              showNasneOwnerName: isMultiNasne,
                              onWatch: () => onWatchEvent(services[i].channel),
                              isPendingFocusTarget:
                                  pendingFocusTileKey == tileKey,
                              onPendingFocusClaimed: onPendingFocusClaimed,
                            );
                          }(),
                      ],
                    ),
                  ),
              ],
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: EpgNowIndicatorLine(
                  dayStart: dayStart,
                  dayEnd: dayEnd,
                  dayHeight: dayHeight,
                  pxPerMinute: pxPerMinute,
                ),
              ),
            ),
          ],
        ),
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

class _EventTile extends StatefulWidget {
  const _EventTile({
    super.key,
    required this.event,
    required this.channel,
    required this.channelName,
    required this.reg,
    required this.dayStart,
    required this.metrics,
    required this.suppressed,
    required this.reservedStyle,
    this.matchedOwnedSchedule,
    this.showNasneOwnerName = false,
    required this.onWatch,
    this.isPendingFocusTarget = false,
    this.onPendingFocusClaimed,
  });

  final EpgEvent event;
  final Channel channel;
  final String channelName;
  final RegisteredNasne reg;
  final DateTime dayStart;
  final EpgZoomMetrics metrics;

  /// The event's genre is one the viewer marked as not
  /// watched (plan 95): the tile paints as a blank of plain
  /// surface colour — no tint, no text — so it does not draw
  /// the eye. The slot and the tap (the detail dialog) stay.
  final bool suppressed;
  final EpgReservedStyle reservedStyle;

  /// Existing scheduled recording matching this broadcast event, if any.
  final OwnedRecordSchedule? matchedOwnedSchedule;
  final bool showNasneOwnerName;

  /// Opens live viewing for this tile's channel (plan 95);
  /// the detail dialog offers it only while the event is on
  /// air.
  final VoidCallback onWatch;
  final bool isPendingFocusTarget;
  final VoidCallback? onPendingFocusClaimed;

  @override
  State<_EventTile> createState() => _EventTileState();
}

class _EventTileState extends State<_EventTile> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'epgTile');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    if (widget.isPendingFocusTarget) {
      _claimPendingFocus();
    }
  }

  @override
  void didUpdateWidget(covariant _EventTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPendingFocusTarget && !oldWidget.isPendingFocusTarget) {
      _claimPendingFocus();
    }
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final event = widget.event;
    final matchedOwned = widget.matchedOwnedSchedule;
    final isReserved = matchedOwned != null;
    final startMin = math.max(
      0,
      event.start.difference(widget.dayStart).inMinutes,
    );
    final endMin = math.min(
      24 * 60,
      event.end.difference(widget.dayStart).inMinutes,
    );
    final m = widget.metrics;
    final top = startMin * m.pxPerMinute;
    final height = math.max(10.0, (endMin - startMin) * m.pxPerMinute - 1);
    final title = event.title;
    final parsedTitle = title != null ? parseBroadcastTitleBadges(title) : null;
    final timeText = formatTimeJst(event.start);
    final focusBorderColor = isDark ? Colors.amberAccent : Colors.black;
    final reservedBorderColor = isDark
        ? Colors.redAccent
        : const Color(0xFFD32F2F);
    final useReservedFill =
        isReserved && widget.reservedStyle == EpgReservedStyle.fill;
    final useReservedBorder =
        isReserved && widget.reservedStyle == EpgReservedStyle.border;
    final reservedDotColor = useReservedFill
        ? Colors.white
        : reservedBorderColor;
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: m.timeFontSize,
      color: useReservedFill ? Colors.white : theme.colorScheme.primary,
      fontWeight: FontWeight.bold,
    );
    final titleStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: m.titleFontSize,
      color: useReservedFill ? Colors.white : null,
    );
    final maxTitleLines =
        ((height - 4 - m.timeRowHeightPx) / m.titleLineHeightPx).floor();
    final compactFontSize = math.max(8.5, m.titleFontSize * 0.85);
    final hideContent = widget.suppressed && !useReservedFill;
    final Widget content = hideContent
        ? const SizedBox.expand()
        : maxTitleLines >= 1
        ? Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.compactHeader ? 3 : 4,
              vertical: 2,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (isReserved) ...[
                      Icon(
                        Icons.fiber_manual_record,
                        size: 10 * m.badgeScale,
                        color: reservedDotColor,
                      ),
                      const SizedBox(width: 2),
                    ],
                    Text(
                      timeText,
                      style: timeStyle,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                    ),
                    if (parsedTitle != null &&
                        parsedTitle.attributeBadges.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      Expanded(
                        child: SizedBox(
                          height: 14 * m.badgeScale,
                          child: ClipRect(
                            child: Wrap(
                              spacing: 2,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final tag in parsedTitle.attributeBadges)
                                  EpgAttributeMiniBadge(
                                    label: tag,
                                    inverted: useReservedFill,
                                    isDark: isDark,
                                    badgeScale: m.badgeScale,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ] else
                      const Spacer(),
                  ],
                ),
                if (parsedTitle != null)
                  Expanded(
                    child: EpgFormattedTitleText(
                      parsed: parsedTitle,
                      style: titleStyle,
                      maxLines: maxTitleLines.clamp(1, 5),
                      inverted: useReservedFill,
                      badgeScale: m.badgeScale,
                    ),
                  ),
              ],
            ),
          )
        : Padding(
            // Compact form for tiles too short for two lines:
            // time and title share one small line.
            padding: EdgeInsets.symmetric(horizontal: m.compactHeader ? 3 : 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (isReserved) ...[
                  Icon(
                    Icons.fiber_manual_record,
                    size: 9 * m.badgeScale,
                    color: reservedDotColor,
                  ),
                  const SizedBox(width: 2),
                ],
                Text(
                  timeText,
                  style: timeStyle?.copyWith(
                    fontSize: compactFontSize,
                    height: 1.1,
                  ),
                ),
                if (parsedTitle != null) ...[
                  const SizedBox(width: 4),
                  Expanded(
                    child: EpgFormattedTitleText(
                      parsed: parsedTitle,
                      style: titleStyle?.copyWith(
                        fontSize: compactFontSize,
                        height: 1.1,
                      ),
                      maxLines: 1,
                      inverted: useReservedFill,
                      compact: true,
                      badgeScale: m.badgeScale,
                    ),
                  ),
                ],
              ],
            ),
          );
    return Positioned(
      top: top,
      left: 1,
      right: 1,
      height: height.toDouble(),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: _focused
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: focusBorderColor, width: 3),
              )
            : useReservedBorder
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: reservedBorderColor, width: 2.5),
              )
            : const BoxDecoration(),
        child: Material(
          // Tiles are tinted by the event's genre (plan 86,
          // plan 85 item 10); events without a known genre
          // keep the neutral colour they have always had.
          // A suppressed genre (plan 95) paints the plain
          // surface instead, with no text below (unless solid-filled for a
          // scheduled recording).
          color: useReservedFill
              ? epgReservedFillColor
              : widget.suppressed
              ? theme.colorScheme.surface
              : epgGenreTileColor(
                  genreLevel1: event.genreLevel1,
                  surface: theme.colorScheme.surface,
                  fallback: theme.colorScheme.surfaceContainerHighest,
                ),
          borderRadius: BorderRadius.circular(3),
          // Tiles too short for their text must not paint outside
          // their box: spilled glyphs used to bleed into the tile
          // below and get half-covered there (plan 22).
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            focusNode: _focusNode,
            borderRadius: BorderRadius.circular(3),
            focusColor: Colors.transparent,
            onFocusChange: (focused) {
              if (_focused != focused) setState(() => _focused = focused);
            },
            onTap: () => showEpgEventDetail(
              context,
              reg: widget.reg,
              channel: widget.channel,
              channelName: widget.channelName,
              event: event,
              existingSchedule: matchedOwned?.schedule,
              existingScheduleReg: matchedOwned?.reg,
              reservedNasneName:
                  widget.showNasneOwnerName && matchedOwned != null
                  ? nasneDisplayLabel(matchedOwned.reg)
                  : null,
              onWatch: widget.onWatch,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                content,
                if (_focused && useReservedBorder)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(1),
                            border: Border.all(
                              color: reservedBorderColor,
                              width: 2,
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

/// Shows the programme detail dialog for a guide [event],
/// with the reservation action wired to the prefilled form
/// when the event has not ended yet. Shared by the guide
/// grid's tiles and the programme search results (plan 86),
/// so both paths offer exactly the same detail and the same
/// way into a reservation.
///
/// Reserve from the guide (plan 28): opens the create form
/// prefilled with this event, through the same XSRS create
/// path as a manual reservation. Events that have already
/// ended cannot be reserved.
///
/// Watch from the guide (plan 95): while the event is on air,
/// [onWatch] — wired by the caller to the channel's live
/// viewing — is offered next to the reservation. Before the
/// start and after the end there is nothing of this event to
/// watch (the live stream carries whatever is on air then),
/// so the action is not shown at all.
/// Parses the 4th comma-separated element (EIT `event_id`) from an XSRS
/// `desiredMatchingID` string (e.g. `,,0x7880,0x12ab`). Returns `null` when
/// absent, malformed, or `<= 0` (manual time-based reservations use `0`).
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

/// Finds an active reservation matching [event] on [channel], matching on EIT
/// `eventId` first and falling back to an exact start/end time match for
/// manual reservations (`eventId == 0`).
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
    if (eid != null &&
        eid == event.eventId &&
        s.start.difference(event.start).abs() <= const Duration(hours: 6)) {
      return s;
    }
  }
  for (final s in schedules) {
    if (s.channel.broadcastingType != channel.broadcastingType ||
        s.channel.serviceId != channel.serviceId) {
      continue;
    }
    if (parseScheduleEventId(s.desiredMatchingId) != null) continue;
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
/// tile key matching [targetChannel] at [now] inside [guide]. When a
/// subchannel is hidden from [guide], falls back to the main channel sharing
/// `(networkId, transportStreamId)`.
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

void showEpgEventDetail(
  BuildContext context, {
  required RegisteredNasne reg,
  required Channel channel,
  required String channelName,
  required EpgEvent event,
  RecordSchedule? existingSchedule,
  RegisteredNasne? existingScheduleReg,
  String? reservedNasneName,
  VoidCallback? onWatch,
}) {
  final now = DateTime.now();
  final watchable =
      onWatch != null && !event.start.isAfter(now) && event.end.isAfter(now);
  final recordingNow =
      existingSchedule != null &&
      event.end.isAfter(now) &&
      isScheduleCurrentlyRecording(existingSchedule, now: now);
  final ownerReg = existingScheduleReg ?? reg;
  var actionInFlight = false;
  showDialog<void>(
    context: context,
    builder: (dialogContext) => EpgEventDetailDialog(
      event: event,
      channelName: channelName,
      reservedNasneName: reservedNasneName,
      isRecordingNow: recordingNow,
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
                final scopeContext =
                    context.mounted ? context : dialogContext;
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
                final scopeContext =
                    context.mounted ? context : dialogContext;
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
    ),
  );
}

class EpgEventDetailDialog extends StatefulWidget {
  const EpgEventDetailDialog({
    super.key,
    required this.event,
    required this.channelName,
    this.reservedNasneName,
    this.isRecordingNow = false,
    this.onReserve,
    this.onDeleteReservation,
    this.onEditSchedule,
    this.onStopRecording,
    this.onWatch,
  });

  final EpgEvent event;
  final String channelName;
  final String? reservedNasneName;

  /// Whether a matching reservation is currently recording this event.
  final bool isRecordingNow;

  /// Opens the prefilled reservation form (plan 28); null when
  /// the event has already ended or is already scheduled.
  final VoidCallback? onReserve;

  /// Deletes the reservation directly from the EPG detail dialog.
  final VoidCallback? onDeleteReservation;

  /// Opens [ScheduleDetailPage] for an already-reserved programme.
  final VoidCallback? onEditSchedule;

  /// Stops an actively recording schedule from the detail dialog.
  final VoidCallback? onStopRecording;

  /// Opens the channel's live viewing (plan 95); null unless
  /// the event is on air now.
  final VoidCallback? onWatch;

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
    final isDark = theme.brightness == Brightness.dark;
    final genreLabel = epgGenreLabel(event.genreLevel1);
    final reservedColor = isDark
        ? Colors.redAccent
        : const Color(0xFFD32F2F);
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
    return AlertDialog(
      title: BroadcastTitleHeading(
        rawTitle: event.title ?? '番組情報なし',
        style: theme.textTheme.headlineSmall,
        darkSurface: isDark,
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
                Text(widget.channelName, style: theme.textTheme.bodySmall),
                if (genreLabel != null)
                  Text('ジャンル: $genreLabel', style: theme.textTheme.bodySmall),
                Text(
                  '${formatDateTimeWithWeekdayJst(event.start)} 〜 '
                  '${formatTimeJst(event.end)}'
                  '（${event.duration.inMinutes}分）',
                  style: theme.textTheme.bodyMedium,
                ),
                if (widget.onEditSchedule != null || widget.isRecordingNow) ...[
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
                if (event.shortText != null && event.shortText!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(event.shortText!),
                ],
                if (event.description != null &&
                    event.description!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('番組内容', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(event.description!),
                ],
                if (event.cast != null && event.cast!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('出演者', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(event.cast!),
                ],
                for (final item in event.extendedItems) ...[
                  const SizedBox(height: 12),
                  Text(item.label, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(item.value),
                ],
                if (event.extendedText != null &&
                    event.extendedText!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(event.extendedText!),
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
}
