/// Programme guide screen (plan 21): seamless multi-day channel x time grid
/// in the official torne layout style — uniform glossy-black channel tabs,
/// left & right 3-hour rainbow hour rulers with cross-band recording red fill,
/// sharp square minute badges, 5-column symmetric top chrome keeping the date
/// dead-center, free inertial scrolling, tap reservation card, long-press right
/// action drawer, and shared `TorneDoubleRimDialog` programme detail modal.
library;

import 'dart:async';
import 'dart:math' as math;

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
            color: const Color(0xFFEF4444),
          ),
        ),
      ],
    );
  }
}

const double _defaultChannelWidth = 172;
const double _minFitChannelWidth = 156;
const double _maxFitChannelWidth = 210;
const double _rulerWidth = 18;
const double _headerHeight = 30;

/// Legacy exported colour kept for existing test references; reserved fill
/// styling now paints the warm torne orange gradient defined in [TornePalette].
const Color epgReservedFillColor = Color(0xFFF58A08);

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
/// inside a viewport of [viewportWidth].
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
}

/// Unified 2D diagonal drag + 2-finger/trackpad pinch zoom container using
/// smooth free inertial horizontal scrolling (no column-snap braking).
class _GuideGridScroll extends StatefulWidget {
  const _GuideGridScroll({
    required this.gridController,
    required this.bodyController,
    required this.zoomScale,
    required this.onZoomUpdate,
    required this.child,
  });

