/// Playful "bootleg-upload-style" PinP frame shown ONLY when the Nasuka
/// assistant is enabled.
///
/// Randomly selects between two backgrounds (outer space + rainbow or sunny
/// meadow + rainbow), two 3D eggplant trio banners, and animated 2D anime
/// Nasuka overlays (hopping + periodic wink <-> open-eye expression toggle)
/// framing the 16:9 video viewport in the bottom-left corner.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Asset paths for the Nasuka PinP frame layers.
abstract final class NasukaPipAssets {
  static const String bgSpace = 'assets/pip/pip_bg_space.jpg';
  static const String bgMeadow = 'assets/pip/pip_bg_meadow.jpg';
  static const String nasuTrioA = 'assets/pip/pip_nasu_trio_a.png';
  static const String nasuTrioB = 'assets/pip/pip_nasu_trio_b.png';
  static const String nasukaWink = 'assets/pip/pip_nasuka_wink.png';
  static const String nasukaOpen = 'assets/pip/pip_nasuka_open.png';
}

/// Resolved random variant for one [NasukaPipFrame] session.
class NasukaPipFrameVariant {
  const NasukaPipFrameVariant({
    required this.backgroundAsset,
    required this.trioAsset,
    required this.startWithWink,
  });

  final String backgroundAsset;
  final String trioAsset;
  final bool startWithWink;

  factory NasukaPipFrameVariant.fromSeed(int seed) {
    final rng = math.Random(seed);
    final useSpace = rng.nextBool();
    final useTrioA = rng.nextBool();
    final startWithWink = rng.nextBool();
    return NasukaPipFrameVariant(
      backgroundAsset: useSpace
          ? NasukaPipAssets.bgSpace
          : NasukaPipAssets.bgMeadow,
      trioAsset: useTrioA
          ? NasukaPipAssets.nasuTrioA
          : NasukaPipAssets.nasuTrioB,
      startWithWink: startWithWink,
    );
  }
}

/// Wraps [videoChild] in the Nasuka PinP decorative frame.
class NasukaPipFrame extends StatefulWidget {
  const NasukaPipFrame({
    super.key,
    required this.videoChild,
    this.seed,
  });

  final Widget videoChild;
  final int? seed;

  @override
  State<NasukaPipFrame> createState() => _NasukaPipFrameState();
}

class _NasukaPipFrameState extends State<NasukaPipFrame>
    with SingleTickerProviderStateMixin {
  late final NasukaPipFrameVariant _variant;
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    final effectiveSeed =
        widget.seed ?? DateTime.now().microsecondsSinceEpoch;
    _variant = NasukaPipFrameVariant.fromSeed(effectiveSeed);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _safeAsset(
    String path, {
    BoxFit fit = BoxFit.contain,
    double? width,
    double? height,
  }) {
    return Image.asset(
      path,
      fit: fit,
      width: width,
      height: height,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => SizedBox(width: width, height: height),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (w <= 0 || h <= 0) return widget.videoChild;

        // Keep bottom-left video viewport at ~73.1% of the 16:9 PinP surface,
        // matching the classic bootleg-upload wipe layout.
        const double wipeRatio = 0.731;
        final videoW = w * wipeRatio;
        final videoH = h * wipeRatio;
        final borderPx = (w * 0.004).clamp(1.5, 4.0);

        final topLeftH = h * 0.275;
        final trioH = h * 0.255;
        final bottomRightH = h * 0.61;

        final topLeftAsset = _variant.startWithWink
            ? NasukaPipAssets.nasukaOpen
            : NasukaPipAssets.nasukaWink;

        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Background (space + rainbow OR meadow + rainbow)
              Positioned.fill(
                child: _safeAsset(_variant.backgroundAsset, fit: BoxFit.cover),
              ),

              // 2. Crisp white frame edge around the bottom-left video area
              Positioned(
                left: 0,
                bottom: 0,
                width: videoW + borderPx,
                height: videoH + borderPx,
                child: const ColoredBox(color: Color(0xE0FFFFFF)),
              ),

              // 3. Actual 16:9 video + Jikkyo + subtitles viewport
              Positioned(
                left: 0,
                bottom: 0,
                width: videoW,
                height: videoH,
                child: ClipRect(child: widget.videoChild),
              ),

              // 4. Top-left mini anime Nasuka (gently bobbing above video edge)
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final phase = _controller.value * math.pi * 2.0;
                  final bobY = math.sin(phase) * (h * 0.012);
                  final tilt = 0.14 + math.sin(phase) * 0.06;
                  return Positioned(
                    left: w * 0.006,
                    top: h * 0.008 + bobY,
                    height: topLeftH,
                    child: IgnorePointer(
                      child: Transform.rotate(angle: tilt, child: child),
                    ),
                  );
                },
                child: _safeAsset(topLeftAsset, height: topLeftH),
              ),

              // 5. Top-center 3D eggplant trio (randomly pattern A or B)
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final phase = _controller.value * math.pi * 2.0;
                  final floatY = math.cos(phase) * (h * 0.008);
                  return Positioned(
                    left: videoW * 0.23,
                    top: h * 0.008 + floatY,
                    width: videoW * 0.62,
                    height: trioH,
                    child: IgnorePointer(
                      child: Align(alignment: Alignment.topCenter, child: child),
                    ),
                  );
                },
                child: _safeAsset(_variant.trioAsset, height: trioH),
              ),

              // 6. Bottom-right big anime Nasuka overlapping the video edge,
              // hopping cheerfully and alternating wink <-> open eyes!
              AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _controller.value;
                  // Two joyful hops per 2.8s cycle
                  final hop = math.sin(t * math.pi * 2.0).abs();
                  final jumpY = -hop * (h * 0.045);
                  final tilt = math.sin(t * math.pi * 2.0) * 0.055;
                  // Wink during the middle ~36% of the cycle (or inverted
                  // depending on initial variant so both expressions show!)
                  final blinkWindow = t >= 0.34 && t <= 0.70;
                  final showWink = _variant.startWithWink
                      ? !blinkWindow
                      : blinkWindow;
                  final spriteAsset = showWink
                      ? NasukaPipAssets.nasukaWink
                      : NasukaPipAssets.nasukaOpen;
                  return Positioned(
                    right: w * 0.006,
                    bottom: h * 0.006 - jumpY,
                    height: bottomRightH,
                    child: IgnorePointer(
                      child: Transform.rotate(
                        angle: tilt,
                        child: _safeAsset(spriteAsset, height: bottomRightH),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
