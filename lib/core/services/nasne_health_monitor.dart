/// Cross-platform nasne periodic health monitor (reachability + spot signal check).
///
/// Network monitoring intentionally checks reachability (online / offline /
/// recovery) without latency thresholds. Optional spot antenna monitoring
/// checks reception only when the tuner is idle (no B-CAS error, no active
/// recording, no active DTCP-IP viewer, and no scheduled recording within 3 min),
/// and guarantees `/status/channelPhysicalInfoGetStop` in `finally`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../endpoints.dart';
import '../json_util.dart';
import '../models/device.dart';
import '../token.dart';
import '../transport/webapi_transport.dart';
import 'live_diagnostics.dart';

const String nasneMonitorConfigFileName = 'nasne_monitor_config.json';
const String nasneMonitorStateFileName = 'nasne_monitor_state.json';

const List<int> nasneMonitorIntervalOptions = [5, 10, 15, 30, 60];

enum NasneMonitorNetworkCondition {
  wifiOrVpnOnly,
  always;

  static NasneMonitorNetworkCondition fromStorage(String? raw) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return NasneMonitorNetworkCondition.wifiOrVpnOnly;
  }
}

enum NasneNetworkHealth {
  unknown,
  online,
  offline;

  static NasneNetworkHealth fromStorage(String? raw) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return NasneNetworkHealth.unknown;
  }
}

enum NasneSignalHealth {
  unknown,
  good,
  poor,
  skipped;

  static NasneSignalHealth fromStorage(String? raw) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return NasneSignalHealth.unknown;
  }
}

class NasneMonitorTarget {
  const NasneMonitorTarget({
    required this.host,
    required this.friendlyName,
    required this.macAddr,
    this.enabled = true,
  });

  final String host;
  final String friendlyName;
  final String macAddr;
  final bool enabled;

  TokenProvider? get tokenProvider {
    if (macAddr.replaceAll(':', '').length < 12) return null;
    try {
      return TokenProvider(TokenProvider.derivePin(macAddr));
    } catch (_) {
      return null;
    }
  }

  factory NasneMonitorTarget.fromRegistration(
    RegisteredNasne reg, {
    bool enabled = true,
  }) => NasneMonitorTarget(
    host: reg.host,
    friendlyName: reg.friendlyName,
    macAddr: reg.macAddr,
    enabled: enabled,
  );

  Map<String, dynamic> toJson() => {
    'host': host,
    'friendlyName': friendlyName,
    'macAddr': macAddr,
    'enabled': enabled,
  };

  factory NasneMonitorTarget.fromJson(Map<String, dynamic> json) =>
      NasneMonitorTarget(
        host: optString(json, 'host') ?? '',
        friendlyName: optString(json, 'friendlyName') ?? '',
        macAddr: optString(json, 'macAddr') ?? '',
        enabled: json['enabled'] != false,
      );

  NasneMonitorTarget copyWith({
    String? host,
    String? friendlyName,
    String? macAddr,
    bool? enabled,
  }) => NasneMonitorTarget(
    host: host ?? this.host,
    friendlyName: friendlyName ?? this.friendlyName,
    macAddr: macAddr ?? this.macAddr,
    enabled: enabled ?? this.enabled,
  );
}

class NasneMonitorConfig {
  const NasneMonitorConfig({
    this.enabled = false,
    this.intervalMinutes = 15,
    this.networkCondition = NasneMonitorNetworkCondition.wifiOrVpnOnly,
    this.monitorNetwork = true,
    this.failureThreshold = 2,
    this.notifyOnRecovery = true,
    this.monitorSignal = false,
    this.signalBroadcastingType = 2,
    this.signalPhysicalValue = '',
    this.signalPhysicalLabel = '',
    this.signalMinLevel = 38,
    this.showOngoingStatusNotification = true,
    this.targets = const [],
  });

