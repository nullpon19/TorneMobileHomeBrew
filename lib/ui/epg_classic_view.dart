/// Classic Material 3 Programme Guide view (default UI style) — single-day
/// grid with column snap physics, `AppBar` band switcher, day `ChoiceChip`s,
/// `4px` left-ruler reservation bar, and 2D viewport virtualization + caches
/// for fast BS / CS scrolling.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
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
import 'epg_genre.dart';
import 'epg_header_layout.dart';
import 'epg_screen.dart';
import 'epg_search_screen.dart';
import 'epg_subchannel_visibility.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_screen.dart';
import 'multi_nasne_policy.dart';
import 'widgets.dart';

const double _classicPxPerMinute = 2.4;
const double _classicRulerWidth = 40;

class _ClassicChannelSnapPhysics extends ScrollPhysics {
  const _ClassicChannelSnapPhysics({required this.channelWidth, super.parent});

  final double channelWidth;

  @override
  _ClassicChannelSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _ClassicChannelSnapPhysics(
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
      return super.createBallisticSimulation(position, velocity);
    }
    if (velocity.abs() < tolerance.velocity) {
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        nearest,
        velocity,
        tolerance: tolerance,
      );
    }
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

class _ClassicEpgScrollBehavior extends MaterialScrollBehavior {
  const _ClassicEpgScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

class _ClassicEpgGridScrollBehavior extends MaterialScrollBehavior {
  const _ClassicEpgGridScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{};

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      defaultTargetPlatform == TargetPlatform.macOS
          ? const <LogicalKeyboardKey>{}
          : super.pointerAxisModifiers;
}

class _ClassicGuideGridScroll extends StatefulWidget {
  const _ClassicGuideGridScroll({
    required this.gridController,
    required this.bodyController,
    required this.channelWidth,
    required this.zoomScale,
    required this.onZoomUpdate,
    required this.child,
  });

  final ScrollController gridController;
  final ScrollController bodyController;
  final double channelWidth;
  final double zoomScale;
  final void Function(double newZoom, Offset localFocalPoint) onZoomUpdate;
  final Widget child;

  @override
  State<_ClassicGuideGridScroll> createState() =>
      _ClassicGuideGridScrollState();
}

class _ClassicGuideGridScrollState extends State<_ClassicGuideGridScroll> {
  static const double _trackpadPinchThreshold = 0.001;

  Drag? _horizontalDrag;
  Drag? _verticalDrag;
  bool _pinching = false;
  double _pinchStartZoom = 1.0;
  PointerDeviceKind? _activeKind;
  Timer? _horizontalWheelSnapTimer;
  double? _horizontalWheelStartPixels;
  double _horizontalWheelDirection = 0.0;

  ScrollPosition? get _horizontalPosition =>
      widget.gridController.hasClients ? widget.gridController.position : null;

  ScrollPosition? get _verticalPosition =>
      widget.bodyController.hasClients ? widget.bodyController.position : null;

