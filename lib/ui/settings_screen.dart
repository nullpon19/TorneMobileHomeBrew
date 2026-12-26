/// Settings screen (plan 5.6 item 4): registration management only —
/// SSDP discovery, manual address registration (both verified by
/// PINVerify through the RegistrationService), re-verification, and
/// unregistration. Device settings themselves are out of the v1
/// scope (plan 1.2).
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/debug_log.dart';
import '../app/log_export.dart';
import '../app/log_folder.dart';
import '../app/log_share.dart';
import '../app/nasne_health_monitor_controller.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../app/store_directory.dart';
import '../app/ui_control_mode.dart';
import '../core/core.dart';
import 'antenna_monitor_screen.dart';
import 'app_icon_screen.dart';
import 'app_typography.dart';
import 'dlna_browser_view.dart';
import 'dtcp_credential_screen.dart';
import 'epg_hidden_genres_screen.dart';
import 'error_messages.dart';
import 'format.dart';
import 'jikkyo_settings_screen.dart';
import 'live_chase_policy.dart';
import 'nasne_monitor_settings_screen.dart';
import 'nasne_speed_test_screen.dart';
import 'player_cache_policy.dart';
import 'player_deinterlace_policy.dart';
import 'subtitle_settings_screen.dart';
import 'widgets.dart';

/// nasne Web API `bitrateInfo` value for standard / quality-priority mode
/// (`BITRATE_STANDARD` in nasne HOME).
const int nasneMobileBitrateQualityPriority = 0;

/// nasne Web API `bitrateInfo` value for high-speed / lower-bitrate mode
/// (`BITRATE_HIGHSPEED` in nasne HOME).
const int nasneMobileBitrateSpeedPriority = 1;

/// Returns the short UI label for a nasne mobile viewing mode value.
String mobileBitrateShortLabel(int mode) => switch (mode) {
  nasneMobileBitrateQualityPriority => '画質優先',
  nasneMobileBitrateSpeedPriority => '速度優先',
  _ => 'モード $mode',
};

