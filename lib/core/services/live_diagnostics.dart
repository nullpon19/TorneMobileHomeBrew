/// Two-stage diagnostics for live playback start timeouts & failures.
///
/// Stage 1 (safe on every nasne model) queries `/status/boxStatusListGet` and
/// `/status/dtcpipClientListGet` to separate network/Tailscale unreachability,
/// B-CAS card errors, and tuner contention from broadcast reception problems.
///
/// Stage 2 (only when nasne is reachable, B-CAS is OK, and the tuner is idle)
/// measures real-time physical antenna level and BER across multiple samples
/// via `/status/channelPhysicalInfoGetStart` -> `Get` (x N) -> `Stop`
/// (guaranteed in `finally`), catching wind/weather fluctuations as well as
/// persistently weak reception, and gracefully falling back to Stage 1 if
/// unsupported or busy.
library;

import '../endpoints.dart';
import '../json_util.dart';
import '../models/channel.dart';
import '../models/live_channel.dart';
import '../transport/webapi_transport.dart';

/// Categorized root cause shown on the player start-error screen.
enum LiveFailureCause {
  networkUnreachable,
  bcasError,
  tunerBusy,
  antennaSignalPoor,
  antennaSignalHealthyNoVideo,
  streamNoData,
}

/// Real-time progress snapshot emitted during multi-sample antenna probing.
class AntennaProbeProgress {
  const AntennaProbeProgress({
    required this.sampleIndex,
    required this.totalSamples,
    required this.physicalChannelLabel,
    required this.antennaLevel,
    required this.maxAntennaLevel,
    required this.minLevelSoFar,
    required this.maxLevelSoFar,
    this.ber,
  });

  final int sampleIndex;
  final int totalSamples;
  final String physicalChannelLabel;
  final int antennaLevel;
  final int maxAntennaLevel;
  final int minLevelSoFar;
  final int maxLevelSoFar;
  final double? ber;

  /// Human-readable single-line live status shown beside the spinner.
  String get formattedStatus {
    final rangeNote = sampleIndex >= 2 && minLevelSoFar != maxLevelSoFar
        ? '（$minLevelSoFar〜$maxLevelSoFar）'
        : '';
    return '受信状態を計測しています… ($sampleIndex/$totalSamples) '
        '$physicalChannelLabel・レベル $antennaLevel/$maxAntennaLevel$rangeNote';
  }
}

/// Real-time tuner reception snapshot from `/status/channelPhysicalInfoGet`.
class AntennaMeasurement {
  const AntennaMeasurement({
    required this.broadcastingType,
    required this.physicalChannelLabel,
    required this.antennaLevel,
    required this.maxAntennaLevel,
    this.ber,
    this.strength,
    this.minAntennaLevel,
    this.maxMeasuredAntennaLevel,
    this.maxBer,
    this.sampleCount = 1,
    this.levelSamples = const [],
  });

  /// WebAPI broadcastingType: 2 = terrestrial (DTTB), 3 = BS, 4 = CS.
  final int broadcastingType;

  /// Human-readable physical channel label (e.g. `UHF 48`, `BS TP 15`).
  final String physicalChannelLabel;

  /// Latest measured antenna level (`0..80` for terrestrial, `0..60` for BS/CS).
  final int antennaLevel;

  /// Maximum scale (`80` for terrestrial, `60` for BS/CS).
  final int maxAntennaLevel;

  /// Latest measured bit error rate (`0.0` is error-free; `>= 1e-3` indicates
  /// severe corruption / demodulation breakdown).
  final double? ber;

  /// Optional raw signal strength reported by nasne.
  final int? strength;

  /// Lowest level observed across multi-sample measurement (defaults to
  /// [antennaLevel] for single-sample readings).
  final int? minAntennaLevel;

  /// Highest level observed across multi-sample measurement (defaults to
  /// [antennaLevel] for single-sample readings).
  final int? maxMeasuredAntennaLevel;

  /// Worst (maximum) bit error rate observed across samples.
  final double? maxBer;

  /// Number of valid physical readings aggregated into this measurement.
  final int sampleCount;

