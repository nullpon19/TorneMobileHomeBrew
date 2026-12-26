/// Reusable torne-inspired UI widgets (2-layer soft-shadow 3D buttons,
/// dark hanging tabs, jagged NEW starbursts, status icons, 8-dot thumbnail
/// spinner, double-rim dialogs, gold-bordered dropdowns, right-slide action
/// drawer, and sky-blue completion dialog).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/core.dart';
import 'app_typography.dart';
import 'torne_theme.dart';
import 'widgets.dart';

/// Shared 2-layer 3D bevel box matching `--btn-3d-bevel` + inset 2.5px surface.
class Torne3DBox extends StatelessWidget {
  const Torne3DBox({
    super.key,
    required this.child,
    this.borderRadius = 5.0,
    this.innerRadius = 3.0,
    this.width,
    this.height,
    this.padding = EdgeInsets.zero,
    this.focused = false,
  });

  final Widget child;
  final double borderRadius;
  final double innerRadius;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry padding;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: p.btn3dBevelGradient,
        boxShadow: focused
            ? [
                ...p.btn3dOuterShadows,
                BoxShadow(
                  color: p.focusAmber.withValues(alpha: 0.9),
                  blurRadius: 0,
                  spreadRadius: 2.2,
                ),
              ]
            : p.btn3dOuterShadows,
      ),
      padding: const EdgeInsets.all(2.5),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(innerRadius),
          gradient: p.btn3dSurfaceGradient,
          boxShadow: p.btn3dInnerShadows,
        ),
        padding: padding,
        child: child,
      ),
    );
  }
}

/// Interactive 2-layer 3D button with press scale and Fire TV D-pad focus ring.
class Torne3DButton extends StatefulWidget {
  const Torne3DButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.borderRadius = 5.0,
    this.innerRadius = 3.0,
    this.width,
    this.height = 34.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
    this.tooltip,
    this.focusNode,
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final double borderRadius;
  final double innerRadius;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry padding;
  final String? tooltip;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<Torne3DButton> createState() => _Torne3DButtonState();
}

class _Torne3DButtonState extends State<Torne3DButton> {
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final enabled = widget.onPressed != null;
    final radius = BorderRadius.circular(widget.borderRadius);
    Widget core = Builder(
      builder: (tapCtx) {
        void activate() {
          if (enabled) showTorneTapRing(tapCtx, borderRadius: radius);
          widget.onPressed?.call();
        }

        return FocusableActionDetector(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          enabled: enabled,
          onShowFocusHighlight: (v) {
            if (_focused != v) setState(() => _focused = v);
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
            SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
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
          child: MouseRegion(
            cursor: enabled
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
              onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
              onTapCancel: enabled
                  ? () => setState(() => _pressed = false)
                  : null,
              onTap: enabled ? activate : null,
              child: AnimatedScale(
                scale: _pressed ? 0.975 : 1.0,
                duration: const Duration(milliseconds: 90),
                child: Opacity(
                  opacity: enabled ? 1.0 : 0.55,
                  child: Torne3DBox(
                    width: widget.width,
                    height: widget.height,
                    borderRadius: widget.borderRadius,
                    innerRadius: widget.innerRadius,
                    padding: widget.padding,
                    focused: _focused,
                    child: DefaultTextStyle.merge(
                      style: appGothicTextStyle(
                        TextStyle(
                          color: p.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: Center(child: widget.child),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (widget.tooltip != null) {
      core = Tooltip(message: widget.tooltip!, child: core);
    }
    return core;
  }
}

/// Glossy dark (or bright silver-gray for subchannels) top-hanging tab.
class TorneDarkTab extends StatefulWidget {
  const TorneDarkTab({
    super.key,
    required this.child,
    this.onPressed,
    this.width,
    this.height = 56,
    this.padding = const EdgeInsets.symmetric(horizontal: 6),
    this.tooltip,
    this.focusNode,
    this.autofocus = false,
    this.isSubchannel = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final double? width;
  final double height;
  final EdgeInsetsGeometry padding;
  final String? tooltip;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool isSubchannel;

  @override
  State<TorneDarkTab> createState() => _TorneDarkTabState();
}

class _TorneDarkTabState extends State<TorneDarkTab> {
  bool _focused = false;
  bool _pressed = false;

  static const LinearGradient _subchannelLightGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.48, 0.52, 1.0],
    colors: [
      Color(0xFFC8CACF),
      Color(0xFFAFAFB6),
      Color(0xFF9B9DA5),
      Color(0xFF83868F),
    ],
  );

  static const LinearGradient _subchannelDarkGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.48, 0.52, 1.0],
    colors: [
      Color(0xFF7B7F89),
      Color(0xFF636772),
      Color(0xFF535762),
      Color(0xFF424650),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final Gradient tabGradient = widget.isSubchannel
        ? (p.isDark ? _subchannelDarkGradient : _subchannelLightGradient)
        : p.sortTabGradient;
    final Color tabBorder = widget.isSubchannel
        ? (p.isDark ? const Color(0xFFB5BAC6) : const Color(0xFFDCDDE2))
        : p.sortTabBorder;
    Widget box = Container(
      width: widget.width,
      height: widget.height,
      padding: widget.padding,
      decoration: BoxDecoration(
        gradient: tabGradient,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(7)),
        border: Border(
          left: BorderSide(color: tabBorder, width: 1.5),
          right: BorderSide(color: tabBorder, width: 1.5),
          bottom: BorderSide(color: tabBorder, width: 1.5),
        ),
        boxShadow: [
          const BoxShadow(
            color: Color(0x6B000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
          if (_focused)
            BoxShadow(
              color: p.focusAmber,
              blurRadius: 0,
              spreadRadius: 2.2,
            ),
        ],
      ),
      foregroundDecoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(7)),
        border: Border(
          top: BorderSide(color: Color(0x4DFFFFFF), width: 1.0),
        ),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: p.sortTabText,
          shadows: const [
            Shadow(color: Color(0xA6000000), offset: Offset(0, 1), blurRadius: 1),
          ],
        ),
        child: widget.child,
      ),
    );

    if (widget.onPressed != null) {
      final innerBox = box;
      void activate() {
        // Explicit spec: dark hanging tabs (Sort / Back) NEVER spawn a tap ring.
        widget.onPressed?.call();
      }

      box = FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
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
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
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
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: activate,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              transform: Matrix4.translationValues(0, _pressed ? 1.0 : 0.0, 0),
              child: innerBox,
            ),
          ),
        ),
      );
    }

    if (widget.tooltip != null) {
      box = Tooltip(message: widget.tooltip!, child: box);
    }
    return box;
  }
}

/// Gold hanging filter-reset tab (`48×56`) that slides in when any filter is active.
class TorneGoldFilterTab extends StatefulWidget {
  const TorneGoldFilterTab({
    super.key,
    required this.visible,
    required this.onPressed,
    this.focusNode,
  });

  final bool visible;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  State<TorneGoldFilterTab> createState() => _TorneGoldFilterTabState();
}

class _TorneGoldFilterTabState extends State<TorneGoldFilterTab> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    const tabRadius = BorderRadius.vertical(bottom: Radius.circular(7));
    return IgnorePointer(
      ignoring: !widget.visible,
      child: AnimatedSlide(
        offset: widget.visible ? Offset.zero : const Offset(0, -1.08),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 180),
          child: Builder(
            builder: (tapCtx) {
              void activate() {
                if (!widget.visible) return;
                showTorneTapRing(tapCtx, borderRadius: tabRadius);
                widget.onPressed();
              }

              return FocusableActionDetector(
                focusNode: widget.focusNode,
                enabled: widget.visible,
                onShowFocusHighlight: (v) {
                  if (_focused != v) setState(() => _focused = v);
                },
                shortcuts: const <ShortcutActivator, Intent>{
                  SingleActivator(
                    LogicalKeyboardKey.select,
                    includeRepeats: false,
                  ): ActivateIntent(),
                  SingleActivator(
                    LogicalKeyboardKey.enter,
                    includeRepeats: false,
                  ): ActivateIntent(),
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
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: activate,
                    child: Tooltip(
                      message: '検索条件設定を開く',
                      child: Container(
                        width: 54,
                        height: 56,
                        padding: const EdgeInsets.fromLTRB(3, 6, 3, 5),
                        decoration: BoxDecoration(
                          gradient: p.filterTabGradient,
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(7),
                          ),
                          border: Border(
                            left: BorderSide(color: p.sortTabBorder, width: 1.5),
                            right: BorderSide(color: p.sortTabBorder, width: 1.5),
                            bottom: BorderSide(color: p.sortTabBorder, width: 1.5),
                          ),
                          boxShadow: [
                            const BoxShadow(
                              color: Color(0x5C000000),
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                            if (_focused)
                              BoxShadow(
                                color: p.focusAmber,
                                blurRadius: 0,
                                spreadRadius: 2.2,
                              ),
                          ],
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            const Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: Colors.white,
                              shadows: [
                                Shadow(
                                  color: Color(0x66000000),
                                  offset: Offset(0, 1),
                                  blurRadius: 1,
                                ),
                              ],
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '絞り込み',
                                maxLines: 1,
                                softWrap: false,
                                style: appGothicTextStyle(
                                  const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    height: 1.1,
                                    shadows: [
                                      Shadow(
                                        color: Color(0x73000000),
                                        offset: Offset(0, 1),
                                        blurRadius: 1,
                                      ),
                                    ],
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
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Concave circular selection check button (`21×21`, gray off / pink glossy on).
class TorneCircleCheck extends StatelessWidget {
  const TorneCircleCheck({
    super.key,
    required this.checked,
    this.onTap,
    this.size = 21,
    this.highlighted = false,
  });

  final bool checked;
  final VoidCallback? onTap;
  final double size;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final checkColor = checked
        ? Colors.white
        : (p.isDark ? const Color(0xFF9399A8) : const Color(0xFF9B9EA5));

    Widget disc = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: checked ? Colors.white : p.checkOffBorder,
          width: 1.6,
        ),
        gradient: checked ? null : p.checkOffGradient,
        boxShadow: [
          if (checked) ...[
            const BoxShadow(color: Color(0x7AB01676), spreadRadius: 1.0),
            const BoxShadow(
              color: Color(0x8CC4147E),
              blurRadius: 4.0,
              offset: Offset(0, 1.5),
            ),
          ] else if (p.isDark) ...const [
            BoxShadow(color: Color(0xBF000000), blurRadius: 2.5),
            BoxShadow(
              color: Color(0x85000000),
              blurRadius: 3.0,
              offset: Offset(0, 1.5),
            ),
          ] else ...const [
            BoxShadow(color: Color(0x6B000000), blurRadius: 2.0),
            BoxShadow(
              color: Color(0x3D000000),
              blurRadius: 3.0,
              offset: Offset(0, 1.5),
            ),
          ],
          if (highlighted)
            BoxShadow(color: p.focusAmber, blurRadius: 0, spreadRadius: 2.5),
        ],
      ),
      child: ClipOval(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (checked)
              DecoratedBox(decoration: BoxDecoration(gradient: p.checkOnGradient))
            else
              // Subtle concave shadow lip
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(0.35, 0.45),
                    radius: 0.9,
                    colors: [
                      Colors.white.withValues(alpha: p.isDark ? 0.05 : 0.22),
                      Colors.black.withValues(alpha: p.isDark ? 0.42 : 0.14),
                    ],
                  ),
                ),
              ),
            Center(
              child: AnimatedScale(
                scale: checked ? 1.0 : 0.88,
                duration: const Duration(milliseconds: 160),
                curve: const Cubic(0.34, 1.56, 0.64, 1.0),
                child: Icon(
                  Icons.check_rounded,
                  size: size * 0.62,
                  color: checkColor,
                  shadows: [
                    Shadow(
                      color: checked
                          ? const Color(0x99780041)
                          : (p.isDark
                                ? const Color(0xA6000000)
                                : const Color(0xC7FFFFFF)),
                      offset: Offset(0, checked ? 1.0 : 0.8),
                      blurRadius: checked ? 1.0 : 0,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    disc = AnimatedScale(
      scale: checked ? 1.03 : 1.0,
      duration: const Duration(milliseconds: 140),
      curve: const Cubic(0.34, 1.56, 0.64, 1.0),
      child: disc,
    );

    if (onTap != null) {
      final innerDisc = disc;
      disc = Builder(
        builder: (tapCtx) => MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              showTorneTapRing(
                tapCtx,
                borderRadius: BorderRadius.circular(999),
              );
              onTap!();
            },
            child: innerDisc,
          ),
        ),
      );
    }
    return disc;
  }
}

/// Official torne 3D glossy square checkbox (`28×28` outer, `20×20` inner square).
/// Unchecked has a bottom-center circular radial highlight with NO check icon.
class TorneSquareCheck extends StatelessWidget {
  const TorneSquareCheck({
    super.key,
    required this.checked,
    this.size = 28,
  });

  final bool checked;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final innerSize = size * (20 / 28);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        gradient: p.isDark
            ? null
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFFFFF), Color(0xFFF1F2F5)],
              ),
        color: p.isDark ? const Color(0xFF272B34) : null,
        boxShadow: p.isDark
            ? const [
                BoxShadow(color: Color(0x99000000), blurRadius: 2.5),
                BoxShadow(
                  color: Color(0x73000000),
                  blurRadius: 3.0,
                  offset: Offset(0, 1.5),
                ),
              ]
            : const [
                BoxShadow(color: Color(0x47000000), blurRadius: 2.5),
                BoxShadow(
                  color: Color(0x24000000),
                  blurRadius: 3.0,
                  offset: Offset(0, 1.5),
                ),
              ],
      ),
      child: Center(
        child: AnimatedScale(
          scale: checked ? 1.04 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: const Cubic(0.34, 1.56, 0.64, 1.0),
          child: Container(
            width: innerSize,
            height: innerSize,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              gradient: checked
                  ? const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.0, 0.36, 0.76, 1.0],
                      colors: [
                        Color(0xFFFFBAE8),
                        Color(0xFFFF5BC0),
                        Color(0xFFDC1E98),
                        Color(0xFFB8127D),
                      ],
                    )
                  : (p.isDark
                        ? const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.0, 0.48, 1.0],
                            colors: [
                              Color(0xFF3C404D),
                              Color(0xFF2E323D),
                              Color(0xFF22252E),
                            ],
                          )
                        : const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.0, 0.46, 1.0],
                            colors: [
                              Color(0xFFC6C8CE),
                              Color(0xFFB5B7BE),
                              Color(0xFFA6A9B1),
                            ],
                          )),
              boxShadow: checked
                  ? const [
                      BoxShadow(color: Color(0x7AB41478), blurRadius: 1.5),
                    ]
                  : const [
                      BoxShadow(color: Color(0x38000000), blurRadius: 1.2),
                    ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedOpacity(
                    opacity: checked ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 120),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0, 0.76),
                          radius: 0.72,
                          colors: [
                            Colors.white.withValues(alpha: p.isDark ? 0.36 : 0.85),
                            Colors.white.withValues(alpha: p.isDark ? 0.14 : 0.36),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.45, 0.82],
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: AnimatedOpacity(
                      opacity: checked ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 120),
                      child: AnimatedScale(
                        scale: checked ? 1.0 : 0.55,
                        duration: const Duration(milliseconds: 160),
                        curve: const Cubic(0.34, 1.56, 0.64, 1.0),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: Colors.white,
                          shadows: [
                            Shadow(
                              color: Color(0x8C780037),
                              offset: Offset(0, 1),
                              blurRadius: 1,
                            ),
                          ],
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
    );
  }
}

/// Three NEW badge states matching official torne.
enum TorneNewBadgeKind {
  /// Watched or not marked NEW.
  none,

