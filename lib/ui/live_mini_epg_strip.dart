/// torne-style horizontal all-channel Now/Next mini-EPG strip for live TV.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'channel_badge.dart';
import 'epg_title_badges.dart';
import 'live_channel_switch_policy.dart';
import 'live_recording_policy.dart';
import 'multi_nasne_policy.dart';

/// Programme slot displayed inside [LiveMiniEpgStrip].
enum LiveMiniEpgSlot { now, next }

/// Immutable multi-band snapshot consumed by [LiveMiniEpgStrip].
class LiveMiniEpgSnapshot {
  const LiveMiniEpgSnapshot({
    this.entries = const [],
    this.guideEventsByServiceKey = const {},
    this.channelNumbers = const {},
    this.channelLogos = const {},
    this.loadingOtherBands = false,
  });

  const LiveMiniEpgSnapshot.empty() : this();

  final List<LiveChannelSwitchEntry> entries;
  final Map<String, List<EpgEvent>> guideEventsByServiceKey;
  final Map<String, String> channelNumbers;
  final Map<String, Uint8List> channelLogos;
  final bool loadingOtherBands;
}

/// Short display badge for a live channel's broadcasting band.
String liveBandShortLabel(String? bandId) {
  if (bandId == null || bandId.isEmpty) return '';
  return switch (broadcastingTypeForLiveBandId(bandId)) {
    terrestrialBroadcastingType => '地デジ',
    bsBroadcastingType => 'BS',
    csBroadcastingType => 'CS',
    _ => '',
  };
}

/// Resolves which broadcasting band badge (`地デジ` / `BS` / `CS`) should be
/// shown in the [LiveMiniEpgStrip] header for the currently visible viewport.
String resolveVisibleMiniEpgBandLabel({
  required List<LiveChannelSwitchEntry> entries,
  required int focusedIndex,
  required double scrollOffset,
  required double viewportDimension,
  required double maxScrollExtent,
  required double itemExtent,
  required double cardWidth,
  String? currentLabel,
  bool preferFocusedWhenVisible = false,
}) {
  if (entries.isEmpty) return '';
  final clampedFocus = focusedIndex.clamp(0, entries.length - 1);
  final focusedBand = liveBandShortLabel(entries[clampedFocus].channel.bandId);
  if (viewportDimension <= 0 || itemExtent <= 0) {
    return focusedBand;
  }
  int? firstVisible;
  int? lastVisible;
  final visibleBands = <String>[];
  for (var i = 0; i < entries.length; i++) {
    final start = i * itemExtent;
    final end = start + cardWidth;
    if (end > scrollOffset + 1.0 && start < scrollOffset + viewportDimension - 1.0) {
      firstVisible ??= i;
      lastVisible = i;
      final label = liveBandShortLabel(entries[i].channel.bandId);
      if (label.isNotEmpty && !visibleBands.contains(label)) {
        visibleBands.add(label);
      }
    }
  }
  if (visibleBands.isEmpty) return focusedBand;
  if (visibleBands.length == 1) return visibleBands.first;
  if (preferFocusedWhenVisible &&
      firstVisible != null &&
      lastVisible != null &&
      clampedFocus >= firstVisible &&
      clampedFocus <= lastVisible &&
      focusedBand.isNotEmpty) {
    return focusedBand;
  }
  if (scrollOffset <= 1.0) return visibleBands.first;
  if (maxScrollExtent > 0 && scrollOffset >= maxScrollExtent - 1.0) {
    return visibleBands.last;
  }
  if (currentLabel != null &&
      currentLabel.isNotEmpty &&
      visibleBands.contains(currentLabel)) {
    return currentLabel;
  }
  final midBand = liveBandShortLabel(
    entries[(firstVisible! + lastVisible!) ~/ 2].channel.bandId,
  );
  return midBand.isNotEmpty ? midBand : visibleBands.first;
}

