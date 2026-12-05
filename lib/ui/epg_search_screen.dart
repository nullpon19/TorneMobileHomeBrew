/// Programme search screen (plan 86, plan 85 item 8):
/// searches terrestrial, BS, and CS EPG guides together in torne-inspired cards,
/// using the unified 3-band translucent header, `56px` dark back tab, empty
/// prompt prior to input, red keyword highlight, and shared modals/drawer.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import 'epg_screen.dart';
import 'epg_search.dart';
import 'epg_search_classic_view.dart';
import 'epg_title_badges.dart';
import 'epg_torne_modals.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_screen.dart';
import 'multi_nasne_policy.dart';
import 'torne_theme.dart';
import 'torne_widgets.dart';
import 'widgets.dart';

class EpgSearchScreen extends ConsumerStatefulWidget {
  const EpgSearchScreen({super.key, required this.reg});

  final RegisteredNasne reg;

  @override
  ConsumerState<EpgSearchScreen> createState() => _EpgSearchScreenState();
}

class _EpgSearchScreenState extends ConsumerState<EpgSearchScreen> {
  final _queryController = TextEditingController();

  String _appliedQuery = '';
  Timer? _debounce;
  int? _genreLevel1;

  EpgSearchIndex? _index;
  EpgGuide? _indexedTerrestrial;
  EpgGuide? _indexedBs;
  EpgGuide? _indexedCs;