  /// Red/orange jagged starburst for recent unwatched recordings (<= 14 days).
  recent,

  /// Cyan-purple jagged starburst for older unwatched recordings (> 14 days).
  unwatched,
}

/// Resolves [TorneNewBadgeKind] for a single [RecordedTitle] using real XSRS data.
/// When [previouslySeen] is supplied, first-seen unwatched titles return
/// [TorneNewBadgeKind.recent] (red) and 2nd+ visits return
/// [TorneNewBadgeKind.unwatched] (cyan-purple), matching the HTML specification.
TorneNewBadgeKind resolveTitleNewBadgeKind(
  RecordedTitle title, {
  DateTime? now,
  bool? previouslySeen,
}) {
  if (!title.newFlag) return TorneNewBadgeKind.none;
  if (previouslySeen != null) {
    return previouslySeen
        ? TorneNewBadgeKind.unwatched
        : TorneNewBadgeKind.recent;
  }
  final start = title.scheduledStart;
  if (start == null) return TorneNewBadgeKind.recent;
  final age = (now ?? DateTime.now()).difference(start);
  return age.inDays <= 14
      ? TorneNewBadgeKind.recent
      : TorneNewBadgeKind.unwatched;
}

/// Resolves [TorneNewBadgeKind] for a series folder: recent if any child is recent.
TorneNewBadgeKind resolveFolderNewBadgeKind(
  Iterable<RecordedTitle> children, {
  DateTime? now,
  bool Function(RecordedTitle child)? isPreviouslySeen,
}) {
  var hasUnwatched = false;
  final refNow = now ?? DateTime.now();
  for (final child in children) {
    final kind = resolveTitleNewBadgeKind(
      child,
      now: refNow,
      previouslySeen: isPreviouslySeen?.call(child),
    );
    if (kind == TorneNewBadgeKind.recent) return TorneNewBadgeKind.recent;
    if (kind == TorneNewBadgeKind.unwatched) hasUnwatched = true;
  }
  return hasUnwatched ? TorneNewBadgeKind.unwatched : TorneNewBadgeKind.none;
}

/// 26-point jagged starburst NEW badge (`26×26`).
class TorneNewBadge extends StatelessWidget {
  const TorneNewBadge({
    super.key,
    required this.kind,
    this.size = 26,
  });

  final TorneNewBadgeKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (kind == TorneNewBadgeKind.none) return const SizedBox.shrink();
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _TorneNewBadgePainter(isRecent: kind == TorneNewBadgeKind.recent),
      ),
    );
  }
}

class _TorneNewBadgePainter extends CustomPainter {
  const _TorneNewBadgePainter({required this.isRecent});

  final bool isRecent;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final outerR = size.width * (18.5 / 40.0);
    final innerR = size.width * (15.5 / 40.0);
    const spikes = 26;
    final path = Path();
    for (var i = 0; i < spikes * 2; i++) {
      final r = i.isEven ? outerR : innerR;
      final angle = (math.pi * i) / spikes - math.pi / 2;
      final x = cx + r * math.cos(angle);
      final y = cy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    // Subtle shadow matching prototype drop-shadow
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x6E000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
    );

    final rect = Offset.zero & size;
    final gradient = isRecent
        ? const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.0, 0.52, 1.0],
            colors: [Color(0xFFFF8A73), Color(0xFFE54837), Color(0xFFA82319)],
          )
        : const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.0, 0.36, 0.52, 0.72, 1.0],
            colors: [
              Color(0xFF9CF2FF),
              Color(0xFF7CDBFA),
              Color(0xFF98C4FC),
              Color(0xFFD47EF9),
              Color(0xFFE874FE),
            ],
          );

    canvas.drawPath(path, Paint()..shader = gradient.createShader(rect));

    final tp = TextPainter(
      text: TextSpan(
        text: 'NEW',
        style: TextStyle(
          color: Colors.white,
          fontFamily: appBaseFontFamily,
          fontFamilyFallback: appBaseFontFallback,
          fontSize: size.width * (9.5 / 40.0),
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          shadows: [
            Shadow(
              color: isRecent
                  ? const Color(0xFF7C1811)
                  : const Color(0xFF7846B8),
              offset: const Offset(0, 0.8),
              blurRadius: 1,
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    tp.paint(
      canvas,
      Offset(cx - tp.width / 2, cy - tp.height / 2 + 0.3),
    );
  }

  @override
  bool shouldRepaint(_TorneNewBadgePainter old) => old.isRecent != isRecent;
}

/// Keyhole padlock icon matching prototype `#9a9c9f`, with optional debossed
/// recessed shading (unlocked history icon) or crisp dark halo drop-shadow
/// (protected white history icon readable on light dropdown backgrounds).
class TorneLockIcon extends StatelessWidget {
  const TorneLockIcon({
    super.key,
    this.color = const Color(0xFF9A9C9F),
    this.width = 14,
    this.height = 15,
    this.debossed = false,
    this.whiteDropShadow = false,
  });

  final Color color;
  final double width;
  final double height;
  final bool debossed;
  final bool whiteDropShadow;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _TorneLockPainter(
          color: color,
          debossed: debossed,
          whiteDropShadow: whiteDropShadow,
        ),
      ),
    );
  }
}

class _TorneLockPainter extends CustomPainter {
  const _TorneLockPainter({
    required this.color,
    this.debossed = false,
    this.whiteDropShadow = false,
  });
  final Color color;
  final bool debossed;
  final bool whiteDropShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    final body = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(4.5, 10, 15, 12),
          const Radius.circular(2),
        ),
      );
    final shackle = Path()
      ..addArc(const Rect.fromLTWH(7.5, 2.7, 9, 9), math.pi, math.pi)
      ..moveTo(7.5, 7.2)
      ..lineTo(7.5, 10.5)
      ..moveTo(16.5, 7.2)
      ..lineTo(16.5, 10.5);

    final keyhole = Path()
      ..addOval(const Rect.fromLTWH(10.4, 13.3, 3.2, 3.2))
      ..moveTo(12, 15.8)
      ..lineTo(13.2, 19.6)
      ..lineTo(10.8, 19.6)
      ..close();

    final composite = Path.combine(PathOperation.difference, body, keyhole);

    if (whiteDropShadow) {
      // Crisp dark halo matching CSS `drop-shadow(0 0 0.7px rgba(0,0,0,0.42))
      // drop-shadow(0 0.6px 1px rgba(0,0,0,0.24))` so white lock stays clear on light bg.
      final haloFill = Paint()
        ..color = const Color(0x75000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.15);
      final haloStroke = Paint()
        ..color = const Color(0x75000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.15);
      canvas.save();
      canvas.translate(0, 0.55);
      canvas.drawPath(shackle, haloStroke);
      canvas.drawPath(composite, haloFill);
      canvas.restore();
    } else if (debossed) {
      // Lower white highlight rim + top inner shadow edge for recessed gray lock.
      final rimStroke = Paint()
        ..color = const Color(0xCCFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      canvas.save();
      canvas.translate(0, 0.9);
      canvas.drawPath(shackle, rimStroke);
      canvas.drawPath(composite, Paint()..color = const Color(0xCCFFFFFF));
      canvas.restore();

      final topShadeStroke = Paint()
        ..color = const Color(0x45000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      canvas.save();
      canvas.translate(0, -0.55);
      canvas.drawPath(shackle, topShadeStroke);
      canvas.drawPath(composite, Paint()..color = const Color(0x45000000));
      canvas.restore();
    }

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(shackle, strokePaint);
    canvas.drawPath(composite, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TorneLockPainter old) =>
      old.color != color ||
      old.debossed != debossed ||
      old.whiteDropShadow != whiteDropShadow;
}

/// Upright curved nasne chassis silhouette with centered white unit digit (`1`, `2`, ...).
class TorneNasneIcon extends StatelessWidget {
  const TorneNasneIcon({
    super.key,
    required this.unitNumber,
    this.color = const Color(0xFF9A9C9F),
    this.width = 14,
    this.height = 16,
  });

  final int unitNumber;
  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _TorneNasnePainter(color: color, unitNumber: unitNumber),
      ),
    );
  }
}

