/// nasne network RTT / jitter and throughput speed test (tuner-free).
///
/// Phase 1 probes `/status/currDateGet` 8 times to measure latency & jitter.
/// Phase 2 measures effective download throughput (Mbps):
/// - Standard mode: streams a short sample from an existing recorded title
///   over the real DTCP-IP path (without updating resume position) for up to
///   3.5 seconds or 12 MB, automatically falling back to EPG binary transfer
///   if credentials, recordings, or streaming slots are unavailable.
/// - Lightweight mode: streams `/chEpg/EPGGet` and computes pure transfer
///   throughput between first payload byte and EOF (excluding server TTFB).
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../endpoints.dart';
import '../json_util.dart';
import '../models/channel.dart';
import '../models/title.dart';
import '../parsing/epg.dart';
import '../transport/webapi_transport.dart';
import 'interfaces.dart';

enum SpeedTestMode { standard, lightweight }

enum SpeedTestPhase {
  idle,
  measuringRtt,
  measuringDownload,
  completed,
  cancelled,
  failed,
}

enum SpeedTestVerdict {
  drAll,
  drTerrestrial,
  tripleOrMobileHigh,
  mobileRecommended,
  insufficient,
}

extension SpeedTestVerdictInfo on SpeedTestVerdict {
  String get title => switch (this) {
    SpeedTestVerdict.drAll => 'BS / 地デジ DR（最高画質）まで快適',
    SpeedTestVerdict.drTerrestrial => '地デジ DR / BS 圧縮画質が快適',
    SpeedTestVerdict.tripleOrMobileHigh => '3倍モード / モバイル高画質 OK',
    SpeedTestVerdict.mobileRecommended => 'モバイル低〜中画質を推奨',
    SpeedTestVerdict.insufficient => '帯域不足（再生が途切れやすい状態）',
  };

  String get detail => switch (this) {
    SpeedTestVerdict.drAll =>
      '実効 25 Mbps 以上あり、無変換の DR（放送波そのまま）でも安定して視聴できます。',
    SpeedTestVerdict.drTerrestrial =>
      '実効 15 Mbps 以上あり、地デジ DR や BS/CS の圧縮画質で安定視聴できます。',
    SpeedTestVerdict.tripleOrMobileHigh =>
      '実効 6〜15 Mbps です。モバイル高画質・3倍録画の視聴に適しています（DR は回線変動で途切れることがあります）。',
    SpeedTestVerdict.mobileRecommended =>
      '実効 2〜6 Mbps です。モバイル画質（低〜標準）での視聴をおすすめします。',
    SpeedTestVerdict.insufficient =>
      '実効 2 Mbps 未満です。Wi-Fi 電波や Tailscale 経由（DERP リレー等）の通信経路をご確認ください。',
  };
}

SpeedTestVerdict evaluateSpeedTestVerdict(double mbps) {
  if (mbps >= 25.0) return SpeedTestVerdict.drAll;
  if (mbps >= 15.0) return SpeedTestVerdict.drTerrestrial;
  if (mbps >= 6.0) return SpeedTestVerdict.tripleOrMobileHigh;
  if (mbps >= 2.0) return SpeedTestVerdict.mobileRecommended;
  return SpeedTestVerdict.insufficient;
}

({double minMs, double avgMs, double maxMs, double jitterMs})
summarizeRttSamples(List<double> rtts) {
  if (rtts.isEmpty) {
    return (minMs: 0.0, avgMs: 0.0, maxMs: 0.0, jitterMs: 0.0);
  }
  var minV = rtts.first;
  var maxV = rtts.first;
  var sum = 0.0;
  var jitterSum = 0.0;
  for (var i = 0; i < rtts.length; i++) {
    final v = rtts[i];
    if (v < minV) minV = v;
    if (v > maxV) maxV = v;
    sum += v;
    if (i > 0) {
      jitterSum += (v - rtts[i - 1]).abs();
    }
  }
  final jitter = rtts.length >= 2 ? jitterSum / (rtts.length - 1) : 0.0;
  return (
    minMs: minV,
    avgMs: sum / rtts.length,
    maxMs: maxV,
    jitterMs: jitter,
  );
}

