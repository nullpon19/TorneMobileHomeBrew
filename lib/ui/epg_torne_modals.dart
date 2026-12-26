/// Torne-style EPG reservation modal, right-slide action drawer, and conflict /
/// HDD capacity helpers shared by EpgScreen and EpgSearchScreen.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_recording_policy.dart';
import 'multi_nasne_policy.dart';
import 'recording_stop_action.dart';
import 'schedule_destination.dart';
import 'torne_theme.dart';
import 'torne_widgets.dart';
import 'widgets.dart';

/// Estimates recording size in GB from duration and nasne quality mode (`100`=DR, `230`=3x).
String estimateEpgRecordingSizeGb(Duration duration, int qualityMode) {
  final minutes = math.max(1, duration.inMinutes);
  final gbPerMin = qualityMode == 100 ? 0.18 : 0.06;
  return '${(minutes * gbPerMin).toStringAsFixed(1)}GB';
}

/// Formats JST byte size in GB with 1 decimal (e.g. `12.3GB`).
String _formatFreeGb(int? freeBytes) {
  if (freeBytes == null || freeBytes < 0) return '—';
  final gb = freeBytes / (1024 * 1024 * 1024);
  return '${gb.toStringAsFixed(1)}GB';
}

/// Builds a floating rainbow-highlighted EPG cell clone at [anchorGlobalRect]
/// so modals and drawers keep the tapped programme spotlighted behind the scrim.
Widget? buildFloatingEpgFocusPreview({
  required BuildContext context,
  required Rect? anchorGlobalRect,
  required EpgEvent event,
  required bool isReserved,
  required int startHourJst,
  required int startMinute,
  required bool isDark,
  Channel? channel,
  Color? cellBgColor,
  Gradient? cellBgGradient,
  bool isPast = false,
  double titleFontSize = 11.5,
  double minuteSqSize = 15.0,
  double minuteFontSize = 9.5,
  double badgeScale = 1.0,
  String? excerpt,
}) {
  if (anchorGlobalRect == null || anchorGlobalRect.isEmpty) return null;
  final mq = MediaQuery.of(context);
  final p = TornePalette.fromBrightness(
    isDark ? Brightness.dark : Brightness.light,
  );
  final safeRect = Rect.fromLTWH(
    anchorGlobalRect.left - 2.5,
    anchorGlobalRect.top - 2.5,
    anchorGlobalRect.width + 5,
    math.max(28.0, anchorGlobalRect.height + 5),
  ).intersect(Offset.zero & mq.size);
  if (safeRect.isEmpty) return null;

  final minuteStr = startMinute.toString().padLeft(2, '0');
  // Minute box uses high-contrast start time band color (soft gray for ended programmes).
  final minuteColor = isPast
      ? p.epgPastMinuteBg
      : epgMinuteBoxColor(startHourJst);
  final Gradient? resolvedGradient = isReserved
      ? epgReservedHourGradient(
          epgReservedBandHourJst(event.start, event.end),
          isDark: isDark,
        )
      : cellBgGradient;
  final resolvedBg = cellBgColor ?? (isPast ? p.epgPastBg : p.epgCellBg);
  final titleColor = isReserved
      ? Colors.white
      : isPast
      ? p.epgPastText
      : (isDark ? Colors.white.withValues(alpha: 0.95) : const Color(0xFF1F1F1F));
  final descFontSize = (titleFontSize * 0.84).clamp(8.5, 12.0);
  final showDesc =
      excerpt != null && excerpt.isNotEmpty && safeRect.height >= 44.0;
  final isPaid = isPaidBroadcastEvent(event, channel: channel);
  final effectiveBadgeScale = badgeScale > 0 ? badgeScale : (minuteSqSize / 15.0);

  return Positioned.fromRect(
    rect: safeRect,
    child: IgnorePointer(
      child: TorneEpgRainbowFocusBox(
        child: Container(
          decoration: BoxDecoration(
            gradient: resolvedGradient,
            color: resolvedGradient == null ? resolvedBg : null,
          ),
          padding: const EdgeInsets.only(right: 4, bottom: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EpgMinuteBox(
                minuteText: minuteStr,
                backgroundColor: minuteColor,
                badgeScale: effectiveBadgeScale,
                maxHeight: math.max(10.0, safeRect.height - 6.0),
              ),
              const SizedBox(width: 3),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 1.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BroadcastTitleLine(
                        rawTitle: event.title ?? '番組情報なし',
                        maxLines: showDesc ? 2 : 3,
                        darkSurface: isReserved || isDark,
                        inverted: isReserved,
                        isPaid: isPaid,
                        outlineOrangeBadges: true,
                        mutedPast: isPast,
                        badgeScale: effectiveBadgeScale,
                        style: appProgramTitleTextStyle(
                          TextStyle(
                            fontSize: titleFontSize,
                            height: 1.24,
                            color: titleColor,
                          ),
                        ),
                      ),
                      if (showDesc)
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              excerpt,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: appDetailBodyTextStyle(
                                TextStyle(
                                  fontSize: descFontSize,
                                  height: 1.25,
                                  color: isReserved
                                      ? Colors.white.withValues(alpha: 0.88)
                                      : isPast
                                      ? p.epgPastText
                                      : p.textMuted,
                                ),
                              ),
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
    ),
  );
}

/// Immediately creates a schedule using default quality and automatic nasne
/// selection (matching one-tap right-drawer reservation), then shows the
/// sky-blue completion dialog.
Future<bool> createImmediateTorneEpgSchedule({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required List<RegisteredNasne> activeRegs,
  required Channel channel,
  required EpgEvent event,
}) async {
  final now = DateTime.now();
  final isLiveNow = !event.start.isAfter(now) && event.end.isAfter(now);
  final defQ = ref.read(defaultRecordingQualityProvider);
  final quality = defQ == 100 ? 100 : 230;
  final isMultiNasne = activeRegs.length > 1;

  NewRecordSchedule buildCandidate(RegisteredNasne target) {
    final details = ref.read(hddDetailsProvider(target)).value;
    final extAvailable =
        details != null &&
        externalDestinationAvailable([for (final d in details) d.entry]);
    return NewRecordSchedule(
      start: event.start,
      durationSeconds: math.max(60, event.duration.inSeconds),
      channel: ScheduleChannel(
        broadcastingType: channel.broadcastingType,
        channelType: channel.broadcastingType,
        serviceId: channel.serviceId,
      ),
      networkId: channel.networkId,
      eventId: event.eventId,
      desiredQualityMode: quality,
      priorityFlag: 0,
      recordDestinationId: effectiveRecordDestination(
        recordDestinationInternal,
        externalAvailable: extAvailable,
      ),
    );
  }

  Future<bool?> showConflicts(
    List<RecordSchedule> conflicts,
    RegisteredNasne unit,
  ) {
    final channels = [
      ...(ref.read(channelsProvider(unit)).value ?? const <Channel>[]),
      ...(ref.read(bsChannelsProvider(unit)).value ?? const <Channel>[]),
      ...(ref.read(csChannelsProvider(unit)).value ?? const <Channel>[]),
    ];
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('競合する予約があります'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('次の既存予約と時間が重なります:'),
            const SizedBox(height: 8),
            for (final c in conflicts)
              Text(
                '・${formatDateTimeJst(c.start)} '
                '${channelDisplayName(channels, c.channel)} '
                '(${formatDurationSeconds(c.durationSeconds)})',
                style: appDateTimeTextStyle(),
              ),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('このまま作成'),
          ),
        ],
      ),
    );
  }

  try {
    RegisteredNasne target;
    if (isMultiNasne) {
      final reachable = <RegisteredNasne>[];
      final conflictMap = <String, bool>{};
      final freeMap = <String, int>{};
      final allConflicts = <RecordSchedule>[];
      Object? err;

      final results = await Future.wait([
        for (final r in activeRegs)
          () async {
            try {
              final svc = ref.read(deviceServicesProvider(r));
              final conflicts = await svc.schedules.checkConflicts(
                buildCandidate(r),
              );
              var hdds = ref.read(hddDetailsProvider(r)).value;
              if (hdds == null) {
                try {
                  hdds = await ref
                      .read(hddDetailsProvider(r).future)
                      .timeout(const Duration(seconds: 3));
                } catch (_) {
                  hdds = null;
                }
              }
              return (
                reg: r,
                conflicts: conflicts,
                free: freeBytesForDestination(hdds, recordDestinationInternal),
                err: null as Object?,
              );
            } catch (e) {
              return (
                reg: r,
                conflicts: const <RecordSchedule>[],
                free: -1,
                err: e,
              );
            }
          }(),
      ]);

      for (final res in results) {
        if (res.err != null) {
          err ??= res.err;
          continue;
        }
        reachable.add(res.reg);
        conflictMap[res.reg.host] = res.conflicts.isNotEmpty;
        freeMap[res.reg.host] = res.free;
        allConflicts.addAll(res.conflicts);
      }

      if (!context.mounted) return false;
      if (reachable.isEmpty) {
        showSnack(
          context,
          err != null ? userMessageForError(err) : '予約を作成できませんでした',
        );
        return false;
      }
      final auto = selectAutoScheduleNasne(
        candidates: reachable,
        hasConflictByHost: conflictMap,
        freeBytesByHost: freeMap,
        preferredReg: reg,
      );
      if (auto == null) {
        final proceed = await showConflicts(allConflicts, reg);
        if (proceed != true || !context.mounted) return false;
        target = reachable.any((r) => r.host == reg.host)
            ? reg
            : reachable.first;
      } else {
        target = auto;
      }
    } else {
      target = reg;
      final conflicts = await ref
          .read(deviceServicesProvider(target))
          .schedules
          .checkConflicts(buildCandidate(target));
      if (!context.mounted) return false;
      if (conflicts.isNotEmpty) {
        final proceed = await showConflicts(conflicts, target);
        if (proceed != true || !context.mounted) return false;
      }
    }

    await ref
        .read(deviceServicesProvider(target))
        .schedules
        .createSchedule(buildCandidate(target));
    ref.invalidate(schedulesProvider(target));
    if (context.mounted) {
      await showTorneDoneDialog(
        context: context,
        title: isLiveNow ? '録画開始' : '録画予約の完了',
        headline: isLiveNow
            ? '以下の番組の録画を開始しました。'
            : '以下の番組を録画予約しました。',
        programmeTitle: event.title ?? '',
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, userMessageForError(e));
    return false;
  }
}

/// Opens the official torne EPG right-slide action drawer for an [EpgEvent].
Future<void> openTorneEpgActionDrawer({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required List<RegisteredNasne> activeRegs,
  required Channel channel,
  required EpgEvent event,
  required Uint8List? channelLogo,
  required String? channelNumber,
  OwnedRecordSchedule? matchedOwned,
  VoidCallback? onWatch,
  required VoidCallback onOpenDetail,
  Rect? anchorGlobalRect,
  Color? cellBgColor,
  Gradient? cellBgGradient,
  bool isPast = false,
  double titleFontSize = 11.5,
  double minuteSqSize = 15.0,
  double minuteFontSize = 9.5,
  double badgeScale = 1.0,
  String? excerpt,
}) async {
  final now = DateTime.now();
  final isReserved = matchedOwned != null;
  final isLive = !event.start.isAfter(now) && event.end.isAfter(now);
  final recordingNow =
      isReserved &&
      event.end.isAfter(now) &&
      isScheduleCurrentlyRecording(matchedOwned.schedule, now: now);
  final jstStart = jstWallClock(event.start);
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final focusPreview = buildFloatingEpgFocusPreview(
    context: context,
    anchorGlobalRect: anchorGlobalRect,
    event: event,
    isReserved: isReserved,
    startHourJst: jstStart.hour,
    startMinute: jstStart.minute,
    isDark: isDark,
    channel: channel,
    cellBgColor: cellBgColor,
    cellBgGradient: cellBgGradient,
    isPast: isPast,
    titleFontSize: titleFontSize,
    minuteSqSize: minuteSqSize,
    minuteFontSize: minuteFontSize,
    badgeScale: badgeScale,
    excerpt: excerpt,
  );

  await showTorneRightActionDrawer(
    context: context,
    isFrostedEpgStyle: true,
    focusPreview: focusPreview,
    actions: [
      TorneDrawerAction(
        label: '番組情報を見る',
        icon: Icons.info_outline_rounded,
        onTap: onOpenDetail,
      ),
      if (onWatch != null)
        TorneDrawerAction(
          label: isLive ? '視聴する' : '選局する',
          icon: Icons.tv_rounded,
          onTap: onWatch,
        ),
      if (!isReserved && event.end.isAfter(now))
        TorneDrawerAction(
          label: isLive ? '録画する' : '録画予約する',
          icon: isLive
              ? Icons.radio_button_checked_rounded
              : Icons.schedule_rounded,
          onTap: () => unawaited(
            createImmediateTorneEpgSchedule(
              context: context,
              ref: ref,
              reg: reg,
              activeRegs: activeRegs,
              channel: channel,
              event: event,
            ),
          ),
        ),
      if (isReserved) ...[
        TorneDrawerAction(
          label: '予約の設定変更',
          icon: Icons.schedule_rounded,
          onTap: () => unawaited(
            showTorneEpgReserveDialog(
              context: context,
              ref: ref,
              reg: reg,
              activeRegs: activeRegs,
              channel: channel,
              event: event,
              channelLogo: channelLogo,
              channelNumber: channelNumber,
              matchedOwned: matchedOwned,
              onWatch: onWatch,
              onOpenDetail: onOpenDetail,
              anchorGlobalRect: anchorGlobalRect,
              cellBgColor: cellBgColor,
              cellBgGradient: cellBgGradient,
              isPast: isPast,
              titleFontSize: titleFontSize,
              minuteSqSize: minuteSqSize,
              minuteFontSize: minuteFontSize,
              badgeScale: badgeScale,
              excerpt: excerpt,
            ),
          ),
        ),
        TorneDrawerAction(
          label: recordingNow ? '録画を停止' : '予約の取り消し',
          icon: recordingNow
              ? Icons.stop_circle_outlined
              : Icons.delete_outline_rounded,
          onTap: () => unawaited(
            _cancelOrStopScheduleWithUi(
              context: context,
              ref: ref,
              ownerReg: matchedOwned.reg,
              schedule: matchedOwned.schedule,
              programmeTitle: event.title ?? matchedOwned.schedule.title ?? '',
              recordingNow: recordingNow,
            ),
          ),
        ),
        TorneDrawerAction(
          label: matchedOwned.schedule.priorityFlag > 0
              ? '優先を通常に戻す'
              : '優先度を上げる',
          icon: Icons.vertical_align_top_rounded,
          onTap: () => unawaited(
            _toggleSchedulePriority(
              context: context,
              ref: ref,
              ownerReg: matchedOwned.reg,
              schedule: matchedOwned.schedule,
            ),
          ),
        ),
      ],
    ],
  );
}

Future<void> _toggleSchedulePriority({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne ownerReg,
  required RecordSchedule schedule,
}) async {
  final nextPriority = schedule.priorityFlag > 0 ? 0 : 1;
  try {
    await ref
        .read(deviceServicesProvider(ownerReg))
        .schedules
        .updateSchedule(
          ScheduleUpdate(
            id: schedule.id,
            priorityFlag: nextPriority,
            conditionId: schedule.conditionId,
            desiredQualityMode: schedule.desiredQualityMode,
            recordDestinationId: schedule.recordDestinationId,
          ),
        );
    ref.invalidate(schedulesProvider(ownerReg));
    if (!context.mounted) return;
    showSnack(
      context,
      nextPriority > 0 ? '録画の優先度を上げました' : '優先度を通常に戻しました',
    );
  } catch (e) {
    if (context.mounted) showSnack(context, userMessageForError(e));
  }
}

Future<bool> _cancelOrStopScheduleWithUi({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne ownerReg,
  required RecordSchedule schedule,
  required String programmeTitle,
  required bool recordingNow,
}) async {
  if (recordingNow) {
    final ok = await confirmDialog(
      context,
      title: '録画を停止しますか？',
      message:
          '「$programmeTitle」の録画を停止します。'
          'ここまでに録画された内容は録画済み一覧に残ります。',
      confirmLabel: '録画を停止',
    );
    if (!ok || !context.mounted) return false;
    final container = ProviderScope.containerOf(context);
    try {
      await stopRecordingScheduleAndRefresh(
        container: container,
        reg: ownerReg,
        scheduleId: schedule.id,
      );
      if (context.mounted) {
        await showTorneDoneDialog(
          context: context,
          title: '録画停止の完了',
          headline: '以下の番組の録画を停止しました。',
          programmeTitle: programmeTitle,
        );
      }
      return true;
    } catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return false;
    }
  }

  try {
    await ref
        .read(deviceServicesProvider(ownerReg))
        .schedules
        .deleteSchedule(schedule.id);
    ref.invalidate(schedulesProvider(ownerReg));
    if (context.mounted) {
      await showTorneDoneDialog(
        context: context,
        title: '予約の取り消し完了',
        headline: '以下の番組の録画予約を取り消しました。',
        programmeTitle: programmeTitle,
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, userMessageForError(e));
    return false;
  }
}

/// Opens the official torne double-rim EPG Reservation Card modal:
/// - Red circular clock badge + quality badge (`3倍` / `DR`) + nasne icon when reserved (NO `1 トル`)
/// - Strictly DR (`100`) & 3x (`230`) recording modes
/// - Real HDD free capacity + dynamic estimated GB size
/// - Conflict detection + automatic nasne selection on multi-nasne setups
/// - Reserved buttons: `取り消し` / `更新する`; Unreserved: `選局する`/`視聴する` / `予約する`/`録画する`.
Future<void> showTorneEpgReserveDialog({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required List<RegisteredNasne> activeRegs,
  required Channel channel,
  required EpgEvent event,
  required Uint8List? channelLogo,
  required String? channelNumber,
  OwnedRecordSchedule? matchedOwned,
  VoidCallback? onWatch,
  required VoidCallback onOpenDetail,
  Rect? anchorGlobalRect,
  Color? cellBgColor,
  Gradient? cellBgGradient,
  bool isPast = false,
  double titleFontSize = 11.5,
  double minuteSqSize = 15.0,
  double minuteFontSize = 9.5,
  double badgeScale = 1.0,
  String? excerpt,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '閉じる',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 185),
    pageBuilder: (dialogCtx, anim, _) {
      final p = TornePalette.of(dialogCtx);
      final jstStart = jstWallClock(event.start);
      final focusPreview = buildFloatingEpgFocusPreview(
        context: dialogCtx,
        anchorGlobalRect: anchorGlobalRect,
        event: event,
        isReserved: matchedOwned != null,
        startHourJst: jstStart.hour,
        startMinute: jstStart.minute,
        isDark: p.isDark,
        channel: channel,
        cellBgColor: cellBgColor,
        cellBgGradient: cellBgGradient,
        isPast: isPast,
        titleFontSize: titleFontSize,
        minuteSqSize: minuteSqSize,
        minuteFontSize: minuteFontSize,
        badgeScale: badgeScale,
        excerpt: excerpt,
      );
      final backdropColor =
          p.isDark ? const Color(0x850A0C10) : const Color(0x8FFFFFFF);
      final cardScale = Tween<double>(begin: 0.95, end: 1.0).animate(
        CurvedAnimation(
          parent: anim,
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        ),
      );

      return Material(
        type: MaterialType.transparency,
        child: FocusScope(
          autofocus: true,
          onKeyEvent: swallowActivateRepeatKeyEvent,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(dialogCtx).pop(),
                  child: FadeTransition(
                    opacity: anim,
                    child: ColoredBox(color: backdropColor),
                  ),
                ),
              ),
              ?focusPreview,
              Positioned(
                left: 16,
                bottom: MediaQuery.paddingOf(dialogCtx).bottom + 22,
                child: FadeTransition(
                  opacity: anim,
                  child: TorneCloseFab(
                    onPressed: () => Navigator.of(dialogCtx).pop(),
                  ),
                ),
              ),
              Center(
                child: ScaleTransition(
                  scale: cardScale,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 20,
                    ),
                    child: _TorneEpgReserveModalBody(
                      parentContext: context,
                      reg: reg,
                      activeRegs: activeRegs,
                      channel: channel,
                      event: event,
                      channelLogo: channelLogo,
                      channelNumber: channelNumber,
                      matchedOwned: matchedOwned,
                      onWatch: onWatch,
                      onOpenDetail: () {
                        Navigator.of(dialogCtx).pop();
                        onOpenDetail();
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

class _TorneEpgReserveModalBody extends ConsumerStatefulWidget {
  const _TorneEpgReserveModalBody({
    required this.parentContext,
    required this.reg,
    required this.activeRegs,
    required this.channel,
    required this.event,
    required this.channelLogo,
    required this.channelNumber,
    required this.matchedOwned,
    required this.onWatch,
    required this.onOpenDetail,
  });

  final BuildContext parentContext;
  final RegisteredNasne reg;
  final List<RegisteredNasne> activeRegs;
  final Channel channel;
  final EpgEvent event;
  final Uint8List? channelLogo;
  final String? channelNumber;
  final OwnedRecordSchedule? matchedOwned;
  final VoidCallback? onWatch;
  final VoidCallback onOpenDetail;

  @override
  ConsumerState<_TorneEpgReserveModalBody> createState() =>
      _TorneEpgReserveModalBodyState();
}

class _TorneEpgReserveModalBodyState
    extends ConsumerState<_TorneEpgReserveModalBody> {
  static const String _autoHostToken = '__auto__';

  late String _targetHost; // host or _autoHostToken
  late String _destinationId; // 'HDD' or 'USBHDD'
  late int _quality; // 100 (DR) or 230 (3倍)
  late bool _priority;
  bool _saving = false;

  bool get _isReserved => widget.matchedOwned != null;
  bool get _isMultiNasne => widget.activeRegs.length > 1;

  @override
  void initState() {
    super.initState();
    final matched = widget.matchedOwned;
    if (matched != null) {
      _targetHost = matched.reg.host;
      _destinationId = matched.schedule.recordDestinationId;
      _quality = matched.schedule.desiredQualityMode == 100 ? 100 : 230;
      _priority = matched.schedule.priorityFlag > 0;
    } else {
      _targetHost = _isMultiNasne ? _autoHostToken : widget.reg.host;
      _destinationId = recordDestinationInternal;
      final defQ = ref.read(defaultRecordingQualityProvider);
      _quality = defQ == 100 ? 100 : 230;
      _priority = false;
    }
  }

  RegisteredNasne _resolvedUnit() {
    if (_targetHost != _autoHostToken) {
      for (final r in widget.activeRegs) {
        if (r.host == _targetHost) return r;
      }
    }
    return widget.reg;
  }

  int _unitNumberFor(RegisteredNasne unit) {
    final idx = widget.activeRegs.indexWhere((r) => r.host == unit.host);
    return idx >= 0 ? idx + 1 : 1;
  }

  String _targetHostLabel() {
    if (_targetHost == _autoHostToken) return '自動選択';
    final u = _resolvedUnit();
    final num = _unitNumberFor(u);
    final name = u.friendlyName.trim();
    return name.isNotEmpty ? name : 'nasne $num';
  }

  bool _externalAvailable(RegisteredNasne target) {
    final details = ref.read(hddDetailsProvider(target)).value;
    if (details == null) return false;
    return externalDestinationAvailable([for (final d in details) d.entry]);
  }

  Future<void> _submit() async {
    if (_saving) return;
    final event = widget.event;
    final matched = widget.matchedOwned;

    setState(() => _saving = true);
    try {
      if (matched != null) {
        final orig = matched.schedule;
        final dest = _destinationId;
        final prio = _priority ? 1 : 0;
        if (_quality == orig.desiredQualityMode &&
            prio == orig.priorityFlag &&
            dest == orig.recordDestinationId) {
          if (mounted) Navigator.of(context).pop();
          return;
        }
        await ref
            .read(deviceServicesProvider(matched.reg))
            .schedules
            .updateSchedule(
              ScheduleUpdate(
                id: orig.id,
                priorityFlag: prio,
                conditionId: orig.conditionId,
                desiredQualityMode: _quality,
                recordDestinationId: dest,
              ),
            );
        ref.invalidate(schedulesProvider(matched.reg));
        if (!mounted) return;
        Navigator.of(context).pop();
        if (widget.parentContext.mounted) {
          await showTorneDoneDialog(
            context: widget.parentContext,
            title: '予約設定の変更完了',
            headline: '以下の番組の予約設定を更新しました。',
            programmeTitle: event.title ?? '',
          );
        }
        return;
      }

      // Create new reservation
      final isLiveNow =
          !event.start.isAfter(DateTime.now()) &&
          event.end.isAfter(DateTime.now());
      NewRecordSchedule buildCandidate(RegisteredNasne target) =>
          NewRecordSchedule(
            start: event.start,
            durationSeconds: math.max(60, event.duration.inSeconds),
            channel: ScheduleChannel(
              broadcastingType: widget.channel.broadcastingType,
              channelType: widget.channel.broadcastingType,
              serviceId: widget.channel.serviceId,
            ),
            networkId: widget.channel.networkId,
            eventId: event.eventId,
            desiredQualityMode: _quality,
            priorityFlag: _priority ? 1 : 0,
            recordDestinationId: effectiveRecordDestination(
              _destinationId,
              externalAvailable: _externalAvailable(target),
            ),
          );

      RegisteredNasne target;
      if (_isMultiNasne && _targetHost == _autoHostToken) {
        final reachable = <RegisteredNasne>[];
        final conflictMap = <String, bool>{};
        final freeMap = <String, int>{};
        final allConflicts = <RecordSchedule>[];
        Object? err;

        final results = await Future.wait([
          for (final r in widget.activeRegs)
            () async {
              try {
                final svc = ref.read(deviceServicesProvider(r));
                final conflicts = await svc.schedules.checkConflicts(
                  buildCandidate(r),
                );
                var hdds = ref.read(hddDetailsProvider(r)).value;
                if (hdds == null) {
                  try {
                    hdds = await ref
                        .read(hddDetailsProvider(r).future)
                        .timeout(const Duration(seconds: 3));
                  } catch (_) {
                    hdds = null;
                  }
                }
                return (
                  reg: r,
                  conflicts: conflicts,
                  free: freeBytesForDestination(hdds, _destinationId),
                  err: null as Object?,
                );
              } catch (e) {
                return (
                  reg: r,
                  conflicts: const <RecordSchedule>[],
                  free: -1,
                  err: e,
                );
              }
            }(),
        ]);

        for (final res in results) {
          if (res.err != null) {
            err ??= res.err;
            continue;
          }
          reachable.add(res.reg);
          conflictMap[res.reg.host] = res.conflicts.isNotEmpty;
          freeMap[res.reg.host] = res.free;
          allConflicts.addAll(res.conflicts);
        }

        if (!mounted) return;
        if (reachable.isEmpty) {
          showSnack(
            context,
            err != null ? userMessageForError(err) : '予約を作成できませんでした',
          );
          return;
        }
        final auto = selectAutoScheduleNasne(
          candidates: reachable,
          hasConflictByHost: conflictMap,
          freeBytesByHost: freeMap,
          preferredReg: widget.reg,
        );
        if (auto == null) {
          final proceed = await _showConflicts(allConflicts, widget.reg);
          if (proceed != true || !mounted) return;
          target = reachable.any((r) => r.host == widget.reg.host)
              ? widget.reg
              : reachable.first;
        } else {
          target = auto;
        }
      } else {
        target = _resolvedUnit();
        final conflicts = await ref
            .read(deviceServicesProvider(target))
            .schedules
            .checkConflicts(buildCandidate(target));
        if (!mounted) return;
        if (conflicts.isNotEmpty) {
          final proceed = await _showConflicts(conflicts, target);
          if (proceed != true || !mounted) return;
        }
      }

      await ref
          .read(deviceServicesProvider(target))
          .schedules
          .createSchedule(buildCandidate(target));
      ref.invalidate(schedulesProvider(target));
      if (!mounted) return;
      Navigator.of(context).pop();
      if (widget.parentContext.mounted) {
        await showTorneDoneDialog(
          context: widget.parentContext,
          title: isLiveNow ? '録画開始' : '録画予約の完了',
          headline: isLiveNow
              ? '以下の番組の録画を開始しました。'
              : '以下の番組を録画予約しました。',
          programmeTitle: event.title ?? '',
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, userMessageForError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool?> _showConflicts(
    List<RecordSchedule> conflicts,
    RegisteredNasne unit,
  ) {
    final channels = [
      ...(ref.read(channelsProvider(unit)).value ?? const <Channel>[]),
      ...(ref.read(bsChannelsProvider(unit)).value ?? const <Channel>[]),
      ...(ref.read(csChannelsProvider(unit)).value ?? const <Channel>[]),
    ];
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('競合する予約があります'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('次の既存予約と時間が重なります:'),
            const SizedBox(height: 8),
            for (final c in conflicts)
              Text(
                '・${formatDateTimeJst(c.start)} '
                '${channelDisplayName(channels, c.channel)} '
                '(${formatDurationSeconds(c.durationSeconds)})',
                style: appDateTimeTextStyle(),
              ),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('このまま作成'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleCancelOrTune() async {
    if (_saving) return;
    final matched = widget.matchedOwned;
    if (matched != null) {
      final now = DateTime.now();
      final recordingNow =
          widget.event.end.isAfter(now) &&
          isScheduleCurrentlyRecording(matched.schedule, now: now);
      setState(() => _saving = true);
      try {
        Navigator.of(context).pop();
        if (widget.parentContext.mounted) {
          await _cancelOrStopScheduleWithUi(
            context: widget.parentContext,
            ref: ref,
            ownerReg: matched.reg,
            schedule: matched.schedule,
            programmeTitle: widget.event.title ?? matched.schedule.title ?? '',
            recordingNow: recordingNow,
          );
        }
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      return;
    }

    Navigator.of(context).pop();
    widget.onWatch?.call();
  }

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    final event = widget.event;
    final now = DateTime.now();
    final isLiveNow = !event.start.isAfter(now) && event.end.isAfter(now);
    final canReserve = _isReserved || event.end.isAfter(now);
    final resolvedUnit = _resolvedUnit();
    final hdds = ref.watch(hddDetailsProvider(resolvedUnit)).value;
    final freeBytes = freeBytesForDestination(hdds, _destinationId);
    final extAvailable =
        hdds != null &&
        externalDestinationAvailable([for (final d in hdds) d.entry]);
    final sizeStr = estimateEpgRecordingSizeGb(event.duration, _quality);
    final freeStr = _formatFreeGb(freeBytes);

    final baseTimeStr = formatTorneEpgDateTimeRange(event.start, event.end);
    final timeStr = _isReserved ? '$baseTimeStr $sizeStr' : baseTimeStr;
    final recordingNow =
        _isReserved &&
        event.end.isAfter(now) &&
        isScheduleCurrentlyRecording(widget.matchedOwned!.schedule, now: now);
    final isPaid = isPaidBroadcastEvent(event, channel: widget.channel);

    return TorneDoubleRimDialog(
      maxWidth: 316,
      showReservedClockBadge: _isReserved,
      isRecordingBadge: recordingNow,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Station header + quality/nasne icons
            Row(
              children: [
                if (widget.channelLogo != null) ...[
                  ChannelLogoPlate(
                    bytes: widget.channelLogo!,
                    width: 26,
                    height: 15,
                    darkSurface: p.isDark,
                    borderRadius: 2,
                  ),
                  const SizedBox(width: 5),
                ],
                if (widget.channelNumber != null) ...[
                  Text(
                    widget.channelNumber!,
                    style: appChannelNumberTextStyle(
                      TextStyle(
                        fontSize: 12,
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    widget.channel.serviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: appChannelNameTextStyle(
                      TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                ),
                if (_isReserved) ...[
                  TorneReserveModeBadge(label: _quality == 100 ? 'DR' : '3倍'),
                  const SizedBox(width: 5),
                ],
                TorneNasneIcon(
                  unitNumber: _unitNumberFor(resolvedUnit),
                  color: const Color(0xFF9A9C9F),
                ),
              ],
            ),
            const SizedBox(height: 3),

            // Programme title (full wrap, no artificial 2-line clip)
            BroadcastTitleLine(
              rawTitle: event.title ?? '番組情報なし',
              maxLines: 5,
              darkSurface: p.isDark,
              isPaid: isPaid,
              style: appProgramTitleTextStyle(
                TextStyle(
                  fontSize: 13,
                  height: 1.28,
                  color: p.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 5),

            // Datetime strip (+ size when reserved)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: p.isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : Colors.black.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                timeStr,
                style: appDateTimeTextStyle(
                  TextStyle(fontSize: 11, color: p.textSecondary),
                ),
              ),
            ),
            const SizedBox(height: 6),

            // 録画先 (nasne unit selector on multi-nasne create, or drive selector)
            if (_isMultiNasne && !_isReserved) ...[
              Text(
                '録画先 nasne',
                textAlign: TextAlign.center,
                style: appGothicTextStyle(
                  TextStyle(fontSize: 10, color: p.textMuted),
                ),
              ),
              const SizedBox(height: 2),
              Builder(
                builder: (btnCtx) => Torne3DButton(
                  height: 32,
                  onPressed: _saving
                      ? null
                      : () async {
                          final picked = await showTorneGoldDropdown<String>(
                            context: context,
                            anchorContext: btnCtx,
                            anchorOverButton: true,
                            items: [
                              const TorneDropdownItem(
                                value: _autoHostToken,
                                label: '自動選択',
                              ),
                              for (var i = 0;
                                  i < widget.activeRegs.length;
                                  i++)
                                TorneDropdownItem(
                                  value: widget.activeRegs[i].host,
                                  label: widget
                                          .activeRegs[i]
                                          .friendlyName
                                          .trim()
                                          .isNotEmpty
                                      ? widget.activeRegs[i].friendlyName
                                      : 'nasne ${i + 1}',
                                ),
                            ],
                            currentValue: _targetHost,
                          );
                          if (picked != null && mounted) {
                            setState(() => _targetHost = picked);
                          }
                        },
                  child: Text(_targetHostLabel()),
                ),
              ),
              const SizedBox(height: 5),
            ],

            Text(
              '録画先ドライブ',
              textAlign: TextAlign.center,
              style: appGothicTextStyle(
                TextStyle(fontSize: 10, color: p.textMuted),
              ),
            ),
            const SizedBox(height: 2),
            Builder(
              builder: (btnCtx) => Torne3DButton(
                height: 32,
                onPressed: _saving
                    ? null
                    : () async {
                        final picked = await showTorneGoldDropdown<String>(
                          context: context,
                          anchorContext: btnCtx,
                          anchorOverButton: true,
                          items: [
                            const TorneDropdownItem(
                              value: recordDestinationInternal,
                              label: '内蔵HDD',
                            ),
                            if (extAvailable ||
                                _destinationId == recordDestinationExternal)
                              const TorneDropdownItem(
                                value: recordDestinationExternal,
                                label: '外付けHDD',
                              ),
                          ],
                          currentValue: _destinationId,
                        );
                        if (picked != null && mounted) {
                          setState(() => _destinationId = picked);
                        }
                      },
                child: Text(
                  _destinationId == recordDestinationExternal
                      ? '外付けHDD'
                      : '内蔵HDD',
                ),
              ),
            ),
            const SizedBox(height: 5),

            // 録画モード (Strictly DR=100 & 3倍モード(標準)=230 ONLY)
            Text(
              '録画モード',
              textAlign: TextAlign.center,
              style: appGothicTextStyle(
                TextStyle(fontSize: 10, color: p.textMuted),
              ),
            ),
            const SizedBox(height: 2),
            Builder(
              builder: (btnCtx) => Torne3DButton(
                height: 32,
                autofocus: true,
                onPressed: _saving
                    ? null
                    : () async {
                        final picked = await showTorneGoldDropdown<int>(
                          context: context,
                          anchorContext: btnCtx,
                          anchorOverButton: true,
                          items: const [
                            TorneDropdownItem(value: 100, label: 'DR'),
                            TorneDropdownItem(
                              value: 230,
                              label: '3倍モード(標準)',
                            ),
                          ],
                          currentValue: _quality,
                        );
                        if (picked != null && mounted) {
                          setState(() => _quality = picked);
                        }
                      },
                child: Text(_quality == 100 ? 'DR' : '3倍モード(標準)'),
              ),
            ),

            // HDD capacity row
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'HDD容量',
                    style: appGothicTextStyle(
                      TextStyle(fontSize: 11, color: p.textSecondary),
                    ),
                  ),
                  Text(
                    '$sizeStr / $freeStr',
                    style: appDateTimeTextStyle(
                      TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Priority flag toggle (`優先録画`) — Fire TV focusable
            _TorneReservePriorityCheckbox(
              checked: _priority,
              enabled: !_saving,
              onToggle: () => setState(() => _priority = !_priority),
            ),
            const SizedBox(height: 4),

            // Bottom pill buttons
            Row(
              children: [
                Expanded(
                  child: Torne3DButton(
                    height: 34,
                    borderRadius: 999,
                    innerRadius: 999,
                    onPressed: (!_isReserved && widget.onWatch == null) || _saving
                        ? null
                        : _handleCancelOrTune,
                    child: Text(
                      _isReserved
                          ? '取り消し'
                          : (isLiveNow ? '視聴する' : '選局する'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Torne3DButton(
                    height: 34,
                    borderRadius: 999,
                    innerRadius: 999,
                    onPressed: (!canReserve || _saving) ? null : _submit,
                    child: Text(
                      _saving
                          ? '送信中…'
                          : _isReserved
                          ? '更新する'
                          : isLiveNow
                          ? '録画する'
                          : '予約する',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TorneReservePriorityCheckbox extends StatefulWidget {
  const _TorneReservePriorityCheckbox({
    required this.checked,
    required this.enabled,
    required this.onToggle,
  });

  final bool checked;
  final bool enabled;
  final VoidCallback onToggle;

  @override
  State<_TorneReservePriorityCheckbox> createState() =>
      _TorneReservePriorityCheckboxState();
}

class _TorneReservePriorityCheckboxState
    extends State<_TorneReservePriorityCheckbox> {
  final GlobalKey _checkKey = GlobalKey();
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    void activate() {
      if (!widget.enabled) return;
      final checkCtx = _checkKey.currentContext;
      if (checkCtx != null) {
        showTorneTapRing(checkCtx, borderRadius: BorderRadius.circular(6));
      }
      widget.onToggle();
    }

    return FocusableActionDetector(
      enabled: widget.enabled,
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          includeRepeats: false,
        ): ActivateIntent(),
        SingleActivator(
          LogicalKeyboardKey.gameButtonA,
          includeRepeats: false,
        ): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
            ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            activate();
            return null;
          },
        ),
      },
      child: MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: GestureDetector(
          key: const ValueKey('torne_reserve_priority_checkbox'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? activate : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: p.focusAmber, width: 2.0),
                  )
                : null,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                KeyedSubtree(
                  key: _checkKey,
                  child: TorneSquareCheck(checked: widget.checked),
                ),
                const SizedBox(width: 8),
                Text(
                  '優先録画',
                  style: appGothicTextStyle(
                    TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
