/// iOS Liquid Glass floating 6-tab bottom navigation bar (Approach C primary).
///
/// Primary mode ([IosLiquidGlassBarMode.nativeUIGlass]):
///   Embeds Apple's real iOS 26+ `UIGlassEffect` (`UIVisualEffectView` +
///   `UICornerConfiguration.capsule()`) via `UiKitView`, preserving all six
///   destinations, 0ms tap / 5-tap reselect gestures, and direct finger-slide
///   scrubbing with a clear-glass optical loupe. Automatically falls back to
///   native `UIBlurEffect` on iOS < 26.
///
/// Rollback plan:
///   Switch [kIosLiquidGlassBarMode] to [IosLiquidGlassBarMode.disabled] (or
///   revert back to commit `67d5db0`) to immediately restore the original
///   Material `NavigationBar` with `extendBody: false`.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Implementation mode for the iPhone (iOS narrow-width) bottom navigation bar.
enum IosLiquidGlassBarMode {
  /// Approach C: Native iOS 26+ `UIGlassEffect` (`UiKitView`) 6-tab bar.
  nativeUIGlass,

  /// Pure-Flutter frosted capsule fallback (no custom refraction shader).
  flutterGlass,

  /// Original Material `NavigationBar` (`extendBody: false`).
  disabled,
}

/// Master switch for the iPhone bottom bar.
/// Set to [IosLiquidGlassBarMode.disabled] to immediately restore the original
/// `NavigationBar`.
const IosLiquidGlassBarMode kIosLiquidGlassBarMode =
    IosLiquidGlassBarMode.nativeUIGlass;

/// Test-only hook allowing widget tests on non-iOS hosts (e.g. macOS CI) to
/// exercise the native [UiKitView] branch.
@visibleForTesting
bool debugForceNativeUiKitViewForTest = false;

/// Whether the current context should render the iOS Liquid Glass bottom bar
/// instead of the default Material [NavigationBar].
bool shouldUseIosLiquidGlassBottomBar(BuildContext context) =>
    kIosLiquidGlassBarMode != IosLiquidGlassBarMode.disabled &&
    Theme.of(context).platform == TargetPlatform.iOS;

/// Destination descriptor for [IosLiquidGlassNavBar].
class IosLiquidGlassDestination {
  const IosLiquidGlassDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.sfSymbol,
    required this.selectedSfSymbol,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final String sfSymbol;
  final String selectedSfSymbol;
}

/// Floating Liquid Glass bottom navigation bar tailored for iPhone widths
/// (`< railBreakpoint`). Uses native iOS 26+ `UIGlassEffect` (`UiKitView`)
/// on real iOS devices when [kIosLiquidGlassBarMode] is
/// [IosLiquidGlassBarMode.nativeUIGlass].
class IosLiquidGlassNavBar extends StatelessWidget {
  const IosLiquidGlassNavBar({
    super.key,
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    this.torneStyle = false,
  });

  final int selectedIndex;
  final List<IosLiquidGlassDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final bool torneStyle;

  /// Native PlatformView type identifier registered in `AppDelegate.swift`.
  static const String nativeViewType =
      'com.markun.tmhb/ios_liquid_glass_nav_bar';

  /// Floating capsule height (logical px).
  static const double capsuleHeight = 62.0;

  /// Top transparent breathing room inside the native host view so shadows
  /// and the blooming clear-glass loupe are never clipped.
  static const double nativeTopClearance = 14.0;

  static double computeBottomMargin(double safeBottom) =>
      safeBottom >= 20.0 ? math.max(10.0, safeBottom - 16.0) : 10.0;

  bool get _shouldUseNativeUiKitView =>
      kIosLiquidGlassBarMode == IosLiquidGlassBarMode.nativeUIGlass &&
      !kIsWeb &&
      (Platform.isIOS || debugForceNativeUiKitViewForTest);

