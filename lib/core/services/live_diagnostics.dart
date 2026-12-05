/// Two-stage diagnostics & continuous real-time antenna monitor for live
/// playback failures and settings reception checks.
///
/// Stage 1 (safe on every nasne model) queries `/status/boxStatusListGet` and
/// `/status/dtcpipClientListGet` to separate network/Tailscale unreachability,
/// B-CAS card errors, and tuner contention from broadcast reception problems.
///
/// Stage 2 (only when nasne is reachable, B-CAS is OK, and the tuner is idle)
/// measures real-time physical antenna level and BER via
/// `/status/channelPhysicalInfoGetStart` -> `Get` -> `Stop` (guaranteed in
/// `finally`), catching wind/weather fluctuations as well as persistently weak
/// reception, and gracefully falling back to Stage 1 if unsupported or busy.
library;

import 'dart:async';
import 'dart:math' as math;

import '../endpoints.dart';
import '../json_util.dart';
import '../models/channel.dart';
import '../models/live_channel.dart';
import '../transport/webapi_transport.dart';

/// Categorized root cause shown on the player error / reception check screens.
enum LiveFailureCause {
  networkUnreachable,
  bcasError,
  tunerBusy,
  antennaSignalPoor,
  antennaSignalHealthyNoVideo,
  streamNoData,
}

/// Formats a physical channel parameter into a readable badge label
/// (e.g. `UHF 35`, `CATV 22`, `BS TP 15`, `CS TP 2`).
String formatPhysicalChannelLabel(int broadcastingType, String physicalValue) {
  final trimmed = physicalValue.trim();
  if (broadcastingType == 2) {
    if (trimmed.startsWith('C') || trimmed.startsWith('c')) {
      return 'CATV ${trimmed.substring(1)}';
    }
    return 'UHF $trimmed';
  }
  final band = broadcastingType == 3 ? 'BS' : 'CS';
  return '$band TP $trimmed';
}

/// One deduplicated physical frequency / transponder entry for reception checks.
class PhysicalAntennaChannel {
  const PhysicalAntennaChannel({
    required this.broadcastingType,
    required this.physicalValue,
    required this.physicalLabel,
    required this.serviceNames,
    this.primaryChannelNumber,
  });

  final int broadcastingType;
  final String physicalValue;
  final String physicalLabel;
  final List<String> serviceNames;
  final int? primaryChannelNumber;

  String get displayTitle {
    if (serviceNames.isEmpty) return physicalLabel;
    final primary = serviceNames.first;
    if (serviceNames.length == 1) {
      return '$physicalLabel  $primary';
    }
    return '$physicalLabel  $primary ほか${serviceNames.length - 1}局';
  }
}

/// Groups [channels] returned by `/status/channelListGet` into deduplicated
/// physical tuning targets sorted by physical channel / transponder number.
List<PhysicalAntennaChannel> groupPhysicalAntennaChannels(
  List<Channel> channels,
) {
  final buckets = <String, List<Channel>>{};
  for (final ch in channels) {
    final raw = ch.broadcastingType == 2 ? ch.freqChannelNo : ch.tp;
    final val = raw?.trim();
    if (val == null || val.isEmpty) continue;
    final key = '${ch.broadcastingType}:$val';
    (buckets[key] ??= <Channel>[]).add(ch);
  }
  final result = <PhysicalAntennaChannel>[];
  for (final group in buckets.values) {
    group.sort((a, b) {
      // Prefer standard TV services (serviceType == 1) and lowest channel number.
      final aTv = a.serviceType == 1 ? 0 : 1;
      final bTv = b.serviceType == 1 ? 0 : 1;
      if (aTv != bTv) return aTv.compareTo(bTv);
      final numCmp = a.channelNumber.compareTo(b.channelNumber);
      if (numCmp != 0) return numCmp;
      return a.serviceId.compareTo(b.serviceId);
    });
    final first = group.first;
    final bType = first.broadcastingType;
    final physVal = (bType == 2 ? first.freqChannelNo : first.tp)!.trim();
    final names = <String>[];
    final seenNames = <String>{};
    for (final ch in group) {
      // Skip 1seg / data services when standard TV services already exist.
      if (group.any((g) => g.serviceType == 1) && ch.serviceType != 1) {
        continue;
      }
      final name = ch.serviceName.trim();
      if (name.isNotEmpty && seenNames.add(name)) {
        names.add(name);
      }
    }
    result.add(
      PhysicalAntennaChannel(
        broadcastingType: bType,
        physicalValue: physVal,
        physicalLabel: formatPhysicalChannelLabel(bType, physVal),
        serviceNames: List.unmodifiable(names),
        primaryChannelNumber: first.channelNumber,
      ),
    );
  }
  result.sort((a, b) {
    if (a.broadcastingType != b.broadcastingType) {
      return a.broadcastingType.compareTo(b.broadcastingType);
    }
    final aDigits = a.physicalValue.replaceAll(RegExp(r'[^0-9]'), '');
    final bDigits = b.physicalValue.replaceAll(RegExp(r'[^0-9]'), '');
    final aNum = int.tryParse(aDigits);
    final bNum = int.tryParse(bDigits);
    if (aNum != null && bNum != null && aNum != bNum) {
      return aNum.compareTo(bNum);
    }
    return a.physicalValue.compareTo(b.physicalValue);
  });
  return result;
}

/// Real-time progress snapshot emitted during finite multi-sample probing.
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

/// Physical RF signal conversions & professional broadcast reception thresholds.

/// Converts nasne `/status/channelPhysicalInfoGet` `strength` (0.01 dBm units)
/// to dBm (e.g. `-7533` -> `-75.33` dBm).
double strengthToDbm(int strength) => strength / 100.0;

/// Converts nasne `strength` (0.01 dBm units) to estimated dBμV in a 75-ohm
/// TV/satellite coax system (`dBμV = dBm + 108.75`).
double strengthToDbuv(int strength) => strengthToDbm(strength) + 108.75;

/// Formats a Bit Error Rate into standard engineering exponential notation
/// (e.g. `0.00E+0`, `2.21E-2`).
String formatBerScientific(double ber) {
  if (!ber.isFinite) return '-';
  if (ber <= 0) return '0.00E+0';
  return ber.toStringAsExponential(2).toUpperCase();
}

/// Industry-standard BER quality band (`<= 2.0E-4` healthy, `< 1.0E-3` caution,
/// `>= 1.0E-3` poor/breakdown).
enum BerQuality { good, caution, poor }

BerQuality evaluateBerQuality(double ber) {
  if (ber <= 2.0e-4) return BerQuality.good;
  if (ber < 1.0e-3) return BerQuality.caution;
  return BerQuality.poor;
}

/// Estimated RF input power band in 75-ohm dBμV.
enum SignalPowerQuality { low, marginThin, optimal, high }

