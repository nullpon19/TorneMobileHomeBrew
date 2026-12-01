/// Settings screen for real-time nasne antenna reception level & BER checking.
///
/// Streams `/status/channelPhysicalInfoGet` every ~1 second with a scrolling
/// 60-second waveform and bar gauge, and guarantees
/// `/status/channelPhysicalInfoGetStop` on back navigation, channel switch,
/// app backgrounding (e.g. Fire TV Home button), idle timeout, and dispose.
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
  bool _beepEnabled = false;
  final ScrollController _scrollController = ScrollController();
  bool _exiting = false;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _soundPlayer = ref.read(aribSoundPlayerProvider);
    _selectedHost = widget.initialHost;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_initializeAndLoad());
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
      final monitor = _monitor;
      if (monitor != null && monitor.state.isActive) {
        unawaited(
          monitor.stop(reason: 'バックグラウンド移行のため計測を停止しました（再開ボタンで再計測）'),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
  }

  Future<void> _loadChannelsAndStart(
    RegisteredNasne reg,
    int broadcastingType,
  ) async {
    final seq = ++_loadSeq;
    await _disposeMonitor();
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _broadcastingType = broadcastingType;
      _loadingChannels = true;
      _channelLoadError = null;
      _physicalChannels = const [];
      _selectedChannelIndex = 0;
      _monitorState = const AntennaMonitorState();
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

  Future<void> _startMonitoringTarget(
    RegisteredNasne reg,
    PhysicalAntennaChannel target,
    int seq,
  ) async {
    await _disposeMonitor();
    if (!mounted || seq != _loadSeq) return;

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
    if (!mounted || seq != _loadSeq) return;

    final client = ref.read(httpClientProvider);
    final monitor = AntennaSignalMonitor(
      plain: WebApiTransport(reg.host, client: client),
      authed: WebApiTransport(
        reg.host,
        client: client,
        tokenProvider: reg.tokenProvider,
      ),
      isReceptionCheckOnly: true,
      onStateChanged: (next) {
        if (!mounted || seq != _loadSeq) return;
        setState(() => _monitorState = next);
        _syncAntennaTone(next);
      },
    );
    _monitor = monitor;
    await monitor.startForPhysicalTarget(
      broadcastingType: target.broadcastingType,
      physicalValue: target.physicalValue,
      tailscaleRelevant: tailscaleRelevant,
      vpnActive: vpnActive,
    );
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
        return AlertDialog(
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
    await _disposeMonitor().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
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

  @override
  Widget build(BuildContext context) {
    final regs = ref.watch(registrationsProvider).value ?? const [];
    final reg = _resolveSelectedNasne(regs);
    final currentTarget =
        _physicalChannels.isNotEmpty &&
            _selectedChannelIndex < _physicalChannels.length
        ? _physicalChannels[_selectedChannelIndex]
        : null;
    final isActive = _monitorState.isActive;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final isCompactViewport = viewportHeight < 640;
    final hasMultiNasne = regs.length > 1;
    final chartHeight = isCompactViewport
        ? (hasMultiNasne ? 92.0 : 112.0)
        : 168.0;

    return PopScope(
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
                              label: Text(item.friendlyName),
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
                                    ? Colors.amberAccent
                                    : null,
                                side: _beepEnabled
                                    ? const BorderSide(
                                        color: Colors.amberAccent,
                                      )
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
                                isActive
                                    ? Icons.stop_circle_outlined
                                    : Icons.play_arrow,
                                size: isCompactViewport ? 18 : 20,
                              ),
                              label: Text(isActive ? '計測を停止' : '計測を再開'),
                            ),
                          ],
                        ),
                      ],
                    ),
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
                      AntennaSignalPanel(
                        state: _monitorState,
                        compact: isCompactViewport,
                        chartHeight: chartHeight,
                        channelSubtitle:
                            currentTarget != null &&
                                currentTarget.serviceNames.isNotEmpty
                            ? currentTarget.serviceNames.first
                            : null,
                      ),
                    ],
                    SizedBox(height: isCompactViewport ? 6 : 12),
                    Text(
                      '※ 計測中は nasne のチューナーを 1 基使用します。戻る・ホーム画面へ戻ると自動で解放します（放置時は 5 分で自動停止）。',
                      key: const ValueKey('antenna_monitor_footer_note'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: isCompactViewport ? 11 : null,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