  final bool enabled;
  final int intervalMinutes;
  final NasneMonitorNetworkCondition networkCondition;
  final bool monitorNetwork;
  final int failureThreshold;
  final bool notifyOnRecovery;
  final bool monitorSignal;
  final int signalBroadcastingType;
  final String signalPhysicalValue;
  final String signalPhysicalLabel;
  final int signalMinLevel;
  final bool showOngoingStatusNotification;
  final List<NasneMonitorTarget> targets;

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'intervalMinutes': intervalMinutes,
    'networkCondition': networkCondition.name,
    'monitorNetwork': monitorNetwork,
    'failureThreshold': failureThreshold,
    'notifyOnRecovery': notifyOnRecovery,
    'monitorSignal': monitorSignal,
    'signalBroadcastingType': signalBroadcastingType,
    'signalPhysicalValue': signalPhysicalValue,
    'signalPhysicalLabel': signalPhysicalLabel,
    'signalMinLevel': signalMinLevel,
    'showOngoingStatusNotification': showOngoingStatusNotification,
    'targets': [for (final t in targets) t.toJson()],
  };

  factory NasneMonitorConfig.fromJson(Map<String, dynamic> json) {
    final rawInterval = optInt(json, 'intervalMinutes') ?? 15;
    final interval = nasneMonitorIntervalOptions.contains(rawInterval)
        ? rawInterval
        : 15;
    final rawThreshold = optInt(json, 'failureThreshold') ?? 2;
    final threshold = rawThreshold < 1 ? 1 : (rawThreshold > 5 ? 5 : rawThreshold);
    final rawBType = optInt(json, 'signalBroadcastingType') ?? 2;
    final bType = (rawBType == 2 || rawBType == 3 || rawBType == 4)
        ? rawBType
        : 2;
    final rawMinLevel =
        optInt(json, 'signalMinLevel') ?? (bType == 2 ? 38 : 25);
    return NasneMonitorConfig(
      enabled: json['enabled'] == true,
      intervalMinutes: interval,
      networkCondition: NasneMonitorNetworkCondition.fromStorage(
        optString(json, 'networkCondition'),
      ),
      monitorNetwork: json['monitorNetwork'] != false,
      failureThreshold: threshold,
      notifyOnRecovery: json['notifyOnRecovery'] != false,
      monitorSignal: json['monitorSignal'] == true,
      signalBroadcastingType: bType,
      signalPhysicalValue: optString(json, 'signalPhysicalValue') ?? '',
      signalPhysicalLabel: optString(json, 'signalPhysicalLabel') ?? '',
      signalMinLevel: rawMinLevel,
      showOngoingStatusNotification:
          json['showOngoingStatusNotification'] != false,
      targets: [
        for (final e in optList(json, 'targets'))
          if (e is Map) NasneMonitorTarget.fromJson(e.cast<String, dynamic>()),
      ],
    );
  }

  NasneMonitorConfig copyWith({
    bool? enabled,
    int? intervalMinutes,
    NasneMonitorNetworkCondition? networkCondition,
    bool? monitorNetwork,
    int? failureThreshold,
    bool? notifyOnRecovery,
    bool? monitorSignal,
    int? signalBroadcastingType,
    String? signalPhysicalValue,
    String? signalPhysicalLabel,
    int? signalMinLevel,
    bool? showOngoingStatusNotification,
    List<NasneMonitorTarget>? targets,
  }) => NasneMonitorConfig(
    enabled: enabled ?? this.enabled,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    networkCondition: networkCondition ?? this.networkCondition,
    monitorNetwork: monitorNetwork ?? this.monitorNetwork,
    failureThreshold: failureThreshold ?? this.failureThreshold,
    notifyOnRecovery: notifyOnRecovery ?? this.notifyOnRecovery,
    monitorSignal: monitorSignal ?? this.monitorSignal,
    signalBroadcastingType:
        signalBroadcastingType ?? this.signalBroadcastingType,
    signalPhysicalValue: signalPhysicalValue ?? this.signalPhysicalValue,
    signalPhysicalLabel: signalPhysicalLabel ?? this.signalPhysicalLabel,
    signalMinLevel: signalMinLevel ?? this.signalMinLevel,
    showOngoingStatusNotification:
        showOngoingStatusNotification ?? this.showOngoingStatusNotification,
    targets: targets ?? this.targets,
  );
}

class NasneHostMonitorStatus {
  const NasneHostMonitorStatus({
    required this.host,
    required this.friendlyName,
    this.networkStatus = NasneNetworkHealth.unknown,
    this.consecutiveFailures = 0,
    this.lastRttMs,
    this.signalStatus = NasneSignalHealth.unknown,
    this.lastAntennaLevel,
    this.lastDbuv,
    this.lastBer,
    this.lastSkipReason,
    this.lastCheckedAt,
  });

