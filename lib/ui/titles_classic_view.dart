/// Classic Material 3 Recorded Titles view (default UI style), redesigned
/// with full-width titles (title + badges only on line 1), thumbnail-bottom
/// horizontal logo + channel number, and compact two-line/optional-three-line
/// station fallback metadata.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import 'dlna_browser_view.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'multi_nasne_policy.dart';
import 'schedules_screen.dart' show twoPaneBreakpoint;
import 'title_list_filter.dart';
import 'titles_screen.dart';
import 'widgets.dart';

class TitlesClassicView extends ConsumerStatefulWidget {
  const TitlesClassicView({super.key});

  @override
  ConsumerState<TitlesClassicView> createState() => _TitlesClassicViewState();
}

class _TitlesClassicViewState extends ConsumerState<TitlesClassicView> {
  String? _selectedKey;
  String? _selectedSourceId;
  bool _selectionMode = false;
  final Set<String> _batchSelectedKeys = <String>{};
  final FocusNode _detailPlayFocusNode = FocusNode(debugLabel: 'titlePlay');

  @override
  void dispose() {
    _detailPlayFocusNode.dispose();
    super.dispose();
  }

  void _enterSelectionMode({String? initialKey}) {
    setState(() {
      _selectionMode = true;
      _batchSelectedKeys.clear();
      if (initialKey != null) {
        _batchSelectedKeys.add(initialKey);
      }
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _batchSelectedKeys.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _batchSelectedKeys.clear();
    });
  }

  void _toggleBatchSelection(String key) {
    setState(() {
      if (!_batchSelectedKeys.add(key)) {
        _batchSelectedKeys.remove(key);
      }
    });
  }

  void _setBatchSelection(Set<String> keys) {
    setState(() {
      _batchSelectedKeys
        ..clear()
        ..addAll(keys);
    });
  }

  @override
  Widget build(BuildContext context) {
    final reg = ref.watch(selectedRegistrationProvider);
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final activeRegs = regs.length > 1
        ? regs
        : (reg != null ? [reg] : const <RegisteredNasne>[]);
    final dlnaServers = ref.watch(dlnaServersProvider);
    final hasNasne = reg != null;

    RegisteredDlnaServer? activeDlna;
    if (dlnaServers.isNotEmpty) {
      if (_selectedSourceId != null && _selectedSourceId!.startsWith('dlna:')) {
        final targetId = _selectedSourceId!.substring(5);
        for (final s in dlnaServers) {
          if (s.id == targetId) {
            activeDlna = s;
            break;
          }
        }
      }
      if (!hasNasne && activeDlna == null) {
        activeDlna = dlnaServers.first;
      }
    }

    final Widget nasneBody = reg == null
        ? NoDeviceView(
            onRegister: () =>
                ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
          )
        : _ClassicTitleList(
            reg: reg,
            activeRegs: activeRegs,
            selectedKey: _selectedKey,
            detailPlayFocusNode: _detailPlayFocusNode,
            selectionMode: _selectionMode,
            batchSelectedKeys: _batchSelectedKeys,
            onEnterSelectionMode: _enterSelectionMode,
            onExitSelectionMode: _exitSelectionMode,
            onToggleBatchSelection: _toggleBatchSelection,
            onSetBatchSelection: _setBatchSelection,
            onSelect: (title, owner, showNasneName, twoPane) {
              if (twoPane) {
                setState(() => _selectedKey = ownedItemKey(owner, title.id));
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _detailPlayFocusNode.canRequestFocus) {
                    _detailPlayFocusNode.requestFocus();
                  }
                });
              } else {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TitleDetailPage(
                      reg: owner,
                      titleId: title.id,
                      showNasneName: showNasneName,
                    ),
                  ),
                );
              }
            },
          );

    final Widget body;
    if (dlnaServers.isEmpty) {
      body = nasneBody;
    } else {
      body = Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                if (hasNasne) ...[
                  ChoiceChip(
                    label: const Text('nasne 録画'),
                    selected: activeDlna == null,
                    onSelected: (_) => setState(() => _selectedSourceId = 'nasne'),
                  ),
                  const SizedBox(width: 8),
                ],
                for (final s in dlnaServers) ...[
                  ChoiceChip(
                    avatar: const Icon(Icons.dns_outlined, size: 16),
                    label: Text(s.friendlyName),
                    selected: activeDlna?.id == s.id,
                    onSelected: (_) => setState(() {
                      _selectedSourceId = 'dlna:${s.id}';
                      _selectionMode = false;
                      _batchSelectedKeys.clear();
                    }),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Expanded(
            child: activeDlna != null
                ? DlnaBrowserView(server: activeDlna)
                : nasneBody,
          ),
        ],
      );
    }

    final inSelection = _selectionMode && reg != null && activeDlna == null;
    return PopScope(
      canPop: !inSelection,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inSelection) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: inSelection
              ? IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '選択モードを終了',
                  onPressed: _exitSelectionMode,
                )
              : null,
          title: Text(
            inSelection ? '${_batchSelectedKeys.length} 件選択中' : '録画済み',
            style: inSelection ? null : appDisplayHeadingTextStyle(),
          ),
          actions: [
            if (reg != null && activeDlna == null && !inSelection)
              IconButton(
                key: const ValueKey('titles_group_toggle_button'),
                icon: Icon(
                  ref.watch(groupTitlesProvider)
                      ? Icons.folder
                      : Icons.folder_outlined,
                ),
                style: ref.watch(groupTitlesProvider)
                    ? IconButton.styleFrom(
                        backgroundColor: Theme.of(
                          context,
                        ).colorScheme.primaryContainer,
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onPrimaryContainer,
                      )
                    : null,
                tooltip: ref.watch(groupTitlesProvider)
                    ? '番組まとめ: ON'
                    : '番組まとめ: OFF',
                onPressed: () {
                  final next = !ref.read(groupTitlesProvider);
                  ref.read(groupTitlesProvider.notifier).set(next);
                },
              ),
            if (reg != null && activeDlna == null && !inSelection)
              IconButton(
                key: const ValueKey('titles_multi_select_button'),
                icon: const Icon(Icons.checklist),
                tooltip: '複数選択して削除',
                onPressed: () => _enterSelectionMode(),
              ),
            if (reg != null && activeDlna == null)
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: '更新',
                onPressed: () =>
                    unawaited(refreshTitlesTabProviders(ref, activeRegs)),
              ),
          ],
        ),
        body: body,
      ),
    );
  }
}