class _TorneNasnePainter extends CustomPainter {
  const _TorneNasnePainter({required this.color, required this.unitNumber});
  final Color color;
  final int unitNumber;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 18.0;
    final sy = size.height / 20.0;
    canvas.save();
    canvas.scale(sx, sy);

    final topCap = Path()
      ..moveTo(2.6, 7.3)
      ..cubicTo(4.8, 3.5, 9.1, 1.5, 14.0, 1.8)
      ..cubicTo(11.9, 4.9, 7.8, 7.0, 2.6, 7.3)
      ..close();

    final slab = Path()
      ..moveTo(2.2, 9.1)
      ..cubicTo(7.4, 8.6, 11.8, 6.4, 15.2, 3.1)
      ..lineTo(15.2, 13.1)
      ..cubicTo(11.8, 16.4, 7.4, 18.6, 2.2, 19.0)
      ..close();

    final paint = Paint()..color = color;
    canvas.drawPath(topCap, paint);
    canvas.drawPath(slab, paint);

    final tp = TextPainter(
      text: TextSpan(
        text: '$unitNumber',
        style: const TextStyle(
          color: Colors.white,
          fontFamily: appRoundedFontFamily,
          fontFamilyFallback: appRoundedFontFallback,
          fontSize: 8.4,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    tp.paint(canvas, Offset(8.8 - tp.width / 2, 12.2 - tp.height / 2));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TorneNasnePainter old) =>
      old.color != color || old.unitNumber != unitNumber;
}

/// Hollow back card + filled front card icon displaying remaining dubbing count.
class TorneCopyIcon extends StatelessWidget {
  const TorneCopyIcon({
    super.key,
    required this.copyLeft,
    this.color = const Color(0xFF9A9C9F),
    this.width = 16,
    this.height = 15,
  });

  final int copyLeft;
  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _TorneCopyPainter(color: color, copyLeft: copyLeft),
      ),
    );
  }
}

class _TorneCopyPainter extends CustomPainter {
  const _TorneCopyPainter({required this.color, required this.copyLeft});
  final Color color;
  final int copyLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 20.0;
    final sy = size.height / 18.0;
    canvas.save();
    canvas.scale(sx, sy);

    final backRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(6.5, 1.4, 11.6, 11.6),
      const Radius.circular(1.2),
    );
    canvas.drawRRect(
      backRect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65,
    );

    final frontRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(1.8, 4.6, 12.2, 12.2),
      const Radius.circular(1.2),
    );
    canvas.drawRRect(frontRect, Paint()..color = color);

    final label = copyLeft > 99 ? '∞' : '$copyLeft';
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white,
          fontFamily: appRoundedFontFamily,
          fontFamilyFallback: appRoundedFontFallback,
          fontSize: label.length > 1 ? 7.2 : 8.8,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    tp.paint(canvas, Offset(7.9 - tp.width / 2, 10.7 - tp.height / 2));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TorneCopyPainter old) =>
      old.color != color || old.copyLeft != copyLeft;
}

/// Official torne circular thumbnail loader: dark glossy disc + 8 clockwise
/// orbiting rainbow comet dots (`900ms` per revolution).
class TorneThumbSpinner extends StatefulWidget {
  const TorneThumbSpinner({super.key});

  @override
  State<TorneThumbSpinner> createState() => _TorneThumbSpinnerState();
}

class _TorneThumbSpinnerState extends State<TorneThumbSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.0, -0.04),
          radius: 0.9,
          stops: [0.0, 0.58, 1.0],
          colors: [Color(0xFF54565C), Color(0xFF46484E), Color(0xFF36383E)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Top gloss sheen
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.32, -0.64),
                radius: 0.85,
                colors: [
                  Colors.white.withValues(alpha: 0.24),
                  Colors.white.withValues(alpha: 0.06),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.44, 0.56],
              ),
            ),
          ),
          RotationTransition(
            turns: _controller,
            child: CustomPaint(painter: _TorneSpinnerDotsPainter()),
          ),
        ],
      ),
    );
  }
}

class _TorneSpinnerDotsPainter extends CustomPainter {
  static const _dots = <({double dx, double dy, double r, Color color, double alpha})>[
    (dx: 32.2, dy: 20.0, r: 3.1, color: Color(0xFF56E868), alpha: 1.0),
    (dx: 28.6, dy: 28.6, r: 3.2, color: Color(0xFFD2F854), alpha: 1.0),
    (dx: 20.0, dy: 32.2, r: 2.9, color: Color(0xFFF5CF48), alpha: 0.96),
    (dx: 11.4, dy: 28.6, r: 2.3, color: Color(0xFFD89852), alpha: 0.68),
    (dx: 7.8, dy: 20.0, r: 1.6, color: Color(0xFFA88E96), alpha: 0.34),
    (dx: 11.4, dy: 11.4, r: 2.0, color: Color(0xFF9C6EC4), alpha: 0.54),
    (dx: 20.0, dy: 7.8, r: 2.4, color: Color(0xFF5D7CE0), alpha: 0.76),
    (dx: 28.6, dy: 11.4, r: 2.8, color: Color(0xFF45D6C6), alpha: 0.92),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 40.0;
    final sy = size.height / 40.0;
    final scale = math.min(sx, sy);
    final ox = (size.width - 40.0 * scale) / 2;
    final oy = (size.height - 40.0 * scale) / 2;

    for (final d in _dots) {
      canvas.drawCircle(
        Offset(ox + d.dx * scale, oy + d.dy * scale),
        d.r * scale * 0.82,
        Paint()..color = d.color.withValues(alpha: d.alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Concave debossed circular pager dots with glowing blue active indicator.
class TorneDebossedPageDots extends StatelessWidget {
  const TorneDebossedPageDots({
    super.key,
    required this.count,
    required this.currentIndex,
    this.onSelect,
  });

  final int count;
  final int currentIndex;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(count, (i) {
        return _TornePageDot(
          active: i == currentIndex,
          onSelect: onSelect != null ? () => onSelect!(i) : null,
        );
      }),
    );
  }
}

class _TornePageDot extends StatefulWidget {
  const _TornePageDot({required this.active, this.onSelect});

  final bool active;
  final VoidCallback? onSelect;

  @override
  State<_TornePageDot> createState() => _TornePageDotState();
}

class _TornePageDotState extends State<_TornePageDot> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final dot = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 8,
      height: 8,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: widget.active
            ? const RadialGradient(
                center: Alignment(0.36, 0.44),
                radius: 0.9,
                stops: [0.0, 0.52, 1.0],
                colors: [
                  Color(0xFF86C2FF),
                  Color(0xFF4880E8),
                  Color(0xFF214394),
                ],
              )
            : RadialGradient(
                center: const Alignment(0.36, 0.44),
                radius: 0.9,
                stops: const [0.0, 0.56, 1.0],
                colors: p.isDark
                    ? const [
                        Color(0xFF595F6E),
                        Color(0xFF3D424E),
                        Color(0xFF242831),
                      ]
                    : const [
                        Color(0xFFDCDFE5),
                        Color(0xFFAEB2BA),
                        Color(0xFF82868F),
                      ],
              ),
        boxShadow: [
          BoxShadow(
            color: p.isDark
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.85),
            offset: const Offset(0, 1),
          ),
          if (_focused)
            BoxShadow(color: p.focusAmber, blurRadius: 0, spreadRadius: 2.0),
        ],
      ),
    );
    if (widget.onSelect == null) return dot;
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
            widget.onSelect!();
            return null;
          },
        ),
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onSelect,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: dot,
          ),
        ),
      ),
    );
  }
}

/// Circular frosted close/back button rendered at the bottom-left of torne modals,
/// drawers, and search screens (`backdrop-filter: blur(4px)`).
class TorneCloseFab extends StatefulWidget {
  const TorneCloseFab({
    super.key,
    required this.onPressed,
    this.tooltip = '閉じる',
    this.icon = Icons.close_rounded,
    this.iconSize = 22,
    this.focusNode,
  });

  final VoidCallback onPressed;
  final String tooltip;
  final IconData icon;
  final double iconSize;
  final FocusNode? focusNode;

  @override
  State<TorneCloseFab> createState() => _TorneCloseFabState();
}

class _TorneCloseFabState extends State<TorneCloseFab> {
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return FocusableActionDetector(
      focusNode: widget.focusNode,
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
            widget.onPressed();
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
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onPressed,
            child: AnimatedScale(
              scale: _pressed ? 0.94 : 1.0,
              duration: const Duration(milliseconds: 90),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _focused ? p.focusAmber : const Color(0xD9FFFFFF),
                    width: _focused ? 2.5 : 1.5,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x59000000),
                      blurRadius: 10,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                    child: Container(
                      color: p.isDark
                          ? const Color(0xB8525866)
                          : const Color(0xB8AFB2B8),
                      alignment: Alignment.center,
                      child: Icon(
                        widget.icon,
                        color: Colors.white,
                        size: widget.iconSize,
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
  }
}

/// Overhanging glossy circular badge used on reserved/recording EPG modals.
/// - Scheduled (`isRecording == false`): red glossy circle with white 12-to-3 clock hands.
/// - Actively recording (`isRecording == true`): white glossy circle with red center REC dot.
class TorneReservedCornerBadge extends StatelessWidget {
  const TorneReservedCornerBadge({
    super.key,
    this.size = 24,
    this.isRecording = false,
  });

  final double size;
  final bool isRecording;

  @override
  Widget build(BuildContext context) {
    if (isRecording) {
      final dotSize = size * 0.44;
      return IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFD8D4CC), width: 1.1),
            gradient: const RadialGradient(
              center: Alignment(-0.25, -0.45),
              radius: 0.95,
              stops: [0.0, 0.58, 1.0],
              colors: [Color(0xFFFFFFFF), Color(0xFFF3F1EC), Color(0xFFDFDDD6)],
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x52000000),
                blurRadius: 5,
                offset: Offset(0, 2),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Container(
            width: dotSize,
            height: dotSize,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                center: Alignment(-0.25, -0.35),
                radius: 0.85,
                stops: [0.0, 0.48, 1.0],
                colors: [
                  Color(0xFFFFA06A),
                  Color(0xFFF04632),
                  Color(0xFFC52118),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 1.8),
          gradient: const RadialGradient(
            center: Alignment(-0.28, -0.52),
            radius: 0.92,
            stops: [0.0, 0.52, 1.0],
            colors: [Color(0xFFFF8C76), Color(0xFFEA3528), Color(0xFFB5150D)],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x5C000000),
              blurRadius: 5,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: CustomPaint(painter: _TorneClockHandsPainter()),
      ),
    );
  }
}

