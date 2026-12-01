/// Shared real-time antenna signal meter and scrolling 60-second line graph
/// used by both the Live playback error screen and the Settings reception test
/// screen.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/core.dart';

/// Color representing reception quality for a single antenna sample.
Color antennaLevelColor({
  required int level,
  required int broadcastingType,
  double? ber,
}) {
  if (ber != null && ber >= 1e-3) return const Color(0xFFFF5252);
  final poorFloor = broadcastingType == 2 ? 38 : 25;
  final goodFloor = broadcastingType == 2 ? 45 : 35;
  if (level <= poorFloor) return const Color(0xFFFF5252);
  if (level < goodFloor) return const Color(0xFFFFB74D);
  return const Color(0xFF4DD0E1);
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
  });

  final AntennaMonitorState state;
  final bool compact;
  final bool forceDark;
  final String? channelSubtitle;
  final double? chartHeight;

  @override
  Widget build(BuildContext context) {
    final isDark = forceDark || Theme.of(context).brightness == Brightness.dark;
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
        ? Colors.amberAccent.withValues(alpha: 0.8)
        : (isDark
              ? Colors.white24
              : Theme.of(context).colorScheme.outlineVariant);

    final liveColor = current == null
        ? secondaryText
        : antennaLevelColor(
            level: current.antennaLevel,
            broadcastingType: bType,
            ber: current.ber,
          );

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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(
            primaryText: primaryText,
            secondaryText: secondaryText,
            liveColor: liveColor,
            maxLevel: maxLevel,
            current: current,
            isDark: isDark,
          ),
          if (state.phase == AntennaMonitorPhase.checking &&
              state.samples.isEmpty) ...[
            SizedBox(height: compact ? 10 : 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.amberAccent,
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
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF4DD0E1),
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
            ),
          ],
          if (diagnosis != null) ...[
            SizedBox(height: compact ? 6 : 12),
            Container(
              key: const ValueKey('live_failure_diagnosis_box'),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 14,
                vertical: compact ? 6 : 10,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.35)
                    : Theme.of(context).colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    diagnosis.headline,
                    style: TextStyle(
                      color: isPoor
                          ? Colors.amberAccent
                          : (isHealthyCheck
                                ? const Color(0xFF4DD0E1)
                                : Colors.amberAccent),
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
                        fontSize: compact ? 12 : 13,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (state.stopReason != null && state.stopReason!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              state.stopReason!,
              style: TextStyle(
                color: Colors.amberAccent.withValues(alpha: 0.9),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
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
    required AntennaSignalSample? current,
    required bool isDark,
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

    final berText = current?.ber == null
        ? null
        : 'BER ${(current!.ber! * 100.0).toStringAsFixed(2)}%';

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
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
            if (state.physicalChannelLabel != null) ...[
              const SizedBox(width: 8),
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
            ],
          ],
        ),
        if (current != null)
          Row(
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
              if (berText != null) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: (current.ber! >= 1e-3)
                        ? const Color(0x55FF5252)
                        : (isDark ? Colors.black45 : Colors.black12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    berText,
                    style: TextStyle(
                      color: (current.ber! >= 1e-3)
                          ? const Color(0xFFFF8A80)
                          : primaryText,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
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

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        statChip('最小', '${measurement.minLevel}'),
        statChip('最大', '${measurement.maxLevel}'),
        statChip(
          '振れ幅',
          measurement.isUnstableFluctuation ? '$swing（変動大）' : '$swing',
          valueColor: measurement.isUnstableFluctuation
              ? Colors.amberAccent
              : null,
        ),
        if (worstBer != null)
          statChip(
            '最大BER',
            '${(worstBer * 100.0).toStringAsFixed(2)}%',
            valueColor: worstBer >= 1e-3 ? const Color(0xFFFF8A80) : null,
          ),
        statChip('計測', '${measurement.sampleCount}回'),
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
  });

  final int level;
  final int maxLevel;
  final int broadcastingType;
  final double? ber;
  final bool isDark;
  final double height;

  @override
  Widget build(BuildContext context) {
    final safeMax = maxLevel <= 0 ? 80 : maxLevel;
    final ratio = (level / safeMax).clamp(0.0, 1.0);
    const segmentCount = 40;
    final litSegments = (ratio * segmentCount).round();
    final poorFloor = broadcastingType == 2 ? 38 : 25;
    final goodFloor = broadcastingType == 2 ? 45 : 35;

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
                      color: i < litSegments
                          ? _segmentColor(
                              index: i,
                              total: segmentCount,
                              safeMax: safeMax,
                              poorFloor: poorFloor,
                              goodFloor: goodFloor,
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
              child: Container(height: 2.5, color: const Color(0xCCFF5252)),
            ),
            Expanded(
              flex: math.max(1, goodFloor - poorFloor),
              child: Container(height: 2.5, color: const Color(0xCCFFB74D)),
            ),
            Expanded(
              flex: math.max(1, safeMax - goodFloor),
              child: Container(height: 2.5, color: const Color(0xCC4DD0E1)),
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
  }) {
    final segLevel = ((index + 1) / total) * safeMax;
    if (segLevel <= poorFloor) return const Color(0xFFFF5252);
    if (segLevel < goodFloor) return const Color(0xFFFFB74D);
    return const Color(0xFF4DD0E1);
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
      const Color(0x994DD0E1),
    );
    _drawDashedHorizontal(
      canvas,
      plotRect,
      yFor(poorFloor),
      const Color(0x99FF5252),
    );

    // Y-axis labels.
    final labelColor = isDark ? Colors.white54 : Colors.black54;
    _drawLabel(canvas, '${safeMax.toInt()}', Offset(2, plotRect.top - 5), labelColor);
    _drawLabel(
      canvas,
      '${goodFloor.toInt()}',
      Offset(2, yFor(goodFloor) - 6),
      const Color(0xCC4DD0E1),
    );
    _drawLabel(
      canvas,
      '${poorFloor.toInt()}',
      Offset(2, yFor(poorFloor) - 4),
      const Color(0xCCFF8A80),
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
