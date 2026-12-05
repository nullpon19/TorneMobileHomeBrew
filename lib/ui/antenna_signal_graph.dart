/// Shared real-time antenna signal meter and scrolling 60-second line graph
/// used by both the Live playback error screen and the Settings reception test
/// screen.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/providers.dart' show AntennaDisplayUnit;
import '../core/core.dart';

/// High-contrast semantic palette for light and dark themes.
class AntennaSignalPalette {
  const AntennaSignalPalette({
    required this.good,
    required this.caution,
    required this.warning,
    required this.poor,
    required this.berErrorBg,
    required this.berErrorText,
    required this.berCautionBg,
    required this.berCautionText,
    required this.diagnosisWarningBg,
    required this.diagnosisGoodBg,
    required this.axisGoodLabel,
    required this.axisPoorLabel,
    required this.guideGoodLine,
    required this.guidePoorLine,
    required this.barGuidePoor,
    required this.barGuideCaution,
    required this.barGuideGood,
    required this.peakMarker,
  });

  final Color good;
  final Color caution;
  final Color warning;
  final Color poor;
  final Color berErrorBg;
  final Color berErrorText;
  final Color berCautionBg;
  final Color berCautionText;
  final Color diagnosisWarningBg;
  final Color diagnosisGoodBg;
  final Color axisGoodLabel;
  final Color axisPoorLabel;
  final Color guideGoodLine;
  final Color guidePoorLine;
  final Color barGuidePoor;
  final Color barGuideCaution;
  final Color barGuideGood;
  final Color peakMarker;

  factory AntennaSignalPalette.of(bool isDark) {
    if (isDark) {
      return AntennaSignalPalette(
        good: const Color(0xFF4DD0E1),
        caution: const Color(0xFFFFB74D),
        warning: Colors.amberAccent,
        poor: const Color(0xFFFF5252),
        berErrorBg: const Color(0x55FF5252),
        berErrorText: const Color(0xFFFF8A80),
        berCautionBg: const Color(0x44FFB74D),
        berCautionText: const Color(0xFFFFCC80),
        diagnosisWarningBg: Colors.black.withValues(alpha: 0.35),
        diagnosisGoodBg: Colors.black.withValues(alpha: 0.35),
        axisGoodLabel: const Color(0xCC4DD0E1),
        axisPoorLabel: const Color(0xCCFF8A80),
        guideGoodLine: const Color(0x994DD0E1),
        guidePoorLine: const Color(0x99FF5252),
        barGuidePoor: const Color(0xCCFF5252),
        barGuideCaution: const Color(0xCCFFB74D),
        barGuideGood: const Color(0xCC4DD0E1),
        peakMarker: Colors.white,
      );
    }
    return const AntennaSignalPalette(
      good: Color(0xFF00796B),
      caution: Color(0xFFC66900),
      warning: Color(0xFF9A5B00),
      poor: Color(0xFFC62828),
      berErrorBg: Color(0x22C62828),
      berErrorText: Color(0xFFB71C1C),
      berCautionBg: Color(0x22C66900),
      berCautionText: Color(0xFF9A5B00),
      diagnosisWarningBg: Color(0x1AE65100),
      diagnosisGoodBg: Color(0x1400796B),
      axisGoodLabel: Color(0xFF00695C),
      axisPoorLabel: Color(0xFFB71C1C),
      guideGoodLine: Color(0x9900796B),
      guidePoorLine: Color(0x99C62828),
      barGuidePoor: Color(0xCCC62828),
      barGuideCaution: Color(0xCCC66900),
      barGuideGood: Color(0xCC00796B),
      peakMarker: Color(0xFF263238),
    );
  }
}

/// Color representing reception quality for a single antenna sample.
Color antennaLevelColor({
  required int level,
  required int broadcastingType,
  double? ber,
  bool isDark = true,
}) {
  final p = AntennaSignalPalette.of(isDark);
  if (ber != null && ber >= 1e-3) return p.poor;
  final poorFloor = broadcastingType == 2 ? 38 : 25;
  final goodFloor = broadcastingType == 2 ? 45 : 35;
  if (level <= poorFloor) return p.poor;
  if (level < goodFloor) return p.caution;
  return p.good;
}