/// Returns the descriptive subtitle for a nasne mobile viewing mode value.
String mobileBitrateDescription(int mode) => switch (mode) {
  nasneMobileBitrateQualityPriority =>
    '現在: 画質優先（標準・設定変更後に新しく録画する番組から反映）',
  nasneMobileBitrateSpeedPriority =>
    '現在: 速度優先（低ビットレート・設定変更後に新しく録画する番組から反映）',
  _ => '現在: モード $mode',
};

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _searching = false;
  List<NasneDevice>? _found;
  String? _searchError;
  bool _registering = false;
  bool _sharingLogs = false;
  bool _openingLogFolder = false;
  bool _exportingLogs = false;
  final _manualHost = TextEditingController();
  final _deviceFilter = TextEditingController();
  String _deviceFilterQuery = '';

  @override
  void dispose() {
    _manualHost.dispose();
    _deviceFilter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final registrations = ref.watch(registrationsProvider);
    final selected = ref.watch(selectedRegistrationProvider);
    final displayNames = ref.watch(nasneDisplayNamesProvider);
    final debugSettings = ref.watch(debugSettingsProvider);
    final storeDir = ref.watch(storeDirectoryProvider);
    final recordedBufferSeconds = ref.watch(recordedBufferSecondsProvider);
    final recordedPreBufferWaitSeconds = ref.watch(
      recordedPreBufferWaitSecondsProvider,
    );
    final liveBufferSeconds = ref.watch(liveBufferSecondsProvider);
    final mobileBitrateAsync = selected != null
        ? ref.watch(mobileBitrateProvider(selected))
        : null;
    final chaseRetentionPolicy = ref.watch(
      chaseRecordingRetentionPolicyProvider,
    );
    final videoHwdecMode = ref.watch(videoHwdecModeProvider);
    final deinterlaceMode = ref.watch(deinterlaceModeProvider);
    final startupTab = ref.watch(startupTabPreferenceProvider);
    final autoPipOnBackground = ref.watch(autoPipOnBackgroundProvider);
    final bgIdleReleaseMinutes = ref.watch(backgroundIdleReleaseMinutesProvider);
    final isTorneUi = ref.watch(appUiStyleProvider).isTorne;
    final dlnaServers = ref.watch(dlnaServersProvider);
    return AppGothicScope(
      child: Scaffold(
        appBar: AppBar(title: const Text('設定')),
        body: ListView(
        scrollCacheExtent: ref.watch(uiControlModeProvider).isTv
            ? const ScrollCacheExtent.pixels(2000)
            : null,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          _sectionTitle(context, '登録済み nasne'),
          registrations.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(userMessageForError(e)),
            ),
            data: (list) {
              final visible = filterRegistrations(
                list,
                displayNames,
                _deviceFilterQuery,
              );
              return Column(
                children: [
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('登録済みの nasne はありません。下の「探す」か手動登録で追加してください。'),
                    ),
                  if (list.length > 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: FireTvTextInputField(
                        controller: _deviceFilter,
                        labelText: '登録済み nasne を絞り込む',
                        hintText: '表示名・機器名・アドレス',
                        dialogTitle: '登録済み nasne を絞り込む',
                        prefixIcon: Icons.filter_alt_outlined,
                        showClearButton: true,
                        onChanged: (value) =>
                            setState(() => _deviceFilterQuery = value),
                      ),
                    ),
                  if (list.isNotEmpty && visible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('絞り込みに合う nasne はありません。'),
                    ),
                  for (final reg in visible)
                    () {
                      final displayName = resolveNasneDisplayName(
                        reg,
                        displayNames,
                      );
                      final hasCustomName = displayName != reg.friendlyName;
                      return ListTile(
                        leading: Icon(
                          selected?.host == reg.host
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                        ),
                        title: Text(displayName),
                        subtitle: Text(
                          hasCustomName
                              ? '${reg.friendlyName} ・ ${reg.host}\nMAC ${maskMac(reg.macAddr)}'
                              : '${reg.host}\nMAC ${maskMac(reg.macAddr)}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _showRegistrationActions(
                          reg,
                          isSelected: selected?.host == reg.host,
                        ),
                      );
                    }(),
                ],
              );
            },
          ),
          const Divider(),
          _sectionTitle(context, 'nasne を探す'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilledButton.icon(
                  onPressed: _searching ? null : _discover,
                  icon: const Icon(Icons.search),
                  label: Text(_searching ? '検索中…' : 'LAN 内の nasne を探す'),
                ),
                if (_searchError != null) ...[
                  const SizedBox(height: 8),
                  Text(_searchError!),
                  const SizedBox(height: 12),
                  const DiscoveryChecklist(),
                ],
                if (_found != null) ...[
                  const SizedBox(height: 8),
                  if (_found!.isEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('見つかりませんでした。'),
                        const SizedBox(height: 12),
                        const DiscoveryChecklist(),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: _searching ? null : _discover,
                          child: const Text('もう一度探す'),
                        ),
                        const SizedBox(height: 8),
                        const Text('それでも見つからない場合は、下の手動登録も使えます。'),
                      ],
                    )
                  else
                    for (final device in _found!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tv_outlined),
                        title: Text(device.friendlyName),
                        subtitle: Text(device.host),
                        trailing: FilledButton.tonal(
                          onPressed: _registering
                              ? null
                              : () => _registerDevice(device),
                          child: const Text('登録'),
                        ),
                      ),
                ],
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, '手動登録'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FireTvTextInputField(
                  controller: _manualHost,
                  labelText: 'IP アドレス / ホスト名',
                  hintText: '192.168.11.129',
                  dialogTitle: 'IP アドレス / ホスト名',
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _registering ? null : _registerManual,
                  icon: const Icon(Icons.add),
                  label: const Text('登録'),
                ),
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, '表示'),
          if (ref.watch(uiControlModeProvider).isTv)
            SwitchListTile(
              title: const Text('ダークモード'),
              subtitle: const Text('暗い背景のダークテーマに切り替えます'),
              value: ref.watch(nightModeProvider),
              onChanged: (value) =>
                  ref.read(nightModeProvider.notifier).set(value),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '外観テーマ',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<AppThemePreference>(
                    segments: const [
                      ButtonSegment(
                        value: AppThemePreference.system,
                        label: Text('自動'),
                      ),
                      ButtonSegment(
                        value: AppThemePreference.light,
                        label: Text('ライト'),
                      ),
                      ButtonSegment(
                        value: AppThemePreference.dark,
                        label: Text('ダーク'),
                      ),
                    ],
                    selected: {ref.watch(appThemePreferenceProvider)},
                    onSelectionChanged: (selection) => ref
                        .read(appThemePreferenceProvider.notifier)
                        .set(selection.first),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '「自動」はデバイスの外観設定に合わせてライト／ダークを切り替えます。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ListTile(
            title: const Text('起動時に開く画面'),
            subtitle: Text(
              '現在: ${startupTab.label}（次回起動時から反映されます）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  startupTab.label,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickStartupTab(startupTab),
          ),
          const Divider(),
          _sectionTitle(context, '番組表'),
          SwitchListTile(
            title: const Text('サブチャンネルを表示'),
            subtitle: const Text('番組表にサブチャンネル (2 / 3 チャンネル) を含めます'),
            value: ref.watch(showSubchannelsProvider),
            onChanged: (value) =>
                ref.read(showSubchannelsProvider.notifier).set(value),
          ),
          ListTile(
            title: const Text('見ないジャンル'),
            subtitle: const Text('選んだジャンルの番組は番組表で空白表示になります'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const EpgHiddenGenresScreen(),
              ),
            ),
          ),
          if (!isTorneUi)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '録画予約済みの表示',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<EpgReservedStyle>(
                    segments: const [
                      ButtonSegment(
                        value: EpgReservedStyle.fill,
                        label: Text('赤塗りつぶし'),
                      ),
                      ButtonSegment(
                        value: EpgReservedStyle.border,
                        label: Text('赤枠'),
                      ),
                    ],
                    selected: {ref.watch(epgReservedStyleProvider)},
                    onSelectionChanged: (selection) => ref
                        .read(epgReservedStyleProvider.notifier)
                        .set(selection.first),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '番組表で録画予約が入っている番組を目立たせる表示スタイルを選びます。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          const Divider(),
          _sectionTitle(context, '録画・予約'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'デフォルト録画画質',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(
                      value: recordingQualityDr,
                      label: Text('DR'),
                    ),
                    ButtonSegment(
                      value: recordingQualityX3,
                      label: Text('3倍'),
                    ),
                  ],
                  selected: {ref.watch(defaultRecordingQualityProvider)},
                  onSelectionChanged: (selection) => ref
                      .read(defaultRecordingQualityProvider.notifier)
                      .set(selection.first),
                ),
                const SizedBox(height: 6),
                Text(
                  '新規予約・番組表からの予約・Live 視聴中の即時録画で使われる既定の録画画質です。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, '再生'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'デフォルト再生画質',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                SegmentedButton<PlaybackQuality>(
                  segments: const [
                    ButtonSegment(value: PlaybackQuality.dr, label: Text('DR')),
                    ButtonSegment(value: PlaybackQuality.x3, label: Text('3倍')),
                    ButtonSegment(
                      value: PlaybackQuality.mobile,
                      label: Text('モバイル'),
                    ),
                  ],
                  selected: {ref.watch(playbackQualityChoiceProvider)},
                  onSelectionChanged: (selection) => ref
                      .read(playbackQualityChoiceProvider.notifier)
                      .set(selection.first),
                ),
                const SizedBox(height: 6),
                Text(
                  'TV 視聴・録画再生の既定画質です。番組・録画に該当画質がない場合は近い画質へ自動でフォールバックします。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            title: const Text('Live のバッファ時間（遅延再生）'),
            subtitle: Text(
              '設定: ${formatBufferDurationLabel(liveBufferSeconds)} '
              '（開始前に設定秒数分を蓄積して途切れを防ぎます。'
              '15秒以上では副音声切替が効きにくくなる場合があります）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatBufferDurationLabel(liveBufferSeconds),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickBufferDuration(
              title: 'Live のバッファ時間（遅延再生）',
              description:
                  '再生開始前に指定時間分を貯めてから流し、トンネルや短い圏外での途切れを防ぎます。',
              live: true,
              options: liveBufferOptionsSeconds,
              current: liveBufferSeconds,
              onSelected: (value) =>
                  ref.read(liveBufferSecondsProvider.notifier).set(value),
            ),
          ),
          ListTile(
            title: const Text('録画のバッファ時間（先読み）'),
            subtitle: Text(
              '設定: ${formatBufferDurationLabel(recordedBufferSeconds)} '
              '（1分以上は内蔵ストレージ一時キャッシュを使用・最大60分）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatBufferDurationLabel(recordedBufferSeconds),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickBufferDuration(
              title: '録画のバッファ時間（先読み）',
              description:
                  '再生をすぐ始めつつ、裏で設定時間分まで先読みします（1分以上はストレージ一時保存、最低1GB空き残存・元画質基準）。',
              live: false,
              options: recordedBufferOptionsSeconds,
              current: recordedBufferSeconds,
              onSelected: (value) =>
                  ref.read(recordedBufferSecondsProvider.notifier).set(value),
            ),
          ),
          ListTile(
            title: const Text('録画の再生前バッファ待ち（低速回線向け）'),
            subtitle: Text(
              recordedBufferSeconds == 0
                  ? '設定: ${formatRecordedPreBufferWaitLabel(recordedPreBufferWaitSeconds)}（※録画バッファ標準 0秒のため無効）'
                  : '設定: ${formatRecordedPreBufferWaitLabel(recordedPreBufferWaitSeconds)}（1Mbps以下では 1分〜3分 推奨）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatRecordedPreBufferWaitLabel(
                    recordedPreBufferWaitSeconds,
                  ),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickRecordedPreBufferWait(
              recordedPreBufferWaitSeconds,
              recordedBufferSeconds,
            ),
          ),
          if (selected != null)
            ListTile(
              title: const Text('nasne モバイル視聴モード（本体設定）'),
              subtitle: Text(
                mobileBitrateAsync!.when(
                  data: mobileBitrateDescription,
                  loading: () => '読み込み中…',
                  error: (_, _) => '取得できませんでした（タップで再試行／設定）',
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    mobileBitrateAsync.when(
                      data: mobileBitrateShortLabel,
                      loading: () => '確認中',
                      error: (_, _) => '未取得',
                    ),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () =>
                  _pickMobileBitrate(selected, mobileBitrateAsync.value),
            ),
          ListTile(
            title: const Text('録画タイムシフト終了時の録画の扱い'),
            subtitle: Text(
              '設定: ${chaseRetentionPolicy.label}'
              '（${chaseRetentionPolicy.description}）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  chaseRetentionPolicy.shortLabel,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickChaseRetentionPolicy(chaseRetentionPolicy),
          ),
          ListTile(
            title: const Text('映像デコード方式'),
            subtitle: Text(
              '${videoHwdecModeShortLabel(videoHwdecMode)} '
              '（${videoHwdecModeDescription(videoHwdecMode)}）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  videoHwdecModeShortLabel(videoHwdecMode),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickVideoHwdecMode(videoHwdecMode),
          ),
          ListTile(
            key: const ValueKey('settings_deinterlace_tile'),
            title: const Text('インターレース解除'),
            subtitle: Text(deinterlaceMode.description),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  deinterlaceMode.shortLabel,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => _pickDeinterlaceMode(deinterlaceMode),
          ),
          ListTile(
            title: const Text('字幕表示設定'),
            subtitle: Text(ref.watch(subtitleSettingsProvider).summaryLabel),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const SubtitleSettingsScreen(),
              ),
            ),
          ),
          ListTile(
            title: const Text('ニコニコ実況設定'),
            subtitle: Text(
              '${ref.watch(jikkyoEnabledProvider) ? '既定ON' : '既定OFF'} / '
              '${ref.watch(jikkyoSettingsProvider).summaryLabel}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const JikkyoSettingsScreen(),
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('まとめフォルダの次話を自動連続再生'),
            subtitle: const Text(
              '録画終了 15 秒前から次話案内を表示し、話数順／放送順で自動再生します（再放送は別レーン）',
            ),
            value: ref.watch(autoPlayNextEpisodeProvider),
            onChanged: (value) =>
                ref.read(autoPlayNextEpisodeProvider.notifier).set(value),
          ),
          SwitchListTile(
            key: const ValueKey('settings_auto_pip_switch'),
            title: const Text('別アプリ切替時に自動でピクチャ イン ピクチャ'),
            subtitle: Text(
              Platform.isIOS
                  ? 'Android 対応機能です（iOS/iPadOS は再生画面の PiP ボタンから手動起動し、別アプリ切替時は一時停止＋通知で案内します）'
                  : '視聴中にホーム画面や別アプリへ移動した際、自動で小窓再生（PiP）へ移行します（対応端末のみ）',
            ),
            value: autoPipOnBackground,
            onChanged: (value) =>
                ref.read(autoPipOnBackgroundProvider.notifier).set(value),
          ),
          ListTile(
            key: const ValueKey('settings_bg_idle_release_tile'),
            title: const Text('バックグラウンド一時停止の自動解放'),
            subtitle: Text(
              '設定: ${formatBackgroundIdleReleaseLabel(bgIdleReleaseMinutes)}'
              '（PiP 以外のバックグラウンド一時停止が続いた際、nasne のチューナー接続を自動解放します）',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatBackgroundIdleReleaseLabel(bgIdleReleaseMinutes),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () =>
                _pickBackgroundIdleReleaseMinutes(bgIdleReleaseMinutes),
          ),
          if (isTorneUi) ...[
            const Divider(),
            _sectionTitle(context, '録画済み'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'サムネイル表示形状',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<TitleThumbShape>(
                    segments: const [
                      ButtonSegment(
                        value: TitleThumbShape.circle,
                        label: Text('丸型 (t○rne風)'),
                      ),
                      ButtonSegment(
                        value: TitleThumbShape.rect,
                        label: Text('四角 (16:9)'),
                      ),
                    ],
                    selected: {ref.watch(titleThumbShapeProvider)},
                    onSelectionChanged: (selection) => ref
                        .read(titleThumbShapeProvider.notifier)
                        .set(selection.first),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '録画済み一覧での番組サムネイルの枠形状を切り替えます。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
          if (selected != null) ...[
            const Divider(),
            _sectionTitle(context, '診断・監視'),
            ListTile(
              key: const ValueKey('settings_antenna_monitor_tile'),
              title: const Text('アンテナ受信レベル確認（簡易 / Pro モード）'),
              subtitle: Text(
                '${selected.friendlyName} の地デジ・BS・CS 受信レベル・推定 dBμV・BER・一括スキャンを確認します',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      AntennaMonitorScreen(initialHost: selected.host),
                ),
              ),
            ),
            ListTile(
              key: const ValueKey('settings_speed_test_tile'),
              title: const Text('nasne スピードテスト（回線速度・応答時間）'),
              subtitle: Text(
                '${selected.friendlyName} との応答速度（RTT / ジッター）と実効ダウンロード速度を計測します',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      NasneSpeedTestScreen(initialHost: selected.host),
                ),
              ),
            ),
            if (!ref.watch(isAndroidTvProvider) &&
                !ref.watch(uiControlModeProvider).isTv)
              ListTile(
                key: const ValueKey('settings_health_monitor_tile'),
                title: const Text('nasne 定期監視・通知'),
                subtitle: Text(
                  ref.watch(nasneHealthMonitorProvider).config.enabled
                      ? '有効（${ref.watch(nasneHealthMonitorProvider).config.intervalMinutes}分間隔）'
                      : '切断検知や空き時間スポット電波チェックの定期通知を設定します',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const NasneMonitorSettingsScreen(),
                  ),
                ),
              ),
          ],
          if (Platform.isAndroid || Platform.isIOS)
            const TailscaleLaunchTile(),
          const Divider(),
          _sectionTitle(context, '録画再生 (DTCP-IP)'),
          ListTile(
            title: const Text('DTCP-IP 資格情報'),
            subtitle: Text(
              ref
                  .watch(credentialSummaryProvider)
                  .when(
                    data: (summary) =>
                        summary == null ? '未インポート (再生には資格情報が必要です)' : 'インポート済み',
                    loading: () => '確認中…',
                    error: (_, _) => '読み込みエラー',
                  ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const DtcpCredentialScreen(),
              ),
            ),
          ),
          ListTile(
            title: const Text('汎用 DLNA / DTCP-IP レコーダー'),
            subtitle: Text(
              dlnaServers.isEmpty
                  ? '未登録（自宅 LAN 内の他社レコーダーを追加・視聴）'
                  : '${dlnaServers.length}台登録済み（${dlnaServers.map((s) => s.friendlyName).join('、')}）',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const DlnaServerSettingsScreen(),
              ),
            ),
          ),
          const Divider(),
          _sectionTitle(context, '操作'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '操作モード（自動判定: ${ref.watch(defaultTargetUiControlModeProvider).label}）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                SegmentedButton<UiControlModePreference>(
                  segments: const [
                    ButtonSegment(
                      value: UiControlModePreference.auto,
                      label: Text('自動'),
                    ),
                    ButtonSegment(
                      value: UiControlModePreference.tv,
                      label: Text('TV'),
                    ),
                    ButtonSegment(
                      value: UiControlModePreference.touch,
                      label: Text('タッチ'),
                    ),
                    ButtonSegment(
                      value: UiControlModePreference.desktop,
                      label: Text('PC'),
                    ),
                  ],
                  selected: {ref.watch(uiControlModePreferenceProvider)},
                  onSelectionChanged: (selection) => ref
                      .read(uiControlModePreferenceProvider.notifier)
                      .set(selection.first),
                ),
                const SizedBox(height: 6),
                Text(
                  '現在の有効モード: ${ref.watch(uiControlModeProvider).label}'
                  '（再生画面のホバー/タップ操作や入力欄の挙動を切り替えます）。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, 'デバッグ'),
          SwitchListTile(
            title: const Text('デバッグモード'),
            subtitle: const Text(
              '診断ログを端末内のファイルに保存します (ステージ遷移・応答コード・所要時間のみ。'
              '資格情報やセッション鍵は記録されません)',
            ),
            value: debugSettings.master,
            onChanged: (value) =>
                ref.read(debugSettingsProvider.notifier).setMaster(value),
          ),
          if (debugSettings.master) ...[
            for (final category in DiagCategory.values)
              SwitchListTile(
                title: Text(diagCategoryLabel(category)),
                value: debugSettings.categories.contains(category),
                onChanged: (value) => ref
                    .read(debugSettingsProvider.notifier)
                    .setCategory(category, value),
              ),
            if (storeDir != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '保存先: ${storeDir.path}/debug_logs/',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
          // Sharing stays available with the master switch off:
          // the logs that matter are usually already recorded by
          // the time the user comes here to send them (plan 46).
          // Desktop has no share sheet to send them through;
          // there the same slot opens the log folder in the file
          // manager instead (plan 71).
          if (storeDir != null)
            if (isDesktopStorePlatform)
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('ログフォルダを開く'),
                subtitle: const Text('保存済みの診断ログのフォルダをファイルマネージャで開きます'),
                enabled: !_openingLogFolder,
                onTap: _openingLogFolder ? null : _openLogFolder,
              )
            else
              Builder(
                builder: (tileContext) => ListTile(
                  leading: const Icon(Icons.share),
                  title: const Text('デバッグログを共有'),
                  subtitle: const Text(
                    '保存済みの診断ログを共有シートで送ります（最新のログだけ、または全件を選べます）',
                  ),
                  enabled: !_sharingLogs,
                  onTap: _sharingLogs
                      ? null
                      : () => _chooseShareDebugLogs(tileContext),
                ),
              ),
          if (storeDir != null && Platform.isAndroid)
            ListTile(
              leading: const Icon(Icons.save_alt),
              title: const Text('デバッグログを Downloads に書き出す'),
              subtitle: const Text(
                '保存済みの診断ログを Downloads/tmhb-log フォルダに書き出します',
              ),
              enabled: !_exportingLogs,
              onTap: _exportingLogs ? null : _exportDebugLogs,
            ),
          const AppIconSetting(),
          const Divider(),
          Builder(
            builder: (footerContext) => Focus(
              onFocusChange: (hasFocus) {
                if (hasFocus) {
                  Scrollable.ensureVisible(
                    footerContext,
                    alignment: 1.0,
                    duration: const Duration(milliseconds: 180),
                  );
                }
              },
              child: Builder(
                builder: (ctx) {
                  final focused = Focus.of(ctx).hasFocus;
                  return Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    padding: const EdgeInsets.all(12),
                    decoration: focused
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Theme.of(ctx).colorScheme.primary,
                              width: 2,
                            ),
                          )
                        : null,
                    child: const Text(
                      '発見にはローカルネットワークへのアクセス許可が必要です (iOS では許可ダイアログが'
                      '表示される場合があります)。発見できない環境では手動登録を使ってください。\n\n'
                      'torne mobile HB 勝手版 $appVersionLabel\n'
                      'フォーク元: torne mobile HomeBrew (mar1mo-41414) — オリジナル版の開発に感謝いたします。',
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  /// Asks whether to share only the latest debug log or every retained log,
  /// capturing the tile's global rect before opening the dialog so iPad
  /// popovers keep a valid anchor.
  Future<void> _chooseShareDebugLogs(BuildContext tileContext) async {
    final sharer = ref.read(debugLogSharerProvider);
    if (sharer == null || _sharingLogs) return;
    Rect? origin;
    final renderObject = tileContext.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      origin = renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    final latestOnly = await showDialog<bool>(
      context: context,
      builder: (_) => const DebugLogShareChoiceDialog(),
    );
    if (latestOnly == null || !mounted) return;
    await _shareDebugLogs(origin, latestOnly: latestOnly);
  }

  /// Shares the recorded debug logs via the OS share sheet (plan 46).
  Future<void> _shareDebugLogs(Rect? origin, {bool latestOnly = false}) async {
    final sharer = ref.read(debugLogSharerProvider);
    if (sharer == null || _sharingLogs) return;
    setState(() => _sharingLogs = true);
    try {
      final outcome = await sharer.share(
        origin: origin,
        latestOnly: latestOnly,
      );
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log share: outcome=${outcome.name} latestOnly=$latestOnly',
      );
      if (!mounted) return;
      final message = switch (outcome) {
        DebugLogShareOutcome.noLogs => '共有できるログがありません',
        DebugLogShareOutcome.unsupported => 'このプラットフォームではログを共有できません',
        DebugLogShareOutcome.shared => null,
      };
      if (message != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ログの共有に失敗しました')));
    } finally {
      if (mounted) setState(() => _sharingLogs = false);
    }
  }

  /// Writes recorded debug logs into `Downloads/tmhb-log/` on Android / Fire TV.
  Future<void> _exportDebugLogs() async {
    final exporter = ref.read(debugLogDownloadsExporterProvider);
    if (exporter == null || _exportingLogs) return;
    setState(() => _exportingLogs = true);
    try {
      final result = await exporter.export();
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log export: outcome=${result.outcome.name} '
        'count=${result.fileCount} dir=${result.directoryPath}',
      );
      if (!mounted) return;
      final message = switch (result.outcome) {
        DebugLogExportOutcome.exported =>
          'Downloads の tmhb-log フォルダに ${result.fileCount} 件のログを書き出しました',
        DebugLogExportOutcome.noLogs => '書き出せるログがありません',
        DebugLogExportOutcome.unsupported => 'このプラットフォームではログを書き出せません',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      ref.read(diagLogProvider)(DiagCategory.ui, 'debug log export failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ログの書き出しに失敗しました')));
    } finally {
      if (mounted) setState(() => _exportingLogs = false);
    }
  }

  /// Opens the debug log folder in the desktop file manager
  /// (plan 71), the desktop counterpart of the share action.
  /// Failures are shown, not swallowed: a tap that silently does
  /// nothing is exactly how the picker failure in plan 69
  /// presented itself.
  Future<void> _openLogFolder() async {
    final opener = ref.read(debugLogFolderOpenerProvider);
    if (opener == null || _openingLogFolder) return;
    setState(() => _openingLogFolder = true);
    try {
      final outcome = await opener.open();
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log folder open: outcome=${outcome.name}',
      );
      if (!mounted) return;
      if (outcome == DebugLogFolderOpenOutcome.unsupported) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('このプラットフォームではログフォルダを開けません')),
        );
      }
    } catch (e) {
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log folder open failed: $e',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ログフォルダを開けませんでした')));
    } finally {
      if (mounted) setState(() => _openingLogFolder = false);
    }
  }

  Future<void> _discover() async {
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final found = await ref.read(discoveryServiceProvider).discover();
      if (!mounted) return;
      setState(() {
        _found = found;
      });
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() {
        _searchError = userMessageForError(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searchError = userMessageForError(e);
      });
    } finally {
      if (mounted && _searching) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _registerDevice(NasneDevice device) async {
    setState(() => _registering = true);
    try {
      final registration = await ref
          .read(registrationServiceProvider)
          .register(device);
      await ref.read(registrationsProvider.notifier).add(registration);
      await ref.read(selectedHostProvider.notifier).select(registration.host);
      if (!mounted) return;
      showSnack(context, '登録しました: ${registration.host}');
    } on NasneError catch (e) {
      if (!mounted) return;
      showSnack(context, userMessageForError(e));
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  Future<void> _registerManual() async {
    FocusScope.of(context).unfocus();
    var host = _manualHost.text.trim();
    if (host.contains('://')) {
      final parsed = Uri.tryParse(host);
      if (parsed != null && parsed.host.isNotEmpty) {
        host = parsed.host;
      }
    }
    host = host.replaceAll(RegExp(r'/+$'), '').trim();
    if (host.isEmpty) {
      showSnack(context, 'アドレスを入力してください');
      return;
    }
    final Uri describeUri;
    try {
      describeUri = Uri(scheme: 'http', host: host, port: 58888, path: '/');
      if (describeUri.host.isEmpty) {
        throw const FormatException('empty host');
      }
    } catch (_) {
      showSnack(context, 'アドレスの形式が正しくありません');
      return;
    }
    setState(() => _registering = true);
    NasneDevice? device;
    try {
      device = await ref.read(discoveryServiceProvider).describe(describeUri);
    } catch (_) {
      // The description may be unreachable while the device itself is
      // fine; registration re-verifies against the device directly.
      try {
        device = NasneDevice.direct(host);
      } catch (e) {
        if (mounted) {
          setState(() => _registering = false);
          showSnack(context, userMessageForError(e));
        }
        return;
      }
    }
    if (!mounted) return;
    await _registerDevice(device);
  }

  Future<void> _pickBufferDuration({
    required String title,
    required String description,
    required bool live,
    required List<int> options,
    required int current,
    required Future<void> Function(int value) onSelected,
  }) async {
    final availableBytes = await ref
        .read(fireTvHelperProvider)
        .getCacheAvailableBytes();
    if (!mounted) return;
    final evals = evaluateBufferOptions(
      options: options,
      live: live,
      availableDiskBytes: availableBytes,
    );
    BufferOptionEvaluation? currentEval;
    for (final e in evals) {
      if (e.seconds == current) {
        currentEval = e;
        break;
      }
    }
    int autofocusTarget = current;
    if (currentEval == null || !currentEval.selectable) {
      BufferOptionEvaluation? fallback;
      for (final e in evals) {
        if (e.isRecommended && e.selectable) {
          fallback = e;
          break;
        }
      }
      fallback ??= evals.cast<BufferOptionEvaluation?>().firstWhere(
        (e) => e!.selectable,
        orElse: () => null,
      );
      if (fallback != null) {
        autofocusTarget = fallback.seconds;
      }
    }

    final chosen = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: Text(title),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    description,
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                  if (availableBytes != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '端末の空き容量: ${formatStorageBytes(availableBytes)}'
                      '（安全のため 1.0 GB 以上を残します・元画質基準）',
                      style: Theme.of(dialogContext).textTheme.bodySmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                  if (currentEval != null && !currentEval.selectable) ...[
                    const SizedBox(height: 4),
                    Text(
                      '現在の設定は空き容量不足のため再生時に自動縮小されます。安全な範囲を選択してください。',
                      style: Theme.of(dialogContext).textTheme.bodySmall
                          ?.copyWith(
                            color: Theme.of(dialogContext).colorScheme.error,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            for (final e in evals)
              _BufferOptionTile(
                label: formatBufferDurationLabel(e.seconds),
                selected: e.seconds == current,
                autofocus: e.seconds == autofocusTarget,
                enabled: e.selectable,
                isRecommended: e.isRecommended,
                badge: e.isRecommended ? 'おすすめ' : null,
                detailText: availableBytes == null
                    ? null
                    : (!e.selectable
                          ? '${formatStorageBytes(e.estimatedDiskBytes)} ・ 容量不足'
                          : (e.estimatedDiskBytes > 0
                                ? '約 ${formatStorageBytes(e.estimatedDiskBytes)}'
                                : null)),
                onTap: () => Navigator.of(dialogContext).pop(e.seconds),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) {
      await onSelected(chosen);
    }
  }

  Future<void> _pickRecordedPreBufferWait(
    int currentWait,
    int currentRecordedBuffer,
  ) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: const Text('録画の再生前バッファ待ち'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                '再生開始前にどれだけ先読みバッファを貯めてから流し始めるか選びます。'
                '1Mbps以下のモバイル回線では「1分」〜「3分」にすると途中で止まりにくくなります。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            for (final sec in recordedPreBufferWaitOptionsSeconds)
              _BufferOptionTile(
                label: formatRecordedPreBufferWaitLabel(sec),
                selected: sec == currentWait,
                autofocus: sec == currentWait,
                isRecommended: sec == 60 || sec == 180,
                badge: sec == 60 ? '低速推奨' : null,
                onTap: () => Navigator.of(dialogContext).pop(sec),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await ref.read(recordedPreBufferWaitSecondsProvider.notifier).set(chosen);
    if (currentRecordedBuffer < chosen) {
      final minBuffer = recordedBufferOptionsSeconds.firstWhere(
        (b) => b >= chosen,
        orElse: () => recordedBufferOptionsSeconds.last,
      );
      await ref.read(recordedBufferSecondsProvider.notifier).set(minBuffer);
    }
  }

  Future<void> _pickMobileBitrate(
    RegisteredNasne reg,
    int? currentMode,
  ) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: Text('${reg.friendlyName} のモバイル視聴モード'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'nasne 本体のモバイル視聴モードを切り替えます。'
                '設定変更後に新しく録画する番組のモバイル用データから反映されます'
                '（既存の録画済み番組や LIVE 配信の最低ビットレートには影響しません）。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            _BufferOptionTile(
              label: '速度優先（低ビットレート）',
              subtitleText: '低速・不安定なモバイル回線向け（通信量も抑えます）',
              selected: currentMode == nasneMobileBitrateSpeedPriority,
              autofocus: currentMode != nasneMobileBitrateQualityPriority,
              isRecommended: true,
              badge: '低速推奨',
              onTap: () => Navigator.of(
                dialogContext,
              ).pop(nasneMobileBitrateSpeedPriority),
            ),
            _BufferOptionTile(
              label: '画質優先（標準）',
              subtitleText: '宅内 Wi-Fi や高速回線向け（nasne 初期設定）',
              selected: currentMode == nasneMobileBitrateQualityPriority,
              autofocus: currentMode == nasneMobileBitrateQualityPriority,
              onTap: () => Navigator.of(
                dialogContext,
              ).pop(nasneMobileBitrateQualityPriority),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    try {
      await ref
          .read(deviceServicesProvider(reg))
          .settings
          .setMobileBitrate(chosen);
      ref.invalidate(mobileBitrateProvider(reg));
      if (!mounted) return;
      showSnack(
        context,
        'nasne のモバイル視聴モードを「${mobileBitrateShortLabel(chosen)}」に変更しました',
      );
    } catch (e) {
      if (!mounted) return;
      showSnack(context, userMessageForError(e));
    }
  }

  Future<void> _pickChaseRetentionPolicy(
    ChaseRecordingRetentionPolicy current,
  ) async {
    final chosen = await showDialog<ChaseRecordingRetentionPolicy>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: const Text('録画タイムシフト終了時の録画の扱い'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                '視聴中に「録画タイムシフト」へ切り替えて自動録画した番組を、終了やチャンネル切替時にどう扱うか選びます。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            for (final policy in ChaseRecordingRetentionPolicy.values)
              _BufferOptionTile(
                label: policy.label,
                subtitleText: policy.description,
                isRecommended: policy == ChaseRecordingRetentionPolicy.ask,
                badge: policy == ChaseRecordingRetentionPolicy.ask ? '既定' : null,
                selected: policy == current,
                autofocus: policy == current,
                onTap: () => Navigator.of(dialogContext).pop(policy),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) {
      await ref.read(chaseRecordingRetentionPolicyProvider.notifier).set(chosen);
    }
  }

  Future<void> _pickVideoHwdecMode(VideoHwdecMode current) async {
    final chosen = await showDialog<VideoHwdecMode>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: const Text('映像デコード方式'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Fire TV 第1世代などで元画質 (DR) が黒画面のまま進まない場合に切り替えます。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            for (final mode in VideoHwdecMode.values)
              _BufferOptionTile(
                label: videoHwdecModeLabel(mode),
                subtitleText: videoHwdecModeDescription(mode),
                selected: mode == current,
                autofocus: mode == current,
                onTap: () => Navigator.of(dialogContext).pop(mode),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) {
      await ref.read(videoHwdecModeProvider.notifier).set(chosen);
    }
  }

  Future<void> _pickDeinterlaceMode(DeinterlaceMode current) async {
    final chosen = await showDialog<DeinterlaceMode>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: const Text('インターレース解除'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                '変更は次回の再生から反映されます。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            for (final mode in DeinterlaceMode.values)
              _BufferOptionTile(
                label: mode.shortLabel,
                subtitleText: mode.description,
                selected: mode == current,
                autofocus: mode == current,
                onTap: () => Navigator.of(dialogContext).pop(mode),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) {
      await ref.read(deinterlaceModeProvider.notifier).set(chosen);
    }
  }

  Future<void> _pickStartupTab(StartupTabPreference current) async {
    final chosen = await showDialog<StartupTabPreference>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: const Text('起動時に開く画面'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'アプリを起動した直後に最初に表示する画面を選びます（次回起動時から反映されます）。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            for (final option in StartupTabPreference.values)
              _BufferOptionTile(
                label: option.label,
                isRecommended: option == StartupTabPreference.home,
                badge: option == StartupTabPreference.home ? '標準' : null,
                selected: option == current,
                autofocus: option == current,
                onTap: () => Navigator.of(dialogContext).pop(option),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) {
      await ref.read(startupTabPreferenceProvider.notifier).set(chosen);
    }
  }

  Future<void> _pickBackgroundIdleReleaseMinutes(int current) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: SimpleDialog(
          title: const Text('バックグラウンド一時停止の自動解放'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'PiP を使わず別アプリへ切り替えて一時停止したまま放置したとき、自動で nasne の接続を解放するまでの時間を選びます。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            for (final minutes in backgroundIdleReleaseMinuteChoices)
              _BufferOptionTile(
                label: formatBackgroundIdleReleaseLabel(minutes),
                isRecommended: minutes == 3,
                badge: minutes == 3 ? '標準' : null,
                selected: minutes == current,
                autofocus: minutes == current,
                onTap: () => Navigator.of(dialogContext).pop(minutes),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) {
      await ref.read(backgroundIdleReleaseMinutesProvider.notifier).set(chosen);
    }
  }

  Future<void> _editDisplayName(RegisteredNasne reg) async {
    final current =
        ref.read(nasneDisplayNamesProvider)[nasneDisplayNameKey(reg)] ?? '';
    final controller = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: AlertDialog(
          title: const Text('表示名を変更'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'アプリ内での表示名を設定します。空欄にすると機器名（${reg.friendlyName}）に戻ります。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FireTvTextInputField(
                controller: controller,
                labelText: '表示名',
                hintText: reg.friendlyName,
                dialogTitle: '表示名',
                autofocus: true,
                showClearButton: true,
                onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('キャンセル'),
            ),
            if (current.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(''),
                child: const Text('初期値に戻す'),
              ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    await ref.read(nasneDisplayNamesProvider.notifier).setName(reg, result);
    if (!mounted) return;
    final normalized = normalizeNasneDisplayName(result);
    showSnack(
      context,
      normalized.isEmpty
          ? '表示名を機器名（${reg.friendlyName}）に戻しました'
          : '表示名を「$normalized」に変更しました',
    );
  }

  Future<void> _showRegistrationActions(
    RegisteredNasne reg, {
    required bool isSelected,
  }) async {
    final displayNames = ref.read(nasneDisplayNamesProvider);
    final title = resolveNasneDisplayName(reg, displayNames);
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AppGothicScope(
        child: AlertDialog(
          title: Text(title),
          contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isSelected)
                ListTile(
                  autofocus: true,
                  leading: const Icon(Icons.check_circle_outline),
                  title: const Text('この nasne を使う'),
                  onTap: () => Navigator.of(dialogContext).pop('select'),
                ),
              ListTile(
                autofocus: isSelected,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('表示名を変更'),
                onTap: () => Navigator.of(dialogContext).pop('rename'),
              ),
              ListTile(
                leading: const Icon(Icons.verified_outlined),
                title: const Text('登録を検証'),
                onTap: () => Navigator.of(dialogContext).pop('verify'),
              ),
              ListTile(
                leading: const Icon(Icons.open_in_browser),
                title: const Text('nasneHOME を開く'),
                onTap: () => Navigator.of(dialogContext).pop('home'),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('登録を解除'),
                onTap: () => Navigator.of(dialogContext).pop('remove'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('閉じる'),
            ),
          ],
        ),
      ),
    );
    if (action != null && mounted) {
      await _onRegistrationAction(action, reg);
    }
  }

  Future<void> _onRegistrationAction(String action, RegisteredNasne reg) async {
    switch (action) {
      case 'select':
        await ref.read(selectedHostProvider.notifier).select(reg.host);
      case 'rename':
        await _editDisplayName(reg);
      case 'verify':
        try {
          final ok = await ref.read(registrationServiceProvider).verify(reg);
          if (!mounted) return;
          showSnack(
            context,
            ok ? '検証 OK: ${reg.host}' : '検証に失敗しました: ${reg.host}',
          );
        } on NasneError catch (e) {
          if (!mounted) return;
          showSnack(context, userMessageForError(e));
        }
      case 'home':
        var opened = false;
        try {
          opened = await ref
              .read(externalBrowserOpenerProvider)
              .open(nasneHomeUrl(reg.host));
        } catch (_) {
          opened = false;
        }
        if (!mounted) return;
        if (!opened) {
          showSnack(context, 'ブラウザを開けませんでした');
        }
      case 'remove':
        final ok = await confirmDialog(
          context,
          title: '登録を解除',
          message: '${reg.friendlyName} (${reg.host}) の登録を解除しますか？',
          confirmLabel: '解除',
          useGothicFont: true,
        );
        if (!ok || !mounted) return;
        await ref.read(registrationsProvider.notifier).remove(reg.host);
        if (!mounted) return;
        if (ref.read(selectedHostProvider) == reg.host) {
          await ref.read(selectedHostProvider.notifier).select(null);
        }
        if (!mounted) return;
        showSnack(context, '登録を解除しました');
    }
  }
}

class _BufferOptionTile extends StatefulWidget {
  const _BufferOptionTile({
    required this.label,
    required this.selected,
    required this.autofocus,
    required this.onTap,
    this.subtitleText,
    this.badge,
    this.isRecommended = false,
    this.detailText,
    this.enabled = true,
  });

  final String label;
  final String? subtitleText;
  final String? badge;
  final bool isRecommended;
  final String? detailText;
  final bool enabled;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  @override
  State<_BufferOptionTile> createState() => _BufferOptionTileState();
}

class _BufferOptionTileState extends State<_BufferOptionTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final focusColor = isDark ? Colors.amberAccent : Colors.amber;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: InkWell(
        autofocus: widget.autofocus && widget.enabled,
        canRequestFocus: widget.enabled,
        borderRadius: BorderRadius.circular(8),
        onFocusChange: (focused) {
          if (_focused != focused) setState(() => _focused = focused);
        },
        onTap: widget.enabled ? widget.onTap : null,
        child: Opacity(
          opacity: widget.enabled ? 1.0 : 0.45,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _focused ? focusColor : Colors.transparent,
                width: 2.5,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(child: Text(widget.label)),
                          if (widget.badge != null) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: widget.isRecommended
                                    ? theme.colorScheme.primaryContainer
                                    : theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                widget.badge!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: widget.isRecommended
                                      ? theme.colorScheme.onPrimaryContainer
                                      : theme.colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (widget.subtitleText != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitleText!,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                if (widget.detailText != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    widget.detailText!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: widget.enabled
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-width 64dp choice dialog between sharing only the latest debug log
/// and sharing all retained logs.
class DebugLogShareChoiceDialog extends StatelessWidget {
  const DebugLogShareChoiceDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('デバッグログを共有'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 64,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('最新のログだけ共有', style: TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 64,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('すべてのログを共有', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Visibility rule for [TailscaleLaunchTile]: Android renders it only when
/// Tailscale is installed; iOS always renders it because `canOpenURL` can
/// read false under sideload hosts such as LiveContainer.
bool tailscaleLaunchTileVisible({
  required bool isAndroid,
  required bool isIOS,
  required bool tailscaleInstalled,
}) {
  if (isIOS) return true;
  if (isAndroid) return tailscaleInstalled;
  return false;
}

/// Settings tile that opens the Tailscale app on Android or iOS.
class TailscaleLaunchTile extends ConsumerWidget {
  const TailscaleLaunchTile({
    super.key,
    this.isAndroidOverride,
    this.isIOSOverride,
  });

  final bool? isAndroidOverride;
  final bool? isIOSOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(tailscaleAppInstalledProvider).value ?? false;
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    final isIOS = isIOSOverride ?? Platform.isIOS;
    if (!tailscaleLaunchTileVisible(
      isAndroid: isAndroid,
      isIOS: isIOS,
      tailscaleInstalled: installed,
    )) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(),
        ListTile(
          key: const ValueKey('settings_tailscale_launch_tile'),
          leading: const Icon(Icons.vpn_lock),
          title: const Text('Tailscale を開く'),
          subtitle: const Text('VPN 接続の切り替えや状態確認のため Tailscale アプリを開きます'),
          trailing: const Icon(Icons.open_in_new),
          onTap: () async {
            final platform = isIOS ? 'ios' : 'android';
            final diag = ref.read(diagLogProvider);
            diag(
              DiagCategory.tailscale,
              'tailscale launch start platform=$platform installed=$installed',
            );
            final helper = ref.read(fireTvHelperProvider);
            final launched = await helper.launchTailscale();
            diag(
              DiagCategory.tailscale,
              'tailscale launch done platform=$platform launched=$launched',
            );
            if (launched) {
              if (isAndroid) {
                ref
                    .read(tailscaleManualLaunchSignalProvider.notifier)
                    .notifyLaunched();
              }
              return;
            }
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Tailscale を開けませんでした。アプリがインストールされているか確認してください。'),
              ),
            );
          },
        ),
      ],
    );
  }
}
