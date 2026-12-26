/// Schedules screen (plan 5.6 item 2): the reservation list in
/// chronological order, with create / edit / delete and conflict
/// warnings (via the form). On wide layouts the detail opens in a
/// second pane; on narrow layouts it is a pushed page (plan 12.7).
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/providers.dart';
import '../app/recurring_schedule.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'app_typography.dart';
import 'auto_record_screen.dart';
import 'channel_badge.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'multi_nasne_policy.dart';
import 'recording_stop_action.dart';
import 'schedule_form.dart';
import 'widgets.dart';

/// Width at or above which list and detail sit side by side.
const double twoPaneBreakpoint = 1000;

enum _SchedulesViewMode { schedules, failures }

class SchedulesScreen extends ConsumerStatefulWidget {
  const SchedulesScreen({super.key});

  @override
  ConsumerState<SchedulesScreen> createState() => _SchedulesScreenState();
}

class _SchedulesScreenState extends ConsumerState<SchedulesScreen> {
  _SchedulesViewMode _mode = _SchedulesViewMode.schedules;
  String? _selectedKey;
  String? _selectedFailureKey;

  Future<void> _confirmDismissOneFailure(
    BuildContext context,
    OwnedRecNgItem owned, {
    VoidCallback? onDismissed,
  }) async {
    final title = owned.item.title ?? '(タイトルなし)';
    final ok = await confirmDialog(
      context,
      title: '録画失敗履歴を削除',
      message:
          '「$title」をこのアプリの録画失敗一覧から削除しますか？\n'
          '（nasne 本体の履歴は仕様上消去されないため、再インストール時には再表示されます）',
    );
    if (!ok) return;
    await ref.read(dismissedRecNgKeysProvider.notifier).dismiss(owned.dismissKey);
    onDismissed?.call();
    if (context.mounted) {
      showSnack(context, '録画失敗履歴を削除しました');
    }
  }

  Future<void> _confirmDismissAllFailures(
    BuildContext context,
    List<OwnedRecNgItem> items,
  ) async {
    if (items.isEmpty) return;
    final ok = await confirmDialog(
      context,
      title: '録画失敗履歴をすべて削除',
      message:
          '表示中の録画失敗履歴 ${items.length} 件をすべてこのアプリから削除しますか？\n'
          '（nasne 本体の履歴は仕様上消去されないため、再インストール時には再表示されます）',
      confirmLabel: 'すべて削除',
    );
    if (!ok) return;
    await ref
        .read(dismissedRecNgKeysProvider.notifier)
        .dismissAll([for (final o in items) o.dismissKey]);
    if (mounted) {
      setState(() => _selectedFailureKey = null);
    }
    if (context.mounted) {
      showSnack(context, '録画失敗履歴をすべて削除しました');
    }
  }