/// Compact horizontal Now/Next programme strip overlay inspired by torne.
class LiveMiniEpgStrip extends StatefulWidget {
  const LiveMiniEpgStrip({
    super.key,
    required this.snapshot,
    required this.currentServiceKey,
    required this.focusedIndex,
    required this.slot,
    required this.now,
    required this.isTvMode,
    this.compact = false,
    required this.onSelectSlot,
    required this.onFocusIndexChanged,
    required this.onSelectChannel,
    this.onSelectNextProgram,
    required this.onClose,
  });

  final LiveMiniEpgSnapshot snapshot;
  final String? currentServiceKey;
  final int focusedIndex;
  final LiveMiniEpgSlot slot;
  final DateTime now;
  final bool isTvMode;
  final bool compact;
  final ValueChanged<LiveMiniEpgSlot> onSelectSlot;
  final ValueChanged<int> onFocusIndexChanged;
  final ValueChanged<LiveChannelSwitchEntry> onSelectChannel;
  final void Function(LiveChannelSwitchEntry entry, EpgEvent? nextEvent)?
  onSelectNextProgram;
  final VoidCallback onClose;

  @override
  State<LiveMiniEpgStrip> createState() => _LiveMiniEpgStripState();
}

class _LiveMiniEpgStripState extends State<LiveMiniEpgStrip> {
  final ScrollController _scrollController = ScrollController();
  double _wheelAccumDy = 0.0;
  Duration? _lastWheelEventAt;
  Duration? _lastSlotSwitchAt;
  double _verticalDragDy = 0.0;
  bool _verticalSwipeHandled = false;
  String _visibleBandLabel = '';

  double get _cardWidth => widget.compact ? 148.0 : 164.0;
  double get _cardSpacing => 8.0;
  double get _itemExtent => _cardWidth + _cardSpacing;