  final String host;
  final String friendlyName;
  final NasneNetworkHealth networkStatus;
  final int consecutiveFailures;
  final int? lastRttMs;
  final NasneSignalHealth signalStatus;
  final int? lastAntennaLevel;
  final double? lastDbuv;
  final double? lastBer;
  final String? lastSkipReason;
  final DateTime? lastCheckedAt;

  Map<String, dynamic> toJson() => {
    'host': host,
    'friendlyName': friendlyName,
    'networkStatus': networkStatus.name,
    'consecutiveFailures': consecutiveFailures,
    'lastRttMs': lastRttMs,
    'signalStatus': signalStatus.name,
    'lastAntennaLevel': lastAntennaLevel,
    'lastDbuv': lastDbuv,
    'lastBer': lastBer,
    'lastSkipReason': lastSkipReason,
    'lastCheckedAt': lastCheckedAt?.toIso8601String(),
  };

  factory NasneHostMonitorStatus.fromJson(Map<String, dynamic> json) {
    final berRaw = json['lastBer'];
    final dbuvRaw = json['lastDbuv'];
    final checkedRaw = optString(json, 'lastCheckedAt');
    return NasneHostMonitorStatus(
      host: optString(json, 'host') ?? '',
      friendlyName: optString(json, 'friendlyName') ?? '',
      networkStatus: NasneNetworkHealth.fromStorage(
        optString(json, 'networkStatus'),
      ),
      consecutiveFailures: optInt(json, 'consecutiveFailures') ?? 0,
      lastRttMs: optInt(json, 'lastRttMs'),
      signalStatus: NasneSignalHealth.fromStorage(
        optString(json, 'signalStatus'),
      ),
      lastAntennaLevel: optInt(json, 'lastAntennaLevel'),
      lastDbuv: dbuvRaw is num ? dbuvRaw.toDouble() : null,
      lastBer: berRaw is num ? berRaw.toDouble() : null,
      lastSkipReason: optString(json, 'lastSkipReason'),
      lastCheckedAt: checkedRaw == null ? null : DateTime.tryParse(checkedRaw),
    );
  }
}

class NasneMonitorEvent {
  const NasneMonitorEvent({
    required this.at,
    required this.host,
    required this.friendlyName,
    required this.kind,
    required this.title,
    required this.body,
  });

  final DateTime at;
  final String host;
  final String friendlyName;
  final String kind; // offline | online | signal_poor | signal_good | info
  final String title;
  final String body;

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'host': host,
    'friendlyName': friendlyName,
    'kind': kind,
    'title': title,
    'body': body,
  };

  factory NasneMonitorEvent.fromJson(Map<String, dynamic> json) {
    final atRaw = optString(json, 'at');
    return NasneMonitorEvent(
      at: (atRaw != null ? DateTime.tryParse(atRaw) : null) ?? DateTime.now(),
      host: optString(json, 'host') ?? '',
      friendlyName: optString(json, 'friendlyName') ?? '',
      kind: optString(json, 'kind') ?? 'info',
      title: optString(json, 'title') ?? '',
      body: optString(json, 'body') ?? '',
    );
  }
}

class NasneMonitorState {
  const NasneMonitorState({
    this.hosts = const [],
    this.events = const [],
    this.lastRunAt,
    this.lastSkippedReason,
  });

  final List<NasneHostMonitorStatus> hosts;
  final List<NasneMonitorEvent> events;
  final DateTime? lastRunAt;
  final String? lastSkippedReason;

  NasneHostMonitorStatus? hostStatus(String host) {
    for (final h in hosts) {
      if (h.host == host) return h;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'hosts': [for (final h in hosts) h.toJson()],
    'events': [for (final e in events) e.toJson()],
    'lastRunAt': lastRunAt?.toIso8601String(),
    'lastSkippedReason': lastSkippedReason,
  };

  factory NasneMonitorState.fromJson(Map<String, dynamic> json) {
    final runRaw = optString(json, 'lastRunAt');
    return NasneMonitorState(
      hosts: [
        for (final e in optList(json, 'hosts'))
          if (e is Map)
            NasneHostMonitorStatus.fromJson(e.cast<String, dynamic>()),
      ],
      events: [
        for (final e in optList(json, 'events'))
          if (e is Map) NasneMonitorEvent.fromJson(e.cast<String, dynamic>()),
      ],
      lastRunAt: runRaw == null ? null : DateTime.tryParse(runRaw),
      lastSkippedReason: optString(json, 'lastSkippedReason'),
    );
  }
}

class NasneMonitorNotification {
  const NasneMonitorNotification({
    required this.host,
    required this.friendlyName,
    required this.kind,
    required this.title,
    required this.body,
  });