/// Focus-aware container that scrolls itself into view for TV D-pad navigation.
class FocusableScrollSection extends StatelessWidget {
  const FocusableScrollSection({
    super.key,
    required this.child,
    this.alignment = 1.0,
    this.margin = EdgeInsets.zero,
  });

  final Widget child;
  final double alignment;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (sectionContext) => Focus(
        onFocusChange: (hasFocus) {
          if (hasFocus) {
            Scrollable.ensureVisible(
              sectionContext,
              alignment: alignment,
              duration: const Duration(milliseconds: 160),
            );
          }
        },
        child: Builder(
          builder: (ctx) {
            final focused = Focus.of(ctx).hasFocus;
            return Container(
              margin: margin,
              decoration: focused
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Theme.of(ctx).colorScheme.primary,
                        width: 2,
                      ),
                    )
                  : null,
              child: child,
            );
          },
        ),
      ),
    );
  }
}

/// Complete real-time antenna monitor card combining live level/BER header,
/// segmented bar gauge, 60-second scrolling chart, and dynamic diagnosis.
class AntennaSignalPanel extends StatelessWidget {
  const AntennaSignalPanel({
    super.key,
    required this.state,
    this.compact = false,
    this.forceDark = false,
    this.channelSubtitle,
    this.chartHeight,
    this.proMode = false,
    this.displayUnit = AntennaDisplayUnit.combined,
    this.remainingDuration,
    this.onExtendTimer,
    this.onResetStats,
    this.twoColumn = false,
  });

  final AntennaMonitorState state;
  final bool compact;
  final bool forceDark;
  final String? channelSubtitle;
  final double? chartHeight;
  final bool proMode;
  final AntennaDisplayUnit displayUnit;
  final Duration? remainingDuration;
  final VoidCallback? onExtendTimer;
  final VoidCallback? onResetStats;
  final bool twoColumn;