SignalPowerQuality evaluateSignalPowerQuality({
  required double dbuv,
  required int broadcastingType,
}) {
  final minUsable = broadcastingType == 2 ? 34.0 : 48.0;
  final recommendedMin = broadcastingType == 2 ? 47.0 : 50.0;
  const maxRecommended = 81.0;
  if (dbuv < minUsable) return SignalPowerQuality.low;
  if (dbuv < recommendedMin) return SignalPowerQuality.marginThin;
  if (dbuv > maxRecommended) return SignalPowerQuality.high;
  return SignalPowerQuality.optimal;
}

/// One timestamped physical antenna reading for live time-series graphing.
class AntennaSignalSample {
  const AntennaSignalSample({
    required this.at,
    required this.antennaLevel,
    required this.maxAntennaLevel,
    this.ber,
    this.strength,
  });

  final DateTime at;
  final int antennaLevel;
  final int maxAntennaLevel;
  final double? ber;
  final int? strength;

  double? get dbm => strength == null ? null : strengthToDbm(strength!);

  double? get dbuv => strength == null ? null : strengthToDbuv(strength!);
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
    this.minStrength,
    this.maxStrength,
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

  /// Optional raw signal strength reported by nasne (in 0.01 dBm units).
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

  /// Minimum raw strength observed across the session.
  final int? minStrength;

  /// Maximum (peak) raw strength observed across the session.
  final int? maxStrength;

  int get minLevel => minAntennaLevel ?? antennaLevel;

  int get maxLevel => maxMeasuredAntennaLevel ?? antennaLevel;

  double? get worstBer => maxBer ?? ber;

  int get levelSwing => maxLevel - minLevel;

  double? get dbm => strength == null ? null : strengthToDbm(strength!);

  double? get dbuv => strength == null ? null : strengthToDbuv(strength!);

  double? get peakDbm {
    final raw = maxStrength ?? strength;
    return raw == null ? null : strengthToDbm(raw);
  }

  double? get peakDbuv {
    final raw = maxStrength ?? strength;
    return raw == null ? null : strengthToDbuv(raw);
  }

  int get deltaFromPeakLevel => antennaLevel - maxLevel;

  double? get deltaFromPeakDbuv {
    final cur = dbuv;
    final peak = peakDbuv;
    if (cur == null || peak == null) return null;
    return cur - peak;
  }

  BerQuality? get berQuality =>
      worstBer == null ? null : evaluateBerQuality(worstBer!);

  BerQuality? get currentBerQuality =>
      ber == null ? null : evaluateBerQuality(ber!);

  SignalPowerQuality? get powerQuality {
    final v = dbuv;
    if (v == null) return null;
    return evaluateSignalPowerQuality(
      dbuv: v,
      broadcastingType: broadcastingType,
    );
  }

  /// Healthy reception target floor (`45` for terrestrial, `35` for BS/CS).
  int get recommendedLevel => broadcastingType == 2 ? 45 : 35;