  @override
  Widget build(BuildContext context) {
    final uiStyle = ref.watch(appUiStyleProvider);
    setAppTorneTypography(uiStyle.isTorne);
    final reg = ref.watch(selectedRegistrationProvider);
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final activeRegs = regs.length > 1
        ? regs
        : (reg != null ? [reg] : const <RegisteredNasne>[]);
    final dismissedFailureKeys = ref.watch(dismissedRecNgKeysProvider);
    final recNgSources = <({RegisteredNasne reg, List<RecNgItem> items})>[];
    final recNgFailedLabels = <String>[];
    var recNgLoading = false;
    Object? recNgFirstError;
    for (final r in activeRegs) {
      final async = ref.watch(recNgProvider(r));
      final value = async.value;
      if (value != null) {
        recNgSources.add((reg: r, items: value));
      } else if (async.hasError) {
        recNgFailedLabels.add(nasneDisplayLabel(r));
        recNgFirstError ??= async.error;
      } else if (async.isLoading) {
        recNgLoading = true;
      }
    }
    final visibleFailures = mergeAndFilterRecNgItems(
      sources: recNgSources,
      dismissedKeys: dismissedFailureKeys,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text('予約', style: appDisplayHeadingTextStyle()),
        actions: [
          if (reg != null) ...[
            if (_mode == _SchedulesViewMode.schedules) ...[
              IconButton(
                icon: const Icon(Icons.auto_awesome_outlined),
                tooltip: 'おまかせ録画',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AutoRecordScreen()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ScheduleFormPage.create(reg),
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('新規予約'),
                ),
              ),
            ]
            else if (visibleFailures.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () =>
                      _confirmDismissAllFailures(context, visibleFailures),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('すべて削除'),
                ),
              ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () {
                for (final r in activeRegs) {
                  ref.invalidate(schedulesProvider(r));
                  ref.invalidate(recNgProvider(r));
                }
              },
            ),
          ],
        ],
      ),
      body: reg == null
          ? NoDeviceView(
              onRegister: () =>
                  ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SegmentedButton<_SchedulesViewMode>(
                      segments: [
                        const ButtonSegment(
                          value: _SchedulesViewMode.schedules,
                          icon: Icon(Icons.event_note_outlined, size: 18),
                          label: Text('予約一覧'),
                        ),
                        ButtonSegment(
                          value: _SchedulesViewMode.failures,
                          icon: const Icon(
                            Icons.videocam_off_outlined,
                            size: 18,
                          ),
                          label: Text(
                            visibleFailures.isEmpty
                                ? '録画失敗'
                                : '録画失敗 (${visibleFailures.length})',
                          ),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (selection) =>
                          setState(() => _mode = selection.first),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _mode == _SchedulesViewMode.schedules
                      ? _ScheduleList(
                          reg: reg,
                          activeRegs: activeRegs,
                          selectedKey: _selectedKey,
                          onSelect: (owned, showNasneName, twoPane) {
                            if (twoPane) {
                              setState(() => _selectedKey = owned.compositeKey);
                            } else {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => ScheduleDetailPage(
                                    reg: owned.reg,
                                    scheduleId: owned.schedule.id,
                                    showNasneName: showNasneName,
                                    autofocusEdit: true,
                                  ),
                                ),
                              );
                            }
                          },
                        )
                      : _RecNgList(
                          activeRegs: activeRegs,
                          sources: recNgSources,
                          items: visibleFailures,
                          failedLabels: recNgFailedLabels,
                          isLoading: recNgLoading,
                          firstError: recNgFirstError,
                          selectedKey: _selectedFailureKey,
                          onSelect: (owned, showNasneName, twoPane) {
                            if (twoPane) {
                              setState(
                                () => _selectedFailureKey = owned.dismissKey,
                              );
                            } else {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => _RecNgDetailPage(
                                    owned: owned,
                                    showNasneName: showNasneName,
                                  ),
                                ),
                              );
                            }
                          },
                          onDismissOne: (owned, {onDismissed}) =>
                              _confirmDismissOneFailure(
                                context,
                                owned,
                                onDismissed: () {
                                  if (_selectedFailureKey == owned.dismissKey) {
                                    setState(() => _selectedFailureKey = null);
                                  }
                                  onDismissed?.call();
                                },
                              ),
                          onRetry: () {
                            for (final r in activeRegs) {
                              ref.invalidate(recNgProvider(r));
                            }
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

Future<void> _refreshSchedulesTabProviders(
  WidgetRef ref,
  List<RegisteredNasne> regs,
) async {
  for (final r in regs) {
    ref.invalidate(schedulesProvider(r));
    ref.invalidate(recNgProvider(r));
  }
  await Future.wait([
    for (final r in regs)
      ref.read(schedulesProvider(r).future).then<void>((_) {}, onError: (_) {}),
    for (final r in regs)
      ref.read(recNgProvider(r).future).then<void>((_) {}, onError: (_) {}),
  ]);
}

typedef _ScheduleLogosByBand = ({
  Map<int, List<int>> terrestrial,
  Map<int, List<int>> bs,
  Map<int, List<int>> cs,
});

Channel? _findScheduleChannel(
  List<Channel>? channels,
  ScheduleChannel? target,
) {
  if (channels == null || target == null) return null;
  for (final c in channels) {
    if (c.serviceId == target.serviceId &&
        c.broadcastingType == target.broadcastingType) {
      return c;
    }
  }
  return null;
}

_ScheduleLogosByBand _logosForScheduleOwner(
  WidgetRef ref,
  RegisteredNasne owner,
  List<Channel> channels,
) {
  final hasTerrestrial = channels.any(
    (c) => c.broadcastingType == terrestrialBroadcastingType,
  );
  final hasBs = channels.any((c) => c.broadcastingType == bsBroadcastingType);
  final hasCs = channels.any((c) => c.broadcastingType == csBroadcastingType);
  return (
    terrestrial: hasTerrestrial
        ? (ref.watch(channelLogosProvider(owner)).value ??
              const <int, List<int>>{})
        : const <int, List<int>>{},
    bs: hasBs
        ? (ref.watch(bsChannelLogosProvider(owner)).value ??
              const <int, List<int>>{})
        : const <int, List<int>>{},
    cs: hasCs
        ? (ref.watch(csChannelLogosProvider(owner)).value ??
              const <int, List<int>>{})
        : const <int, List<int>>{},
  );
}

Uint8List? _resolveScheduleLogoBytes(
  ScheduleChannel? channel,
  _ScheduleLogosByBand logos,
) {
  if (channel == null) return null;
  final map = switch (channel.broadcastingType) {
    bsBroadcastingType => logos.bs,
    csBroadcastingType => logos.cs,
    _ => logos.terrestrial,
  };
  final raw = map[channel.serviceId];
  if (raw == null || raw.isEmpty) return null;
  return normalizeAribLogoPng(
    raw is Uint8List ? raw : Uint8List.fromList(raw),
  );
}

class _ScheduleMetaPill extends StatelessWidget {
  const _ScheduleMetaPill({required this.label, required this.isDark});

  final String label;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? Colors.white70 : Colors.black87;
    final border = isDark ? Colors.white38 : Colors.black26;
    final bg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.04);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(3.5),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: appGothicTextStyle(
          TextStyle(
            color: fg,
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            height: 1.05,
          ),
        ),
      ),
    );
  }
}

