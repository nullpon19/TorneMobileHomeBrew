/// App-level controller and native bridge for periodic nasne health monitoring.
///
/// Shares `nasne_monitor_config.json` and `nasne_monitor_state.json` inside the
/// app store directory with the Android background alarm runner, while also
/// running foreground checks through the cross-platform [NasneHealthChecker].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/core.dart';
import 'providers.dart';
import 'state.dart';

class NasneHealthMonitorBridge {
  NasneHealthMonitorBridge({
    MethodChannel? channel,
    bool? supportedOverride,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       // ignore: prefer_initializing_formals
       _supportedOverride = supportedOverride;

  static const String _channelName = 'com.markun.tmhb/nasne_health_monitor';

  final MethodChannel _channel;
  final bool? _supportedOverride;

  bool get _isAndroidSupported =>
      _supportedOverride ?? (!kIsWeb && Platform.isAndroid);

  Future<void> syncSchedule() async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>('syncSchedule');
    } on MissingPluginException {
      // Safe no-op in tests.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<bool> hasNotificationPermission() async {
    if (!_isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('hasNotificationPermission') ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> requestNotificationPermission() async {
    if (!_isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'requestNotificationPermission',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_isAndroidSupported) return true;
    try {
      return await _channel.invokeMethod<bool>(
            'isIgnoringBatteryOptimizations',
          ) ??
          true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  Future<void> openBatteryOptimizationSettings() async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>('openBatteryOptimizationSettings');
    } on MissingPluginException {
      // Safe no-op.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<bool> isNetworkConditionMet(
    NasneMonitorNetworkCondition condition,
  ) async {
    if (condition == NasneMonitorNetworkCondition.always) return true;
    if (!_isAndroidSupported) return true;
    try {
      return await _channel.invokeMethod<bool>(
            'isMonitorNetworkConditionMet',
            {'condition': condition.name},
          ) ??
          true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  Future<void> showNotification({
    required String title,
    required String body,
    String kind = 'info',
    String host = '',
  }) async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>('showNotification', {
        'title': title,
        'body': body,
        'kind': kind,
        'host': host,
      });
    } on MissingPluginException {
      // Safe no-op.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<void> showTestNotification({String kind = 'ok'}) async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>('showTestNotification', {
        'kind': kind,
      });
    } on MissingPluginException {
      // Safe no-op.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<void> openNotificationSettings() async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>('openNotificationSettings');
    } on MissingPluginException {
      // Safe no-op.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<String?> consumePendingLaunchRoute() async {
    if (!_isAndroidSupported) return null;
    try {
      return await _channel.invokeMethod<String>('consumePendingLaunchRoute');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

class NasneHealthMonitorSnapshot {
  const NasneHealthMonitorSnapshot({
    this.config = const NasneMonitorConfig(),
    this.state = const NasneMonitorState(),
    this.checking = false,
    this.loaded = false,
  });

  final NasneMonitorConfig config;
  final NasneMonitorState state;
  final bool checking;
  final bool loaded;

  NasneHealthMonitorSnapshot copyWith({
    NasneMonitorConfig? config,
    NasneMonitorState? state,
    bool? checking,
    bool? loaded,
  }) => NasneHealthMonitorSnapshot(
    config: config ?? this.config,
    state: state ?? this.state,
    checking: checking ?? this.checking,
    loaded: loaded ?? this.loaded,
  );
}

final nasneHealthMonitorBridgeProvider = Provider<NasneHealthMonitorBridge>(
  (ref) => NasneHealthMonitorBridge(),
);

class NasneHealthMonitorNotifier extends Notifier<NasneHealthMonitorSnapshot> {
  Timer? _foregroundTimer;
  bool _checkInFlight = false;

  @override
  NasneHealthMonitorSnapshot build() {
    ref.onDispose(() {
      _foregroundTimer?.cancel();
      _foregroundTimer = null;
    });
    Future.microtask(_loadInitial);
    return const NasneHealthMonitorSnapshot();
  }

  NasneMonitorDiskStore? _diskStore() {
    final dir = ref.read(storeDirectoryProvider);
    if (dir == null) return null;
    return NasneMonitorDiskStore(dir);
  }

  Future<void> _loadInitial() async {
    final store = _diskStore();
    if (store == null || !ref.mounted) return;
    var config = await store.readConfig();
    final monitorState = await store.readState();
    final regs = await ref.read(registrationsProvider.future).catchError(
      (_) => const <RegisteredNasne>[],
    );
    if (!ref.mounted) return;
    config = _syncTargetsWithRegistrations(config, regs);
    state = NasneHealthMonitorSnapshot(
      config: config,
      state: monitorState,
      loaded: true,
    );
    _rescheduleForegroundTimer();
    if (config.enabled && !ref.read(isAndroidTvProvider)) {
      unawaited(ref.read(nasneHealthMonitorBridgeProvider).syncSchedule());
    }
  }

  static NasneMonitorConfig _syncTargetsWithRegistrations(
    NasneMonitorConfig config,
    List<RegisteredNasne> regs,
  ) {
    if (regs.isEmpty) return config;
    final byHost = {for (final t in config.targets) t.host: t};
    final merged = <NasneMonitorTarget>[
      for (final reg in regs)
        if (byHost[reg.host] case final existing?)
          existing.copyWith(
            friendlyName: reg.friendlyName,
            macAddr: reg.macAddr,
          )
        else
          NasneMonitorTarget.fromRegistration(
            reg,
            enabled: config.targets.isEmpty,
          ),
    ];
    return config.copyWith(targets: merged);
  }

  Future<void> refreshFromDisk() async {
    final store = _diskStore();
    if (store == null || !ref.mounted) return;
    final regs = ref.read(registrationsProvider).value ?? const [];
    final config = _syncTargetsWithRegistrations(
      await store.readConfig(),
      regs,
    );
    final diskState = await store.readState();
    if (!ref.mounted) return;
    state = state.copyWith(config: config, state: diskState, loaded: true);
    _rescheduleForegroundTimer();
  }

  Future<void> updateConfig(NasneMonitorConfig nextConfig) async {
    final regs = ref.read(registrationsProvider).value ?? const [];
    final synced = _syncTargetsWithRegistrations(nextConfig, regs);
    state = state.copyWith(config: synced, loaded: true);
    final store = _diskStore();
    if (store != null) {
      await store.writeConfig(synced);
    }
    _rescheduleForegroundTimer();
    await ref.read(nasneHealthMonitorBridgeProvider).syncSchedule();
  }

  void _rescheduleForegroundTimer() {
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    if (!state.config.enabled || ref.read(isAndroidTvProvider)) return;
    if (_diskStore() == null) return;
    _foregroundTimer = Timer.periodic(
      Duration(minutes: state.config.intervalMinutes),
      (_) => unawaited(runCheckNow()),
    );
  }

  Future<void> runCheckNow({bool ignoreNetworkCondition = false}) async {
    if (_checkInFlight || !ref.mounted) return;
    _checkInFlight = true;
    state = state.copyWith(checking: true);
    try {
      final regs = ref.read(registrationsProvider).value ?? const [];
      final config = _syncTargetsWithRegistrations(state.config, regs);
      final bridge = ref.read(nasneHealthMonitorBridgeProvider);
      final conditionMet = ignoreNetworkCondition
          ? true
          : await bridge.isNetworkConditionMet(config.networkCondition);
      final client = ref.read(httpClientProvider);
      final checker = NasneHealthChecker(
        transportFactory: (host, {tokenProvider}) => WebApiTransport(
          host,
          client: client,
          tokenProvider: tokenProvider,
        ),
        loadNextScheduleStart: (host) async {
          for (final r in regs) {
            if (r.host != host) continue;
            try {
              final list = await ref
                  .read(deviceServicesProvider(r))
                  .schedules
                  .listSchedules(requestedCount: 10);
              final now = DateTime.now();
              DateTime? earliest;
              for (final s in list) {
                if (s.start.isAfter(now.subtract(const Duration(seconds: 30)))) {
                  if (earliest == null || s.start.isBefore(earliest)) {
                    earliest = s.start;
                  }
                }
              }
              return earliest;
            } catch (_) {
              return null;
            }
          }
          return null;
        },
      );
      final outcome = await checker.checkAll(
        config: config,
        previousState: state.state,
        networkConditionMet: conditionMet,
      );
      final store = _diskStore();
      if (store != null) {
        await store.writeState(outcome.state);
      }
      await bridge.syncSchedule();
      for (final n in outcome.notifications) {
        await bridge.showNotification(
          title: n.title,
          body: n.body,
          kind: n.kind,
          host: n.host,
        );
      }
      if (ref.mounted) {
        state = state.copyWith(
          config: config,
          state: outcome.state,
          checking: false,
          loaded: true,
        );
      }
    } finally {
      _checkInFlight = false;
      if (ref.mounted && state.checking) {
        state = state.copyWith(checking: false);
      }
    }
  }
}

final nasneHealthMonitorProvider =
    NotifierProvider<NasneHealthMonitorNotifier, NasneHealthMonitorSnapshot>(
      NasneHealthMonitorNotifier.new,
    );