  /// Sequence of antenna levels observed during probing.
  final List<int> levelSamples;

  int get minLevel => minAntennaLevel ?? antennaLevel;

  int get maxLevel => maxMeasuredAntennaLevel ?? antennaLevel;

  double? get worstBer => maxBer ?? ber;

  int get levelSwing => maxLevel - minLevel;

  /// True when multi-sample probing detected rapid wide signal swings
  /// (e.g. strong wind shaking a roof antenna between 61 and 24).
  bool get isUnstableFluctuation => sampleCount >= 2 && levelSwing >= 15;

  /// Whether the signal level, swing, or bit error rate is poor enough to
  /// break live demodulation/streaming.
  bool get isPoorSignal {
    final peakBer = worstBer;
    if (peakBer != null && peakBer >= 1e-3) return true;
    if (isUnstableFluctuation) return true;
    if (broadcastingType == 2) {
      return minLevel <= 38;
    }
    return minLevel <= 25;
  }

  /// Compact user-facing summary of the measured reception metrics.
  String get formattedSummary {
    final hasRange = sampleCount >= 2 && minLevel != maxLevel;
    final swingTag = isUnstableFluctuation ? '（変動大）' : '';
    final levelText = hasRange
        ? '受信レベル $minLevel〜$maxLevel/$maxAntennaLevel$swingTag'
        : '受信レベル $antennaLevel/$maxAntennaLevel';
    final peakBer = worstBer;
    if (peakBer == null) {
      return '$physicalChannelLabel・$levelText';
    }
    final berPct = (peakBer * 100.0).toStringAsFixed(2);
    final berLabel = hasRange ? '最大エラー率(BER)' : 'エラー率(BER)';
    return '$physicalChannelLabel・$levelText・$berLabel $berPct%';
  }
}

/// User-facing diagnosis result for a live playback start failure.
class LiveFailureDiagnosis {
  const LiveFailureDiagnosis({
    required this.cause,
    required this.headline,
    required this.guidance,
    this.measurement,
    this.tailscaleHintIncluded = false,
  });

  final LiveFailureCause cause;
  final String headline;
  final String guidance;
  final AntennaMeasurement? measurement;
  final bool tailscaleHintIncluded;
}

/// Returns true when [host] is an IPv4 address in Tailscale's CGNAT block
/// (`100.64.0.0/10`, i.e., `100.64.0.0` through `100.127.255.255`).
bool isTailscaleIpv4Address(String host) {
  final trimmed = host.trim();
  final parts = trimmed.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final part in parts) {
    final v = int.tryParse(part);
    if (v == null || v < 0 || v > 255) return false;
    octets.add(v);
  }
  return octets[0] == 100 && octets[1] >= 64 && octets[1] <= 127;
}

/// Maps a DIDL `LiveChannel.bandId` (e.g. `0/video/LiveTuner/DTTB`) to the
/// nasne WebAPI `broadcastingType` (`2` = DTTB, `3` = BS, `4` = CS).
int? liveDiagnosticsBroadcastingType(String bandId) {
  final upper = bandId.toUpperCase();
  if (upper.contains('DTTB')) return 2;
  if (upper.contains('/BS') || upper.endsWith('BS')) return 3;
  if (upper.contains('/CS') || upper.endsWith('CS')) return 4;
  return null;
}

/// Builds the network-unreachable diagnosis, mentioning Tailscale ONLY when
/// [tailscaleRelevant] is true.
LiveFailureDiagnosis buildNetworkUnreachableDiagnosis({
  required bool tailscaleRelevant,
  required bool vpnActive,
}) {
  if (tailscaleRelevant) {
    final guidance = vpnActive
        ? 'Tailscale（VPN）の接続状態や、ご自宅側のネットワーク・nasne の電源を確認してください。'
        : '外出先の場合は Tailscale の接続状態と、ネットワーク接続を確認してください。';
    return LiveFailureDiagnosis(
      cause: LiveFailureCause.networkUnreachable,
      headline: 'nasne と通信できませんでした',
      guidance: guidance,
      tailscaleHintIncluded: true,
    );
  }
  return const LiveFailureDiagnosis(
    cause: LiveFailureCause.networkUnreachable,
    headline: 'nasne と通信できませんでした',
    guidance: 'nasne の電源やネットワーク接続を確認してください。',
    tailscaleHintIncluded: false,
  );
}