class SpeedTestSample {
  const SpeedTestSample({
    required this.elapsedSeconds,
    required this.mbps,
    required this.totalBytes,
  });

  final double elapsedSeconds;
  final double mbps;
  final int totalBytes;
}

class SpeedTestProgress {
  const SpeedTestProgress({
    required this.phase,
    required this.statusMessage,
    this.rttSamplesMs = const [],
    this.downloadSamples = const [],
    this.currentMbps,
    this.transferredBytes = 0,
  });

  final SpeedTestPhase phase;
  final String statusMessage;
  final List<double> rttSamplesMs;
  final List<SpeedTestSample> downloadSamples;
  final double? currentMbps;
  final int transferredBytes;
}

class SpeedTestResult {
  const SpeedTestResult({
    required this.phase,
    required this.minRttMs,
    required this.avgRttMs,
    required this.maxRttMs,
    required this.jitterMs,
    required this.downloadMbps,
    required this.transferredBytes,
    required this.transferDurationMs,
    required this.usedMethodLabel,
    required this.verdict,
    required this.samples,
    required this.isVpnActive,
    required this.measuredAt,
    this.fallbackReason,
    this.errorMessage,
  });

  final SpeedTestPhase phase;
  final double minRttMs;
  final double avgRttMs;
  final double maxRttMs;
  final double jitterMs;
  final double downloadMbps;
  final int transferredBytes;
  final int transferDurationMs;
  final String usedMethodLabel;
  final String? fallbackReason;
  final SpeedTestVerdict verdict;
  final List<SpeedTestSample> samples;
  final bool isVpnActive;
  final DateTime measuredAt;
  final String? errorMessage;
}

class _TransferOutcome {
  const _TransferOutcome({
    required this.bytes,
    required this.durationMs,
    required this.mbps,
    required this.samples,
  });

  final int bytes;
  final int durationMs;
  final double mbps;
  final List<SpeedTestSample> samples;
}

/// Runs latency + download throughput measurements against a single nasne.
class NasneSpeedTestRunner {
  NasneSpeedTestRunner({
    required this.host,
    required this.plain,
    required this.authed,
    required this.httpClient,
    this.playbackEngine,
    this.pickSampleRecording,
    this.hasCredentials,
    this.loopbackClientFactory,
    this.rttSampleCount = 8,
    this.maxStreamDuration = const Duration(milliseconds: 3500),
    this.maxStreamBytes = 12 * 1024 * 1024,
  });