class _ScheduleDetailChannelRow extends StatelessWidget {
  const _ScheduleDetailChannelRow({
    required this.channelName,
    this.logoBytes,
    this.channelNumber,
  });

  final String channelName;
  final Uint8List? logoBytes;
  final String? channelNumber;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              'チャンネル',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (logoBytes != null) ...[
            ChannelLogoPlate(bytes: logoBytes!, width: 42, height: 24),
            const SizedBox(width: 8),
          ],
          if (channelNumber != null) ...[
            ChannelNumberBadge(label: channelNumber!),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(channelName, style: appChannelNameTextStyle()),
          ),
        ],
      ),
    );
  }
}

class _ScheduleListTile extends StatelessWidget {
  const _ScheduleListTile({
    super.key,
    required this.schedule,
    required this.channels,
    required this.logos,
    required this.selected,
    required this.onTap,
    this.ownerLabel,
  });

  final RecordSchedule schedule;
  final List<Channel>? channels;
  final _ScheduleLogosByBand logos;
  final bool selected;
  final VoidCallback onTap;
  final String? ownerLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final matched = _findScheduleChannel(channels, schedule.channel);
    final channelNumber = formatChannelNumber3Digit(matched?.channelNumber);
    final logoBytes = _resolveScheduleLogoBytes(schedule.channel, logos);
    final channelName = channelDisplayName(channels, schedule.channel);
    final rawTitle = schedule.title?.trim();
    final metaStyle = appDateTimeTextStyle(
      theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final timeStr =
        '${formatDateTimeWithWeekdayJst(schedule.start)}'
        '〜${formatTimeJst(schedule.end)}'
        ' (${formatDurationSeconds(schedule.durationSeconds)})';
    final extraMeta = <String>[
      if (ownerLabel != null) '[$ownerLabel]',
      if (logoBytes == null) channelName,
    ].join(' ・ ');
    final subLine = extraMeta.isEmpty ? timeStr : '$timeStr ・ $extraMeta';
    final cardColor = isDark
        ? theme.colorScheme.surfaceContainerLow
        : theme.colorScheme.surfaceContainerLowest;
    final borderColor = selected
        ? theme.colorScheme.primary
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.7);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Material(
        color: cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: borderColor, width: selected ? 1.5 : 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          selected: selected,
          dense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 5,
          ),
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (schedule.priorityFlag != 0) ...[
                Icon(
                  Icons.priority_high,
                  size: 15,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 3),
              ],
              if (logoBytes != null) ...[
                ChannelLogoPlate(bytes: logoBytes, width: 34, height: 19),
                const SizedBox(width: 6),
              ],
              if (channelNumber != null) ...[
                Text(
                  channelNumber,
                  style: appChannelNumberTextStyle(
                    theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontSize: 13.5,
                      height: 1.15,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: rawTitle != null && rawTitle.isNotEmpty
                    ? BroadcastTitleLine(
                        rawTitle: rawTitle,
                        maxLines: 1,
                        darkSurface: isDark,
                        badgeScale: 0.95,
                        maxAttributeBadges: 4,
                      )
                    : Text(
                        channelName,
                        style: appProgramTitleTextStyle(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              const SizedBox(width: 6),
              if (recurrenceConditionLabel(schedule.conditionId).isNotEmpty) ...[
                _ScheduleMetaPill(
                  label: recurrenceConditionLabel(schedule.conditionId),
                  isDark: isDark,
                ),
                const SizedBox(width: 4),
              ],
              _ScheduleMetaPill(
                label: qualityModeLabel(schedule.desiredQualityMode),
                isDark: isDark,
              ),
            ],
          ),
          subtitle: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5, bottom: 4),
                child: Divider(
                  height: 1,
                  thickness: 0.6,
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.65,
                  ),
                ),
              ),
              Text(
                subLine,
                style: metaStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

class _ScheduleList extends ConsumerWidget {
  const _ScheduleList({
    required this.reg,
    required this.activeRegs,
    required this.selectedKey,
    required this.onSelect,
  });

  final RegisteredNasne reg;
  final List<RegisteredNasne> activeRegs;
  final String? selectedKey;
  final void Function(
    OwnedRecordSchedule owned,
    bool showNasneName,
    bool twoPane,
  )
  onSelect;

  List<Channel> _channelsFor(WidgetRef ref, RegisteredNasne owner) {
    final terrestrial =
        ref.watch(channelsProvider(owner)).value ?? const <Channel>[];
    final schedules = ref.watch(schedulesProvider(owner)).value;
    final needsBs =
        schedules?.any(
          (s) => s.channel.broadcastingType == bsBroadcastingType,
        ) ??
        false;
    final needsCs =
        schedules?.any(
          (s) => s.channel.broadcastingType == csBroadcastingType,
        ) ??
        false;
    final bs = needsBs
        ? (ref.watch(bsChannelsProvider(owner)).value ?? const <Channel>[])
        : const <Channel>[];
    final cs = needsCs
        ? (ref.watch(csChannelsProvider(owner)).value ?? const <Channel>[])
        : const <Channel>[];
    return [...terrestrial, ...bs, ...cs];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (activeRegs.length <= 1) {
      final schedules = ref.watch(schedulesProvider(reg));
      final channels = _channelsFor(ref, reg);
      final logos = _logosForScheduleOwner(ref, reg, channels);
      return asyncSection(schedules, (list) {
        if (list.isEmpty) {
          return const Center(child: Text('予約はありません'));
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
            final listView = RefreshIndicator(
              onRefresh: () => _refreshSchedulesTabProviders(ref, [reg]),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final s = list[i];
                  final owned = OwnedRecordSchedule(reg: reg, schedule: s);
                  return _ScheduleListTile(
                    schedule: s,
                    channels: channels,
                    logos: logos,
                    selected: owned.compositeKey == selectedKey,
                    onTap: () => onSelect(owned, false, twoPane),
                  );
                },
              ),
            );
            if (!twoPane) return listView;
            RecordSchedule? selected;
            for (final s in list) {
              if (ownedItemKey(reg, s.id) == selectedKey) selected = s;
            }
            return Row(
              children: [
                Expanded(flex: 5, child: listView),
                const VerticalDivider(thickness: 1, width: 1),
                Expanded(
                  flex: 6,
                  child: selected == null
                      ? const Center(child: Text('予約を選択してください'))
                      : ScheduleDetailView(reg: reg, schedule: selected),
                ),
              ],
            );
          },
        );
      }, onRetry: () => ref.invalidate(schedulesProvider(reg)));
    }