sealed class _ClassicTitleListEntry {
  const _ClassicTitleListEntry();
}

class _ClassicFolderTitleEntry extends _ClassicTitleListEntry {
  const _ClassicFolderTitleEntry(this.group);
  final TitleGroup group;
}

class _ClassicItemTitleEntry extends _ClassicTitleListEntry {
  const _ClassicItemTitleEntry(this.title, {this.indented = false});
  final RecordedTitle title;
  final bool indented;
}

class _ClassicTitleList extends ConsumerStatefulWidget {
  const _ClassicTitleList({
    required this.reg,
    required this.activeRegs,
    required this.selectedKey,
    required this.detailPlayFocusNode,
    required this.selectionMode,
    required this.batchSelectedKeys,
    required this.onEnterSelectionMode,
    required this.onExitSelectionMode,
    required this.onToggleBatchSelection,
    required this.onSetBatchSelection,
    required this.onSelect,
  });

  final RegisteredNasne reg;
  final List<RegisteredNasne> activeRegs;
  final String? selectedKey;
  final FocusNode detailPlayFocusNode;
  final bool selectionMode;
  final Set<String> batchSelectedKeys;
  final void Function({String? initialKey}) onEnterSelectionMode;
  final VoidCallback onExitSelectionMode;
  final ValueChanged<String> onToggleBatchSelection;
  final ValueChanged<Set<String>> onSetBatchSelection;
  final void Function(
    RecordedTitle title,
    RegisteredNasne owner,
    bool showNasneName,
    bool twoPane,
  )
  onSelect;

  @override
  ConsumerState<_ClassicTitleList> createState() => _ClassicTitleListState();
}