  final String host;
  final WebApiTransport plain;
  final WebApiTransport authed;
  final http.Client httpClient;
  final PlaybackEngine? playbackEngine;
  final Future<({RecordedTitle title, TitleRes res})?> Function()?
  pickSampleRecording;
  final Future<bool> Function()? hasCredentials;
  final http.Client Function()? loopbackClientFactory;
  final int rttSampleCount;
  final Duration maxStreamDuration;
  final int maxStreamBytes;

  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
  }

  Future<SpeedTestResult> run({
    required SpeedTestMode mode,
    bool isVpnActive = false,
    void Function(SpeedTestProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final rtts = <double>[];
    final samples = <SpeedTestSample>[];

    void emitProgress(
      SpeedTestPhase phase,
      String message, {
      double? currentMbps,
      int transferredBytes = 0,
    }) {
      onProgress?.call(
        SpeedTestProgress(
          phase: phase,
          statusMessage: message,
          rttSamplesMs: List.unmodifiable(rtts),
          downloadSamples: List.unmodifiable(samples),
          currentMbps: currentMbps,
          transferredBytes: transferredBytes,
        ),
      );
    }

    // Phase 1: Latency & jitter via lightweight currDateGet.
    emitProgress(
      SpeedTestPhase.measuringRtt,
      '応答速度（RTT / ジッター）を計測しています… (0/$rttSampleCount)',
    );
    try {
      for (var i = 0; i < rttSampleCount; i++) {
        if (_cancelled) return _cancelledResult(rtts, samples, isVpnActive);
        final sw = Stopwatch()..start();
        await plain.getJson(
          WebApiEndpoints.currDateGet,
          timeoutOverride: const Duration(seconds: 3),
          maxAttempts: 1,
        );
        sw.stop();
        rtts.add(sw.elapsedMicroseconds / 1000.0);
        emitProgress(
          SpeedTestPhase.measuringRtt,
          '応答速度（RTT / ジッター）を計測しています… (${i + 1}/$rttSampleCount)',
        );
      }
    } catch (e) {
      return _failedResult(
        rtts: rtts,
        samples: samples,
        isVpnActive: isVpnActive,
        message: 'nasne との通信に失敗しました（$e）',
      );
    }

    if (_cancelled) return _cancelledResult(rtts, samples, isVpnActive);
    final rttSummary = summarizeRttSamples(rtts);

    // Phase 2: Download throughput.
    var usedMethod = '軽量テスト（EPG バイナリ転送）';
    String? fallbackReason;
    _TransferOutcome? outcome;

    if (mode == SpeedTestMode.standard) {
      final canTryDtcp =
          playbackEngine != null &&
          playbackEngine!.isSupported &&
          pickSampleRecording != null;
      if (canTryDtcp) {
        final credsOk = hasCredentials == null ? true : await hasCredentials!();
        if (!credsOk) {
          fallbackReason = 'DTCP-IP 資格情報が未設定のため EPG 転送で計測しました';
        } else {
          emitProgress(
            SpeedTestPhase.measuringDownload,
            'DTCP-IP 実録画転送で実効速度を計測しています…',
          );
          try {
            final picked = await pickSampleRecording!();
            if (_cancelled) return _cancelledResult(rtts, samples, isVpnActive);
            if (picked == null) {
              fallbackReason = '録画番組が見つからないため EPG 転送で計測しました';
            } else {
              outcome = await _measureDtcpTitleTransfer(
                title: picked.title,
                res: picked.res,
                onSample: (s) {
                  samples.add(s);
                  emitProgress(
                    SpeedTestPhase.measuringDownload,
                    'DTCP-IP 実録画転送を計測中… ${s.mbps.toStringAsFixed(1)} Mbps',
                    currentMbps: s.mbps,
                    transferredBytes: s.totalBytes,
                  );
                },
              );
              usedMethod = '標準テスト（DTCP-IP 実録画転送）';
            }
          } catch (e) {
            fallbackReason = 'DTCP-IP 転送テストを利用できなかったため EPG 転送で計測しました（$e）';
          }
        }
      } else {
        fallbackReason = '録画転送テストの準備ができない環境のため EPG 転送で計測しました';
      }
    }

    if (_cancelled) return _cancelledResult(rtts, samples, isVpnActive);

    if (outcome == null) {
      samples.clear();
      emitProgress(
        SpeedTestPhase.measuringDownload,
        '番組表バイナリ（EPGGet）転送で実効速度を計測しています…',
      );
      try {
        outcome = await _measureEpgTransfer(
          onSample: (s) {
            samples.add(s);
            emitProgress(
              SpeedTestPhase.measuringDownload,
              '番組表データ転送を計測中… ${s.mbps.toStringAsFixed(1)} Mbps',
              currentMbps: s.mbps,
              transferredBytes: s.totalBytes,
            );
          },
        );
      } catch (e) {
        return _failedResult(
          rtts: rtts,
          samples: samples,
          isVpnActive: isVpnActive,
          message: 'スループット計測に失敗しました（$e）',
        );
      }
    }

    if (_cancelled) return _cancelledResult(rtts, samples, isVpnActive);

    return SpeedTestResult(
      phase: SpeedTestPhase.completed,
      minRttMs: rttSummary.minMs,
      avgRttMs: rttSummary.avgMs,
      maxRttMs: rttSummary.maxMs,
      jitterMs: rttSummary.jitterMs,
      downloadMbps: outcome.mbps,
      transferredBytes: outcome.bytes,
      transferDurationMs: outcome.durationMs,
      usedMethodLabel: usedMethod,
      fallbackReason: fallbackReason,
      verdict: evaluateSpeedTestVerdict(outcome.mbps),
      samples: List.unmodifiable(outcome.samples),
      isVpnActive: isVpnActive,
      measuredAt: DateTime.now(),
    );
  }

  Future<_TransferOutcome> _measureDtcpTitleTransfer({
    required RecordedTitle title,
    required TitleRes res,
    required void Function(SpeedTestSample sample) onSample,
  }) async {
    PlaybackSession? session;
    http.Client? localClient;
    try {
      session = await playbackEngine!.startPlayback(title, res);
      if (_cancelled) {
        throw StateError('cancelled');
      }
      localClient =
          loopbackClientFactory?.call() ??
          IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 5));
      final req = http.Request('GET', session.mediaUri);
      final streamed = await localClient
          .send(req)
          .timeout(const Duration(seconds: 6));
      if (streamed.statusCode != 200 && streamed.statusCode != 206) {
        throw StateError('HTTP ${streamed.statusCode}');
      }
      return await _consumeTimedStream(
        stream: streamed.stream,
        maxDuration: maxStreamDuration,
        maxBytes: maxStreamBytes,
        onSample: onSample,
      );
    } finally {
      try {
        localClient?.close();
      } catch (_) {}
      if (session != null) {
        try {
          await session.stop().timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
    }
  }

  Future<_TransferOutcome> _measureEpgTransfer({
    required void Function(SpeedTestSample sample) onSample,
  }) async {
    var bType = 3; // BS EPG is typically ~0.8 MB (ideal for throughput check).
    List<Channel> channels = await _fetchChannels(bType);
    if (channels.isEmpty) {
      bType = 2;
      channels = await _fetchChannels(bType);
    }
    if (channels.isEmpty) {
      throw StateError('no channels available for EPG probe');
    }
    final verBytes = await plain.getBytes(
      WebApiEndpoints.epgVersionInfoGet,
      params: {'broadcastingType': '$bType'},
    );
    if (_cancelled) throw StateError('cancelled');
    final isSatellite = bType == 3 || bType == 4;
    final services = isSatellite
        ? parseSatelliteEpgVersionServices(verBytes, channels)
        : parseEpgVersionServices(verBytes);
    final selected = services.length > 25 ? services.sublist(0, 25) : services;
    if (selected.isEmpty) {
      throw StateError('no EPG services available');
    }
    final body = buildEpgGetBody(selected);
    final tokens = authed.tokenProvider;
    if (tokens == null) {
      throw StateError('missing nasne auth token');
    }
    final uri = Uri(
      scheme: 'http',
      host: host,
      port: WebApiTransport.port,
      path: WebApiEndpoints.epgGet.path,
    );
    final req = http.Request('POST', uri)
      ..headers['Content-Type'] = 'application/binary'
      ..headers['X-DTVToken'] = tokens.tokenForBytes(
        WebApiEndpoints.epgGet.path,
        body,
      )
      ..bodyBytes = body;

    final resp = await httpClient
        .send(req)
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) {
      throw StateError('HTTP ${resp.statusCode}');
    }
    return _consumeTimedStream(
      stream: resp.stream,
      maxDuration: const Duration(seconds: 6),
      maxBytes: 16 * 1024 * 1024,
      onSample: onSample,
    );
  }

  Future<List<Channel>> _fetchChannels(int bType) async {
    try {
      final json = await plain.getJson(
        WebApiEndpoints.channelListGet,
        params: {'broadcastingType': '$bType'},
        timeoutOverride: const Duration(seconds: 4),
        maxAttempts: 1,
      );
      return [
        for (final e in optList(json, 'channel'))
          if (e is Map)
            Channel.fromJson(e.cast<String, dynamic>(), broadcastingType: bType),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<_TransferOutcome> _consumeTimedStream({
    required Stream<List<int>> stream,
    required Duration maxDuration,
    required int maxBytes,
    required void Function(SpeedTestSample sample) onSample,
  }) async {
    final completer = Completer<_TransferOutcome>();
    final samples = <SpeedTestSample>[];
    Stopwatch? xferSw;
    var totalBytes = 0;
    var windowBytes = 0;
    var lastBucketMs = 0;
    late final StreamSubscription<List<int>> sub;

    void finish() {
      if (completer.isCompleted) return;
      final elapsedMs = xferSw?.elapsedMilliseconds ?? 0;
      final safeMs = math.max(1, elapsedMs);
      final overallMbps = (totalBytes * 8.0) / (safeMs / 1000.0) / 1e6;
      if (samples.isEmpty && totalBytes > 0) {
        final s = SpeedTestSample(
          elapsedSeconds: safeMs / 1000.0,
          mbps: overallMbps,
          totalBytes: totalBytes,
        );
        samples.add(s);
        onSample(s);
      }
      completer.complete(
        _TransferOutcome(
          bytes: totalBytes,
          durationMs: elapsedMs,
          mbps: totalBytes == 0 ? 0.0 : overallMbps,
          samples: samples,
        ),
      );
    }

    sub = stream.listen(
      (chunk) {
        if (_cancelled) {
          unawaited(sub.cancel());
          finish();
          return;
        }
        xferSw ??= Stopwatch()..start();
        totalBytes += chunk.length;
        windowBytes += chunk.length;

        final elapsedMs = xferSw!.elapsedMilliseconds;
        final bucketDeltaMs = elapsedMs - lastBucketMs;
        if (bucketDeltaMs >= 250) {
          final instMbps =
              (windowBytes * 8.0) / (bucketDeltaMs / 1000.0) / 1e6;
          final sample = SpeedTestSample(
            elapsedSeconds: elapsedMs / 1000.0,
            mbps: instMbps,
            totalBytes: totalBytes,
          );
          samples.add(sample);
          onSample(sample);
          windowBytes = 0;
          lastBucketMs = elapsedMs;
        }

        if (xferSw!.elapsed >= maxDuration || totalBytes >= maxBytes) {
          unawaited(sub.cancel());
          finish();
        }
      },
      onError: (Object err, StackTrace st) {
        if (!completer.isCompleted) {
          if (totalBytes > 0) {
            finish();
          } else {
            completer.completeError(err, st);
          }
        }
      },
      onDone: finish,
      cancelOnError: true,
    );

    return completer.future.timeout(
      maxDuration + const Duration(seconds: 6),
      onTimeout: () {
        unawaited(sub.cancel());
        final elapsedMs = xferSw?.elapsedMilliseconds ?? 0;
        if (totalBytes > 0) {
          final safeMs = math.max(1, elapsedMs);
          final overallMbps = (totalBytes * 8.0) / (safeMs / 1000.0) / 1e6;
          return _TransferOutcome(
            bytes: totalBytes,
            durationMs: elapsedMs,
            mbps: overallMbps,
            samples: samples,
          );
        }
        throw TimeoutException('stream read timed out');
      },
    );
  }

  SpeedTestResult _cancelledResult(
    List<double> rtts,
    List<SpeedTestSample> samples,
    bool isVpnActive,
  ) {
    final s = summarizeRttSamples(rtts);
    return SpeedTestResult(
      phase: SpeedTestPhase.cancelled,
      minRttMs: s.minMs,
      avgRttMs: s.avgMs,
      maxRttMs: s.maxMs,
      jitterMs: s.jitterMs,
      downloadMbps: 0.0,
      transferredBytes: samples.isEmpty ? 0 : samples.last.totalBytes,
      transferDurationMs: 0,
      usedMethodLabel: '中止',
      verdict: SpeedTestVerdict.insufficient,
      samples: List.unmodifiable(samples),
      isVpnActive: isVpnActive,
      measuredAt: DateTime.now(),
    );
  }

  SpeedTestResult _failedResult({
    required List<double> rtts,
    required List<SpeedTestSample> samples,
    required bool isVpnActive,
    required String message,
  }) {
    final s = summarizeRttSamples(rtts);
    return SpeedTestResult(
      phase: SpeedTestPhase.failed,
      minRttMs: s.minMs,
      avgRttMs: s.avgMs,
      maxRttMs: s.maxMs,
      jitterMs: s.jitterMs,
      downloadMbps: 0.0,
      transferredBytes: 0,
      transferDurationMs: 0,
      usedMethodLabel: '失敗',
      verdict: SpeedTestVerdict.insufficient,
      samples: List.unmodifiable(samples),
      isVpnActive: isVpnActive,
      measuredAt: DateTime.now(),
      errorMessage: message,
    );
  }
}