    // Multi-nasne merged reservation list.
    final loadedSources =
        <({RegisteredNasne reg, List<RecordSchedule> schedules})>[];
    final failedLabels = <String>[];
    final channelsByHost = <String, List<Channel>>{};
    final logosByHost = <String, _ScheduleLogosByBand>{};
    var anyLoading = false;
    Object? firstError;

    for (final r in activeRegs) {
      final hostChannels = _channelsFor(ref, r);
      channelsByHost[r.host] = hostChannels;
      logosByHost[r.host] = _logosForScheduleOwner(ref, r, hostChannels);
      final async = ref.watch(schedulesProvider(r));
      final value = async.value;
      if (value != null) {
        loadedSources.add((reg: r, schedules: value));
      } else if (async.hasError) {
        failedLabels.add(nasneDisplayLabel(r));
        firstError ??= async.error;
      } else if (async.isLoading) {
        anyLoading = true;
      }
    }

    if (loadedSources.isEmpty) {
      if (anyLoading) return const LoadingView();
      return ErrorView(
        message: firstError != null
            ? userMessageForError(firstError)
            : '予約一覧を取得できませんでした',
        onRetry: () {
          for (final r in activeRegs) {
            ref.invalidate(schedulesProvider(r));
          }
        },
      );
    }

    final merged = mergeOwnedSchedules(loadedSources);
    if (merged.isEmpty) {
      return Column(
        children: [
          if (failedLabels.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                '一部の nasne に接続できませんでした（${failedLabels.join('、')}）',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          const Expanded(child: Center(child: Text('予約はありません'))),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
        final listView = Column(
          children: [
            if (failedLabels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '一部の nasne に接続できませんでした（${failedLabels.join('、')}）',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _refreshSchedulesTabProviders(ref, activeRegs),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: merged.length,
                itemBuilder: (context, i) {
                  final owned = merged[i];
                  final s = owned.schedule;
                  final channels = channelsByHost[owned.reg.host];
                  final logos =
                      logosByHost[owned.reg.host] ??
                      (
                        terrestrial: const <int, List<int>>{},
                        bs: const <int, List<int>>{},
                        cs: const <int, List<int>>{},
                      );
                  return _ScheduleListTile(
                    key: ValueKey('schedule:${owned.compositeKey}'),
                    schedule: s,
                    channels: channels,
                    logos: logos,
                    ownerLabel: nasneDisplayLabel(owned.reg),
                    selected: owned.compositeKey == selectedKey,
                    onTap: () => onSelect(owned, true, twoPane),
                  );
                },
                ),
              ),
            ),
          ],
        );
        if (!twoPane) return listView;
        OwnedRecordSchedule? selected;
        for (final owned in merged) {
          if (owned.compositeKey == selectedKey) selected = owned;
        }
        return Row(
          children: [
            Expanded(flex: 5, child: listView),
            const VerticalDivider(thickness: 1, width: 1),
            Expanded(
              flex: 6,
              child: selected == null
                  ? const Center(child: Text('予約を選択してください'))
                  : ScheduleDetailView(
                      reg: selected.reg,
                      schedule: selected.schedule,
                      showNasneName: true,
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Detail page for narrow layouts; resolves the reservation from the
/// list provider so edits are reflected when the form returns.
class ScheduleDetailPage extends ConsumerWidget {
  const ScheduleDetailPage({
    super.key,
    required this.reg,
    required this.scheduleId,
    this.showNasneName = false,
    this.autofocusEdit = false,
  });

  final RegisteredNasne reg;
  final String scheduleId;
  final bool showNasneName;
  final bool autofocusEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedules = ref.watch(schedulesProvider(reg));
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final effectiveShowNasneName = showNasneName || regs.length > 1;
    return Scaffold(
      appBar: AppBar(title: const Text('予約の詳細')),
      body: asyncSection(schedules, (list) {
        for (final s in list) {
          if (s.id == scheduleId) {
            return ScheduleDetailView(
              reg: reg,
              schedule: s,
              showNasneName: effectiveShowNasneName,
              autofocusEdit: autofocusEdit,
            );
          }
        }
        return const Center(child: Text('予約が見つかりません'));
      }, onRetry: () => ref.invalidate(schedulesProvider(reg))),
    );
  }
}

/// The reservation detail: fields plus edit / time-change / delete
/// actions implementing the plan 12.5 operation semantics.
class ScheduleDetailView extends ConsumerWidget {
  const ScheduleDetailView({
    super.key,
    required this.reg,
    required this.schedule,
    this.showNasneName = false,
    this.autofocusEdit = false,
    this.onDeleted,
  });

  final RegisteredNasne reg;
  final RecordSchedule schedule;
  final bool showNasneName;
  final bool autofocusEdit;

  /// Called after a successful delete (wide layouts clear the pane).
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = schedule;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final channels = switch (s.channel.broadcastingType) {
      bsBroadcastingType => ref.watch(bsChannelsProvider(reg)).value,
      csBroadcastingType => ref.watch(csChannelsProvider(reg)).value,
      _ => ref.watch(channelsProvider(reg)).value,
    };
    final logos = _logosForScheduleOwner(
      ref,
      reg,
      channels ?? const <Channel>[],
    );
    final matched = _findScheduleChannel(channels, s.channel);
    final channelNumber = formatChannelNumber3Digit(matched?.channelNumber);
    final logoBytes = _resolveScheduleLogoBytes(s.channel, logos);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (s.title != null && s.title!.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: BroadcastTitleHeading(
              rawTitle: s.title!,
              style: theme.textTheme.titleLarge,
              maxLines: 3,
              darkSurface: isDark,
            ),
          ),
        if (showNasneName)
          FieldRow(label: '録画機器', value: nasneDisplayLabel(reg)),
        _ScheduleDetailChannelRow(
          channelName: channelDisplayName(channels, s.channel),
          logoBytes: logoBytes,
          channelNumber: channelNumber,
        ),
        FieldRow(
          label: '開始',
          value: formatDateTimeWithWeekdayJst(s.start),
          valueStyle: appDateTimeTextStyle(),
        ),
        FieldRow(
          label: '終了',
          value: formatDateTimeWithWeekdayJst(s.end),
          valueStyle: appDateTimeTextStyle(),
        ),
        FieldRow(
          label: '長さ',
          value: formatDurationSeconds(s.durationSeconds),
          valueStyle: appDateTimeTextStyle(),
        ),
        FieldRow(label: '画質モード', value: qualityModeLabel(s.desiredQualityMode)),
        FieldRow(label: '優先フラグ', value: '${s.priorityFlag}'),
        FieldRow(label: '条件 ID', value: s.conditionId),
        if (isRecurrenceConditionId(s.conditionId)) ...[
          FieldRow(
            label: '繰り返し',
            value: recurrenceConditionLabel(s.conditionId),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '繰り返しは nasne 本体が管理し、放送が終わると次の回へ'
              '自動で繰り越されます。開始時刻は次の回のものを表示しています。'
              '削除すると繰り返し全体が取り消されます。'
              '時刻の変更はできないため、変更する場合は削除して作り直してください。',
            ),
          ),
        ] else if (isUnknownConditionId(s.conditionId)) ...[
          const FieldRow(label: '繰り返し', value: '不明'),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'この予約の条件 ID は本アプリで未確認の値のため、'
              '繰り返し予約かどうか判定できません。'
              '時刻の変更は無効化しています。'
              '削除する場合は、繰り返し全体が取り消される可能性に'
              '注意してください。',
            ),
          ),
        ],
        // recordDestinationId is deliberately not shown (plan 28):
        // on a reservation it is the creator's desired/template
        // value, not the physical destination — torne's 3倍
        // template carries 'USBHDD' while the recording lands on
        // the internal HDD (the resulting title reports 'HDD').
        // Presenting it as 録画先 would state something the device
        // itself contradicts. It stays editable in the edit form,
        // which is a raw-field editor.
        const SizedBox(height: 24),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              autofocus: autofocusEdit,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ScheduleFormPage.edit(reg, s),
                ),
              ),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('編集'),
            ),
            OutlinedButton.icon(
              onPressed:
                  isRecurrenceConditionId(s.conditionId) ||
                      isUnknownConditionId(s.conditionId)
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ScheduleFormPage.timeChange(reg, s),
                      ),
                    ),
              icon: const Icon(Icons.schedule),
              label: const Text('時刻を変更'),
            ),
            OutlinedButton.icon(
              onPressed: () => _delete(context, ref),
              icon: const Icon(Icons.delete_outline),
              label: const Text('削除'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final s = schedule;
    final container = ProviderScope.containerOf(context, listen: false);
    final ok = await confirmDialog(
      context,
      title: '予約を削除',
      message: '${formatDateTimeWithWeekdayJst(s.start)} の予約を削除しますか？',
    );
    if (!ok) return;
    try {
      await stopRecordingScheduleAndRefresh(
        container: container,
        reg: reg,
        scheduleId: s.id,
      );
    } on NasneError catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return;
    }
    onDeleted?.call();
    if (context.mounted) {
      showSnack(context, '予約を削除しました');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }
}