  void _switchSlot(LiveMiniEpgSlot nextSlot) {
    if (widget.slot != nextSlot) {
      widget.onSelectSlot(nextSlot);
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dx = event.scrollDelta.dx;
    final dy = event.scrollDelta.dy;
    final shiftPressed = HardwareKeyboard.instance.isShiftPressed;

    if ((shiftPressed && dy != 0) || dx.abs() > dy.abs()) {
      final delta = dx.abs() >= dy.abs() ? dx : dy;
      if (delta != 0 && _scrollController.hasClients) {
        final pos = _scrollController.position;
        final target = (_scrollController.offset + delta)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        _scrollController.jumpTo(target);
      }
      return;
    }

    if (dy == 0) return;
    final ts = event.timeStamp;
    if (_lastSlotSwitchAt != null &&
        ts >= _lastSlotSwitchAt! &&
        ts - _lastSlotSwitchAt! < const Duration(milliseconds: 220)) {
      _wheelAccumDy = 0.0;
      _lastWheelEventAt = ts;
      return;
    }
    if (_lastWheelEventAt != null &&
        ts >= _lastWheelEventAt! &&
        ts - _lastWheelEventAt! > const Duration(milliseconds: 300)) {
      _wheelAccumDy = 0.0;
    }
    if (_wheelAccumDy != 0 && _wheelAccumDy.sign != dy.sign) {
      _wheelAccumDy = 0.0;
    }
    _lastWheelEventAt = ts;
    _wheelAccumDy += dy;

    if (_wheelAccumDy >= 24.0) {
      _wheelAccumDy = 0.0;
      _lastSlotSwitchAt = ts;
      _switchSlot(LiveMiniEpgSlot.next);
    } else if (_wheelAccumDy <= -24.0) {
      _wheelAccumDy = 0.0;
      _lastSlotSwitchAt = ts;
      _switchSlot(LiveMiniEpgSlot.now);
    }
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    _verticalDragDy = 0.0;
    _verticalSwipeHandled = false;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_verticalSwipeHandled) return;
    _verticalDragDy += details.delta.dy;
    if (_verticalDragDy <= -24.0) {
      _verticalSwipeHandled = true;
      _switchSlot(LiveMiniEpgSlot.next);
    } else if (_verticalDragDy >= 24.0) {
      _verticalSwipeHandled = true;
      _switchSlot(LiveMiniEpgSlot.now);
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (_verticalSwipeHandled) return;
    final vy = details.primaryVelocity ?? 0.0;
    if (vy < -200.0) {
      _switchSlot(LiveMiniEpgSlot.next);
    } else if (vy > 200.0) {
      _switchSlot(LiveMiniEpgSlot.now);
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncVisibleBandLabel);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureFocusedVisible(jump: true);
      _syncVisibleBandLabel(preferFocused: true);
    });
  }

  @override
  void didUpdateWidget(covariant LiveMiniEpgStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusedIndex != widget.focusedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ensureFocusedVisible();
        _syncVisibleBandLabel(preferFocused: true);
      });
    } else if (oldWidget.snapshot.entries.length !=
        widget.snapshot.entries.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncVisibleBandLabel());
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_syncVisibleBandLabel);
    _scrollController.dispose();
    super.dispose();
  }

  void _syncVisibleBandLabel({bool preferFocused = false}) {
    if (!mounted) return;
    final hasClients = _scrollController.hasClients;
    final next = resolveVisibleMiniEpgBandLabel(
      entries: widget.snapshot.entries,
      focusedIndex: widget.focusedIndex,
      scrollOffset: hasClients ? _scrollController.offset : 0.0,
      viewportDimension: hasClients
          ? _scrollController.position.viewportDimension
          : 0.0,
      maxScrollExtent: hasClients
          ? _scrollController.position.maxScrollExtent
          : 0.0,
      itemExtent: _itemExtent,
      cardWidth: _cardWidth,
      currentLabel: _visibleBandLabel,
      preferFocusedWhenVisible: preferFocused || widget.isTvMode,
    );
    if (next != _visibleBandLabel) {
      setState(() => _visibleBandLabel = next);
    }
  }

  void _ensureFocusedVisible({bool jump = false}) {
    if (!mounted || !_scrollController.hasClients) return;
    final entries = widget.snapshot.entries;
    if (entries.isEmpty) return;
    final clampedIndex = widget.focusedIndex.clamp(0, entries.length - 1);
    final viewport = _scrollController.position.viewportDimension;
    final targetCenter = clampedIndex * _itemExtent + _cardWidth / 2;
    final rawOffset = targetCenter - viewport / 2;
    final targetOffset = rawOffset
        .clamp(0.0, _scrollController.position.maxScrollExtent)
        .toDouble();
    if ((_scrollController.offset - targetOffset).abs() < 1.0) return;
    if (jump) {
      _scrollController.jumpTo(targetOffset);
    } else {
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.snapshot.entries;
    final focusedIdx = entries.isEmpty
        ? -1
        : widget.focusedIndex.clamp(0, entries.length - 1);
    final focusedBandLabel = focusedIdx >= 0
        ? liveBandShortLabel(entries[focusedIdx].channel.bandId)
        : '';
    final displayBandLabel = _visibleBandLabel.isNotEmpty
        ? _visibleBandLabel
        : focusedBandLabel;
    return MouseRegion(
      opaque: true,
      child: Listener(
        onPointerSignal: _handlePointerSignal,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: _handleVerticalDragStart,
          onVerticalDragUpdate: _handleVerticalDragUpdate,
          onVerticalDragEnd: _handleVerticalDragEnd,
          child: Material(
            key: const ValueKey('live_mini_epg_strip'),
            color: const Color(0xEC0C1018),
            child: Container(
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: Colors.white24, width: 1),
          ),
        ),
        padding: EdgeInsets.fromLTRB(
          10,
          widget.compact ? 6 : 8,
          10,
          widget.compact ? 8 : 10,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _SlotPill(
                  key: const ValueKey('live_mini_epg_slot_now'),
                  label: '今',
                  selected: widget.slot == LiveMiniEpgSlot.now,
                  onTap: () => widget.onSelectSlot(LiveMiniEpgSlot.now),
                ),
                const SizedBox(width: 6),
                _SlotPill(
                  key: const ValueKey('live_mini_epg_slot_next'),
                  label: '次',
                  selected: widget.slot == LiveMiniEpgSlot.next,
                  onTap: () => widget.onSelectSlot(LiveMiniEpgSlot.next),
                ),
                const SizedBox(width: 10),
                Text(
                  '全チャンネル番組表',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: widget.compact ? 12 : 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (displayBandLabel.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white12,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      displayBandLabel,
                      key: const ValueKey('live_mini_epg_band_badge'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                if (widget.snapshot.loadingOtherBands) ...[
                  const SizedBox(width: 8),
                  Container(
                    key: const ValueKey('live_mini_epg_loading_badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.lightBlueAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: Colors.lightBlueAccent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.6,
                            color: Colors.lightBlueAccent,
                          ),
                        ),
                        SizedBox(width: 5),
                        Text(
                          '他バンド読み込み中…',
                          style: TextStyle(
                            color: Colors.lightBlueAccent,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const Spacer(),
                if (widget.isTvMode)
                  Flexible(
                    child: Text(
                      widget.slot == LiveMiniEpgSlot.next
                          ? '◀▶ 選局  ▲ 今  決定 詳細・予約  戻る 閉じる'
                          : '◀▶ 選局  ▼ 次 / ▲ 今  決定 切替  戻る 閉じる',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                      ),
                    ),
                  )
                else
                  IconButton(
                    key: const ValueKey('live_mini_epg_close_button'),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                    tooltip: '閉じる',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                    padding: EdgeInsets.zero,
                  ),
              ],
            ),
            SizedBox(height: widget.compact ? 6 : 8),
            SizedBox(
              height: widget.compact ? 114 : 126,
              child: entries.isEmpty
                  ? const Center(
                      child: Text(
                        'チャンネル情報を読み込み中…',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    )
                  : ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: const <PointerDeviceKind>{
                          PointerDeviceKind.touch,
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.trackpad,
                          PointerDeviceKind.stylus,
                          PointerDeviceKind.invertedStylus,
                          PointerDeviceKind.unknown,
                        },
                      ),
                      child: NotificationListener<ScrollMetricsNotification>(
                        onNotification: (_) {
                          _syncVisibleBandLabel();
                          return false;
                        },
                        child: ListView.builder(
                          controller: _scrollController,
                          scrollDirection: Axis.horizontal,
                          itemCount: entries.length,
                          itemBuilder: (context, index) {
                          final entry = entries[index];
                          final serviceKey = liveServiceKey(entry.channel);
                          final events =
                              widget.snapshot.guideEventsByServiceKey[serviceKey] ??
                              const <EpgEvent>[];
                          final isCurrentChannel =
                              widget.currentServiceKey == serviceKey;
                          final isFocused = index == focusedIdx;
                          final isNextSlot = widget.slot == LiveMiniEpgSlot.next;
                          final currentResolved = resolveLiveSwitchEntryProgram(
                            entry: entry,
                            guideEvents: events,
                            now: widget.now,
                          );
                          final nextResolved = isNextSlot
                              ? resolveLiveNextProgram(
                                  guideEvents: events,
                                  now: widget.now,
                                  currentProgramEnd: entry.channel.programEnd,
                                )
                              : null;
                          final bandTag = liveBandShortLabel(entry.channel.bandId);
                          return Padding(
                            padding: EdgeInsets.only(
                              right: index == entries.length - 1 ? 0 : _cardSpacing,
                            ),
                            child: _MiniEpgCard(
                              key: ValueKey('live_mini_epg_card_$serviceKey'),
                              width: _cardWidth,
                              compact: widget.compact,
                              entry: entry,
                              bandTag: bandTag,
                              channelNumber:
                                  widget.snapshot.channelNumbers[serviceKey],
                              logoBytes: widget.snapshot.channelLogos[serviceKey],
                              isCurrentChannel: isCurrentChannel,
                              isFocused: isFocused,
                              isNextSlot: isNextSlot,
                              programTitle: isNextSlot
                                  ? (nextResolved?.programTitle ??
                                        (events.isEmpty &&
                                                widget.snapshot.loadingOtherBands
                                            ? '読み込み中…'
                                            : '番組情報なし'))
                                  : currentResolved.programTitle,
                              timeRange: isNextSlot
                                  ? nextResolved?.broadcastTimeRange
                                  : currentResolved.broadcastTimeRange,
                              progressFraction: isNextSlot
                                  ? null
                                  : currentResolved.progressFraction,
                              onTap: () {
                                widget.onFocusIndexChanged(index);
                                if (isNextSlot) {
                                  if (widget.onSelectNextProgram != null) {
                                    widget.onSelectNextProgram!(
                                      entry,
                                      nextResolved?.event,
                                    );
                                  }
                                } else {
                                  widget.onSelectChannel(entry);
                                }
                              },
                            ),
                          );
                        },
                      ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    ),
    ),
    ),
    );
  }
}

class _SlotPill extends StatelessWidget {
  const _SlotPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF0288D1)
              : Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? Colors.cyanAccent : Colors.white24,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _MiniEpgCard extends StatefulWidget {
  const _MiniEpgCard({
    super.key,
    required this.width,
    required this.compact,
    required this.entry,
    required this.bandTag,
    required this.channelNumber,
    required this.logoBytes,
    required this.isCurrentChannel,
    required this.isFocused,
    required this.isNextSlot,
    required this.programTitle,
    required this.timeRange,
    required this.progressFraction,
    required this.onTap,
  });

  final double width;
  final bool compact;
  final LiveChannelSwitchEntry entry;
  final String bandTag;
  final String? channelNumber;
  final Uint8List? logoBytes;
  final bool isCurrentChannel;
  final bool isFocused;
  final bool isNextSlot;
  final String programTitle;
  final String? timeRange;
  final double? progressFraction;
  final VoidCallback onTap;

  @override
  State<_MiniEpgCard> createState() => _MiniEpgCardState();
}

class _MiniEpgCardState extends State<_MiniEpgCard> {
  bool _hovered = false;
  bool _slideUp = true;

  @override
  void didUpdateWidget(covariant _MiniEpgCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isNextSlot != widget.isNextSlot) {
      _slideUp = widget.isNextSlot;
    } else if (oldWidget.programTitle != widget.programTitle ||
        oldWidget.timeRange != widget.timeRange) {
      _slideUp = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFocused = widget.isFocused;
    final isCurrentChannel = widget.isCurrentChannel;
    final highlighted = isFocused || _hovered;
    final borderRadius = BorderRadius.circular(8);
    final elapsedColor = isFocused
        ? const Color(0xFF1A4B63)
        : (_hovered ? const Color(0xFF343B47) : const Color(0xFF2B313B));
    final remainingColor = isFocused
        ? const Color(0xFF0288D1)
        : (_hovered ? const Color(0xFF648F36) : const Color(0xFF557A2D));
    final dividerColor = isFocused
        ? const Color(0xFF4FC3F7)
        : const Color(0xFF9CCC65);
    final hasNextProgramInfo =
        widget.isNextSlot &&
        widget.timeRange != null &&
        widget.timeRange!.isNotEmpty;
    final uniformBgColor = hasNextProgramInfo
        ? remainingColor
        : (isFocused
              ? const Color(0xFF0277BD)
              : (_hovered ? const Color(0xFF2D3340) : const Color(0xFF232832)));
    final bodyKey = ValueKey<String>(
      '${widget.isNextSlot ? 'next' : 'now'}|${widget.programTitle}|${widget.timeRange ?? ''}',
    );
    return SizedBox(
      width: widget.width,
      child: GestureDetector(
        onTap: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(
                color: isFocused
                    ? Colors.cyanAccent
                    : (_hovered
                          ? Colors.lightBlueAccent
                          : (isCurrentChannel
                                ? Colors.lightBlueAccent.withValues(alpha: 0.55)
                                : Colors.white24)),
                width: highlighted ? 2.0 : 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(highlighted ? 6.0 : 7.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: isFocused
                        ? const Color(0xFF132234)
                        : const Color(0xFF161A22),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        if (widget.logoBytes != null) ...[
                          ChannelLogoPlate(
                            bytes: widget.logoBytes!,
                            width: 24,
                            height: 14,
                            darkSurface: true,
                          ),
                          const SizedBox(width: 4),
                        ],
                        if (widget.channelNumber != null) ...[
                          ChannelNumberBadge(
                            label: widget.channelNumber!,
                            darkSurface: true,
                            compact: true,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(
                            widget.entry.displayChannelName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: widget.compact ? 10.5 : 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (widget.bandTag.isNotEmpty) ...[
                          const SizedBox(width: 3),
                          Text(
                            widget.bandTag,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (isCurrentChannel) ...[
                          const SizedBox(width: 3),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.cyanAccent,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Expanded(
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 240),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) {
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              ...previousChildren,
                              ?currentChild,
                            ],
                          );
                        },
                        transitionBuilder: (child, animation) {
                          final incoming = child.key == bodyKey;
                          final slideUp = _slideUp;
                          final beginOffset = incoming
                              ? (slideUp
                                    ? const Offset(0, 1)
                                    : const Offset(0, -1))
                              : (slideUp
                                    ? const Offset(0, -1)
                                    : const Offset(0, 1));
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: beginOffset,
                                end: Offset.zero,
                              ).animate(animation),
                              child: child,
                            ),
                          );
                        },
                        child: Container(
                          key: bodyKey,
                          child: Stack(
                            children: [
                              if (widget.progressFraction != null)
                                Positioned.fill(
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final h = constraints.maxHeight;
                                      final p = widget.progressFraction!
                                          .clamp(0.0, 1.0)
                                          .toDouble();
                                      final elapsedH = h * p;
                                      return Stack(
                                        children: [
                                          Positioned(
                                            top: 0,
                                            left: 0,
                                            right: 0,
                                            height: elapsedH,
                                            child: ColoredBox(color: elapsedColor),
                                          ),
                                          Positioned(
                                            top: elapsedH,
                                            left: 0,
                                            right: 0,
                                            bottom: 0,
                                            child: ColoredBox(
                                              color: remainingColor,
                                            ),
                                          ),
                                          if (p > 0.01 && p < 0.99)
                                            Positioned(
                                              top: elapsedH,
                                              left: 0,
                                              right: 0,
                                              height: 1,
                                              child: ColoredBox(
                                                color: dividerColor,
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                )
                              else
                                Positioned.fill(
                                  child: ColoredBox(color: uniformBgColor),
                                ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: BroadcastTitleLine(
                                        rawTitle: widget.programTitle,
                                        maxLines: 3,
                                        darkSurface: true,
                                        style: TextStyle(
                                          color:
                                              widget.isNextSlot &&
                                                  widget.timeRange == null
                                              ? Colors.white60
                                              : Colors.white,
                                          fontSize: widget.compact ? 11 : 11.5,
                                          fontWeight: isFocused
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          height: 1.25,
                                        ),
                                      ),
                                    ),
                                    if (widget.timeRange != null &&
                                        widget.timeRange!.isNotEmpty)
                                      Text(
                                        widget.timeRange!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 10,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
