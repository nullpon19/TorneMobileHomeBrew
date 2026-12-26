/// Settings screen for measuring nasne network RTT/jitter and download throughput.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'antenna_signal_graph.dart';
import 'app_typography.dart';

class NasneSpeedTestScreen extends ConsumerStatefulWidget {
  const NasneSpeedTestScreen({super.key, this.initialHost});

  final String? initialHost;

  @override
  ConsumerState<NasneSpeedTestScreen> createState() =>
      _NasneSpeedTestScreenState();
}

class _NasneSpeedTestScreenState extends ConsumerState<NasneSpeedTestScreen> {
  String? _selectedHost;
  SpeedTestMode _mode = SpeedTestMode.standard;
  bool _running = false;
  bool _isVpnActive = false;
  SpeedTestProgress? _progress;
  SpeedTestResult? _result;
  NasneSpeedTestRunner? _runner;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _selectedHost = widget.initialHost;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_refreshNetworkRoute());
      }
    });
  }

  @override
  void dispose() {
    _runner?.cancel();
    _runner = null;
    _scrollController.dispose();
    super.dispose();
  }

  RegisteredNasne? _resolveSelectedNasne(List<RegisteredNasne> regs) {
    if (regs.isEmpty) return null;
    final host = _selectedHost;
    if (host != null) {
      for (final r in regs) {
        if (r.host == host) return r;
      }
    }
    return ref.read(selectedRegistrationProvider) ?? regs.first;
  }

  Future<void> _refreshNetworkRoute() async {
    final helper = ref.read(fireTvHelperProvider);
    var vpn = false;
    if (helper.isAndroid) {
      try {
        vpn = await helper.isVpnActive();
      } catch (_) {}
    }
    if (mounted) {
      setState(() => _isVpnActive = vpn);
    }
  }

  Future<({RecordedTitle title, TitleRes res})?> _pickSampleRecording(
    RegisteredNasne reg,
  ) async {
    final cached = ref.read(titlesProvider(reg)).value?.titles;
    if (cached != null && cached.isNotEmpty) {
      for (final title in cached) {
        if (title.recordingFlag || title.res.isEmpty) continue;
        final res = _preferHighBitrateRes(title.res);
        if (res != null) return (title: title, res: res);
      }
    }
    try {
      final client = ref.read(httpClientProvider);
      final device = NasneDevice.direct(reg.host);
      final cds = device.controlUrl(SoapServices.contentDirectory.serviceType);
      if (cds == null) return null;
      final dlna = DlnaMetadataService(
        soap: SoapTransport(client: client),
        controlUrl: cds,
      );
      final page = await dlna.browsePage(
        MetadataService.allRecordingsContainer,
        requestedCount: 8,
      );
      for (final item in page.items) {
        if (item.res.isEmpty) continue;
        final res = _preferHighBitrateRes(item.res);
        if (res == null) continue;
        final title = RecordedTitle(
          id: item.titleId ?? item.id,
          title: item.title,
          res: item.res,
        );
        return (title: title, res: res);
      }
    } catch (_) {}
    return null;
  }

  static TitleRes? _preferHighBitrateRes(List<TitleRes> items) {
    if (items.isEmpty) return null;
    final sorted = [...items]
      ..sort((a, b) {
        final aDr = (a.quality ?? '').toLowerCase() == 'dr' ? 1 : 0;
        final bDr = (b.quality ?? '').toLowerCase() == 'dr' ? 1 : 0;
        if (aDr != bDr) return bDr.compareTo(aDr);
        return (b.cleartextSize ?? 0).compareTo(a.cleartextSize ?? 0);
      });
    return sorted.first;
  }

  Future<void> _startTest(RegisteredNasne reg) async {
    if (_running) return;
    await _refreshNetworkRoute();
    if (!mounted) return;
    final client = ref.read(httpClientProvider);
    final runner = NasneSpeedTestRunner(
      host: reg.host,
      plain: WebApiTransport(reg.host, client: client),
      authed: WebApiTransport(
        reg.host,
        client: client,
        tokenProvider: reg.tokenProvider,
      ),
      httpClient: client,
      playbackEngine: ref.read(playbackEngineProvider),
      hasCredentials: () async =>
          (await ref.read(credentialStoreProvider).load()) != null,
      pickSampleRecording: () => _pickSampleRecording(reg),
    );
    _runner = runner;
    setState(() {
      _running = true;
      _result = null;
      _progress = const SpeedTestProgress(
        phase: SpeedTestPhase.measuringRtt,
        statusMessage: '計測の準備をしています…',
      );
    });

    final result = await runner.run(
      mode: _mode,
      isVpnActive: _isVpnActive || isTailscaleIpv4Address(reg.host),
      onProgress: (p) {
        if (!mounted || !identical(_runner, runner)) return;
        setState(() => _progress = p);
      },
    );
    if (!mounted || !identical(_runner, runner)) return;
    setState(() {
      _running = false;
      _result = result;
    });
  }

  void _cancelTest() {
    _runner?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final regs = ref.watch(registrationsProvider).value ?? const [];
    final reg = _resolveSelectedNasne(regs);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = AntennaSignalPalette.of(isDark);
    final samples = _running
        ? (_progress?.downloadSamples ?? const [])
        : (_result?.samples ?? const []);
    final size = MediaQuery.sizeOf(context);
    final isCompact = size.height < 640;
    final isWide = size.width >= 720;

    return AppGothicScope(
      child: Focus(
        canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (!_scrollController.hasClients) return KeyEventResult.ignored;
        final maxScroll = _scrollController.position.maxScrollExtent;
        if (maxScroll <= 0) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.pageDown) {
          unawaited(
            _scrollController.animateTo(
              (_scrollController.offset + 140).clamp(0.0, maxScroll),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
            ),
          );
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.pageUp) {
          unawaited(
            _scrollController.animateTo(
              (_scrollController.offset - 140).clamp(0.0, maxScroll),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
            ),
          );
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: isCompact ? 44 : null,
          title: Text(
            'nasne スピードテスト',
            style: isCompact ? Theme.of(context).textTheme.titleMedium : null,
          ),
        ),
        body: reg == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('登録済みの nasne がありません。先に設定画面から登録してください。'),
                ),
              )
            : ListView(
                controller: _scrollController,
                scrollCacheExtent: ref.watch(uiControlModeProvider).isTv
                    ? const ScrollCacheExtent.pixels(2000)
                    : null,
                padding: isCompact
                    ? const EdgeInsets.fromLTRB(16, 8, 16, 12)
                    : const EdgeInsets.all(16),
                children: [
                if (regs.length > 1) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '対象 nasne:',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      for (final item in regs)
                        ChoiceChip(
                          label: Text(
                            resolveNasneDisplayName(
                              item,
                              ref.watch(nasneDisplayNamesProvider),
                            ),
                          ),
                          selected: item.host == reg.host,
                          onSelected: _running
                              ? null
                              : (selected) {
                                  if (!selected) return;
                                  setState(() {
                                    _selectedHost = item.host;
                                    _result = null;
                                  });
                                },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${reg.friendlyName} (${reg.host})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  (_isVpnActive ||
                                          isTailscaleIpv4Address(reg.host))
                                      ? '経路: VPN / Tailscale 経由'
                                      : '経路: ローカル LAN',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                            FilledButton.icon(
                              key: const ValueKey('speed_test_start_button'),
                              onPressed: _running
                                  ? _cancelTest
                                  : () => unawaited(_startTest(reg)),
                              icon: Icon(
                                _running ? Icons.stop : Icons.speed,
                              ),
                              label: Text(_running ? '計測を中止' : '測定開始'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text('方式:', style: TextStyle(fontSize: 12)),
                            ChoiceChip(
                              key: const ValueKey('speed_mode_standard'),
                              visualDensity: VisualDensity.compact,
                              label: const Text(
                                '標準（実録画転送）',
                                style: TextStyle(fontSize: 12),
                              ),
                              selected: _mode == SpeedTestMode.standard,
                              onSelected: _running
                                  ? null
                                  : (s) {
                                      if (s) {
                                        setState(
                                          () => _mode = SpeedTestMode.standard,
                                        );
                                      }
                                    },
                            ),
                            ChoiceChip(
                              key: const ValueKey('speed_mode_lightweight'),
                              visualDensity: VisualDensity.compact,
                              label: const Text(
                                '軽量（EPG転送）',
                                style: TextStyle(fontSize: 12),
                              ),
                              selected: _mode == SpeedTestMode.lightweight,
                              onSelected: _running
                                  ? null
                                  : (s) {
                                      if (s) {
                                        setState(
                                          () =>
                                              _mode = SpeedTestMode.lightweight,
                                        );
                                      }
                                    },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_running && _progress != null)
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _progress!.statusMessage,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (samples.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 120,
                              child: _SpeedChart(
                                samples: samples,
                                lineColor: palette.good,
                                isDark: isDark,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_result != null) ...[
                  FocusableScrollSection(
                    alignment: 0.5,
                    child: _buildResultCard(
                      context: context,
                      result: _result!,
                      palette: palette,
                      isDark: isDark,
                      isWide: isWide,
                      isCompact: isCompact,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                FocusableScrollSection(
                  alignment: 1.0,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text(
                      '※ チューナーは使用しません（録画・視聴に影響なし）。標準モードは録画番組の DTCP-IP 転送を一瞬だけ読み取り実測し、再生位置（レジューム）は変更しません。',
                      key: const ValueKey('speed_test_footer_note'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
            ),
      ),
      ),
    );
  }

  Widget _buildResultCard({
    required BuildContext context,
    required SpeedTestResult result,
    required AntennaSignalPalette palette,
    required bool isDark,
    required bool isWide,
    required bool isCompact,
  }) {
    if (result.phase == SpeedTestPhase.failed ||
        result.phase == SpeedTestPhase.cancelled) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            result.phase == SpeedTestPhase.cancelled
                ? '計測を中止しました。'
                : (result.errorMessage ?? '計測に失敗しました。'),
            style: TextStyle(
              color: palette.warning,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    final verdictColor = switch (result.verdict) {
      SpeedTestVerdict.drAll || SpeedTestVerdict.drTerrestrial => palette.good,
      SpeedTestVerdict.tripleOrMobileHigh ||
      SpeedTestVerdict.mobileRecommended => palette.caution,
      SpeedTestVerdict.insufficient => palette.poor,
    };
    final transferredMb = (result.transferredBytes / (1024 * 1024))
        .toStringAsFixed(2);

    final summaryColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    result.downloadMbps.toStringAsFixed(1),
                    key: const ValueKey('speed_test_mbps_value'),
                    style: TextStyle(
                      color: verdictColor,
                      fontSize: isCompact ? 32 : 38,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Mbps',
                    style: TextStyle(
                      color: verdictColor,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              key: const ValueKey('speed_test_verdict_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: verdictColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: verdictColor.withValues(alpha: 0.5),
                ),
              ),
              child: Text(
                result.verdict.title,
                style: TextStyle(
                  color: verdictColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          result.verdict.detail,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontSize: isCompact ? 12.5 : null,
          ),
        ),
        if (result.samples.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: isCompact ? 96 : 130,
            child: _SpeedChart(
              samples: result.samples,
              lineColor: verdictColor,
              isDark: isDark,
            ),
          ),
        ],
      ],
    );

    final metricsColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _metricChip(
              context,
              '平均応答 (RTT)',
              '${result.avgRttMs.toStringAsFixed(1)} ms',
            ),
            _metricChip(
              context,
              '最小 / 最大 RTT',
              '${result.minRttMs.toStringAsFixed(1)} / ${result.maxRttMs.toStringAsFixed(1)} ms',
            ),
            _metricChip(
              context,
              'ジッター',
              '${result.jitterMs.toStringAsFixed(1)} ms',
            ),
            _metricChip(
              context,
              '転送量 / 時間',
              '$transferredMb MB (${result.transferDurationMs} ms)',
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '計測方式: ${result.usedMethodLabel}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (result.fallbackReason != null) ...[
          const SizedBox(height: 4),
          Text(
            '※ ${result.fallbackReason}',
            style: TextStyle(color: palette.warning, fontSize: 12),
          ),
        ],
      ],
    );

    return Card(
      key: const ValueKey('speed_test_result_card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.all(isCompact ? 12 : 16),
        child: isWide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: summaryColumn),
                  const SizedBox(width: 16),
                  Expanded(flex: 4, child: metricsColumn),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  summaryColumn,
                  const SizedBox(height: 12),
                  metricsColumn,
                ],
              ),
      ),
    );
  }

  Widget _metricChip(BuildContext context, String label, String value) {
    final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          Text(
            value,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeedChart extends StatelessWidget {
  const _SpeedChart({
    required this.samples,
    required this.lineColor,
    required this.isDark,
  });

  final List<SpeedTestSample> samples;
  final Color lineColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SpeedChartPainter(
        samples: samples,
        lineColor: lineColor,
        isDark: isDark,
      ),
      size: Size.infinite,
    );
  }
}

class _SpeedChartPainter extends CustomPainter {
  const _SpeedChartPainter({
    required this.samples,
    required this.lineColor,
    required this.isDark,
  });

  final List<SpeedTestSample> samples;
  final Color lineColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || samples.isEmpty) return;
    final maxMbps = math.max(
      10.0,
      samples.fold<double>(0.0, (m, s) => math.max(m, s.mbps)) * 1.15,
    );
    const pad = 10.0;
    final rect = Rect.fromLTRB(
      pad,
      pad,
      math.max(pad + 1, size.width - pad),
      math.max(pad + 1, size.height - 20),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(8)),
      Paint()
        ..color = isDark
            ? Colors.black.withValues(alpha: 0.35)
            : Colors.black.withValues(alpha: 0.04),
    );

    final points = <Offset>[];
    final count = samples.length;
    for (var i = 0; i < count; i++) {
      final x = count == 1
          ? rect.center.dx
          : rect.left + (i / (count - 1)) * rect.width;
      final t = (samples[i].mbps / maxMbps).clamp(0.0, 1.0);
      final y = rect.bottom - t * rect.height;
      points.add(Offset(x, y));
    }

    if (points.length >= 2) {
      final area = Path()..moveTo(points.first.dx, rect.bottom);
      for (final p in points) {
        area.lineTo(p.dx, p.dy);
      }
      area
        ..lineTo(points.last.dx, rect.bottom)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              lineColor.withValues(alpha: 0.25),
              lineColor.withValues(alpha: 0.02),
            ],
          ).createShader(rect),
      );
      final line = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        line.lineTo(points[i].dx, points[i].dy);
      }
      canvas.drawPath(
        line,
        Paint()
          ..color = lineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
    } else {
      canvas.drawCircle(points.first, 4, Paint()..color = lineColor);
    }

    final labelStyle = TextStyle(
      color: isDark ? Colors.white60 : Colors.black54,
      fontSize: 10,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final tp = TextPainter(
      text: TextSpan(
        text: '${maxMbps.toStringAsFixed(0)} Mbps',
        style: labelStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(rect.left + 4, rect.top + 2));
  }

  @override
  bool shouldRepaint(covariant _SpeedChartPainter oldDelegate) =>
      oldDelegate.samples != samples ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.isDark != isDark;
}