ScheduleChannel? _recNgChannelRef(RecNgItem item) {
  final serviceId = item.serviceId;
  if (serviceId == null) return null;
  return ScheduleChannel(
    broadcastingType: item.broadcastingType ?? terrestrialBroadcastingType,
    channelType: 2,
    serviceId: serviceId,
  );
}

List<Channel> _channelsForOwner(WidgetRef ref, RegisteredNasne owner) {
  final terrestrial =
      ref.watch(channelsProvider(owner)).value ?? const <Channel>[];
  final bs = ref.watch(bsChannelsProvider(owner)).value ?? const <Channel>[];
  final cs = ref.watch(csChannelsProvider(owner)).value ?? const <Channel>[];
  return [...terrestrial, ...bs, ...cs];
}

class _RecNgList extends ConsumerWidget {
  const _RecNgList({
    required this.activeRegs,
    required this.sources,
    required this.items,
    required this.failedLabels,
    required this.isLoading,
    required this.firstError,
    required this.selectedKey,
    required this.onSelect,
    required this.onDismissOne,
    required this.onRetry,
  });

  final List<RegisteredNasne> activeRegs;
  final List<({RegisteredNasne reg, List<RecNgItem> items})> sources;
  final List<OwnedRecNgItem> items;
  final List<String> failedLabels;
  final bool isLoading;
  final Object? firstError;
  final String? selectedKey;
  final void Function(OwnedRecNgItem owned, bool showNasneName, bool twoPane)
  onSelect;
  final Future<void> Function(OwnedRecNgItem owned, {VoidCallback? onDismissed})
  onDismissOne;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isMultiNasne = activeRegs.length > 1;
    if (sources.isEmpty) {
      if (isLoading) return const LoadingView();
      if (firstError != null) {
        return ErrorView(
          message: userMessageForError(firstError!),
          onRetry: onRetry,
        );
      }
    }
    if (items.isEmpty) {
      return Column(
        children: [
          if (failedLabels.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                '一部の nasne から取得できませんでした（${failedLabels.join('、')}）',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          const Expanded(child: Center(child: Text('録画失敗はありません'))),
        ],
      );
    }

    final channelsByHost = <String, List<Channel>>{
      for (final r in activeRegs) r.host: _channelsForOwner(ref, r),
    };
    final logosByHost = <String, _ScheduleLogosByBand>{
      for (final r in activeRegs)
        r.host: _logosForScheduleOwner(ref, r, channelsByHost[r.host]!),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
        final listView = Column(
          children: [
            if (failedLabels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '一部の nasne から取得できませんでした（${failedLabels.join('、')}）',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _refreshSchedulesTabProviders(ref, activeRegs),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: items.length,
                itemBuilder: (context, i) {
                  final owned = items[i];
                  final item = owned.item;
                  final theme = Theme.of(context);
                  final isDark = theme.brightness == Brightness.dark;
                  final channels = channelsByHost[owned.reg.host];
                  final logos =
                      logosByHost[owned.reg.host] ??
                      (
                        terrestrial: const <int, List<int>>{},
                        bs: const <int, List<int>>{},
                        cs: const <int, List<int>>{},
                      );
                  final chRef = _recNgChannelRef(item);
                  final matched = _findScheduleChannel(channels, chRef);
                  final channelNumber = formatChannelNumber3Digit(
                    matched?.channelNumber,
                  );
                  final logoBytes = _resolveScheduleLogoBytes(chRef, logos);
                  final chLabel = chRef != null
                      ? channelDisplayName(channels, chRef)
                      : null;
                  final when = item.startTime != null
                      ? formatDateTimeWithWeekdayJst(item.startTime!)
                      : '日時不明';
                  final durText = item.durationSeconds != null
                      ? ' (${formatDurationSeconds(item.durationSeconds!)})'
                      : '';
                  final extraMeta = <String>[
                    if (isMultiNasne) '[${nasneDisplayLabel(owned.reg)}]',
                    if (logoBytes == null) chLabel ?? 'チャンネル不明',
                  ].join(' ・ ');
                  final subLine = extraMeta.isEmpty
                      ? '$when$durText'
                      : '$when$durText ・ $extraMeta';
                  final metaStyle = appDateTimeTextStyle(
                    theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                  final itemSelected = owned.dismissKey == selectedKey;
                  final cardColor = isDark
                      ? theme.colorScheme.surfaceContainerLow
                      : theme.colorScheme.surfaceContainerLowest;
                  final borderColor = itemSelected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outlineVariant.withValues(alpha: 0.7);
                  return Padding(
                    key: ValueKey('recng:${owned.dismissKey}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    child: Material(
                      color: cardColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: borderColor,
                          width: itemSelected ? 1.5 : 0.8,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        selected: itemSelected,
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        title: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: isDark
                                  ? Colors.amberAccent
                                  : const Color(0xFFE65100),
                            ),
                            const SizedBox(width: 4),
                            if (logoBytes != null) ...[
                              ChannelLogoPlate(
                                bytes: logoBytes,
                                width: 34,
                                height: 19,
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (channelNumber != null) ...[
                              Text(
                                channelNumber,
                                style: appChannelNumberTextStyle(
                                  theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurface,
                                    fontSize: 13.5,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: BroadcastTitleLine(
                                rawTitle: item.title ?? '(タイトルなし)',
                                maxLines: 1,
                                darkSurface: isDark,
                                badgeScale: 0.95,
                                maxAttributeBadges: 4,
                              ),
                            ),
                            if (item.desiredQualityMode != null) ...[
                              const SizedBox(width: 6),
                              _ScheduleMetaPill(
                                label: recNgQualityModeLabel(
                                  item.desiredQualityMode!,
                                ),
                                isDark: isDark,
                              ),
                            ],
                            if (item.ngId != null) ...[
                              const SizedBox(width: 4),
                              _ScheduleMetaPill(
                                label: 'NG:${item.ngId}',
                                isDark: isDark,
                              ),
                            ],
                          ],
                        ),
                        subtitle: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 5, bottom: 4),
                              child: Divider(
                                height: 1,
                                thickness: 0.6,
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.65),
                              ),
                            ),
                            Text(
                              subLine,
                              style: metaStyle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                        onTap: () => onSelect(owned, isMultiNasne, twoPane),
                      ),
                    ),
                  );
                },
                ),
              ),
            ),
          ],
        );
        if (!twoPane) return listView;
        OwnedRecNgItem? selected;
        for (final owned in items) {
          if (owned.dismissKey == selectedKey) {
            selected = owned;
            break;
          }
        }
        return Row(
          children: [
            Expanded(flex: 5, child: listView),
            const VerticalDivider(thickness: 1, width: 1),
            Expanded(
              flex: 6,
              child: selected == null
                  ? const Center(child: Text('録画失敗を選択してください'))
                  : _RecNgDetailView(
                      owned: selected,
                      showNasneName: isMultiNasne,
                      onDismiss: () => onDismissOne(selected!),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _RecNgDetailPage extends ConsumerWidget {
  const _RecNgDetailPage({required this.owned, required this.showNasneName});

  final OwnedRecNgItem owned;
  final bool showNasneName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dismissed = ref.watch(dismissedRecNgKeysProvider);
    final stillVisible = !dismissed.contains(owned.dismissKey);
    return Scaffold(
      appBar: AppBar(title: const Text('録画失敗の詳細')),
      body: stillVisible
          ? _RecNgDetailView(
              owned: owned,
              showNasneName: showNasneName,
              autofocusDelete: true,
              onDismiss: () async {
                final title = owned.item.title ?? '(タイトルなし)';
                final ok = await confirmDialog(
                  context,
                  title: '録画失敗履歴を削除',
                  message:
                      '「$title」をこのアプリの録画失敗一覧から削除しますか？\n'
                      '（nasne 本体の履歴は仕様上消去されないため、再インストール時には再表示されます）',
                );
                if (!ok) return;
                await ref
                    .read(dismissedRecNgKeysProvider.notifier)
                    .dismiss(owned.dismissKey);
                if (context.mounted) {
                  showSnack(context, '録画失敗履歴を削除しました');
                  if (Navigator.of(context).canPop()) Navigator.of(context).pop();
                }
              },
            )
          : const Center(child: Text('削除済みの履歴です')),
    );
  }
}

class _RecNgDetailView extends ConsumerWidget {
  const _RecNgDetailView({
    required this.owned,
    required this.showNasneName,
    this.autofocusDelete = false,
    required this.onDismiss,
  });

  final OwnedRecNgItem owned;
  final bool showNasneName;
  final bool autofocusDelete;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = owned.item;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final channels = _channelsForOwner(ref, owned.reg);
    final logos = _logosForScheduleOwner(ref, owned.reg, channels);
    final chRef = _recNgChannelRef(item);
    final matched = _findScheduleChannel(channels, chRef);
    final channelNumber = formatChannelNumber3Digit(matched?.channelNumber);
    final logoBytes = _resolveScheduleLogoBytes(chRef, logos);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        BroadcastTitleHeading(
          rawTitle: item.title ?? '(タイトルなし)',
          style: theme.textTheme.titleLarge,
          maxLines: 3,
          darkSurface: isDark,
        ),
        const SizedBox(height: 12),
        if (showNasneName)
          FieldRow(label: '録画機器', value: nasneDisplayLabel(owned.reg)),
        if (chRef != null)
          _ScheduleDetailChannelRow(
            channelName: channelDisplayName(channels, chRef),
            logoBytes: logoBytes,
            channelNumber: channelNumber,
          ),
        if (item.startTime != null)
          FieldRow(
            label: '予定日時',
            value: formatDateTimeWithWeekdayJst(item.startTime!),
            valueStyle: appDateTimeTextStyle(),
          ),
        if (item.durationSeconds != null)
          FieldRow(
            label: '長さ',
            value: formatDurationSeconds(item.durationSeconds!),
            valueStyle: appDateTimeTextStyle(),
          ),
        if (item.desiredQualityMode != null)
          FieldRow(
            label: '画質モード',
            value: recNgQualityModeLabel(item.desiredQualityMode!),
          ),
        if (item.ngId != null)
          FieldRow(label: '失敗コード', value: 'ngID=${item.ngId}'),
        const SizedBox(height: 16),
        Text(
          '※ nasne 本体の仕様上、本体側失敗履歴を直接消去する機能はないため、'
          'このアプリの一覧からの非表示削除として管理します。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            autofocus: autofocusDelete,
            onPressed: onDismiss,
            icon: const Icon(Icons.delete_outline),
            label: const Text('この履歴を削除'),
          ),
        ),
      ],
    );
  }
}