  final String host;
  final String friendlyName;
  final String kind;
  final String title;
  final String body;
}

class NasneMonitorCheckOutcome {
  const NasneMonitorCheckOutcome({
    required this.state,
    required this.notifications,
  });

  final NasneMonitorState state;
  final List<NasneMonitorNotification> notifications;
}

/// Atomic JSON persistence for monitor config and state shared with native code.
class NasneMonitorDiskStore {
  NasneMonitorDiskStore(this.directory);

  final Directory directory;

  File get configFile => File('${directory.path}/$nasneMonitorConfigFileName');
  File get stateFile => File('${directory.path}/$nasneMonitorStateFileName');

  Future<NasneMonitorConfig> readConfig() async {
    try {
      if (!await configFile.exists()) return const NasneMonitorConfig();
      final raw = await configFile.readAsString();
      if (raw.trim().isEmpty) return const NasneMonitorConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return NasneMonitorConfig.fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {}
    return const NasneMonitorConfig();
  }

  Future<void> writeConfig(NasneMonitorConfig config) async {
    await _writeJsonAtomically(configFile, config.toJson());
  }

  Future<NasneMonitorState> readState() async {
    try {
      if (!await stateFile.exists()) return const NasneMonitorState();
      final raw = await stateFile.readAsString();
      if (raw.trim().isEmpty) return const NasneMonitorState();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return NasneMonitorState.fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {}
    return const NasneMonitorState();
  }

  Future<void> writeState(NasneMonitorState state) async {
    await _writeJsonAtomically(stateFile, state.toJson());
  }

  static Future<void> _writeJsonAtomically(
    File target,
    Map<String, dynamic> payload,
  ) async {
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(jsonEncode(payload), flush: true);
    await tmp.rename(target.path);
  }
}

/// Pure, platform-agnostic health checker used in foreground across all OSes
/// and mirrored in Android native background runner.
class NasneHealthChecker {
  NasneHealthChecker({
    required this.transportFactory,
    this.loadNextScheduleStart,
    this.delay = _defaultDelay,
    this.now = DateTime.now,
    this.signalSettleDelay = const Duration(milliseconds: 900),
    this.maxEvents = 30,
  });

  final WebApiTransport Function(String host, {TokenProvider? tokenProvider})
  transportFactory;
  final Future<DateTime?> Function(String host)? loadNextScheduleStart;
  final Future<void> Function(Duration) delay;
  final DateTime Function() now;
  final Duration signalSettleDelay;
  final int maxEvents;

  static Future<void> _defaultDelay(Duration d) => Future<void>.delayed(d);

  Future<NasneMonitorCheckOutcome> checkAll({
    required NasneMonitorConfig config,
    required NasneMonitorState previousState,
    bool networkConditionMet = true,
    String? skipReasonIfConditionUnmet,
  }) async {
    final checkedAt = now();
    if (!networkConditionMet) {
      return NasneMonitorCheckOutcome(
        state: NasneMonitorState(
          hosts: previousState.hosts,
          events: previousState.events,
          lastRunAt: checkedAt,
          lastSkippedReason:
              skipReasonIfConditionUnmet ?? 'Wi-Fi / VPN 未接続のためスキップ',
        ),
        notifications: const [],
      );
    }

    final activeTargets = [
      for (final t in config.targets)
        if (t.enabled && t.host.trim().isNotEmpty) t,
    ];
    final nextHosts = <NasneHostMonitorStatus>[];
    final newEvents = <NasneMonitorEvent>[];
    final notifications = <NasneMonitorNotification>[];

    void addNotification(
      NasneMonitorTarget target,
      String kind,
      String title,
      String body,
    ) {
      final n = NasneMonitorNotification(
        host: target.host,
        friendlyName: target.friendlyName,
        kind: kind,
        title: title,
        body: body,
      );
      notifications.add(n);
      newEvents.add(
        NasneMonitorEvent(
          at: checkedAt,
          host: target.host,
          friendlyName: target.friendlyName,
          kind: kind,
          title: title,
          body: body,
        ),
      );
    }

    for (final target in activeTargets) {
      final prev =
          previousState.hostStatus(target.host) ??
          NasneHostMonitorStatus(
            host: target.host,
            friendlyName: target.friendlyName,
          );
      final plain = transportFactory(target.host);
      Map<String, dynamic>? boxStatus;
      int? rttMs;
      final sw = Stopwatch()..start();
      try {
        boxStatus = await plain.getJson(
          WebApiEndpoints.boxStatusListGet,
          timeoutOverride: const Duration(seconds: 4),
          maxAttempts: 1,
        );
        sw.stop();
        rttMs = sw.elapsedMilliseconds;
      } catch (_) {
        sw.stop();
        boxStatus = null;
      }

      if (boxStatus == null) {
        var nextNet = prev.networkStatus;
        final failures = prev.consecutiveFailures + 1;
        if (config.monitorNetwork) {
          if (failures >= config.failureThreshold &&
              prev.networkStatus != NasneNetworkHealth.offline) {
            nextNet = NasneNetworkHealth.offline;
            addNotification(
              target,
              'offline',
              '${target.friendlyName} と切断されました',
              '${target.host} への応答がありません（$failures回連続失敗）',
            );
          }
        }
        nextHosts.add(
          NasneHostMonitorStatus(
            host: target.host,
            friendlyName: target.friendlyName,
            networkStatus: nextNet,
            consecutiveFailures: failures,
            lastRttMs: prev.lastRttMs,
            signalStatus: prev.signalStatus,
            lastAntennaLevel: prev.lastAntennaLevel,
            lastDbuv: prev.lastDbuv,
            lastBer: prev.lastBer,
            lastSkipReason: config.monitorSignal ? '通信不可のためスキップ' : null,
            lastCheckedAt: checkedAt,
          ),
        );
        continue;
      }

      // Reachable!
      var nextNet = prev.networkStatus;
      if (config.monitorNetwork) {
        if (prev.networkStatus == NasneNetworkHealth.offline &&
            config.notifyOnRecovery) {
          addNotification(
            target,
            'online',
            '${target.friendlyName} の接続が復帰しました',
            '${target.host} との通信が回復しました（応答 ${rttMs}ms）',
          );
        }
        nextNet = NasneNetworkHealth.online;
      }

      var nextSignalStatus = prev.signalStatus;
      var nextLevel = prev.lastAntennaLevel;
      var nextDbuv = prev.lastDbuv;
      var nextBer = prev.lastBer;
      String? skipReason;

      if (config.monitorSignal &&
          config.signalPhysicalValue.trim().isNotEmpty &&
          target.tokenProvider != null) {
        final guardReason = await _checkSignalSpotGuard(
          target: target,
          plain: plain,
          boxStatus: boxStatus,
        );
        if (guardReason != null) {
          nextSignalStatus = NasneSignalHealth.skipped;
          skipReason = guardReason;
        } else {
          final authed = transportFactory(
            target.host,
            tokenProvider: target.tokenProvider,
          );
          final reading = await _runSpotSignalCheck(
            plain: plain,
            authed: authed,
            bType: config.signalBroadcastingType,
            physicalValue: config.signalPhysicalValue.trim(),
          );
          if (reading == null) {
            nextSignalStatus = NasneSignalHealth.skipped;
            skipReason = '受信レベル取得失敗';
          } else {
            nextLevel = reading.level;
            nextDbuv = reading.strength == null
                ? null
                : strengthToDbuv(reading.strength!);
            nextBer = reading.ber;
            skipReason = null;
            final isPoor =
                reading.level <= config.signalMinLevel ||
                (reading.ber != null && reading.ber! >= 1e-3);
            final label = config.signalPhysicalLabel.isNotEmpty
                ? config.signalPhysicalLabel
                : formatPhysicalChannelLabel(
                    config.signalBroadcastingType,
                    config.signalPhysicalValue.trim(),
                  );
            final berTxt = reading.ber == null
                ? ''
                : ' / BER ${formatBerScientific(reading.ber!)}';
            final dbuvTxt = nextDbuv == null
                ? ''
                : ' / 約${nextDbuv.toStringAsFixed(1)}dBμV';
            if (isPoor) {
              if (prev.signalStatus != NasneSignalHealth.poor) {
                addNotification(
                  target,
                  'signal_poor',
                  '${target.friendlyName} のアンテナ受信が低下',
                  '$label: Lv ${reading.level}$dbuvTxt$berTxt',
                );
              }
              nextSignalStatus = NasneSignalHealth.poor;
            } else {
              if (prev.signalStatus == NasneSignalHealth.poor &&
                  config.notifyOnRecovery) {
                addNotification(
                  target,
                  'signal_good',
                  '${target.friendlyName} のアンテナ受信が回復',
                  '$label: Lv ${reading.level}$dbuvTxt$berTxt',
                );
              }
              nextSignalStatus = NasneSignalHealth.good;
            }
          }
        }
      }

      nextHosts.add(
        NasneHostMonitorStatus(
          host: target.host,
          friendlyName: target.friendlyName,
          networkStatus: nextNet,
          consecutiveFailures: 0,
          lastRttMs: rttMs,
          signalStatus: nextSignalStatus,
          lastAntennaLevel: nextLevel,
          lastDbuv: nextDbuv,
          lastBer: nextBer,
          lastSkipReason: skipReason,
          lastCheckedAt: checkedAt,
        ),
      );
    }

    final mergedEvents = [...newEvents, ...previousState.events];
    if (mergedEvents.length > maxEvents) {
      mergedEvents.removeRange(maxEvents, mergedEvents.length);
    }

    return NasneMonitorCheckOutcome(
      state: NasneMonitorState(
        hosts: nextHosts,
        events: mergedEvents,
        lastRunAt: checkedAt,
        lastSkippedReason: null,
      ),
      notifications: notifications,
    );
  }

  Future<String?> _checkSignalSpotGuard({
    required NasneMonitorTarget target,
    required WebApiTransport plain,
    required Map<String, dynamic> boxStatus,
  }) async {
    final bcas = boxStatus['BCASCardInsertStatus'];
    if (bcas is Map) {
      final status = optInt(bcas.cast<String, dynamic>(), 'status');
      if (status != null && status != 1) return 'B-CASカード未認識';
    }
    final timerInfo = boxStatus['tvTimerInfoStatus'];
    String? nextId;
    if (timerInfo is Map) {
      final map = timerInfo.cast<String, dynamic>();
      final nowId = optString(map, 'nowId');
      if (nowId != null && nowId.trim().isNotEmpty) return '録画中のためスキップ';
      nextId = optString(map, 'nextId');
    }
    try {
      final clients = await plain.getJson(
        WebApiEndpoints.dtcpipClientListGet,
        timeoutOverride: const Duration(seconds: 3),
        maxAttempts: 1,
      );
      if ((optInt(clients, 'number') ?? 0) > 0) return '他端末視聴中のためスキップ';
    } catch (_) {}

    if (nextId != null &&
        nextId.trim().isNotEmpty &&
        loadNextScheduleStart != null) {
      try {
        final nextStart = await loadNextScheduleStart!(target.host);
        if (nextStart != null) {
          final diff = nextStart.difference(now());
          if (diff <= const Duration(minutes: 3) &&
              diff >= const Duration(seconds: -30)) {
            return '録画予約開始直前のためスキップ';
          }
        }
      } catch (_) {}
    }
    return null;
  }

  Future<({int level, double? ber, int? strength})?> _runSpotSignalCheck({
    required WebApiTransport plain,
    required WebApiTransport authed,
    required int bType,
    required String physicalValue,
  }) async {
    final paramKey = bType == 2 ? 'freqChannelNo' : 'tp';
    final params = <String, String>{
      'broadcastingType': '$bType',
      paramKey: physicalValue,
    };
    var started = false;
    try {
      await authed.postJson(
        WebApiEndpoints.channelPhysicalInfoGetStart,
        form: params,
      );
      started = true;
      await delay(signalSettleDelay);
      final info = await plain.getJson(
        WebApiEndpoints.channelPhysicalInfoGet,
        params: params,
        timeoutOverride: const Duration(seconds: 4),
        maxAttempts: 1,
      );
      final level = optInt(info, 'antennaLevel');
      if (level == null) return null;
      final berRaw = info['BER'];
      final ber = berRaw is num
          ? berRaw.toDouble()
          : (berRaw is String ? double.tryParse(berRaw) : null);
      final strength = optInt(info, 'strength');
      return (level: level, ber: ber, strength: strength);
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