class _ClassicTitleListState extends ConsumerState<_ClassicTitleList> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _searchTitle = true;
  bool _searchDescription = true;
  TitleSortOrder _sort = TitleSortOrder.recordedNewest;
  String? _channelKey;
  String? _genre;
  bool _unwatchedOnly = false;
  String? _nasneHostFilter;
  final Set<String> _expandedGroups = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _query = '';
      _searchTitle = true;
      _searchDescription = true;
      _channelKey = null;
      _genre = null;
      _unwatchedOnly = false;
      _nasneHostFilter = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reg = widget.reg;
    final activeRegs = widget.activeRegs;
    final isMultiNasne = activeRegs.length > 1;

    final List<RecordedTitle> allTitles;
    final ownerByTitle = Map<RecordedTitle, RegisteredNasne>.identity();
    final List<RecordedTitle> visibleScopeTitles;
    final String? countsLabel;
    final bool stillLoading;
    final bool hasAnySnapshot;
    final bool loadFailed;
    final Object? firstError;
    final List<String> failedLabels;

    if (!isMultiNasne) {
      final progress = ref.watch(titlesProvider(reg));
      final counts = ref.watch(titleCountsProvider(reg)).value;
      final snapshot = progress.value;
      allTitles = snapshot?.titles ?? const <RecordedTitle>[];
      for (final t in allTitles) {
        ownerByTitle[t] = reg;
      }
      visibleScopeTitles = allTitles;
      countsLabel = counts != null
          ? '全 ${counts.count} 件 (上限 ${counts.max} 件)'
          : null;
      stillLoading =
          snapshot == null || !snapshot.complete || progress.isLoading;
      hasAnySnapshot = snapshot != null;
      loadFailed =
          progress.hasError && (snapshot == null || !snapshot.complete);
      firstError = progress.error;
      failedLabels = const [];
    } else {
      final combinedAll = <RecordedTitle>[];
      final combinedVisible = <RecordedTitle>[];
      final effectiveHostFilter =
          _nasneHostFilter != null &&
              activeRegs.any((r) => r.host == _nasneHostFilter)
          ? _nasneHostFilter
          : null;
      var totalCount = 0;
      var totalMax = 0;
      var countLoaded = 0;
      var anySnapshot = false;
      var anyLoading = false;
      Object? err;
      final failed = <String>[];

      for (final r in activeRegs) {
        final c = ref.watch(titleCountsProvider(r)).value;
        if (c != null) {
          totalCount += c.count;
          totalMax += c.max;
          countLoaded++;
        }
        final progress = ref.watch(titlesProvider(r));
        final snapshot = progress.value;
        if (snapshot != null) {
          anySnapshot = true;
          for (final t in snapshot.titles) {
            ownerByTitle[t] = r;
            combinedAll.add(t);
            if (effectiveHostFilter == null || r.host == effectiveHostFilter) {
              combinedVisible.add(t);
            }
          }
          if (!snapshot.complete && !progress.hasError) {
            anyLoading = true;
          }
        } else if (progress.hasError) {
          failed.add(nasneDisplayLabel(r));
          err ??= progress.error;
        }
        if (progress.isLoading && !progress.hasError) {
          anyLoading = true;
        }
      }

      allTitles = combinedAll;
      visibleScopeTitles = combinedVisible;
      countsLabel = countLoaded > 0
          ? '全 $totalCount 件（${activeRegs.length}台合計・上限 $totalMax 件）'
          : null;
      stillLoading = anyLoading;
      hasAnySnapshot = anySnapshot;
      loadFailed = !anySnapshot && !anyLoading && err != null;
      firstError = err;
      failedLabels = failed;
    }

    final nasneHostFilter =
        isMultiNasne &&
            _nasneHostFilter != null &&
            activeRegs.any((r) => r.host == _nasneHostFilter)
        ? _nasneHostFilter
        : null;
    final channelChoices = titleChannelChoices(visibleScopeTitles);
    final genreChoices = titleGenreChoices(visibleScopeTitles);
    final channelKey =
        _channelKey != null && channelChoices.contains(_channelKey)
        ? _channelKey
        : null;
    final genre = _genre != null && genreChoices.contains(_genre)
        ? _genre
        : null;
    final filter = TitleListFilter(
      query: _query,
      searchTitle: _searchTitle,
      searchDescription: _searchDescription,
      channelKey: channelKey,
      genre: genre,
      unwatchedOnly: _unwatchedOnly,
    );
    final hasAnyFilter = filter.isActive || nasneHostFilter != null;
    final filteredCount = hasAnyFilter
        ? applyTitleListView(visibleScopeTitles, filter: filter, sort: _sort)
              .length
        : null;
    final channelAssetsByHost = <String, RecordedChannelAssets>{
      for (final r in activeRegs)
        r.host: watchRecordedChannelAssets(ref, r),
    };
    return Column(
      children: [
        if (countsLabel != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(countsLabel, style: appCountTextStyle()),
            ),
          ),
        if (failedLabels.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: FireTvTextInputField(
            controller: _searchController,
            prefixIcon: Icons.search,
            hintText: 'タイトル・番組詳細で検索',
            dialogTitle: 'タイトル・番組詳細で検索',
            showClearButton: true,
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '検索対象:',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                FilterChip(
                  key: const ValueKey('titles_search_scope_title'),
                  label: const Text('タイトル'),
                  visualDensity: VisualDensity.compact,
                  selected: _searchTitle,
                  onSelected: (value) {
                    if (!value && !_searchDescription) return;
                    setState(() => _searchTitle = value);
                  },
                ),
                FilterChip(
                  key: const ValueKey('titles_search_scope_description'),
                  label: const Text('番組詳細'),
                  visualDensity: VisualDensity.compact,
                  selected: _searchDescription,
                  onSelected: (value) {
                    if (!value && !_searchTitle) return;
                    setState(() => _searchDescription = value);
                  },
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isMultiNasne)
                  DropdownButton<String?>(
                    value: nasneHostFilter,
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('全 nasne'),
                      ),
                      for (final r in activeRegs)
                        DropdownMenuItem<String?>(
                          value: r.host,
                          child: Text(nasneDisplayLabel(r)),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _nasneHostFilter = value),
                  ),
                DropdownButton<TitleSortOrder>(
                  value: _sort,
                  items: [
                    for (final order in TitleSortOrder.values)
                      DropdownMenuItem(value: order, child: Text(order.label)),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _sort = value);
                  },
                ),
                DropdownButton<String?>(
                  value: channelKey,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全チャンネル')),
                    for (final choice in channelChoices)
                      DropdownMenuItem(value: choice, child: Text(choice)),
                  ],
                  onChanged: (value) => setState(() => _channelKey = value),
                ),
                DropdownButton<String?>(
                  value: genre,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全ジャンル')),
                    for (final choice in genreChoices)
                      DropdownMenuItem(value: choice, child: Text(choice)),
                  ],
                  onChanged: (value) => setState(() => _genre = value),
                ),
                FilterChip(
                  label: const Text('未視聴のみ'),
                  selected: _unwatchedOnly,
                  onSelected: (value) => setState(() => _unwatchedOnly = value),
                ),
                if (hasAnyFilter) ...[
                  TextButton(
                    onPressed: _clearFilters,
                    child: const Text('条件をクリア'),
                  ),
                  if (filteredCount != null && !stillLoading)
                    Text('条件に合うのは $filteredCount 件', style: appCountTextStyle()),
                ],
                if (stillLoading) ...[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  Text(
                    filteredCount != null
                        ? '読み込み中… 条件に合うのは現在 $filteredCount 件'
                        : '読み込み中… ${allTitles.length} 件を表示',
                    style: appCountTextStyle(),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: loadFailed
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: ErrorView(
                    message: userMessageForError(firstError!),
                    onRetry: () {
                      for (final r in activeRegs) {
                        ref.invalidate(titlesProvider(r));
                      }
                    },
                  ),
                )
              : !hasAnySnapshot
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              : _titleListBody(
                  reg: reg,
                  isMultiNasne: isMultiNasne,
                  list: visibleScopeTitles,
                  ownerByTitle: ownerByTitle,
                  channelAssetsByHost: channelAssetsByHost,
                  stillLoading: stillLoading,
                  filter: filter,
                  hasAnyFilter: hasAnyFilter,
                ),
        ),
      ],
    );
  }

  Widget _titleListBody({
    required RegisteredNasne reg,
    required bool isMultiNasne,
    required List<RecordedTitle> list,
    required Map<RecordedTitle, RegisteredNasne> ownerByTitle,
    required Map<String, RecordedChannelAssets> channelAssetsByHost,
    required bool stillLoading,
    required TitleListFilter filter,
    required bool hasAnyFilter,
  }) {
    if (list.isEmpty) {
      if (stillLoading) {
        return const Center(child: Text('読み込み中…'));
      }
      if (hasAnyFilter) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('条件に合うタイトルがありません'),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _clearFilters,
                child: const Text('条件をクリア'),
              ),
            ],
          ),
        );
      }
      return const Center(child: Text('録画済みのタイトルはありません'));
    }
    final view = applyTitleListView(list, filter: filter, sort: _sort);
    if (view.isEmpty) {
      if (stillLoading) {
        return const Center(child: Text('読み込み中…'));
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('条件に合うタイトルがありません'),
            const SizedBox(height: 8),
            TextButton(onPressed: _clearFilters, child: const Text('条件をクリア')),
          ],
        ),
      );
    }
    final groupTitles = ref.watch(groupTitlesProvider);
    final List<_ClassicTitleListEntry> entries;
    if (groupTitles) {
      final groups = groupRecordedTitles(view, sort: _sort);
      entries = [
        for (final group in groups)
          if (group.isFolder) ...[
            _ClassicFolderTitleEntry(group),
            if (_expandedGroups.contains(group.key))
              for (final child in group.titles)
                _ClassicItemTitleEntry(child, indented: true),
          ] else
            _ClassicItemTitleEntry(group.titles.first),
      ];
    } else {
      entries = [for (final t in view) _ClassicItemTitleEntry(t)];
    }

    final deletableItems = <({String key, RegisteredNasne reg, RecordedTitle title})>[
      for (final t in view)
        if (canBatchDeleteRecordedTitle(t))
          (
            key: ownedItemKey(ownerByTitle[t] ?? reg, t.id),
            reg: ownerByTitle[t] ?? reg,
            title: t,
          ),
    ];
    final selectedTargets = <({RegisteredNasne reg, RecordedTitle title})>[
      for (final d in deletableItems)
        if (widget.batchSelectedKeys.contains(d.key))
          (reg: d.reg, title: d.title),
    ];
    final allVisibleSelected =
        deletableItems.isNotEmpty &&
        selectedTargets.length == deletableItems.length;

    Future<void> openQuickMenu(
      RecordedTitle t,
      RegisteredNasne owner,
      String itemKey,
    ) async {
      final action = await showRecordedTitleQuickMenu(
        context: context,
        title: t,
      );
      if (action == null || !mounted) return;
      switch (action) {
        case RecordedTitleQuickAction.delete:
          await deleteRecordedTitle(
            context: context,
            ref: ref,
            reg: owner,
            title: t,
          );
        case RecordedTitleQuickAction.multiSelect:
          if (canBatchDeleteRecordedTitle(t)) {
            widget.onEnterSelectionMode(initialKey: itemKey);
          } else {
            widget.onEnterSelectionMode();
            if (mounted) {
              showSnack(
                context,
                t.recordingFlag
                    ? '録画中の番組は一括削除の対象外です（他の番組を選択できます）'
                    : '保護中の番組は一括削除の対象外です（他の番組を選択できます）',
              );
            }
          }
        case RecordedTitleQuickAction.toggleProtect:
          await setRecordedTitleProtection(
            context: context,
            ref: ref,
            reg: owner,
            title: t,
            protect: !t.protectFlag,
          );
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
        final listView = RefreshIndicator(
          onRefresh: () => refreshTitlesTabProviders(ref, widget.activeRegs),
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final entry = entries[i];
              switch (entry) {
                case _ClassicFolderTitleEntry(:final group):
                  final expanded = _expandedGroups.contains(group.key);
                  return _ClassicTitleGroupRow(
                    key: ValueKey('group:${group.key}'),
                    group: group,
                    expanded: expanded,
                    onTap: () {
                      setState(() {
                        if (!_expandedGroups.add(group.key)) {
                          _expandedGroups.remove(group.key);
                        }
                      });
                    },
                  );
                case _ClassicItemTitleEntry(:final title, :final indented):
                  final t = title;
                  final owner = ownerByTitle[t] ?? reg;
                  final itemKey = ownedItemKey(owner, t.id);
                  final ownerSuffix =
                      isMultiNasne ? ' · ${nasneDisplayLabel(owner)}' : '';
                  final channelMeta = resolveRecordedMetaFromAssets(
                    t,
                    channelAssetsByHost[owner.host],
                  );
                  final deletable = canBatchDeleteRecordedTitle(t);
                  final isBatchChecked =
                      widget.selectionMode &&
                      deletable &&
                      widget.batchSelectedKeys.contains(itemKey);

                  void handleTap() {
                    if (widget.selectionMode) {
                      if (deletable) {
                        widget.onToggleBatchSelection(itemKey);
                      } else {
                        showSnack(
                          context,
                          t.recordingFlag
                              ? '録画中の番組は一括削除できません'
                              : '保護されている番組は一括削除できません',
                        );
                      }
                      return;
                    }
                    widget.onSelect(t, owner, isMultiNasne, twoPane);
                  }

                  final row = _ClassicTitleItemRow(
                    key: indented ? null : ValueKey('title:$itemKey'),
                    owner: owner,
                    title: t,
                    channelNumber: channelMeta.number,
                    channelLogo: channelMeta.logo,
                    ownerSuffix: ownerSuffix,
                    filter: filter,
                    selectionMode: widget.selectionMode,
                    deletable: deletable,
                    selected: widget.selectionMode
                        ? isBatchChecked
                        : itemKey == widget.selectedKey,
                    isBatchChecked: isBatchChecked,
                    onTap: handleTap,
                    onLongPress: widget.selectionMode
                        ? handleTap
                        : () => unawaited(openQuickMenu(t, owner, itemKey)),
                    onToggleBatch: () => widget.onToggleBatchSelection(itemKey),
                  );
                  if (!indented) return row;
                  return Padding(
                    key: ValueKey('title:$itemKey'),
                    padding: const EdgeInsets.only(left: 16),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(
                            color: Theme.of(context).colorScheme.outlineVariant,
                            width: 2,
                          ),
                        ),
                      ),
                      child: row,
                    ),
                  );
              }
            },
          ),
        );
        final Widget listSection = widget.selectionMode
            ? Column(
                children: [
                  Material(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('titles_batch_delete_button'),
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: Text('選択を削除 (${selectedTargets.length})'),
                            style: FilledButton.styleFrom(
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.error,
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.onError,
                            ),
                            onPressed: selectedTargets.isEmpty
                                ? null
                                : () => unawaited(
                                    batchDeleteRecordedTitles(
                                      context: context,
                                      ref: ref,
                                      targets: selectedTargets,
                                      onCompleted: widget.onExitSelectionMode,
                                    ),
                                  ),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey(
                              'titles_batch_toggle_all_button',
                            ),
                            icon: Icon(
                              allVisibleSelected
                                  ? Icons.deselect
                                  : Icons.select_all,
                              size: 18,
                            ),
                            label: Text(
                              allVisibleSelected
                                  ? '全解除'
                                  : '表示中を全選択 (${deletableItems.length})',
                            ),
                            onPressed: deletableItems.isEmpty
                                ? null
                                : () {
                                    if (allVisibleSelected) {
                                      widget.onSetBatchSelection(const {});
                                    } else {
                                      widget.onSetBatchSelection({
                                        for (final d in deletableItems) d.key,
                                      });
                                    }
                                  },
                          ),
                          TextButton(
                            key: const ValueKey('titles_batch_cancel_button'),
                            onPressed: widget.onExitSelectionMode,
                            child: const Text('終了'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: listView),
                ],
              )
            : listView;
        if (!twoPane) return listSection;
        RecordedTitle? selected;
        RegisteredNasne? selectedOwner;
        for (final t in view) {
          final owner = ownerByTitle[t] ?? reg;
          if (ownedItemKey(owner, t.id) == widget.selectedKey) {
            selected = t;
            selectedOwner = owner;
            break;
          }
        }
        return Row(
          children: [
            Expanded(flex: 5, child: listSection),
            const VerticalDivider(thickness: 1, width: 1),
            Expanded(
              flex: 6,
              child: selected == null || selectedOwner == null
                  ? const Center(child: Text('タイトルを選択してください'))
                  : TitleDetailView(
                      reg: selectedOwner,
                      title: selected,
                      showNasneName: isMultiNasne,
                      playFocusNode: widget.detailPlayFocusNode,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ClassicTitleItemRow extends StatefulWidget {
  const _ClassicTitleItemRow({
    super.key,
    required this.owner,
    required this.title,
    required this.channelNumber,
    required this.channelLogo,
    required this.ownerSuffix,
    required this.filter,
    required this.selectionMode,
    required this.deletable,
    required this.selected,
    required this.isBatchChecked,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleBatch,
  });

  final RegisteredNasne owner;
  final RecordedTitle title;
  final String? channelNumber;
  final Uint8List? channelLogo;
  final String ownerSuffix;
  final TitleListFilter filter;
  final bool selectionMode;
  final bool deletable;
  final bool selected;
  final bool isBatchChecked;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onToggleBatch;

  @override
  State<_ClassicTitleItemRow> createState() => _ClassicTitleItemRowState();
}

class _ClassicTitleItemRowState extends State<_ClassicTitleItemRow> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.title;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final focusColor = isDark ? Colors.amberAccent : Colors.amber;
    final selectedBg = widget.selected
        ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
        : _hovered
        ? theme.colorScheme.onSurface.withValues(alpha: 0.04)
        : Colors.transparent;

    final baseMeta =
        '${t.scheduledStart != null ? formatDateTimeJst(t.scheduledStart!) : ''}'
        '${t.scheduledDurationSeconds != null ? ' (${formatDurationSeconds(t.scheduledDurationSeconds!)})' : ''}'
        '${widget.ownerSuffix}'
        '${widget.selectionMode && !widget.deletable ? (t.recordingFlag ? ' · 録画中（選択不可）' : ' · 保護中（選択不可）') : ''}';
    final detailSnippet =
        widget.filter.searchDescription && widget.filter.query.trim().isNotEmpty
        ? extractTitleDetailSearchSnippet(t, widget.filter.query)
        : null;
    final hasChannelMetaUnderThumb =
        widget.channelLogo != null || widget.channelNumber != null;
    final fallbackChannelName =
        widget.channelLogo == null &&
            t.channelName != null &&
            t.channelName!.trim().isNotEmpty
        ? t.channelName!.trim()
        : null;

    final metaTextStyle = appDateTimeTextStyle(
      theme.textTheme.bodySmall?.copyWith(
        fontSize: 11.5,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final hasRightIndicators =
        t.protectFlag || t.newFlag || t.copyCountRemaining != null;

    return TorneRemoteCardFocus(
      enableRemoteLongPress: !widget.selectionMode,
      onFocusChange: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      onHoverChange: (v) {
        if (_hovered != v) setState(() => _hovered = v);
      },
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: Container(
        decoration: BoxDecoration(
          color: selectedBg,
          borderRadius: BorderRadius.circular(8),
          border: _focused ? Border.all(color: focusColor, width: 2.5) : null,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: _focused ? 11.5 : 14,
          vertical: _focused ? 7.5 : 10,
        ),
        child: Opacity(
          opacity: widget.selectionMode && !widget.deletable ? 0.55 : 1.0,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.selectionMode)
                Padding(
                  padding: const EdgeInsets.only(right: 4, top: 2),
                  child: ExcludeFocus(
                    child: Checkbox(
                      value: widget.isBatchChecked,
                      onChanged: widget.deletable
                          ? (_) => widget.onToggleBatch()
                          : null,
                    ),
                  ),
                ),
              SizedBox(
                width: 72,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ClassicThumbBox(reg: widget.owner, title: t),
                    if (hasChannelMetaUnderThumb) ...[
                      const SizedBox(height: 3),
                      SizedBox(
                        width: 72,
                        height: 16,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (widget.channelLogo != null) ...[
                                ChannelLogoPlate(
                                  bytes: widget.channelLogo!,
                                  width: 26,
                                  height: 15,
                                  darkSurface: isDark,
                                ),
                                if (widget.channelNumber != null)
                                  const SizedBox(width: 4),
                              ],
                              if (widget.channelNumber != null)
                                Text(
                                  widget.channelNumber!,
                                  style: appChannelNumberTextStyle(
                                    theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontSize: 11,
                                      height: 1.05,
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
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    BroadcastTitleLine(
                      rawTitle: t.title,
                      maxLines: 2,
                      darkSurface: isDark,
                      highlightQuery: widget.filter.searchTitle
                          ? widget.filter.query
                          : null,
                    ),
                    const SizedBox(height: 3),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            baseMeta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: metaTextStyle,
                          ),
                        ),
                        if (hasRightIndicators) ...[
                          const SizedBox(width: 6),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (t.protectFlag)
                                Icon(
                                  Icons.lock,
                                  size: 14,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              if (t.newFlag)
                                const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(Icons.fiber_new, size: 16),
                                ),
                              if (t.copyCountRemaining != null)
                                Padding(
                                  padding: const EdgeInsets.only(left: 5),
                                  child: Text(
                                    '残り ${t.copyCountRemaining} 回',
                                    style: appCountTextStyle(
                                      theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 11.5,
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                    if (fallbackChannelName != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        fallbackChannelName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: appChannelNameTextStyle(
                          theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                    if (detailSnippet != null) ...[
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          children: buildHighlightedTextSpans(
                            detailSnippet,
                            widget.filter.query,
                            baseStyle: appDetailBodyTextStyle(
                              theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            highlightBg: isDark
                                ? const Color(
                                    0xFFFFD54F,
                                  ).withValues(alpha: 0.38)
                                : const Color(0xFFFFF176),
                            highlightFg: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClassicThumbBox extends ConsumerWidget {
  const _ClassicThumbBox({required this.reg, required this.title});

  final RegisteredNasne reg;
  final RecordedTitle title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    if (title.recordingFlag) {
      return Container(
        width: 72,
        height: 40,
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.fiber_manual_record,
          size: 20,
          color: theme.colorScheme.error,
        ),
      );
    }
    final fallback = Container(
      width: 72,
      height: 40,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(4),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.movie_outlined,
        size: 22,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final bytes = ref
        .watch(titleThumbnailProvider((reg: reg, titleId: title.id)))
        .value;
    if (bytes == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: NasneThumbnailImage(
        bytes: bytes,
        width: 72,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _ClassicTitleGroupRow extends StatefulWidget {
  const _ClassicTitleGroupRow({
    super.key,
    required this.group,
    required this.expanded,
    required this.onTap,
  });

  final TitleGroup group;
  final bool expanded;
  final VoidCallback onTap;

  @override
  State<_ClassicTitleGroupRow> createState() => _ClassicTitleGroupRowState();
}

class _ClassicTitleGroupRowState extends State<_ClassicTitleGroupRow> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;
    final focusColor = isDark ? Colors.amberAccent : Colors.amber;
    final group = widget.group;
    final earliest = group.earliestStart;
    final latest = group.latestStart;
    final String? dateRange;
    if (earliest != null && latest != null) {
      final earliestText = formatDateJst(earliest);
      final latestText = formatDateJst(latest);
      dateRange = earliestText == latestText
          ? earliestText
          : '$earliestText 〜 $latestText';
    } else {
      dateRange = null;
    }

    final baseBg = isDark
        ? colorScheme.surfaceContainerHigh.withValues(alpha: 0.45)
        : const Color(0xFFF7F5EC);

    return TorneRemoteCardFocus(
      onFocusChange: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      onHoverChange: (v) {
        if (_hovered != v) setState(() => _hovered = v);
      },
      onTap: widget.onTap,
      child: Container(
        decoration: BoxDecoration(
          color: _hovered
              ? Color.alphaBlend(
                  colorScheme.onSurface.withValues(alpha: 0.04),
                  baseBg,
                )
              : baseBg,
          borderRadius: BorderRadius.circular(8),
          border: _focused ? Border.all(color: focusColor, width: 2.5) : null,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: _focused ? 11.5 : 14,
          vertical: _focused ? 7.5 : 10,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 72,
              height: 40,
              child: Center(
                child: Icon(
                  widget.expanded ? Icons.folder_open : Icons.folder,
                  color: colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    group.label,
                    style: appProgramTitleTextStyle(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          dateRange ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: appDateTimeTextStyle(
                            theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11.5,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (group.allProtected)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.lock,
                            size: 14,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (group.hasUnwatched)
                        const Padding(
                          padding: EdgeInsets.only(right: 5),
                          child: Icon(Icons.fiber_new, size: 16),
                        ),
                      Text(
                        '全 ${group.titles.length} 本',
                        style: appCountTextStyle(
                          theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        widget.expanded ? Icons.expand_less : Icons.expand_more,
                        size: 20,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