  @override
  Widget build(BuildContext context) {
    if (_shouldUseNativeUiKitView) {
      return _NativeIosLiquidGlassNavBar(
        selectedIndex: selectedIndex,
        destinations: destinations,
        onDestinationSelected: onDestinationSelected,
        torneStyle: torneStyle,
      );
    }
    return _FlutterFallbackLiquidGlassNavBar(
      selectedIndex: selectedIndex,
      destinations: destinations,
      onDestinationSelected: onDestinationSelected,
      torneStyle: torneStyle,
    );
  }
}

/// Approach C: Native UIKit `UIGlassEffect` 6-tab bar hosted via [UiKitView].
class _NativeIosLiquidGlassNavBar extends StatefulWidget {
  const _NativeIosLiquidGlassNavBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    required this.torneStyle,
  });

  final int selectedIndex;
  final List<IosLiquidGlassDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final bool torneStyle;

  @override
  State<_NativeIosLiquidGlassNavBar> createState() =>
      _NativeIosLiquidGlassNavBarState();
}

class _NativeIosLiquidGlassNavBarState
    extends State<_NativeIosLiquidGlassNavBar> {
  MethodChannel? _channel;
  int? _lastSyncedIndex;
  bool? _lastSyncedDark;
  bool? _lastSyncedTorne;
  double? _lastSyncedBottomMargin;

  Map<String, Object?> _buildStatePayload({
    required bool isDark,
    required double bottomMargin,
  }) {
    return <String, Object?>{
      'selectedIndex': widget.selectedIndex,
      'isDark': isDark,
      'torneStyle': widget.torneStyle,
      'bottomMargin': bottomMargin,
      'items': [
        for (final d in widget.destinations)
          <String, String>{
            'label': d.label,
            'symbol': d.sfSymbol,
            'selectedSymbol': d.selectedSfSymbol,
          },
      ],
    };
  }

  void _onPlatformViewCreated(int viewId) {
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('${IosLiquidGlassNavBar.nativeViewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onTabSelected' && mounted) {
        final idx = (call.arguments as num?)?.toInt();
        if (idx != null && idx >= 0 && idx < widget.destinations.length) {
          widget.onDestinationSelected(idx);
        }
      }
      return null;
    });
    _syncIfNeeded(force: true);
  }

  void _syncIfNeeded({bool force = false}) {
    final channel = _channel;
    if (channel == null || !mounted) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomMargin = IosLiquidGlassNavBar.computeBottomMargin(
      MediaQuery.paddingOf(context).bottom,
    );
    if (!force &&
        _lastSyncedIndex == widget.selectedIndex &&
        _lastSyncedDark == isDark &&
        _lastSyncedTorne == widget.torneStyle &&
        _lastSyncedBottomMargin == bottomMargin) {
      return;
    }
    _lastSyncedIndex = widget.selectedIndex;
    _lastSyncedDark = isDark;
    _lastSyncedTorne = widget.torneStyle;
    _lastSyncedBottomMargin = bottomMargin;
    unawaited(
      channel
          .invokeMethod<bool>(
            'updateState',
            _buildStatePayload(isDark: isDark, bottomMargin: bottomMargin),
          )
          .catchError((Object _) => false),
    );
  }

  @override
  void didUpdateWidget(covariant _NativeIosLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncIfNeeded());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncIfNeeded());
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomMargin = IosLiquidGlassNavBar.computeBottomMargin(
      MediaQuery.paddingOf(context).bottom,
    );
    final totalHeight =
        IosLiquidGlassNavBar.nativeTopClearance +
        IosLiquidGlassNavBar.capsuleHeight +
        bottomMargin;

    return SizedBox(
      height: totalHeight,
      width: double.infinity,
      child: UiKitView(
        viewType: IosLiquidGlassNavBar.nativeViewType,
        layoutDirection: TextDirection.ltr,
        creationParams: _buildStatePayload(
          isDark: isDark,
          bottomMargin: bottomMargin,
        ),
        creationParamsCodec: const StandardMessageCodec(),
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
          Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
        },
        onPlatformViewCreated: _onPlatformViewCreated,
      ),
    );
  }
}

