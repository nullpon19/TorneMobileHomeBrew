/// Smooth clay-shaded 3D renderer for the Home Easter egg assistant "ナスカ"
/// (white dolphin-bird hybrid with rainbow crest/flipper/tail feathers,
/// classic arched three-quarter angle, 3D lifebuoy splash entry, and
/// wistful bubble-ring exit).
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';

/// Playful motions, props & parody costumes performed by Nasuka while
/// hovering on Home or loading (30 varieties total).
enum NasukaAction {
  float,
  wink,
  flap,
  spin,
  swim,
  hop,
  peek,
  barrelRoll,
  nod,
  bounceSpin,
  snooze,
  // New gestures & emotions
  blushShy,
  heartPop,
  backFloat,
  figureEight,
  // New prop actions
  remoteClick,
  popcorn,
  magnifier,
  sunglasses,
  headphones,
  teaBreak,
  readGuide,
  ideaBulb,
  cheerFlag,
  // Character-inspired parody costumes
  detective,
  robotCat,
  chefHat,
  heroCape,
  royalCrown,
  ninja,
}

/// Immutable pose snapshot consumed by [Nasuka3dPainter].
class Nasuka3dPose {
  const Nasuka3dPose({
    required this.stage,
    required this.stageProgress,
    required this.idleTime,
    required this.action,
    required this.actionProgress,
    this.speaking = false,
    this.sad = false,
  });

  final HomeAssistantStage stage;
  final double stageProgress;
  final double idleTime;
  final NasukaAction action;
  final double actionProgress;
  final bool speaking;
  final bool sad;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Nasuka3dPose &&
          runtimeType == other.runtimeType &&
          stage == other.stage &&
          stageProgress == other.stageProgress &&
          idleTime == other.idleTime &&
          action == other.action &&
          actionProgress == other.actionProgress &&
          speaking == other.speaking &&
          sad == other.sad;

  @override
  int get hashCode => Object.hash(
    stage,
    stageProgress,
    idleTime,
    action,
    actionProgress,
    speaking,
    sad,
  );
}

class _Vec3 {
  const _Vec3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);
  _Vec3 operator *(double s) => _Vec3(x * s, y * s, z * s);

  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;

  _Vec3 normalized() {
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-6) return const _Vec3(0, 1, 0);
    return _Vec3(x / len, y / len, z / len);
  }

  _Vec3 rotateX(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    return _Vec3(x, y * c - z * s, y * s + z * c);
  }

  _Vec3 rotateY(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    return _Vec3(x * c + z * s, y, -x * s + z * c);
  }

  _Vec3 rotateZ(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    return _Vec3(x * c - y * s, x * s + y * c, z);
  }
}

class _SpineNode {
  const _SpineNode({
    required this.center,
    required this.radius,
    required this.screen,
    required this.screenRadius,
    required this.viewZ,
  });

  final _Vec3 center;
  final double radius;
  final Offset screen;
  final double screenRadius;
  final double viewZ;
}

class _PartDraw {
  const _PartDraw({required this.depth, required this.draw});

  final double depth;
  final void Function(Canvas canvas) draw;
}

/// CustomPainter rendering Nasuka using smooth 3D-projected curved silhouettes,
/// clay-like gradients, and depth-split 3D rings so entering/exiting passes
/// cleanly through the lifebuoy and bubble ring.
class Nasuka3dPainter extends CustomPainter {
  const Nasuka3dPainter({required this.pose});

  final Nasuka3dPose pose;

  static const Color _bodyLight = Color(0xFF935EC4);
  static const Color _bodyMid = Color(0xFF5D2A82);
  static const Color _bodyShadow = Color(0xFF2D0F45);
  static const Color _bodyRim = Color(0x78C49AF0);
  static const Color _robotBlueLight = Color(0xFF5BCEFF);
  static const Color _robotBlueMid = Color(0xFF1497E8);
  static const Color _robotBlueShadow = Color(0xFF0A5594);
  static const Color _robotBlueRim = Color(0x90B5ECFF);
  static const Color _beakHighlight = Color(0xFFA2AA6E);
  static const Color _beakLight = Color(0xFF7B844C);
  static const Color _beakDark = Color(0xFF4B522D);
  static const Color _mouthPink = Color(0xFFE6979C);
  static const Color _eyeBlack = Color(0xFF0B0D14);
  static const Color _eyeSclera = Color(0xFFF7F4FC);
  static const Color _winkHighlight = Color(0xFFF5ECFF);
  static const Color _sadLidEdge = Color(0xFFCDA8F2);
  static const Color _lifebuoyRed = Color(0xFFE53935);
  static const Color _lifebuoyWhite = Color(0xFFF9FAFB);

  // Shuffled distinct feather palettes per body part (crest, wings, tail).
  static const List<Color> _crestPalette = [
    Color(0xFF22C3D8),
    Color(0xFFF04E8A),
    Color(0xFFF8D836),
    Color(0xFF3A6FE8),
    Color(0xFF92DC34),
  ];

  static const List<Color> _wingTipPalette = [
    Color(0xFFF462A8),
    Color(0xFFFCE238),
    Color(0xFF78D64B),
    Color(0xFF3E78F0),
    Color(0xFFFF7A45),
  ];

  static const List<Color> _tailTipPalette = [
    Color(0xFF3B7BF2),
    Color(0xFFFF8C2B),
    Color(0xFFEF4D56),
    Color(0xFF8BE03A),
    Color(0xFFC85CE6),
  ];

  static const double _cameraDist = 4.9;

  /// Default three-quarter left-facing dolphin angle matching the classic
  /// assistant silhouette (head upper-left, curved back, tail down-right).
  static const double _baseYaw = -1.04;
  static const double _basePitch = -0.06;