class _TorneClockHandsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final handPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = (size.width * 0.11).clamp(1.6, 2.8)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(c, Offset(c.dx, c.dy - size.height * 0.28), handPaint);
    canvas.drawLine(
      c,
      Offset(c.dx + size.width * 0.24, c.dy + size.height * 0.06),
      handPaint,
    );
    canvas.drawCircle(
      c,
      (size.width * 0.075).clamp(1.2, 2.0),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Compact outline quality badge (`3倍` or `DR`) shown in reserved EPG card headers.
class TorneReserveModeBadge extends StatelessWidget {
  const TorneReserveModeBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Container(
      height: 15,
      padding: const EdgeInsets.symmetric(horizontal: 3.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(2),
        border: Border.all(
          color: p.isDark ? const Color(0xFF6B7280) : const Color(0xFF9A9C9F),
        ),
      ),
      child: Center(
        child: Text(
          label,
          style: appDateTimeTextStyle(
            TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: p.isDark ? const Color(0xFF9CA3AF) : const Color(0xFF7C7F86),
              height: 1.0,
            ),
          ),
        ),
      ),
    );
  }
}

/// Torne double-rim beveled modal dialog (`2.5px` bevel, `8px` radius,
/// optional overhanging red reserved clock badge, and optional bottom-left `✕` FAB).
class TorneDoubleRimDialog extends StatelessWidget {
  const TorneDoubleRimDialog({
    super.key,
    required this.child,
    this.maxWidth = 312,
    this.maxHeight,
    this.padding = const EdgeInsets.fromLTRB(11, 10, 11, 11),
    this.showReservedClockBadge = false,
    this.isRecordingBadge = false,
  });

  final Widget child;
  final double maxWidth;
  final double? maxHeight;
  final EdgeInsetsGeometry padding;
  final bool showReservedClockBadge;
  final bool isRecordingBadge;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    Widget box = Container(
      constraints: BoxConstraints(
        maxWidth: maxWidth,
        maxHeight: maxHeight ?? double.infinity,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: p.modalBevelGradient,
        boxShadow: p.modalShadows,
      ),
      padding: const EdgeInsets.all(2.5),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5.8),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5.8),
            gradient: p.modalBgGradient,
            border: Border.all(
              color: p.isDark
                  ? const Color(0x7A000000)
                  : const Color(0x2B000000),
              width: 0.9,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: p.isDark ? 0.34 : 0.12),
                blurRadius: 5,
                spreadRadius: -1,
              ),
            ],
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5.8),
            border: Border.all(
              color: Colors.black.withValues(alpha: p.isDark ? 0.42 : 0.11),
              width: 1.4,
            ),
          ),
          padding: padding,
          child: DefaultTextStyle.merge(
            style: TextStyle(color: p.textPrimary),
            child: child,
          ),
        ),
      ),
    );

    if (showReservedClockBadge) {
      box = Stack(
        clipBehavior: Clip.none,
        children: [
          box,
          Positioned(
            top: -10,
            right: -10,
            child: TorneReservedCornerBadge(isRecording: isRecordingBadge),
          ),
        ],
      );
    }

    return box;
  }
}

/// Continuously rotating rainbow glowing cell overlay container for EPG modals & right drawer.
class TorneEpgRainbowFocusBox extends StatefulWidget {
  const TorneEpgRainbowFocusBox({
    super.key,
    required this.child,
    this.borderRadius = 3,
  });

  final Widget child;
  final double borderRadius;

  @override
  State<TorneEpgRainbowFocusBox> createState() =>
      _TorneEpgRainbowFocusBoxState();
}

class _TorneEpgRainbowFocusBoxState extends State<TorneEpgRainbowFocusBox>
    with TickerProviderStateMixin {
  static const List<Color> _rainbowColors = <Color>[
    Color(0xFFFF5F87),
    Color(0xFFFFB347),
    Color(0xFF6BE85A),
    Color(0xFF45D6FF),
    Color(0xFF9B72FF),
    Color(0xFFFF5ED4),
    Color(0xFFFF5F87),
  ];

  static const List<double> _rainbowStops = <double>[
    0.0,
    0.17,
    0.34,
    0.52,
    0.70,
    0.86,
    1.0,
  ];

  late final AnimationController _spinController;
  late final AnimationController _enterController;
  late final Animation<double> _enterCurve;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _enterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    )..forward();
    _enterCurve = CurvedAnimation(
      parent: _enterController,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnim) {
      if (_spinController.isAnimating) _spinController.stop();
    } else if (!_spinController.isAnimating) {
      _spinController.repeat();
    }
  }

  @override
  void dispose() {
    _spinController.dispose();
    _enterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final innerChild = ClipRRect(
      borderRadius: BorderRadius.circular(
        math.max(1.0, widget.borderRadius - 1.5),
      ),
      child: widget.child,
    );
    final rotatingBox = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _spinController,
        child: innerChild,
        builder: (_, child) => Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: SweepGradient(
              colors: _rainbowColors,
              stops: _rainbowStops,
              transform: GradientRotation(
                _spinController.value * math.pi * 2.0,
              ),
            ),
            boxShadow: const [
              BoxShadow(color: Color(0x8CFF6EC3), blurRadius: 8),
              BoxShadow(
                color: Color(0x4D000000),
                blurRadius: 16,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _enterCurve,
      child: rotatingBox,
      builder: (_, child) {
        final t = _enterCurve.value;
        return Opacity(
          opacity: (0.4 + 0.6 * t).clamp(0.0, 1.0),
          child: Transform.scale(scale: 0.97 + 0.03 * t, child: child),
        );
      },
    );
  }
}

/// Lightweight rotating rainbow outline painted solely as a foreground stroke
/// over a focused EPG cell (no blur shadow or ClipRRect re-compositing so Fire
/// TV Stick 3rd Gen stays smoothly at 60fps while mirroring the selection box).
class TorneEpgRainbowFocusOutline extends StatefulWidget {
  const TorneEpgRainbowFocusOutline({
    super.key,
    required this.child,
    this.borderRadius = 1.5,
    this.strokeWidth = 2.6,
  });

  final Widget child;
  final double borderRadius;
  final double strokeWidth;

  @override
  State<TorneEpgRainbowFocusOutline> createState() =>
      _TorneEpgRainbowFocusOutlineState();
}

class _TorneEpgRainbowFocusOutlineState
    extends State<TorneEpgRainbowFocusOutline>
    with SingleTickerProviderStateMixin {
  static const List<Color> _rainbowColors = <Color>[
    Color(0xFFFF5F87),
    Color(0xFFFFB347),
    Color(0xFF6BE85A),
    Color(0xFF45D6FF),
    Color(0xFF9B72FF),
    Color(0xFFFF5ED4),
    Color(0xFFFF5F87),
  ];

  static const List<double> _rainbowStops = <double>[
    0.0,
    0.17,
    0.34,
    0.52,
    0.70,
    0.86,
    1.0,
  ];

  late final AnimationController _spinController;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnim) {
      if (_spinController.isAnimating) _spinController.stop();
    } else if (!_spinController.isAnimating) {
      _spinController.repeat();
    }
  }

  @override
  void dispose() {
    _spinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        foregroundPainter: _TorneRainbowOutlinePainter(
          animation: _spinController,
          colors: _rainbowColors,
          stops: _rainbowStops,
          borderRadius: widget.borderRadius,
          strokeWidth: widget.strokeWidth,
        ),
        child: widget.child,
      ),
    );
  }
}