  static const Duration queryDebounce = Duration(milliseconds: 200);

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(queryDebounce, () {
      if (mounted) setState(() => _appliedQuery = value);
    });
  }

  void _clearQuery() {
    _debounce?.cancel();
    _queryController.clear();
    setState(() => _appliedQuery = '');
  }

  void _resetAll() {
    _debounce?.cancel();
    _queryController.clear();
    setState(() {
      _appliedQuery = '';
      _genreLevel1 = null;
    });
  }

  EpgSearchIndex _indexFor(EpgGuide? terrestrial, EpgGuide? bs, EpgGuide? cs) {
    if (_index == null ||
        !identical(terrestrial, _indexedTerrestrial) ||
        !identical(bs, _indexedBs) ||
        !identical(cs, _indexedCs)) {
      _index = EpgSearchIndex.fromGuides([?terrestrial, ?bs, ?cs]);
      _indexedTerrestrial = terrestrial;
      _indexedBs = bs;
      _indexedCs = cs;
    }
    return _index!;
  }

  String _bandShortLabel(int broadcastingType) => switch (broadcastingType) {
    bsBroadcastingType => 'BS',
    csBroadcastingType => 'CS',
    _ => '地上',
  };

  Uint8List? _logoForChannel(Channel channel) {
    final logos = switch (channel.broadcastingType) {
      bsBroadcastingType =>
        ref.watch(bsChannelLogosProvider(widget.reg)).value ??
        const <int, List<int>>{},
      csBroadcastingType =>
        ref.watch(csChannelLogosProvider(widget.reg)).value ??
        const <int, List<int>>{},
      _ =>
        ref.watch(channelLogosProvider(widget.reg)).value ??
        const <int, List<int>>{},
    };
    final raw = logos[channel.serviceId];
    if (raw == null || raw.isEmpty) return null;
    final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
    return normalizeAribLogoPng(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final uiStyle = ref.watch(appUiStyleProvider);
    setAppTorneTypography(uiStyle.isTorne);
    if (uiStyle.isClassic) {
      return EpgSearchClassicView(reg: widget.reg);
    }
    final p = TornePalette.of(context);
    final uiMode = ref.watch(uiControlModeProvider);
    final terrestrialAsync = ref.watch(epgGuideProvider(widget.reg));
    final bsAsync = ref.watch(bsEpgGuideProvider(widget.reg));
    final csChannels = ref.watch(csChannelsProvider(widget.reg)).value;
    final hasCs = csChannels != null && csChannels.isNotEmpty;
    final csAsync = hasCs ? ref.watch(csEpgGuideProvider(widget.reg)) : null;

    final terrestrial = terrestrialAsync.value;
    final bs = bsAsync.value;
    final cs = csAsync?.value;
    final guides = <EpgGuide>[?terrestrial, ?bs, ?cs];
    final index = _indexFor(terrestrial, bs, cs);
    final genreValues = index.genreValues;
    final genre = genreValues.contains(_genreLevel1) ? _genreLevel1 : null;
    final searched = _appliedQuery.trim().isNotEmpty || genre != null;
    final hits = searched
        ? index.search(query: _appliedQuery, genreLevel1: genre)
        : const <EpgSearchHit>[];

    final topInset = MediaQuery.paddingOf(context).top;
    final headerTotalH = topInset + 118.0;
    final stripText = searched
        ? '${hits.length}件ヒット（地上・BS・CS）'
        : '地上・BS・CS 横断検索';

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: p.canvasGradient),
        child: Stack(
          children: [
            Positioned.fill(
              child: _buildResults(
                p: p,
                topPadding: headerTotalH + 6,
                terrestrialAsync: terrestrialAsync,
                bsAsync: bsAsync,
                csAsync: csAsync,
                guides: guides,
                searched: searched,
                hits: hits,
              ),
            ),

            // Translucent 3-band overlaid header
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: TorneHeaderDropEntrance(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: topInset + 50,
                        padding: EdgeInsets.only(
                          top: topInset,
                          left: 72,
                          right: 8,
                        ),
                        decoration: BoxDecoration(
                          gradient: p.chromeTopGradient,
                          border: Border(
                            bottom: BorderSide(
                              color: p.isDark
                                  ? Colors.black.withValues(alpha: 0.45)
                                  : Colors.white.withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Center(
                                child: Text(
                                  '番組検索',
                                  style: appDisplayHeadingTextStyle(
                                    TextStyle(
                                      fontSize: 14,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _resetAll,
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              child: Text(
                                'クリア',
                                style: appGothicTextStyle(
                                  TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        height: 22,
                        decoration: BoxDecoration(gradient: p.countStripGradient),
                        alignment: Alignment.center,
                        child: Text(
                          stripText,
                          style: appCountTextStyle(
                            TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: p.textCountStrip,
                            ),
                          ),
                        ),
                      ),
                      Container(
                        height: 46,
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                        decoration: BoxDecoration(gradient: p.searchStripGradient),
                        child: Row(
                          children: [
                            Icon(Icons.search_rounded, size: 20, color: p.textMuted),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Torne3DBox(
                                height: 32,
                                borderRadius: 6,
                                innerRadius: 4,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: uiMode.isTv
                                          ? FireTvTextInputField(
                                              controller: _queryController,
                                              hintText: '番組名・内容・出演者など',
                                              dialogTitle: 'キーワードを入力',
                                              showClearButton: false,
                                              autofocus: true,
                                              frameless: true,
                                              onChanged: (v) => v.isEmpty
                                                  ? _clearQuery()
                                                  : _onQueryChanged(v),
                                            )
                                          : TextField(
                                              controller: _queryController,
                                              autofocus: true,
                                              style: appGothicTextStyle(
                                                TextStyle(
                                                  fontSize: 13,
                                                  color: p.textPrimary,
                                                ),
                                              ),
                                              decoration: InputDecoration(
                                                hintText: '番組名・内容・出演者など',
                                                hintStyle: appGothicTextStyle(
                                                  TextStyle(
                                                    fontSize: 12.5,
                                                    color: p.textMuted,
                                                  ),
                                                ),
                                                border: InputBorder.none,
                                                enabledBorder: InputBorder.none,
                                                focusedBorder: InputBorder.none,
                                                isDense: true,
                                                contentPadding: EdgeInsets.zero,
                                              ),
                                              onChanged: (v) => v.isEmpty
                                                  ? _clearQuery()
                                                  : _onQueryChanged(v),
                                            ),
                                    ),
                                    if (_queryController.text.isNotEmpty)
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _clearQuery,
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                          color: p.textMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Builder(
                              builder: (genreBtnCtx) => Torne3DButton(
                                height: 32,
                                borderRadius: 6,
                                innerRadius: 4,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                onPressed: () async {
                                  final picked = await showTorneGoldDropdown<int>(
                                    context: context,
                                    anchorContext: genreBtnCtx,
                                    items: [
                                      const TorneDropdownItem(
                                        value: -1,
                                        label: '(すべて)',
                                      ),
                                      for (final v in genreValues)
                                        TorneDropdownItem(
                                          value: v,
                                          label: epgSearchGenreLabel(v),
                                        ),
                                    ],
                                    currentValue: genre ?? -1,
                                  );
                                  if (picked == null || !mounted) return;
                                  setState(
                                    () => _genreLevel1 = picked < 0 ? null : picked,
                                  );
                                },
                                child: Text(
                                  genre != null
                                      ? epgSearchGenreLabel(genre)
                                      : 'ジャンル',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: appGothicTextStyle(
                                    TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: genre != null
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: genre != null
                                          ? p.textPrimary
                                          : p.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // 56px tall glossy black back-to-EPG tab with vertically centered text
                  Positioned(
                    top: topInset,
                    left: 8,
                    child: TorneDarkTab(
                      height: 56,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tooltip: '番組表へ戻る',
                      onPressed: () => Navigator.of(context).pop(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const Text(
                            '‹',
                            style: TextStyle(fontSize: 14, height: 1.0),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '番組表',
                            style: appGothicTextStyle(
                              const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                height: 1.0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResults({
    required TornePalette p,
    required double topPadding,
    required AsyncValue<EpgGuide> terrestrialAsync,
    required AsyncValue<EpgGuide> bsAsync,
    required AsyncValue<EpgGuide>? csAsync,
    required List<EpgGuide> guides,
    required bool searched,
    required List<EpgSearchHit> hits,
  }) {
    if (guides.isEmpty) {
      if (terrestrialAsync.isLoading ||
          bsAsync.isLoading ||
          (csAsync?.isLoading ?? false)) {
        return const LoadingView();
      }
      if (terrestrialAsync.hasError ||
          bsAsync.hasError ||
          (csAsync?.hasError ?? false)) {
        return ErrorView(
          message: userMessageForError(
            terrestrialAsync.error ?? bsAsync.error ?? csAsync!.error!,
          ),
          onRetry: () {
            ref.invalidate(epgGuideProvider(widget.reg));
            ref.invalidate(bsEpgGuideProvider(widget.reg));
            ref.invalidate(csEpgGuideProvider(widget.reg));
          },
        );
      }
      return const Center(child: Text('番組表データがありません。'));
    }

    if (!searched) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, topPadding, 24, 24),
          child: Text(
            'キーワードを入力するか、ジャンルを選ぶと、'
            '番組表から番組を探せます。',
            textAlign: TextAlign.center,
            style: appGothicTextStyle(
              TextStyle(fontSize: 13.5, color: p.textSecondary),
            ),
          ),
        ),
      );
    }

    if (hits.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.only(top: topPadding),
          child: Text(
            '見つかりませんでした。',
            style: appGothicTextStyle(
              TextStyle(fontSize: 13.5, color: p.textSecondary),
            ),
          ),
        ),
      );
    }

    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final activeRegs = regs.length > 1 ? regs : <RegisteredNasne>[widget.reg];
    final isMultiNasne = activeRegs.length > 1;
    final ownedSchedules = <OwnedRecordSchedule>[
      for (final r in activeRegs)
        for (final s
            in (ref.watch(schedulesProvider(r)).value ??
                const <RecordSchedule>[]))
          OwnedRecordSchedule(reg: r, schedule: s),
    ];

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(10, topPadding, 10, 72),
      itemCount: hits.length,
      itemBuilder: (context, index) {
        final hit = hits[index];
        final event = hit.event;
        final matched = findMatchingOwnedSchedule(
          ownedSchedules,
          hit.channel,
          event,
        );
        final isReserved = matched != null;
        final jstStart = jstWallClock(event.start);
        final hrColor = torneEpgHourColor(jstStart.hour);
        final stripeColor = isReserved ? const Color(0xFFF58A08) : hrColor;
        final minStr = jstStart.minute.toString().padLeft(2, '0');
        final chLogo = _logoForChannel(hit.channel);
        final chNum = formatChannelNumber3Digit(hit.channel.channelNumber);
        final bandLabel = _bandShortLabel(hit.channel.broadcastingType);
        final excerpt = (event.shortText?.trim().isNotEmpty == true)
            ? event.shortText!.trim()
            : event.description?.trim();

        void openDetail() {
          showEpgEventDetail(
            context,
            reg: widget.reg,
            channel: hit.channel,
            channelName: hit.channelName,
            event: event,
            existingSchedule: matched?.schedule,
            existingScheduleReg: matched?.reg,
            reservedNasneName: isMultiNasne && matched != null
                ? nasneDisplayLabel(matched.reg)
                : null,
            channelLogo: chLogo,
            channelNumber: chNum,
            onWatch: () => openLiveChannelForEpg(
              context,
              ref,
              reg: widget.reg,
              channel: hit.channel,
            ),
          );
        }

        void openDrawer() {
          unawaited(
            openTorneEpgActionDrawer(
              context: context,
              ref: ref,
              reg: widget.reg,
              activeRegs: activeRegs,
              channel: hit.channel,
              event: event,
              channelLogo: chLogo,
              channelNumber: chNum,
              matchedOwned: matched,
              onWatch: () => openLiveChannelForEpg(
                context,
                ref,
                reg: widget.reg,
                channel: hit.channel,
              ),
              onOpenDetail: openDetail,
            ),
          );
        }

        return _TorneEpgSearchHitCard(
          onTap: openDetail,
          onLongPress: openDrawer,
          focusColor: p.focusAmber,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              decoration: BoxDecoration(
                gradient: p.cardSingleGradient,
                borderRadius: BorderRadius.circular(6),
                boxShadow: p.cardShadows,
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(width: 4, color: stripeColor),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Container(
                                  width: 15,
                                  height: 15,
                                  color: hrColor,
                                  alignment: Alignment.center,
                                  child: Text(
                                    minStr,
                                    style: appDateTimeTextStyle(
                                      const TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        height: 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                if (chLogo != null) ...[
                                  ChannelLogoPlate(
                                    bytes: chLogo,
                                    width: 24,
                                    height: 14,
                                    darkSurface: p.isDark,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                if (chNum != null) ...[
                                  Text(
                                    chNum,
                                    style: appChannelNumberTextStyle(
                                      TextStyle(
                                        fontSize: 12,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: BroadcastTitleLine(
                                    rawTitle: event.title ?? '番組情報なし',
                                    maxLines: 1,
                                    darkSurface: p.isDark,
                                    highlightQuery: _appliedQuery,
                                    style: appProgramTitleTextStyle(
                                      TextStyle(
                                        fontSize: 13,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.isDark
                                        ? Colors.white.withValues(alpha: 0.1)
                                        : Colors.black.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Text(
                                    bandLabel,
                                    style: appDateTimeTextStyle(
                                      TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: p.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                                if (isReserved) ...[
                                  const SizedBox(width: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      gradient: const LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color(0xFFFFA818),
                                          Color(0xFFEB7500),
                                        ],
                                      ),
                                    ),
                                    child: Text(
                                      '予約中',
                                      style: appGothicTextStyle(
                                        const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Container(
                              height: 1,
                              color: p.isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.12),
                            ),
                            Container(
                              height: 1,
                              color: p.isDark
                                  ? Colors.black.withValues(alpha: 0.28)
                                  : Colors.white.withValues(alpha: 0.85),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${formatDateTimeWithWeekdayJst(event.start)} 〜 '
                                    '${formatTimeJst(event.end)} · ${hit.channelName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: appDateTimeTextStyle(
                                      TextStyle(
                                        fontSize: 11,
                                        color: p.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (excerpt != null && excerpt.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                excerpt,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: appDetailBodyTextStyle(
                                  TextStyle(
                                    fontSize: 11,
                                    color: p.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TorneEpgSearchHitCard extends StatefulWidget {
  const _TorneEpgSearchHitCard({
    required this.onTap,
    required this.onLongPress,
    required this.focusColor,
    required this.child,
  });

  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Color focusColor;
  final Widget child;

  @override
  State<_TorneEpgSearchHitCard> createState() => _TorneEpgSearchHitCardState();
}

class _TorneEpgSearchHitCardState extends State<_TorneEpgSearchHitCard> {
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedScale(
        scale: _pressed ? 0.994 : 1.0,
        duration: const Duration(milliseconds: 100),
        child: Builder(
          builder: (cardCtx) => TorneRemoteCardFocus(
            onFocusChange: (v) {
              if (_focused != v) setState(() => _focused = v);
            },
            onPressChange: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onTap: () {
              showTorneTapRing(
                cardCtx,
                borderRadius: BorderRadius.circular(6),
              );
              widget.onTap();
            },
            onLongPress: widget.onLongPress,
            child: Container(
              decoration: _focused
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: widget.focusColor, width: 2.4),
                    )
                  : null,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