  /// Poor reception warning floor (`38` for terrestrial, `25` for BS/CS).
  int get poorThresholdLevel => broadcastingType == 2 ? 38 : 25;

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

/// Builds a two-axis (RF power dBμV × signal quality/BER) diagnostic note for Pro mode.
String buildProReceptionDiagnosticNote(AntennaMeasurement m) {
  final power = m.powerQuality;
  final bq = m.currentBerQuality ?? m.berQuality;
  final dbuvText = m.dbuv == null ? null : '${m.dbuv!.toStringAsFixed(1)} dBμV';
  final berText = m.ber == null ? null : formatBerScientific(m.ber!);
  final rangeHint = m.broadcastingType == 2
      ? '地デジ目安 47〜81 dBμV・BER 2.00E-4 以下'
      : 'BS/CS目安 50〜81 dBμV・BER 2.00E-4 以下';

  if (power != null) {
    switch (power) {
      case SignalPowerQuality.low:
        return '電力低下（参考 $dbuvText）：信号の絶対量自体が不足しています。同軸ケーブルの減衰・分配器/分波器のロス・アンテナ向き・ブースター電源を確認してください（$rangeHint）。';
      case SignalPowerQuality.high:
        return '過入力の恐れ（参考 $dbuvText）：電波が強すぎてチューナーが飽和している可能性があります。ブースターの利得調整やアッテネーターの挿入を検討してください（$rangeHint）。';
      case SignalPowerQuality.marginThin:
      case SignalPowerQuality.optimal:
        if (m.isPoorSignal || (bq != null && bq != BerQuality.good)) {
          return '電力は適正範囲（参考 $dbuvText）ですが信号品質が低下しています${berText != null ? '（BER $berText）' : ''}。アンテナ角度の追い込み不足・反射波（マルチパス）・周辺ノイズ・過増幅による歪みを確認してください。';
        }
        return '電力（参考 $dbuvText）・信号品質ともに適正範囲で良好です（$rangeHint）。';
    }
  }

  if (m.isPoorSignal) {
    return '信号品質が低下しています${berText != null ? '（BER $berText）' : ''}。アンテナの向き・接続状態・天候の影響を確認してください。';
  }
  return '受信品質は安定しています${berText != null ? '（BER $berText）' : ''}。';
}

/// User-facing diagnosis result for a live playback failure or reception test.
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
///
/// When [isReceptionCheckOnly] is `true` (used on the Settings reception test
/// screen), healthy readings report a positive reception message instead of
/// "video failed to arrive".
LiveFailureDiagnosis buildAntennaMeasurementDiagnosis(
  AntennaMeasurement measurement, {
  bool isReceptionCheckOnly = false,
}) {
  final normalHint = measurement.broadcastingType == 2
      ? '目安: レベル 45 以上・BER 0.01% 未満'
      : '目安: レベル 35 以上・BER 0.01% 未満';
  if (measurement.isUnstableFluctuation) {
    return LiveFailureDiagnosis(
      cause: LiveFailureCause.antennaSignalPoor,
      headline: isReceptionCheckOnly
          ? 'アンテナの受信状態が激しく変動しています'
          : 'アンテナの受信状態が激しく変動しているため視聴できません',
      guidance:
          '強風や天候、アンテナ・ブースター・配線の影響で受信レベルが大きく上下しています（$normalHint）。他チャンネル（BS 等）で映るかもお試しください。',
      measurement: measurement,
    );
  }
  if (measurement.isPoorSignal) {
    return LiveFailureDiagnosis(
      cause: LiveFailureCause.antennaSignalPoor,
      headline: isReceptionCheckOnly
          ? 'アンテナの受信状態が不安定です'
          : 'アンテナの受信状態が不安定なため視聴できません',
      guidance:
          '天候（強風・雨雪）やアンテナ線・ブースターの影響で放送波が乱れている可能性があります（$normalHint）。他チャンネル（BS 等）で映るかもお試しください。',
      measurement: measurement,
    );
  }
  if (isReceptionCheckOnly) {
    return LiveFailureDiagnosis(
      cause: LiveFailureCause.antennaSignalHealthyNoVideo,
      headline: 'アンテナの受信状態は良好です',
      guidance: '現在のチャンネルは安定して受信できています（$normalHint）。',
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

/// Lifecycle phase of [AntennaSignalMonitor].
enum AntennaMonitorPhase {
  idle,
  checking,
  monitoring,
  stopped,
  blocked,
}

/// Immutable UI snapshot published by [AntennaSignalMonitor].
class AntennaMonitorState {
  const AntennaMonitorState({
    this.phase = AntennaMonitorPhase.idle,
    this.broadcastingType,
    this.physicalChannelLabel,
    this.maxAntennaLevel = 80,
    this.samples = const [],
    this.sessionMinLevel,
    this.sessionMaxLevel,
    this.sessionWorstBer,
    this.totalSampleCount = 0,
    this.diagnosis,
    this.stopReason,
    this.startedAt,
    this.autoStopDuration = const Duration(minutes: 5),
    this.bsPowerSupplyEnabled,
    this.nextScheduleWarning,
    this.sessionMaxStrength,
  });

  final AntennaMonitorPhase phase;
  final int? broadcastingType;
  final String? physicalChannelLabel;
  final int maxAntennaLevel;
  final List<AntennaSignalSample> samples;
  final int? sessionMinLevel;
  final int? sessionMaxLevel;
  final double? sessionWorstBer;
  final int totalSampleCount;
  final LiveFailureDiagnosis? diagnosis;
  final String? stopReason;
  final DateTime? startedAt;
  final Duration autoStopDuration;
  final bool? bsPowerSupplyEnabled;
  final String? nextScheduleWarning;
  final int? sessionMaxStrength;

  bool get isActive =>
      phase == AntennaMonitorPhase.checking ||
      phase == AntennaMonitorPhase.monitoring;

  AntennaSignalSample? get currentSample =>
      samples.isEmpty ? null : samples.last;

  AntennaMeasurement? get latestMeasurement {
    final latest = currentSample;
    final bType = broadcastingType;
    final label = physicalChannelLabel;
    if (latest == null || bType == null || label == null) {
      return diagnosis?.measurement;
    }
    return AntennaMeasurement(
      broadcastingType: bType,
      physicalChannelLabel: label,
      antennaLevel: latest.antennaLevel,
      maxAntennaLevel: maxAntennaLevel,
      ber: latest.ber,
      strength: latest.strength,
      minAntennaLevel: sessionMinLevel ?? latest.antennaLevel,
      maxMeasuredAntennaLevel: sessionMaxLevel ?? latest.antennaLevel,
      maxBer: sessionWorstBer ?? latest.ber,
      sampleCount: totalSampleCount > 0 ? totalSampleCount : samples.length,
      levelSamples: [for (final s in samples) s.antennaLevel],
      maxStrength: sessionMaxStrength ?? latest.strength,
    );
  }
}

/// Continuous real-time antenna signal monitor with serialized, guaranteed
/// `/status/channelPhysicalInfoGetStop` cleanup on stop, channel switch,
/// background lifecycle transitions, idle timeout, and errors.
class AntennaSignalMonitor {
  AntennaSignalMonitor({
    required this.plain,
    required this.authed,
    this.isReceptionCheckOnly = false,
    this.onStateChanged,
    this.delay = _defaultDelay,
    this.now = DateTime.now,
    this.tunerReleaseDelay = const Duration(milliseconds: 300),
    this.settleDelay = const Duration(milliseconds: 900),
    this.pollInterval = const Duration(milliseconds: 1000),
    this.maxHistorySamples = 60,
    Duration autoStopDuration = const Duration(minutes: 5),
    this.loadNextScheduleStart,
    // ignore: prefer_initializing_formals
  }) : _autoStopDuration = autoStopDuration;

  final WebApiTransport plain;
  final WebApiTransport authed;
  final bool isReceptionCheckOnly;
  final void Function(AntennaMonitorState state)? onStateChanged;
  final Future<void> Function(Duration) delay;
  final DateTime Function() now;
  final Duration tunerReleaseDelay;
  final Duration settleDelay;
  final Duration pollInterval;
  final int maxHistorySamples;
  Duration _autoStopDuration;
  Duration get autoStopDuration => _autoStopDuration;
  final Future<DateTime?> Function()? loadNextScheduleStart;

  static Future<void> _defaultDelay(Duration d) => Future<void>.delayed(d);

  AntennaMonitorState _state = const AntennaMonitorState();
  AntennaMonitorState get state => _state;

  int _generation = 0;
  bool _disposed = false;
  bool _physicalStarted = false;
  Map<String, String>? _activePhysicalParams;
  Future<void>? _activeRunFuture;
  Future<void>? _stopInFlight;
  bool _resetStatsRequested = false;
  bool? _bsPowerSupplyEnabled;
  String? _nextScheduleWarning;
  bool _stage1HasNextSchedule = false;

  void _emit(AntennaMonitorState next) {
    _state = next;
    if (!_disposed) {
      onStateChanged?.call(next);
    }
  }

  /// Dynamically updates the auto-stop duration (`Duration.zero` = continuous).
  void updateAutoStopDuration(Duration duration) {
    _autoStopDuration = duration;
    if (_disposed) return;
    _emit(
      AntennaMonitorState(
        phase: _state.phase,
        broadcastingType: _state.broadcastingType,
        physicalChannelLabel: _state.physicalChannelLabel,
        maxAntennaLevel: _state.maxAntennaLevel,
        samples: _state.samples,
        sessionMinLevel: _state.sessionMinLevel,
        sessionMaxLevel: _state.sessionMaxLevel,
        sessionWorstBer: _state.sessionWorstBer,
        totalSampleCount: _state.totalSampleCount,
        diagnosis: _state.diagnosis,
        stopReason: _state.stopReason,
        startedAt: _state.startedAt,
        autoStopDuration: _autoStopDuration,
        bsPowerSupplyEnabled: _state.bsPowerSupplyEnabled,
        nextScheduleWarning: _state.nextScheduleWarning,
        sessionMaxStrength: _state.sessionMaxStrength,
      ),
    );
  }

  /// Extends the active auto-stop timer by [delta] when timed mode is active.
  void extendAutoStop(Duration delta) {
    if (_autoStopDuration <= Duration.zero || delta <= Duration.zero) return;
    updateAutoStopDuration(_autoStopDuration + delta);
  }

  /// Clears collected session statistics/peaks without stopping the tuner loop.
  void resetStatistics() {
    _resetStatsRequested = true;
    if (_disposed) return;
    _emit(
      AntennaMonitorState(
        phase: _state.phase,
        broadcastingType: _state.broadcastingType,
        physicalChannelLabel: _state.physicalChannelLabel,
        maxAntennaLevel: _state.maxAntennaLevel,
        samples: const [],
        sessionMinLevel: null,
        sessionMaxLevel: null,
        sessionWorstBer: null,
        totalSampleCount: 0,
        diagnosis: null,
        stopReason: _state.stopReason,
        startedAt: _state.startedAt,
        autoStopDuration: _autoStopDuration,
        bsPowerSupplyEnabled: _state.bsPowerSupplyEnabled,
        nextScheduleWarning: _state.nextScheduleWarning,
        sessionMaxStrength: null,
      ),
    );
  }

  /// Resolves [channel] and starts continuous monitoring after Stage 1 safety
  /// checks (reachability, B-CAS, active recording, active streaming clients).
  Future<void> startForLiveChannel({
    required LiveChannel? channel,
    required bool tailscaleRelevant,
    required bool vpnActive,
    List<Channel>? knownChannels,
  }) async {
    await stop();
    if (_disposed) return;
    final gen = ++_generation;
    _emit(const AntennaMonitorState(phase: AntennaMonitorPhase.checking));

    final stage1Error = await _runStage1SafetyCheck(
      tailscaleRelevant: tailscaleRelevant,
      vpnActive: vpnActive,
    );
    if (_disposed || gen != _generation) return;
    if (stage1Error != null) {
      _emit(
        AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          diagnosis: stage1Error,
        ),
      );
      return;
    }

    if (channel == null || authed.tokenProvider == null) {
      _emit(
        const AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          diagnosis: LiveFailureDiagnosis(
            cause: LiveFailureCause.streamNoData,
            headline: 'nasne とは通信できていますが、放送データを受信できませんでした',
            guidance:
                'ご自宅のアンテナ受信状態（天候・アンテナ線・ブースター等）や、他チャンネル（BS 等）で映るかをご確認ください。',
          ),
        ),
      );
      return;
    }

    final bType = liveDiagnosticsBroadcastingType(channel.bandId);
    if (bType == null) {
      _emit(
        const AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          diagnosis: LiveFailureDiagnosis(
            cause: LiveFailureCause.streamNoData,
            headline: 'nasne とは通信できていますが、放送データを受信できませんでした',
            guidance:
                'ご自宅のアンテナ受信状態（天候・アンテナ線・ブースター等）や、他チャンネル（BS 等）で映るかをご確認ください。',
          ),
        ),
      );
      return;
    }

    final physicalValue = await _resolvePhysicalChannelParam(
      plain: plain,
      bType: bType,
      channel: channel,
      knownChannels: knownChannels,
    );
    if (_disposed || gen != _generation) return;
    if (physicalValue == null || physicalValue.isEmpty) {
      _emit(
        const AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          diagnosis: LiveFailureDiagnosis(
            cause: LiveFailureCause.streamNoData,
            headline: 'nasne とは通信できていますが、放送データを受信できませんでした',
            guidance:
                'ご自宅のアンテナ受信状態（天候・アンテナ線・ブースター等）や、他チャンネル（BS 等）で映るかをご確認ください。',
          ),
        ),
      );
      return;
    }

    await _startPhysicalLoop(
      gen: gen,
      broadcastingType: bType,
      physicalValue: physicalValue,
      tailscaleRelevant: tailscaleRelevant,
      vpnActive: vpnActive,
    );
  }