  @override
  Widget build(BuildContext context) {
    final isDark = forceDark || Theme.of(context).brightness == Brightness.dark;
    final palette = AntennaSignalPalette.of(isDark);
    final bgColor = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Theme.of(context).colorScheme.surfaceContainerLow;
    final primaryText = isDark
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final secondaryText = isDark
        ? Colors.white70
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final diagnosis = state.diagnosis;
    final measurement = state.latestMeasurement;
    final bType = state.broadcastingType ?? measurement?.broadcastingType ?? 2;
    final maxLevel = state.maxAntennaLevel;
    final current = state.currentSample;

    final isPoor =
        diagnosis?.cause == LiveFailureCause.antennaSignalPoor ||
        (measurement?.isPoorSignal ?? false);
    final isHealthyCheck =
        diagnosis?.cause == LiveFailureCause.antennaSignalHealthyNoVideo &&
        !isPoor;
    final borderColor = isPoor
        ? palette.warning.withValues(alpha: 0.85)
        : (isDark
              ? Colors.white24
              : Theme.of(context).colorScheme.outlineVariant);

    final liveColor = current == null
        ? secondaryText
        : antennaLevelColor(
            level: current.antennaLevel,
            broadcastingType: bType,
            ber: current.ber,
            isDark: isDark,
          );

    final headerWidget = _buildHeader(
      primaryText: primaryText,
      secondaryText: secondaryText,
      liveColor: liveColor,
      maxLevel: maxLevel,
      bType: bType,
      current: current,
      isDark: isDark,
      palette: palette,
    );

    final diagnosisBox = diagnosis == null
        ? null
        : Container(
            key: const ValueKey('live_failure_diagnosis_box'),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 14,
              vertical: compact ? 6 : 10,
            ),
            decoration: BoxDecoration(
              color: isHealthyCheck
                  ? palette.diagnosisGoodBg
                  : palette.diagnosisWarningBg,
              borderRadius: BorderRadius.circular(10),
              border: isDark
                  ? null
                  : Border.all(
                      color: (isHealthyCheck ? palette.good : palette.warning)
                          .withValues(alpha: 0.25),
                    ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  diagnosis.headline,
                  style: TextStyle(
                    color: isPoor
                        ? palette.poor
                        : (isHealthyCheck ? palette.good : palette.warning),
                    fontSize: compact ? 13 : 15,
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (diagnosis.guidance.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    diagnosis.guidance,
                    style: TextStyle(
                      color: secondaryText,
                      fontSize: compact ? 11.5 : 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          );

    final proNoteWidget = (proMode && measurement != null)
        ? _buildProDiagnosticSection(
            measurement: measurement,
            primaryText: primaryText,
            secondaryText: secondaryText,
            isDark: isDark,
            palette: palette,
          )
        : null;

    final scheduleWarningWidget =
        (state.nextScheduleWarning != null &&
            state.nextScheduleWarning!.isNotEmpty)
        ? Text(
            state.nextScheduleWarning!,
            style: TextStyle(
              color: palette.warning,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          )
        : null;

    final stopReasonWidget =
        (state.stopReason != null && state.stopReason!.isNotEmpty)
        ? Text(
            state.stopReason!,
            style: TextStyle(
              color: palette.warning,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          )
        : null;

    final timerRowWidget =
        (proMode && state.phase == AntennaMonitorPhase.monitoring)
        ? _buildProTimerRow(
            secondaryText: secondaryText,
            palette: palette,
          )
        : null;

    final useSideBySide = twoColumn && state.samples.isNotEmpty;

    return Container(
      key: const ValueKey('antenna_signal_panel'),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 18,
        vertical: compact ? 8 : 16,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: useSideBySide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 58,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerWidget,
                      SizedBox(height: compact ? 6 : 12),
                      AntennaLevelBarMeter(
                        level: current!.antennaLevel,
                        maxLevel: maxLevel,
                        broadcastingType: bType,
                        ber: current.ber,
                        isDark: isDark,
                        height: compact ? 12 : 22,
                        peakLevel: proMode ? measurement?.maxLevel : null,
                      ),
                      SizedBox(height: compact ? 6 : 12),
                      SizedBox(
                        height: chartHeight ?? (compact ? 92 : 168),
                        child: RepaintBoundary(
                          child: AntennaSignalScrollingChart(
                            samples: state.samples,
                            maxLevel: maxLevel,
                            broadcastingType: bType,
                            isDark: isDark,
                            isLive:
                                state.phase == AntennaMonitorPhase.monitoring,
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 6 : 10),
                      _buildStatsRow(
                        measurement: measurement,
                        secondaryText: secondaryText,
                        primaryText: primaryText,
                        isDark: isDark,
                        palette: palette,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 42,
                  child: FocusableScrollSection(
                    alignment: 0.7,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?diagnosisBox,
                        if (proNoteWidget != null) ...[
                          if (diagnosisBox != null)
                            SizedBox(height: compact ? 6 : 10),
                          proNoteWidget,
                        ],
                        if (scheduleWarningWidget != null) ...[
                          const SizedBox(height: 6),
                          scheduleWarningWidget,
                        ],
                        if (stopReasonWidget != null) ...[
                          const SizedBox(height: 6),
                          stopReasonWidget,
                        ],
                        if (timerRowWidget != null) ...[
                          SizedBox(height: compact ? 6 : 10),
                          timerRowWidget,
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerWidget,
                if (state.phase == AntennaMonitorPhase.checking &&
                    state.samples.isEmpty) ...[
                  SizedBox(height: compact ? 10 : 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.warning,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'nasne の状態と受信レベルを確認しています…',
                          style: TextStyle(color: secondaryText, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ] else if (state.phase == AntennaMonitorPhase.monitoring &&
                    state.samples.isEmpty) ...[
                  SizedBox(height: compact ? 10 : 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.good,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'チューナーを合わせて受信レベルを取得しています…',
                          style: TextStyle(color: secondaryText, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ] else if (state.samples.isNotEmpty) ...[
                  SizedBox(height: compact ? 6 : 12),
                  AntennaLevelBarMeter(
                    level: current!.antennaLevel,
                    maxLevel: maxLevel,
                    broadcastingType: bType,
                    ber: current.ber,
                    isDark: isDark,
                    height: compact ? 14 : 22,
                    peakLevel: proMode ? measurement?.maxLevel : null,
                  ),
                  SizedBox(height: compact ? 6 : 12),
                  SizedBox(
                    height: chartHeight ?? (compact ? 92 : 168),
                    child: RepaintBoundary(
                      child: AntennaSignalScrollingChart(
                        samples: state.samples,
                        maxLevel: maxLevel,
                        broadcastingType: bType,
                        isDark: isDark,
                        isLive: state.phase == AntennaMonitorPhase.monitoring,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 6 : 10),
                  _buildStatsRow(
                    measurement: measurement,
                    secondaryText: secondaryText,
                    primaryText: primaryText,
                    isDark: isDark,
                    palette: palette,
                  ),
                  if (proNoteWidget != null) ...[
                    const SizedBox(height: 8),
                    proNoteWidget,
                  ],
                ],
                if (diagnosisBox != null) ...[
                  SizedBox(height: compact ? 6 : 12),
                  diagnosisBox,
                ],
                if (scheduleWarningWidget != null) ...[
                  const SizedBox(height: 6),
                  scheduleWarningWidget,
                ],
                if (stopReasonWidget != null) ...[
                  const SizedBox(height: 6),
                  stopReasonWidget,
                ],
                if (timerRowWidget != null) ...[
                  const SizedBox(height: 8),
                  timerRowWidget,
                ],
              ],
            ),
    );
  }

  Widget _buildHeader({
    required Color primaryText,
    required Color secondaryText,
    required Color liveColor,
    required int maxLevel,
    required int bType,
    required AntennaSignalSample? current,
    required bool isDark,
    required AntennaSignalPalette palette,
  }) {
    final statusBadge = switch (state.phase) {
      AntennaMonitorPhase.monitoring => (
        label: 'LIVE 計測中',
        color: const Color(0xFF26A69A),
      ),
      AntennaMonitorPhase.checking => (
        label: '確認中',
        color: Colors.amber.shade700,
      ),
      AntennaMonitorPhase.stopped => (
        label: '停止中',
        color: Colors.blueGrey,
      ),
      AntennaMonitorPhase.blocked => (
        label: '診断結果',
        color: Colors.deepOrange.shade700,
      ),
      AntennaMonitorPhase.idle => (
        label: '待機中',
        color: Colors.blueGrey,
      ),
    };

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 6,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: statusBadge.color,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                statusBadge.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (state.physicalChannelLabel != null)
              Text(
                channelSubtitle != null && channelSubtitle!.isNotEmpty
                    ? '${state.physicalChannelLabel}  $channelSubtitle'
                    : state.physicalChannelLabel!,
                style: TextStyle(
                  color: primaryText,
                  fontSize: compact ? 13 : 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (proMode &&
                (bType == 3 || bType == 4) &&
                state.bsPowerSupplyEnabled != null)
              Container(
                key: const ValueKey('antenna_bs_power_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: state.bsPowerSupplyEnabled!
                      ? palette.good.withValues(alpha: 0.16)
                      : palette.berCautionBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: state.bsPowerSupplyEnabled!
                        ? palette.good.withValues(alpha: 0.5)
                        : palette.warning.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  state.bsPowerSupplyEnabled! ? 'BS電源: ON' : 'BS電源: OFF',
                  style: TextStyle(
                    color: state.bsPowerSupplyEnabled!
                        ? palette.good
                        : palette.warning,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
        if (current != null)
          _buildLiveValueDisplay(
            current: current,
            maxLevel: maxLevel,
            primaryText: primaryText,
            secondaryText: secondaryText,
            liveColor: liveColor,
            isDark: isDark,
            palette: palette,
          ),
      ],
    );
  }

  Widget _buildLiveValueDisplay({
    required AntennaSignalSample current,
    required int maxLevel,
    required Color primaryText,
    required Color secondaryText,
    required Color liveColor,
    required bool isDark,
    required AntennaSignalPalette palette,
  }) {
    final ber = current.ber;
    final berQuality = ber == null ? null : evaluateBerQuality(ber);
    final berBg = switch (berQuality) {
      BerQuality.poor => palette.berErrorBg,
      BerQuality.caution when proMode => palette.berCautionBg,
      _ => (isDark ? Colors.black45 : Colors.black.withValues(alpha: 0.08)),
    };
    final berColor = switch (berQuality) {
      BerQuality.poor => palette.berErrorText,
      BerQuality.caution when proMode => palette.berCautionText,
      _ => primaryText,
    };
    final berLabel = ber == null
        ? null
        : (proMode
              ? 'BER ${formatBerScientific(ber)}'
              : 'BER ${(ber * 100.0).toStringAsFixed(2)}%');

    if (!proMode) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            '現在 ',
            style: TextStyle(color: secondaryText, fontSize: 12),
          ),
          Text(
            '${current.antennaLevel}',
            key: const ValueKey('antenna_live_level_value'),
            style: TextStyle(
              color: liveColor,
              fontSize: compact ? 22 : 28,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            ' / $maxLevel',
            style: TextStyle(
              color: secondaryText,
              fontSize: compact ? 12 : 14,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (berLabel != null) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: berBg,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                berLabel,
                style: TextStyle(
                  color: berColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ],
      );
    }

    final dbuv = current.dbuv;
    final dbm = current.dbm;
    final showDbuvMain =
        dbuv != null && displayUnit != AntennaDisplayUnit.nasne;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              showDbuvMain ? '推定 ' : '現在 ',
              style: TextStyle(color: secondaryText, fontSize: 12),
            ),
            Text(
              showDbuvMain
                  ? dbuv.toStringAsFixed(1)
                  : '${current.antennaLevel}',
              key: const ValueKey('antenna_live_level_value'),
              style: TextStyle(
                color: liveColor,
                fontSize: compact ? 22 : 28,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              showDbuvMain ? ' dBμV' : ' / $maxLevel',
              style: TextStyle(
                color: secondaryText,
                fontSize: compact ? 12 : 14,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (berLabel != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: berBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  berLabel,
                  style: TextStyle(
                    color: berColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 8,
          children: [
            if (displayUnit != AntennaDisplayUnit.tester || dbuv == null)
              Text(
                'Lv ${current.antennaLevel}/$maxLevel',
                style: TextStyle(
                  color: secondaryText,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            if (displayUnit == AntennaDisplayUnit.nasne && dbuv != null)
              Text(
                '参考 ${dbuv.toStringAsFixed(1)} dBμV',
                style: TextStyle(
                  color: secondaryText,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            if (dbm != null)
              Text(
                '${dbm.toStringAsFixed(2)} dBm',
                style: TextStyle(
                  color: secondaryText,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatsRow({
    required AntennaMeasurement? measurement,
    required Color secondaryText,
    required Color primaryText,
    required bool isDark,
    required AntennaSignalPalette palette,
  }) {
    if (measurement == null) return const SizedBox.shrink();
    final swing = measurement.levelSwing;
    final worstBer = measurement.worstBer;
    final chipBg = isDark ? Colors.black45 : Colors.black.withValues(alpha: 0.06);

    Widget statChip(String label, String value, {Color? valueColor}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: chipBg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$label ',
              style: TextStyle(color: secondaryText, fontSize: 11),
            ),
            Text(
              value,
              style: TextStyle(
                color: valueColor ?? primaryText,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    final deltaLevel = measurement.deltaFromPeakLevel;
    final deltaDbuv = measurement.deltaFromPeakDbuv;
    final peakText = proMode && measurement.peakDbuv != null &&
            displayUnit != AntennaDisplayUnit.nasne
        ? '${measurement.peakDbuv!.toStringAsFixed(1)} dBμV (Lv${measurement.maxLevel})'
        : '${measurement.maxLevel}';
    final deltaText = proMode && deltaDbuv != null &&
            displayUnit != AntennaDisplayUnit.nasne
        ? '${deltaDbuv >= 0 ? '+' : ''}${deltaDbuv.toStringAsFixed(1)} dB'
        : '${deltaLevel >= 0 ? '+' : ''}$deltaLevel';

    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        statChip('最小', '${measurement.minLevel}'),
        statChip(proMode ? 'PEAK' : '最大', peakText),
        if (proMode)
          statChip(
            'ピーク差Δ',
            deltaText,
            valueColor: deltaLevel == 0 ? palette.good : palette.caution,
          ),
        statChip(
          '振れ幅',
          measurement.isUnstableFluctuation ? '$swing（変動大）' : '$swing',
          valueColor: measurement.isUnstableFluctuation
              ? palette.warning
              : null,
        ),
        if (worstBer != null)
          statChip(
            '最大BER',
            proMode
                ? formatBerScientific(worstBer)
                : '${(worstBer * 100.0).toStringAsFixed(2)}%',
            valueColor: worstBer >= 1e-3
                ? palette.berErrorText
                : (proMode && evaluateBerQuality(worstBer) == BerQuality.caution
                      ? palette.berCautionText
                      : null),
          ),
        statChip('計測', '${measurement.sampleCount}回'),
        if (proMode && onResetStats != null)
          TextButton.icon(
            key: const ValueKey('antenna_reset_stats_button'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 26),
            ),
            onPressed: onResetStats,
            icon: const Icon(Icons.restart_alt, size: 14),
            label: const Text('統計リセット', style: TextStyle(fontSize: 11)),
          ),
      ],
    );
  }

  Widget _buildProDiagnosticSection({
    required AntennaMeasurement measurement,
    required Color primaryText,
    required Color secondaryText,
    required bool isDark,
    required AntennaSignalPalette palette,
  }) {
    final note = buildProReceptionDiagnosticNote(measurement);
    final hasPowerIssue =
        measurement.powerQuality == SignalPowerQuality.low ||
        measurement.powerQuality == SignalPowerQuality.high ||
        measurement.isPoorSignal ||
        (measurement.berQuality != null &&
            measurement.berQuality != BerQuality.good);
    return Container(
      key: const ValueKey('antenna_pro_diagnostic_note'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: hasPowerIssue
            ? palette.diagnosisWarningBg
            : palette.diagnosisGoodBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: (hasPowerIssue ? palette.warning : palette.good).withValues(
            alpha: 0.3,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            note,
            style: TextStyle(
              color: primaryText,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (measurement.dbuv != null) ...[
            const SizedBox(height: 3),
            Text(
              '※ dBμV / dBm は nasne チューナー計測値からの 75Ω 参考換算値です（BER 基準: 2.00E-4 以下良好）',
              style: TextStyle(color: secondaryText, fontSize: 10),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProTimerRow({
    required Color secondaryText,
    required AntennaSignalPalette palette,
  }) {
    final String label;
    if (state.autoStopDuration <= Duration.zero) {
      label = '自動停止: 連続計測中（戻る・ホームで自動解放）';
    } else if (remainingDuration != null) {
      final totalSec = math.max(0, remainingDuration!.inSeconds);
      final mins = (totalSec ~/ 60).toString().padLeft(2, '0');
      final secs = (totalSec % 60).toString().padLeft(2, '0');
      label = '自動停止まで残り $mins:$secs';
    } else {
      label = '自動停止: ${state.autoStopDuration.inMinutes}分';
    }
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Icon(Icons.timer_outlined, size: 14, color: secondaryText),
        Text(
          label,
          key: const ValueKey('antenna_remaining_timer_label'),
          style: TextStyle(
            color: secondaryText,
            fontSize: 11,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (state.autoStopDuration > Duration.zero && onExtendTimer != null)
          OutlinedButton(
            key: const ValueKey('antenna_extend_timer_button'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              minimumSize: const Size(0, 26),
              foregroundColor: palette.good,
              side: BorderSide(color: palette.good.withValues(alpha: 0.6)),
            ),
            onPressed: onExtendTimer,
            child: const Text('+5分延長', style: TextStyle(fontSize: 11)),
          ),
      ],
    );
  }
}

/// Segmented horizontal antenna level gauge inspired by nasne HOME.
class AntennaLevelBarMeter extends StatelessWidget {
  const AntennaLevelBarMeter({
    super.key,
    required this.level,
    required this.maxLevel,
    required this.broadcastingType,
    this.ber,
    this.isDark = true,
    this.height = 18,
    this.peakLevel,
  });

  final int level;
  final int maxLevel;
  final int broadcastingType;
  final double? ber;
  final bool isDark;
  final double height;
  final int? peakLevel;

  @override
  Widget build(BuildContext context) {
    final palette = AntennaSignalPalette.of(isDark);
    final safeMax = maxLevel <= 0 ? 80 : maxLevel;
    final ratio = (level / safeMax).clamp(0.0, 1.0);
    const segmentCount = 40;
    final litSegments = (ratio * segmentCount).round();
    final poorFloor = broadcastingType == 2 ? 38 : 25;
    final goodFloor = broadcastingType == 2 ? 45 : 35;
    final peakSegment = peakLevel == null
        ? null
        : (((peakLevel! / safeMax).clamp(0.0, 1.0) * segmentCount).round() - 1)
              .clamp(0, segmentCount - 1);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: height,
          child: Row(
            children: [
              for (var i = 0; i < segmentCount; i++) ...[
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 80),
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      border: peakSegment == i
                          ? Border.all(color: palette.peakMarker, width: 1.5)
                          : null,
                      color: i < litSegments
                          ? _segmentColor(
                              index: i,
                              total: segmentCount,
                              safeMax: safeMax,
                              poorFloor: poorFloor,
                              goodFloor: goodFloor,
                              palette: palette,
                            )
                          : (isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : Colors.black.withValues(alpha: 0.10)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(
              flex: poorFloor,
              child: Container(height: 2.5, color: palette.barGuidePoor),
            ),
            Expanded(
              flex: math.max(1, goodFloor - poorFloor),
              child: Container(height: 2.5, color: palette.barGuideCaution),
            ),
            Expanded(
              flex: math.max(1, safeMax - goodFloor),
              child: Container(height: 2.5, color: palette.barGuideGood),
            ),
          ],
        ),
      ],
    );
  }

  Color _segmentColor({
    required int index,
    required int total,
    required int safeMax,
    required int poorFloor,
    required int goodFloor,
    required AntennaSignalPalette palette,
  }) {
    final segLevel = ((index + 1) / total) * safeMax;
    if (segLevel <= poorFloor) return palette.poor;
    if (segLevel < goodFloor) return palette.caution;
    return palette.good;
  }
}

/// Real-time scrolling line & area chart for the most recent 60 samples.
class AntennaSignalScrollingChart extends StatelessWidget {
  const AntennaSignalScrollingChart({
    super.key,
    required this.samples,
    required this.maxLevel,
    required this.broadcastingType,
    this.windowSlots = 60,
    this.isDark = true,
    this.isLive = true,
  });

  final List<AntennaSignalSample> samples;
  final int maxLevel;
  final int broadcastingType;
  final int windowSlots;
  final bool isDark;
  final bool isLive;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      key: const ValueKey('antenna_signal_scrolling_chart'),
      painter: _AntennaSignalChartPainter(
        samples: samples,
        maxLevel: maxLevel,
        broadcastingType: broadcastingType,
        windowSlots: windowSlots,
        isDark: isDark,
        isLive: isLive,
      ),
      size: Size.infinite,
    );
  }
}

class _AntennaSignalChartPainter extends CustomPainter {
  const _AntennaSignalChartPainter({
    required this.samples,
    required this.maxLevel,
    required this.broadcastingType,
    required this.windowSlots,
    required this.isDark,
    required this.isLive,
  });

  final List<AntennaSignalSample> samples;
  final int maxLevel;
  final int broadcastingType;
  final int windowSlots;
  final bool isDark;
  final bool isLive;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final palette = AntennaSignalPalette.of(isDark);
    final safeMax = (maxLevel <= 0 ? 80 : maxLevel).toDouble();
    final goodFloor = (broadcastingType == 2 ? 45 : 35).toDouble();
    final poorFloor = (broadcastingType == 2 ? 38 : 25).toDouble();

    const leftPad = 30.0;
    const rightPad = 10.0;
    const topPad = 8.0;
    const bottomPad = 16.0;
    final plotRect = Rect.fromLTRB(
      leftPad,
      topPad,
      math.max(leftPad + 1, size.width - rightPad),
      math.max(topPad + 1, size.height - bottomPad),
    );

    // Subtle chart backdrop.
    final bgPaint = Paint()
      ..color = isDark
          ? Colors.black.withValues(alpha: 0.42)
          : Colors.black.withValues(alpha: 0.04);
    canvas.drawRRect(
      RRect.fromRectAndRadius(plotRect, const Radius.circular(8)),
      bgPaint,
    );

    double yFor(double level) {
      final t = (level / safeMax).clamp(0.0, 1.0);
      return plotRect.bottom - t * plotRect.height;
    }

    // Horizontal guide lines (good & poor thresholds).
    _drawDashedHorizontal(
      canvas,
      plotRect,
      yFor(goodFloor),
      palette.guideGoodLine,
    );
    _drawDashedHorizontal(
      canvas,
      plotRect,
      yFor(poorFloor),
      palette.guidePoorLine,
    );

    // Y-axis labels.
    final labelColor = isDark ? Colors.white54 : Colors.black54;
    _drawLabel(
      canvas,
      '${safeMax.toInt()}',
      Offset(2, plotRect.top - 5),
      labelColor,
    );
    _drawLabel(
      canvas,
      '${goodFloor.toInt()}',
      Offset(2, yFor(goodFloor) - 6),
      palette.axisGoodLabel,
    );
    _drawLabel(
      canvas,
      '${poorFloor.toInt()}',
      Offset(2, yFor(poorFloor) - 4),
      palette.axisPoorLabel,
    );
    _drawLabel(canvas, '0', Offset(12, plotRect.bottom - 9), labelColor);

    // X-axis time hints.
    _drawLabel(
      canvas,
      '-$windowSlots秒',
      Offset(plotRect.left, plotRect.bottom + 2),
      labelColor,
    );
    _drawLabel(
      canvas,
      '現在',
      Offset(plotRect.right - 22, plotRect.bottom + 2),
      labelColor,
    );

    if (samples.isEmpty) return;

    final slots = math.max(2, windowSlots);
    final count = samples.length;
    final startSlot = math.max(0, slots - count);
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final slot = startSlot + i;
      final x = plotRect.left + (slot / (slots - 1)) * plotRect.width;
      final y = yFor(samples[i].antennaLevel.toDouble());
      points.add(Offset(x, y));
    }

    // Soft area fill under the waveform.
    if (points.length >= 2) {
      final areaPath = Path()..moveTo(points.first.dx, plotRect.bottom);
      for (final p in points) {
        areaPath.lineTo(p.dx, p.dy);
      }
      areaPath
        ..lineTo(points.last.dx, plotRect.bottom)
        ..close();

      final latestColor = antennaLevelColor(
        level: samples.last.antennaLevel,
        broadcastingType: broadcastingType,
        ber: samples.last.ber,
        isDark: isDark,
      );
      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            latestColor.withValues(alpha: 0.28),
            latestColor.withValues(alpha: 0.02),
          ],
        ).createShader(plotRect);
      canvas.drawPath(areaPath, fillPaint);

      // Color-coded segments so dips into the poor/high-BER zone stand out.
      final linePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      for (var i = 1; i < points.length; i++) {
        final s = samples[i];
        linePaint.color = antennaLevelColor(
          level: s.antennaLevel,
          broadcastingType: broadcastingType,
          ber: s.ber,
          isDark: isDark,
        );
        canvas.drawLine(points[i - 1], points[i], linePaint);
      }
    }

    // Highlight latest reading point on the right edge.
    final lastPt = points.last;
    final lastSample = samples.last;
    final dotColor = antennaLevelColor(
      level: lastSample.antennaLevel,
      broadcastingType: broadcastingType,
      ber: lastSample.ber,
      isDark: isDark,
    );
    if (isLive) {
      canvas.drawCircle(
        lastPt,
        7.5,
        Paint()..color = dotColor.withValues(alpha: 0.28),
      );
    }
    canvas.drawCircle(lastPt, 4.0, Paint()..color = dotColor);
    canvas.drawCircle(lastPt, 1.8, Paint()..color = Colors.white);
  }

  void _drawDashedHorizontal(
    Canvas canvas,
    Rect plotRect,
    double y,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;
    const dash = 5.0;
    const gap = 4.0;
    var x = plotRect.left;
    while (x < plotRect.right) {
      final end = math.min(x + dash, plotRect.right);
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
      x += dash + gap;
    }
  }

  void _drawLabel(Canvas canvas, String text, Offset offset, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 9.5,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _AntennaSignalChartPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.maxLevel != maxLevel ||
        oldDelegate.broadcastingType != broadcastingType ||
        oldDelegate.isDark != isDark ||
        oldDelegate.isLive != isLive;
  }
}