  @override
  void dispose() {
    _horizontalWheelSnapTimer?.cancel();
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

  void _handleScaleStart(ScaleStartDetails details) {
    _horizontalWheelSnapTimer?.cancel();
    _horizontalWheelStartPixels = null;
    _activeKind = details.kind;
    final isTrackpad = details.kind == PointerDeviceKind.trackpad;
    if (!isTrackpad && details.pointerCount >= 2) {
      _pinching = true;
      _pinchStartZoom = widget.zoomScale;
      _cancelDrags();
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
    if (isMultiTouchPinch || isTrackpadPinch || (_pinching && details.scale != 1.0)) {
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

  void _applyHorizontalWheelDelta(double dx) {
    final horizontal = _horizontalPosition;
    if (horizontal == null || !horizontal.hasPixels) return;
    _horizontalWheelStartPixels ??= horizontal.pixels;
    _horizontalWheelDirection = dx.sign;
    final next = (horizontal.pixels + dx)
        .clamp(horizontal.minScrollExtent, horizontal.maxScrollExtent)
        .toDouble();
    if (next != horizontal.pixels) {
      horizontal.jumpTo(next);
    }
    _horizontalWheelSnapTimer?.cancel();
    _horizontalWheelSnapTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      final pos = _horizontalPosition;
      final startPixels = _horizontalWheelStartPixels;
      final dir = _horizontalWheelDirection;
      _horizontalWheelStartPixels = null;
      _horizontalWheelDirection = 0.0;
      if (pos == null || !pos.hasPixels || widget.channelWidth <= 0) return;
      final cw = widget.channelWidth;
      double target = resolveEpgSnapTarget(
        pixels: pos.pixels,
        channelWidth: cw,
        minScrollExtent: pos.minScrollExtent,
        maxScrollExtent: pos.maxScrollExtent,
      );
      if (startPixels != null && dir != 0.0) {
        final startCol = (startPixels / cw).round();
        final moved = pos.pixels - startPixels;
        if (moved.abs() >= 12.0 &&
            moved.abs() < cw * 0.5 &&
            moved.sign == dir) {
          target = ((startCol + dir.sign) * cw)
              .clamp(pos.minScrollExtent, pos.maxScrollExtent)
              .toDouble();
        }
      }
      if ((pos.pixels - target).abs() > 0.5) {
        unawaited(
          widget.gridController.animateTo(
            target,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  void _handleInnerPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final isShiftFlip =
        defaultTargetPlatform != TargetPlatform.macOS &&
        HardwareKeyboard.instance.isShiftPressed;
    final double effDx;
    final double effDy;
    if (isShiftFlip &&
        event.scrollDelta.dx == 0.0 &&
        event.scrollDelta.dy != 0.0) {
      effDx = event.scrollDelta.dy;
      effDy = 0.0;
    } else {
      effDx = event.scrollDelta.dx;
      effDy = event.scrollDelta.dy;
    }
    if (effDx == 0.0) return;
    if (effDy == 0.0) {
      // Claim the pure horizontal scroll before the outer horizontal
      // SingleChildScrollView runs pointerScroll + goBallistic(0.0) snap-back.
      GestureBinding.instance.pointerSignalResolver.register(event, (e) {
        _applyHorizontalWheelDelta(effDx);
      });
    } else {
      // 2D wheel (Magic Mouse): inner vertical Scrollable claims dy; also
      // forward dx so diagonal scrolling moves both axes smoothly.
      _applyHorizontalWheelDelta(effDx);
    }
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
          behavior: const _ClassicEpgGridScrollBehavior(),
          child: SingleChildScrollView(
            controller: widget.gridController,
            scrollDirection: Axis.horizontal,
            physics: _ClassicChannelSnapPhysics(
              channelWidth: widget.channelWidth,
            ),
            child: Listener(
              onPointerSignal: _handleInnerPointerSignal,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class EpgClassicView extends ConsumerStatefulWidget {
  const EpgClassicView({super.key});

  @override
  ConsumerState<EpgClassicView> createState() => _EpgClassicViewState();
}

class _EpgClassicViewState extends ConsumerState<EpgClassicView>
    with WidgetsBindingObserver {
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
  final EpgChromeHider _chromeHider = EpgChromeHider();
  double _lastBodyOffset = 0.0;
  String? _pendingFocusTileKey;
  LiveWatchedChannelTarget? _pendingReturnTarget;
  double _lastChannelWidth = 180.0;
  double _zoomScale = 1.0;
  bool _showZoomBadge = false;
  Timer? _zoomBadgeTimer;
  Timer? _resumeRefreshTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _link(_rulerController, _bodyController);
    _link(_bodyController, _rulerController);
    _bodyController.addListener(_trackChromeHiding);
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
    final headerHeight = EpgHeaderLayout.forSize(
      MediaQuery.sizeOf(context),
    ).channelHeaderHeight;
    final focalY = math.max(0.0, localFocalPoint.dy - headerHeight);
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

  void _trackChromeHiding() {
    if (!_bodyController.hasClients) return;
    final position = _bodyController.position;
    final offset = position.pixels;
    final delta = offset - _lastBodyOffset;
    _lastBodyOffset = offset;
    if (position.userScrollDirection == ScrollDirection.idle) return;
    final compact = EpgHeaderLayout.forSize(MediaQuery.sizeOf(context)).compact;
    if (_chromeHider.update(compact: compact, offset: offset, delta: delta)) {
      setState(() {});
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
    _bodyController.removeListener(_trackChromeHiding);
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
            (startMin - 60) * _classicPxPerMinute * _zoomScale,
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

  static DateTime _jstDateOf(DateTime instant) {
    final jst = instant.toUtc().add(const Duration(hours: 9));
    return DateTime.utc(jst.year, jst.month, jst.day);
  }

  static DateTime _jstDayStart(DateTime jstDate) =>
      jstDate.subtract(const Duration(hours: 9));

  Widget _buildBandSelector({required bool showCs, bool compact = false}) {
    return SegmentedButton<int>(
      style: compact
          ? const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              ),
            )
          : null,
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
    final layout = EpgHeaderLayout.forSize(MediaQuery.sizeOf(context));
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
                      Center(
                        child: _buildBandSelector(
                          showCs: showCs,
                          compact: layout.compact,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    IconButton(
                      icon: const Icon(Icons.search),
                      tooltip: '番組検索',
                      visualDensity: layout.compact
                          ? VisualDensity.compact
                          : VisualDensity.standard,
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
                      visualDensity: layout.compact
                          ? VisualDensity.compact
                          : VisualDensity.standard,
                      onPressed: () => unawaited(_refreshEpgBand(activeRegs)),
                    ),
                  ],
                ),
              );

        return Scaffold(
          appBar: layout.compact
              ? null
              : AppBar(
                  title: inlineBand && showHint && reg != null && uiMode.isTv
                      ? Row(
                          children: [
                            Text('番組表', style: appDisplayHeadingTextStyle()),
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
                      : Text('番組表', style: appDisplayHeadingTextStyle()),
                  actions: [?actionsRow],
                ),
          body: reg == null
              ? NoDeviceView(
                  onRegister: () => ref
                      .read(tabIndexProvider.notifier)
                      .select(AppTabs.settings),
                )
              : ScrollConfiguration(
                  behavior: const _ClassicEpgScrollBehavior(),
                  child: SafeArea(
                    top: layout.compact,
                    bottom: false,
                    left: false,
                    right: false,
                    child: Column(
                      children: [
                        if (layout.compact)
                          _CollapsibleChrome(
                            hidden: _chromeHider.hidden,
                            child: SizedBox(
                              height: layout.appBarHeight,
                              child: Row(
                                children: [
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Text(
                                      '番組表',
                                      style: appDisplayHeadingTextStyle(
                                        const TextStyle(fontSize: 18),
                                      ),
                                    ),
                                  ),
                                  ?actionsRow,
                                ],
                              ),
                            ),
                          ),
                        Expanded(
                          child: _buildBandGuide(
                            reg,
                            layout: layout,
                            showBandRow: !inlineBand,
                            showCs: showCs,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  Widget _buildBandGuide(
    RegisteredNasne reg, {
    required EpgHeaderLayout layout,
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
          _CollapsibleChrome(
            hidden: layout.compact && _chromeHider.hidden,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: layout.bandVerticalPadding,
              ),
              child: Focus(
                focusNode: _topBarFocusNode,
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) =>
                    _handleTopBarKeyEvent(node, event, inlineBand: false),
                child: _buildBandSelector(
                  showCs: showCs,
                  compact: layout.compact,
                ),
              ),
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
              return _ClassicGuideView(
                layout: layout,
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

class _ClassicGuideView extends StatefulWidget {
  const _ClassicGuideView({
    required this.layout,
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

  final EpgHeaderLayout layout;
  final RegisteredNasne reg;
  final EpgGuide guide;
  final List<OwnedRecordSchedule> ownedSchedules;
  final bool isMultiNasne;
  final List<RecordedTitle> recordingTitles;
  final EpgReservedStyle reservedStyle;
  final Set<int> hiddenGenres;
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

  @override
  State<_ClassicGuideView> createState() => _ClassicGuideViewState();
}

class _ClassicGuideViewState extends State<_ClassicGuideView> {
  Map<int, Uint8List> _normalizedLogos = const {};
  Map<int, List<OwnedRecordSchedule>> _schedulesByService = const {};
  final Map<String, ParsedBroadcastTitle> _parsedTitleCache = {};
  int _windowChunk = -1;
  int _renderedStartCol = -1;
  int _renderedEndCol = -1;
  double _lastVpW = 0.0;
  double _lastVpH = 0.0;
  double _lastChW = 0.0;
  bool _didScrollToNow = false;

  @override
  void initState() {
    super.initState();
    _rebuildLogoCache();
    _rebuildScheduleIndex();
    widget.bodyController.addListener(_handleBodyScroll);
    widget.gridController.addListener(_handleGridScroll);
  }

  @override
  void didUpdateWidget(covariant _ClassicGuideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.logos, widget.logos)) {
      _rebuildLogoCache();
    }
    if (!identical(oldWidget.ownedSchedules, widget.ownedSchedules)) {
      _rebuildScheduleIndex();
    }
    if (!identical(oldWidget.guide, widget.guide)) {
      _parsedTitleCache.clear();
    }
    if (!identical(oldWidget.bodyController, widget.bodyController)) {
      oldWidget.bodyController.removeListener(_handleBodyScroll);
      widget.bodyController.addListener(_handleBodyScroll);
    }
    if (!identical(oldWidget.gridController, widget.gridController)) {
      oldWidget.gridController.removeListener(_handleGridScroll);
      widget.gridController.addListener(_handleGridScroll);
    }
    if (!widget.scrolledToNow &&
        (oldWidget.scrolledToNow || !identical(oldWidget.guide, widget.guide))) {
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
    final svcCount = widget.guide.services.length;
    if (svcCount <= 10) return;
    final pxPerMin = _classicPxPerMinute * widget.zoomScale;
    final newChunk = math.max(
      0,
      (widget.bodyController.offset / (90.0 * pxPerMin)).floor(),
    );
    if (newChunk != _windowChunk && mounted) {
      setState(() => _windowChunk = newChunk);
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
        if (!widget.onJumpToDaySelector(preferredDx: pRect.center.dx)) {
          widget.onJumpToTopBar(preferredDx: pRect.center.dx);
        }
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
    final from = widget.guide.from;
    final to = widget.guide.to;
    if (from == null || to == null || widget.guide.services.isEmpty) {
      return const Center(child: Text('番組データがありません。'));
    }
    final firstDay = _EpgClassicViewState._jstDateOf(from);
    final lastDay = _EpgClassicViewState._jstDateOf(
      to.subtract(const Duration(seconds: 1)),
    );
    final days = <DateTime>[
      for (
        var d = firstDay;
        !d.isAfter(lastDay) && d.difference(firstDay).inDays < 366;
        d = d.add(const Duration(days: 1))
      )
        d,
    ];
    if (days.isEmpty) {
      return const Center(child: Text('番組データがありません。'));
    }
    final today = _EpgClassicViewState._jstDateOf(DateTime.now());
    final day = widget.selectedDay != null && days.contains(widget.selectedDay)
        ? widget.selectedDay!
        : (days.contains(today) ? today : days.first);
    final dayStart = _EpgClassicViewState._jstDayStart(day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final schedules = [for (final o in widget.ownedSchedules) o.schedule];
    final reservedSpans = buildEpgRulerReservedSpans(
      schedules: schedules,
      dayStart: dayStart,
      dayEnd: dayEnd,
      recordingTitles: widget.recordingTitles,
    );

    if (!widget.scrolledToNow && !_didScrollToNow && day == today) {
      _didScrollToNow = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.bodyController.hasClients) {
          final now = DateTime.now();
          final minutes = now.difference(dayStart).inMinutes - 60;
          final target = math.max(
            0,
            minutes * _classicPxPerMinute * widget.zoomScale,
          ).toDouble();
          widget.bodyController.jumpTo(
            math.min(target, widget.bodyController.position.maxScrollExtent),
          );
        }
        widget.onScrolledToNow();
      });
    }

    final rulerPxPerMinute = _classicPxPerMinute * widget.zoomScale;
    final rulerFontSize = (11.0 * widget.zoomScale.clamp(0.80, 1.35))
        .clamp(9.0, 15.0)
        .toDouble();
    final isZoomed = (widget.zoomScale - 1.0).abs() >= 0.01;
    final svcCount = widget.guide.services.length;
    final useTightCulling = svcCount > 10;

    final DateTime windowStart;
    final DateTime windowEnd;
    if (!useTightCulling) {
      windowStart = dayStart;
      windowEnd = dayEnd;
    } else {
      final double curOffset;
      if (widget.bodyController.hasClients) {
        curOffset = widget.bodyController.offset;
      } else if (!widget.scrolledToNow && day == today) {
        curOffset =
            math.max(0.0, (DateTime.now().difference(dayStart).inMinutes - 60)) *
            rulerPxPerMinute;
      } else {
        curOffset = 0.0;
      }
      final curMin = curOffset / rulerPxPerMinute;
      final visibleMins = _lastVpH > 0
          ? (_lastVpH / rulerPxPerMinute).ceil()
          : 360;
      windowStart = dayStart.add(
        Duration(minutes: math.max(0, (curMin - 240).floor())),
      );
      windowEnd = dayStart.add(
        Duration(minutes: math.min(24 * 60, (curMin + visibleMins + 300).ceil())),
      );
    }

    return Column(
      children: [
        _ClassicDaySelector(
          layout: widget.layout,
          days: days,
          selected: day,
          onSelect: widget.onSelectDay,
          focusNode: widget.daySelectorFocusNode,
          onJumpUpToTopBar: (dx) => widget.onJumpToTopBar(preferredDx: dx),
          onJumpDownToGrid: (dx) => widget.onJumpToVisibleGrid(preferredDx: dx),
          onEscapeLeftToRail: widget.onEscapeLeftToRail,
        ),
        const Divider(height: 1),
        Expanded(
          child: Stack(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _classicRulerWidth,
                    child: Column(
                      children: [
                        SizedBox(height: widget.layout.channelHeaderHeight),
                        Expanded(
                          child: _ClassicTimeRuler(
                            controller: widget.rulerController,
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
                            final firstVisible = math.max(
                              0,
                              (hOffset / channelWidth).floor(),
                            );
                            final visibleCols = math.max(
                              1,
                              (vpW / channelWidth).ceil(),
                            );
                            startCol = math.max(0, firstVisible - 2);
                            endCol = math.min(
                              svcCount,
                              firstVisible + visibleCols + 2,
                            );
                          }
                          _renderedStartCol = startCol;
                          _renderedEndCol = endCol;

                          return _ClassicGuideGridScroll(
                            gridController: widget.gridController,
                            bodyController: widget.bodyController,
                            channelWidth: channelWidth,
                            zoomScale: widget.zoomScale,
                            onZoomUpdate: widget.onZoomUpdate,
                            child: SizedBox(
                              width: channelWidth * svcCount,
                              child: Column(
                                children: [
                                  RepaintBoundary(
                                    child: _ClassicChannelHeader(
                                      layout: widget.layout,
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
                                      child: _ClassicDayGrid(
                                        reg: widget.reg,
                                        services: widget.guide.services,
                                        startCol: startCol,
                                        endCol: endCol,
                                        schedulesByService: _schedulesByService,
                                        parsedTitleCache: _parsedTitleCache,
                                        isMultiNasne: widget.isMultiNasne,
                                        reservedStyle: widget.reservedStyle,
                                        hiddenGenres: widget.hiddenGenres,
                                        onWatchEvent: widget.onWatchEvent,
                                        dayStart: dayStart,
                                        dayEnd: dayEnd,
                                        windowStart: windowStart,
                                        windowEnd: windowEnd,
                                        controller: widget.bodyController,
                                        channelWidth: channelWidth,
                                        metrics: metrics,
                                        pendingFocusTileKey:
                                            widget.pendingFocusTileKey,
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
                ],
              ),
              if (widget.showZoomBadge || isZoomed)
                Positioned(
                  top: widget.layout.channelHeaderHeight + 8,
                  right: 12,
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
                            const Icon(
                              Icons.zoom_in,
                              color: Colors.white,
                              size: 14,
                            ),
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
          ),
        ),
      ],
    );
  }
}

class _ClassicDaySelector extends StatelessWidget {
  const _ClassicDaySelector({
    required this.layout,
    required this.days,
    required this.selected,
    required this.onSelect,
    required this.focusNode,
    required this.onJumpUpToTopBar,
    required this.onJumpDownToGrid,
    required this.onEscapeLeftToRail,
  });

  final EpgHeaderLayout layout;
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
    final today = _EpgClassicViewState._jstDateOf(DateTime.now());
    return Focus(
      focusNode: focusNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleKeyEvent,
      child: SizedBox(
        height: layout.daySelectorHeight,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(
            horizontal: 8,
            vertical: layout.compact ? 2 : 6,
          ),
          children: [
            for (final day in days)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  visualDensity: layout.compact
                      ? VisualDensity.compact
                      : VisualDensity.standard,
                  materialTapTargetSize: layout.compact
                      ? MaterialTapTargetSize.shrinkWrap
                      : MaterialTapTargetSize.padded,
                  padding: layout.compact
                      ? const EdgeInsets.symmetric(horizontal: 6)
                      : null,
                  labelStyle: layout.compact
                      ? const TextStyle(fontSize: 12)
                      : null,
                  label: Text(
                    day == today
                        ? '今日 ${day.month}/${day.day}'
                        : '${day.month}/${day.day} (${formatWeekdayJst(day.add(const Duration(hours: 9)))})',
                    style: appDateTimeTextStyle(),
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

class _ClassicChannelHeader extends StatelessWidget {
  const _ClassicChannelHeader({
    required this.layout,
    required this.services,
    required this.startCol,
    required this.endCol,
    required this.logos,
    required this.channelWidth,
    required this.metrics,
  });

  final EpgHeaderLayout layout;
  final List<EpgServiceGuide> services;
  final int startCol;
  final int endCol;
  final Map<int, Uint8List> logos;
  final double channelWidth;
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = metrics.compactHeader || layout.compact;
    final logoW = compact ? 28.0 : 38.0;
    final logoH = math.min(compact ? 16.0 : 22.0, layout.channelLogoHeight);
    final leftPad = startCol * channelWidth;
    final rightPad = math.max(0, services.length - endCol) * channelWidth;

    return SizedBox(
      height: layout.channelHeaderHeight,
      child: Row(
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
                        style: appChannelNameTextStyle(
                          theme.textTheme.bodySmall?.copyWith(
                            fontSize: metrics.headerFontSize,
                          ),
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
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

class _CollapsibleChrome extends StatelessWidget {
  const _CollapsibleChrome({required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignment: Alignment.topCenter,
        heightFactor: hidden ? 0.0 : 1.0,
        child: IgnorePointer(ignoring: hidden, child: child),
      ),
    );
  }
}

class _ClassicTimeRuler extends StatelessWidget {
  const _ClassicTimeRuler({
    required this.controller,
    this.reservedSpans = const [],
    this.pxPerMinute = _classicPxPerMinute,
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
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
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
                  style: appDateTimeTextStyle(
                    theme.textTheme.bodySmall?.copyWith(fontSize: fontSize),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

OwnedRecordSchedule? _findClassicMatchingOwnedInService(
  List<OwnedRecordSchedule>? serviceSchedules,
  Channel channel,
  EpgEvent event,
) {
  if (serviceSchedules == null || serviceSchedules.isEmpty) return null;
  for (final o in serviceSchedules) {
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
  for (final o in serviceSchedules) {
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

class _ClassicDayGrid extends StatelessWidget {
  const _ClassicDayGrid({
    required this.reg,
    required this.services,
    required this.startCol,
    required this.endCol,
    required this.schedulesByService,
    required this.parsedTitleCache,
    required this.isMultiNasne,
    required this.reservedStyle,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.dayStart,
    required this.dayEnd,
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
  final List<EpgServiceGuide> services;
  final int startCol;
  final int endCol;
  final Map<int, List<OwnedRecordSchedule>> schedulesByService;
  final Map<String, ParsedBroadcastTitle> parsedTitleCache;
  final bool isMultiNasne;
  final EpgReservedStyle reservedStyle;
  final Set<int> hiddenGenres;
  final void Function(Channel channel) onWatchEvent;
  final DateTime dayStart;
  final DateTime dayEnd;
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
    final pxPerMinute = metrics.pxPerMinute;
    final dayHeight = 24 * 60 * pxPerMinute;
    final leftPad = startCol * channelWidth;
    final rightPad = math.max(0, services.length - endCol) * channelWidth;

    final scrollChild = SingleChildScrollView(
      physics: onRefresh != null ? const AlwaysScrollableScrollPhysics() : null,
      controller: controller,
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: SizedBox(
        height: dayHeight,
        child: Stack(
          children: [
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
                if (leftPad > 0) SizedBox(width: leftPad),
                for (var i = startCol; i < endCol; i++)
                  () {
                    final svc = services[i];
                    final svcSchedules =
                        schedulesByService[svc.channel.serviceId];
                    return SizedBox(
                      width: channelWidth,
                      height: dayHeight,
                      child: Stack(
                        children: [
                          for (final event in svc.events)
                            if (event.end.isAfter(windowStart) &&
                                event.start.isBefore(windowEnd) &&
                                event.end.isAfter(dayStart) &&
                                event.start.isBefore(dayEnd))
                              () {
                                final tileKey =
                                    '${svc.channel.serviceId}-${event.eventId}-${event.start}';
                                final rawTitle = event.title;
                                final parsed = rawTitle == null
                                    ? null
                                    : (parsedTitleCache[rawTitle] ??=
                                          parseBroadcastTitleBadges(rawTitle));
                                return _ClassicEventTile(
                                  key: ValueKey(tileKey),
                                  event: event,
                                  parsedTitle: parsed,
                                  channel: svc.channel,
                                  channelName: svc.channel.serviceName,
                                  reg: reg,
                                  dayStart: dayStart,
                                  metrics: metrics,
                                  suppressed: epgGenreSuppressed(
                                    event.genreLevel1,
                                    hiddenGenres,
                                  ),
                                  reservedStyle: reservedStyle,
                                  matchedOwnedSchedule:
                                      _findClassicMatchingOwnedInService(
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

class _ClassicEventTile extends StatefulWidget {
  const _ClassicEventTile({
    super.key,
    required this.event,
    required this.parsedTitle,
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
  final ParsedBroadcastTitle? parsedTitle;
  final Channel channel;
  final String channelName;
  final RegisteredNasne reg;
  final DateTime dayStart;
  final EpgZoomMetrics metrics;
  final bool suppressed;
  final EpgReservedStyle reservedStyle;
  final OwnedRecordSchedule? matchedOwnedSchedule;
  final bool showNasneOwnerName;
  final VoidCallback onWatch;
  final bool isPendingFocusTarget;
  final VoidCallback? onPendingFocusClaimed;

  @override
  State<_ClassicEventTile> createState() => _ClassicEventTileState();
}

class _ClassicEventTileState extends State<_ClassicEventTile> {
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
  void didUpdateWidget(covariant _ClassicEventTile oldWidget) {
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
    final parsedTitle = widget.parsedTitle;
    final jstStart = event.start.toUtc().add(const Duration(hours: 9));
    final minuteText = jstStart.minute.toString().padLeft(2, '0');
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
    final minuteBadgeBg = useReservedFill
        ? Colors.white.withValues(alpha: 0.24)
        : epgHourBandColor(jstStart.hour, isDark: isDark);
    final minuteFontSize = (m.timeFontSize * 0.92).clamp(8.5, 13.0);
    final minuteStyle = appDateTimeTextStyle(
      TextStyle(
        fontSize: minuteFontSize,
        color: Colors.white,
        fontWeight: FontWeight.w700,
        height: 1.05,
      ),
    );
    final titleColor = useReservedFill
        ? Colors.white
        : (isDark
              ? Colors.white.withValues(alpha: 0.95)
              : const Color(0xFF1F1F1F));
    final titleStyle = appProgramTitleTextStyle(
      theme.textTheme.bodySmall?.copyWith(
        fontSize: m.titleFontSize,
        color: titleColor,
        height: 1.28,
      ),
    );
    final descFontSize = (m.titleFontSize * 0.86).clamp(8.5, 12.5);
    final descStyle = appDetailBodyTextStyle(
      TextStyle(
        fontSize: descFontSize,
        color: useReservedFill
            ? Colors.white.withValues(alpha: 0.88)
            : (isDark ? Colors.white70 : const Color(0xFF616161)),
        height: 1.28,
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

    final isPaid = isPaidBroadcastEvent(
      event,
      channel: widget.channel,
      parsed: parsedTitle,
    );

    Widget buildTitleWidget(int maxLines, {bool compact = false}) {
      if (parsedTitle == null) return const SizedBox.shrink();
      final effectiveTitleStyle = compact
          ? titleStyle.copyWith(fontSize: compactFontSize, height: 1.1)
          : titleStyle;
      if (!isPaid &&
          parsedTitle.inlineBadges.isEmpty &&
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
            if (isPaid)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: EdgeInsets.only(right: 2.5 * m.badgeScale),
                  child: EpgPaidBroadcastBadge(
                    inverted: useReservedFill,
                    compact: compact,
                    badgeScale: m.badgeScale,
                  ),
                ),
              ),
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

    final Widget minuteBadge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: (isVeryShort ? 2.0 : 2.8) * m.badgeScale,
        vertical: (isVeryShort ? 0.0 : 0.8) * m.badgeScale,
      ),
      decoration: BoxDecoration(
        color: minuteBadgeBg,
        borderRadius: BorderRadius.circular(2.5 * m.badgeScale),
      ),
      child: Text(
        minuteText,
        style: isVeryShort
            ? minuteStyle.copyWith(fontSize: math.max(7.5, compactFontSize * 0.9))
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
                  if (isReserved) ...[
                    Icon(
                      Icons.fiber_manual_record,
                      size: 8 * m.badgeScale,
                      color: reservedDotColor,
                    ),
                    const SizedBox(width: 2),
                  ],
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
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 1),
                      minuteBadge,
                      if (isReserved && height >= 28) ...[
                        const SizedBox(height: 3),
                        Icon(
                          Icons.fiber_manual_record,
                          size: 8.5 * m.badgeScale,
                          color: reservedDotColor,
                        ),
                      ],
                    ],
                  ),
                  SizedBox(width: m.compactHeader ? 3.5 : 5),
                  if (parsedTitle != null)
                    Expanded(
                      child: () {
                        final availH = math.max(0.0, height - 5.0);
                        final titleLineH = m.titleFontSize * 1.28;
                        final descLineH = descFontSize * 1.28;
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