  @override
  bool shouldRepaint(covariant Nasuka3dPainter oldDelegate) =>
      oldDelegate.pose != pose;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || pose.stage == HomeAssistantStage.hidden) return;

    final t = pose.idleTime;
    final st = pose.stageProgress.clamp(0.0, 1.0);
    final act = pose.actionProgress.clamp(0.0, 1.0);
    final isSad = pose.sad || pose.stage == HomeAssistantStage.exiting;

    var bodyPos = _Vec3(0.02, 0.045 * math.sin(t * 2.2), 0.0);
    var bodyYaw = _baseYaw + 0.06 * math.sin(t * 1.15);
    var bodyPitch = _basePitch + 0.04 * math.cos(t * 1.8);
    var bodyRoll = 0.03 * math.sin(t * 1.6);
    var bodyScale = 1.0;
    var bodyOpacity = 1.0;
    var swimAmp = 0.045;
    var swimPhase = t * 2.8;
    var flapAngle = 0.08 * math.sin(t * 2.4);
    var mouthOpen = pose.speaking
        ? (0.14 + 0.36 * math.sin(t * 14.0).abs())
        : 0.14;
    var winking = false;
    var robotCatBlend = 0.0;
    var propBlend = 0.0;

    double propEnvelope(double a) {
      if (a <= 0.0 || a >= 1.0) return 0.0;
      if (a < 0.14) return Curves.easeOutBack.transform(a / 0.14).clamp(0.0, 1.12);
      if (a > 0.86) return ((1.0 - a) / 0.14).clamp(0.0, 1.0);
      return 1.0;
    }

    double? ringCenterZ;
    var hasRing = false;
    var isLifebuoy = false;
    var ringCenter = const _Vec3(0, 0, 0);
    var ringMajor = 0.0;
    var ringMinor = 0.0;
    var ringYaw = -0.25;
    var ringPitch = 0.18;
    var ringOpacity = 0.0;
    var splashT = -1.0;
    var exitBubblesT = -1.0;

    if (pose.stage == HomeAssistantStage.entering) {
      final swimThru = ((st - 0.18) / 0.62).clamp(0.0, 1.0);
      final eased = Curves.easeOutCubic.transform(swimThru);
      bodyPos = _Vec3(
        -0.08 * (1.0 - eased) + 0.02,
        0.16 * math.sin(swimThru * math.pi),
        -2.25 + 2.25 * eased,
      );
      bodyScale = 0.45 + 0.55 * eased;
      bodyOpacity = (swimThru * 3.2).clamp(0.0, 1.0);
      bodyYaw = -0.45 + (_baseYaw + 0.45) * eased;
      bodyPitch = -0.18 * math.cos(swimThru * math.pi);
      flapAngle = 0.55 * math.sin(st * math.pi * 6.0);
      swimAmp = 0.11;
      swimPhase = st * 14.0;
      mouthOpen = 0.38;

      final ringScale = st < 0.36
          ? Curves.easeOutBack.transform((st / 0.36).clamp(0.0, 1.0))
          : (st > 0.74
                ? 1.0 -
                      Curves.easeInCubic.transform(
                        ((st - 0.74) / 0.26).clamp(0.0, 1.0),
                      )
                : 1.0);
      if (ringScale > 0.02) {
        hasRing = true;
        isLifebuoy = true;
        ringCenter = const _Vec3(-0.08, 0.04, 0.16);
        ringCenterZ = ringCenter.z;
        ringMajor = 0.86 * ringScale;
        ringMinor = 0.19 * ringScale;
        ringYaw = -0.42;
        ringPitch = 0.24;
        ringOpacity = ringScale.clamp(0.0, 1.0);
      }
      if (st >= 0.38 && st <= 0.92) {
        splashT = ((st - 0.38) / 0.54).clamp(0.0, 1.0);
      }
    } else if (pose.stage == HomeAssistantStage.exiting) {
      bodyYaw = _baseYaw;
      bodyPitch = 0.16;
      if (st < 0.28) {
        final p = st / 0.28;
        mouthOpen = 0.10 + 0.58 * math.sin(p * math.pi * 0.5);
        bodyPitch = 0.10 + 0.14 * p;
      } else if (st < 0.54) {
        final p = (st - 0.28) / 0.26;
        mouthOpen = 0.68 * (1.0 - p) + 0.08;
        bodyYaw = _baseYaw + 0.48 * p;
      } else {
        final dive = ((st - 0.48) / 0.48).clamp(0.0, 1.0);
        final eased = Curves.easeInCubic.transform(dive);
        bodyPos = _Vec3(
          0.06 * eased,
          -0.06 * math.sin(dive * math.pi),
          -2.45 * eased,
        );
        bodyScale = (1.0 - 0.92 * eased).clamp(0.06, 1.0);
        bodyOpacity = (1.0 - math.pow(dive, 2.2)).clamp(0.0, 1.0);
        bodyYaw = _baseYaw + 0.48 + 0.45 * eased;
        bodyPitch = 0.22;
        mouthOpen = 0.08;
        flapAngle = 0.26 * math.sin(dive * math.pi * 4.0);
      }

      if (st >= 0.18) {
        final birth = ((st - 0.18) / 0.36).clamp(0.0, 1.0);
        final ringScale = Curves.easeOutCubic.transform(birth);
        final ringFade = st > 0.80
            ? (1.0 - (st - 0.80) / 0.20).clamp(0.0, 1.0)
            : 1.0;
        final ringGrow = st > 0.80 ? (st - 0.80) * 1.2 : 0.0;
        if (ringFade > 0.02) {
          hasRing = true;
          isLifebuoy = false;
          ringCenter = _Vec3(
            -0.36 + 0.24 * birth,
            0.04 + 0.04 * birth,
            0.55 - 0.22 * birth,
          );
          ringCenterZ = ringCenter.z;
          ringMajor = 0.16 + 0.68 * ringScale + ringGrow;
          ringMinor = (0.04 + 0.11 * ringScale) * (1.0 - 0.3 * ringGrow);
          ringYaw = -0.32;
          ringPitch = 0.16;
          ringOpacity = 0.82 * ringFade;
          exitBubblesT = ((st - 0.18) / 0.82).clamp(0.0, 1.0);
        }
      }
    } else {
      switch (pose.action) {
        case NasukaAction.float:
          break;
        case NasukaAction.wink:
          winking = act > 0.12 && act < 0.88;
          final tilt = math.sin(act * math.pi);
          bodyRoll += 0.22 * tilt;
          bodyYaw += 0.18 * tilt;
        case NasukaAction.flap:
          flapAngle = 0.78 * math.sin(act * math.pi * 6.0);
          bodyPos = _Vec3(
            bodyPos.x,
            bodyPos.y + 0.12 * math.sin(act * math.pi),
            bodyPos.z,
          );
        case NasukaAction.spin:
          final spun = Curves.easeInOutCubic.transform(act);
          bodyYaw += spun * math.pi * 2.0;
          bodyRoll += 0.12 * math.sin(act * math.pi * 2.0);
        case NasukaAction.swim:
          swimAmp = 0.16;
          swimPhase = t * 2.8 + act * math.pi * 6.0;
          flapAngle = 0.38 * math.sin(act * math.pi * 4.0);
          bodyPos = _Vec3(
            0.14 * math.sin(act * math.pi * 2.0),
            bodyPos.y + 0.08 * math.cos(act * math.pi * 2.0),
            bodyPos.z,
          );
          bodyRoll += 0.16 * math.sin(act * math.pi * 2.0);
        case NasukaAction.hop:
          final bounce = math.sin(act * math.pi * 2.0).abs();
          bodyPos = _Vec3(
            bodyPos.x,
            bodyPos.y + 0.24 * bounce,
            bodyPos.z,
          );
          flapAngle = 0.65 * bounce;
          bodyPitch -= 0.14 * bounce;
          bodyRoll += 0.14 * math.sin(act * math.pi * 2.0);
          mouthOpen = math.max(mouthOpen, 0.22 + 0.28 * bounce);
        case NasukaAction.peek:
          final look = math.sin(act * math.pi * 2.0);
          bodyYaw += 0.42 * look;
          bodyRoll += 0.20 * look;
          bodyPos = _Vec3(
            0.09 * look,
            bodyPos.y + 0.04 * look.abs(),
            bodyPos.z,
          );
          flapAngle = 0.22 * look.abs();
        case NasukaAction.barrelRoll:
          final rolled = Curves.easeInOutCubic.transform(act);
          bodyRoll += rolled * math.pi * 2.0;
          bodyPos = _Vec3(
            bodyPos.x,
            bodyPos.y + 0.16 * math.sin(act * math.pi),
            bodyPos.z,
          );
          swimAmp = 0.10;
          flapAngle = 0.42 * math.sin(act * math.pi * 2.0);
        case NasukaAction.nod:
          final nodWave = math.sin(act * math.pi * 4.0);
          bodyPitch += 0.20 * nodWave;
          bodyPos = _Vec3(
            bodyPos.x,
            bodyPos.y - 0.05 * nodWave,
            bodyPos.z,
          );
          mouthOpen = math.max(mouthOpen, 0.25 + 0.25 * nodWave.abs());
          flapAngle = 0.28 * nodWave.abs();
        case NasukaAction.bounceSpin:
          final spun = Curves.easeInOutCubic.transform(act);
          final jump = math.sin(act * math.pi);
          bodyYaw += spun * math.pi * 2.0;
          bodyPos = _Vec3(
            bodyPos.x,
            bodyPos.y + 0.22 * jump,
            bodyPos.z,
          );
          flapAngle = 0.55 * jump;
          winking = act > 0.35 && act < 0.85;
          mouthOpen = math.max(mouthOpen, 0.30 * jump);
        case NasukaAction.snooze:
          if (act < 0.76) {
            final p = act / 0.76;
            final sway = math.sin(p * math.pi * 3.0);
            bodyPitch += 0.22 * math.sin(p * math.pi);
            bodyRoll += 0.12 * sway;
            bodyPos = _Vec3(
              bodyPos.x,
              bodyPos.y - 0.08 * math.sin(p * math.pi),
              bodyPos.z,
            );
            winking = true;
            mouthOpen = 0.06;
          } else {
            final wake = (act - 0.76) / 0.24;
            final pop = math.sin(wake * math.pi);
            bodyPos = _Vec3(
              bodyPos.x,
              bodyPos.y + 0.18 * pop,
              bodyPos.z,
            );
            flapAngle = 0.72 * pop;
            mouthOpen = 0.42 * pop;
          }
        case NasukaAction.blushShy:
          propBlend = propEnvelope(act);
          final shy = math.sin(act * math.pi * 4.0);
          bodyRoll += 0.22 * math.sin(act * math.pi) + 0.07 * shy;
          bodyYaw += 0.20 * math.sin(act * math.pi * 2.0);
          winking = act > 0.18 && act < 0.82;
          flapAngle = 0.28 * shy.abs();
        case NasukaAction.heartPop:
          propBlend = propEnvelope(act);
          final jump = math.sin(act * math.pi * 3.0).abs();
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.18 * jump, bodyPos.z);
          flapAngle = 0.65 * math.sin(act * math.pi * 6.0);
          mouthOpen = math.max(mouthOpen, 0.26 + 0.24 * jump);
        case NasukaAction.backFloat:
          final ease = math.sin(act * math.pi);
          bodyRoll += math.pi * 0.92 * ease;
          bodyPitch -= 0.18 * ease;
          bodyPos = _Vec3(
            bodyPos.x + 0.06 * math.sin(act * math.pi * 2.0),
            bodyPos.y + 0.08 * ease,
            bodyPos.z,
          );
          winking = act > 0.25 && act < 0.75;
          flapAngle = 0.22 * math.sin(act * math.pi * 4.0);
        case NasukaAction.figureEight:
          final theta = act * math.pi * 2.0;
          bodyPos = _Vec3(
            0.26 * math.sin(theta),
            bodyPos.y + 0.13 * math.sin(theta * 2.0),
            0.18 * math.cos(theta),
          );
          bodyYaw += 0.42 * math.cos(theta);
          bodyRoll += 0.24 * math.sin(theta);
          swimAmp = 0.17;
          swimPhase = t * 3.2 + act * math.pi * 8.0;
          flapAngle = 0.42 * math.sin(theta * 2.0);
        case NasukaAction.remoteClick:
          propBlend = propEnvelope(act);
          final click = math.sin(act * math.pi * 6.0).abs();
          bodyYaw += 0.16 * propBlend;
          bodyPitch += 0.08 * click;
          flapAngle = 0.30 * click;
        case NasukaAction.popcorn:
          propBlend = propEnvelope(act);
          final munch = math.sin(act * math.pi * 10.0).abs();
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.05 * munch, bodyPos.z);
          mouthOpen = math.max(mouthOpen, 0.18 + 0.40 * munch);
          flapAngle = 0.22 * munch;
        case NasukaAction.magnifier:
          propBlend = propEnvelope(act);
          final scan = math.sin(act * math.pi * 2.0);
          bodyYaw += 0.34 * scan;
          bodyPitch += 0.10 * math.cos(act * math.pi * 2.0);
          bodyPos = _Vec3(0.08 * scan, bodyPos.y + 0.05 * propBlend, bodyPos.z);
        case NasukaAction.sunglasses:
          propBlend = propEnvelope(act);
          final cool = propBlend.clamp(0.0, 1.0);
          bodyPitch -= 0.12 * cool;
          bodyYaw += 0.22 * cool;
          bodyRoll -= 0.10 * cool;
        case NasukaAction.headphones:
          propBlend = propEnvelope(act);
          final groove = math.sin(act * math.pi * 6.0);
          bodyRoll += 0.18 * groove;
          bodyPos = _Vec3(
            bodyPos.x + 0.05 * groove,
            bodyPos.y + 0.08 * groove.abs(),
            bodyPos.z,
          );
          flapAngle = 0.40 * groove;
          winking = groove > 0.45;
        case NasukaAction.teaBreak:
          propBlend = propEnvelope(act);
          final sip = math.sin(act * math.pi * 2.0).clamp(0.0, 1.0);
          bodyPitch += 0.14 * sip;
          bodyRoll += 0.06 * math.sin(act * math.pi);
          winking = sip > 0.35;
        case NasukaAction.readGuide:
          propBlend = propEnvelope(act);
          final scan = math.sin(act * math.pi * 4.0);
          bodyPitch += 0.16 * propBlend.clamp(0.0, 1.0);
          bodyYaw += 0.14 * scan;
        case NasukaAction.ideaBulb:
          propBlend = propEnvelope(act);
          final pop = act < 0.35
              ? math.sin((act / 0.35) * math.pi)
              : 0.0;
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.20 * pop, bodyPos.z);
          flapAngle = 0.68 * pop + 0.18 * math.sin(act * math.pi * 4.0);
          mouthOpen = math.max(mouthOpen, 0.36 * pop + 0.18);
        case NasukaAction.cheerFlag:
          propBlend = propEnvelope(act);
          final wave = math.sin(act * math.pi * 8.0);
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.14 * wave.abs(), bodyPos.z);
          bodyRoll += 0.16 * wave;
          flapAngle = 0.72 * wave;
          mouthOpen = math.max(mouthOpen, 0.28 + 0.24 * wave.abs());
        case NasukaAction.detective:
          propBlend = propEnvelope(act);
          final poseT = propBlend.clamp(0.0, 1.0);
          bodyYaw += 0.26 * poseT;
          bodyRoll += 0.12 * math.sin(act * math.pi * 2.0);
          bodyPitch -= 0.06 * poseT;
        case NasukaAction.robotCat:
          propBlend = propEnvelope(act);
          robotCatBlend = propBlend.clamp(0.0, 1.0);
          final hover = math.sin(act * math.pi * 3.0);
          bodyPos = _Vec3(
            bodyPos.x + 0.05 * hover,
            bodyPos.y + 0.22 * robotCatBlend + 0.05 * math.cos(act * math.pi * 4.0),
            bodyPos.z,
          );
          bodyYaw += 0.24 * robotCatBlend;
          flapAngle = 0.35 * math.sin(act * math.pi * 6.0);
          mouthOpen = math.max(mouthOpen, 0.24 * robotCatBlend);
        case NasukaAction.chefHat:
          propBlend = propEnvelope(act);
          final toss = math.sin(act * math.pi * 6.0).abs();
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.09 * toss, bodyPos.z);
          bodyRoll += 0.10 * math.sin(act * math.pi * 4.0);
          flapAngle = 0.55 * toss;
        case NasukaAction.heroCape:
          propBlend = propEnvelope(act);
          final hero = propBlend.clamp(0.0, 1.0);
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.16 * hero, bodyPos.z);
          bodyPitch -= 0.16 * hero;
          bodyYaw += 0.18 * hero;
          flapAngle = 0.45 * math.sin(act * math.pi * 4.0);
        case NasukaAction.royalCrown:
          propBlend = propEnvelope(act);
          final regal = math.sin(act * math.pi * 2.0);
          bodyPitch += 0.12 * regal;
          bodyPos = _Vec3(bodyPos.x, bodyPos.y + 0.08 * propBlend.clamp(0.0, 1.0), bodyPos.z);
        case NasukaAction.ninja:
          propBlend = propEnvelope(act);
          final dash = math.sin(act * math.pi * 4.0);
          bodyPos = _Vec3(
            bodyPos.x + 0.14 * dash,
            bodyPos.y + 0.10 * dash.abs(),
            bodyPos.z,
          );
          bodyYaw += 0.24 * propBlend.clamp(0.0, 1.0);
          flapAngle = 0.50 * dash;
      }
    }

    if (isSad && pose.stage != HomeAssistantStage.exiting) {
      mouthOpen = 0.08;
    }

    _Vec3 xform(_Vec3 local) => _transformPoint(
      local,
      worldPos: bodyPos,
      yaw: bodyYaw,
      pitch: bodyPitch,
      roll: bodyRoll,
      scale: bodyScale,
      swimAmp: swimAmp,
      swimPhase: swimPhase,
    );

    // Draw back half of ring -> full seamless Nasuka -> front half of ring -> front head/flipper pass.
    if (hasRing) {
      _drawRingHalf(
        canvas,
        size: size,
        center: ringCenter,
        majorRadius: ringMajor,
        minorRadius: ringMinor,
        yaw: ringYaw,
        pitch: ringPitch,
        isLifebuoy: isLifebuoy,
        opacity: ringOpacity,
        drawBackHalf: true,
      );
    }

    if (bodyOpacity > 0.01) {
      if (pose.stage == HomeAssistantStage.idle && propBlend > 0.01) {
        _drawBackgroundProp(
          canvas,
          size: size,
          xform: xform,
          action: pose.action,
          act: act,
          propBlend: propBlend,
          opacity: bodyOpacity,
        );
      }
      _drawNasukaSlice(
        canvas,
        size: size,
        xform: xform,
        bodyScale: bodyScale,
        opacity: bodyOpacity,
        flapAngle: flapAngle,
        mouthOpen: mouthOpen,
        swimAmp: swimAmp,
        swimPhase: swimPhase,
        winking: winking,
        sad: isSad,
        drawRim: true,
        robotCatBlend: robotCatBlend,
      );
      if (pose.stage == HomeAssistantStage.idle &&
          (propBlend > 0.01 || pose.action == NasukaAction.snooze)) {
        _drawForegroundProp(
          canvas,
          size: size,
          xform: xform,
          action: pose.action,
          act: act,
          propBlend: pose.action == NasukaAction.snooze ? 1.0 : propBlend,
          opacity: bodyOpacity,
          bodyScale: bodyScale,
        );
      }
    }

    if (hasRing) {
      _drawRingHalf(
        canvas,
        size: size,
        center: ringCenter,
        majorRadius: ringMajor,
        minorRadius: ringMinor,
        yaw: ringYaw,
        pitch: ringPitch,
        isLifebuoy: isLifebuoy,
        opacity: ringOpacity,
        drawBackHalf: false,
      );
      if (bodyOpacity > 0.01 && ringCenterZ != null) {
        _drawNasukaSlice(
          canvas,
          size: size,
          xform: xform,
          bodyScale: bodyScale,
          opacity: bodyOpacity,
          flapAngle: flapAngle,
          mouthOpen: mouthOpen,
          swimAmp: swimAmp,
          swimPhase: swimPhase,
          winking: winking,
          sad: isSad,
          ringCutoffWorldZ: ringCenterZ,
          drawBehindRing: false,
          drawRim: false,
        );
      }
    }

    if (splashT >= 0.0) {
      _drawWaterSplash(canvas, size: size, splashT: splashT);
    }
    if (exitBubblesT >= 0.0) {
      _drawExitBubbles(canvas, size: size, progress: exitBubblesT);
    }
  }

  _Vec3 _transformPoint(
    _Vec3 local, {
    required _Vec3 worldPos,
    required double yaw,
    required double pitch,
    required double roll,
    required double scale,
    required double swimAmp,
    required double swimPhase,
  }) {
    final tailWeight = ((-local.z + 0.55).clamp(0.0, 2.0)) / 2.0;
    final swayX = swimAmp * tailWeight * math.sin(swimPhase + local.z * 2.1);
    var p = _Vec3((local.x + swayX) * scale, local.y * scale, local.z * scale);
    p = p.rotateZ(roll).rotateX(pitch).rotateY(yaw);
    return p + worldPos;
  }

  ({Offset screen, double viewZ, double pxPerUnit}) _project(
    _Vec3 world,
    Size size,
  ) {
    final zFromCam = _cameraDist - world.z;
    final safeZ = zFromCam < 0.65 ? 0.65 : zFromCam;
    final focal = math.min(size.width, size.height) * 1.42;
    final sx = size.width * 0.5 + (world.x / safeZ) * focal;
    final sy = size.height * 0.54 - (world.y / safeZ) * focal;
    return (screen: Offset(sx, sy), viewZ: safeZ, pxPerUnit: focal / safeZ);
  }

  List<_SpineNode> _buildSpineNodes(
    Size size,
    _Vec3 Function(_Vec3) xform,
    double bodyScale,
  ) {
    // 26 smooth arched spine spheres: plump forehead, sleek waist, curved-down tail.
    const steps = 26;
    final nodes = <_SpineNode>[];
    for (var i = 0; i < steps; i++) {
      final u = i / (steps - 1); // 0 = front forehead, 1 = tail tip
      final z = 0.84 - u * 2.00; // +0.84 .. -1.16
      // Smooth dolphin-bird arch: rises gently across brow, then sweeps gracefully down.
      final archY = 0.22 + 0.08 * math.sin(u * math.pi * 0.85) - 0.48 * math.pow(u, 2.15);
      // Chubby round head peaking near u=0.18, sleek taper to tail u=1.0.
      final radius = u < 0.18
          ? 0.34 + 0.21 * math.sin((u / 0.18) * math.pi * 0.5)
          : 0.55 - 0.43 * math.pow((u - 0.18) / 0.82, 1.35);
      final w = xform(_Vec3(0, archY, z));
      final p = _project(w, size);
      nodes.add(
        _SpineNode(
          center: w,
          radius: radius * bodyScale,
          screen: p.screen,
          screenRadius: radius * bodyScale * p.pxPerUnit,
          viewZ: p.viewZ,
        ),
      );
    }
    return nodes;
  }

  Path _buildSmoothCapsuleEnvelopePath(List<_SpineNode> nodes) {
    final path = Path()..fillType = PathFillType.nonZero;
    for (var i = 0; i < nodes.length; i++) {
      final n = nodes[i];
      path.addOval(Rect.fromCircle(center: n.screen, radius: n.screenRadius));
      if (i + 1 < nodes.length) {
        final next = nodes[i + 1];
        final d = next.screen - n.screen;
        final dist = d.distance;
        final rDiff = (n.screenRadius - next.screenRadius).abs();
        if (dist > 0.5 && dist > rDiff + 0.2) {
          final dir = Offset(d.dx / dist, d.dy / dist);
          final perp = Offset(-dir.dy, dir.dx);
          final cosA = ((n.screenRadius - next.screenRadius) / dist).clamp(-0.96, 0.96);
          final sinA = math.sqrt(math.max(0.0, 1.0 - cosA * cosA));
          final uTop = Offset(dir.dx * cosA + perp.dx * sinA, dir.dy * cosA + perp.dy * sinA);
          final uBot = Offset(dir.dx * cosA - perp.dx * sinA, dir.dy * cosA - perp.dy * sinA);
          final p1 = n.screen + uTop * n.screenRadius;
          final p2 = next.screen + uTop * next.screenRadius;
          final p3 = next.screen + uBot * next.screenRadius;
          final p4 = n.screen + uBot * n.screenRadius;
          path
            ..moveTo(p1.dx, p1.dy)
            ..lineTo(p4.dx, p4.dy)
            ..lineTo(p3.dx, p3.dy)
            ..lineTo(p2.dx, p2.dy)
            ..close();
        }
      }
    }
    return path;
  }

  void _drawClayBody(
    Canvas canvas,
    List<_SpineNode> nodes,
    double opacity, {
    List<_SpineNode>? shaderBoundsNodes,
    bool drawRim = true,
    double robotCatBlend = 0.0,
  }) {
    if (nodes.isEmpty) return;
    final bodyPath = _buildSmoothCapsuleEnvelopePath(nodes);
    final boundsSource = shaderBoundsNodes ?? nodes;
    final bounds = _buildSmoothCapsuleEnvelopePath(boundsSource).getBounds();
    if (bounds.isEmpty) return;

    final cLight = Color.lerp(_bodyLight, _robotBlueLight, robotCatBlend)!;
    final cMid = Color.lerp(_bodyMid, _robotBlueMid, robotCatBlend)!;
    final cShadow = Color.lerp(_bodyShadow, _robotBlueShadow, robotCatBlend)!;
    final cRim = Color.lerp(_bodyRim, _robotBlueRim, robotCatBlend)!;

    final alpha = (opacity * 255.0).round().clamp(0, 255);
    // 1) Luminous rim pass separating the body from dark backgrounds.
    if (drawRim) {
      canvas.drawPath(
        bodyPath,
        Paint()
          ..color = cRim.withAlpha((cRim.a * opacity * 255).round())
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.3
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 2) Smooth glossy shading fill across the entire silhouette.
    final centerHint = Offset(
      bounds.left + bounds.width * 0.34,
      bounds.top + bounds.height * 0.28,
    );
    final gradRadius = math.max(bounds.width, bounds.height) * 0.85;
    final bodyShader = RadialGradient(
      center: Alignment(
        ((centerHint.dx - bounds.center.dx) / (bounds.width * 0.5)).clamp(-1.0, 1.0),
        ((centerHint.dy - bounds.center.dy) / (bounds.height * 0.5)).clamp(-1.0, 1.0),
      ),
      radius: 1.15,
      colors: [
        cLight.withAlpha(alpha),
        cMid.withAlpha(alpha),
        cShadow.withAlpha(alpha),
      ],
      stops: const [0.0, 0.52, 1.0],
    ).createShader(Rect.fromCircle(center: bounds.center, radius: gradRadius));

    canvas.drawPath(
      bodyPath,
      Paint()
        ..shader = bodyShader
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // 3) Waxy upper-back sheen & soft ambient bounce clipped to silhouette.
    canvas.save();
    canvas.clipPath(bodyPath);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(
          bounds.left + bounds.width * 0.42,
          bounds.top + bounds.height * 0.28,
        ),
        width: bounds.width * 0.56,
        height: bounds.height * 0.18,
      ),
      Paint()
        ..color = const Color(0xFFF5E8FF).withAlpha((0.30 * alpha).round())
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(
          bounds.left + bounds.width * 0.44,
          bounds.bottom - bounds.height * 0.14,
        ),
        width: bounds.width * 0.80,
        height: bounds.height * 0.30,
      ),
      Paint()
        ..color = Color.lerp(const Color(0xFF8A54BD), const Color(0xFF7AD9FF), robotCatBlend)!
            .withAlpha((0.22 * alpha).round())
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.restore();
  }

  void _drawNasukaSlice(
    Canvas canvas, {
    required Size size,
    required _Vec3 Function(_Vec3) xform,
    required double bodyScale,
    required double opacity,
    required double flapAngle,
    required double mouthOpen,
    required double swimAmp,
    required double swimPhase,
    required bool winking,
    required bool sad,
    double? ringCutoffWorldZ,
    bool? drawBehindRing,
    bool drawRim = true,
    double robotCatBlend = 0.0,
  }) {
    final allNodes = _buildSpineNodes(size, xform, bodyScale);
    final nodes = ringCutoffWorldZ == null || drawBehindRing == null
        ? allNodes
        : [
            for (final n in allNodes)
              if (drawBehindRing
                  ? n.center.z < ringCutoffWorldZ
                  : n.center.z >= ringCutoffWorldZ)
                n,
          ];
    final bodyAvgDepth = allNodes.fold<double>(0, (s, n) => s + n.viewZ) / allNodes.length;

    final backParts = <_PartDraw>[];
    final frontParts = <_PartDraw>[];

    bool passesSlice(_Vec3 worldPos) {
      if (ringCutoffWorldZ == null || drawBehindRing == null) return true;
      return drawBehindRing
          ? worldPos.z < ringCutoffWorldZ
          : worldPos.z >= ringCutoffWorldZ;
    }

    void addPart(_Vec3 anchorWorld, double depth, void Function(Canvas) draw) {
      if (!passesSlice(anchorWorld)) return;
      final item = _PartDraw(depth: depth, draw: draw);
      if (depth >= bodyAvgDepth) {
        backParts.add(item);
      } else {
        frontParts.add(item);
      }
    }

    // 1) Dorsal rainbow crest (5 lush curved feathers fanning from a tight crown plume).
    _collectDorsalCrest(size: size, xform: xform, opacity: opacity, addPart: addPart);

    // 2) Tail fluke (bi-lobed white tail tilted cleanly + rainbow feather tips).
    _collectTailFluke(
      size: size,
      xform: xform,
      swimPhase: swimPhase,
      swimAmp: swimAmp,
      opacity: opacity,
      addPart: addPart,
    );

    // 3) Pectoral flippers (left & right).
    for (final side in const [-1.0, 1.0]) {
      _collectPectoralFlipper(
        size: size,
        side: side,
        flapAngle: flapAngle,
        xform: xform,
        opacity: opacity,
        addPart: addPart,
      );
    }

    // 4) Beak (plump rounded grey upper/lower beak + pink mouth).
    _collectBeak(
      size: size,
      xform: xform,
      bodyScale: bodyScale,
      mouthOpen: mouthOpen,
      opacity: opacity,
      addPart: addPart,
    );

    // 5) Large glossy black eyes (determine which visible eye winks).
    var winkSide = 1.0;
    var bestFacing = -1.0;
    for (final side in const [-1.0, 1.0]) {
      final c = xform(_Vec3(side * 0.40, 0.22, 0.62));
      final o = xform(_Vec3(side * 0.68, 0.25, 0.78));
      final facing = (o - c).normalized().dot(
        _Vec3(-c.x, -c.y, _cameraDist - c.z).normalized(),
      );
      if (facing > bestFacing) {
        bestFacing = facing;
        winkSide = side;
      }
    }
    for (final side in const [-1.0, 1.0]) {
      _collectEye(
        size: size,
        side: side,
        xform: xform,
        bodyScale: bodyScale,
        opacity: opacity,
        winking: winking && side == winkSide,
        sad: sad,
        addPart: addPart,
      );
    }

    backParts.sort((a, b) => b.depth.compareTo(a.depth));
    frontParts.sort((a, b) => b.depth.compareTo(a.depth));

    for (final p in backParts) {
      p.draw(canvas);
    }
    _drawClayBody(
      canvas,
      nodes,
      opacity,
      shaderBoundsNodes: allNodes,
      drawRim: drawRim,
      robotCatBlend: robotCatBlend,
    );
    for (final p in frontParts) {
      p.draw(canvas);
    }
  }

  void _drawCurvedFeather(
    Canvas canvas, {
    required Offset base,
    required Offset tip,
    required Color color,
    required double widthPx,
    required double opacity,
  }) {
    final vec = tip - base;
    final len = vec.distance;
    if (len < 1.5) return;
    final dir = Offset(vec.dx / len, vec.dy / len);
    final perp = Offset(-dir.dy, dir.dx);
    final midA = base + dir * (len * 0.42) + perp * (widthPx * 0.58);
    final midB = base + dir * (len * 0.42) - perp * (widthPx * 0.58);

    final path = Path()
      ..moveTo(base.dx, base.dy)
      ..quadraticBezierTo(midA.dx, midA.dy, tip.dx, tip.dy)
      ..quadraticBezierTo(midB.dx, midB.dy, base.dx, base.dy)
      ..close();

    final alpha = (opacity * 255.0).round().clamp(0, 255);
    final lighter = Color.lerp(color, Colors.white, 0.28)!.withAlpha(alpha);
    final deeper = Color.lerp(color, const Color(0xFF1A1E28), 0.16)!.withAlpha(alpha);

    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [lighter, color.withAlpha(alpha), deeper],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(path.getBounds())
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Color.fromARGB((0.22 * alpha).round(), 30, 35, 45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7,
    );
  }

  void _collectDorsalCrest({
    required Size size,
    required _Vec3 Function(_Vec3) xform,
    required double opacity,
    required void Function(_Vec3 anchorWorld, double depth, void Function(Canvas) draw)
    addPart,
  }) {
    // Cluster all 5 crest feathers tightly behind the forehead like a cockatoo plume.
    const featherAngles = <double>[-0.18, 0.08, 0.34, 0.58, 0.80];
    const featherLengths = <double>[0.58, 0.56, 0.52, 0.46, 0.39];
    for (var i = 0; i < _crestPalette.length; i++) {
      final frac = i / (_crestPalette.length - 1);
      final zRoot = 0.22 - frac * 0.18;
      final yRoot = 0.66 - frac * 0.06;
      final a = featherAngles[i];
      final l = featherLengths[i];
      final fanX = (i == 0 ? 0.0 : (i.isEven ? -0.04 : 0.04)) * (0.6 + frac);
      final rootW = xform(_Vec3(0, yRoot, zRoot));
      final tipW = xform(
        _Vec3(
          fanX * 2.1,
          yRoot + l * math.cos(a),
          zRoot - l * math.sin(a) - 0.08,
        ),
      );
      final pRoot = _project(rootW, size);
      final pTip = _project(tipW, size);
      final widthPx = (pTip.screen - pRoot.screen).distance * 0.38;
      final color = _crestPalette[i];
      final depth = (pRoot.viewZ + pTip.viewZ) * 0.5 + 0.05;
      addPart(rootW, depth, (canvas) {
        _drawCurvedFeather(
          canvas,
          base: pRoot.screen,
          tip: pTip.screen,
          color: color,
          widthPx: math.max(5.5, widthPx),
          opacity: opacity,
        );
      });
    }
  }

  void _collectPectoralFlipper({
    required Size size,
    required double side,
    required double flapAngle,
    required _Vec3 Function(_Vec3) xform,
    required double opacity,
    required void Function(_Vec3 anchorWorld, double depth, void Function(Canvas) draw)
    addPart,
  }) {
    _Vec3 wingXform(_Vec3 p) {
      final anchor = _Vec3(side * 0.28, -0.02, 0.16);
      final rel = p - anchor;
      final rot = rel.rotateZ(side * flapAngle);
      return xform(rot + anchor);
    }

    final rootFW = wingXform(_Vec3(side * 0.28, 0.00, 0.28));
    final rootBW = wingXform(_Vec3(side * 0.26, -0.06, -0.02));
    final tipW = wingXform(_Vec3(side * 0.90, -0.46, 0.04));
    final outerMidW = wingXform(_Vec3(side * 0.72, -0.21, 0.24));
    final innerMidW = wingXform(_Vec3(side * 0.58, -0.32, -0.08));

    final pRF = _project(rootFW, size);
    final pRB = _project(rootBW, size);
    final pTip = _project(tipW, size);
    final pOM = _project(outerMidW, size);
    final pIM = _project(innerMidW, size);
    final avgDepth = (pRF.viewZ + pTip.viewZ + pRB.viewZ) / 3.0;

    final tipFeathers = <({Offset base, Offset tip, Color color})>[];
    for (var i = 0; i < _wingTipPalette.length; i++) {
      final frac = i / (_wingTipPalette.length - 1);
      final bW = wingXform(_Vec3(
        side * (0.85 - frac * 0.24),
        -0.41 + frac * 0.10,
        0.04 - frac * 0.14,
      ));
      final tW = wingXform(_Vec3(
        side * (1.12 - frac * 0.30),
        -0.58 + frac * 0.15,
        -0.02 - frac * 0.20,
      ));
      tipFeathers.add((
        base: _project(bW, size).screen,
        tip: _project(tW, size).screen,
        color: _wingTipPalette[i],
      ));
    }

    addPart(tipW, avgDepth, (canvas) {
      for (final f in tipFeathers) {
        final len = (f.tip - f.base).distance;
        _drawCurvedFeather(
          canvas,
          base: f.base,
          tip: f.tip,
          color: f.color,
          widthPx: math.max(5.0, len * 0.46),
          opacity: opacity,
        );
      }

      final wingPath = Path()
        ..moveTo(pRF.screen.dx, pRF.screen.dy)
        ..quadraticBezierTo(pOM.screen.dx, pOM.screen.dy, pTip.screen.dx, pTip.screen.dy)
        ..quadraticBezierTo(pIM.screen.dx, pIM.screen.dy, pRB.screen.dx, pRB.screen.dy)
        ..close();

      final alpha = (opacity * 255.0).round().clamp(0, 255);
      final bounds = wingPath.getBounds();
      canvas.drawPath(
        wingPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _bodyLight.withAlpha(alpha),
              _bodyMid.withAlpha(alpha),
              _bodyShadow.withAlpha(alpha),
            ],
            stops: const [0.0, 0.48, 1.0],
          ).createShader(bounds)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
      // Stroke only from mid-wing outward so the shoulder merges seamlessly into the chest.
      final edgeStart = Offset.lerp(pRF.screen, pOM.screen, 0.45)!;
      final outerEdge = Path()
        ..moveTo(edgeStart.dx, edgeStart.dy)
        ..quadraticBezierTo(pOM.screen.dx, pOM.screen.dy, pTip.screen.dx, pTip.screen.dy)
        ..quadraticBezierTo(pIM.screen.dx, pIM.screen.dy, pRB.screen.dx, pRB.screen.dy);
      canvas.drawPath(
        outerEdge,
        Paint()
          ..color = _bodyRim.withAlpha((_bodyRim.a * opacity * 255).round())
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
    });
  }

  void _collectTailFluke({
    required Size size,
    required _Vec3 Function(_Vec3) xform,
    required double swimPhase,
    required double swimAmp,
    required double opacity,
    required void Function(_Vec3 anchorWorld, double depth, void Function(Canvas) draw)
    addPart,
  }) {
    final tailPitch = swimAmp * 1.8 * math.sin(swimPhase - 1.2);
    // Tilt the bi-lobed tail fluke slightly (roll + pitch) so both wings read cleanly in 3/4 view.
    _Vec3 tailXform(_Vec3 p) {
      const anchor = _Vec3(0.0, -0.24, -1.14);
      final rel = p - anchor;
      final rot = rel.rotateZ(0.42).rotateX(tailPitch - 0.28);
      return xform(rot + anchor);
    }

    final rootW = tailXform(const _Vec3(0, -0.24, -1.10));
    final centerNotchW = tailXform(const _Vec3(0, -0.26, -1.42));
    final lobeLW = tailXform(const _Vec3(-0.62, -0.30, -1.58));
    final lobeRW = tailXform(const _Vec3(0.62, -0.30, -1.58));
    final leadLW = tailXform(const _Vec3(-0.38, -0.25, -1.24));
    final leadRW = tailXform(const _Vec3(0.38, -0.25, -1.24));

    final pRoot = _project(rootW, size);
    final pNotch = _project(centerNotchW, size);
    final pLobeL = _project(lobeLW, size);
    final pLobeR = _project(lobeRW, size);
    final pLeadL = _project(leadLW, size);
    final pLeadR = _project(leadRW, size);

    final tailFeathers = <({Offset base, Offset tip, Color color})>[];
    for (final side in const [-1.0, 1.0]) {
      for (var i = 0; i < _tailTipPalette.length; i++) {
        final frac = i / (_tailTipPalette.length - 1);
        final bW = tailXform(_Vec3(
          side * (0.60 - frac * 0.44),
          -0.30 + frac * 0.03,
          -1.56 + frac * 0.14,
        ));
        final tW = tailXform(_Vec3(
          side * (0.84 - frac * 0.58),
          -0.33 + frac * 0.03,
          -1.78 + frac * 0.14,
        ));
        tailFeathers.add((
          base: _project(bW, size).screen,
          tip: _project(tW, size).screen,
          color: _tailTipPalette[i],
        ));
      }
    }

    final depth = pNotch.viewZ;
    addPart(centerNotchW, depth, (canvas) {
      for (final f in tailFeathers) {
        final len = (f.tip - f.base).distance;
        _drawCurvedFeather(
          canvas,
          base: f.base,
          tip: f.tip,
          color: f.color,
          widthPx: math.max(4.5, len * 0.46),
          opacity: opacity,
        );
      }

      final flukePath = Path()
        ..moveTo(pRoot.screen.dx, pRoot.screen.dy)
        ..quadraticBezierTo(pLeadL.screen.dx, pLeadL.screen.dy, pLobeL.screen.dx, pLobeL.screen.dy)
        ..quadraticBezierTo(
          (pLobeL.screen.dx + pNotch.screen.dx) * 0.5,
          (pLobeL.screen.dy + pNotch.screen.dy) * 0.5 + 3.0,
          pNotch.screen.dx,
          pNotch.screen.dy,
        )
        ..quadraticBezierTo(
          (pLobeR.screen.dx + pNotch.screen.dx) * 0.5,
          (pLobeR.screen.dy + pNotch.screen.dy) * 0.5 + 3.0,
          pLobeR.screen.dx,
          pLobeR.screen.dy,
        )
        ..quadraticBezierTo(pLeadR.screen.dx, pLeadR.screen.dy, pRoot.screen.dx, pRoot.screen.dy)
        ..close();

      final alpha = (opacity * 255.0).round().clamp(0, 255);
      canvas.drawPath(
        flukePath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _bodyLight.withAlpha(alpha),
              _bodyMid.withAlpha(alpha),
              _bodyShadow.withAlpha(alpha),
            ],
            stops: const [0.0, 0.48, 1.0],
          ).createShader(flukePath.getBounds())
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
      canvas.drawPath(
        flukePath,
        Paint()
          ..color = _bodyRim.withAlpha((_bodyRim.a * opacity * 255).round())
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85,
      );
    });
  }

  void _collectBeak({
    required Size size,
    required _Vec3 Function(_Vec3) xform,
    required double bodyScale,
    required double mouthOpen,
    required double opacity,
    required void Function(_Vec3 anchorWorld, double depth, void Function(Canvas) draw)
    addPart,
  }) {
    // Anchor at front snout (z=1.04..1.42) using smooth 3D capsule envelopes so the
    // beak joins the head cleanly without intersecting lines or polygon seams.
    final anchorW = xform(const _Vec3(0, 0.13, 1.18));
    final tipProj = _project(xform(const _Vec3(0, 0.12, 1.38)), size);
    final depth = tipProj.viewZ;
    final alpha = (opacity * 255.0).round().clamp(0, 255);

    final jawAngle = mouthOpen.clamp(0.08, 0.85) * 0.62;
    _Vec3 jaw(_Vec3 p) {
      const hinge = _Vec3(0, 0.11, 1.04);
      final rot = (p - hinge).rotateX(jawAngle);
      return xform(rot + hinge);
    }

    _SpineNode nodeAt(_Vec3 w, double r) {
      final p = _project(w, size);
      return _SpineNode(
        center: w,
        radius: r * bodyScale,
        screen: p.screen,
        screenRadius: r * bodyScale * p.pxPerUnit,
        viewZ: p.viewZ,
      );
    }

    final upperNodes = <_SpineNode>[
      for (var i = 0; i < 10; i++)
        () {
          final t = i / 9.0;
          final y = 0.14 + 0.04 * math.sin(t * math.pi * 0.85) - 0.065 * math.pow(t, 2.2);
          final z = 0.98 + t * 0.41;
          final r = 0.135 * (1.0 - math.pow(t, 1.5) * 0.74);
          return nodeAt(xform(_Vec3(0, y, z)), r);
        }(),
    ];

    final lowerNodes = <_SpineNode>[
      for (var i = 0; i < 8; i++)
        () {
          final t = i / 7.0;
          final y = 0.095 - 0.045 * math.sin(t * math.pi * 0.75) + 0.02 * math.pow(t, 2.0);
          final z = 1.00 + t * 0.34;
          final r = 0.105 * (1.0 - math.pow(t, 1.55) * 0.68);
          return nodeAt(jaw(_Vec3(0, y, z)), r);
        }(),
    ];

    final pHinge = _project(xform(const _Vec3(0, 0.105, 1.00)), size).screen;
    final pUInner = _project(xform(const _Vec3(0, 0.125, 1.31)), size).screen;
    final pLInner = _project(jaw(const _Vec3(0, 0.075, 1.28)), size).screen;

    addPart(anchorW, depth, (canvas) {
      // 1) Lower plump grey capsule beak.
      final lowerPath = _buildSmoothCapsuleEnvelopePath(lowerNodes);
      final lowerBounds = lowerPath.getBounds();
      if (!lowerBounds.isEmpty) {
        canvas.drawPath(
          lowerPath,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_beakLight.withAlpha(alpha), _beakDark.withAlpha(alpha)],
            ).createShader(lowerBounds)
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
      }

      // 2) Warm dark mouth recess + pink tongue inside open jaws.
      if (jawAngle > 0.06) {
        final midFront = Offset.lerp(pUInner, pLInner, 0.5)!;
        final mouthPath = Path()
          ..moveTo(pHinge.dx, pHinge.dy)
          ..lineTo(pUInner.dx, pUInner.dy)
          ..quadraticBezierTo(midFront.dx, midFront.dy, pLInner.dx, pLInner.dy)
          ..lineTo(pHinge.dx, pHinge.dy)
          ..close();
        canvas.drawPath(
          mouthPath,
          Paint()
            ..color = Color.fromARGB(alpha, 62, 45, 48)
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
        final mouthSpan = (pLInner - pHinge).distance;
        if (mouthSpan > 2.0) {
          canvas.save();
          canvas.clipPath(mouthPath);
          final tongueCenter = Offset.lerp(
            Offset.lerp(pHinge, pLInner, 0.55)!,
            pUInner,
            0.22,
          )!;
          canvas.drawOval(
            Rect.fromCenter(
              center: tongueCenter,
              width: mouthSpan * 0.65,
              height: mouthSpan * 0.42,
            ),
            Paint()
              ..color = _mouthPink.withAlpha(alpha)
              ..style = PaintingStyle.fill
              ..isAntiAlias = true,
          );
          canvas.restore();
        }
      }

      // 3) Upper plump rounded grey capsule beak + soft top clay sheen.
      final upperPath = _buildSmoothCapsuleEnvelopePath(upperNodes);
      final upperBounds = upperPath.getBounds();
      if (!upperBounds.isEmpty) {
        canvas.drawPath(
          upperPath,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                _beakHighlight.withAlpha(alpha),
                _beakLight.withAlpha(alpha),
                _beakDark.withAlpha(alpha),
              ],
              stops: const [0.0, 0.52, 1.0],
            ).createShader(upperBounds)
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
        final sheenCenter = Offset.lerp(
          upperNodes[1].screen,
          upperNodes[2].screen,
          0.35,
        )!;
        final sheenRadius = math.max(1.5, upperNodes[1].screenRadius * 0.36);
        canvas.drawCircle(
          Offset(sheenCenter.dx, sheenCenter.dy - sheenRadius * 0.45),
          sheenRadius,
          Paint()
            ..color = Colors.white.withAlpha((0.26 * alpha).round())
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
        );
      }
    });
  }

  void _collectEye({
    required Size size,
    required double side,
    required _Vec3 Function(_Vec3) xform,
    required double bodyScale,
    required double opacity,
    required bool winking,
    required bool sad,
    required void Function(_Vec3 anchorWorld, double depth, void Function(Canvas) draw)
    addPart,
  }) {
    final centerLocal = _Vec3(side * 0.39, 0.27, 0.62);
    final outwardLocal = _Vec3(side * 0.66, 0.30, 0.77);
    final centerW = xform(centerLocal);
    final outW = xform(outwardLocal);
    final eyeNormal = (outW - centerW).normalized();
    final toCam = _Vec3(
      -centerW.x,
      -centerW.y,
      _cameraDist - centerW.z,
    ).normalized();
    final facing = eyeNormal.dot(toCam);
    if (facing <= 0.04) return;

    final proj = _project(centerW, size);
    final radiusPx = 0.145 * bodyScale * proj.pxPerUnit;
    final rx = radiusPx * (0.58 + 0.42 * facing.clamp(0.0, 1.0));
    final ry = radiusPx;
    final alpha = (opacity * 255.0).round().clamp(0, 255);

    addPart(centerW, proj.viewZ - 0.08, (canvas) {
      canvas.save();
      canvas.translate(proj.screen.dx, proj.screen.dy);
      if (winking) {
        final path = Path()
          ..moveTo(-rx * 0.85, ry * 0.15)
          ..quadraticBezierTo(0, -ry * 0.58, rx * 0.85, ry * 0.15);
        final strokeWidth = math.max(2.3, radiusPx * 0.27);
        canvas.drawPath(
          path.shift(const Offset(0, 1.2)),
          Paint()
            ..color = const Color(0xFF230C38).withAlpha((0.75 * alpha).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawPath(
          path,
          Paint()
            ..color = _winkHighlight.withAlpha(alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round,
        );
        canvas.restore();
        return;
      }

      // White sclera ring framing the black iris so dark pupils never merge into purple skin.
      final scleraRect = Rect.fromCenter(
        center: Offset(rx * 0.08, 0),
        width: rx * 2.28,
        height: ry * 2.24,
      );
      canvas.drawOval(
        scleraRect,
        Paint()
          ..color = _eyeSclera.withAlpha(alpha)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );

      final eyeRect = Rect.fromCenter(
        center: Offset.zero,
        width: rx * 2,
        height: ry * 2,
      );
      canvas.drawOval(
        eyeRect,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.25, -0.25),
            radius: 1.0,
            colors: [
              const Color(0xFF282E3D).withAlpha(alpha),
              _eyeBlack.withAlpha(alpha),
            ],
          ).createShader(eyeRect),
      );

      // Glossy catchlights giving the clay-figure sparkle.
      canvas.drawCircle(
        Offset(-rx * 0.28, -ry * 0.28),
        math.max(1.4, rx * 0.30),
        Paint()..color = Colors.white.withAlpha((0.94 * alpha).round()),
      );
      canvas.drawCircle(
        Offset(rx * 0.25, ry * 0.28),
        math.max(0.9, rx * 0.13),
        Paint()..color = Colors.white.withAlpha((0.68 * alpha).round()),
      );

      if (sad) {
        final slope = side < 0 ? 0.36 : -0.36;
        canvas.save();
        canvas.clipPath(Path()..addOval(scleraRect));
        canvas.rotate(slope);
        canvas.drawRect(
          Rect.fromLTRB(-rx * 1.4, -ry * 1.4, rx * 1.4, -ry * 0.16),
          Paint()..color = _bodyMid.withAlpha(alpha),
        );
        canvas.drawLine(
          Offset(-rx * 1.2, -ry * 0.18),
          Offset(rx * 1.2, -ry * 0.18),
          Paint()
            ..color = _sadLidEdge.withAlpha(alpha)
            ..strokeWidth = math.max(1.5, radiusPx * 0.16)
            ..strokeCap = StrokeCap.round,
        );
        canvas.restore();
      }
      canvas.restore();
    });
  }

  void _drawRingHalf(
    Canvas canvas, {
    required Size size,
    required _Vec3 center,
    required double majorRadius,
    required double minorRadius,
    required double yaw,
    required double pitch,
    required bool isLifebuoy,
    required double opacity,
    required bool drawBackHalf,
  }) {
    const segs = 36;
    final pts = <({Offset screen, double pxPerUnit, _Vec3 world, int idx})>[];
    for (var i = 0; i <= segs; i++) {
      final u = (i / segs) * math.pi * 2.0;
      final local = _Vec3(
        majorRadius * math.cos(u),
        majorRadius * math.sin(u),
        0,
      ).rotateX(pitch).rotateY(yaw);
      final w = local + center;
      final p = _project(w, size);
      pts.add((screen: p.screen, pxPerUnit: p.pxPerUnit, world: w, idx: i));
    }

    final alpha = (opacity * 255.0).round().clamp(0, 255);
    if (!isLifebuoy) {
      // Draw translucent bubble ring half as continuous stroke arcs (no beaded overlap).
      final strokeW = math.max(
        5.0,
        minorRadius * 2.0 * pts[segs ~/ 4].pxPerUnit,
      );
      Path? currentArc;
      final arcs = <Path>[];
      for (var i = 0; i < segs; i++) {
        final a = pts[i];
        final b = pts[i + 1];
        final midZ = (a.world.z + b.world.z) * 0.5;
        final isBack = midZ < center.z;
        if (isBack != drawBackHalf) {
          currentArc = null;
          continue;
        }
        if (currentArc == null) {
          currentArc = Path()..moveTo(a.screen.dx, a.screen.dy);
          arcs.add(currentArc);
        }
        currentArc.lineTo(b.screen.dx, b.screen.dy);
      }
      for (final arc in arcs) {
        canvas.drawPath(
          arc,
          Paint()
            ..color = const Color(0xFF9BE7FF).withAlpha((0.46 * alpha).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          arc,
          Paint()
            ..color = Colors.white.withAlpha((0.68 * alpha).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.4, strokeW * 0.25)
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
      return;
    }

    for (var i = 0; i < segs; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final midZ = (a.world.z + b.world.z) * 0.5;
      final isBack = midZ < center.z;
      if (isBack != drawBackHalf) continue;

      final strokeW = math.max(4.0, minorRadius * 2.0 * a.pxPerUnit);
      final stripeIdx = ((i / segs) * 12).floor();
      final baseColor = stripeIdx.isEven
          ? _lifebuoyRed.withAlpha(alpha)
          : _lifebuoyWhite.withAlpha(alpha);

      canvas.drawLine(
        a.screen,
        b.screen,
        Paint()
          ..color = baseColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..strokeCap = StrokeCap.round,
      );

      canvas.drawLine(
        a.screen - Offset(0, strokeW * 0.16),
        b.screen - Offset(0, strokeW * 0.16),
        Paint()
          ..color = Colors.white.withAlpha((0.36 * alpha).round())
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.4, strokeW * 0.24)
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _drawWaterSplash(
    Canvas canvas, {
    required Size size,
    required double splashT,
  }) {
    final fade = (1.0 - splashT).clamp(0.0, 1.0);
    final rippleProj = _project(const _Vec3(-0.04, -0.32, 0.25), size);
    final rippleRx = (0.45 + 1.05 * splashT) * math.min(size.width, size.height) * 0.24;
    final rippleRy = rippleRx * 0.34;
    canvas.drawOval(
      Rect.fromCenter(
        center: rippleProj.screen,
        width: rippleRx * 2,
        height: rippleRy * 2,
      ),
      Paint()
        ..color = Color.fromARGB((fade * 175).round(), 179, 229, 252)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    const dropCount = 16;
    for (var i = 0; i < dropCount; i++) {
      final angle = (i / dropCount) * math.pi * 2.0 + 0.25;
      final speed = 0.65 + (i % 3) * 0.22;
      final r = 0.58 + splashT * 1.15 * speed;
      final x = math.cos(angle) * r;
      final y =
          -0.22 + math.sin(splashT * math.pi) * (0.42 + (i % 4) * 0.10) - splashT * 0.20;
      final z = 0.25 + math.sin(angle) * r * 0.55;
      final proj = _project(_Vec3(x, y, z), size);
      final dropRadius = math.max(2.0, (5.0 - (i % 3) * 1.0) * (1.0 - 0.3 * splashT));
      final color = i.isEven
          ? Color.fromARGB((fade * 230).round(), 225, 245, 254)
          : Color.fromARGB((fade * 215).round(), 129, 212, 250);
      canvas.drawCircle(proj.screen, dropRadius, Paint()..color = color);
    }
  }

  void _drawExitBubbles(
    Canvas canvas, {
    required Size size,
    required double progress,
  }) {
    final fade = (1.0 - math.pow(progress, 2)).clamp(0.0, 1.0);
    for (var i = 0; i < 8; i++) {
      final t = ((progress * 1.4) - i * 0.06).clamp(0.0, 1.0);
      if (t <= 0) continue;
      final x = -0.35 + math.sin(i * 1.7 + t * 4.0) * 0.16;
      final y = 0.06 + t * 0.68 + (i % 3) * 0.08;
      final z = 0.48 - t * 0.45;
      final proj = _project(_Vec3(x, y, z), size);
      final radius = 2.6 + (i % 3) * 1.3;
      canvas.drawCircle(
        proj.screen,
        radius,
        Paint()
          ..color = Color.fromARGB((fade * 200).round(), 225, 245, 254)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
  }

  /// Draws props positioned behind Nasuka's body (e.g., hero cape, pink portal door).
  void _drawBackgroundProp(
    Canvas canvas, {
    required Size size,
    required _Vec3 Function(_Vec3) xform,
    required NasukaAction action,
    required double act,
    required double propBlend,
    required double opacity,
  }) {
    final a = (propBlend.clamp(0.0, 1.0) * opacity * 255.0).round().clamp(0, 255);
    if (a <= 2) return;

    if (action == NasukaAction.heroCape) {
      final neck = _project(xform(const _Vec3(0.0, 0.20, 0.25)), size).screen;
      final flutter = math.sin(act * math.pi * 10.0) * 5.0;
      final capeLen = size.width * 0.36;
      final capeH = size.height * 0.30;
      final path = Path()
        ..moveTo(neck.dx - 4, neck.dy - 2)
        ..quadraticBezierTo(
          neck.dx + capeLen * 0.55,
          neck.dy - capeH * 0.45 + flutter,
          neck.dx + capeLen,
          neck.dy + capeH * 0.10 - flutter,
        )
        ..quadraticBezierTo(
          neck.dx + capeLen * 0.72,
          neck.dy + capeH * 0.65 + flutter * 0.7,
          neck.dx + capeLen * 0.16,
          neck.dy + capeH * 0.55,
        )
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFFFF3B30).withAlpha(a),
              const Color(0xFFC62828).withAlpha(a),
              const Color(0xFF7F0000).withAlpha(a),
            ],
          ).createShader(path.getBounds())
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFFFFD54F).withAlpha((a * 0.85).round())
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    } else if (action == NasukaAction.robotCat) {
      // Pink portal door silhouette softly appearing behind Nasuka
      final doorCenter = Offset(size.width * 0.78, size.height * 0.52);
      final dw = size.width * 0.23 * propBlend.clamp(0.0, 1.0);
      final dh = size.height * 0.44 * propBlend.clamp(0.0, 1.0);
      final outerRect = Rect.fromCenter(
        center: doorCenter,
        width: dw,
        height: dh,
      );
      final doorAlpha = (a * 0.88).round();
      // Frame
      canvas.drawRRect(
        RRect.fromRectAndRadius(outerRect, const Radius.circular(3)),
        Paint()..color = const Color(0xFFF06292).withAlpha(doorAlpha),
      );
      // Warm glowing interior
      final innerRect = outerRect.deflate(2.5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(innerRect, const Radius.circular(2)),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFF59D).withAlpha(doorAlpha),
              const Color(0xFFFFB74D).withAlpha(doorAlpha),
            ],
          ).createShader(innerRect),
      );
      // Slightly ajar pink door leaf + golden doorknob
      final leaf = Path()
        ..moveTo(innerRect.left, innerRect.top)
        ..lineTo(innerRect.left + innerRect.width * 0.58, innerRect.top + 3.0)
        ..lineTo(innerRect.left + innerRect.width * 0.58, innerRect.bottom - 2.0)
        ..lineTo(innerRect.left, innerRect.bottom)
        ..close();
      canvas.drawPath(
        leaf,
        Paint()..color = const Color(0xFFF48FB1).withAlpha(doorAlpha),
      );
      canvas.drawCircle(
        Offset(innerRect.left + innerRect.width * 0.45, innerRect.center.dy),
        2.1,
        Paint()..color = const Color(0xFFFFD54F).withAlpha(doorAlpha),
      );
    }
  }

  /// Draws foreground props, particles & parody costume accessories synced to
  /// Nasuka's live 3D head/chest/flipper anchors.
  void _drawForegroundProp(
    Canvas canvas, {
    required Size size,
    required _Vec3 Function(_Vec3) xform,
    required NasukaAction action,
    required double act,
    required double propBlend,
    required double opacity,
    required double bodyScale,
  }) {
    final pBlend = propBlend.clamp(0.0, 1.0);
    final a = (pBlend * opacity * 255.0).round().clamp(0, 255);
    if (a <= 2) return;

    final headTop = _project(xform(const _Vec3(0.0, 0.72, 0.34)), size);
    final eyePos = _project(xform(const _Vec3(0.32, 0.30, 0.68)), size);
    final cheekPos = _project(xform(const _Vec3(0.36, 0.14, 0.62)), size);
    final neckPos = _project(xform(const _Vec3(0.10, -0.02, 0.58)), size);
    final bellyPos = _project(xform(const _Vec3(0.18, -0.14, 0.34)), size);
    final flipperPos = _project(xform(const _Vec3(0.68, -0.26, 0.24)), size);
    final scalePx = math.min(size.width, size.height) / 120.0;

    switch (action) {
      case NasukaAction.snooze:
        if (act < 0.78) {
          final sleepP = act / 0.78;
          final snout = _project(xform(const _Vec3(0.0, 0.12, 1.32)), size).screen;
          final bubbleR = (3.5 + 3.5 * math.sin(sleepP * math.pi * 3.0).abs()) * scalePx;
          canvas.drawCircle(
            snout + Offset(-bubbleR * 0.8, bubbleR * 0.2),
            bubbleR,
            Paint()..color = const Color(0x99B3E5FC),
          );
          canvas.drawCircle(
            snout + Offset(-bubbleR * 0.8, bubbleR * 0.2),
            bubbleR,
            Paint()
              ..color = const Color(0xDDFFFFFF)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0,
          );
          for (var i = 0; i < 3; i++) {
            final phase = ((sleepP * 1.8 + i * 0.33) % 1.0);
            final zAlpha = ((1.0 - phase) * 230).round().clamp(0, 255);
            final zx = headTop.screen.dx - 8.0 * scalePx + i * 7.0 * scalePx + math.sin(phase * 6.0) * 3.0;
            final zy = headTop.screen.dy - 4.0 * scalePx - phase * 24.0 * scalePx;
            _drawTinyGlyph(
              canvas,
              'Z',
              Offset(zx, zy),
              fontSize: (8.5 + i * 2.2) * scalePx,
              color: Color.fromARGB(zAlpha, 129, 212, 250),
            );
          }
        }
      case NasukaAction.blushShy:
        final blushPaint = Paint()
          ..color = const Color(0xFFFF6E9C).withAlpha((a * 0.65).round())
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0);
        canvas.drawOval(
          Rect.fromCenter(
            center: cheekPos.screen + Offset(3.0 * scalePx, 3.0 * scalePx),
            width: 12.0 * scalePx,
            height: 7.0 * scalePx,
          ),
          blushPaint,
        );
      case NasukaAction.heartPop:
        for (var i = 0; i < 5; i++) {
          final phase = ((act * 1.5 + i * 0.18) % 1.0);
          final hAlpha = ((1.0 - phase) * a).round().clamp(0, 255);
          final angle = -math.pi * 0.85 + i * 0.42;
          final dist = (18.0 + phase * 28.0) * scalePx;
          final c = headTop.screen +
              Offset(math.cos(angle) * dist, math.sin(angle) * dist - 4.0);
          if (i.isEven) {
            _drawMiniHeart(
              canvas,
              center: c,
              size: (5.5 + (i % 2) * 1.8) * scalePx,
              color: const Color(0xFFFF5C8D).withAlpha(hAlpha),
            );
          } else {
            _drawSparkleStar(
              canvas,
              center: c,
              radius: 5.5 * scalePx,
              color: const Color(0xFFFFD54F).withAlpha(hAlpha),
            );
          }
        }
      case NasukaAction.remoteClick:
        final rCenter = flipperPos.screen + Offset(-12.0 * scalePx, 2.0 * scalePx);
        canvas.save();
        canvas.translate(rCenter.dx, rCenter.dy);
        canvas.rotate(-0.48);
        final rRect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: 11.0 * scalePx,
            height: 22.0 * scalePx,
          ),
          Radius.circular(3.0 * scalePx),
        );
        canvas.drawRRect(rRect, Paint()..color = const Color(0xFF262A34).withAlpha(a));
        canvas.drawRRect(
          rRect,
          Paint()
            ..color = const Color(0xFF9EA6B8).withAlpha(a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9,
        );
        // Power red button + 4 colorful buttons
        canvas.drawCircle(
          Offset(0, -6.5 * scalePx),
          1.7 * scalePx,
          Paint()..color = const Color(0xFFFF5252).withAlpha(a),
        );
        const btnColors = [
          Color(0xFF40C4FF),
          Color(0xFFFFD740),
          Color(0xFF69F0AE),
          Color(0xFFFF6E9C),
        ];
        for (var i = 0; i < 4; i++) {
          canvas.drawCircle(
            Offset((i.isEven ? -2.2 : 2.2) * scalePx, (-1.0 + (i ~/ 2) * 4.2) * scalePx),
            1.3 * scalePx,
            Paint()..color = btnColors[i].withAlpha(a),
          );
        }
        // Infrared pulse waves from tip
        final pulse = (act * 4.0) % 1.0;
        for (var k = 0; k < 2; k++) {
          final rp = (pulse + k * 0.45) % 1.0;
          final waveA = ((1.0 - rp) * a).round().clamp(0, 255);
          canvas.drawArc(
            Rect.fromCircle(
              center: Offset(0, -11.5 * scalePx),
              radius: (4.0 + rp * 11.0) * scalePx,
            ),
            -math.pi * 0.85,
            math.pi * 0.70,
            false,
            Paint()
              ..color = const Color(0xFF40C4FF).withAlpha(waveA)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4,
          );
        }
        canvas.restore();
      case NasukaAction.popcorn:
        final bCenter = flipperPos.screen + Offset(-16.0 * scalePx, 6.0 * scalePx);
        final bw = 18.0 * scalePx;
        final bh = 18.0 * scalePx;
        final bucket = Path()
          ..moveTo(bCenter.dx - bw * 0.55, bCenter.dy - bh * 0.45)
          ..lineTo(bCenter.dx + bw * 0.55, bCenter.dy - bh * 0.45)
          ..lineTo(bCenter.dx + bw * 0.38, bCenter.dy + bh * 0.50)
          ..lineTo(bCenter.dx - bw * 0.38, bCenter.dy + bh * 0.50)
          ..close();
        canvas.drawPath(bucket, Paint()..color = const Color(0xFFFFF8E1).withAlpha(a));
        canvas.save();
        canvas.clipPath(bucket);
        for (var s = -2; s <= 2; s += 2) {
          canvas.drawRect(
            Rect.fromLTWH(
              bCenter.dx + s * bw * 0.20 - bw * 0.08,
              bCenter.dy - bh * 0.5,
              bw * 0.16,
              bh * 1.1,
            ),
            Paint()..color = const Color(0xFFE53935).withAlpha(a),
          );
        }
        canvas.restore();
        canvas.drawPath(
          bucket,
          Paint()
            ..color = const Color(0xFFB71C1C).withAlpha((a * 0.7).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9,
        );
        // Fluffy popcorn mound + jumping kernels
        for (var i = 0; i < 6; i++) {
          final kx = bCenter.dx + (-6.5 + i * 2.6) * scalePx;
          final ky = bCenter.dy - bh * 0.52 - (i.isEven ? 2.5 : 0.8) * scalePx;
          canvas.drawCircle(
            Offset(kx, ky),
            3.2 * scalePx,
            Paint()..color = const Color(0xFFFFF3C4).withAlpha(a),
          );
        }
        final hopT = (act * 5.0) % 1.0;
        final flyY = bCenter.dy - bh * 0.6 - math.sin(hopT * math.pi) * 14.0 * scalePx;
        canvas.drawCircle(
          Offset(bCenter.dx - 4.0 * scalePx * hopT, flyY),
          2.6 * scalePx,
          Paint()..color = const Color(0xFFFFF9C4).withAlpha(a),
        );
      case NasukaAction.magnifier:
        final mCenter = eyePos.screen + Offset(-16.0 * scalePx, 2.0 * scalePx);
        final lensR = 11.5 * scalePx;
        // Handle
        canvas.drawLine(
          mCenter + Offset(lensR * 0.72, lensR * 0.72),
          mCenter + Offset(lensR * 1.65, lensR * 1.65),
          Paint()
            ..color = const Color(0xFF5D4037).withAlpha(a)
            ..strokeWidth = 3.6 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        // Translucent cyan glass lens
        canvas.drawCircle(
          mCenter,
          lensR,
          Paint()..color = const Color(0xFF80D8FF).withAlpha((a * 0.34).round()),
        );
        // Specular glint on lens
        canvas.drawArc(
          Rect.fromCircle(center: mCenter, radius: lensR * 0.68),
          -math.pi * 0.82,
          math.pi * 0.38,
          false,
          Paint()
            ..color = Colors.white.withAlpha((a * 0.85).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        // Metallic rim
        canvas.drawCircle(
          mCenter,
          lensR,
          Paint()
            ..color = const Color(0xFFE0E5EC).withAlpha(a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4 * scalePx,
        );
      case NasukaAction.sunglasses:
        final dropDy = (1.0 - pBlend) * -18.0 * scalePx;
        final gCenter = eyePos.screen + Offset(-3.0 * scalePx, dropDy);
        final lensW = 14.0 * scalePx;
        final lensH = 9.0 * scalePx;
        final leftLens = RRect.fromRectAndRadius(
          Rect.fromCenter(center: gCenter + Offset(-lensW * 0.56, 0), width: lensW, height: lensH),
          Radius.circular(3.0 * scalePx),
        );
        final rightLens = RRect.fromRectAndRadius(
          Rect.fromCenter(center: gCenter + Offset(lensW * 0.42, 0), width: lensW * 0.92, height: lensH),
          Radius.circular(3.0 * scalePx),
        );
        final framePaint = Paint()..color = const Color(0xFF14171F).withAlpha(a);
        canvas.drawRRect(leftLens, framePaint);
        canvas.drawRRect(rightLens, framePaint);
        canvas.drawLine(
          gCenter + Offset(-lensW * 0.1, -1.5 * scalePx),
          gCenter + Offset(lensW * 0.1, -1.5 * scalePx),
          Paint()
            ..color = const Color(0xFF14171F).withAlpha(a)
            ..strokeWidth = 2.2 * scalePx,
        );
        // Travelling shine streak
        final glintT = ((act - 0.25) / 0.5).clamp(0.0, 1.0);
        if (glintT > 0 && glintT < 1) {
          final gx = gCenter.dx - lensW + glintT * lensW * 2.0;
          canvas.drawLine(
            Offset(gx - 3.0, gCenter.dy + 3.0),
            Offset(gx + 3.0, gCenter.dy - 3.0),
            Paint()
              ..color = Colors.white.withAlpha((a * 0.85).round())
              ..strokeWidth = 2.0 * scalePx
              ..strokeCap = StrokeCap.round,
          );
        }
      case NasukaAction.headphones:
        final bandCenter = headTop.screen + Offset(2.0 * scalePx, 10.0 * scalePx);
        final bandR = 16.0 * scalePx;
        canvas.drawArc(
          Rect.fromCircle(center: bandCenter, radius: bandR),
          -math.pi * 0.92,
          math.pi * 0.84,
          false,
          Paint()
            ..color = const Color(0xFFFF4081).withAlpha(a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        // Ear cup
        final cupPos = cheekPos.screen + Offset(9.0 * scalePx, -5.0 * scalePx);
        canvas.drawOval(
          Rect.fromCenter(center: cupPos, width: 10.0 * scalePx, height: 13.0 * scalePx),
          Paint()..color = const Color(0xFF263238).withAlpha(a),
        );
        canvas.drawOval(
          Rect.fromCenter(center: cupPos, width: 6.5 * scalePx, height: 9.0 * scalePx),
          Paint()..color = const Color(0xFFFF80AB).withAlpha(a),
        );
        // Floating music notes
        for (var i = 0; i < 3; i++) {
          final phase = ((act * 1.8 + i * 0.33) % 1.0);
          final nAlpha = ((1.0 - phase) * a).round().clamp(0, 255);
          _drawTinyGlyph(
            canvas,
            i.isEven ? '♪' : '♫',
            headTop.screen +
                Offset(
                  (-18.0 + i * 16.0 + math.sin(phase * 6.0) * 4.0) * scalePx,
                  (-6.0 - phase * 22.0) * scalePx,
                ),
            fontSize: 12.0 * scalePx,
            color: (i == 0
                    ? const Color(0xFFFF4081)
                    : i == 1
                    ? const Color(0xFF40C4FF)
                    : const Color(0xFFFFD740))
                .withAlpha(nAlpha),
          );
        }
      case NasukaAction.teaBreak:
        final cupCenter = flipperPos.screen + Offset(-14.0 * scalePx, 4.0 * scalePx);
        final cupRect = RRect.fromRectAndCorners(
          Rect.fromCenter(center: cupCenter, width: 15.0 * scalePx, height: 13.0 * scalePx),
          bottomLeft: Radius.circular(4.0 * scalePx),
          bottomRight: Radius.circular(4.0 * scalePx),
          topLeft: Radius.circular(1.5 * scalePx),
          topRight: Radius.circular(1.5 * scalePx),
        );
        // Handle
        canvas.drawArc(
          Rect.fromCenter(
            center: cupCenter + Offset(7.5 * scalePx, 0),
            width: 7.0 * scalePx,
            height: 7.5 * scalePx,
          ),
          -math.pi * 0.5,
          math.pi,
          false,
          Paint()
            ..color = const Color(0xFFFFF8E1).withAlpha(a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0 * scalePx,
        );
        canvas.drawRRect(cupRect, Paint()..color = const Color(0xFFFFF3E0).withAlpha(a));
        canvas.drawRRect(
          cupRect,
          Paint()
            ..color = const Color(0xFF8D6E63).withAlpha((a * 0.75).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9,
        );
        // Rising steam curls
        for (var i = 0; i < 2; i++) {
          final sp = ((act * 1.8 + i * 0.5) % 1.0);
          final steamA = ((1.0 - sp) * a * 0.75).round().clamp(0, 255);
          final base = cupCenter + Offset((-3.0 + i * 6.0) * scalePx, -8.0 * scalePx - sp * 10.0 * scalePx);
          final steam = Path()
            ..moveTo(base.dx, base.dy)
            ..quadraticBezierTo(base.dx - 3.0, base.dy - 4.0, base.dx + 1.5, base.dy - 8.0);
          canvas.drawPath(
            steam,
            Paint()
              ..color = Colors.white.withAlpha(steamA)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..strokeCap = StrokeCap.round,
          );
        }
      case NasukaAction.readGuide:
        final bCenter = flipperPos.screen + Offset(-16.0 * scalePx, 4.0 * scalePx);
        final bw = 12.0 * scalePx;
        final bh = 14.0 * scalePx;
        final leftPage = Path()
          ..moveTo(bCenter.dx, bCenter.dy - bh * 0.45)
          ..lineTo(bCenter.dx - bw, bCenter.dy - bh * 0.58)
          ..lineTo(bCenter.dx - bw, bCenter.dy + bh * 0.45)
          ..lineTo(bCenter.dx, bCenter.dy + bh * 0.55)
          ..close();
        final rightPage = Path()
          ..moveTo(bCenter.dx, bCenter.dy - bh * 0.45)
          ..lineTo(bCenter.dx + bw, bCenter.dy - bh * 0.58)
          ..lineTo(bCenter.dx + bw, bCenter.dy + bh * 0.45)
          ..lineTo(bCenter.dx, bCenter.dy + bh * 0.55)
          ..close();
        canvas.drawPath(leftPage, Paint()..color = const Color(0xFFFDFDFD).withAlpha(a));
        canvas.drawPath(rightPage, Paint()..color = const Color(0xFFF1F4FA).withAlpha(a));
        final stroke = Paint()
          ..color = const Color(0xFF455A64).withAlpha(a)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0;
        canvas.drawPath(leftPage, stroke);
        canvas.drawPath(rightPage, stroke);
        // Colorful tiny EPG strips inside the booklet
        const stripColors = [Color(0xFF42A5F5), Color(0xFFEF5350), Color(0xFF66BB6A)];
        for (var i = 0; i < 3; i++) {
          canvas.drawLine(
            Offset(bCenter.dx - bw * 0.78, bCenter.dy - bh * 0.25 + i * 3.8 * scalePx),
            Offset(bCenter.dx - bw * 0.20, bCenter.dy - bh * 0.18 + i * 3.8 * scalePx),
            Paint()
              ..color = stripColors[i].withAlpha(a)
              ..strokeWidth = 1.6 * scalePx,
          );
          canvas.drawLine(
            Offset(bCenter.dx + bw * 0.20, bCenter.dy - bh * 0.18 + i * 3.8 * scalePx),
            Offset(bCenter.dx + bw * 0.78, bCenter.dy - bh * 0.25 + i * 3.8 * scalePx),
            Paint()
              ..color = stripColors[(i + 1) % 3].withAlpha(a)
              ..strokeWidth = 1.6 * scalePx,
          );
        }
      case NasukaAction.ideaBulb:
        final bulbCenter = headTop.screen + Offset(-4.0 * scalePx, -16.0 * scalePx);
        final r = 7.5 * scalePx;
        // Soft yellow glow halo
        canvas.drawCircle(
          bulbCenter,
          r * 1.75,
          Paint()
            ..color = const Color(0xFFFFEB3B).withAlpha((a * 0.38).round())
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0),
        );
        // Bulb glass
        canvas.drawCircle(
          bulbCenter,
          r,
          Paint()
            ..shader = RadialGradient(
              colors: [
                const Color(0xFFFFFFE0).withAlpha(a),
                const Color(0xFFFFD600).withAlpha(a),
              ],
            ).createShader(Rect.fromCircle(center: bulbCenter, radius: r)),
        );
        // Screw base
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: bulbCenter + Offset(0, r * 1.08),
              width: r * 0.9,
              height: r * 0.55,
            ),
            const Radius.circular(1.5),
          ),
          Paint()..color = const Color(0xFF90A4AE).withAlpha(a),
        );
        // Radiating flash rays
        for (var i = 0; i < 6; i++) {
          final ang = -math.pi + (i / 5.0) * math.pi;
          final inner = bulbCenter + Offset(math.cos(ang) * r * 1.35, math.sin(ang) * r * 1.35);
          final outer = bulbCenter + Offset(math.cos(ang) * r * 1.95, math.sin(ang) * r * 1.95);
          canvas.drawLine(
            inner,
            outer,
            Paint()
              ..color = const Color(0xFFFFC107).withAlpha(a)
              ..strokeWidth = 1.6 * scalePx
              ..strokeCap = StrokeCap.round,
          );
        }
      case NasukaAction.cheerFlag:
        final grip = flipperPos.screen + Offset(-8.0 * scalePx, 2.0 * scalePx);
        final waveAngle = -0.35 + 0.45 * math.sin(act * math.pi * 8.0);
        canvas.save();
        canvas.translate(grip.dx, grip.dy);
        canvas.rotate(waveAngle);
        canvas.drawLine(
          Offset(0, 6.0 * scalePx),
          Offset(0, -24.0 * scalePx),
          Paint()
            ..color = const Color(0xFFECEFF1).withAlpha(a)
            ..strokeWidth = 2.0 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        final flagPath = Path()
          ..moveTo(0, -24.0 * scalePx)
          ..quadraticBezierTo(
            10.0 * scalePx,
            -27.0 * scalePx + math.sin(act * math.pi * 12.0) * 3.0,
            19.0 * scalePx,
            -19.0 * scalePx,
          )
          ..lineTo(0, -13.0 * scalePx)
          ..close();
        canvas.drawPath(flagPath, Paint()..color = const Color(0xFFFF3D57).withAlpha(a));
        canvas.drawPath(
          flagPath,
          Paint()
            ..color = Colors.white.withAlpha((a * 0.85).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        canvas.restore();
      case NasukaAction.detective:
        // Classic round/rimmed detective glasses with dramatic anime glint
        final gCenter = eyePos.screen + Offset(-2.0 * scalePx, 0.0);
        final lensR = 7.4 * scalePx;
        final leftC = gCenter + Offset(-lensR * 1.05, 0);
        final rightC = gCenter + Offset(lensR * 0.72, 0);
        for (final c in [leftC, rightC]) {
          canvas.drawCircle(
            c,
            lensR,
            Paint()..color = const Color(0xFFE3F2FD).withAlpha((a * 0.52).round()),
          );
          // White dramatic lens reflection
          canvas.drawLine(
            c + Offset(-lensR * 0.45, -lensR * 0.35),
            c + Offset(lensR * 0.15, lensR * 0.45),
            Paint()
              ..color = Colors.white.withAlpha((a * 0.92).round())
              ..strokeWidth = 2.0 * scalePx
              ..strokeCap = StrokeCap.round,
          );
          canvas.drawCircle(
            c,
            lensR,
            Paint()
              ..color = const Color(0xFF1F2430).withAlpha(a)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.8 * scalePx,
          );
        }
        canvas.drawLine(
          leftC + Offset(lensR * 0.9, 0),
          rightC - Offset(lensR * 0.9, 0),
          Paint()
            ..color = const Color(0xFF1F2430).withAlpha(a)
            ..strokeWidth = 1.6 * scalePx,
        );
        // Signature bright red bow tie at throat
        final bowC = neckPos.screen + Offset(-4.0 * scalePx, 6.0 * scalePx);
        final bowW = 9.0 * scalePx;
        final bowH = 5.5 * scalePx;
        final bowPath = Path()
          ..moveTo(bowC.dx, bowC.dy)
          ..lineTo(bowC.dx - bowW, bowC.dy - bowH)
          ..lineTo(bowC.dx - bowW, bowC.dy + bowH)
          ..close()
          ..moveTo(bowC.dx, bowC.dy)
          ..lineTo(bowC.dx + bowW, bowC.dy - bowH)
          ..lineTo(bowC.dx + bowW, bowC.dy + bowH)
          ..close();
        canvas.drawPath(bowPath, Paint()..color = const Color(0xFFE53935).withAlpha(a));
        canvas.drawCircle(
          bowC,
          2.6 * scalePx,
          Paint()..color = const Color(0xFFB71C1C).withAlpha(a),
        );
        // Sparkle near glasses corner
        _drawSparkleStar(
          canvas,
          center: leftC + Offset(-lensR * 0.85, -lensR * 0.75),
          radius: (4.5 + 2.0 * math.sin(act * math.pi * 6.0).abs()) * scalePx,
          color: const Color(0xFFFFFFFF).withAlpha(a),
        );
      case NasukaAction.robotCat:
        // White belly + semi-circular fourth-dimensional pocket
        final bC = bellyPos.screen + Offset(-2.0 * scalePx, 5.0 * scalePx);
        canvas.drawOval(
          Rect.fromCenter(center: bC, width: 22.0 * scalePx, height: 17.0 * scalePx),
          Paint()..color = Colors.white.withAlpha((a * 0.94).round()),
        );
        final pocketRect = Rect.fromCenter(
          center: bC + Offset(0, 1.5 * scalePx),
          width: 13.0 * scalePx,
          height: 11.0 * scalePx,
        );
        canvas.drawArc(
          pocketRect,
          0.0,
          math.pi,
          true,
          Paint()
            ..color = const Color(0xFF263238).withAlpha((a * 0.78).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * scalePx,
        );
        // Red collar + golden bell
        final colC = neckPos.screen + Offset(-2.0 * scalePx, 4.0 * scalePx);
        canvas.drawArc(
          Rect.fromCenter(center: colC + Offset(0, -3.0 * scalePx), width: 24.0 * scalePx, height: 10.0 * scalePx),
          0.25,
          math.pi - 0.5,
          false,
          Paint()
            ..color = const Color(0xFFE53935).withAlpha(a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        final bellC = colC + Offset(-3.0 * scalePx, 3.0 * scalePx);
        canvas.drawCircle(bellC, 4.2 * scalePx, Paint()..color = const Color(0xFFFFD54F).withAlpha(a));
        canvas.drawLine(
          bellC + Offset(-3.5 * scalePx, 0),
          bellC + Offset(3.5 * scalePx, 0),
          Paint()
            ..color = const Color(0xFFBF360C).withAlpha(a)
            ..strokeWidth = 1.0,
        );
        canvas.drawCircle(bellC + Offset(0, 1.8 * scalePx), 1.0 * scalePx, Paint()..color = const Color(0xFF4E342E).withAlpha(a));
        // 3 whiskers on cheek
        for (var w = -1; w <= 1; w++) {
          final start = cheekPos.screen + Offset(1.0 * scalePx, (w * 3.0) * scalePx);
          final end = start + Offset(10.0 * scalePx, (w * 2.5) * scalePx);
          canvas.drawLine(
            start,
            end,
            Paint()
              ..color = const Color(0xFF1F2430).withAlpha(a)
              ..strokeWidth = 1.1 * scalePx
              ..strokeCap = StrokeCap.round,
          );
        }
        // Spinning yellow bamboo-copter propeller atop the head!
        final propBase = headTop.screen + Offset(0, 2.0 * scalePx);
        final propTop = propBase + Offset(0, -10.0 * scalePx);
        canvas.drawArc(
          Rect.fromCenter(center: propBase, width: 7.0 * scalePx, height: 4.5 * scalePx),
          math.pi,
          math.pi,
          true,
          Paint()..color = const Color(0xFFFFCA28).withAlpha(a),
        );
        canvas.drawLine(
          propBase,
          propTop,
          Paint()
            ..color = const Color(0xFFFFCA28).withAlpha(a)
            ..strokeWidth = 2.0 * scalePx,
        );
        final spinWidth = (4.0 + 14.0 * math.cos(act * math.pi * 24.0).abs()) * scalePx;
        canvas.drawOval(
          Rect.fromCenter(center: propTop, width: spinWidth * 2.0, height: 3.4 * scalePx),
          Paint()..color = const Color(0xFFFFEB3B).withAlpha((a * 0.92).round()),
        );
      case NasukaAction.chefHat:
        final hatBase = headTop.screen + Offset(-1.0 * scalePx, 1.0 * scalePx);
        final bandRect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: hatBase + Offset(0, -4.0 * scalePx), width: 20.0 * scalePx, height: 8.0 * scalePx),
          Radius.circular(2.0 * scalePx),
        );
        final hatFill = Paint()..color = Colors.white.withAlpha(a);
        final hatStroke = Paint()
          ..color = const Color(0xFFB0BEC5).withAlpha(a)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0;
        for (final off in [
          Offset(-6.5 * scalePx, -11.0 * scalePx),
          Offset(0, -13.5 * scalePx),
          Offset(6.5 * scalePx, -11.0 * scalePx),
        ]) {
          canvas.drawCircle(hatBase + off, 6.5 * scalePx, hatFill);
          canvas.drawCircle(hatBase + off, 6.5 * scalePx, hatStroke);
        }
        canvas.drawRRect(bandRect, hatFill);
        canvas.drawRRect(bandRect, hatStroke);
        // Tiny frying pan with sunny-side-up egg
        final panC = flipperPos.screen + Offset(-15.0 * scalePx, 4.0 * scalePx);
        canvas.drawLine(
          panC + Offset(7.0 * scalePx, 2.0 * scalePx),
          panC + Offset(16.0 * scalePx, 6.0 * scalePx),
          Paint()
            ..color = const Color(0xFF455A64).withAlpha(a)
            ..strokeWidth = 2.4 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawOval(
          Rect.fromCenter(center: panC, width: 16.0 * scalePx, height: 10.0 * scalePx),
          Paint()..color = const Color(0xFF37474F).withAlpha(a),
        );
        canvas.drawOval(
          Rect.fromCenter(center: panC, width: 9.0 * scalePx, height: 5.5 * scalePx),
          Paint()..color = Colors.white.withAlpha(a),
        );
        canvas.drawCircle(
          panC,
          2.2 * scalePx,
          Paint()..color = const Color(0xFFFFB300).withAlpha(a),
        );
      case NasukaAction.heroCape:
        // Stylish hero eye mask across eyes
        final maskC = eyePos.screen + Offset(-2.0 * scalePx, 0);
        final maskPath = Path()
          ..moveTo(maskC.dx - 13.0 * scalePx, maskC.dy - 4.0 * scalePx)
          ..quadraticBezierTo(maskC.dx, maskC.dy - 1.5 * scalePx, maskC.dx + 12.0 * scalePx, maskC.dy - 4.0 * scalePx)
          ..lineTo(maskC.dx + 10.0 * scalePx, maskC.dy + 4.0 * scalePx)
          ..quadraticBezierTo(maskC.dx, maskC.dy + 1.5 * scalePx, maskC.dx - 11.0 * scalePx, maskC.dy + 4.0 * scalePx)
          ..close();
        canvas.drawPath(maskPath, Paint()..color = const Color(0xFFD32F2F).withAlpha((a * 0.88).round()));
        // Eye slits
        canvas.drawOval(
          Rect.fromCenter(center: maskC + Offset(-4.5 * scalePx, 0), width: 5.5 * scalePx, height: 3.4 * scalePx),
          Paint()..color = Colors.white.withAlpha(a),
        );
        canvas.drawOval(
          Rect.fromCenter(center: maskC + Offset(4.2 * scalePx, 0), width: 4.5 * scalePx, height: 3.0 * scalePx),
          Paint()..color = Colors.white.withAlpha(a),
        );
      case NasukaAction.royalCrown:
        final cBase = headTop.screen + Offset(0, 1.0 * scalePx);
        final cw = 20.0 * scalePx;
        final ch = 13.0 * scalePx;
        final crown = Path()
          ..moveTo(cBase.dx - cw * 0.45, cBase.dy)
          ..lineTo(cBase.dx - cw * 0.52, cBase.dy - ch * 0.85)
          ..lineTo(cBase.dx - cw * 0.22, cBase.dy - ch * 0.42)
          ..lineTo(cBase.dx, cBase.dy - ch)
          ..lineTo(cBase.dx + cw * 0.22, cBase.dy - ch * 0.42)
          ..lineTo(cBase.dx + cw * 0.52, cBase.dy - ch * 0.85)
          ..lineTo(cBase.dx + cw * 0.45, cBase.dy)
          ..close();
        canvas.drawPath(
          crown,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFFFFF176).withAlpha(a),
                const Color(0xFFFFB300).withAlpha(a),
              ],
            ).createShader(crown.getBounds()),
        );
        canvas.drawPath(
          crown,
          Paint()
            ..color = const Color(0xFFE65100).withAlpha((a * 0.75).round())
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        // Ruby & sapphire jewels
        canvas.drawCircle(cBase + Offset(0, -ch * 0.35), 2.1 * scalePx, Paint()..color = const Color(0xFFE53935).withAlpha(a));
        canvas.drawCircle(cBase + Offset(-cw * 0.28, -ch * 0.28), 1.6 * scalePx, Paint()..color = const Color(0xFF1E88E5).withAlpha(a));
        canvas.drawCircle(cBase + Offset(cw * 0.28, -ch * 0.28), 1.6 * scalePx, Paint()..color = const Color(0xFF43A047).withAlpha(a));
        _drawSparkleStar(
          canvas,
          center: cBase + Offset(cw * 0.55, -ch * 0.9),
          radius: (4.0 + 2.0 * math.sin(act * math.pi * 6.0).abs()) * scalePx,
          color: const Color(0xFFFFF59D).withAlpha(a),
        );
      case NasukaAction.ninja:
        // Red headband + fluttering tails
        final bandC = headTop.screen + Offset(0, 7.0 * scalePx);
        canvas.drawLine(
          bandC + Offset(-12.0 * scalePx, 1.5 * scalePx),
          bandC + Offset(12.0 * scalePx, -1.5 * scalePx),
          Paint()
            ..color = const Color(0xFFD32F2F).withAlpha(a)
            ..strokeWidth = 3.8 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        final tailWave = math.sin(act * math.pi * 10.0) * 3.5;
        canvas.drawLine(
          bandC + Offset(11.0 * scalePx, -1.5 * scalePx),
          bandC + Offset(22.0 * scalePx, -4.0 * scalePx + tailWave),
          Paint()
            ..color = const Color(0xFFE53935).withAlpha(a)
            ..strokeWidth = 2.2 * scalePx
            ..strokeCap = StrokeCap.round,
        );
        // Spinning metallic shuriken
        final sCenter = flipperPos.screen + Offset(-16.0 * scalePx, -4.0 * scalePx);
        canvas.save();
        canvas.translate(sCenter.dx, sCenter.dy);
        canvas.rotate(act * math.pi * 10.0);
        final sr = 8.5 * scalePx;
        final shuriken = Path();
        for (var i = 0; i < 4; i++) {
          final ang = i * math.pi * 0.5;
          final tip = Offset(math.cos(ang) * sr, math.sin(ang) * sr);
          final side = Offset(math.cos(ang + 0.55) * sr * 0.34, math.sin(ang + 0.55) * sr * 0.34);
          if (i == 0) {
            shuriken.moveTo(tip.dx, tip.dy);
          } else {
            shuriken.lineTo(tip.dx, tip.dy);
          }
          shuriken.lineTo(side.dx, side.dy);
        }
        shuriken.close();
        canvas.drawPath(shuriken, Paint()..color = const Color(0xFFCFD8DC).withAlpha(a));
        canvas.drawPath(
          shuriken,
          Paint()
            ..color = const Color(0xFF37474F).withAlpha(a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9,
        );
        canvas.drawCircle(Offset.zero, 2.0 * scalePx, Paint()..color = const Color(0xFF263238).withAlpha(a));
        canvas.restore();
      default:
        break;
    }
  }

  void _drawMiniHeart(
    Canvas canvas, {
    required Offset center,
    required double size,
    required Color color,
  }) {
    final s = size;
    final path = Path()
      ..moveTo(center.dx, center.dy + s * 0.55)
      ..cubicTo(
        center.dx - s * 1.1,
        center.dy - s * 0.15,
        center.dx - s * 0.55,
        center.dy - s * 1.05,
        center.dx,
        center.dy - s * 0.35,
      )
      ..cubicTo(
        center.dx + s * 0.55,
        center.dy - s * 1.05,
        center.dx + s * 1.1,
        center.dy - s * 0.15,
        center.dx,
        center.dy + s * 0.55,
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawSparkleStar(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
  }) {
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final r = i.isEven ? radius : radius * 0.28;
      final a = i * math.pi / 4.0;
      final pt = center + Offset(math.cos(a) * r, math.sin(a) * r);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawTinyGlyph(
    Canvas canvas,
    String text,
    Offset center, {
    required double fontSize,
    required Color color,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5));
    tp.dispose();
  }
}