/// Builds a diagnosis from an [AntennaMeasurement].
LiveFailureDiagnosis buildAntennaMeasurementDiagnosis(
  AntennaMeasurement measurement,
) {
  final normalHint = measurement.broadcastingType == 2
      ? '目安: レベル 45 以上・BER 0.01% 未満'
      : '目安: レベル 35 以上・BER 0.01% 未満';
  if (measurement.isUnstableFluctuation) {
    return LiveFailureDiagnosis(
      cause: LiveFailureCause.antennaSignalPoor,
      headline: 'アンテナの受信状態が激しく変動しているため再生できませんでした',
      guidance:
          '強風や天候、アンテナ・ブースター・配線の影響で受信レベルが大きく上下しています（$normalHint）。他チャンネル（BS 等）で映るかもお試しください。',
      measurement: measurement,
    );
  }
  if (measurement.isPoorSignal) {
    return LiveFailureDiagnosis(
      cause: LiveFailureCause.antennaSignalPoor,
      headline: 'アンテナの受信状態が不安定なため再生できませんでした',
      guidance:
          '天候（強風・雨雪）やアンテナ線・ブースターの影響で放送波が乱れている可能性があります（$normalHint）。他チャンネル（BS 等）で映るかもお試しください。',
      measurement: measurement,
    );
  }
  return LiveFailureDiagnosis(
    cause: LiveFailureCause.antennaSignalHealthyNoVideo,
    headline: 'nasne との通信・アンテナレベルは正常ですが映像が届きませんでした',
    guidance:
        '一時的な電波変動や nasne 側の配信処理、または回線帯域の低下が考えられます。再試行するか、別チャンネル（BS 等）・モバイル画質でお試しください。',
    measurement: measurement,
  );
}

/// Runs the two-stage live start failure diagnostics against a nasne.
class LiveStartDiagnosticsService {
  LiveStartDiagnosticsService({
    required this.plain,
    required this.authed,
    this.delay = _defaultDelay,
    this.tunerReleaseDelay = const Duration(milliseconds: 400),
    this.antennaSettleDelay = const Duration(milliseconds: 1000),
    this.sampleCount = 6,
    this.sampleInterval = const Duration(milliseconds: 1000),
  });

  final WebApiTransport plain;
  final WebApiTransport authed;
  final Future<void> Function(Duration) delay;
  final Duration tunerReleaseDelay;
  final Duration antennaSettleDelay;
  final int sampleCount;
  final Duration sampleInterval;

  static Future<void> _defaultDelay(Duration d) => Future<void>.delayed(d);

  Future<bool> _cancellableDelay(
    Duration duration,
    bool Function()? isCancelled,
  ) async {
    if (duration <= Duration.zero) {
      return isCancelled?.call() != true;
    }
    if (isCancelled == null) {
      await delay(duration);
      return true;
    }
    const step = Duration(milliseconds: 100);
    var remaining = duration;
    while (remaining > Duration.zero) {
      if (isCancelled()) return false;
      final slice = remaining > step ? step : remaining;
      await delay(slice);
      remaining -= slice;
    }
    return !isCancelled();
  }

