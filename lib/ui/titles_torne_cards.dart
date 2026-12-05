/// Torne-style recorded title cards, animated folder containers, and the
/// double-rim filter modal (`検索条件設定`) ported from the finalized prototype.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import 'epg_title_badges.dart';
import 'format.dart';
import 'title_list_filter.dart';
import 'torne_theme.dart';
import 'torne_widgets.dart';
import 'widgets.dart';

/// Shared thumbnail avatar supporting circular protruding torne disc (`circle`)
/// and compact 16:9 rectangular frame (`rect`) with 8-dot comet spinner.
class TorneTitleThumbAvatar extends ConsumerWidget {
  const TorneTitleThumbAvatar({
    super.key,
    required this.reg,
    required this.title,
    required this.shape,
  });

  final RegisteredNasne reg;
  final RecordedTitle title;
  final TitleThumbShape shape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = TornePalette.of(context);
    final isCircle = shape == TitleThumbShape.circle;
    final double width = isCircle ? 46 : 68;
    final double height = isCircle ? 46 : 38;
    final double borderW = isCircle ? 3.0 : 1.5;
    final borderColor = p.isDark
        ? const Color(0xFF343946)
        : const Color(0xFFEEEFF1);

    final Widget inner;
    if (title.recordingFlag) {
      inner = Container(
        color: const Color(0xFF2B1A1E),
        child: Center(
          child: Icon(
            Icons.fiber_manual_record,
            size: isCircle ? 22 : 18,
            color: Colors.redAccent,
          ),
        ),
      );
    } else {
      final asyncThumb = ref.watch(
        titleThumbnailProvider((reg: reg, titleId: title.id)),
      );
      final bytes = asyncThumb.value;
      if (asyncThumb.isLoading && bytes == null) {
        inner = const TorneThumbSpinner();
      } else if (bytes != null) {
        inner = NasneThumbnailImage(
          bytes: bytes,
          width: width,
          height: height,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _fallbackPlaceholder(isCircle),
        );
      } else {
        inner = _fallbackPlaceholder(isCircle);
      }
    }

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: isCircle ? null : BorderRadius.circular(4),
        border: Border.all(color: borderColor, width: borderW),
        boxShadow: isCircle
            ? const [
                BoxShadow(color: Color(0x6B000000), blurRadius: 2.5),
                BoxShadow(
                  color: Color(0x47000000),
                  blurRadius: 5,
                  offset: Offset(0, 2),
                ),
              ]
            : const [
                BoxShadow(color: Color(0x40000000), blurRadius: 3),
              ],
      ),
      child: isCircle
          ? ClipOval(child: inner)
          : ClipRRect(borderRadius: BorderRadius.circular(2.5), child: inner),
    );
  }

  Widget _fallbackPlaceholder(bool isCircle) {
    return Container(
      color: const Color(0xFF2F333D),
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: isCircle ? 20 : 18,
          color: Colors.white70,
        ),
      ),
    );
  }
}

/// Official torne single recorded-title card (`TorneSingleTitleCard`).
class TorneSingleTitleCard extends StatefulWidget {
  const TorneSingleTitleCard({
    super.key,
    required this.reg,
    required this.title,
    required this.unitNumber,
    required this.showNasneBadge,
    required this.thumbShape,
    required this.channelLogo,
    required this.channelNumber,
    required this.selected,
    required this.checked,
    required this.showCheckCircle,
    required this.deletableInSelection,
    required this.selectionMode,
    required this.searchQuery,
    required this.searchTitle,
    required this.detailSnippet,
    required this.onTap,
    this.onLongPress,
    this.onToggleCheck,
    this.indentedChild = false,
  });

  final RegisteredNasne reg;
  final RecordedTitle title;
  final int unitNumber;
  final bool showNasneBadge;
  final TitleThumbShape thumbShape;
  final Uint8List? channelLogo;
  final String? channelNumber;
  final bool selected;
  final bool checked;
  final bool showCheckCircle;
  final bool deletableInSelection;
  final bool selectionMode;
  final String searchQuery;
  final bool searchTitle;
  final String? detailSnippet;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleCheck;
  final bool indentedChild;