class _TorneRainbowOutlinePainter extends CustomPainter {
  _TorneRainbowOutlinePainter({
    required this.animation,
    required this.colors,
    required this.stops,
    required this.borderRadius,
    required this.strokeWidth,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final List<Color> colors;
  final List<double> stops;
  final double borderRadius;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final sw = math.min(
      strokeWidth,
      math.max(1.4, math.min(size.width, size.height) * 0.45),
    );
    final rect = (Offset.zero & size).deflate(sw * 0.5);
    if (rect.width <= 0 || rect.height <= 0) return;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(borderRadius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = sw
      ..shader = SweepGradient(
        colors: colors,
        stops: stops,
        transform: GradientRotation(animation.value * math.pi * 2.0),
      ).createShader(Offset.zero & size);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _TorneRainbowOutlinePainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Pill-shaped gray-gradient callout bubble with a centered bottom (or flipped
/// top) triangular pointer, displayed above ultra-short hidden EPG cells when
/// navigated by remote or keyboard.
class TorneEpgShortTileTooltip extends StatelessWidget {
  const TorneEpgShortTileTooltip({
    super.key,
    required this.child,
    required this.isDark,
    this.tailCenterXFraction = 0.5,
    this.pointUp = false,
  });

  final Widget child;
  final bool isDark;
  final double tailCenterXFraction;
  final bool pointUp;

  static const double tailHeight = 7.0;
  static const double tailHalfWidth = 6.5;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _TornePillTooltipPainter(
        isDark: isDark,
        tailCenterXFraction: tailCenterXFraction,
        pointUp: pointUp,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          11.0,
          (pointUp ? tailHeight : 0.0) + 6.0,
          12.0,
          (pointUp ? 0.0 : tailHeight) + 6.0,
        ),
        child: child,
      ),
    );
  }
}

class _TornePillTooltipPainter extends CustomPainter {
  const _TornePillTooltipPainter({
    required this.isDark,
    required this.tailCenterXFraction,
    required this.pointUp,
  });

  final bool isDark;
  final double tailCenterXFraction;
  final bool pointUp;

  @override
  void paint(Canvas canvas, Size size) {
    const tailH = TorneEpgShortTileTooltip.tailHeight;
    const tailHalfW = TorneEpgShortTileTooltip.tailHalfWidth;
    final bodyTop = pointUp ? tailH : 0.0;
    final bodyBottom = pointUp ? size.height : size.height - tailH;
    final bodyH = math.max(8.0, bodyBottom - bodyTop);
    if (size.width <= 8.0 || bodyH <= 8.0) return;

    final r = math.min(bodyH * 0.5, size.width * 0.35);
    final minTipX = r + tailHalfW + 2.0;
    final maxTipX = math.max(minTipX, size.width - r - tailHalfW - 2.0);
    final tipX = (size.width * tailCenterXFraction).clamp(minTipX, maxTipX);

    final path = Path();
    if (!pointUp) {
      path
        ..moveTo(r, bodyTop)
        ..lineTo(size.width - r, bodyTop)
        ..arcToPoint(
          Offset(size.width, bodyTop + r),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..lineTo(size.width, bodyBottom - r)
        ..arcToPoint(
          Offset(size.width - r, bodyBottom),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..lineTo(tipX + tailHalfW, bodyBottom)
        ..lineTo(tipX, size.height)
        ..lineTo(tipX - tailHalfW, bodyBottom)
        ..lineTo(r, bodyBottom)
        ..arcToPoint(
          Offset(0, bodyBottom - r),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..lineTo(0, bodyTop + r)
        ..arcToPoint(
          Offset(r, bodyTop),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..close();
    } else {
      path
        ..moveTo(r, bodyTop)
        ..lineTo(tipX - tailHalfW, bodyTop)
        ..lineTo(tipX, 0)
        ..lineTo(tipX + tailHalfW, bodyTop)
        ..lineTo(size.width - r, bodyTop)
        ..arcToPoint(
          Offset(size.width, bodyTop + r),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..lineTo(size.width, bodyBottom - r)
        ..arcToPoint(
          Offset(size.width - r, bodyBottom),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..lineTo(r, bodyBottom)
        ..arcToPoint(
          Offset(0, bodyBottom - r),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..lineTo(0, bodyTop + r)
        ..arcToPoint(
          Offset(r, bodyTop),
          radius: Radius.circular(r),
          clockwise: true,
        )
        ..close();
    }

    // Soft drop shadow
    canvas.drawPath(
      path.shift(const Offset(0, 3.0)),
      Paint()
        ..color = isDark ? const Color(0x88000000) : const Color(0x48000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7.0),
    );

    // Classic glossy gray gradient fill
    final bodyRect = Rect.fromLTWH(0, bodyTop, size.width, bodyH);
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.48, 1.0],
          colors: isDark
              ? const [Color(0xFF4C5262), Color(0xFF353A47), Color(0xFF252934)]
              : const [Color(0xFFFCFDFE), Color(0xFFEAECF0), Color(0xFFD2D5DC)],
        ).createShader(bodyRect)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Subtle top bevel sheen inside the pill body
    canvas.save();
    canvas.clipPath(path);
    canvas.drawRect(
      Rect.fromLTWH(0, bodyTop, size.width, 1.4),
      Paint()
        ..color = isDark ? const Color(0x38FFFFFF) : const Color(0xD8FFFFFF),
    );
    canvas.restore();

    // Crisp outer border
    canvas.drawPath(
      path,
      Paint()
        ..color = isDark ? const Color(0xFF666E82) : const Color(0xFF9EA3AE)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _TornePillTooltipPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.tailCenterXFraction != tailCenterXFraction ||
      oldDelegate.pointUp != pointUp;
}

/// Option item displayed inside [showTorneGoldDropdown].
@immutable
class TorneDropdownItem<T> {
  const TorneDropdownItem({required this.value, required this.label});

  final T value;
  final String label;
}

/// Opens an official gold-bordered dropdown anchored near [anchorContext]
/// (or centered if no anchor is supplied) with full touch & TV D-pad support.
/// When [anchorOverButton] is true (used inside modals), the dropdown overlays
/// the triggering button starting at `anchorRect.top` matching its width.
/// Selecting an item spawns a rainbow tap ring, moves the pink check circle
/// immediately, and closes after `130ms`.
Future<T?> showTorneGoldDropdown<T>({
  required BuildContext context,
  BuildContext? anchorContext,
  required List<TorneDropdownItem<T>> items,
  required T currentValue,
  double? minWidth,
  double? maxWidth,
  bool anchorOverButton = false,
}) {
  Rect? anchorRect;
  if (anchorContext != null) {
    final renderBox = anchorContext.findRenderObject() as RenderBox?;
    if (renderBox != null && renderBox.hasSize) {
      final topLeft = renderBox.localToGlobal(Offset.zero);
      anchorRect = topLeft & renderBox.size;
    }
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '閉じる',
    barrierColor: const Color(0x38000000),
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (dialogContext, _, _) {
      return _TorneGoldDropdownOverlay<T>(
        anchorRect: anchorRect,
        items: items,
        currentValue: currentValue,
        minWidth: minWidth,
        maxWidth: maxWidth,
        anchorOverButton: anchorOverButton,
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

class _TorneGoldDropdownOverlay<T> extends StatefulWidget {
  const _TorneGoldDropdownOverlay({
    required this.anchorRect,
    required this.items,
    required this.currentValue,
    required this.minWidth,
    required this.maxWidth,
    required this.anchorOverButton,
  });

  final Rect? anchorRect;
  final List<TorneDropdownItem<T>> items;
  final T currentValue;
  final double? minWidth;
  final double? maxWidth;
  final bool anchorOverButton;

  @override
  State<_TorneGoldDropdownOverlay<T>> createState() =>
      _TorneGoldDropdownOverlayState<T>();
}

class _TorneGoldDropdownOverlayState<T>
    extends State<_TorneGoldDropdownOverlay<T>> {
  late T _selectedValue = widget.currentValue;
  bool _closing = false;
  Timer? _closeTimer;

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }

  void _handleSelect(BuildContext rowCtx, T val) {
    if (_closing) return;
    _closing = true;
    showTorneTapRing(rowCtx, borderRadius: BorderRadius.circular(4));
    setState(() => _selectedValue = val);
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 130), () {
      if (mounted) Navigator.of(context).pop(val);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final safeTop = mq.padding.top + 8;
    final safeBottom = screen.height - mq.padding.bottom - 12;

    final anchorRect = widget.anchorRect;
    final double targetWidth;
    if (widget.anchorOverButton && anchorRect != null) {
      targetWidth = math.max(widget.minWidth ?? 192, anchorRect.width);
    } else if (widget.maxWidth != null) {
      targetWidth = math.max(
        widget.minWidth ?? 192,
        math.min(widget.maxWidth!, screen.width * 0.84),
      );
    } else {
      targetWidth = widget.minWidth ?? 192.0;
    }
    final menuWidth = math.min(screen.width - 16, targetWidth);
    final estHeight = math.min(
      widget.items.length * 38.0 + 6,
      screen.height * 0.74,
    );

    double left = (screen.width - menuWidth) / 2;
    double top = (screen.height - estHeight) / 2;
    if (anchorRect != null) {
      left = (anchorRect.center.dx - menuWidth / 2).clamp(
        8.0,
        math.max(8.0, screen.width - menuWidth - 8.0),
      );
      top = widget.anchorOverButton ? anchorRect.top : anchorRect.bottom + 3;
      if (top + estHeight > safeBottom) {
        top = math.max(safeTop, safeBottom - estHeight);
      }
      if (top < safeTop) top = safeTop;
    }

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: menuWidth,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(120, safeBottom - top),
              ),
              child: FocusScope(
                autofocus: true,
                onKeyEvent: swallowActivateRepeatKeyEvent,
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: p.dropdownBorder, width: 1.8),
                      gradient: p.dropdownBevelGradient,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: p.isDark ? 0.72 : 0.38,
                          ),
                          blurRadius: p.isDark ? 30 : 26,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(2),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: p.dropdownBgGradient,
                          border: Border.all(
                            color: Colors.black.withValues(
                              alpha: p.isDark ? 0.40 : 0.14,
                            ),
                            width: 1.0,
                          ),
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < widget.items.length; i++)
                                _TorneDropdownRow<T>(
                                  item: widget.items[i],
                                  selected:
                                      widget.items[i].value == _selectedValue,
                                  showDivider: i < widget.items.length - 1,
                                  autofocus:
                                      widget.items[i].value ==
                                          widget.currentValue ||
                                      (i == 0 &&
                                          !widget.items.any(
                                            (x) =>
                                                x.value == widget.currentValue,
                                          )),
                                  onSelect: (rowCtx) => _handleSelect(
                                    rowCtx,
                                    widget.items[i].value,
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
        ],
      ),
    );
  }
}

class _TorneDropdownRow<T> extends StatefulWidget {
  const _TorneDropdownRow({
    required this.item,
    required this.selected,
    required this.showDivider,
    required this.autofocus,
    required this.onSelect,
  });

  final TorneDropdownItem<T> item;
  final bool selected;
  final bool showDivider;
  final bool autofocus;
  final void Function(BuildContext rowCtx) onSelect;

  @override
  State<_TorneDropdownRow<T>> createState() => _TorneDropdownRowState<T>();
}

class _TorneDropdownRowState<T> extends State<_TorneDropdownRow<T>> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final active = _focused || _hovered;
    return Builder(
      builder: (rowCtx) => FocusableActionDetector(
        autofocus: widget.autofocus,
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
              widget.onSelect(rowCtx);
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelect(rowCtx),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 37),
            decoration: BoxDecoration(
              color: active ? p.dropdownRowHover : Colors.transparent,
              border: Border(
                bottom: widget.showDivider
                    ? BorderSide(color: p.modalDivider)
                    : BorderSide.none,
                left: _focused
                    ? BorderSide(color: p.focusAmber, width: 3)
                    : BorderSide.none,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (widget.selected)
                  Positioned(
                    left: 0,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: p.checkOnGradient,
                        border: Border.all(color: Colors.white),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x8CE11D74),
                            blurRadius: 3,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.check_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    widget.item.label,
                    textAlign: TextAlign.center,
                    style: appGothicTextStyle(
                      TextStyle(
                        fontSize: 13.5,
                        fontWeight: widget.selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: p.textPrimary,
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

/// Shared HTML-faithful search bar (`30px` height):
/// - Unfocused: 3D convex bevel, centered text/placeholder, debossed vertical
///   divider before `[▼]` (when [onOpenHistory] is provided), hidden `[×]`.
/// - Focused: dark `#07080A` fill, white left-aligned text, `[▼]` hidden,
///   round `#4A4D55` `18×18` `[×]` shown only when text is non-empty, and a
///   rainbow tap ring fires on focus gain.
/// - When [commitOnEnterOnly] is true (Recorded Titles), typing only updates
///   the buffer; Enter commits via [onCommit] and blurs; Esc or blur restores
///   [committedQuery]. Clicking `[×]` clears both buffer & committed query
///   without losing focus.
class TorneSearchInputBar extends StatefulWidget {
  const TorneSearchInputBar({
    super.key,
    required this.controller,
    required this.committedQuery,
    required this.isTv,
    this.hintText = 'キーワード',
    this.dialogTitle = 'タイトル・番組詳細で検索',
    this.commitOnEnterOnly = true,
    this.onCommit,
    this.onLiveChanged,
    this.onClear,
    this.onOpenHistory,
  });

  final TextEditingController controller;
  final String committedQuery;
  final bool isTv;
  final String hintText;
  final String dialogTitle;
  final bool commitOnEnterOnly;
  final ValueChanged<String>? onCommit;
  final ValueChanged<String>? onLiveChanged;
  final VoidCallback? onClear;
  final void Function(BuildContext anchorCtx)? onOpenHistory;

  @override
  State<TorneSearchInputBar> createState() => _TorneSearchInputBarState();
}

class _TorneSearchInputBarState extends State<TorneSearchInputBar> {
  final FocusNode _textFocusNode = FocusNode(debugLabel: 'torneSearchInput');
  final GlobalKey _groupKey = GlobalKey();
  bool _inputFocused = false;
  bool _clearFocused = false;
  bool _historyFocused = false;
  bool _suppressBlurRestore = false;

  @override
  void initState() {
    super.initState();
    _textFocusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant TorneSearchInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  @override
  void dispose() {
    _textFocusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onTextChanged);
    _textFocusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  void _onFocusChanged() {
    final hasFocus = _textFocusNode.hasFocus;
    if (hasFocus == _inputFocused) return;
    setState(() => _inputFocused = hasFocus);
    if (hasFocus) {
      final ctx = _groupKey.currentContext;
      if (ctx != null) {
        showTorneTapRing(ctx, borderRadius: BorderRadius.circular(6));
      }
    } else if (widget.commitOnEnterOnly && !_suppressBlurRestore) {
      if (widget.controller.text != widget.committedQuery) {
        widget.controller.text = widget.committedQuery;
      }
    }
    _suppressBlurRestore = false;
  }

  void _handleSubmit(String raw) {
    final trimmed = raw.trim();
    _suppressBlurRestore = true;
    widget.controller.text = trimmed;
    widget.controller.selection = TextSelection.collapsed(
      offset: trimmed.length,
    );
    widget.onCommit?.call(trimmed);
    _textFocusNode.unfocus();
  }

  void _handleClear() {
    _suppressBlurRestore = true;
    widget.controller.clear();
    widget.onClear?.call();
    if (!widget.isTv) {
      _textFocusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final hasText = widget.controller.text.isNotEmpty;
    final showBlackFocused = !widget.isTv && _inputFocused;
    final showClearBtn = hasText && (showBlackFocused || widget.isTv);
    final showHistoryBtn = widget.onOpenHistory != null && !showBlackFocused;

    final Widget innerRow = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: widget.isTv
              ? Padding(
                  padding: const EdgeInsets.only(left: 10, right: 4),
                  child: Center(
                    child: FireTvTextInputField(
                      controller: widget.controller,
                      hintText: widget.hintText,
                      dialogTitle: widget.dialogTitle,
                      showClearButton: false,
                      frameless: true,
                      onChanged: (value) {
                        if (!widget.commitOnEnterOnly) {
                          widget.onLiveChanged?.call(value);
                        }
                      },
                      onSubmitted: (value) {
                        final trimmed = value.trim();
                        widget.controller.text = trimmed;
                        widget.onCommit?.call(trimmed);
                      },
                    ),
                  ),
                )
              : Focus(
                  canRequestFocus: false,
                  onKeyEvent: (node, event) {
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.escape) {
                      _suppressBlurRestore = true;
                      widget.controller.text = widget.committedQuery;
                      _textFocusNode.unfocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: Center(
                    child: TextField(
                      controller: widget.controller,
                      focusNode: _textFocusNode,
                      textAlign:
                          showBlackFocused ? TextAlign.left : TextAlign.center,
                      textInputAction: TextInputAction.search,
                      cursorColor: Colors.white,
                      style: appGothicTextStyle(
                        TextStyle(
                          fontSize: 13,
                          height: 1.2,
                          color: showBlackFocused
                              ? Colors.white
                              : p.textPrimary,
                        ),
                      ),
                      decoration: InputDecoration(
                        hintText: widget.hintText,
                        hintStyle: appGothicTextStyle(
                          TextStyle(
                            fontSize: 12.5,
                            height: 1.2,
                            color: showBlackFocused
                                ? Colors.white.withValues(alpha: 0.45)
                                : p.textMuted,
                          ),
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 0,
                        ),
                      ),
                      onChanged: (value) {
                        if (!widget.commitOnEnterOnly) {
                          widget.onLiveChanged?.call(value);
                        }
                      },
                      onSubmitted: _handleSubmit,
                    ),
                  ),
                ),
        ),
        if (showClearBtn)
          Listener(
            onPointerDown: (_) {
              // Prevent blur from restoring the previous query before tap fires.
              _suppressBlurRestore = true;
            },
            child: FocusableActionDetector(
              onShowFocusHighlight: (v) {
                if (_clearFocused != v) setState(() => _clearFocused = v);
              },
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(
                  LogicalKeyboardKey.select,
                  includeRepeats: false,
                ): ActivateIntent(),
                SingleActivator(
                  LogicalKeyboardKey.enter,
                  includeRepeats: false,
                ): ActivateIntent(),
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
                    _handleClear();
                    return null;
                  },
                ),
              },
              child: GestureDetector(
                key: const ValueKey('torne_search_clear_button'),
                behavior: HitTestBehavior.opaque,
                onTap: _handleClear,
                child: Tooltip(
                  message: '検索キーワードをクリア',
                  child: Container(
                    width: 28,
                    alignment: Alignment.center,
                    decoration: _clearFocused
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: p.focusAmber, width: 1.8),
                          )
                        : null,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF4A4D55),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.close_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (showHistoryBtn) ...[
          // Vertical debossed divider between input and [▼] button
          SizedBox(
            width: 2,
            child: Row(
              children: [
                Container(
                  width: 1,
                  color: p.isDark
                      ? Colors.black.withValues(alpha: 0.45)
                      : Colors.black.withValues(alpha: 0.14),
                ),
                Container(
                  width: 1,
                  color: p.isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.white.withValues(alpha: 0.72),
                ),
              ],
            ),
          ),
          Builder(
            builder: (histBtnCtx) {
              void openHist() {
                showTorneTapRing(
                  histBtnCtx,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(6),
                  ),
                );
                final anchorCtx = _groupKey.currentContext ?? histBtnCtx;
                widget.onOpenHistory?.call(anchorCtx);
              }

              return FocusableActionDetector(
                onShowFocusHighlight: (v) {
                  if (_historyFocused != v) setState(() => _historyFocused = v);
                },
                shortcuts: const <ShortcutActivator, Intent>{
                  SingleActivator(
                    LogicalKeyboardKey.select,
                    includeRepeats: false,
                  ): ActivateIntent(),
                  SingleActivator(
                    LogicalKeyboardKey.enter,
                    includeRepeats: false,
                  ): ActivateIntent(),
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
                      openHist();
                      return null;
                    },
                  ),
                },
                child: GestureDetector(
                  key: const ValueKey('torne_search_history_button'),
                  behavior: HitTestBehavior.opaque,
                  onTap: openHist,
                  child: Tooltip(
                    message: '検索履歴を表示',
                    child: Container(
                      width: 30,
                      alignment: Alignment.center,
                      decoration: _historyFocused
                          ? BoxDecoration(
                              borderRadius: const BorderRadius.horizontal(
                                right: Radius.circular(5),
                              ),
                              border: Border.all(
                                color: p.focusAmber,
                                width: 1.8,
                              ),
                            )
                          : null,
                      child: Text(
                        '▼',
                        style: TextStyle(fontSize: 10, color: p.textMuted),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );

    return KeyedSubtree(
      key: _groupKey,
      child: SizedBox(
        height: 30,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Background layer switches smoothly without changing innerRow's
            // widget tree depth so TextField never unmounts on focus change.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 140),
                  child: showBlackFocused
                      ? Container(
                          key: const ValueKey('focused_black'),
                          decoration: BoxDecoration(
                            color: const Color(0xFF07080A),
                            borderRadius: BorderRadius.circular(6),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x73000000),
                                blurRadius: 3,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        )
                      : const Torne3DBox(
                          key: ValueKey('unfocused_3d'),
                          height: 30,
                          borderRadius: 6,
                          innerRadius: 4,
                          padding: EdgeInsets.zero,
                          child: SizedBox.expand(),
                        ),
                ),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: innerRow,
            ),
          ],
        ),
      ),
    );
  }
}

/// Gold-bordered 4-section keyword search history dropdown matching HTML:
/// `[Protected pinned] -> (指定なし) -> [Normal history] -> 履歴を削除`.
///
/// Lock toggles and `履歴を削除` update in-place while keeping the dropdown open;
/// selecting a keyword (or `(指定なし)`) animates the pink check circle first
/// and closes after `130ms`.
Future<String?> showTorneHistoryDropdown({
  required BuildContext context,
  BuildContext? anchorContext,
  required List<({String keyword, bool locked})> entries,
  required String currentQuery,
  required Future<void> Function(String keyword) onToggleLock,
  required Future<int> Function() onClearUnlocked,
}) {
  Rect? anchorRect;
  if (anchorContext != null) {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      anchorRect = box.localToGlobal(Offset.zero) & box.size;
    }
  }
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '検索履歴を閉じる',
    barrierColor: const Color(0x29000000),
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (dialogCtx, _, _) {
      return _TorneHistoryDropdownDialog(
        anchorRect: anchorRect,
        initialEntries: entries,
        initialQuery: currentQuery,
        onToggleLock: onToggleLock,
        onClearUnlocked: onClearUnlocked,
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.025),
            end: Offset.zero,
          ).animate(curved),
          child: ScaleTransition(
            alignment: Alignment.topCenter,
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        ),
      );
    },
  );
}

class _HistorySnapItem {
  _HistorySnapItem({required this.keyword, required this.locked});
  final String keyword;
  bool locked;
}

class _TorneHistoryDropdownDialog extends StatefulWidget {
  const _TorneHistoryDropdownDialog({
    required this.anchorRect,
    required this.initialEntries,
    required this.initialQuery,
    required this.onToggleLock,
    required this.onClearUnlocked,
  });

  final Rect? anchorRect;
  final List<({String keyword, bool locked})> initialEntries;
  final String initialQuery;
  final Future<void> Function(String keyword) onToggleLock;
  final Future<int> Function() onClearUnlocked;

  @override
  State<_TorneHistoryDropdownDialog> createState() =>
      _TorneHistoryDropdownDialogState();
}

class _TorneHistoryDropdownDialogState
    extends State<_TorneHistoryDropdownDialog> {
  late List<_HistorySnapItem> _pinned;
  late List<_HistorySnapItem> _normal;
  late String _activeQuery;
  bool _closing = false;
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    _pinned = [
      for (final e in widget.initialEntries)
        if (e.locked) _HistorySnapItem(keyword: e.keyword, locked: true),
    ];
    _normal = [
      for (final e in widget.initialEntries)
        if (!e.locked) _HistorySnapItem(keyword: e.keyword, locked: false),
    ];
    _activeQuery = widget.initialQuery.trim();
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }

  void _selectAndClose(BuildContext rowCtx, String keyword) {
    if (_closing) return;
    _closing = true;
    showTorneTapRing(rowCtx, borderRadius: BorderRadius.circular(4));
    setState(() => _activeQuery = keyword.trim());
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 130), () {
      if (mounted) Navigator.of(context).pop(keyword);
    });
  }

  Future<void> _handleToggleLock(
    BuildContext btnCtx,
    _HistorySnapItem item,
  ) async {
    if (_closing) return;
    showTorneTapRing(btnCtx, borderRadius: BorderRadius.circular(999));
    setState(() => item.locked = !item.locked);
    await widget.onToggleLock(item.keyword);
  }

  Future<void> _handleClearUnlocked(BuildContext rowCtx) async {
    if (_closing) return;
    showTorneTapRing(rowCtx, borderRadius: BorderRadius.circular(4));
    final removed = await widget.onClearUnlocked();
    if (!mounted) return;
    setState(() {
      final surviving = <_HistorySnapItem>[
        for (final item in _pinned)
          if (item.locked) item,
        for (final item in _normal)
          if (item.locked) item,
      ];
      _pinned = surviving;
      _normal = <_HistorySnapItem>[];
    });
    showSnack(
      context,
      removed > 0
          ? '未保護の履歴を$removed件削除しました（保護済みは維持）'
          : '保護された履歴のみ残っています',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final anchorRect = widget.anchorRect;
    final top = anchorRect != null
        ? (anchorRect.bottom + 4).clamp(mq.padding.top + 8, screen.height * 0.5)
        : mq.padding.top + 109.0;
    final width = math.min(screen.width - 24, 348.0);
    final left = (screen.width - width) / 2;
    final activeLower = _activeQuery.toLowerCase();

    return Material(
      type: MaterialType.transparency,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: swallowActivateRepeatKeyEvent,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            Positioned(
              left: 16,
              bottom: mq.padding.bottom + 22,
              child: TorneCloseFab(
                tooltip: '検索履歴を閉じる',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(120, screen.height - top - 88),
                ),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: p.dropdownBorder, width: 1.8),
                    gradient: p.dropdownBevelGradient,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: p.isDark ? 0.72 : 0.38,
                        ),
                        blurRadius: 26,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.all(2),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: p.dropdownBgGradient),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // 1. Pinned (locked) entries at top
                            for (var i = 0; i < _pinned.length; i++)
                              _TorneHistoryRow(
                                keyword: _pinned[i].keyword,
                                locked: _pinned[i].locked,
                                selected:
                                    _pinned[i].keyword.toLowerCase() ==
                                    activeLower,
                                showDivider: true,
                                autofocus: i == 0,
                                onSelect: (ctx) =>
                                    _selectAndClose(ctx, _pinned[i].keyword),
                                onToggleLock: (ctx) => unawaited(
                                  _handleToggleLock(ctx, _pinned[i]),
                                ),
                              ),
                            // 2. "(指定なし)" row
                            _TorneHistoryActionRow(
                              key: const ValueKey('torne_history_none_row'),
                              label: '(指定なし)',
                              selected: activeLower.isEmpty,
                              showDivider: true,
                              autofocus: _pinned.isEmpty,
                              onActivate: (ctx) => _selectAndClose(ctx, ''),
                            ),
                            // 3. Normal (unlocked) entries
                            for (var i = 0; i < _normal.length; i++)
                              _TorneHistoryRow(
                                keyword: _normal[i].keyword,
                                locked: _normal[i].locked,
                                selected:
                                    _normal[i].keyword.toLowerCase() ==
                                    activeLower,
                                showDivider: true,
                                autofocus: false,
                                onSelect: (ctx) =>
                                    _selectAndClose(ctx, _normal[i].keyword),
                                onToggleLock: (ctx) => unawaited(
                                  _handleToggleLock(ctx, _normal[i]),
                                ),
                              ),
                            // 4. "履歴を削除" footer action row
                            _TorneHistoryActionRow(
                              key: const ValueKey('torne_history_clear_row'),
                              label: '履歴を削除',
                              selected: false,
                              showDivider: false,
                              autofocus: false,
                              onActivate: (ctx) =>
                                  unawaited(_handleClearUnlocked(ctx)),
                            ),
                          ],
                        ),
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

class _TorneHistoryActionRow extends StatefulWidget {
  const _TorneHistoryActionRow({
    super.key,
    required this.label,
    required this.selected,
    required this.showDivider,
    required this.autofocus,
    required this.onActivate,
  });

  final String label;
  final bool selected;
  final bool showDivider;
  final bool autofocus;
  final void Function(BuildContext ctx) onActivate;

  @override
  State<_TorneHistoryActionRow> createState() => _TorneHistoryActionRowState();
}

class _TorneHistoryActionRowState extends State<_TorneHistoryActionRow> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Builder(
      builder: (rowCtx) => FocusableActionDetector(
        autofocus: widget.autofocus,
        onShowFocusHighlight: (v) {
          if (_focused != v) setState(() => _focused = v);
        },
        onShowHoverHighlight: (v) {
          if (_hovered != v) setState(() => _hovered = v);
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(
            LogicalKeyboardKey.select,
            includeRepeats: false,
          ): ActivateIntent(),
          SingleActivator(
            LogicalKeyboardKey.enter,
            includeRepeats: false,
          ): ActivateIntent(),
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
              widget.onActivate(rowCtx);
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onActivate(rowCtx),
          child: Container(
            constraints: const BoxConstraints(minHeight: 37),
            decoration: BoxDecoration(
              color: (_focused || _hovered)
                  ? p.dropdownRowHover
                  : Colors.transparent,
              border: Border(
                bottom: widget.showDivider
                    ? BorderSide(color: p.modalDivider)
                    : BorderSide.none,
              ),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: p.focusAmber,
                        blurRadius: 0,
                        spreadRadius: -1.5,
                      ),
                    ]
                  : null,
            ),
            child: SizedBox(
              height: 37,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (widget.selected)
                    Positioned(
                      left: 10,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: p.checkOnGradient,
                          border: Border.all(color: Colors.white),
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.check_rounded,
                            size: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 34),
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: appGothicTextStyle(
                        TextStyle(
                          fontSize: 13.5,
                          fontWeight: widget.selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: p.textPrimary,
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
    );
  }
}

class _TorneHistoryRow extends StatefulWidget {
  const _TorneHistoryRow({
    required this.keyword,
    required this.locked,
    required this.selected,
    required this.showDivider,
    required this.autofocus,
    required this.onSelect,
    required this.onToggleLock,
  });

  final String keyword;
  final bool locked;
  final bool selected;
  final bool showDivider;
  final bool autofocus;
  final void Function(BuildContext ctx) onSelect;
  final void Function(BuildContext ctx) onToggleLock;

  @override
  State<_TorneHistoryRow> createState() => _TorneHistoryRowState();
}

class _TorneHistoryRowState extends State<_TorneHistoryRow> {
  bool _focused = false;
  bool _hovered = false;
  bool _lockFocused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 37),
      decoration: BoxDecoration(
        color: (_focused || _hovered) ? p.dropdownRowHover : Colors.transparent,
        border: Border(
          bottom: widget.showDivider
              ? BorderSide(color: p.modalDivider)
              : BorderSide.none,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Builder(
              builder: (rowCtx) => FocusableActionDetector(
                autofocus: widget.autofocus,
                onShowFocusHighlight: (v) {
                  if (_focused != v) setState(() => _focused = v);
                },
                onShowHoverHighlight: (v) {
                  if (_hovered != v) setState(() => _hovered = v);
                },
                shortcuts: const <ShortcutActivator, Intent>{
                  SingleActivator(
                    LogicalKeyboardKey.select,
                    includeRepeats: false,
                  ): ActivateIntent(),
                  SingleActivator(
                    LogicalKeyboardKey.enter,
                    includeRepeats: false,
                  ): ActivateIntent(),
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
                      widget.onSelect(rowCtx);
                      return null;
                    },
                  ),
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onSelect(rowCtx),
                  child: SizedBox(
                    height: 37,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (widget.selected)
                          Positioned(
                            left: 10,
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: p.checkOnGradient,
                                border: Border.all(color: Colors.white),
                              ),
                              child: const Center(
                                child: Icon(
                                  Icons.check_rounded,
                                  size: 11,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(left: 34, right: 6),
                          child: Text(
                            widget.keyword,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: appGothicTextStyle(
                              TextStyle(
                                fontSize: 13.5,
                                fontWeight: widget.selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: p.textPrimary,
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
          Builder(
            builder: (lockCtx) => FocusableActionDetector(
              onShowFocusHighlight: (v) {
                if (_lockFocused != v) setState(() => _lockFocused = v);
              },
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(
                  LogicalKeyboardKey.select,
                  includeRepeats: false,
                ): ActivateIntent(),
                SingleActivator(
                  LogicalKeyboardKey.enter,
                  includeRepeats: false,
                ): ActivateIntent(),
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
                    widget.onToggleLock(lockCtx);
                    return null;
                  },
                ),
              },
              child: Tooltip(
                message: widget.locked
                    ? '履歴の保護を解除'
                    : '履歴を保護（一括削除の対象外）',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onToggleLock(lockCtx),
                  child: Container(
                    width: 38,
                    height: 37,
                    alignment: Alignment.center,
                    decoration: _lockFocused
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: p.focusAmber, width: 1.8),
                          )
                        : null,
                    child: TorneLockIcon(
                      width: 17,
                      height: 18,
                      color: widget.locked
                          ? Colors.white
                          : (p.isDark
                                ? const Color(0xFF5A606E)
                                : const Color(0xFFB5B9C2)),
                      debossed: !widget.locked && !p.isDark,
                      whiteDropShadow: widget.locked,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One action item shown inside the right-slide torne drawer.
@immutable
class TorneDrawerAction {
  const TorneDrawerAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool enabled;
}

/// Opens the official torne right-slide action menu with:
/// - 3 empty ruled rows (`44px`) at top
/// - Action rows (neutral transparent until hover/press/focus → gold gradient)
/// - Empty ruled filler rows down to the bottom of the screen
/// - Bottom-left circular `✕` close button
/// - Optional [focusPreview] rendered floating behind the drawer (for EPG focus highlight).
Future<void> showTorneRightActionDrawer({
  required BuildContext context,
  required List<TorneDrawerAction> actions,
  String? headerNote,
  bool isFrostedEpgStyle = false,
  Widget? focusPreview,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '操作メニューを閉じる',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (dialogCtx, anim, _) {
      final p = TornePalette.of(dialogCtx);
      final mq = MediaQuery.of(dialogCtx);
      final screen = mq.size;
      final drawerWidth = math.min(screen.width * 0.62, 252.0);
      final backdropColor = isFrostedEpgStyle
          ? (p.isDark ? const Color(0x850A0C10) : const Color(0x8FFFFFFF))
          : const Color(0x47000000);

      final slide = Tween<Offset>(
        begin: const Offset(1.0, 0.0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic));

      final minTotalRows = ((screen.height - mq.padding.top) / 44.0).ceil() + 1;
      final trailingEmptyCount = math.max(
        6,
        minTotalRows - 3 - actions.length,
      );

      Widget ruledRow({Widget? child}) {
        return Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: p.drawerRowHighlight),
              bottom: BorderSide(color: p.drawerRowBorder),
            ),
          ),
          alignment: Alignment.centerLeft,
          child: child,
        );
      }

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
                bottom: mq.padding.bottom + 22,
                child: FadeTransition(
                  opacity: anim,
                  child: TorneCloseFab(
                    tooltip: 'メニューを閉じる',
                    onPressed: () => Navigator.of(dialogCtx).pop(),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: drawerWidth,
                child: SlideTransition(
                  position: slide,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: p.drawerBgGradient,
                      border: Border(
                        left: BorderSide(color: p.drawerLeftBorder, width: 2.5),
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x52000000),
                          blurRadius: 24,
                          offset: Offset(-8, 0),
                        ),
                      ],
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (mq.padding.top > 0)
                            Container(
                              height: mq.padding.top,
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: p.drawerRowBorder),
                                ),
                              ),
                            ),
                          ruledRow(),
                          ruledRow(),
                          ruledRow(
                            child: headerNote != null && headerNote.isNotEmpty
                                ? Text(
                                    headerNote,
                                    style: appGothicTextStyle(
                                      TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: p.textMuted,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          for (var i = 0; i < actions.length; i++)
                            _TorneDrawerRow(
                              action: actions[i],
                              autofocus: i == 0,
                              onTrigger: () {
                                Navigator.of(dialogCtx).pop();
                                actions[i].onTap();
                              },
                            ),
                          for (var i = 0; i < trailingEmptyCount; i++)
                            ruledRow(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _TorneDrawerRow extends StatefulWidget {
  const _TorneDrawerRow({
    required this.action,
    required this.autofocus,
    required this.onTrigger,
  });

  final TorneDrawerAction action;
  final bool autofocus;
  final VoidCallback onTrigger;

  @override
  State<_TorneDrawerRow> createState() => _TorneDrawerRowState();
}

class _TorneDrawerRowState extends State<_TorneDrawerRow> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final active = widget.action.enabled && (_focused || _hovered || _pressed);
    final textColor = !widget.action.enabled
        ? p.textMuted.withValues(alpha: 0.55)
        : (active ? Colors.white : p.drawerText);
    final iconColor = !widget.action.enabled
        ? p.drawerIconColor.withValues(alpha: 0.45)
        : (active ? Colors.white : p.drawerIconColor);

    return FocusableActionDetector(
      enabled: widget.action.enabled,
      autofocus: widget.autofocus,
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
        SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false):
            ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (widget.action.enabled) widget.onTrigger();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.action.enabled
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapUp: widget.action.enabled
            ? (_) => setState(() => _pressed = false)
            : null,
        onTapCancel: widget.action.enabled
            ? () => setState(() => _pressed = false)
            : null,
        onTap: widget.action.enabled ? widget.onTrigger : null,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            gradient: active ? p.drawerRowActiveGradient : null,
            border: active
                ? Border(
                    left: _focused
                        ? BorderSide(color: p.focusAmber, width: 3)
                        : BorderSide.none,
                  )
                : Border(
                    top: BorderSide(color: p.drawerRowHighlight),
                    bottom: BorderSide(color: p.drawerRowBorder),
                  ),
          ),
          child: Row(
            children: [
              Icon(
                widget.action.icon,
                size: 24,
                color: iconColor,
                shadows: active
                    ? null
                    : [
                        Shadow(
                          color: Colors.black.withValues(alpha: 0.42),
                          offset: const Offset(0, -0.8),
                          blurRadius: 0.8,
                        ),
                        Shadow(
                          color: Colors.white.withValues(
                            alpha: p.isDark ? 0.12 : 0.88,
                          ),
                          offset: const Offset(0, 0.9),
                        ),
                      ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appGothicTextStyle(
                    TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                      shadows: active
                          ? const [
                              Shadow(
                                color: Color(0x6B000000),
                                offset: Offset(0, 1),
                                blurRadius: 1,
                              ),
                            ]
                          : null,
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

/// Official torne sky-blue glossy completion dialog (`録画予約の完了` etc.)
/// with `scale(0.95 -> 1.0)` card entrance and `90ms` OK tap-ring close delay.
Future<void> showTorneDoneDialog({
  required BuildContext context,
  required String title,
  required String headline,
  required String programmeTitle,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '完了ダイアログを閉じる',
    barrierColor: const Color(0x7A000000),
    transitionDuration: const Duration(milliseconds: 185),
    pageBuilder: (dialogCtx, anim, _) {
      return _TorneDoneDialogCard(
        animation: anim,
        title: title,
        headline: headline,
        programmeTitle: programmeTitle,
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

class _TorneDoneDialogCard extends StatefulWidget {
  const _TorneDoneDialogCard({
    required this.animation,
    required this.title,
    required this.headline,
    required this.programmeTitle,
  });

  final Animation<double> animation;
  final String title;
  final String headline;
  final String programmeTitle;

  @override
  State<_TorneDoneDialogCard> createState() => _TorneDoneDialogCardState();
}

class _TorneDoneDialogCardState extends State<_TorneDoneDialogCard> {
  bool _closing = false;
  Timer? _okTimer;

  @override
  void dispose() {
    _okTimer?.cancel();
    super.dispose();
  }

  void _handleOk() {
    if (_closing) return;
    _closing = true;
    _okTimer?.cancel();
    _okTimer = Timer(const Duration(milliseconds: 90), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final cardScale = Tween<double>(begin: 0.95, end: 1.0).animate(
      CurvedAnimation(
        parent: widget.animation,
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: swallowActivateRepeatKeyEvent,
        child: Center(
          child: ScaleTransition(
            scale: cardScale,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: TorneDoubleRimDialog(
                maxWidth: 296,
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 11),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Sky-blue glossy pill header + left-protruding circular 'i' orb
                    SizedBox(
                      height: 34,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 32,
                            width: double.infinity,
                            padding: const EdgeInsets.only(left: 40, right: 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.0, 0.48, 0.52, 1.0],
                                colors: [
                                  Color(0xFF98D3FF),
                                  Color(0xFF63ACE8),
                                  Color(0xFF4D97DC),
                                  Color(0xFF6CB4ED),
                                ],
                              ),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.55),
                                width: 0.8,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x3D000000),
                                  blurRadius: 4,
                                  offset: Offset(0, 1.5),
                                ),
                              ],
                            ),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appGothicTextStyle(
                                const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  shadows: [
                                    Shadow(
                                      color: Color(0x8C003C82),
                                      offset: Offset(0, 1),
                                      blurRadius: 1,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: -2,
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                                gradient: const RadialGradient(
                                  center: Alignment(-0.24, -0.52),
                                  radius: 0.92,
                                  stops: [0.0, 0.50, 1.0],
                                  colors: [
                                    Color(0xFFB5E4FF),
                                    Color(0xFF58A9EC),
                                    Color(0xFF2F7AC7),
                                  ],
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x52000000),
                                    blurRadius: 5,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: const Center(
                                child: Text(
                                  'i',
                                  style: TextStyle(
                                    fontFamily: 'Georgia',
                                    fontStyle: FontStyle.italic,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 18,
                                    color: Colors.white,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 9),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: p.isDark
                              ? const Color(0xFF1B1E25)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: Colors.black.withValues(
                              alpha: p.isDark ? 0.35 : 0.12,
                            ),
                            width: 0.8,
                          ),
                        ),
                        child: Stack(
                          children: [
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: 4,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(
                                          alpha: p.isDark ? 0.36 : 0.14,
                                        ),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(11, 12, 11, 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.headline,
                                    style: appGothicTextStyle(
                                      TextStyle(
                                        fontSize: 12,
                                        height: 1.5,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (widget.programmeTitle.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      widget.programmeTitle,
                                      style: appProgramTitleTextStyle(
                                        TextStyle(
                                          fontSize: 12.5,
                                          height: 1.4,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Torne3DButton(
                      width: 118,
                      height: 32,
                      borderRadius: 999,
                      innerRadius: 999,
                      autofocus: true,
                      onPressed: _handleOk,
                      child: const Text('OK'),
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
}

/// Spawns a continuous-loop rainbow hollow tap ring around [context]'s render
/// box matching the HTML prototype (`torneRingExpand`, `290ms`).
void showTorneTapRing(BuildContext context, {BorderRadius? borderRadius}) {
  final renderObj = context.findRenderObject();
  if (renderObj is! RenderBox || !renderObj.attached || !renderObj.hasSize) {
    return;
  }
  final rect = renderObj.localToGlobal(Offset.zero) & renderObj.size;
  if (rect.isEmpty) return;

  final overlay = Overlay.maybeOf(context);
  if (overlay == null || !overlay.mounted) return;

  final h = (DateTime.now().millisecondsSinceEpoch * 0.055) % 360.0;
  final hMid = (h + 38.0) % 360.0;
  final hEnd = (h + 76.0) % 360.0;
  final colors = [
    HSLColor.fromAHSL(1.0, h, 0.95, 0.64).toColor(),
    HSLColor.fromAHSL(1.0, hMid, 0.95, 0.62).toColor(),
    HSLColor.fromAHSL(1.0, hEnd, 0.95, 0.60).toColor(),
  ];
  final glowColor = HSLColor.fromAHSL(0.52, hMid, 0.95, 0.60).toColor();

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _TorneTapRingOverlay(
      rect: rect,
      borderRadius: borderRadius ?? BorderRadius.circular(6),
      colors: colors,
      glowColor: glowColor,
      onComplete: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

class _TorneTapRingOverlay extends StatefulWidget {
  const _TorneTapRingOverlay({
    required this.rect,
    required this.borderRadius,
    required this.colors,
    required this.glowColor,
    required this.onComplete,
  });

  final Rect rect;
  final BorderRadius borderRadius;
  final List<Color> colors;
  final Color glowColor;
  final VoidCallback onComplete;

  @override
  State<_TorneTapRingOverlay> createState() => _TorneTapRingOverlayState();
}

class _TorneTapRingOverlayState extends State<_TorneTapRingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 290),
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: const Cubic(0.16, 1.0, 0.3, 1.0),
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onComplete();
      }
    });
    unawaited(_controller.forward());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expandRect = widget.rect.inflate(12);
    return Positioned.fromRect(
      rect: expandRect,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _curved,
          builder: (_, _) {
            final t = _curved.value;
            final inset = 1.0 + 8.0 * t;
            final opacity = (0.96 * (1.0 - t)).clamp(0.0, 1.0);
            return CustomPaint(
              painter: _TorneTapRingPainter(
                baseRect: Rect.fromLTWH(
                  12,
                  12,
                  widget.rect.width,
                  widget.rect.height,
                ).inflate(inset),
                borderRadius: widget.borderRadius,
                colors: widget.colors,
                glowColor: widget.glowColor,
                opacity: opacity,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TorneTapRingPainter extends CustomPainter {
  const _TorneTapRingPainter({
    required this.baseRect,
    required this.borderRadius,
    required this.colors,
    required this.glowColor,
    required this.opacity,
  });

  final Rect baseRect;
  final BorderRadius borderRadius;
  final List<Color> colors;
  final Color glowColor;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.001) return;
    final rrect = borderRadius.toRRect(baseRect);
    final shader = LinearGradient(
      colors: [for (final c in colors) c.withValues(alpha: opacity)],
    ).createShader(baseRect);
    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..color = glowColor.withValues(alpha: glowColor.a * opacity)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0);
    canvas.drawRRect(rrect, glowPaint);

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..shader = shader;
    canvas.drawRRect(rrect, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _TorneTapRingPainter old) =>
      old.opacity != opacity || old.baseRect != baseRect;
}

/// Drops translucent chrome bars into place slightly after body fade-in
/// (`torneHeaderEnter`: delayed slide `translateY(-108% -> 0)` + fade).
class TorneHeaderDropEntrance extends StatefulWidget {
  const TorneHeaderDropEntrance({
    super.key,
    required this.child,
    this.triggerEpoch = 0,
  });

  final Widget child;
  final int triggerEpoch;

  @override
  State<TorneHeaderDropEntrance> createState() =>
      _TorneHeaderDropEntranceState();
}

class _TorneHeaderDropEntranceState extends State<TorneHeaderDropEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 245),
  );
  late final Animation<double> _interval = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.35, 1.0, curve: Cubic(0.22, 1.0, 0.36, 1.0)),
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, -1.08),
    end: Offset.zero,
  ).animate(_interval);
  late final Animation<double> _opacity = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).animate(_interval);

  @override
  void initState() {
    super.initState();
    unawaited(_controller.forward(from: 0.0));
  }

  @override
  void didUpdateWidget(covariant TorneHeaderDropEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.triggerEpoch != oldWidget.triggerEpoch) {
      unawaited(_controller.forward(from: 0.0));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}