  Future<LiveFailureDiagnosis> diagnose({
    required LiveChannel? channel,
    required bool tailscaleRelevant,
    required bool vpnActive,
    List<Channel>? knownChannels,
    void Function(AntennaProbeProgress progress)? onAntennaProgress,
    bool Function()? isCancelled,
  }) async {
    // Stage 1: Lightweight reachability + B-CAS + recording status check.
    Map<String, dynamic> boxStatus;
    try {
      boxStatus = await plain.getJson(
        WebApiEndpoints.boxStatusListGet,
        timeoutOverride: const Duration(seconds: 4),
        maxAttempts: 1,
      );
    } catch (_) {
      return buildNetworkUnreachableDiagnosis(
        tailscaleRelevant: tailscaleRelevant,
        vpnActive: vpnActive,
      );
    }

    if (isCancelled?.call() == true) {
      return const LiveFailureDiagnosis(
        cause: LiveFailureCause.streamNoData,
        headline: '診断を中断しました',
        guidance: '',
      );
    }

    final bcas = boxStatus['BCASCardInsertStatus'];
    if (bcas is Map) {
      final status = optInt(bcas.cast<String, dynamic>(), 'status');
      if (status != null && status != 1) {
        return const LiveFailureDiagnosis(
          cause: LiveFailureCause.bcasError,
          headline: 'B-CAS カードが認識されていません',
          guidance: 'nasne 本体の B-CAS カードが正しく挿入されているかご確認ください。',
        );
      }
    }

    final timerInfo = boxStatus['tvTimerInfoStatus'];
    if (timerInfo is Map) {
      final nowId = optString(timerInfo.cast<String, dynamic>(), 'nowId');
      if (nowId != null && nowId.trim().isNotEmpty) {
        return const LiveFailureDiagnosis(
          cause: LiveFailureCause.tunerBusy,
          headline: 'nasne が録画中のため開始できませんでした',
          guidance: '現在 nasne のチューナーが録画に使用されています。録画終了後にお試しください。',
        );
      }
    }

    // Check active DTCP-IP streaming clients before touching the tuner for
    // Stage 2 antenna measurement.
    var activeClients = 0;
    try {
      final clients = await plain.getJson(
        WebApiEndpoints.dtcpipClientListGet,
        timeoutOverride: const Duration(seconds: 3),
        maxAttempts: 1,
      );
      activeClients = optInt(clients, 'number') ?? 0;
    } catch (_) {
      // Non-fatal: proceed cautiously.
    }
    if (activeClients > 0) {
      return const LiveFailureDiagnosis(
        cause: LiveFailureCause.tunerBusy,
        headline: '他の端末が nasne を視聴中です',
        guidance: '別の端末の視聴が終了してからもう一度お試しください。',
      );
    }

    // Stage 2: Multi-sample real-time antenna level & BER measurement (only
    // when tuner is free and physical channel metadata is available).
    if (channel != null &&
        authed.tokenProvider != null &&
        isCancelled?.call() != true) {
      final measurement = await _measureAntennaSignal(
        channel: channel,
        knownChannels: knownChannels,
        onProgress: onAntennaProgress,
        isCancelled: isCancelled,
      );
      if (measurement != null) {
        return buildAntennaMeasurementDiagnosis(measurement);
      }
    }

    // Stage 1 fallback: nasne is reachable and idle, yet no live broadcast
    // stream arrived.
    return const LiveFailureDiagnosis(
      cause: LiveFailureCause.streamNoData,
      headline: 'nasne とは通信できていますが、放送データを受信できませんでした',
      guidance: 'ご自宅のアンテナ受信状態（天候・アンテナ線・ブースター等）や、他チャンネル（BS 等）で映るかをご確認ください。',
    );
  }

