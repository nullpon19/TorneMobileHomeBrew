/// Settings screen for periodic nasne reachability & spot signal monitoring.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/nasne_health_monitor_controller.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'antenna_signal_graph.dart';
import 'app_typography.dart';

class NasneMonitorSettingsScreen extends ConsumerStatefulWidget {
  const NasneMonitorSettingsScreen({super.key});

  @override
  ConsumerState<NasneMonitorSettingsScreen> createState() =>
      _NasneMonitorSettingsScreenState();
}

class _NasneMonitorSettingsScreenState
    extends ConsumerState<NasneMonitorSettingsScreen>
    with WidgetsBindingObserver {
  bool _hasNotificationPermission = true;
  bool _ignoringBatteryOptimizations = true;
  bool _loadingChannels = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(nasneHealthMonitorProvider.notifier).refreshFromDisk());
      unawaited(_refreshSystemPermissions());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(nasneHealthMonitorProvider.notifier).refreshFromDisk());
      unawaited(_refreshSystemPermissions());
    }
  }

  Future<void> _refreshSystemPermissions() async {
    if (!Platform.isAndroid) return;
    final bridge = ref.read(nasneHealthMonitorBridgeProvider);
    final notif = await bridge.hasNotificationPermission();
    final battery = await bridge.isIgnoringBatteryOptimizations();
    if (!mounted) return;
    setState(() {
      _hasNotificationPermission = notif;
      _ignoringBatteryOptimizations = battery;
    });
  }

  Future<void> _toggleEnabled(
    NasneMonitorConfig config,
    bool value,
  ) async {
    if (value && Platform.isAndroid) {
      final bridge = ref.read(nasneHealthMonitorBridgeProvider);
      final granted = await bridge.requestNotificationPermission();
      if (mounted) {
        setState(() => _hasNotificationPermission = granted);
      }
      if (!granted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('通知権限が許可されていないため、アラート通知が表示されない場合があります。'),
          ),
        );
      }
    }
    var nextTargets = config.targets;
    if (value &&
        nextTargets.isNotEmpty &&
        !nextTargets.any((t) => t.enabled)) {
      nextTargets = [
        for (final t in nextTargets) t.copyWith(enabled: true),
      ];
    }
    await ref
        .read(nasneHealthMonitorProvider.notifier)
        .updateConfig(config.copyWith(enabled: value, targets: nextTargets));
  }

  Future<void> _pickSignalChannel(NasneMonitorConfig config) async {
    final regs = ref.read(registrationsProvider).value ?? const [];
    RegisteredNasne? hostReg;
    for (final t in config.targets) {
      if (t.enabled) {
        for (final r in regs) {
          if (r.host == t.host) {
            hostReg = r;
            break;
          }
        }
      }
      if (hostReg != null) break;
    }
    hostReg ??= ref.read(selectedRegistrationProvider) ??
        (regs.isNotEmpty ? regs.first : null);
    if (hostReg == null) return;

    setState(() => _loadingChannels = true);
    List<PhysicalAntennaChannel> channels = const [];
    String? errorMsg;
    try {
      final client = ref.read(httpClientProvider);
      final plain = WebApiTransport(hostReg.host, client: client);
      final json = await plain.getJson(
        WebApiEndpoints.channelListGet,
        params: {'broadcastingType': '${config.signalBroadcastingType}'},
        timeoutOverride: const Duration(seconds: 5),
        maxAttempts: 1,
      );
      final raw = <Channel>[
        for (final e in optList(json, 'channel'))
          if (e is Map)
            Channel.fromJson(
              e.cast<String, dynamic>(),
              broadcastingType: config.signalBroadcastingType,
            ),
      ];
      channels = groupPhysicalAntennaChannels(raw);
    } catch (e) {
      errorMsg = 'チャンネル一覧を取得できませんでした（$e）';
    } finally {
      if (mounted) setState(() => _loadingChannels = false);
    }
    if (!mounted) return;
    if (errorMsg != null || channels.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMsg ?? '該当放送波のチャンネルがありません')),
      );
      return;
    }

    final picked = await showDialog<PhysicalAntennaChannel>(
      context: context,
      builder: (dialogContext) {
        return AppGothicScope(
          child: AlertDialog(
            title: const Text('スポット監視チャンネルを選択'),
            content: SizedBox(
              width: 380,
              height: 360,
              child: ListView.builder(
                itemCount: channels.length,
                itemBuilder: (context, index) {
                  final item = channels[index];
                  final selected =
                      item.physicalValue == config.signalPhysicalValue;
                  return ListTile(
                    selected: selected,
                    leading: Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(item.displayTitle),
                    onTap: () => Navigator.of(dialogContext).pop(item),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('キャンセル'),
              ),
            ],
          ),
        );
      },
    );
    if (picked != null && mounted) {
      await ref.read(nasneHealthMonitorProvider.notifier).updateConfig(
        config.copyWith(
          signalPhysicalValue: picked.physicalValue,
          signalPhysicalLabel: picked.displayTitle,
        ),
      );
    }
  }

  static String _formatTime(DateTime? dt) {
    if (dt == null) return '未実行';
    final local = dt.toLocal();
    final mo = local.month.toString().padLeft(2, '0');
    final da = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$mo/$da $hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(nasneHealthMonitorProvider);
    final config = snap.config;
    final state = snap.state;
    final notifier = ref.read(nasneHealthMonitorProvider.notifier);
    final bridge = ref.read(nasneHealthMonitorBridgeProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = AntennaSignalPalette.of(isDark);

    return AppGothicScope(
      child: Scaffold(
        appBar: AppBar(title: const Text('nasne 定期監視・通知')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            key: const ValueKey('health_monitor_enable_switch'),
            title: const Text('定期監視を有効にする'),
            subtitle: Text(
              Platform.isAndroid
                  ? 'バックグラウンドで定期的に nasne の死活・電波状態を確認し、変化があれば通知します'
                  : 'アプリ起動中に定期確認を行います（バックグラウンド定期実行は Android 先行対応）',
            ),
            value: config.enabled,
            onChanged: (v) => unawaited(_toggleEnabled(config, v)),
          ),
          if (Platform.isAndroid)
            SwitchListTile(
              key: const ValueKey('health_monitor_ongoing_switch'),
              title: const Text('ステータスバーに常駐通知を表示'),
              subtitle: const Text(
                '監視有効中であることをステータスバーのアイコンと状態通知で常時表示します（サイレント）',
              ),
              value: config.showOngoingStatusNotification,
              onChanged: (v) => unawaited(
                notifier.updateConfig(
                  config.copyWith(showOngoingStatusNotification: v),
                ),
              ),
            ),
          if (Platform.isAndroid && !_hasNotificationPermission)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: OutlinedButton.icon(
                onPressed: () async {
                  await bridge.requestNotificationPermission();
                  await _refreshSystemPermissions();
                },
                icon: Icon(Icons.notifications_active, color: palette.warning),
                label: Text(
                  '通知権限を許可する',
                  style: TextStyle(color: palette.warning),
                ),
              ),
            ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              '監視対象の nasne',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (config.targets.isEmpty)
            const ListTile(
              title: Text('登録済みの nasne がありません'),
            )
          else
            for (var i = 0; i < config.targets.length; i++)
              CheckboxListTile(
                title: Text(config.targets[i].friendlyName),
                subtitle: Text(config.targets[i].host),
                value: config.targets[i].enabled,
                onChanged: (checked) {
                  final next = [...config.targets];
                  next[i] = next[i].copyWith(enabled: checked == true);
                  unawaited(notifier.updateConfig(config.copyWith(targets: next)));
                },
              ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '監視間隔',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final mins in nasneMonitorIntervalOptions)
                      ChoiceChip(
                        key: ValueKey('health_monitor_interval_$mins'),
                        label: Text(mins == 15 ? '15分（推奨）' : '$mins分'),
                        selected: config.intervalMinutes == mins,
                        onSelected: (s) {
                          if (!s) return;
                          unawaited(
                            notifier.updateConfig(
                              config.copyWith(intervalMinutes: mins),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                if (Platform.isAndroid && config.intervalMinutes <= 10) ...[
                  const SizedBox(height: 6),
                  Text(
                    '※ Android の省電力（Doze）中は 5〜10分設定でも OS により約 9〜15分間隔へ調整される場合があります。下のバッテリー設定を「制限なし」にすると精度が向上します。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  '実行条件',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('Wi-Fi または VPN(Tailscale) 接続時のみ（推奨）'),
                      selected:
                          config.networkCondition ==
                          NasneMonitorNetworkCondition.wifiOrVpnOnly,
                      onSelected: (s) {
                        if (!s) return;
                        unawaited(
                          notifier.updateConfig(
                            config.copyWith(
                              networkCondition:
                                  NasneMonitorNetworkCondition.wifiOrVpnOnly,
                            ),
                          ),
                        );
                      },
                    ),
                    ChoiceChip(
                      label: const Text('常時'),
                      selected:
                          config.networkCondition ==
                          NasneMonitorNetworkCondition.always,
                      onSelected: (s) {
                        if (!s) return;
                        unawaited(
                          notifier.updateConfig(
                            config.copyWith(
                              networkCondition:
                                  NasneMonitorNetworkCondition.always,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('ネットワーク死活監視（接続 / 切断）'),
            subtitle: const Text(
              '切断を検知したとき（および復帰時）に通知します。遅延しきい値による通知は行いません。',
            ),
            value: config.monitorNetwork,
            onChanged: (v) =>
                unawaited(notifier.updateConfig(config.copyWith(monitorNetwork: v))),
          ),
          if (config.monitorNetwork)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('切断確定までの連続失敗回数:', style: TextStyle(fontSize: 13)),
                  for (final n in const [1, 2, 3])
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('$n回'),
                      selected: config.failureThreshold == n,
                      onSelected: (s) {
                        if (!s) return;
                        unawaited(
                          notifier.updateConfig(
                            config.copyWith(failureThreshold: n),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          SwitchListTile(
            title: const Text('復帰時に通知する'),
            subtitle: const Text('切断または受信低下の状態から正常に戻ったときにも通知します'),
            value: config.notifyOnRecovery,
            onChanged: (v) => unawaited(
              notifier.updateConfig(config.copyWith(notifyOnRecovery: v)),
            ),
          ),
          const Divider(),
          SwitchListTile(
            key: const ValueKey('health_monitor_signal_switch'),
            title: const Text('スポット電波監視（チューナー空き時のみ）'),
            subtitle: const Text(
              '録画中・他端末視聴中・録画予約 3 分以内は自動スキップし、空き時のみ約 1.5 秒計測して即解放します',
            ),
            value: config.monitorSignal,
            onChanged: (v) => unawaited(
              notifier.updateConfig(config.copyWith(monitorSignal: v)),
            ),
          ),
          if (config.monitorSignal) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in const [(2, '地デジ'), (3, 'BS'), (4, 'CS')])
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(entry.$2),
                          selected: config.signalBroadcastingType == entry.$1,
                          onSelected: (s) {
                            if (!s) return;
                            final defaultMin = entry.$1 == 2 ? 38 : 25;
                            unawaited(
                              notifier.updateConfig(
                                config.copyWith(
                                  signalBroadcastingType: entry.$1,
                                  signalPhysicalValue: '',
                                  signalPhysicalLabel: '',
                                  signalMinLevel: defaultMin,
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _loadingChannels
                        ? null
                        : () => unawaited(_pickSignalChannel(config)),
                    icon: const Icon(Icons.tune, size: 18),
                    label: Text(
                      _loadingChannels
                          ? 'チャンネル一覧取得中…'
                          : (config.signalPhysicalLabel.isEmpty
                                ? '監視チャンネルを選択（未選択）'
                                : '監視チャンネル: ${config.signalPhysicalLabel}'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('警告しきい値 (Lv以下):', style: TextStyle(fontSize: 13)),
                      for (final thr in (config.signalBroadcastingType == 2
                          ? const [32, 38, 42, 45]
                          : const [20, 25, 30, 35]))
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text('$thr'),
                          selected: config.signalMinLevel == thr,
                          onSelected: (s) {
                            if (!s) return;
                            unawaited(
                              notifier.updateConfig(
                                config.copyWith(signalMinLevel: thr),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('health_monitor_run_now_button'),
                  onPressed: snap.checking
                      ? null
                      : () => unawaited(
                          notifier.runCheckNow(ignoreNetworkCondition: true),
                        ),
                  icon: snap.checking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: Text(snap.checking ? '確認中…' : '今すぐテスト確認'),
                ),
                if (Platform.isAndroid) ...[
                  OutlinedButton.icon(
                    key: const ValueKey('health_monitor_test_ok_button'),
                    onPressed: () async {
                      await bridge.requestNotificationPermission();
                      await bridge.showTestNotification(kind: 'ok');
                      await _refreshSystemPermissions();
                    },
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('通知テスト（正常）'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('health_monitor_test_warn_button'),
                    onPressed: () async {
                      await bridge.requestNotificationPermission();
                      await bridge.showTestNotification(kind: 'warn');
                      await _refreshSystemPermissions();
                    },
                    icon: Icon(
                      Icons.warning_amber_rounded,
                      color: palette.warning,
                    ),
                    label: const Text('通知テスト（警告）'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('health_monitor_notif_settings_button'),
                    onPressed: () =>
                        unawaited(bridge.openNotificationSettings()),
                    icon: const Icon(Icons.tune),
                    label: const Text('通知音設定を開く'),
                  ),
                ],
                if (Platform.isAndroid && !_ignoringBatteryOptimizations)
                  OutlinedButton.icon(
                    onPressed: () =>
                        unawaited(bridge.openBatteryOptimizationSettings()),
                    icon: Icon(Icons.battery_saver, color: palette.warning),
                    label: Text(
                      '省電力設定を開く（推奨）',
                      style: TextStyle(color: palette.warning),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '現在の監視ステータス（最終実行: ${_formatTime(state.lastRunAt)}）',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (state.lastSkippedReason != null &&
                      state.lastSkippedReason!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '前回スキップ: ${state.lastSkippedReason}',
                      style: TextStyle(color: palette.warning, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 8),
                  if (state.hosts.isEmpty)
                    const Text(
                      'まだ監視結果がありません。「今すぐテスト確認」で即座にテストできます。',
                      style: TextStyle(fontSize: 12),
                    )
                  else
                    for (final h in state.hosts) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Icon(
                              h.networkStatus == NasneNetworkHealth.online
                                  ? Icons.check_circle
                                  : (h.networkStatus ==
                                            NasneNetworkHealth.offline
                                        ? Icons.error
                                        : Icons.help_outline),
                              size: 18,
                              color:
                                  h.networkStatus == NasneNetworkHealth.online
                                  ? palette.good
                                  : (h.networkStatus ==
                                            NasneNetworkHealth.offline
                                        ? palette.poor
                                        : null),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${h.friendlyName} (${h.host})',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                  Text(
                                    [
                                      if (h.networkStatus ==
                                          NasneNetworkHealth.online)
                                        '接続中${h.lastRttMs != null ? ' (${h.lastRttMs}ms)' : ''}'
                                      else if (h.networkStatus ==
                                          NasneNetworkHealth.offline)
                                        '切断 (${h.consecutiveFailures}回連続失敗)'
                                      else
                                        '未確認',
                                      if (h.lastAntennaLevel != null)
                                        '電波 Lv${h.lastAntennaLevel}'
                                            '${h.lastDbuv != null ? ' / ${h.lastDbuv!.toStringAsFixed(1)}dBμV' : ''}'
                                            '${h.lastBer != null ? ' / BER ${formatBerScientific(h.lastBer!)}' : ''}',
                                      if (h.lastSkipReason != null &&
                                          h.lastSkipReason!.isNotEmpty)
                                        h.lastSkipReason!,
                                    ].join(' ・ '),
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                ],
              ),
            ),
          ),
          if (state.events.isNotEmpty) ...[
            const SizedBox(height: 8),
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '通知・イベント履歴',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    for (final ev in state.events.take(15))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '${_formatTime(ev.at)}  ${ev.title}\n  ${ev.body}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
      ),
    );
  }
}