  @override
  State<TorneSingleTitleCard> createState() => _TorneSingleTitleCardState();
}

class _TorneSingleTitleCardState extends State<TorneSingleTitleCard> {
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final isCircle = widget.thumbShape == TitleThumbShape.circle;
    final double cardLeftMargin = isCircle ? 30.0 : 10.0;
    const double cardRightMargin = 10.0;
    final t = widget.title;
    final newKind = resolveTitleNewBadgeKind(t);

    final metaText = _buildMetaLine();
    final statusIcons = _buildStatusIcons(p);
    final mutedForSelection =
        widget.selectionMode && !widget.deletableInSelection;

    return Padding(
      padding: EdgeInsets.only(
        left: widget.indentedChild ? 6 : 0,
        top: 6,
        bottom: 3,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            margin: EdgeInsets.only(
              left: cardLeftMargin,
              right: cardRightMargin,
            ),
            child: AnimatedScale(
              scale: _pressed ? 0.994 : 1.0,
              duration: const Duration(milliseconds: 100),
              child: Builder(
                builder: (cardCtx) => TorneRemoteCardFocus(
                  enableRemoteLongPress: !widget.selectionMode,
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
                  child: Opacity(
                    opacity: mutedForSelection ? 0.56 : 1.0,
                    child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                        padding: EdgeInsets.fromLTRB(
                          isCircle ? 22 : 8,
                          5,
                          newKind != TorneNewBadgeKind.none ? 16 : 12,
                          5,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          gradient: p.cardSingleGradient,
                          border: Border.all(
                            color: _focused
                                ? p.focusAmber
                                : widget.selected
                                ? const Color(0xFFEC4899)
                                : (p.isDark
                                      ? Colors.white.withValues(alpha: 0.09)
                                      : Colors.white.withValues(alpha: 0.95)),
                            width: _focused ? 2.4 : (widget.selected ? 1.8 : 1.8),
                          ),
                          boxShadow: [
                            ...p.cardShadows,
                            if (_focused)
                              BoxShadow(
                                color: p.focusAmber.withValues(alpha: 0.25),
                                blurRadius: 8,
                                spreadRadius: 2,
                              ),
                          ],
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (!isCircle) ...[
                              TorneTitleThumbAvatar(
                                reg: widget.reg,
                                title: t,
                                shape: widget.thumbShape,
                              ),
                              const SizedBox(width: 9),
                            ],
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      if (widget.channelLogo != null) ...[
                                        ChannelLogoPlate(
                                          bytes: widget.channelLogo!,
                                          width: 26,
                                          height: 15,
                                          darkSurface: p.isDark,
                                        ),
                                        const SizedBox(width: 5),
                                      ],
                                      if (widget.channelNumber != null) ...[
                                        Text(
                                          widget.channelNumber!,
                                          style: appChannelNumberTextStyle(
                                            TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: p.textPrimary,
                                              height: 1.1,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                      ],
                                      Expanded(
                                        child: BroadcastTitleLine(
                                          rawTitle: t.title,
                                          maxLines: 1,
                                          darkSurface: p.isDark,
                                          highlightQuery: widget.searchTitle
                                              ? widget.searchQuery
                                              : null,
                                          style: appProgramTitleTextStyle(
                                            TextStyle(
                                              fontSize: 13,
                                              color: p.textPrimary,
                                              height: 1.24,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (statusIcons != null) ...[
                                        const SizedBox(width: 6),
                                        statusIcons,
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  // Continuous full-width etched divider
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
                                  Text(
                                    metaText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: appDateTimeTextStyle(
                                      TextStyle(
                                        fontSize: 11.5,
                                        color: p.textSecondary,
                                      ),
                                    ),
                                  ),
                                  if (widget.detailSnippet != null) ...[
                                    const SizedBox(height: 2),
                                    Text.rich(
                                      TextSpan(
                                        children: buildHighlightedTextSpans(
                                          widget.detailSnippet!,
                                          widget.searchQuery,
                                          baseStyle: appDetailBodyTextStyle(
                                            TextStyle(
                                              fontSize: 11,
                                              color: p.textMuted,
                                            ),
                                          ),
                                          highlightBg: Colors.transparent,
                                          highlightFg: const Color(0xFFD92B38),
                                          boldMatch: true,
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
                  ),
                ),
              ),
            ),

          // Protruding circular thumbnail overlapping card left edge
          if (isCircle)
            Positioned(
              left: 4,
              top: 0,
              bottom: 0,
              child: Center(
                child: IgnorePointer(
                  child: TorneTitleThumbAvatar(
                    reg: widget.reg,
                    title: t,
                    shape: widget.thumbShape,
                  ),
                ),
              ),
            ),

          // Top-left concave circular selection check button
          if (widget.showCheckCircle)
            Positioned(
              left: isCircle ? 0 : 0,
              top: -4,
              child: ExcludeFocus(
                child: Opacity(
                  opacity: mutedForSelection ? 0.35 : 1.0,
                  child: TorneCircleCheck(
                    checked: widget.checked,
                    highlighted: _focused && widget.selectionMode,
                    onTap: mutedForSelection
                        ? widget.onTap
                        : (widget.onToggleCheck ?? widget.onTap),
                  ),
                ),
              ),
            ),

          // Protruding right-edge jagged NEW starburst badge
          if (newKind != TorneNewBadgeKind.none)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: Center(child: TorneNewBadge(kind: newKind)),
            ),
        ],
      ),
    );
  }

  String _buildMetaLine() {
    final t = widget.title;
    final parts = <String>[
      if (t.scheduledStart != null)
        formatDateTimeWithWeekdayJst(t.scheduledStart!),
      if (t.scheduledDurationSeconds != null)
        '(${formatDurationSeconds(t.scheduledDurationSeconds!)})',
      if (widget.selectionMode && !widget.deletableInSelection)
        t.recordingFlag ? '· 録画中（選択不可）' : '· 保護中（選択不可）',
    ];
    return parts.join(' ');
  }

  Widget? _buildStatusIcons(TornePalette p) {
    final t = widget.title;
    final icoColor = p.isDark ? p.textMuted : const Color(0xFF9A9C9F);
    final items = <Widget>[
      if (t.protectFlag) TorneLockIcon(color: icoColor),
      if (widget.showNasneBadge)
        TorneNasneIcon(unitNumber: widget.unitNumber, color: icoColor),
      if (t.copyCountRemaining != null)
        TorneCopyIcon(copyLeft: t.copyCountRemaining!, color: icoColor),
    ];
    if (items.isEmpty) return null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          items[i],
        ],
      ],
    );
  }
}

/// Official torne series folder card with top-left gold tab, gold bevel border,
/// protruding NEW starburst, and smooth AnimatedSize expansion over a vertical
/// gold spine connecting child cards.
class TorneFolderTitleCard extends StatefulWidget {
  const TorneFolderTitleCard({
    super.key,
    required this.group,
    required this.expanded,
    required this.checked,
    required this.showCheckCircle,
    required this.onTap,
    this.onLongPress,
    this.onToggleCheck,
    required this.childrenBuilder,
  });

  final TitleGroup group;
  final bool expanded;
  final bool checked;
  final bool showCheckCircle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleCheck;
  final List<Widget> Function() childrenBuilder;

  @override
  State<TorneFolderTitleCard> createState() => _TorneFolderTitleCardState();
}

class _TorneFolderTitleCardState extends State<TorneFolderTitleCard>
    with SingleTickerProviderStateMixin {
  bool _focused = false;
  bool _pressed = false;
  late final AnimationController _expandController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: widget.expanded ? 1.0 : 0.0,
  );
  late final Animation<double> _expandCurve = CurvedAnimation(
    parent: _expandController,
    curve: const Cubic(0.22, 1.0, 0.36, 1.0),
  );
  late final Animation<double> _spineFade = CurvedAnimation(
    parent: _expandController,
    curve: const Interval(0.0, 0.48, curve: Curves.easeOut),
  );
  late final Animation<double> _childrenFade = CurvedAnimation(
    parent: _expandController,
    curve: const Interval(0.12, 1.0, curve: Curves.easeOut),
  );

  @override
  void initState() {
    super.initState();
    _expandController.addStatusListener((status) {
      if ((status == AnimationStatus.dismissed ||
              status == AnimationStatus.completed) &&
          mounted) {
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant TorneFolderTitleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != oldWidget.expanded) {
      if (widget.expanded) {
        unawaited(_expandController.forward());
      } else {
        unawaited(_expandController.reverse());
      }
    }
  }

  @override
  void dispose() {
    _expandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final g = widget.group;
    final earliest = g.earliestStart;
    final latest = g.latestStart;
    final String? dateRange;
    if (earliest != null && latest != null) {
      final a = formatDateJst(earliest);
      final b = formatDateJst(latest);
      dateRange = a == b ? a : '$a 〜 $b';
    } else {
      dateRange = null;
    }

    final newKind = resolveFolderNewBadgeKind(g.titles);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 2),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Top-left protruding folder tab
              Positioned(
                top: -6,
                left: 18,
                child: Container(
                  width: 64,
                  height: 7,
                  decoration: BoxDecoration(
                    gradient: p.folderTabGradient,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      topRight: Radius.circular(9),
                    ),
                    border: Border(
                      top: BorderSide(color: p.cardFolderBorder, width: 1.5),
                      left: BorderSide(color: p.cardFolderBorder, width: 1.5),
                      right: BorderSide(color: p.cardFolderBorder, width: 1.5),
                    ),
                  ),
                ),
              ),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 8),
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
                    constraints: const BoxConstraints(minHeight: 50),
                          padding: EdgeInsets.fromLTRB(
                            18,
                            6,
                            newKind != TorneNewBadgeKind.none ? 18 : 14,
                            6,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            gradient: p.cardFolderGradient,
                            border: Border.all(
                              color: _focused
                                  ? p.focusAmber
                                  : p.cardFolderBorder,
                              width: _focused ? 2.4 : 1.5,
                            ),
                            boxShadow: p.cardFolderShadows,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      g.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: appProgramTitleTextStyle(
                                        TextStyle(
                                          fontSize: 13.5,
                                          color: p.textPrimary,
                                          height: 1.24,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (g.allProtected) ...[
                                    const SizedBox(width: 6),
                                    TorneLockIcon(
                                      color: p.isDark
                                          ? p.textMuted
                                          : const Color(0xFF9A9C9F),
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
                                      dateRange ?? '',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: appDateTimeTextStyle(
                                        TextStyle(
                                          fontSize: 11.5,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '全 ${g.titles.length} 本',
                                    style: appCountTextStyle(
                                      TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: p.textFolderCount,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.showCheckCircle)
                Positioned(
                  left: 2,
                  top: -4,
                  child: ExcludeFocus(
                    child: TorneCircleCheck(
                      checked: widget.checked,
                      onTap: widget.onToggleCheck ?? widget.onTap,
                    ),
                  ),
                ),
              if (newKind != TorneNewBadgeKind.none)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: Center(child: TorneNewBadge(kind: newKind)),
                ),
            ],
          ),
        ),
        SizeTransition(
          sizeFactor: _expandCurve,
          alignment: Alignment.topCenter,
          child: (widget.expanded || !_expandController.isDismissed)
              ? AnimatedBuilder(
                  animation: _expandController,
                  builder: (_, child) {
                    final t = _expandCurve.value;
                    final matrix = Matrix4.identity()
                      ..translateByDouble(0.0, -14.0 * (1.0 - t), 0.0, 1.0)
                      ..scaleByDouble(0.92 + 0.08 * t, 1.0, 1.0, 1.0);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Vertical gold spine linking child items
                        Positioned(
                          left: 30,
                          top: 0,
                          bottom: 10,
                          width: 13,
                          child: FadeTransition(
                            opacity: _spineFade,
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: p.folderSpineGradient,
                                borderRadius: const BorderRadius.vertical(
                                  bottom: Radius.circular(6),
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x47000000),
                                    blurRadius: 5,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        FadeTransition(
                          opacity: _childrenFade,
                          child: Transform(
                            alignment: Alignment.topLeft,
                            transform: matrix,
                            child: child,
                          ),
                        ),
                      ],
                    );
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: widget.childrenBuilder(),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// Filter modal result callback / mutable session invoked by `[•••]`.
Future<void> showTorneTitleFilterDialog({
  required BuildContext context,
  required List<String> channelChoices,
  required List<String> genreChoices,
  required List<RegisteredNasne> activeRegs,
  required String? initialChannelKey,
  required String? initialGenre,
  required int? initialWeekday,
  required String? initialNasneHost,
  required bool initialUnwatchedOnly,
  required bool initialLockedOnly,
  required bool initialSearchTitle,
  required bool initialSearchDescription,
  required bool initialGroupTitles,
  required void Function({
    String? channelKey,
    String? genre,
    int? weekday,
    String? nasneHost,
    bool? unwatchedOnly,
    bool? lockedOnly,
    bool? searchTitle,
    bool? searchDescription,
    bool? groupTitles,
    bool resetAll,
  })
  onUpdate,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '検索条件設定を閉じる',
    barrierColor: const Color(0x7A000000),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (dialogCtx, _, _) {
      return _TorneTitleFilterModal(
        channelChoices: channelChoices,
        genreChoices: genreChoices,
        activeRegs: activeRegs,
        initialChannelKey: initialChannelKey,
        initialGenre: initialGenre,
        initialWeekday: initialWeekday,
        initialNasneHost: initialNasneHost,
        initialUnwatchedOnly: initialUnwatchedOnly,
        initialLockedOnly: initialLockedOnly,
        initialSearchTitle: initialSearchTitle,
        initialSearchDescription: initialSearchDescription,
        initialGroupTitles: initialGroupTitles,
        onUpdate: onUpdate,
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _TorneTitleFilterModal extends StatefulWidget {
  const _TorneTitleFilterModal({
    required this.channelChoices,
    required this.genreChoices,
    required this.activeRegs,
    required this.initialChannelKey,
    required this.initialGenre,
    required this.initialWeekday,
    required this.initialNasneHost,
    required this.initialUnwatchedOnly,
    required this.initialLockedOnly,
    required this.initialSearchTitle,
    required this.initialSearchDescription,
    required this.initialGroupTitles,
    required this.onUpdate,
  });

  final List<String> channelChoices;
  final List<String> genreChoices;
  final List<RegisteredNasne> activeRegs;
  final String? initialChannelKey;
  final String? initialGenre;
  final int? initialWeekday;
  final String? initialNasneHost;
  final bool initialUnwatchedOnly;
  final bool initialLockedOnly;
  final bool initialSearchTitle;
  final bool initialSearchDescription;
  final bool initialGroupTitles;
  final void Function({
    String? channelKey,
    String? genre,
    int? weekday,
    String? nasneHost,
    bool? unwatchedOnly,
    bool? lockedOnly,
    bool? searchTitle,
    bool? searchDescription,
    bool? groupTitles,
    bool resetAll,
  })
  onUpdate;

  @override
  State<_TorneTitleFilterModal> createState() => _TorneTitleFilterModalState();
}

class _TorneTitleFilterModalState extends State<_TorneTitleFilterModal> {
  static const List<(int, String)> _weekdayChoices = [
    (DateTime.sunday, '日曜日'),
    (DateTime.monday, '月曜日'),
    (DateTime.tuesday, '火曜日'),
    (DateTime.wednesday, '水曜日'),
    (DateTime.thursday, '木曜日'),
    (DateTime.friday, '金曜日'),
    (DateTime.saturday, '土曜日'),
  ];

  late String? _channelKey = widget.initialChannelKey;
  late String? _genre = widget.initialGenre;
  late int? _weekday = widget.initialWeekday;
  late String? _nasneHost = widget.initialNasneHost;
  late bool _unwatchedOnly = widget.initialUnwatchedOnly;
  late bool _lockedOnly = widget.initialLockedOnly;
  late bool _searchTitle = widget.initialSearchTitle;
  late bool _searchDescription = widget.initialSearchDescription;
  late bool _groupTitles = widget.initialGroupTitles;

  void _emit() {
    widget.onUpdate(
      channelKey: _channelKey,
      genre: _genre,
      weekday: _weekday,
      nasneHost: _nasneHost,
      unwatchedOnly: _unwatchedOnly,
      lockedOnly: _lockedOnly,
      searchTitle: _searchTitle,
      searchDescription: _searchDescription,
      groupTitles: _groupTitles,
      resetAll: false,
    );
  }

  String _weekdayLabel(int? wd) {
    if (wd == null) return '曜日';
    for (final (id, label) in _weekdayChoices) {
      if (id == wd) return label;
    }
    return '曜日';
  }

  String _nasneLabel(String? host) {
    if (host == null) return '録画先';
    for (var i = 0; i < widget.activeRegs.length; i++) {
      if (widget.activeRegs[i].host == host) {
        final name = widget.activeRegs[i].friendlyName.trim();
        return name.isNotEmpty ? name : 'nasne ${i + 1}';
      }
    }
    return '録画先';
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final mq = MediaQuery.of(context);
    final multiNasne = widget.activeRegs.length > 1;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          Positioned(
            left: 16,
            bottom: mq.padding.bottom + 22,
            child: TorneCloseFab(
              tooltip: '検索条件設定を閉じる',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: TorneDoubleRimDialog(
                maxWidth: 300,
                maxHeight: mq.size.height * 0.82,
                padding: const EdgeInsets.fromLTRB(10, 11, 10, 10),
                child: FocusScope(
                  autofocus: true,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '検索条件設定',
                          textAlign: TextAlign.center,
                          style: appGothicTextStyle(
                            TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 9),
                        _etchedDivider(p),
                        const SizedBox(height: 10),
                        Builder(
                          builder: (btnCtx) => Torne3DButton(
                            height: 36,
                            autofocus: true,
                            onPressed: () async {
                              final picked = await showTorneGoldDropdown<String>(
                                context: context,
                                anchorContext: btnCtx,
                                items: [
                                  const TorneDropdownItem(
                                    value: '',
                                    label: '(指定なし)',
                                  ),
                                  for (final g in widget.genreChoices)
                                    TorneDropdownItem(value: g, label: g),
                                ],
                                currentValue: _genre ?? '',
                              );
                              if (picked == null || !mounted) return;
                              setState(
                                () => _genre = picked.isEmpty ? null : picked,
                              );
                              _emit();
                            },
                            child: Text(
                              _genre ?? 'ジャンル',
                              style: appGothicTextStyle(
                                TextStyle(
                                  fontSize: 13,
                                  fontWeight: _genre != null
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _genre != null
                                      ? p.textPrimary
                                      : p.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (btnCtx) => Torne3DButton(
                            height: 36,
                            onPressed: () async {
                              final picked = await showTorneGoldDropdown<String>(
                                context: context,
                                anchorContext: btnCtx,
                                items: [
                                  const TorneDropdownItem(
                                    value: '',
                                    label: '(指定なし)',
                                  ),
                                  for (final c in widget.channelChoices)
                                    TorneDropdownItem(value: c, label: c),
                                ],
                                currentValue: _channelKey ?? '',
                              );
                              if (picked == null || !mounted) return;
                              setState(
                                () =>
                                    _channelKey = picked.isEmpty ? null : picked,
                              );
                              _emit();
                            },
                            child: Text(
                              _channelKey ?? 'チャンネル',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appGothicTextStyle(
                                TextStyle(
                                  fontSize: 13,
                                  fontWeight: _channelKey != null
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _channelKey != null
                                      ? p.textPrimary
                                      : p.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (btnCtx) => Torne3DButton(
                            height: 36,
                            onPressed: () async {
                              final picked = await showTorneGoldDropdown<int>(
                                context: context,
                                anchorContext: btnCtx,
                                items: [
                                  const TorneDropdownItem(
                                    value: 0,
                                    label: '(指定なし)',
                                  ),
                                  for (final (id, label) in _weekdayChoices)
                                    TorneDropdownItem(value: id, label: label),
                                ],
                                currentValue: _weekday ?? 0,
                              );
                              if (picked == null || !mounted) return;
                              setState(() => _weekday = picked == 0 ? null : picked);
                              _emit();
                            },
                            child: Text(
                              _weekdayLabel(_weekday),
                              style: appGothicTextStyle(
                                TextStyle(
                                  fontSize: 13,
                                  fontWeight: _weekday != null
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _weekday != null
                                      ? p.textPrimary
                                      : p.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (multiNasne) ...[
                          const SizedBox(height: 8),
                          Builder(
                            builder: (btnCtx) => Torne3DButton(
                              height: 36,
                              onPressed: () async {
                                final picked =
                                    await showTorneGoldDropdown<String>(
                                      context: context,
                                      anchorContext: btnCtx,
                                      items: [
                                        const TorneDropdownItem(
                                          value: '',
                                          label: '(指定なし)',
                                        ),
                                        for (var i = 0;
                                            i < widget.activeRegs.length;
                                            i++)
                                          TorneDropdownItem(
                                            value: widget.activeRegs[i].host,
                                            label: widget.activeRegs[i]
                                                    .friendlyName
                                                    .trim()
                                                    .isNotEmpty
                                                ? widget
                                                      .activeRegs[i]
                                                      .friendlyName
                                                : 'nasne ${i + 1}',
                                          ),
                                      ],
                                      currentValue: _nasneHost ?? '',
                                    );
                                if (picked == null || !mounted) return;
                                setState(
                                  () => _nasneHost = picked.isEmpty
                                      ? null
                                      : picked,
                                );
                                _emit();
                              },
                              child: Text(
                                _nasneLabel(_nasneHost),
                                style: appGothicTextStyle(
                                  TextStyle(
                                    fontSize: 13,
                                    fontWeight: _nasneHost != null
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _nasneHost != null
                                        ? p.textPrimary
                                        : p.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        _checkRow(
                          p: p,
                          label: '新着/未視聴のビデオのみ',
                          checked: _unwatchedOnly,
                          onTap: () {
                            setState(() => _unwatchedOnly = !_unwatchedOnly);
                            _emit();
                          },
                        ),
                        _checkRow(
                          p: p,
                          label: 'ロックされているビデオのみ',
                          checked: _lockedOnly,
                          onTap: () {
                            setState(() => _lockedOnly = !_lockedOnly);
                            _emit();
                          },
                        ),
                        _checkRow(
                          p: p,
                          label: 'シリーズまとめ表示',
                          checked: _groupTitles,
                          onTap: () {
                            setState(() => _groupTitles = !_groupTitles);
                            _emit();
                          },
                        ),
                        _checkRow(
                          p: p,
                          key: const ValueKey(
                            'titles_search_scope_description',
                          ),
                          label: '番組詳細も検索対象に含める',
                          checked: _searchDescription,
                          onTap: () {
                            if (_searchDescription && !_searchTitle) return;
                            setState(
                              () => _searchDescription = !_searchDescription,
                            );
                            _emit();
                          },
                        ),
                        const SizedBox(height: 6),
                        Torne3DButton(
                          height: 36,
                          borderRadius: 999,
                          innerRadius: 999,
                          onPressed: () {
                            setState(() {
                              _channelKey = null;
                              _genre = null;
                              _weekday = null;
                              _nasneHost = null;
                              _unwatchedOnly = false;
                              _lockedOnly = false;
                              _searchTitle = true;
                              _searchDescription = true;
                            });
                            widget.onUpdate(resetAll: true);
                          },
                          child: const Text('設定をリセット'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _etchedDivider(TornePalette p) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 1,
          color: p.isDark ? p.modalDivider : const Color(0xFFD4D6DC),
        ),
        Container(
          height: 1,
          color: p.isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white,
        ),
      ],
    );
  }

  Widget _checkRow({
    required TornePalette p,
    Key? key,
    required String label,
    required bool checked,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _etchedDivider(p),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                TorneSquareCheck(checked: checked),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    label,
                    style: appGothicTextStyle(
                      TextStyle(
                        fontSize: 12.5,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