  /// Starts continuous monitoring for an explicit physical target
  /// ([broadcastingType] = 2/3/4 and [physicalValue] = `freqChannelNo` or `tp`).
  Future<void> startForPhysicalTarget({
    required int broadcastingType,
    required String physicalValue,
    bool tailscaleRelevant = false,
    bool vpnActive = false,
  }) async {
    await stop();
    if (_disposed) return;
    final gen = ++_generation;
    final maxScale = broadcastingType == 2 ? 80 : 60;
    final label = formatPhysicalChannelLabel(broadcastingType, physicalValue);
    _emit(
      AntennaMonitorState(
        phase: AntennaMonitorPhase.checking,
        broadcastingType: broadcastingType,
        physicalChannelLabel: label,
        maxAntennaLevel: maxScale,
      ),
    );

    final stage1Error = await _runStage1SafetyCheck(
      tailscaleRelevant: tailscaleRelevant,
      vpnActive: vpnActive,
    );
    if (_disposed || gen != _generation) return;
    if (stage1Error != null) {
      _emit(
        AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          broadcastingType: broadcastingType,
          physicalChannelLabel: label,
          maxAntennaLevel: maxScale,
          diagnosis: stage1Error,
        ),
      );
      return;
    }

    if (authed.tokenProvider == null) {
      _emit(
        AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          broadcastingType: broadcastingType,
          physicalChannelLabel: label,
          maxAntennaLevel: maxScale,
          diagnosis: const LiveFailureDiagnosis(
            cause: LiveFailureCause.streamNoData,
            headline: '受信レベルの計測を開始できませんでした',
            guidance: 'この nasne の認証情報（MAC アドレス）が登録されていないため、アンテナ計測を実行できません。',
          ),
        ),
      );
      return;
    }

    await _startPhysicalLoop(
      gen: gen,
      broadcastingType: broadcastingType,
      physicalValue: physicalValue,
      tailscaleRelevant: tailscaleRelevant,
      vpnActive: vpnActive,
    );
  }

  /// Stops active physical monitoring and guarantees
  /// `/status/channelPhysicalInfoGetStop` is called before returning.
  Future<void> stop({String? reason}) async {
    _generation++;
    final pendingRun = _activeRunFuture;
    if (_stopInFlight != null) {
      await _stopInFlight;
      if (reason != null && !_disposed) {
        _emit(
          AntennaMonitorState(
            phase: AntennaMonitorPhase.stopped,
            broadcastingType: _state.broadcastingType,
            physicalChannelLabel: _state.physicalChannelLabel,
            maxAntennaLevel: _state.maxAntennaLevel,
            samples: _state.samples,
            sessionMinLevel: _state.sessionMinLevel,
            sessionMaxLevel: _state.sessionMaxLevel,
            sessionWorstBer: _state.sessionWorstBer,
            totalSampleCount: _state.totalSampleCount,
            diagnosis: _state.diagnosis,
            stopReason: reason,
            startedAt: _state.startedAt,
            autoStopDuration: _autoStopDuration,
            bsPowerSupplyEnabled: _state.bsPowerSupplyEnabled,
            nextScheduleWarning: _state.nextScheduleWarning,
            sessionMaxStrength: _state.sessionMaxStrength,
          ),
        );
      }
      return;
    }
    final stopFuture = () async {
      if (pendingRun != null) {
        try {
          await pendingRun.timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
      await _sendPhysicalStopIfStarted();
      if (!_disposed &&
          (_state.phase == AntennaMonitorPhase.monitoring ||
              _state.phase == AntennaMonitorPhase.checking ||
              reason != null)) {
        _emit(
          AntennaMonitorState(
            phase: AntennaMonitorPhase.stopped,
            broadcastingType: _state.broadcastingType,
            physicalChannelLabel: _state.physicalChannelLabel,
            maxAntennaLevel: _state.maxAntennaLevel,
            samples: _state.samples,
            sessionMinLevel: _state.sessionMinLevel,
            sessionMaxLevel: _state.sessionMaxLevel,
            sessionWorstBer: _state.sessionWorstBer,
            totalSampleCount: _state.totalSampleCount,
            diagnosis: _state.diagnosis,
            stopReason: reason ?? _state.stopReason,
            startedAt: _state.startedAt,
            autoStopDuration: _autoStopDuration,
            bsPowerSupplyEnabled: _state.bsPowerSupplyEnabled,
            nextScheduleWarning: _state.nextScheduleWarning,
            sessionMaxStrength: _state.sessionMaxStrength,
          ),
        );
      }
    }();
    _stopInFlight = stopFuture;
    try {
      await stopFuture;
    } finally {
      if (identical(_stopInFlight, stopFuture)) {
        _stopInFlight = null;
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
  }

  Future<bool> _cancellableDelay(Duration duration, int gen) async {
    if (duration <= Duration.zero) {
      return !_disposed && gen == _generation;
    }
    const step = Duration(milliseconds: 100);
    var remaining = duration;
    while (remaining > Duration.zero) {
      if (_disposed || gen != _generation) return false;
      final slice = remaining > step ? step : remaining;
      await delay(slice);
      remaining -= slice;
    }
    return !_disposed && gen == _generation;
  }

  Future<void> _sendPhysicalStopIfStarted() async {
    if (!_physicalStarted) return;
    final params = _activePhysicalParams;
    _physicalStarted = false;
    _activePhysicalParams = null;
    if (params == null) return;
    try {
      await authed
          .postJson(WebApiEndpoints.channelPhysicalInfoGetStop, form: params)
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<LiveFailureDiagnosis?> _runStage1SafetyCheck({
    required bool tailscaleRelevant,
    required bool vpnActive,
  }) async {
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

    _stage1HasNextSchedule = false;
    final timerInfo = boxStatus['tvTimerInfoStatus'];
    if (timerInfo is Map) {
      final timerMap = timerInfo.cast<String, dynamic>();
      final nowId = optString(timerMap, 'nowId');
      if (nowId != null && nowId.trim().isNotEmpty) {
        return const LiveFailureDiagnosis(
          cause: LiveFailureCause.tunerBusy,
          headline: 'nasne が録画中のため計測・視聴できません',
          guidance: '現在 nasne のチューナーが録画に使用されています。録画終了後にお試しください。',
        );
      }
      final nextId = optString(timerMap, 'nextId');
      _stage1HasNextSchedule = nextId != null && nextId.trim().isNotEmpty;
    }

    var activeClients = 0;
    try {
      final clients = await plain.getJson(
        WebApiEndpoints.dtcpipClientListGet,
        timeoutOverride: const Duration(seconds: 3),
        maxAttempts: 1,
      );
      activeClients = optInt(clients, 'number') ?? 0;
    } catch (_) {}
    if (activeClients > 0) {
      return const LiveFailureDiagnosis(
        cause: LiveFailureCause.tunerBusy,
        headline: '他の端末が nasne を視聴中です',
        guidance: '別の端末の視聴が終了してからもう一度お試しください。',
      );
    }
    return null;
  }

  Future<bool> _checkUpcomingScheduleStop() async {
    final loader = loadNextScheduleStart;
    if (loader == null) {
      _nextScheduleWarning = null;
      return false;
    }
    try {
      final nextStart = await loader().timeout(const Duration(seconds: 3));
      if (nextStart == null) {
        _nextScheduleWarning = null;
        return false;
      }
      final diff = nextStart.difference(now());
      if (diff <= const Duration(minutes: 1) &&
          diff >= const Duration(seconds: -30)) {
        _nextScheduleWarning = 'まもなく録画予約が開始されます';
        return true;
      }
      if (diff <= const Duration(minutes: 3) && diff > const Duration(minutes: 1)) {
        final mins = math.max(1, diff.inMinutes);
        _nextScheduleWarning = 'まもなく（約$mins分後）録画予約が開始されます';
      } else {
        _nextScheduleWarning = null;
      }
    } catch (_) {}
    return false;
  }

  Future<bool?> _probeBsPowerSupply(int broadcastingType) async {
    if (broadcastingType != 3 && broadcastingType != 4) return null;
    try {
      final res = await plain.getJson(
        WebApiEndpoints.bsPowerSupplyGet,
        timeoutOverride: const Duration(seconds: 2),
        maxAttempts: 1,
      );
      final enable = optInt(res, 'enable');
      if (enable == 1) return true;
      if (enable == 0) return false;
    } catch (_) {}
    return null;
  }

  Future<void> _startPhysicalLoop({
    required int gen,
    required int broadcastingType,
    required String physicalValue,
    required bool tailscaleRelevant,
    required bool vpnActive,
  }) async {
    final paramKey = broadcastingType == 2 ? 'freqChannelNo' : 'tp';
    final params = <String, String>{
      'broadcastingType': '$broadcastingType',
      paramKey: physicalValue,
    };
    final maxScale = broadcastingType == 2 ? 80 : 60;
    final label = formatPhysicalChannelLabel(broadcastingType, physicalValue);

    _bsPowerSupplyEnabled = null;
    _nextScheduleWarning = null;
    _resetStatsRequested = false;

    final bsPowerFuture = _probeBsPowerSupply(broadcastingType);
    final scheduleStopFuture = (_stage1HasNextSchedule || loadNextScheduleStart != null)
        ? _checkUpcomingScheduleStop()
        : Future<bool>.value(false);

    if (!await _cancellableDelay(tunerReleaseDelay, gen)) return;

    _bsPowerSupplyEnabled = await bsPowerFuture;
    final shouldAbortForSchedule = await scheduleStopFuture;
    if (_disposed || gen != _generation) return;
    if (shouldAbortForSchedule) {
      _emit(
        AntennaMonitorState(
          phase: AntennaMonitorPhase.blocked,
          broadcastingType: broadcastingType,
          physicalChannelLabel: label,
          maxAntennaLevel: maxScale,
          bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
          nextScheduleWarning: _nextScheduleWarning,
          autoStopDuration: _autoStopDuration,
          diagnosis: const LiveFailureDiagnosis(
            cause: LiveFailureCause.tunerBusy,
            headline: 'まもなく録画予約が開始されるため計測を控えました',
            guidance: '1分以内に録画予約が予定されています。録画に備えてチューナーを解放しました。',
          ),
        ),
      );
      return;
    }

    final loopFuture = () async {
      final startedAt = now();
      try {
        await authed.postJson(
          WebApiEndpoints.channelPhysicalInfoGetStart,
          form: params,
        );
        _physicalStarted = true;
        _activePhysicalParams = params;
      } catch (_) {
        if (!_disposed && gen == _generation) {
          _emit(
            AntennaMonitorState(
              phase: AntennaMonitorPhase.blocked,
              broadcastingType: broadcastingType,
              physicalChannelLabel: label,
              maxAntennaLevel: maxScale,
              bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
              nextScheduleWarning: _nextScheduleWarning,
              autoStopDuration: _autoStopDuration,
              diagnosis: LiveFailureDiagnosis(
                cause: LiveFailureCause.streamNoData,
                headline: isReceptionCheckOnly
                    ? 'アンテナレベルの計測を開始できませんでした'
                    : 'nasne とは通信できていますが、放送データを受信できませんでした',
                guidance: isReceptionCheckOnly
                    ? 'nasne が他の処理で使用中か、このモデルでは計測 API に非対応の可能性があります。'
                    : 'ご自宅のアンテナ受信状態（天候・アンテナ線・ブースター等）や、他チャンネル（BS 等）で映るかをご確認ください。',
              ),
            ),
          );
        }
        return;
      }

      if (_disposed || gen != _generation) {
        await _sendPhysicalStopIfStarted();
        return;
      }

      _emit(
        AntennaMonitorState(
          phase: AntennaMonitorPhase.monitoring,
          broadcastingType: broadcastingType,
          physicalChannelLabel: label,
          maxAntennaLevel: maxScale,
          startedAt: startedAt,
          autoStopDuration: _autoStopDuration,
          bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
          nextScheduleWarning: _nextScheduleWarning,
        ),
      );

      final samples = <AntennaSignalSample>[];
      int? minLevel;
      int? maxLevel;
      double? worstBer;
      int? minStrength;
      int? maxStrength;
      var totalCount = 0;
      var consecutiveFailures = 0;

      try {
        var firstSample = true;
        while (!_disposed && gen == _generation) {
          final waitDur = firstSample ? settleDelay : pollInterval;
          firstSample = false;
          if (!await _cancellableDelay(waitDur, gen)) break;

          if (_autoStopDuration > Duration.zero &&
              now().difference(startedAt) >= _autoStopDuration) {
            await _sendPhysicalStopIfStarted();
            if (!_disposed && gen == _generation) {
              _emit(
                AntennaMonitorState(
                  phase: AntennaMonitorPhase.stopped,
                  broadcastingType: broadcastingType,
                  physicalChannelLabel: label,
                  maxAntennaLevel: maxScale,
                  samples: List.unmodifiable(samples),
                  sessionMinLevel: minLevel,
                  sessionMaxLevel: maxLevel,
                  sessionWorstBer: worstBer,
                  totalSampleCount: totalCount,
                  diagnosis: _state.diagnosis,
                  stopReason: 'チューナー保護のため ${_autoStopDuration.inMinutes} 分で自動停止しました',
                  startedAt: startedAt,
                  autoStopDuration: _autoStopDuration,
                  bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
                  nextScheduleWarning: _nextScheduleWarning,
                  sessionMaxStrength: maxStrength,
                ),
              );
            }
            return;
          }

          if (totalCount > 0 && totalCount % 30 == 0) {
            final stopForSchedule = await _checkUpcomingScheduleStop();
            if (_disposed || gen != _generation) break;
            if (stopForSchedule) {
              await _sendPhysicalStopIfStarted();
              if (!_disposed && gen == _generation) {
                _emit(
                  AntennaMonitorState(
                    phase: AntennaMonitorPhase.stopped,
                    broadcastingType: broadcastingType,
                    physicalChannelLabel: label,
                    maxAntennaLevel: maxScale,
                    samples: List.unmodifiable(samples),
                    sessionMinLevel: minLevel,
                    sessionMaxLevel: maxLevel,
                    sessionWorstBer: worstBer,
                    totalSampleCount: totalCount,
                    diagnosis: _state.diagnosis,
                    stopReason: 'まもなく録画予約が開始されるため、チューナーを自動解放しました',
                    startedAt: startedAt,
                    autoStopDuration: _autoStopDuration,
                    bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
                    nextScheduleWarning: _nextScheduleWarning,
                    sessionMaxStrength: maxStrength,
                  ),
                );
              }
              return;
            }
          }

          try {
            final info = await plain.getJson(
              WebApiEndpoints.channelPhysicalInfoGet,
              params: params,
              timeoutOverride: const Duration(seconds: 4),
              maxAttempts: 1,
            );
            if (_disposed || gen != _generation) break;
            final level = optInt(info, 'antennaLevel');
            if (level == null) {
              consecutiveFailures++;
            } else {
              consecutiveFailures = 0;
              if (_resetStatsRequested) {
                samples.clear();
                minLevel = null;
                maxLevel = null;
                worstBer = null;
                minStrength = null;
                maxStrength = null;
                totalCount = 0;
                _resetStatsRequested = false;
              }
              final berRaw = info['BER'];
              final ber = berRaw is num
                  ? berRaw.toDouble()
                  : (berRaw is String ? double.tryParse(berRaw) : null);
              final strength = optInt(info, 'strength');
              final sample = AntennaSignalSample(
                at: now(),
                antennaLevel: level,
                maxAntennaLevel: maxScale,
                ber: ber,
                strength: strength,
              );
              samples.add(sample);
              if (samples.length > maxHistorySamples) {
                samples.removeAt(0);
              }
              totalCount++;
              minLevel = minLevel == null || level < minLevel ? level : minLevel;
              maxLevel = maxLevel == null || level > maxLevel ? level : maxLevel;
              if (ber != null && (worstBer == null || ber > worstBer)) {
                worstBer = ber;
              }
              if (strength != null) {
                minStrength = minStrength == null || strength < minStrength
                    ? strength
                    : minStrength;
                maxStrength = maxStrength == null || strength > maxStrength
                    ? strength
                    : maxStrength;
              }
              final measurement = AntennaMeasurement(
                broadcastingType: broadcastingType,
                physicalChannelLabel: label,
                antennaLevel: level,
                maxAntennaLevel: maxScale,
                ber: ber,
                strength: strength,
                minAntennaLevel: minLevel,
                maxMeasuredAntennaLevel: maxLevel,
                maxBer: worstBer,
                sampleCount: totalCount,
                levelSamples: [for (final s in samples) s.antennaLevel],
                minStrength: minStrength,
                maxStrength: maxStrength,
              );
              final diagnosis = buildAntennaMeasurementDiagnosis(
                measurement,
                isReceptionCheckOnly: isReceptionCheckOnly,
              );
              _emit(
                AntennaMonitorState(
                  phase: AntennaMonitorPhase.monitoring,
                  broadcastingType: broadcastingType,
                  physicalChannelLabel: label,
                  maxAntennaLevel: maxScale,
                  samples: List.unmodifiable(samples),
                  sessionMinLevel: minLevel,
                  sessionMaxLevel: maxLevel,
                  sessionWorstBer: worstBer,
                  totalSampleCount: totalCount,
                  diagnosis: diagnosis,
                  startedAt: startedAt,
                  autoStopDuration: _autoStopDuration,
                  bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
                  nextScheduleWarning: _nextScheduleWarning,
                  sessionMaxStrength: maxStrength,
                ),
              );
            }
          } catch (_) {
            consecutiveFailures++;
          }

          if (consecutiveFailures >= 3 && !_disposed && gen == _generation) {
            await _sendPhysicalStopIfStarted();
            final interruptCause = await _runStage1SafetyCheck(
              tailscaleRelevant: tailscaleRelevant,
              vpnActive: vpnActive,
            );
            if (!_disposed && gen == _generation) {
              final reason = interruptCause != null
                  ? interruptCause.headline
                  : '受信レベルの取得が途切れたため計測を停止しました';
              _emit(
                AntennaMonitorState(
                  phase: samples.isEmpty
                      ? AntennaMonitorPhase.blocked
                      : AntennaMonitorPhase.stopped,
                  broadcastingType: broadcastingType,
                  physicalChannelLabel: label,
                  maxAntennaLevel: maxScale,
                  samples: List.unmodifiable(samples),
                  sessionMinLevel: minLevel,
                  sessionMaxLevel: maxLevel,
                  sessionWorstBer: worstBer,
                  totalSampleCount: totalCount,
                  diagnosis: interruptCause ?? _state.diagnosis,
                  stopReason: reason,
                  startedAt: startedAt,
                  autoStopDuration: _autoStopDuration,
                  bsPowerSupplyEnabled: _bsPowerSupplyEnabled,
                  nextScheduleWarning: _nextScheduleWarning,
                  sessionMaxStrength: maxStrength,
                ),
              );
            }
            return;
          }
        }
      } finally {
        await _sendPhysicalStopIfStarted();
      }
    }();
    _activeRunFuture = loopFuture;
    // Start loop asynchronously; callers observe updates via onStateChanged.
    unawaited(
      loopFuture.whenComplete(() {
        if (identical(_activeRunFuture, loopFuture)) {
          _activeRunFuture = null;
        }
      }),
    );
  }
}

Future<String?> _resolvePhysicalChannelParam({
  required WebApiTransport plain,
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

/// Runs finite two-stage live start failure diagnostics against a nasne.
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
          headline: 'nasne が録画中のため視聴できません',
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
      plain: plain,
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
    final label = formatPhysicalChannelLabel(bType, physicalValue);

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
}

/// One scanned physical channel entry returned by [AntennaBandScanner].
class AntennaBandScanItem {
  const AntennaBandScanItem({
    required this.channel,
    required this.maxLevel,
    this.level,
    this.ber,
    this.strength,
    this.error,
  });

  final PhysicalAntennaChannel channel;
  final int maxLevel;
  final int? level;
  final double? ber;
  final int? strength;
  final String? error;

  double? get dbm => strength == null ? null : strengthToDbm(strength!);

  double? get dbuv => strength == null ? null : strengthToDbuv(strength!);

  bool get isPoor {
    if (error != null || level == null) return true;
    if (ber != null && ber! >= 1e-3) return true;
    final poorFloor = channel.broadcastingType == 2 ? 38 : 25;
    return level! <= poorFloor;
  }

  bool get isCaution {
    if (isPoor || level == null) return false;
    final goodFloor = channel.broadcastingType == 2 ? 45 : 35;
    if (level! < goodFloor) return true;
    if (ber != null && evaluateBerQuality(ber!) == BerQuality.caution) {
      return true;
    }
    return false;
  }
}

/// Tilt (low-frequency vs high-frequency attenuation) summary across a scanned band.
class AntennaTiltSummary {
  const AntennaTiltSummary({
    required this.lowestChannelLabel,
    required this.highestChannelLabel,
    required this.healthyCount,
    required this.cautionOrPoorCount,
    required this.totalCount,
    this.tiltDbuv,
    this.tiltLevelDiff,
    required this.diagnosticNote,
  });

  final String lowestChannelLabel;
  final String highestChannelLabel;
  final int healthyCount;
  final int cautionOrPoorCount;
  final int totalCount;

  /// Highest-frequency channel dBμV minus lowest-frequency channel dBμV.
  final double? tiltDbuv;

  /// Highest-frequency channel level minus lowest-frequency channel level.
  final int? tiltLevelDiff;
  final String diagnosticNote;
}

/// Live progress snapshot emitted by [AntennaBandScanner].
class AntennaBandScanProgress {
  const AntennaBandScanProgress({
    required this.completedCount,
    required this.totalCount,
    required this.currentChannel,
    required this.items,
  });

  final int completedCount;
  final int totalCount;
  final PhysicalAntennaChannel currentChannel;
  final List<AntennaBandScanItem> items;
}

/// Final result of [AntennaBandScanner.scan].
class AntennaBandScanResult {
  const AntennaBandScanResult({
    required this.items,
    this.tiltSummary,
    this.blockedDiagnosis,
    this.cancelled = false,
  });

  final List<AntennaBandScanItem> items;
  final AntennaTiltSummary? tiltSummary;
  final LiveFailureDiagnosis? blockedDiagnosis;
  final bool cancelled;
}

/// Sequential full-band physical channel scanner for tilt & multi-channel checks.
class AntennaBandScanner {
  AntennaBandScanner({
    required this.plain,
    required this.authed,
    this.delay = _defaultDelay,
    this.settleDelay = const Duration(milliseconds: 900),
    this.interChannelDelay = const Duration(milliseconds: 200),
  });

  final WebApiTransport plain;
  final WebApiTransport authed;
  final Future<void> Function(Duration) delay;
  final Duration settleDelay;
  final Duration interChannelDelay;

  bool _cancelled = false;

  static Future<void> _defaultDelay(Duration d) => Future<void>.delayed(d);

  void cancel() {
    _cancelled = true;
  }

  Future<bool> _wait(Duration d) async {
    if (d <= Duration.zero) return !_cancelled;
    const step = Duration(milliseconds: 100);
    var rem = d;
    while (rem > Duration.zero) {
      if (_cancelled) return false;
      final slice = rem > step ? step : rem;
      await delay(slice);
      rem -= slice;
    }
    return !_cancelled;
  }

  Future<LiveFailureDiagnosis?> _checkStage1({
    required bool tailscaleRelevant,
    required bool vpnActive,
  }) async {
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
          headline: 'nasne が録画中のため一括スキャンできません',
          guidance: '現在録画にチューナーが使用されています。録画終了後にお試しください。',
        );
      }
    }
    var activeClients = 0;
    try {
      final clients = await plain.getJson(
        WebApiEndpoints.dtcpipClientListGet,
        timeoutOverride: const Duration(seconds: 3),
        maxAttempts: 1,
      );
      activeClients = optInt(clients, 'number') ?? 0;
    } catch (_) {}
    if (activeClients > 0) {
      return const LiveFailureDiagnosis(
        cause: LiveFailureCause.tunerBusy,
        headline: '他の端末が nasne を視聴中のため一括スキャンできません',
        guidance: '別の端末の視聴が終了してからもう一度お試しください。',
      );
    }
    return null;
  }

  Future<AntennaBandScanResult> scan({
    required List<PhysicalAntennaChannel> channels,
    required int broadcastingType,
    bool tailscaleRelevant = false,
    bool vpnActive = false,
    void Function(AntennaBandScanProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final blocked = await _checkStage1(
      tailscaleRelevant: tailscaleRelevant,
      vpnActive: vpnActive,
    );
    if (blocked != null) {
      return AntennaBandScanResult(items: const [], blockedDiagnosis: blocked);
    }
    if (authed.tokenProvider == null) {
      return const AntennaBandScanResult(
        items: [],
        blockedDiagnosis: LiveFailureDiagnosis(
          cause: LiveFailureCause.streamNoData,
          headline: '一括スキャンを開始できませんでした',
          guidance: 'この nasne の認証情報（MAC アドレス）が未登録です。',
        ),
      );
    }

    final maxScale = broadcastingType == 2 ? 80 : 60;
    final paramKey = broadcastingType == 2 ? 'freqChannelNo' : 'tp';
    final items = <AntennaBandScanItem>[];

    for (var i = 0; i < channels.length; i++) {
      if (_cancelled) {
        return AntennaBandScanResult(
          items: List.unmodifiable(items),
          tiltSummary: _buildTiltSummary(items),
          cancelled: true,
        );
      }
      final ch = channels[i];
      final params = <String, String>{
        'broadcastingType': '$broadcastingType',
        paramKey: ch.physicalValue,
      };
      var started = false;
      try {
        await authed.postJson(
          WebApiEndpoints.channelPhysicalInfoGetStart,
          form: params,
        );
        started = true;
        if (!await _wait(settleDelay)) {
          return AntennaBandScanResult(
            items: List.unmodifiable(items),
            tiltSummary: _buildTiltSummary(items),
            cancelled: true,
          );
        }
        final info = await plain.getJson(
          WebApiEndpoints.channelPhysicalInfoGet,
          params: params,
          timeoutOverride: const Duration(seconds: 4),
          maxAttempts: 1,
        );
        final level = optInt(info, 'antennaLevel');
        final berRaw = info['BER'];
        final ber = berRaw is num
            ? berRaw.toDouble()
            : (berRaw is String ? double.tryParse(berRaw) : null);
        final strength = optInt(info, 'strength');
        items.add(
          AntennaBandScanItem(
            channel: ch,
            maxLevel: maxScale,
            level: level,
            ber: ber,
            strength: strength,
            error: level == null ? '取得失敗' : null,
          ),
        );
      } catch (_) {
        items.add(
          AntennaBandScanItem(
            channel: ch,
            maxLevel: maxScale,
            error: '計測エラー',
          ),
        );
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
      onProgress?.call(
        AntennaBandScanProgress(
          completedCount: i + 1,
          totalCount: channels.length,
          currentChannel: ch,
          items: List.unmodifiable(items),
        ),
      );
      if (i + 1 < channels.length && !_cancelled) {
        if (!await _wait(interChannelDelay)) {
          return AntennaBandScanResult(
            items: List.unmodifiable(items),
            tiltSummary: _buildTiltSummary(items),
            cancelled: true,
          );
        }
      }
    }

    return AntennaBandScanResult(
      items: List.unmodifiable(items),
      tiltSummary: _buildTiltSummary(items),
    );
  }

  static AntennaTiltSummary? _buildTiltSummary(
    List<AntennaBandScanItem> items,
  ) {
    final valid = [for (final it in items) if (it.level != null) it];
    if (valid.isEmpty) return null;
    final healthyCount = valid.where((e) => !e.isPoor && !e.isCaution).length;
    final cautionOrPoorCount = items.length - healthyCount;
    final lowest = valid.first;
    final highest = valid.last;
    final withDbuv = [for (final it in valid) if (it.dbuv != null) it];
    double? tiltDbuv;
    if (withDbuv.length >= 2) {
      tiltDbuv = withDbuv.last.dbuv! - withDbuv.first.dbuv!;
    }
    final tiltLevelDiff = valid.length >= 2
        ? highest.level! - lowest.level!
        : null;

    String note;
    if (tiltDbuv != null) {
      final absTilt = tiltDbuv.abs();
      final sign = tiltDbuv >= 0 ? '+' : '';
      if (absTilt >= 8.0) {
        note = tiltDbuv < 0
            ? '高域減衰チルトあり（高ch側が $sign${tiltDbuv.toStringAsFixed(1)} dB）。長い同軸ケーブルや分配器の高周波減衰・チルト調整を確認してください。'
            : '逆チルト傾向あり（高ch側が $sign${tiltDbuv.toStringAsFixed(1)} dB）。ブースターのチルト特性や周辺障害の影響を確認してください。';
      } else {
        note =
            '周波数帯全体のバランスは良好です（高ch−低ch差 $sign${tiltDbuv.toStringAsFixed(1)} dB）。';
      }
    } else if (tiltLevelDiff != null) {
      final sign = tiltLevelDiff >= 0 ? '+' : '';
      note = '高ch−低ch レベル差 $sign$tiltLevelDiff（良好 $healthyCount/${items.length} ch）';
    } else {
      note = '良好 $healthyCount/${items.length} ch';
    }

    return AntennaTiltSummary(
      lowestChannelLabel: lowest.channel.physicalLabel,
      highestChannelLabel: highest.channel.physicalLabel,
      healthyCount: healthyCount,
      cautionOrPoorCount: cautionOrPoorCount,
      totalCount: items.length,
      tiltDbuv: tiltDbuv,
      tiltLevelDiff: tiltLevelDiff,
      diagnosticNote: note,
    );
  }
}