/// Clean pure-Flutter frosted floating capsule fallback (used only when
/// [IosLiquidGlassBarMode.flutterGlass] is chosen or in non-iOS widget tests).
class _FlutterFallbackLiquidGlassNavBar extends StatefulWidget {
  const _FlutterFallbackLiquidGlassNavBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    this.torneStyle = false,
  });

  final int selectedIndex;
  final List<IosLiquidGlassDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final bool torneStyle;

  @override
  State<_FlutterFallbackLiquidGlassNavBar> createState() =>
      _FlutterFallbackLiquidGlassNavBarState();
}

class _FlutterFallbackLiquidGlassNavBarState
    extends State<_FlutterFallbackLiquidGlassNavBar>
    with TickerProviderStateMixin {
  static const double _capsuleHorizontalMargin = 12.0;
  static const double _capsuleInnerHorizontalPadding = 4.0;
  static const double _dragThresholdPx = 8.0;

  static const SpringDescription _snapSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 29.0,
  );
  static const SpringDescription _tapSpring = SpringDescription(
    mass: 1.0,
    stiffness: 390.0,
    damping: 34.0,
  );

  late final AnimationController _pillPosController;
  late final AnimationController _pressController;

  int? _activePointer;
  Offset _pointerDownLocal = Offset.zero;
  double _lastPointerX = 0.0;
  Duration _lastPointerTime = Duration.zero;
  double _velocityIndexPerSec = 0.0;
  bool _dragging = false;
  int _pressedTabIndex = 0;
  int? _previewIndex;
  double _pillGrabOffsetIndex = 0.0;
  double _barInnerWidth = 340.0;

  int get _count => widget.destinations.length;

  @override
  void initState() {
    super.initState();
    _pillPosController = AnimationController.unbounded(
      vsync: this,
      value: widget.selectedIndex.toDouble(),
    );
    _pressController = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 140),
      reverseDuration: const Duration(milliseconds: 240),
    );
  }

  @override
  void didUpdateWidget(covariant _FlutterFallbackLiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex && !_dragging) {
      _animatePillTo(
        widget.selectedIndex.toDouble(),
        velocity: _pillPosController.velocity,
        isFlick: false,
      );
    }
  }

  @override
  void dispose() {
    _pillPosController.dispose();
    _pressController.dispose();
    super.dispose();
  }

  double _tabSlotWidth(double innerWidth) =>
      _count > 0 ? (innerWidth / _count) : innerWidth;

  int _indexFromLocalX(double localX, double innerWidth) {
    if (_count <= 1 || innerWidth <= 0) return 0;
    final rel =
        (localX - _capsuleInnerHorizontalPadding) / _tabSlotWidth(innerWidth);
    return rel.floor().clamp(0, _count - 1);
  }

  double _continuousIndexFromLocalX(double localX, double innerWidth) {
    if (_count <= 1 || innerWidth <= 0) return 0.0;
    final slotW = _tabSlotWidth(innerWidth);
    return (localX - _capsuleInnerHorizontalPadding - slotW * 0.5) / slotW;
  }

  static double _rubberBandIndex(double raw, int maxIndex) {
    if (raw < 0.0) {
      final over = -raw;
      return -((over * 0.75 * 0.35) / (0.75 + 0.35 * over));
    }
    if (raw > maxIndex) {
      final over = raw - maxIndex;
      return maxIndex + ((over * 0.75 * 0.35) / (0.75 + 0.35 * over));
    }
    return raw;
  }

  static double _projectMomentum(double current, double velocityIndexPerSec) {
    const decel = 0.990;
    final projected = (velocityIndexPerSec / 1000.0) * decel / (1.0 - decel);
    return current + projected.clamp(-1.6, 1.6);
  }

  void _animatePillTo(
    double target, {
    double velocity = 0.0,
    required bool isFlick,
  }) {
    final reduceMotion =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (reduceMotion) {
      _pillPosController.stop();
      _pillPosController.value = target;
      return;
    }
    final sim = SpringSimulation(
      isFlick ? _snapSpring : _tapSpring,
      _pillPosController.value,
      target,
      velocity.clamp(-24.0, 24.0),
    );
    unawaited(_pillPosController.animateWith(sim));
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null || _count <= 0) return;
    _activePointer = event.pointer;
    _pointerDownLocal = event.localPosition;
    _lastPointerX = event.localPosition.dx;
    _lastPointerTime = event.timeStamp;
    _velocityIndexPerSec = 0.0;
    _dragging = false;

    _pressedTabIndex = _indexFromLocalX(event.localPosition.dx, _barInnerWidth);
    final fingerIndex = _continuousIndexFromLocalX(
      event.localPosition.dx,
      _barInnerWidth,
    );
    final distFromPill = (fingerIndex - _pillPosController.value).abs();
    _pillGrabOffsetIndex = distFromPill <= 0.65
        ? (_pillPosController.value - fingerIndex)
        : 0.0;

    if (MediaQuery.maybeDisableAnimationsOf(context) != true) {
      unawaited(_pressController.animateTo(1.0, curve: Curves.easeOutCubic));
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || _count <= 0) return;
    final dxTotal = event.localPosition.dx - _pointerDownLocal.dx;
    final dtSec =
        (event.timeStamp - _lastPointerTime).inMicroseconds / 1000000.0;
    final slotW = _tabSlotWidth(_barInnerWidth);

    if (dtSec > 0.0005 && slotW > 0) {
      final instantV =
          ((event.localPosition.dx - _lastPointerX) / slotW) / dtSec;
      _velocityIndexPerSec = _velocityIndexPerSec * 0.45 + instantV * 0.55;
    }
    _lastPointerX = event.localPosition.dx;
    _lastPointerTime = event.timeStamp;

    if (!_dragging && dxTotal.abs() >= _dragThresholdPx) {
      _dragging = true;
      _pillPosController.stop();
      setState(() => _previewIndex = _pressedTabIndex);
    }

    if (_dragging) {
      final raw =
          _continuousIndexFromLocalX(event.localPosition.dx, _barInnerWidth) +
          _pillGrabOffsetIndex;
      final clamped = _rubberBandIndex(raw, _count - 1);
      _pillPosController.value = clamped;
      final hovered = clamped.round().clamp(0, _count - 1);
      if (hovered != _previewIndex) {
        setState(() => _previewIndex = hovered);
        unawaited(HapticFeedback.selectionClick());
      }
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer || _count <= 0) return;
    _activePointer = null;
    unawaited(_pressController.animateBack(0.0, curve: Curves.easeOutCubic));

    if (_dragging) {
      final projected = _projectMomentum(
        _pillPosController.value,
        _velocityIndexPerSec,
      );
      final targetIndex = projected.round().clamp(0, _count - 1);
      final releaseV = _velocityIndexPerSec;
      setState(() {
        _dragging = false;
        _previewIndex = null;
      });
      _animatePillTo(targetIndex.toDouble(), velocity: releaseV, isFlick: true);
      if (targetIndex != widget.selectedIndex) {
        unawaited(HapticFeedback.selectionClick());
      }
      widget.onDestinationSelected(targetIndex);
      return;
    }

    final releaseIndex = _indexFromLocalX(
      event.localPosition.dx,
      _barInnerWidth,
    );
    final dyOut = event.localPosition.dy < -24 ||
        event.localPosition.dy > IosLiquidGlassNavBar.capsuleHeight + 28;
    if (dyOut) {
      _animatePillTo(widget.selectedIndex.toDouble(), isFlick: false);
      return;
    }
    if (releaseIndex != widget.selectedIndex) {
      unawaited(HapticFeedback.selectionClick());
      _animatePillTo(releaseIndex.toDouble(), isFlick: false);
    }
    widget.onDestinationSelected(releaseIndex);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    unawaited(_pressController.animateBack(0.0, curve: Curves.easeOutCubic));
    if (_dragging || _previewIndex != null) {
      setState(() {
        _dragging = false;
        _previewIndex = null;
      });
    }
    _animatePillTo(widget.selectedIndex.toDouble(), isFlick: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final bottomMargin = IosLiquidGlassNavBar.computeBottomMargin(
      MediaQuery.paddingOf(context).bottom,
    );

    final activeIndex = _previewIndex ?? widget.selectedIndex;
    final selectedColor = isDark
        ? const Color(0xFF7CC4FF)
        : (widget.torneStyle
              ? const Color(0xFF0066D6)
              : theme.colorScheme.primary);
    final unselectedColor = isDark
        ? const Color(0xDDF4F6FC)
        : const Color(0xDE161922);

    const capsuleRadius = IosLiquidGlassNavBar.capsuleHeight * 0.5;
    final blurSigma = highContrast ? 6.0 : 14.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        _capsuleHorizontalMargin,
        4.0,
        _capsuleHorizontalMargin,
        bottomMargin,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final barWidth = constraints.maxWidth;
          final innerWidth = math.max(
            1.0,
            barWidth - _capsuleInnerHorizontalPadding * 2,
          );
          _barInnerWidth = innerWidth;
          final slotW = _tabSlotWidth(innerWidth);
          final pillW = math.max(40.0, slotW + 2.0);

          return SizedBox(
            height: IosLiquidGlassNavBar.capsuleHeight,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _handlePointerDown,
              onPointerMove: _handlePointerMove,
              onPointerUp: _handlePointerUp,
              onPointerCancel: _handlePointerCancel,
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _pillPosController,
                  _pressController,
                ]),
                builder: (context, child) {
                  final pillIdx = _pillPosController.value;
                  final press = _pressController.value;
                  final velocity = _dragging
                      ? _velocityIndexPerSec
                      : _pillPosController.velocity;
                  final stretch = (velocity.abs() * 0.012).clamp(0.0, 0.10);

                  final pillCenterX =
                      _capsuleInnerHorizontalPadding + (pillIdx + 0.5) * slotW;
                  final pillLeft = (pillCenterX - pillW * 0.5)
                      .clamp(2.0, math.max(2.0, barWidth - pillW - 2.0))
                      .toDouble();

                  return DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(capsuleRadius),
                      boxShadow: [
                        BoxShadow(
                          color: isDark
                              ? const Color(0x66000000)
                              : const Color(0x260E1525),
                          blurRadius: 24,
                          spreadRadius: -2,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(capsuleRadius),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(
                          sigmaX: blurSigma,
                          sigmaY: blurSigma,
                          tileMode: ui.TileMode.mirror,
                        ),
                        child: CustomPaint(
                          foregroundPainter: _LiquidGlassRimPainter(
                            isDark: isDark,
                            highContrast: highContrast,
                            radius: capsuleRadius,
                          ),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.45, 1.0],
                                      colors: highContrast
                                          ? (isDark
                                                ? const [
                                                    Color(0xE01C2029),
                                                    Color(0xD8171A22),
                                                    Color(0xE014171E),
                                                  ]
                                                : const [
                                                    Color(0xEAFFFFFF),
                                                    Color(0xE2F4F6FB),
                                                    Color(0xEAEBEFF7),
                                                  ])
                                          : (isDark
                                                ? const [
                                                    Color(0x5A2C3240),
                                                    Color(0x421A1E28),
                                                    Color(0x5212161E),
                                                  ]
                                                : const [
                                                    Color(0x78FFFFFF),
                                                    Color(0x52F6F8FC),
                                                    Color(0x66EAEFF8),
                                                  ]),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: pillLeft,
                                top: 5.0,
                                bottom: 5.0,
                                width: pillW,
                                child: Transform.scale(
                                  scaleX: 1.0 + press * 0.055 + stretch,
                                  scaleY: 1.0 + press * 0.045 - stretch * 0.35,
                                  child: _ActiveLiquidGlassPill(
                                    isDark: isDark,
                                    highContrast: highContrast,
                                    pressAmount: press,
                                  ),
                                ),
                              ),
                              Positioned.fill(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: _capsuleInnerHorizontalPadding,
                                  ),
                                  child: Row(
                                    children: [
                                      for (var i = 0; i < _count; i++)
                                        Expanded(
                                          child: _LiquidGlassNavItem(
                                            destination: widget.destinations[i],
                                            selected: i == activeIndex,
                                            proximity:
                                                (1.0 - (pillIdx - i).abs())
                                                    .clamp(0.0, 1.0),
                                            pressAmount:
                                                i == activeIndex ? press : 0.0,
                                            selectedColor: selectedColor,
                                            unselectedColor: unselectedColor,
                                            isDark: isDark,
                                            onSemanticTap: () {
                                              if (i != widget.selectedIndex) {
                                                _animatePillTo(
                                                  i.toDouble(),
                                                  isFlick: false,
                                                );
                                              }
                                              widget.onDestinationSelected(i);
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ActiveLiquidGlassPill extends StatelessWidget {
  const _ActiveLiquidGlassPill({
    required this.isDark,
    required this.highContrast,
    required this.pressAmount,
  });

  final bool isDark;
  final bool highContrast;
  final double pressAmount;

  @override
  Widget build(BuildContext context) {
    final topAlpha = isDark
        ? ui.lerpDouble(0.24, 0.34, pressAmount)!
        : ui.lerpDouble(highContrast ? 0.92 : 0.74, 0.88, pressAmount)!;
    final bottomAlpha = isDark
        ? ui.lerpDouble(0.11, 0.19, pressAmount)!
        : ui.lerpDouble(highContrast ? 0.80 : 0.48, 0.62, pressAmount)!;
    final rimAlpha = isDark
        ? ui.lerpDouble(0.36, 0.56, pressAmount)!
        : ui.lerpDouble(0.88, 1.0, pressAmount)!;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26.0),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: topAlpha),
            Colors.white.withValues(alpha: bottomAlpha),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: rimAlpha),
          width: isDark ? 0.9 : 1.0,
        ),
      ),
    );
  }
}

class _LiquidGlassNavItem extends StatelessWidget {
  const _LiquidGlassNavItem({
    required this.destination,
    required this.selected,
    required this.proximity,
    required this.pressAmount,
    required this.selectedColor,
    required this.unselectedColor,
    required this.isDark,
    required this.onSemanticTap,
  });

  final IosLiquidGlassDestination destination;
  final bool selected;
  final double proximity;
  final double pressAmount;
  final Color selectedColor;
  final Color unselectedColor;
  final bool isDark;
  final VoidCallback onSemanticTap;

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(unselectedColor, selectedColor, proximity)!;
    final iconScale = 1.0 + proximity * 0.06 + pressAmount * 0.05;

    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      onTap: onSemanticTap,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2.0, vertical: 6.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.scale(
                scale: iconScale,
                child: Icon(
                  selected ? destination.selectedIcon : destination.icon,
                  size: 22.0,
                  color: color,
                ),
              ),
              const SizedBox(height: 2.0),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  destination.label,
                  maxLines: 1,
                  softWrap: false,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 9.8,
                    height: 1.08,
                    letterSpacing: -0.1,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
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

class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter({
    required this.isDark,
    required this.highContrast,
    required this.radius,
  });

  final bool isDark;
  final bool highContrast;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.55),
      Radius.circular(radius),
    );
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = highContrast ? 1.35 : 1.1
      ..shader = LinearGradient(
        begin: const Alignment(-0.85, -1.0),
        end: const Alignment(0.85, 1.0),
        stops: const [0.0, 0.28, 0.55, 0.82, 1.0],
        colors: isDark
            ? const [
                Color(0x66FFFFFF),
                Color(0x28FFFFFF),
                Color(0x14FFFFFF),
                Color(0x26FFFFFF),
                Color(0x46FFFFFF),
              ]
            : const [
                Color(0xF2FFFFFF),
                Color(0x88FFFFFF),
                Color(0x42D4DCEB),
                Color(0x7AFFFFFF),
                Color(0xD8FFFFFF),
              ],
      ).createShader(rect);
    canvas.drawRRect(rrect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.highContrast != highContrast ||
      oldDelegate.radius != radius;
}
