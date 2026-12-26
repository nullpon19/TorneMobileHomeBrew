/// Settings screen for real-time nasne antenna reception level & BER checking.
///
/// Streams `/status/channelPhysicalInfoGet` every ~1 second with a scrolling
/// 60-second waveform and bar gauge, supports Simple / Pro modes (estimated
/// dBμV/dBm, scientific BER, peak hold, two-axis diagnosis, timer controls,
/// full-band tilt scan, BS antenna power status, and WakeLock), and
/// guarantees `/status/channelPhysicalInfoGetStop` on back navigation, channel
/// switch, app backgrounding, idle timeout, and dispose.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/arib_sound.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'antenna_signal_graph.dart';
import 'app_typography.dart';

/// Full-screen real-time antenna reception monitor launched from Settings.
class AntennaMonitorScreen extends ConsumerStatefulWidget {
  const AntennaMonitorScreen({super.key, this.initialHost});

  final String? initialHost;

  @override
  ConsumerState<AntennaMonitorScreen> createState() =>
      _AntennaMonitorScreenState();
}

class _AntennaMonitorScreenState extends ConsumerState<AntennaMonitorScreen>
    with WidgetsBindingObserver {
  String? _selectedHost;
  int _broadcastingType = 2; // 2 = 地デジ, 3 = BS, 4 = CS
  bool _loadingChannels = false;
  String? _channelLoadError;
  List<PhysicalAntennaChannel> _physicalChannels = const [];
  int _selectedChannelIndex = 0;

  AntennaSignalMonitor? _monitor;
  AntennaMonitorState _monitorState = const AntennaMonitorState();
  late final AribSoundPlayer _soundPlayer;
  WakelockSession? _wakelockSession;
  Timer? _uiTickTimer;
  bool _beepEnabled = true;
  final ScrollController _scrollController = ScrollController();
  bool _exiting = false;
  int _loadSeq = 0;

  // Full-band tilt scan state (Pro mode).
  AntennaBandScanner? _bandScanner;
  bool _scanningBand = false;
  AntennaBandScanProgress? _scanProgress;
  AntennaBandScanResult? _scanResult;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _soundPlayer = ref.read(aribSoundPlayerProvider);
    _wakelockSession = ref.read(playbackWakelockProvider).openSession();
    _selectedHost = widget.initialHost;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_initializeAndLoad());
    });
  }

  void _syncWakelock() {
    final active = _monitorState.isActive || _scanningBand;
    _wakelockSession?.setPlaying(active);
    _syncUiTickTimer();
  }

  void _syncUiTickTimer() {
    final needTick =
        _monitorState.phase == AntennaMonitorPhase.monitoring &&
        _monitorState.autoStopDuration > Duration.zero &&
        _monitorState.startedAt != null &&
        ref.read(antennaProModeProvider);
    if (!needTick) {
      _uiTickTimer?.cancel();
      _uiTickTimer = null;
      return;
    }
    _uiTickTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
    });
  }

  void _syncAntennaTone(AntennaMonitorState state) {
    final sample = state.currentSample;
    if (!_beepEnabled ||
        state.phase != AntennaMonitorPhase.monitoring ||
        sample == null) {
      unawaited(_soundPlayer.stopAntennaTone());
      return;
    }
    final freq = antennaToneFrequencyHz(
      level: sample.antennaLevel,
      maxLevel: state.maxAntennaLevel,
    );
    unawaited(_soundPlayer.setAntennaTone(freq));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_soundPlayer.stopAntennaTone());
      _cancelBandScan();
      final monitor = _monitor;
      if (monitor != null && monitor.state.isActive) {
        unawaited(
          monitor.stop(reason: 'バックグラウンド移行のため計測を停止しました（再開ボタンで再計測）'),
        );
      }
      _wakelockSession?.setPlaying(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _uiTickTimer?.cancel();
    _uiTickTimer = null;
    _wakelockSession?.release();
    _wakelockSession = null;
    _bandScanner?.cancel();
    _bandScanner = null;
    unawaited(_soundPlayer.stopAntennaTone());
    _scrollController.dispose();
    final monitor = _monitor;
    _monitor = null;
    if (monitor != null) {
      unawaited(monitor.dispose());
    }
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
    final active = ref.read(selectedRegistrationProvider);
    return active ?? regs.first;
  }

  Future<void> _initializeAndLoad() async {
    final regs = await ref.read(registrationsProvider.future);
    if (!mounted) return;
    final target = _resolveSelectedNasne(regs);
    if (target == null) return;
    if (_selectedHost != target.host && mounted) {
      setState(() => _selectedHost = target.host);
    }
    await _loadChannelsAndStart(target, _broadcastingType);
  }

  Future<void> _disposeMonitor() async {
    unawaited(_soundPlayer.stopAntennaTone());
    final old = _monitor;
    _monitor = null;
    if (old != null) {
      await old.dispose();
    }
    if (mounted) {
      _syncWakelock();
    }
  }

  void _cancelBandScan() {
    _bandScanner?.cancel();
    if (_scanningBand && mounted) {
      setState(() => _scanningBand = false);
      _syncWakelock();
    }
  }

  Future<void> _loadChannelsAndStart(
    RegisteredNasne reg,
    int broadcastingType,
  ) async {
    final seq = ++_loadSeq;
    _cancelBandScan();
    await _disposeMonitor();
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _broadcastingType = broadcastingType;
      _loadingChannels = true;
      _channelLoadError = null;
      _physicalChannels = const [];
      _selectedChannelIndex = 0;
      _monitorState = const AntennaMonitorState();
      _scanProgress = null;
      _scanResult = null;
    });

    try {
      final client = ref.read(httpClientProvider);
      final plain = WebApiTransport(reg.host, client: client);
      final json = await plain.getJson(
        WebApiEndpoints.channelListGet,
        params: {'broadcastingType': '$broadcastingType'},
        timeoutOverride: const Duration(seconds: 5),
        maxAttempts: 1,
      );
      if (!mounted || seq != _loadSeq) return;
      final rawChannels = <Channel>[
        for (final e in optList(json, 'channel'))
          if (e is Map)
            Channel.fromJson(
              e.cast<String, dynamic>(),
              broadcastingType: broadcastingType,
            ),
      ];
      final grouped = groupPhysicalAntennaChannels(rawChannels);
      setState(() {
        _loadingChannels = false;
        _physicalChannels = grouped;
        _selectedChannelIndex = 0;
      });
      if (grouped.isNotEmpty) {
        await _startMonitoringTarget(reg, grouped.first, seq);
      }
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loadingChannels = false;
        _channelLoadError =
            '${reg.friendlyName} からチャンネル一覧を取得できませんでした。電源やネットワーク接続を確認してください。';
      });
    }
  }

  Future<({bool tailscaleRelevant, bool vpnActive})> _resolveNetworkHints(
    RegisteredNasne reg,
  ) async {
    final helper = ref.read(fireTvHelperProvider);
    var tailscaleRelevant = isTailscaleIpv4Address(reg.host);
    var vpnActive = false;
    if (helper.isAndroid) {
      try {
        if (await helper.isTailscaleInstalled()) {
          tailscaleRelevant = true;
        }
        vpnActive = await helper.isVpnActive();
      } catch (_) {}
    }
    return (tailscaleRelevant: tailscaleRelevant, vpnActive: vpnActive);
  }

  Future<DateTime?> _loadNextScheduleStart(RegisteredNasne reg) async {
    try {
      final services = ref.read(deviceServicesProvider(reg));
      final schedules = await services.schedules.listSchedules(
        requestedCount: 10,
      );
      final now = DateTime.now();
      DateTime? earliest;
      for (final item in schedules) {
        if (item.start.isAfter(now.subtract(const Duration(seconds: 30)))) {
          if (earliest == null || item.start.isBefore(earliest)) {
            earliest = item.start;
          }
        }
      }
      return earliest;
    } catch (_) {
      return null;
    }
  }

  Future<void> _startMonitoringTarget(
    RegisteredNasne reg,
    PhysicalAntennaChannel target,
    int seq,
  ) async {
    _cancelBandScan();
    await _disposeMonitor();
    if (!mounted || seq != _loadSeq) return;

    final hints = await _resolveNetworkHints(reg);
    if (!mounted || seq != _loadSeq) return;

    final autoStopMinutes = ref.read(antennaAutoStopMinutesProvider);
    final client = ref.read(httpClientProvider);
    final monitor = AntennaSignalMonitor(
      plain: WebApiTransport(reg.host, client: client),
      authed: WebApiTransport(
        reg.host,
        client: client,
        tokenProvider: reg.tokenProvider,
      ),
      isReceptionCheckOnly: true,
      autoStopDuration: Duration(minutes: autoStopMinutes),
      loadNextScheduleStart: () => _loadNextScheduleStart(reg),
      onStateChanged: (next) {
        if (!mounted || seq != _loadSeq) return;
        setState(() => _monitorState = next);
        _syncAntennaTone(next);
        _syncWakelock();
      },
    );
    _monitor = monitor;
    await monitor.startForPhysicalTarget(
      broadcastingType: target.broadcastingType,
      physicalValue: target.physicalValue,
      tailscaleRelevant: hints.tailscaleRelevant,
      vpnActive: hints.vpnActive,
    );
    if (mounted) {
      _syncWakelock();
    }
  }

  Future<void> _startBandScan(RegisteredNasne reg) async {
    if (_physicalChannels.isEmpty || _scanningBand) return;
    final seq = ++_loadSeq;
    await _disposeMonitor();
    if (!mounted || seq != _loadSeq) return;

    final hints = await _resolveNetworkHints(reg);
    if (!mounted || seq != _loadSeq) return;

    final client = ref.read(httpClientProvider);
    final scanner = AntennaBandScanner(
      plain: WebApiTransport(reg.host, client: client),
      authed: WebApiTransport(
        reg.host,
        client: client,
        tokenProvider: reg.tokenProvider,
      ),
    );
    _bandScanner = scanner;
    setState(() {
      _scanningBand = true;
      _scanProgress = null;
      _scanResult = null;
    });
    _syncWakelock();

    final result = await scanner.scan(
      channels: _physicalChannels,
      broadcastingType: _broadcastingType,
      tailscaleRelevant: hints.tailscaleRelevant,
      vpnActive: hints.vpnActive,
      onProgress: (p) {
        if (!mounted || seq != _loadSeq) return;
        setState(() => _scanProgress = p);
      },
    );
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _scanningBand = false;
      _scanResult = result;
    });
    _syncWakelock();
  }

  Future<void> _selectChannelIndex(RegisteredNasne reg, int index) async {
    if (_physicalChannels.isEmpty) return;
    final wrapped =
        ((index % _physicalChannels.length) + _physicalChannels.length) %
        _physicalChannels.length;
    final seq = ++_loadSeq;
    setState(() => _selectedChannelIndex = wrapped);
    await _startMonitoringTarget(reg, _physicalChannels[wrapped], seq);
  }

  Future<void> _pickChannelDialog(RegisteredNasne reg) async {
    if (_physicalChannels.isEmpty) return;
    final chosen = await showDialog<int>(
      context: context,
      builder: (dialogContext) {
        return AppGothicScope(
          child: AlertDialog(
            title: Text('${_bandLabel(_broadcastingType)} のチャンネルを選択'),
            content: SizedBox(
              width: 420,
              height: 360,
              child: ListView.builder(
                itemCount: _physicalChannels.length,
                itemBuilder: (context, index) {
                  final item = _physicalChannels[index];
                  final selected = index == _selectedChannelIndex;
                  return ListTile(
                    autofocus: selected,
                    selected: selected,
                    leading: Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(item.displayTitle),
                    subtitle: item.serviceNames.length > 1
                        ? Text(
                            item.serviceNames.join(' / '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    onTap: () => Navigator.of(dialogContext).pop(index),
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
    if (chosen != null && mounted) {
      await _selectChannelIndex(reg, chosen);
    }
  }

  void _toggleBeep() {
    setState(() => _beepEnabled = !_beepEnabled);
    _syncAntennaTone(_monitorState);
  }

  Future<void> _toggleMonitoring(RegisteredNasne reg) async {
    if (_scanningBand) {
      _cancelBandScan();
      return;
    }
    final monitor = _monitor;
    if (monitor != null && monitor.state.isActive) {
      unawaited(_soundPlayer.stopAntennaTone());
      await monitor.stop(reason: '手動で計測を停止しました（計測を再開ボタンで再開できます）');
      return;
    }
    if (_physicalChannels.isEmpty) {
      await _loadChannelsAndStart(reg, _broadcastingType);
      return;
    }
    final seq = ++_loadSeq;
    await _startMonitoringTarget(
      reg,
      _physicalChannels[_selectedChannelIndex],
      seq,
    );
  }

  Future<void> _exitCleanly() async {
    if (_exiting) return;
    _exiting = true;
    _loadSeq++;
    _cancelBandScan();
    await _disposeMonitor().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    _wakelockSession?.release();
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    }
  }

  static String _bandLabel(int bType) => switch (bType) {
    2 => '地上デジタル',
    3 => 'BS',
    4 => 'CS',
    _ => '放送',
  };

  Duration? _computeRemainingDuration() {
    final startedAt = _monitorState.startedAt;
    final limit = _monitorState.autoStopDuration;
    if (startedAt == null || limit <= Duration.zero) return null;
    final rem = startedAt.add(limit).difference(DateTime.now());
    return rem.isNegative ? Duration.zero : rem;
  }

  @override
  Widget build(BuildContext context) {
    final regs = ref.watch(registrationsProvider).value ?? const [];
    final reg = _resolveSelectedNasne(regs);
    final proMode = ref.watch(antennaProModeProvider);
    final displayUnit = ref.watch(antennaDisplayUnitProvider);
    final autoStopMinutes = ref.watch(antennaAutoStopMinutesProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = AntennaSignalPalette.of(isDark);

    final currentTarget =
        _physicalChannels.isNotEmpty &&
            _selectedChannelIndex < _physicalChannels.length
        ? _physicalChannels[_selectedChannelIndex]
        : null;
    final isActive = _monitorState.isActive;
    final viewportSize = MediaQuery.sizeOf(context);
    final viewportHeight = viewportSize.height;
    final isCompactViewport = viewportHeight < 640;
    final useTwoColumn = viewportSize.width >= 720;
    final hasMultiNasne = regs.length > 1;
    final chartHeight = isCompactViewport
        ? (hasMultiNasne ? (proMode ? 80.0 : 92.0) : (proMode ? 96.0 : 112.0))
        : 168.0;

    return AppGothicScope(
      child: PopScope(
        canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_exitCleanly());
      },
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
            toolbarHeight: isCompactViewport ? 44 : null,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: '戻る',
              onPressed: () => unawaited(_exitCleanly()),
            ),
            title: Text(
              'アンテナ受信レベル確認',
              style: isCompactViewport
                  ? Theme.of(context).textTheme.titleMedium
                  : null,
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('antenna_mode_simple_chip'),
                      visualDensity: VisualDensity.compact,
                      label: const Text('簡易', style: TextStyle(fontSize: 12)),
                      selected: !proMode,
                      onSelected: (selected) {
                        if (selected && proMode) {
                          unawaited(
                            ref.read(antennaProModeProvider.notifier).set(false),
                          );
                        }
                      },
                    ),
                    const SizedBox(width: 4),
                    ChoiceChip(
                      key: const ValueKey('antenna_mode_pro_chip'),
                      visualDensity: VisualDensity.compact,
                      label: const Text('Pro', style: TextStyle(fontSize: 12)),
                      selected: proMode,
                      onSelected: (selected) {
                        if (selected && !proMode) {
                          unawaited(
                            ref.read(antennaProModeProvider.notifier).set(true),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          body: reg == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '登録済みの nasne がありません。先に設定画面から nasne を登録してください。',
                    ),
                  ),
                )
              : ListView(
                  controller: _scrollController,
                  scrollCacheExtent: ref.watch(uiControlModeProvider).isTv
                      ? const ScrollCacheExtent.pixels(2000)
                      : null,
                  padding: isCompactViewport
                      ? const EdgeInsets.fromLTRB(16, 6, 16, 8)
                      : const EdgeInsets.all(16),
                  children: [
                    if (hasMultiNasne) ...[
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
                              visualDensity: isCompactViewport
                                  ? VisualDensity.compact
                                  : null,
                              label: Text(
                                resolveNasneDisplayName(
                                  item,
                                  ref.watch(nasneDisplayNamesProvider),
                                ),
                              ),
                              selected: item.host == reg.host,
                              onSelected: (selected) {
                                if (!selected || item.host == reg.host) return;
                                setState(() => _selectedHost = item.host);
                                unawaited(
                                  _loadChannelsAndStart(
                                    item,
                                    _broadcastingType,
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                      SizedBox(height: isCompactViewport ? 6 : 12),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final bType in const [2, 3, 4])
                              ChoiceChip(
                                key: ValueKey('antenna_band_chip_$bType'),
                                visualDensity: isCompactViewport
                                    ? VisualDensity.compact
                                    : null,
                                label: Text(_bandLabel(bType)),
                                selected: _broadcastingType == bType,
                                onSelected: (selected) {
                                  if (!selected || _broadcastingType == bType) {
                                    return;
                                  }
                                  unawaited(_loadChannelsAndStart(reg, bType));
                                },
                              ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OutlinedButton.icon(
                              key: const ValueKey('antenna_beep_toggle_button'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: isCompactViewport
                                    ? VisualDensity.compact
                                    : null,
                                foregroundColor: _beepEnabled
                                    ? palette.warning
                                    : null,
                                side: _beepEnabled
                                    ? BorderSide(color: palette.warning)
                                    : null,
                              ),
                              onPressed: _toggleBeep,
                              icon: Icon(
                                _beepEnabled
                                    ? Icons.volume_up
                                    : Icons.volume_off,
                                size: isCompactViewport ? 18 : 20,
                              ),
                              label: Text(_beepEnabled ? 'ビープ音 ON' : 'ビープ音 OFF'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              key: const ValueKey(
                                'antenna_monitor_toggle_button',
                              ),
                              style: isCompactViewport
                                  ? FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    )
                                  : null,
                              onPressed: _loadingChannels
                                  ? null
                                  : () => unawaited(_toggleMonitoring(reg)),
                              icon: Icon(
                                (isActive || _scanningBand)
                                    ? Icons.stop_circle_outlined
                                    : Icons.play_arrow,
                                size: isCompactViewport ? 18 : 20,
                              ),
                              label: Text(
                                _scanningBand
                                    ? 'スキャン中止'
                                    : (isActive ? '計測を停止' : '計測を再開'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (proMode) ...[
                      SizedBox(height: isCompactViewport ? 4 : 10),
                      _buildProToolbar(
                        reg: reg,
                        displayUnit: displayUnit,
                        autoStopMinutes: autoStopMinutes,
                        isCompact: isCompactViewport,
                      ),
                    ],
                    SizedBox(height: isCompactViewport ? 6 : 12),
                    if (_loadingChannels)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 12),
                              Text('チャンネル一覧を読み込んでいます…'),
                            ],
                          ),
                        ),
                      )
                    else if (_channelLoadError != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_channelLoadError!),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: () => unawaited(
                                  _loadChannelsAndStart(reg, _broadcastingType),
                                ),
                                icon: const Icon(Icons.refresh),
                                label: const Text('再読み込み'),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (_physicalChannels.isEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            '${_bandLabel(_broadcastingType)} の受信チャンネルが登録されていません。',
                          ),
                        ),
                      )
                    else ...[
                      Row(
                        children: [
                          OutlinedButton.icon(
                            key: const ValueKey('antenna_prev_channel_button'),
                            style: isCompactViewport
                                ? OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  )
                                : null,
                            onPressed: _physicalChannels.length <= 1
                                ? null
                                : () => unawaited(
                                    _selectChannelIndex(
                                      reg,
                                      _selectedChannelIndex - 1,
                                    ),
                                  ),
                            icon: const Icon(Icons.chevron_left),
                            label: const Text('前の局'),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              key: const ValueKey(
                                'antenna_channel_picker_button',
                              ),
                              style: isCompactViewport
                                  ? OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    )
                                  : null,
                              onPressed: () =>
                                  unawaited(_pickChannelDialog(reg)),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  vertical: isCompactViewport ? 2 : 6,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        currentTarget?.displayTitle ?? '',
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(Icons.arrow_drop_down, size: 20),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            key: const ValueKey('antenna_next_channel_button'),
                            style: isCompactViewport
                                ? OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  )
                                : null,
                            onPressed: _physicalChannels.length <= 1
                                ? null
                                : () => unawaited(
                                    _selectChannelIndex(
                                      reg,
                                      _selectedChannelIndex + 1,
                                    ),
                                  ),
                            icon: const Icon(Icons.chevron_right),
                            label: const Text('次の局'),
                          ),
                        ],
                      ),
                      SizedBox(height: isCompactViewport ? 8 : 14),
                      if (proMode && (_scanningBand || _scanResult != null))
                        FocusableScrollSection(
                          alignment: 0.4,
                          child: _buildBandScanCard(
                            reg: reg,
                            palette: palette,
                          ),
                        ),
                      if (proMode && (_scanningBand || _scanResult != null))
                        const SizedBox(height: 12),
                      AntennaSignalPanel(
                        state: _monitorState,
                        compact: isCompactViewport,
                        twoColumn: useTwoColumn,
                        chartHeight: chartHeight,
                        proMode: proMode,
                        displayUnit: displayUnit,
                        remainingDuration: proMode
                            ? _computeRemainingDuration()
                            : null,
                        onExtendTimer: proMode
                            ? () {
                                _monitor?.extendAutoStop(
                                  const Duration(minutes: 5),
                                );
                                setState(() {});
                              }
                            : null,
                        onResetStats: proMode
                            ? () => _monitor?.resetStatistics()
                            : null,
                        channelSubtitle:
                            currentTarget != null &&
                                currentTarget.serviceNames.isNotEmpty
                            ? currentTarget.serviceNames.first
                            : null,
                      ),
                    ],
                    SizedBox(height: isCompactViewport ? 4 : 12),
                    FocusableScrollSection(
                      alignment: 1.0,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: isCompactViewport ? 2 : 6,
                        ),
                        child: Text(
                          autoStopMinutes == 0
                              ? '※ 計測中は nasne のチューナーを 1 基使用します。戻る・ホーム画面へ戻ると自動で解放します（連続計測設定中）。'
                              : '※ 計測中は nasne のチューナーを 1 基使用します。戻る・ホーム画面へ戻ると自動で解放します（放置時は $autoStopMinutes 分で自動停止）。',
                          key: const ValueKey('antenna_monitor_footer_note'),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: isCompactViewport ? 11 : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
      ),
    );
  }

  Widget _buildProToolbar({
    required RegisteredNasne reg,
    required AntennaDisplayUnit displayUnit,
    required int autoStopMinutes,
    required bool isCompact,
  }) {
    final unitLabels = {
      AntennaDisplayUnit.combined: '併記',
      AntennaDisplayUnit.tester: 'テスター',
      AntennaDisplayUnit.nasne: 'nasne標準',
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: isCompact ? 6 : 10,
        ),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('表記:', style: TextStyle(fontSize: 12)),
                for (final unit in AntennaDisplayUnit.values)
                  ChoiceChip(
                    key: ValueKey('antenna_unit_${unit.name}'),
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      unitLabels[unit]!,
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: displayUnit == unit,
                    onSelected: (selected) {
                      if (!selected) return;
                      unawaited(
                        ref.read(antennaDisplayUnitProvider.notifier).set(unit),
                      );
                    },
                  ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('タイマー:', style: TextStyle(fontSize: 12)),
                for (final mins in antennaAutoStopMinutesOptions)
                  ChoiceChip(
                    key: ValueKey('antenna_timer_$mins'),
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      mins == 0 ? '連続' : '$mins分',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: autoStopMinutes == mins,
                    onSelected: (selected) {
                      if (!selected) return;
                      unawaited(
                        ref
                            .read(antennaAutoStopMinutesProvider.notifier)
                            .set(mins),
                      );
                      _monitor?.updateAutoStopDuration(Duration(minutes: mins));
                    },
                  ),
              ],
            ),
            FilledButton.tonalIcon(
              key: const ValueKey('antenna_band_scan_button'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: (_loadingChannels || _physicalChannels.isEmpty)
                  ? null
                  : () {
                      if (_scanningBand) {
                        _cancelBandScan();
                      } else {
                        unawaited(_startBandScan(reg));
                      }
                    },
              icon: Icon(
                _scanningBand ? Icons.stop : Icons.radar,
                size: 16,
              ),
              label: Text(
                _scanningBand ? 'スキャン中止' : '全ch一括スキャン',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBandScanCard({
    required RegisteredNasne reg,
    required AntennaSignalPalette palette,
  }) {
    final progress = _scanProgress;
    final result = _scanResult;
    final items = _scanningBand
        ? (progress?.items ?? const [])
        : (result?.items ?? const []);
    final blocked = result?.blockedDiagnosis;

    return Card(
      key: const ValueKey('antenna_band_scan_card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.radar, size: 18, color: palette.good),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _scanningBand
                        ? '全物理チャンネル一括スキャン中 (${progress?.completedCount ?? 0}/${_physicalChannels.length})'
                        : '全物理チャンネル一括スキャン結果${result?.cancelled == true ? '（中断）' : ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
                if (_scanningBand)
                  TextButton(
                    key: const ValueKey('antenna_band_scan_cancel_button'),
                    onPressed: _cancelBandScan,
                    child: const Text('中止'),
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: 'スキャン結果を閉じる',
                    onPressed: () => setState(() => _scanResult = null),
                  ),
              ],
            ),
            if (_scanningBand) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: _physicalChannels.isEmpty
                    ? null
                    : (progress?.completedCount ?? 0) /
                          _physicalChannels.length,
              ),
              if (progress != null) ...[
                const SizedBox(height: 4),
                Text(
                  '計測完了: ${progress.currentChannel.displayTitle}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
            if (blocked != null) ...[
              const SizedBox(height: 8),
              Text(
                '${blocked.headline}\n${blocked.guidance}',
                style: TextStyle(
                  color: palette.warning,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (result?.tiltSummary != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: result!.tiltSummary!.cautionOrPoorCount > 0
                      ? palette.diagnosisWarningBg
                      : palette.diagnosisGoodBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  result.tiltSummary!.diagnosticNote,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
            if (items.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final item in items)
                InkWell(
                  onTap: _scanningBand
                      ? null
                      : () {
                          final idx = _physicalChannels.indexWhere(
                            (c) =>
                                c.physicalValue == item.channel.physicalValue,
                          );
                          if (idx >= 0) {
                            unawaited(_selectChannelIndex(reg, idx));
                          }
                        },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 5,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: Text(
                            item.channel.displayTitle,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        SizedBox(
                          width: 58,
                          child: Text(
                            item.level == null
                                ? '--'
                                : '${item.level}/${item.maxLevel}',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: item.isPoor
                                  ? palette.poor
                                  : (item.isCaution
                                        ? palette.caution
                                        : palette.good),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 74,
                          child: Text(
                            item.dbuv == null
                                ? '-'
                                : '${item.dbuv!.toStringAsFixed(1)}dBμV',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 11,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 68,
                          child: Text(
                            item.ber == null
                                ? (item.error ?? '-')
                                : formatBerScientific(item.ber!),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11,
                              color: (item.ber != null && item.ber! >= 1e-3)
                                  ? palette.berErrorText
                                  : null,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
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