  final ScrollController gridController;
  final ScrollController bodyController;
  final double zoomScale;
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
            physics: const ClampingScrollPhysics(),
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
    with WidgetsBindingObserver {
  DateTime? _visibleDay;
  final ValueNotifier<DateTime?> _visibleDayNotifier = ValueNotifier<DateTime?>(
    null,
  );
  bool _scrolledToNow = false;
  int _selectedBand = terrestrialBroadcastingType;

  final _leftRulerController = ScrollController();
  final _rightRulerController = ScrollController();
  final _bodyController = ScrollController();
  final _gridController = ScrollController();
  final FocusNode _topBarFocusNode = FocusNode(debugLabel: 'epgTopBar');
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
  int _headerDropEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _linkBodyToRulers();
    _tabBackHandlers = ref.read(tabBackHandlersProvider);
    _tabBackHandlers[AppTabs.epg] = _handleBackFromGrid;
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

  bool _handleBackFromGrid() {
    if (!_gridFocusNode.hasFocus) return false;
    _focusTopBar();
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
    final pxPerMin = _pxPerMinute * _zoomScale;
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
    final pxPerMin = _pxPerMinute * _zoomScale;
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

    return Column(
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
                _scheduleLiveReturnCursorSync(resolved, _pendingReturnTarget!);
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
                onScrolledToNow: () => _scrolledToNow = true,
                onVisibleDayChanged: (day) {
                  if (_visibleDayNotifier.value != day && mounted) {
                    _visibleDayNotifier.value = day;
                  }
                },
                onChannelWidthChanged: (w) => _lastChannelWidth = w,
                zoomScale: _zoomScale,
                showZoomBadge: _showZoomBadge,
                onZoomUpdate: _handleZoomUpdate,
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
    String formatTopDate(DateTime day) => day == today
        ? '今日 ${day.day}日(${_weekdayCharForJstDate(day)})'
        : '${day.day.toString().padLeft(2, '0')}日(${_weekdayCharForJstDate(day)})';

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
        height: topInset + 38,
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
            // Col 1 (44px): Refresh (balances Search on far right)
            SizedBox(
              width: 44,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(Icons.refresh, color: p.textSecondary),
                tooltip: '更新',
                onPressed: () => unawaited(_refreshEpgBand(activeRegs)),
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
                              final picked = await showTorneGoldDropdown<DateTime>(
                                context: context,
                                anchorContext: btnCtx,
                                items: [
                                  for (final d in days)
                                    TorneDropdownItem(
                                      value: d,
                                      label: d == today
                                          ? '今日 ${d.month}/${d.day}(${_weekdayCharForJstDate(d)})'
                                          : '${d.month}/${d.day}(${_weekdayCharForJstDate(d)})',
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
            // Col 5 (44px): Search icon
            SizedBox(
              width: 44,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(Icons.search, color: p.textSecondary),
                tooltip: '番組検索',
                onPressed: () {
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
    this.zoomScale = 1.0,
    this.showZoomBadge = false,
    required this.onZoomUpdate,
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
  final double zoomScale;
  final bool showZoomBadge;
  final void Function(double newZoom, Offset localFocalPoint) onZoomUpdate;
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
    final pxPerMin = _pxPerMinute * widget.zoomScale;
    final offset = widget.bodyController.offset;
    final chunkMinutes = widget.guide.services.length > 10 ? 90.0 : 180.0;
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
    if (svcCount <= 10 || !widget.gridController.hasClients || _lastChW <= 0) {
      return;
    }
    final hOffset = widget.gridController.offset;
    final firstVisible = math.max(0, (hOffset / _lastChW).floor());
    final visibleCols = math.max(1, (_lastVpW / _lastChW).ceil());
    final nextStart = math.max(0, firstVisible - 2);
    final nextEnd = math.min(svcCount, firstVisible + visibleCols + 2);
    if ((nextStart != _renderedStartCol || nextEnd != _renderedEndCol) &&
        mounted) {
      setState(() {
        _renderedStartCol = nextStart;
        _renderedEndCol = nextEnd;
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

    final today = _EpgScreenState._jstDateOf(DateTime.now());
    if (!widget.scrolledToNow && days.contains(today)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.bodyController.hasClients) {
          final now = DateTime.now();
          final minutes = now.difference(guideStart).inMinutes - 60;
          final target = math.max(
            0.0,
            minutes * _pxPerMinute * widget.zoomScale,
          );
          widget.bodyController.jumpTo(
            math.min(target, widget.bodyController.position.maxScrollExtent),
          );
        }
        widget.onScrolledToNow();
      });
    }

    final rulerPxPerMinute = _pxPerMinute * widget.zoomScale;
    final rulerFontSize = (10.0 * widget.zoomScale.clamp(0.80, 1.35))
        .clamp(8.0, 13.0)
        .toDouble();
    final isZoomed = (widget.zoomScale - 1.0).abs() >= 0.01;
    final totalHours = days.length * 24;
    final svcCount = widget.guide.services.length;
    final useTightCulling = svcCount > 10;

    // Frame-1 prediction avoids double mount/teardown when initial jump-to-now fires.
    final double curOffset;
    if (widget.bodyController.hasClients) {
      curOffset = widget.bodyController.offset;
    } else if (!widget.scrolledToNow && days.contains(today)) {
      final initMin = math.max(
        0.0,
        (DateTime.now().difference(guideStart).inMinutes - 60).toDouble(),
      );
      curOffset = initMin * rulerPxPerMinute;
    } else {
      curOffset = 0.0;
    }
    final curMin = curOffset / rulerPxPerMinute;
    final visibleMins = useTightCulling
        ? (_lastVpH > 0
              ? ((_lastVpH / rulerPxPerMinute).ceil())
              : 360)
        : 1440;
    final backMin = useTightCulling ? 240 : 720;
    final aheadMin = useTightCulling ? (visibleMins + 300) : 1440;
    final windowStart = guideStart.add(
      Duration(minutes: math.max(0, (curMin - backMin).floor())),
    );
    final windowEnd = guideStart.add(
      Duration(minutes: math.min(totalHours * 60, (curMin + aheadMin).ceil())),
    );

    return Stack(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left 18px 3-hour rainbow column + solid red reserved spans
            SizedBox(
              width: _rulerWidth,
              child: Column(
                children: [
                  const SizedBox(height: _headerHeight),
                  Expanded(
                    child: RepaintBoundary(
                      child: _TorneRainbowHourRuler(
                        controller: widget.leftRulerController,
                        totalHours: totalHours,
                        reservedSpans: reservedSpans,
                        pxPerMinute: rulerPxPerMinute,
                        fontSize: rulerFontSize,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Center 2D Grid
            Expanded(
              child: Focus(
                focusNode: widget.gridFocusNode,
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _handleGridKeyEvent,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final vpW = constraints.maxWidth;
                    final vpH = constraints.maxHeight;
                    final metrics = computeEpgZoomMetrics(
                      viewportWidth: vpW,
                      zoomScale: widget.zoomScale,
                    );
                    final channelWidth = metrics.channelWidth;
                    _lastVpW = vpW;
                    _lastVpH = vpH;
                    _lastChW = channelWidth;
                    widget.onChannelWidthChanged?.call(channelWidth);

                    final int startCol;
                    final int endCol;
                    if (!useTightCulling || channelWidth <= 0) {
                      startCol = 0;
                      endCol = svcCount;
                    } else {
                      final hOffset = widget.gridController.hasClients
                          ? widget.gridController.offset
                          : 0.0;
                      final firstVisible =
                          math.max(0, (hOffset / channelWidth).floor());
                      final visibleCols =
                          math.max(1, (vpW / channelWidth).ceil());
                      startCol = math.max(0, firstVisible - 2);
                      endCol = math.min(svcCount, firstVisible + visibleCols + 2);
                    }
                    _renderedStartCol = startCol;
                    _renderedEndCol = endCol;

                    return _GuideGridScroll(
                      gridController: widget.gridController,
                      bodyController: widget.bodyController,
                      zoomScale: widget.zoomScale,
                      onZoomUpdate: widget.onZoomUpdate,
                      child: SizedBox(
                        width: channelWidth * svcCount,
                        child: Column(
                          children: [
                            RepaintBoundary(
                              child: _ChannelHeader(
                                services: widget.guide.services,
                                startCol: startCol,
                                endCol: endCol,
                                logos: _normalizedLogos,
                                channelWidth: channelWidth,
                                metrics: metrics,
                              ),
                            ),
                            Expanded(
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
                                  channelWidth: channelWidth,
                                  metrics: metrics,
                                  pendingFocusTileKey: widget.pendingFocusTileKey,
                                  onRefresh: widget.onRefresh,
                                  onPendingFocusClaimed:
                                      widget.onPendingFocusClaimed,
                                ),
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

            // Right 18px 3-hour rainbow column + solid red reserved spans
            SizedBox(
              width: _rulerWidth,
              child: Column(
                children: [
                  const SizedBox(height: _headerHeight),
                  Expanded(
                    child: RepaintBoundary(
                      child: _TorneRainbowHourRuler(
                        controller: widget.rightRulerController,
                        totalHours: totalHours,
                        reservedSpans: reservedSpans,
                        pxPerMinute: rulerPxPerMinute,
                        fontSize: rulerFontSize,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),

        if (widget.showZoomBadge || isZoomed)
          Positioned(
            top: _headerHeight + 8,
            right: _rulerWidth + 10,
            child: Material(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                key: const ValueKey('epg_zoom_badge'),
                borderRadius: BorderRadius.circular(16),
                onTap: widget.onResetZoom,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.zoom_in, color: Colors.white, size: 14),
                      const SizedBox(width: 4),
                      Text(
                        isZoomed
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
          ),
      ],
    );
  }
}

/// Uniform-width glossy black hanging channel header tabs (virtualized).
class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({
    required this.services,
    required this.startCol,
    required this.endCol,
    required this.logos,
    required this.channelWidth,
    required this.metrics,
  });

  final List<EpgServiceGuide> services;
  final int startCol;
  final int endCol;
  final Map<int, Uint8List> logos;
  final double channelWidth;
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final tabW = (channelWidth - 8).clamp(48.0, 128.0);
    final showMeta = channelWidth >= 100;
    final logoW = metrics.compactHeader ? 22.0 : 25.0;
    final logoH = metrics.compactHeader ? 13.0 : 14.0;
    final leftPad = startCol * channelWidth;
    final rightPad = math.max(0, services.length - endCol) * channelWidth;

    return SizedBox(
      height: _headerHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leftPad > 0) SizedBox(width: leftPad),
          for (var i = startCol; i < endCol; i++)
            () {
              final service = services[i];
              final logoBytes = logos[service.channel.serviceId];
              final numberLabel = formatChannelNumber3Digit(
                service.channel.channelNumber,
              );
              return SizedBox(
                width: channelWidth,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: TorneDarkTab(
                    width: tabW,
                    height: 25,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (logoBytes != null) ...[
                          ChannelLogoPlate(
                            bytes: logoBytes,
                            width: logoW,
                            height: logoH,
                            darkSurface: true,
                          ),
                          if (showMeta) const SizedBox(width: 4),
                        ],
                        if (showMeta && numberLabel != null) ...[
                          Text(
                            numberLabel,
                            style: appChannelNumberTextStyle(
                              const TextStyle(
                                fontSize: 9.5,
                                color: Colors.white,
                                height: 1.0,
                              ),
                            ),
                          ),
                          const SizedBox(width: 3),
                        ],
                        if (showMeta)
                          Flexible(
                            child: Text(
                              service.channel.serviceName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appChannelNameTextStyle(
                                TextStyle(
                                  fontSize: metrics.headerFontSize,
                                  color: Colors.white,
                                  height: 1.05,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }(),
          if (rightPad > 0) SizedBox(width: rightPad),
        ],
      ),
    );
  }
}

/// 18px 3-hour rainbow hour ruler rendered via clipped [CustomPainter]s on both
/// left and right edges, painting merged reservation spans solid recording-red.
class _TorneRainbowHourRuler extends StatelessWidget {
  const _TorneRainbowHourRuler({
    required this.controller,
    required this.totalHours,
    required this.reservedSpans,
    required this.pxPerMinute,
    required this.fontSize,
  });

  final ScrollController controller;
  final int totalHours;
  final List<({double startMin, double endMin})> reservedSpans;
  final double pxPerMinute;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final bandH = 60.0 * pxPerMinute;
    final totalH = totalHours * bandH;
    return SingleChildScrollView(
      controller: controller,
      physics: const NeverScrollableScrollPhysics(),
      child: SizedBox(
        height: totalH,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _RainbowRulerBgPainter(
                  totalHours: totalHours,
                  bandH: bandH,
                ),
              ),
            ),

            // Merged cross-band recording/reservation spans painted solid red
            for (final span in reservedSpans)
              Positioned(
                top: span.startMin * pxPerMinute,
                left: 0,
                right: 0,
                height: math.max(
                  4.0,
                  (span.endMin - span.startMin) * pxPerMinute,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: p.epgRecBarColor),
                ),
              ),

            // Crisp white hour digits drawn above color + red bands (clipped)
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
    );
  }
}

class _RainbowRulerBgPainter extends CustomPainter {
  const _RainbowRulerBgPainter({
    required this.totalHours,
    required this.bandH,
  });

  final int totalHours;
  final double bandH;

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
      blockPaint.color = torneEpgHourColor(h % 24);
      canvas.drawRect(
        Rect.fromLTWH(0, top, size.width, bandH + 0.5),
        blockPaint,
      );
      canvas.drawLine(
        Offset(0, top),
        Offset(size.width, top),
        (h > 0 && h % 24 == 0) ? midnightPaint : linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RainbowRulerBgPainter old) =>
      old.totalHours != totalHours || old.bandH != bandH;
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
      tp.paint(canvas, Offset(0, h * bandH + 2));
    }
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _RainbowRulerLabelsPainter old) =>
      old.totalHours != totalHours ||
      old.bandH != bandH ||
      old.labelStyle != labelStyle;
}

class _EpgGridLinesPainter extends CustomPainter {
  const _EpgGridLinesPainter({
    required this.totalHours,
    required this.bandH,
    required this.lineColor,
    required this.midnightColor,
  });

  final int totalHours;
  final double bandH;
  final Color lineColor;
  final Color midnightColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (bandH <= 0 || totalHours <= 0) return;
    final clip = canvas.getLocalClipBounds();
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
  bool shouldRepaint(covariant _EpgGridLinesPainter old) =>
      old.totalHours != totalHours ||
      old.bandH != bandH ||
      old.lineColor != lineColor ||
      old.midnightColor != midnightColor;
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
    if (eid != null &&
        eid == event.eventId &&
        s.start.difference(event.start).abs() <= const Duration(hours: 6)) {
      return o;
    }
  }
  for (final o in list) {
    final s = o.schedule;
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
      return o;
    }
  }
  return null;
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
    required this.channelWidth,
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
  final double channelWidth;
  final EpgZoomMetrics metrics;
  final Future<void> Function()? onRefresh;
  final String? pendingFocusTileKey;
  final VoidCallback? onPendingFocusClaimed;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final pxPerMinute = metrics.pxPerMinute;
    final totalHours = days.length * 24;
    final totalHeight = totalHours * 60.0 * pxPerMinute;
    final now = DateTime.now();
    final leftPad = startCol * channelWidth;
    final rightPad = math.max(0, services.length - endCol) * channelWidth;

    final scrollChild = SingleChildScrollView(
      physics: onRefresh != null ? const AlwaysScrollableScrollPhysics() : null,
      controller: controller,
      child: SizedBox(
        height: totalHeight,
        child: Stack(
          children: [
            // Horizontal hour gridlines & 0:00 midnight day dividers (clipped)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _EpgGridLinesPainter(
                    totalHours: totalHours,
                    bandH: 60.0 * pxPerMinute,
                    lineColor: p.epgCellBorder,
                    midnightColor: p.epgDividerGold,
                  ),
                ),
              ),
            ),

            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (leftPad > 0) SizedBox(width: leftPad),
                for (var i = startCol; i < endCol; i++)
                  () {
                    final svc = services[i];
                    final chLogo = logos[svc.channel.serviceId];
                    final chNum = formatChannelNumber3Digit(
                      svc.channel.channelNumber,
                    );
                    final svcSchedules =
                        schedulesByService[svc.channel.serviceId];
                    return Container(
                      width: channelWidth,
                      height: totalHeight,
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(color: p.epgCellBorder, width: 0.8),
                        ),
                      ),
                      child: Stack(
                        children: [
                          for (final event in svc.events)
                            if (event.end.isAfter(windowStart) &&
                                event.start.isBefore(windowEnd) &&
                                event.end.isAfter(guideStart) &&
                                event.start.isBefore(guideEnd))
                              () {
                                final tileKey =
                                    '${svc.channel.serviceId}-${event.eventId}-${event.start}';
                                final rawTitle = event.title;
                                final parsed = rawTitle == null
                                    ? null
                                    : (parsedTitleCache[rawTitle] ??=
                                          parseBroadcastTitleBadges(rawTitle));
                                return _EventTile(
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
                                  now: now,
                                  suppressed: epgGenreSuppressed(
                                    event.genreLevel1,
                                    hiddenGenres,
                                  ),
                                  reservedStyle: reservedStyle,
                                  matchedOwnedSchedule:
                                      _findMatchingOwnedInService(
                                        svcSchedules,
                                        svc.channel,
                                        event,
                                      ),
                                  showNasneOwnerName: isMultiNasne,
                                  onWatch: () => onWatchEvent(svc.channel),
                                  isPendingFocusTarget:
                                      pendingFocusTileKey == tileKey,
                                  onPendingFocusClaimed: onPendingFocusClaimed,
                                );
                              }(),
                        ],
                      ),
                    );
                  }(),
                if (rightPad > 0) SizedBox(width: rightPad),
              ],
            ),

            // 0:00 Midnight floating day markers visible inside current window
            for (var dIdx = 1; dIdx < days.length; dIdx++)
              if (_EpgScreenState._jstDayStart(days[dIdx]).isAfter(
                    windowStart.subtract(const Duration(minutes: 60)),
                  ) &&
                  _EpgScreenState._jstDayStart(days[dIdx]).isBefore(windowEnd))
                Positioned(
                  top: dIdx * 1440.0 * pxPerMinute + 2,
                  left: leftPad + 6,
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

            Positioned.fill(
              child: IgnorePointer(
                child: EpgNowIndicatorLine(
                  dayStart: guideStart,
                  dayEnd: guideEnd,
                  dayHeight: totalHeight,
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
    required this.now,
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
  final DateTime now;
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
  final FocusNode _focusNode = FocusNode(debugLabel: 'epgTile');
  bool _focused = false;
  Timer? _holdTimer;
  bool _holdingKey = false;
  bool _longPressFired = false;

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

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdingKey = false;
    _longPressFired = false;
  }

  @override
  void dispose() {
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
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _openDetail() {
    final matched = widget.matchedOwnedSchedule;
    final durMin = math.max(1, widget.event.duration.inMinutes);
    final unitIdx = matched != null
        ? (widget.activeRegs.indexWhere((r) => r.host == matched.reg.host) + 1)
        : 1;
    final qMode = matched?.schedule.desiredQualityMode ?? 230;
    showEpgEventDetail(
      context,
      reg: widget.reg,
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
    );
  }

  void _openReserveCard() {
    final anchorRect = _anchorGlobalRect();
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
      ),
    );
  }

  void _openDrawer() {
    final anchorRect = _anchorGlobalRect();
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
      ),
    );
  }

  KeyEventResult _handleTileKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyM) {
      if (event is KeyDownEvent) {
        _holdTimer?.cancel();
        _openDrawer();
      }
      return KeyEventResult.handled;
    }
    final isActivate =
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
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
        showTorneTapRing(context, borderRadius: BorderRadius.circular(2));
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
    final height = math.max(10.0, (endMin - startMin) * m.pxPerMinute - 1);
    final isPast = !isReserved && !event.end.isAfter(widget.now);

    final parsedTitle = widget.parsedTitle;
    final jstStart = jstWallClock(event.start);
    final minuteText = jstStart.minute.toString().padLeft(2, '0');
    final focusBorderColor = isDark ? Colors.amberAccent : Colors.black;
    final reservedBorderColor = isDark
        ? Colors.redAccent
        : const Color(0xFFD32F2F);
    final useReservedFill =
        isReserved && widget.reservedStyle == EpgReservedStyle.fill;
    final useReservedBorder =
        isReserved && widget.reservedStyle == EpgReservedStyle.border;
    final minuteBadgeBg = useReservedFill
        ? Colors.white.withValues(alpha: 0.24)
        : torneEpgHourColor(jstStart.hour);
    final minuteSqSize = (15.0 * m.badgeScale).clamp(12.0, 19.0);
    final minuteFontSize = (m.timeFontSize * 0.88).clamp(8.0, 12.5);
    final minuteStyle = appDateTimeTextStyle(
      TextStyle(
        fontSize: minuteFontSize,
        color: Colors.white,
        fontWeight: FontWeight.w700,
        height: 1.0,
      ),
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
    final descFontSize = (m.titleFontSize * 0.84).clamp(8.5, 12.0);
    final descStyle = appDetailBodyTextStyle(
      TextStyle(
        fontSize: descFontSize,
        color: useReservedFill
            ? Colors.white.withValues(alpha: 0.88)
            : isPast
            ? p.epgPastText
            : p.textMuted,
        height: 1.25,
      ),
    );
    final rawExcerpt = (event.shortText?.trim().isNotEmpty == true)
        ? event.shortText!.trim()
        : (event.description?.trim().isNotEmpty == true
              ? event.description!.trim()
              : null);
    final excerpt = rawExcerpt?.replaceAll(RegExp(r'[\r\n\s\u3000]+'), ' ');
    final compactFontSize = math.max(8.0, m.titleFontSize * 0.84);
    final isVeryShort = height < m.titleFontSize * 1.55;
    final hideContent = widget.suppressed && !useReservedFill;

    Widget buildTitleWidget(int maxLines, {bool compact = false}) {
      if (parsedTitle == null) return const SizedBox.shrink();
      final effectiveTitleStyle = compact
          ? titleStyle.copyWith(fontSize: compactFontSize, height: 1.1)
          : titleStyle;
      if (parsedTitle.inlineBadges.isEmpty &&
          parsedTitle.attributeBadges.isEmpty) {
        return Text(
          parsedTitle.cleanTitle,
          style: effectiveTitleStyle,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
        );
      }
      return Text.rich(
        TextSpan(
          style: effectiveTitleStyle,
          children: [
            for (final kind in parsedTitle.inlineBadges)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: EdgeInsets.only(right: 2.5 * m.badgeScale),
                  child: EpgInlineTitleBadge(
                    kind: kind,
                    inverted: useReservedFill,
                    compact: compact,
                    badgeScale: m.badgeScale,
                  ),
                ),
              ),
            TextSpan(text: parsedTitle.cleanTitle),
            if (!compact)
              for (final tag in parsedTitle.attributeBadges)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: EdgeInsets.only(left: 2.5 * m.badgeScale),
                    child: EpgAttributeMiniBadge(
                      label: tag,
                      inverted: useReservedFill,
                      isDark: isDark,
                      badgeScale: m.badgeScale,
                      torneAccent: true,
                    ),
                  ),
                ),
          ],
        ),
        style: effectiveTitleStyle,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }

    // Exact square (borderRadius: 0) uniform-size minute badge
    final Widget minuteBadge = Container(
      width: minuteSqSize,
      height: minuteSqSize,
      color: minuteBadgeBg,
      alignment: Alignment.center,
      child: Text(
        minuteText,
        style: isVeryShort
            ? minuteStyle.copyWith(fontSize: math.max(7.5, minuteFontSize - 1))
            : minuteStyle,
        maxLines: 1,
      ),
    );

    final Widget content = hideContent
        ? const SizedBox.expand()
        : isVeryShort
        ? ClipRect(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: m.compactHeader ? 3 : 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  minuteBadge,
                  if (parsedTitle != null) ...[
                    const SizedBox(width: 4),
                    Expanded(child: buildTitleWidget(1, compact: true)),
                  ],
                ],
              ),
            ),
          )
        : ClipRect(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: m.compactHeader ? 3 : 4,
                vertical: 2.5,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: minuteBadge,
                  ),
                  SizedBox(width: m.compactHeader ? 3.5 : 5),
                  if (parsedTitle != null)
                    Expanded(
                      child: () {
                        final availH = math.max(0.0, height - 5.0);
                        final titleLineH = m.titleFontSize * 1.24;
                        final descLineH = descFontSize * 1.25;
                        final showDesc =
                            excerpt != null &&
                            availH >= titleLineH + descLineH + 4;
                        if (showDesc) {
                          final maxTitleLines = availH >=
                                  titleLineH * 2 + descLineH + 6
                              ? math.min(
                                  3,
                                  math.max(
                                    1,
                                    ((availH - descLineH - 6) / titleLineH)
                                        .floor(),
                                  ),
                                )
                              : 1;
                          final descMaxLines = math
                              .max(
                                1,
                                ((availH - titleLineH * maxTitleLines - 4) /
                                        descLineH)
                                    .floor(),
                              )
                              .clamp(1, 6);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              buildTitleWidget(maxTitleLines),
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    excerpt,
                                    style: descStyle,
                                    maxLines: descMaxLines,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          );
                        }
                        final maxTitleLines = math
                            .max(1, (availH / titleLineH).floor())
                            .clamp(1, 6);
                        return buildTitleWidget(maxTitleLines);
                      }(),
                    ),
                ],
              ),
            ),
          );

    final Color bgColor;
    if (widget.suppressed && !useReservedFill) {
      bgColor = p.epgCellBg;
    } else if (isPast) {
      bgColor = p.epgPastBg;
    } else if (event.genreLevel1 == 0x3) {
      bgColor = p.epgDramaBg;
    } else if (event.genreLevel1 == 0x7) {
      bgColor = p.epgAnimeBg;
    } else {
      bgColor = epgGenreTileColor(
        genreLevel1: event.genreLevel1,
        surface: p.epgCellBg,
        fallback: p.epgCellBg,
      );
    }

    return Positioned(
      top: top,
      left: 0,
      right: 0,
      height: height.toDouble(),
      child: Focus(
        skipTraversal: true,
        canRequestFocus: false,
        onFocusChange: (f) {
          if (!f) _cancelHold();
        },
        onKeyEvent: _handleTileKey,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _focused
              ? BoxDecoration(
                  border: Border.all(color: focusBorderColor, width: 3),
                )
              : useReservedBorder
              ? BoxDecoration(
                  border: Border.all(color: reservedBorderColor, width: 2.5),
                )
              : const BoxDecoration(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: _openDrawer,
            onSecondaryTap: _openDrawer,
            child: Material(
              color: useReservedFill ? epgReservedFillColor : bgColor,
              clipBehavior: Clip.antiAlias,
              child: Ink(
                decoration: useReservedFill
                    ? BoxDecoration(gradient: p.epgReservedGradient)
                    : BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: p.epgCellBorder, width: 0.7),
                        ),
                      ),
                child: InkWell(
                  focusNode: _focusNode,
                  focusColor: Colors.transparent,
                  onFocusChange: (focused) {
                    if (!focused) _cancelHold();
                    if (_focused != focused) setState(() => _focused = focused);
                  },
                  onTap: () {
                    showTorneTapRing(
                      context,
                      borderRadius: BorderRadius.circular(2),
                    );
                    _openReserveCard();
                  },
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
          ),
        ),
      ),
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
/// preserving all button labels tested across EPG / Search / Live screens.
void showEpgEventDetail(
  BuildContext context, {
  required RegisteredNasne reg,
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
      channelLogo: channelLogo,
      channelNumber: channelNumber,
      qualityMode: qualityMode ?? existingSchedule?.desiredQualityMode,
      nasneUnitNumber: nasneUnitNumber,
      sizeLabel: sizeLabel,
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
  });

  final EpgEvent event;
  final String channelName;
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
    final isReserved = widget.onEditSchedule != null || widget.isRecordingNow;
    final reservedColor = isDark
        ? Colors.redAccent
        : const Color(0xFFD32F2F);

    final timeBase =
        '${formatDateTimeWithWeekdayJst(event.start)} 〜 '
        '${formatTimeJst(event.end)}'
        '（${event.duration.inMinutes}分）';
    final timeStr = (isReserved && widget.sizeLabel != null)
        ? '$timeBase ${widget.sizeLabel}'
        : timeBase;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned(
            left: 16,
            bottom: mq.padding.bottom + 22,
            child: TorneCloseFab(
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 64),
              child: TorneDoubleRimDialog(
                maxWidth: 360,
                maxHeight: math.min(mq.size.height * 0.86, 610),
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                showReservedClockBadge: isReserved,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Station row + quality/nasne icons (NO '1 トル' pill)
                    Row(
                      children: [
                        if (widget.channelLogo != null) ...[
                          ChannelLogoPlate(
                            bytes: widget.channelLogo!,
                            width: 26,
                            height: 15,
                            darkSurface: isDark,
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
                          TorneNasneIcon(
                            unitNumber: widget.nasneUnitNumber ?? 1,
                            color: const Color(0xFF9A9C9F),
                          ),
                        ],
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

                    if (widget.onEditSchedule != null ||
                        widget.isRecordingNow) ...[
                      const SizedBox(height: 5),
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
                                  size: 11,
                                  color: reservedColor,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  reservedText,
                                  style: appGothicTextStyle(
                                    TextStyle(
                                      fontSize: 11,
                                      color: reservedColor,
                                      fontWeight: FontWeight.bold,
                                    ),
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
                    const SizedBox(height: 6),

                    // Scrollable detail inner box
                    Flexible(
                      child: Focus(
                        onFocusChange: (focused) {
                          if (_bodyFocused != focused) {
                            setState(() => _bodyFocused = focused);
                          }
                        },
                        onKeyEvent: _handleBodyKeyEvent,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1B1E25)
                                : const Color(0xFFF8F8F9),
                            borderRadius: BorderRadius.circular(4),
                            border: _bodyFocused
                                ? Border.all(
                                    color: isDark
                                        ? Colors.amberAccent
                                        : Colors.amber,
                                    width: 2,
                                  )
                                : null,
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x29000000),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                          child: SingleChildScrollView(
                            controller: _scrollController,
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
                                if (genreLabel != null) ...[
                                  Text(
                                    'ジャンル: $genreLabel',
                                    style: appDetailBodyTextStyle(
                                      TextStyle(
                                        fontSize: 12,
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
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Footer pill buttons
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.end,
                      children: [
                        Torne3DButton(
                          height: 33,
                          borderRadius: 999,
                          innerRadius: 999,
                          autofocus: focusClose,
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('閉じる'),
                        ),
                        if (widget.onWatch != null)
                          Torne3DButton(
                            height: 33,
                            borderRadius: 999,
                            innerRadius: 999,
                            autofocus: focusPrimaryWatch,
                            onPressed: widget.onWatch,
                            child: const Text('試聴'),
                          ),
                        if (widget.onStopRecording != null)
                          Torne3DButton(
                            height: 33,
                            borderRadius: 999,
                            innerRadius: 999,
                            onPressed: widget.onStopRecording,
                            child: const Text('録画を停止'),
                          ),
                        if (widget.onDeleteReservation != null)
                          Torne3DButton(
                            height: 33,
                            borderRadius: 999,
                            innerRadius: 999,
                            onPressed: widget.onDeleteReservation,
                            child: const Text('予約を削除'),
                          ),
                        if (widget.onEditSchedule != null)
                          Torne3DButton(
                            height: 33,
                            borderRadius: 999,
                            innerRadius: 999,
                            autofocus: focusPrimaryEdit,
                            onPressed: widget.onEditSchedule,
                            child: const Text('予約を編集'),
                          )
                        else if (widget.onReserve != null)
                          Torne3DButton(
                            height: 33,
                            borderRadius: 999,
                            innerRadius: 999,
                            autofocus: focusPrimaryReserve,
                            onPressed: widget.onReserve,
                            child: const Text('録画予約'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