  Future<AntennaMeasurement?> _measureAntennaSignal({
    required LiveChannel channel,
    List<Channel>? knownChannels,
    void Function(AntennaProbeProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final bType = liveDiagnosticsBroadcastingType(channel.bandId);
    if (bType == null) return null;

    final physicalValue = await _resolvePhysicalChannelParam(
      bType: bType,
      channel: channel,
      knownChannels: knownChannels,
    );
    if (physicalValue == null || physicalValue.isEmpty) return null;
    if (isCancelled?.call() == true) return null;

    final paramKey = bType == 2 ? 'freqChannelNo' : 'tp';
    final params = <String, String>{
      'broadcastingType': '$bType',
      paramKey: physicalValue,
    };
    final maxScale = bType == 2 ? 80 : 60;
    final label = bType == 2
        ? (physicalValue.startsWith('C')
              ? 'CATV ${physicalValue.substring(1)}'
              : 'UHF $physicalValue')
        : '${bType == 3 ? 'BS' : 'CS'} TP $physicalValue';

    if (!await _cancellableDelay(tunerReleaseDelay, isCancelled)) {
      return null;
    }

    final totalSamples = sampleCount < 1 ? 1 : sampleCount;
    var started = false;
    try {
      await authed.postJson(
        WebApiEndpoints.channelPhysicalInfoGetStart,
        form: params,
      );
      started = true;

      final samples = <int>[];
      int? minLevel;
      int? maxLevel;
      double? lastBer;
      double? worstBer;
      int? lastStrength;

      for (var i = 0; i < totalSamples; i++) {
        final waitDur = i == 0 ? antennaSettleDelay : sampleInterval;
        if (!await _cancellableDelay(waitDur, isCancelled)) {
          return null;
        }
        try {
          final info = await plain.getJson(
            WebApiEndpoints.channelPhysicalInfoGet,
            params: params,
            timeoutOverride: const Duration(seconds: 4),
            maxAttempts: 1,
          );
          if (isCancelled?.call() == true) return null;
          final level = optInt(info, 'antennaLevel');
          if (level == null) continue;
          final berRaw = info['BER'];
          final ber = berRaw is num
              ? berRaw.toDouble()
              : (berRaw is String ? double.tryParse(berRaw) : null);
          final strength = optInt(info, 'strength');

          samples.add(level);
          minLevel = minLevel == null || level < minLevel ? level : minLevel;
          maxLevel = maxLevel == null || level > maxLevel ? level : maxLevel;
          if (ber != null) {
            lastBer = ber;
            if (worstBer == null || ber > worstBer) {
              worstBer = ber;
            }
          }
          if (strength != null) {
            lastStrength = strength;
          }
          onProgress?.call(
            AntennaProbeProgress(
              sampleIndex: i + 1,
              totalSamples: totalSamples,
              physicalChannelLabel: label,
              antennaLevel: level,
              maxAntennaLevel: maxScale,
              minLevelSoFar: minLevel,
              maxLevelSoFar: maxLevel,
              ber: ber,
            ),
          );
        } catch (_) {
          // Single-sample failure is non-fatal if other samples succeed.
        }
      }

      if (samples.isEmpty || isCancelled?.call() == true) {
        return null;
      }

      return AntennaMeasurement(
        broadcastingType: bType,
        physicalChannelLabel: label,
        antennaLevel: samples.last,
        maxAntennaLevel: maxScale,
        ber: lastBer,
        strength: lastStrength,
        minAntennaLevel: minLevel,
        maxMeasuredAntennaLevel: maxLevel,
        maxBer: worstBer,
        sampleCount: samples.length,
        levelSamples: List.unmodifiable(samples),
      );
    } catch (_) {
      return null;
    } finally {
      if (started) {
        try {
          await authed
              .postJson(
                WebApiEndpoints.channelPhysicalInfoGetStop,
                form: params,
              )
              .timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
    }
  }

  Future<String?> _resolvePhysicalChannelParam({
    required int bType,
    required LiveChannel channel,
    List<Channel>? knownChannels,
  }) async {
    String? pickFrom(List<Channel> list) {
      for (final c in list) {
        if (c.broadcastingType != bType) continue;
        final matchesService =
            channel.serviceId != null && c.serviceId == channel.serviceId;
        final matchesNetwork =
            channel.networkId == null || c.networkId == channel.networkId;
        if (matchesService && matchesNetwork) {
          final val = bType == 2 ? c.freqChannelNo : c.tp;
          if (val != null && val.trim().isNotEmpty) return val.trim();
        }
      }
      return null;
    }

    if (knownChannels != null && knownChannels.isNotEmpty) {
      final hit = pickFrom(knownChannels);
      if (hit != null) return hit;
    }

    try {
      final json = await plain.getJson(
        WebApiEndpoints.channelListGet,
        params: {'broadcastingType': '$bType'},
        timeoutOverride: const Duration(seconds: 4),
        maxAttempts: 1,
      );
      final fetched = <Channel>[
        for (final e in optList(json, 'channel'))
          if (e is Map)
            Channel.fromJson(
              e.cast<String, dynamic>(),
              broadcastingType: bType,
            ),
      ];
      return pickFrom(fetched);
    } catch (_) {
      return null;
    }
  }
}
