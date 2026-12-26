/// Recorded titles screen (plan 5.6 item 3): the title list with
/// remaining copy counts and protection state, and a detail view
/// with the additional information. Playback goes through the
/// PlaybackEngine boundary only; the v1 stub reports "unsupported"
/// and the UI turns that into the not-implemented notice
/// (plan 1.2 item 5, 5.7).
///
/// Plan 86: when the nasne holds a resume position for a title,
/// the detail view asks whether to continue from it or start at
/// the beginning, and the choice reaches the player as its open
/// start. Before this the position was display-only (plan 85
/// item 1).
///
/// Plan 86.6: list rows and the detail view show the title's
/// thumbnail when the unit provides one. Before this the
/// endpoint was defined but never called (plan 85 item 6).
/// Real-unit measurement (plan 97 / 99) showed the map
/// carries no image — it is a position index — and the
/// actual frames live behind recordedContentThumbnailGet,
/// AES-128-CBC encrypted with an app-common key and stored
/// as 360x240 UYVY; fetchThumbnail decodes them (plan 99).
///
/// Plan 86.5: the list can be searched by title, sorted, and
/// filtered by channel / genre / unwatched; the genre comes
/// from the DIDL merge (upnp:genre). Before this the list was
/// the raw fetch order only (plan 85 item 5).
///
/// Plan 86.3: titles can be deleted from the detail view (and
/// by long-pressing a list row), behind a confirmation.
/// Protected and currently-recording titles are refused with
/// the reason, before any confirmation. Before this the app
/// had no title deletion at all (plan 85 item 3).
///
/// Plan 98: the detail view's protection switch flips the
/// unit's titleProtectFlag (X_UpdateTitle, the shape verified
/// in plan 86.3). A delete the unit still refuses with error
/// 877 — the title was protected after the list in hand was
/// fetched — is explained as protection and resynced, not
/// reported as a generic failure.
///
/// Plan 100: the list loads progressively. The first chunk
/// (20 titles) is shown as soon as it arrives and the rest
/// follows page by page, instead of the screen waiting for
/// every page plus the DIDL Browse before showing anything.
/// While a stage is incomplete the screen says so beside the
/// filters, and an empty filtered result shows as still
/// loading, never as "no match" — search, filtering and
/// sorting are whole-set operations, and only the complete
/// stage settles them.
///
/// Plan 104 follow-up: a viewing's resume report (plan 102)
/// is reflected in the loaded list at once, the same
/// one-title patch as a protection update (plan 103). The
/// detail the viewer returns to shows the position just
/// recorded — or none, after a completed viewing cleared
/// it — instead of the snapshot from before the playback.
/// The unit already held the new point; only the display
/// lagged, which made the recording look unrecorded.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../app/ui_control_mode.dart';
import '../core/core.dart';
import 'app_shell.dart';
import 'app_typography.dart';
import 'channel_badge.dart';
import 'dlna_browser_view.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_chase_policy.dart';
import 'multi_nasne_policy.dart';
import 'playback_launcher.dart';
import 'player_screen.dart';
import 'player_seek_preview.dart';
import 'recording_stop_action.dart';
import 'title_list_filter.dart';
import 'titles_classic_view.dart';
import 'titles_torne_cards.dart';
import 'torne_theme.dart';
import 'torne_widgets.dart';
import 'schedules_screen.dart' show twoPaneBreakpoint;
import 'widgets.dart';

/// The resume start a title offers (plan 86): the position the
/// nasne recorded, as a duration, or null when there is nothing
/// to resume from (never played, or playback reached the start).
Duration? resumeStartOf(RecordedTitle title) {
  final seconds = title.resumePointSeconds;
  if (seconds == null || seconds <= 0) return null;
  return Duration(seconds: seconds);
}

/// How far before the recorded position a resume actually
/// starts (plan 98; the mechanism corrected by plan 102).
///
/// Plan 98 assumed the unit derives the position from what
/// it served, read-ahead included, and the rewind corrected
/// for the overshoot. Plan 102 measured otherwise: serving
/// alone never moves the unit's point — the point is what
/// the last client to play the title reported from its own
/// playhead when its playback ended (the official client's
/// write, and now this app's, plan 102). The recorded
/// position is therefore a watched position, and the rewind
/// is kept as a context rewind: a resume replays a few
/// seconds so the viewer picks the thread back up, and any
/// small overshoot in how a client reports is absorbed.
/// The choice dialog still names the recorded position —
/// that is what was watched to; only the open start moves.
const Duration resumeRewind = Duration(seconds: 10);

/// The start a "continue" choice opens at (plan 98): the
/// recorded position rewound by [resumeRewind], clamped at
/// the beginning. Zero when the title offers no resume.
Duration resumePlaybackStartOf(RecordedTitle title) {
  final recorded = resumeStartOf(title);
  if (recorded == null) return Duration.zero;
  final start = recorded - resumeRewind;
  return start < Duration.zero ? Duration.zero : start;
}

/// Asks whether to continue from [resumeStart] or start over
/// (plan 86). Returns true for "continue", false for "from the
/// beginning", and null when the dialog was dismissed without a
/// choice (the caller then does not start playback).
Future<bool?> showResumeChoiceDialog(
  BuildContext context,
  Duration resumeStart,
) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('前回の続きがあります'),
      content: Text(
        '前回は ${formatDurationSeconds(resumeStart.inSeconds)} まで観ました。'
        '続きから再生しますか？',
        style: appDateTimeTextStyle(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('最初から再生'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('続きから再生'),
        ),
      ],
    ),
  );
}

enum _RecordingStopChoice { cancel, stopAndKeep, stopAndDelete }

/// Stops an active recording from the Recorded Titles screen, optionally
/// waiting for nasne to clear `recordingFlag` and deleting the title.
Future<void> stopRecordingTitleFlow({
  required BuildContext context,
  required ProviderContainer container,
  required RegisteredNasne reg,
  required RecordedTitle title,
  required bool askKeepOrDelete,
  VoidCallback? onDeleted,
}) async {
  final choice = await showDialog<_RecordingStopChoice>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(askKeepOrDelete ? '録画を停止しますか？' : '録画中のタイトルです'),
      content: Text(
        askKeepOrDelete
            ? '「${title.title}」の録画を停止します。\nこれまでの録画を残すか、停止して削除するかを選択してください。'
            : '「${title.title}」は現在録画中です。\n録画を停止してから削除しますか？',
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.of(dialogContext).pop(_RecordingStopChoice.cancel),
          child: const Text('キャンセル'),
        ),
        if (askKeepOrDelete)
          OutlinedButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext)
                .pop(_RecordingStopChoice.stopAndKeep),
            child: const Text('停止して残す'),
          ),
        FilledButton(
          autofocus: !askKeepOrDelete,
          onPressed: () => Navigator.of(dialogContext)
              .pop(_RecordingStopChoice.stopAndDelete),
          child: const Text('停止して削除'),
        ),
      ],
    ),
  );
  if (choice == null ||
      choice == _RecordingStopChoice.cancel ||
      !context.mounted) {
    return;
  }

  final services = container.read(deviceServicesProvider(reg));
  try {
    final schedules = await services.schedules
        .listSchedules()
        .timeout(const Duration(seconds: 6));
    final active = findActiveScheduleForTitle(
      schedules,
      title,
      now: DateTime.now(),
    );
    if (active == null) {
      invalidateRecordingRelatedProviders(container, reg);
      if (choice == _RecordingStopChoice.stopAndDelete && !title.protectFlag) {
        final deleted = await waitAndDeleteStoppedTitle(
          titles: services.titles,
          titleId: title.id,
          maxAttempts: 2,
          retryDelay: const Duration(milliseconds: 600),
        );
        invalidateRecordingRelatedProviders(container, reg);
        if (deleted && context.mounted) {
          showSnack(context, '録画済みタイトルを削除しました');
          onDeleted?.call();
          return;
        }
      }
      if (context.mounted) {
        showSnack(context, '録画は既に終了しています（一覧を更新しました）');
      }
      return;
    }

    await stopRecordingScheduleAndRefresh(
      container: container,
      reg: reg,
      scheduleId: active.id,
      timeout: const Duration(seconds: 6),
    );
    if (!context.mounted) return;

    if (choice == _RecordingStopChoice.stopAndKeep) {
      await waitUntilTitleStopped(
        titles: services.titles,
        titleId: title.id,
      );
      invalidateRecordingRelatedProviders(container, reg);
      if (context.mounted) {
        showSnack(context, '録画を停止しました');
      }
      return;
    }

    if (title.protectFlag) {
      await waitUntilTitleStopped(
        titles: services.titles,
        titleId: title.id,
      );
      invalidateRecordingRelatedProviders(container, reg);
      if (context.mounted) {
        showSnack(context, '録画を停止しました（保護されているため削除されません）');
      }
      return;
    }

    final deleted = await waitAndDeleteStoppedTitle(
      titles: services.titles,
      titleId: title.id,
    );
    invalidateRecordingRelatedProviders(container, reg);
    if (!context.mounted) return;
    if (deleted) {
      showSnack(context, '録画を停止して削除しました');
      onDeleted?.call();
    } else {
      showSnack(context, '録画を停止しました（削除は少し待ってから再度お試しください）');
    }
  } catch (e) {
    if (context.mounted) {
      showSnack(context, userMessageForError(e));
    }
  }
}

/// The title deletion flow (plan 86.3), shared by the detail
/// view's delete button and the list's long-press. Protected
/// titles (the unit's guard against accidental deletion) are
/// refused with the reason; currently-recording titles offer
/// stopping first. Anything else asks first —
/// deletion cannot be undone — then deletes, refreshes the
/// list and counts, and reports. [onDeleted] runs after a
/// successful deletion (the detail page uses it to go back to
/// the list; the two-pane layout needs nothing, its selection
/// simply stops resolving).
Future<void> deleteRecordedTitle({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required RecordedTitle title,
  VoidCallback? onDeleted,
}) async {
  if (title.protectFlag) {
    await _showDeleteRefusal(context, 'このタイトルは保護されているため削除できません。');
    return;
  }
  if (title.recordingFlag) {
    await stopRecordingTitleFlow(
      context: context,
      container: ProviderScope.containerOf(context, listen: false),
      reg: reg,
      title: title,
      askKeepOrDelete: false,
      onDeleted: onDeleted,
    );
    return;
  }
  final confirmed = await confirmDialog(
    context,
    title: 'タイトルを削除',
    message: '「${title.title}」を削除しますか？\n削除した録画は元に戻せません。',
    confirmLabel: '削除',
  );
  if (!confirmed || !context.mounted) return;
  try {
    await ref.read(deviceServicesProvider(reg)).titles.deleteTitle(title.id);
  } on NasneError catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title delete failed: $e');
    if (!context.mounted) return;
    if (e.code == '877') {
      // The unit refused: the title is protected there even
      // though the list in hand said otherwise (plan 86.3 —
      // protection can be set from another client after the
      // list was fetched). Resync the list and explain it the
      // same way as the up-front refusal.
      ref.invalidate(titlesProvider(reg));
      await _showDeleteRefusal(context, 'このタイトルは保護されているため削除できません。');
      return;
    }
    showSnack(context, userMessageForError(e));
    return;
  } catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title delete failed: $e');
    if (context.mounted) showSnack(context, '削除できませんでした');
    return;
  }
  ref.invalidate(titlesProvider(reg));
  ref.invalidate(titleCountsProvider(reg));
  if (!context.mounted) return;
  showSnack(context, '削除しました');
  onDeleted?.call();
}

/// Returns whether [title] is eligible for multi-select batch deletion.
/// Protected titles and actively recording titles are excluded for safety.
bool canBatchDeleteRecordedTitle(RecordedTitle title) =>
    !title.protectFlag && !title.recordingFlag;

enum RecordedTitleQuickAction { delete, multiSelect, toggleProtect }

/// Shows the quick action menu for a recorded title row (triggered via long-press,
/// Fire TV remote select-hold / menu key, or desktop right-click).
Future<RecordedTitleQuickAction?> showRecordedTitleQuickMenu({
  required BuildContext context,
  required RecordedTitle title,
}) {
  final isProtected = title.protectFlag;
  final isRecording = title.recordingFlag;
  final deleteLabel = isRecording
      ? '録画を停止して削除'
      : isProtected
      ? '保護されているため削除できません'
      : 'この番組を削除';
  return showDialog<RecordedTitleQuickAction>(
    context: context,
    builder: (dialogContext) => Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: swallowActivateRepeatKeyEvent,
      child: SimpleDialog(
        title: Text(
          title.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16),
        ),
        children: [
        SimpleDialogOption(
          onPressed: () =>
              Navigator.of(dialogContext).pop(RecordedTitleQuickAction.delete),
          child: Row(
            children: [
              Icon(
                isRecording
                    ? Icons.stop_circle_outlined
                    : Icons.delete_outline,
                color: isProtected
                    ? Theme.of(dialogContext).disabledColor
                    : Theme.of(dialogContext).colorScheme.error,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  deleteLabel,
                  style: TextStyle(
                    color: isProtected
                        ? Theme.of(dialogContext).disabledColor
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.of(
            dialogContext,
          ).pop(RecordedTitleQuickAction.multiSelect),
          child: const Row(
            children: [
              Icon(Icons.checklist),
              SizedBox(width: 12),
              Expanded(child: Text('複数選択して一括削除…')),
            ],
          ),
        ),
        if (!isRecording)
          SimpleDialogOption(
            onPressed: () => Navigator.of(
              dialogContext,
            ).pop(RecordedTitleQuickAction.toggleProtect),
            child: Row(
              children: [
                Icon(isProtected ? Icons.lock_open : Icons.lock_outline),
                const SizedBox(width: 12),
                Expanded(child: Text(isProtected ? '保護を解除' : '保護する')),
              ],
            ),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Row(
            children: [
              Icon(Icons.close),
              SizedBox(width: 12),
              Expanded(child: Text('キャンセル')),
            ],
          ),
        ),
      ],
      ),
    ),
  );
}

/// Sequentially deletes multiple recorded titles after a single confirmation,
/// showing live progress and invalidating each affected nasne once at the end.
Future<({int deleted, int failed, int protectedSkipped})>
batchDeleteRecordedTitles({
  required BuildContext context,
  required WidgetRef ref,
  required List<({RegisteredNasne reg, RecordedTitle title})> targets,
  VoidCallback? onCompleted,
}) async {
  final eligible = [
    for (final item in targets)
      if (canBatchDeleteRecordedTitle(item.title)) item,
  ];
  if (eligible.isEmpty) {
    if (context.mounted) {
      showSnack(context, '削除できる番組が選択されていません');
    }
    return (deleted: 0, failed: 0, protectedSkipped: 0);
  }

  final previewLines = <String>[
    for (final item in eligible.take(5)) '・${item.title.title}',
    if (eligible.length > 5) 'ほか ${eligible.length - 5} 件',
  ];
  final confirmed = await confirmDialog(
    context,
    title: '${eligible.length} 件の録画を削除',
    message:
        '選択した ${eligible.length} 件の録画を削除しますか？\n'
        '${previewLines.join('\n')}\n\n'
        '削除した録画は元に戻せません。',
    confirmLabel: '${eligible.length} 件を削除',
  );
  if (!confirmed || !context.mounted) {
    return (deleted: 0, failed: 0, protectedSkipped: 0);
  }

  final container = ProviderScope.containerOf(context, listen: false);
  final progressNotifier = ValueNotifier<({int done, int total, String title})>(
    (done: 0, total: eligible.length, title: eligible.first.title.title),
  );
  var progressDialogOpen = true;
  final dialogFuture = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('録画を削除中…'),
        content: ValueListenableBuilder<({int done, int total, String title})>(
          valueListenable: progressNotifier,
          builder: (_, state, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${state.done} / ${state.total} 件完了'),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: state.total > 0 ? state.done / state.total : null,
              ),
              const SizedBox(height: 8),
              Text(
                state.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
  ).whenComplete(() => progressDialogOpen = false);

  var deleted = 0;
  var failed = 0;
  var protectedSkipped = 0;
  final affectedRegs = <RegisteredNasne>{};

  try {
    for (var i = 0; i < eligible.length; i++) {
      final item = eligible[i];
      progressNotifier.value = (
        done: i,
        total: eligible.length,
        title: item.title.title,
      );
      try {
        await container
            .read(deviceServicesProvider(item.reg))
            .titles
            .deleteTitle(item.title.id);
        deleted++;
        affectedRegs.add(item.reg);
      } on NasneError catch (e) {
        container.read(diagLogProvider)(
          DiagCategory.ui,
          'batch title delete failed (${item.title.id}): $e',
        );
        affectedRegs.add(item.reg);
        if (e.code == '877') {
          protectedSkipped++;
        } else {
          failed++;
        }
      } catch (e) {
        container.read(diagLogProvider)(
          DiagCategory.ui,
          'batch title delete failed (${item.title.id}): $e',
        );
        failed++;
      }
    }
    progressNotifier.value = (
      done: eligible.length,
      total: eligible.length,
      title: '一覧を更新しています…',
    );
  } finally {
    if (progressDialogOpen && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    await dialogFuture;
    progressNotifier.dispose();
  }

  for (final r in affectedRegs) {
    container.invalidate(titlesProvider(r));
    container.invalidate(titleCountsProvider(r));
  }
  onCompleted?.call();

  if (context.mounted) {
    if (failed == 0 && protectedSkipped == 0) {
      showSnack(context, '$deleted 件の録画を削除しました');
    } else {
      final details = <String>[
        if (protectedSkipped > 0) '保護中 $protectedSkipped 件',
        if (failed > 0) '失敗 $failed 件',
      ].join('・');
      showSnack(context, '$deleted 件を削除しました（$details）');
    }
  }
  return (deleted: deleted, failed: failed, protectedSkipped: protectedSkipped);
}

/// The protection toggle flow (plan 98), driven by the title
/// detail's switch: sends the X_UpdateTitle the unit expects
/// (the shape verified in plan 86.3), then rewrites the one
/// title's flag in the loaded list (plan 103). No refetch: the
/// whole list costs more the larger the library grows, and the
/// unit's title list may keep answering with the pre-update
/// flag for a while anyway (device-observed after plan 98), so
/// a refetch could not be trusted to settle the switch either.
/// The patched list state is what the row's lock icon and the
/// detail's switch both read, so both settle at once. A failure
/// changes nothing and surfaces the error. Returns whether the
/// unit accepted the update.
Future<bool> setRecordedTitleProtection({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required RecordedTitle title,
  required bool protect,
}) async {
  try {
    await ref
        .read(deviceServicesProvider(reg))
        .titles
        .setTitleProtection(title, protect: protect);
  } on NasneError catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title protect failed: $e');
    if (context.mounted) showSnack(context, userMessageForError(e));
    return false;
  } catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title protect failed: $e');
    if (context.mounted) showSnack(context, '保護を変更できませんでした');
    return false;
  }
  ref.read(titlesProvider(reg).notifier).applyProtection(title.id, protect);
  if (!context.mounted) return true;
  showSnack(context, protect ? '保護しました' : '保護を解除しました');
  return true;
}

/// Applies [protect] sequentially to multiple recorded titles (for batch menu).
Future<void> setRecordedTitlesProtectionBatch({
  required BuildContext context,
  required WidgetRef ref,
  required List<({RegisteredNasne reg, RecordedTitle title})> targets,
  required bool protect,
}) async {
  var updated = 0;
  var failed = 0;
  for (final item in targets) {
    if (item.title.recordingFlag) continue;
    try {
      await ref
          .read(deviceServicesProvider(item.reg))
          .titles
          .setTitleProtection(item.title, protect: protect);
      ref
          .read(titlesProvider(item.reg).notifier)
          .applyProtection(item.title.id, protect);
      updated++;
    } catch (_) {
      failed++;
    }
  }
  if (!context.mounted) return;
  if (failed == 0) {
    showSnack(context, '$updated件を${protect ? 'ロック' : 'ロック解除'}しました');
  } else {
    showSnack(context, '$updated件を更新、$failed件は変更できませんでした');
  }
}

/// Sets or clears a title's unwatched (`titleNewFlag`) flag via X_UpdateTitle
/// (real-device verified) and patches the loaded list state in place.
Future<bool> setRecordedTitleNewFlag({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required RecordedTitle title,
  required bool isNew,
}) async {
  try {
    await ref
        .read(deviceServicesProvider(reg))
        .titles
        .setTitleNewFlag(title, isNew: isNew);
  } on NasneError catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title newFlag update failed: $e');
    if (context.mounted) showSnack(context, userMessageForError(e));
    return false;
  } catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title newFlag update failed: $e');
    if (context.mounted) showSnack(context, '未視聴状態を変更できませんでした');
    return false;
  }
  ref.read(titlesProvider(reg).notifier).applyNewFlag(title.id, isNew);
  if (!context.mounted) return true;
  showSnack(context, isNew ? '未視聴に戻しました' : '視聴済みにしました');
  return true;
}

/// Applies [isNew] sequentially to multiple recorded titles (folder/batch menu).
Future<void> setRecordedTitlesNewFlagBatch({
  required BuildContext context,
  required WidgetRef ref,
  required List<({RegisteredNasne reg, RecordedTitle title})> targets,
  required bool isNew,
}) async {
  var updated = 0;
  var failed = 0;
  for (final item in targets) {
    if (item.title.recordingFlag) continue;
    try {
      await ref
          .read(deviceServicesProvider(item.reg))
          .titles
          .setTitleNewFlag(item.title, isNew: isNew);
      ref
          .read(titlesProvider(item.reg).notifier)
          .applyNewFlag(item.title.id, isNew);
      updated++;
    } catch (_) {
      failed++;
    }
  }
  if (!context.mounted) return;
  if (failed == 0) {
    showSnack(
      context,
      '$updated件を${isNew ? '未視聴に戻しました' : '視聴済みにしました'}',
    );
  } else {
    showSnack(context, '$updated件を更新、$failed件は変更できませんでした');
  }
}

/// Launches playback for [title] on [reg], used by both detail view & right drawer.
/// When [playlistQueue] is non-empty, plays each queued title back-to-back.
Future<void> launchRecordedTitlePlayback({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required RecordedTitle title,
  bool? useMobileOverride,
  PlaybackQuality? qualityOverride,
  bool forceFromStart = false,
  List<({RegisteredNasne reg, RecordedTitle title})>? playlistQueue,
}) async {
  final services = ref.read(deviceServicesProvider(reg));
  final engine = services.playback;
  if (!engine.isSupported) {
    await showPlaybackUnsupportedDialog(context, subject: '録画の再生');
    return;
  }
  if (title.res.isEmpty) {
    showSnack(context, '再生可能なコンテンツがありません');
    return;
  }
  final PlaybackQuality preferredQuality =
      qualityOverride ??
      (useMobileOverride != null
          ? (useMobileOverride ? PlaybackQuality.mobile : PlaybackQuality.dr)
          : ref.read(playbackQualityChoiceProvider));
  final res =
      title.res.resForPreferredQuality(preferredQuality) ?? title.res.first;
  final bool useMobile = res.quality == PlaybackQuality.mobile.value;

  Duration? initialStart;
  if (!forceFromStart) {
    final resumePos = resumeStartOf(title);
    if (resumePos != null) {
      final resume = await showResumeChoiceDialog(context, resumePos);
      if (!context.mounted || resume == null) return;
      initialStart = resume ? resumePlaybackStartOf(title) : null;
    }
  }
  if (!context.mounted) return;
  final detailMeta = _formatRecordedDetailMeta(title);
  final detailBody = formatProgramDetailBody(
    description: title.description,
    longDescription: title.longDescription,
  );
  final container = ProviderScope.containerOf(context, listen: false);
  await startPlaybackAndShowPlayer(
    context: context,
    ref: ref,
    start: () => engine.startPlayback(
      title,
      res,
      isChaseRecording: title.recordingFlag,
      isRecordingStillActive: title.recordingFlag
          ? buildNasneRecordingActiveChecker(services.metadata, title.id)
          : null,
    ),
    buildPlayer: (session) => _buildRecordedPlayerScreen(
      container: container,
      reg: reg,
      engine: engine,
      title: title,
      session: session,
      useMobile: useMobile,
      initialStart: initialStart,
      detailMeta: detailMeta,
      detailBody: detailBody,
      playlistQueue: playlistQueue,
    ),
    unsupportedSubject: '録画の再生',
  );
}

/// Launches continuous sequential playback across [targets] (checked items or
/// folder episodes), filtering out entries without playable resources.
Future<void> launchContinuousRecordedPlayback({
  required BuildContext context,
  required WidgetRef ref,
  required List<({RegisteredNasne reg, RecordedTitle title})> targets,
}) async {
  final playable = [
    for (final item in targets)
      if (item.title.res.isNotEmpty) item,
  ];
  if (playable.isEmpty) {
    showSnack(context, '再生可能なコンテンツがありません');
    return;
  }
  final first = playable.first;
  final rest = playable.length > 1 ? playable.sublist(1) : null;
  await launchRecordedTitlePlayback(
    context: context,
    ref: ref,
    reg: first.reg,
    title: first.title,
    forceFromStart: playable.length > 1,
    playlistQueue: rest,
  );
}

/// The resume report a closing player makes (plan 102), and
/// its reflection in the loaded list (plan 104 follow-up).
///
/// The unit is told where the viewing stopped; on success
/// the one title's resume point in the loaded list is
/// rewritten with the reported value — the same one-title
/// patch as a protection update (plan 103) — so the detail
/// the viewer returns to shows the position that was just
/// recorded, and a completed viewing's clear (a reported
/// zero) shows as no position. A failure throws before the
/// patch: the display keeps the old value, and the player's
/// teardown logs the failed report. No refetch either way.
Future<void> _reportResumePositionWithContainer({
  required ProviderContainer container,
  required RegisteredNasne reg,
  required String titleId,
  required Duration position,
}) async {
  await container
      .read(deviceServicesProvider(reg))
      .titles
      .setResumePosition(titleId, position);
  container
      .read(titlesProvider(reg).notifier)
      .applyResumePoint(titleId, position.inSeconds);
}

Future<void> reportResumePosition({
  required WidgetRef ref,
  required RegisteredNasne reg,
  required String titleId,
  required Duration position,
}) async {
  await ref
      .read(deviceServicesProvider(reg))
      .titles
      .setResumePosition(titleId, position);
  ref
      .read(titlesProvider(reg).notifier)
      .applyResumePoint(titleId, position.inSeconds);
}

String? _formatRecordedDetailMeta(RecordedTitle title) {
  final parts = <String>[
    if (title.scheduledStart != null)
      formatDateTimeWithWeekdayJst(title.scheduledStart!),
    if (title.scheduledDurationSeconds != null)
      formatDurationSeconds(title.scheduledDurationSeconds!),
    if (title.channelName != null && title.channelName!.isNotEmpty)
      title.channelName!,
    if (title.genre != null && title.genre!.isNotEmpty) title.genre!,
  ];
  return parts.isEmpty ? null : parts.join(' ・ ');
}

({RegisteredNasne reg, RecordedTitle title})? _resolveNextRecordedEpisode({
  required ProviderContainer container,
  required RegisteredNasne currentReg,
  required RecordedTitle currentTitle,
}) {
  try {
    final regs = container.read(registrationsProvider).value;
    final candidates = (regs != null && regs.isNotEmpty) ? regs : [currentReg];
    final allTitles = <RecordedTitle>[];
    final ownerByIdentity = Map<RecordedTitle, RegisteredNasne>.identity();
    for (final reg in candidates) {
      if (reg.host.isEmpty) continue;
      final stage = container.read(titlesProvider(reg)).value;
      if (stage == null || stage.titles.isEmpty) continue;
      for (final item in stage.titles) {
        if (item.res.isEmpty) continue;
        allTitles.add(item);
        ownerByIdentity[item] = reg;
      }
    }
    if (allTitles.length < 2) return null;
    final groups = groupRecordedTitles(
      allTitles,
      sort: TitleSortOrder.recordedOldest,
    );
    for (final group in groups) {
      if (!group.isFolder) continue;
      if (!group.titles.any((t) => t.id == currentTitle.id)) continue;
      final next = resolveNextEpisodeInSeries(
        current: currentTitle,
        groupTitles: group.titles,
      );
      if (next == null) return null;
      final owner = ownerByIdentity[next] ?? currentReg;
      return (reg: owner, title: next);
    }
  } catch (_) {}
  return null;
}

Iterable<int> _recordedChannelBandCandidates(int? broadcastingType) {
  if (broadcastingType == terrestrialBroadcastingType ||
      broadcastingType == bsBroadcastingType ||
      broadcastingType == csBroadcastingType) {
    return [broadcastingType!];
  }
  return const [
    terrestrialBroadcastingType,
    bsBroadcastingType,
    csBroadcastingType,
  ];
}

typedef RecordedChannelAssets = ({
  List<Channel> terrestrialChannels,
  List<Channel> bsChannels,
  List<Channel> csChannels,
  Map<int, List<int>> terrestrialLogos,
  Map<int, List<int>> bsLogos,
  Map<int, List<int>> csLogos,
});

RecordedChannelAssets watchRecordedChannelAssets(
  WidgetRef ref,
  RegisteredNasne owner,
) {
  final terrestrialChannels =
      ref.watch(channelsProvider(owner)).value ?? const <Channel>[];
  final bsChannels =
      ref.watch(bsChannelsProvider(owner)).value ?? const <Channel>[];
  final csChannels =
      ref.watch(csChannelsProvider(owner)).value ?? const <Channel>[];
  return (
    terrestrialChannels: terrestrialChannels,
    bsChannels: bsChannels,
    csChannels: csChannels,
    terrestrialLogos: terrestrialChannels.isNotEmpty
        ? (ref.watch(channelLogosProvider(owner)).value ??
              const <int, List<int>>{})
        : const <int, List<int>>{},
    bsLogos: bsChannels.isNotEmpty
        ? (ref.watch(bsChannelLogosProvider(owner)).value ??
              const <int, List<int>>{})
        : const <int, List<int>>{},
    csLogos: csChannels.isNotEmpty
        ? (ref.watch(csChannelLogosProvider(owner)).value ??
              const <int, List<int>>{})
        : const <int, List<int>>{},
  );
}

({String? number, Uint8List? logo}) resolveRecordedMetaFromAssets(
  RecordedTitle title,
  RecordedChannelAssets? assets,
) {
  if (assets == null) return (number: null, logo: null);
  final serviceId = title.channel?.serviceId;
  final channelName = title.channelName;
  String? number;
  Uint8List? logo;
  for (final bandType in _recordedChannelBandCandidates(
    title.channel?.broadcastingType,
  )) {
    final channels = switch (bandType) {
      terrestrialBroadcastingType => assets.terrestrialChannels,
      bsBroadcastingType => assets.bsChannels,
      csBroadcastingType => assets.csChannels,
      _ => const <Channel>[],
    };
    final logos = switch (bandType) {
      terrestrialBroadcastingType => assets.terrestrialLogos,
      bsBroadcastingType => assets.bsLogos,
      csBroadcastingType => assets.csLogos,
      _ => const <int, List<int>>{},
    };
    number ??= resolveRecordedChannelNumberLabel(
      serviceId: serviceId,
      channelName: channelName,
      channels: channels,
    );
    logo ??= resolveRecordedChannelLogoBytes(
      serviceId: serviceId,
      channelName: channelName,
      channels: channels,
      logos: logos,
    );
    if (number != null && logo != null) break;
  }
  return (number: number, logo: logo);
}

({String? number, Uint8List? logo}) _resolveCachedRecordedChannelMetadata(
  ProviderContainer container,
  RegisteredNasne reg,
  RecordedTitle title,
) {
  final serviceId = title.channel?.serviceId;
  final channelName = title.channelName;
  String? number;
  Uint8List? logo;
  for (final bandType in _recordedChannelBandCandidates(
    title.channel?.broadcastingType,
  )) {
    final channels = switch (bandType) {
      terrestrialBroadcastingType =>
        container.read(channelsProvider(reg)).value ?? const <Channel>[],
      bsBroadcastingType =>
        container.read(bsChannelsProvider(reg)).value ?? const <Channel>[],
      csBroadcastingType =>
        container.read(csChannelsProvider(reg)).value ?? const <Channel>[],
      _ => const <Channel>[],
    };
    final logos = switch (bandType) {
      terrestrialBroadcastingType =>
        container.read(channelLogosProvider(reg)).value ??
            const <int, List<int>>{},
      bsBroadcastingType =>
        container.read(bsChannelLogosProvider(reg)).value ??
            const <int, List<int>>{},
      csBroadcastingType =>
        container.read(csChannelLogosProvider(reg)).value ??
            const <int, List<int>>{},
      _ => const <int, List<int>>{},
    };
    number ??= resolveRecordedChannelNumberLabel(
      serviceId: serviceId,
      channelName: channelName,
      channels: channels,
    );
    logo ??= resolveRecordedChannelLogoBytes(
      serviceId: serviceId,
      channelName: channelName,
      channels: channels,
      logos: logos,
    );
    if (number != null && logo != null) break;
  }
  return (number: number, logo: logo);
}

Future<({String? number, Uint8List? logo})> _loadRecordedChannelMetadata(
  ProviderContainer container,
  RegisteredNasne reg,
  RecordedTitle title,
) async {
  final serviceId = title.channel?.serviceId;
  final channelName = title.channelName;
  String? number;
  Uint8List? logo;
  for (final bandType in _recordedChannelBandCandidates(
    title.channel?.broadcastingType,
  )) {
    final channelProvider = switch (bandType) {
      terrestrialBroadcastingType => channelsProvider(reg),
      bsBroadcastingType => bsChannelsProvider(reg),
      csBroadcastingType => csChannelsProvider(reg),
      _ => null,
    };
    final logoProvider = switch (bandType) {
      terrestrialBroadcastingType => channelLogosProvider(reg),
      bsBroadcastingType => bsChannelLogosProvider(reg),
      csBroadcastingType => csChannelLogosProvider(reg),
      _ => null,
    };
    List<Channel> channels = const [];
    Map<int, List<int>> logos = const {};
    await Future.wait([
      if (channelProvider != null)
        () async {
          try {
            channels = await container
                .read(channelProvider.future)
                .timeout(const Duration(seconds: 6));
          } catch (_) {}
        }(),
      if (logoProvider != null)
        () async {
          try {
            logos = await container
                .read(logoProvider.future)
                .timeout(const Duration(seconds: 6));
          } catch (_) {}
        }(),
    ]);
    number ??= resolveRecordedChannelNumberLabel(
      serviceId: serviceId,
      channelName: channelName,
      channels: channels,
    );
    logo ??= resolveRecordedChannelLogoBytes(
      serviceId: serviceId,
      channelName: channelName,
      channels: channels,
      logos: logos,
    );
    if (number != null && logo != null) break;
  }
  return (number: number, logo: logo);
}

Widget _buildRecordedPlayerScreen({
  required ProviderContainer container,
  required RegisteredNasne reg,
  required PlaybackEngine engine,
  required RecordedTitle title,
  required PlaybackSession session,
  required bool useMobile,
  required Duration? initialStart,
  required String? detailMeta,
  required String? detailBody,
  String? initialCornerNotice,
  List<({RegisteredNasne reg, RecordedTitle title})>? playlistQueue,
}) {
  final canSwitchQuality =
      title.originalRes != null &&
      title.mobileRes != null &&
      title.originalRes != title.mobileRes;
  final knownDuration =
      (useMobile ? title.mobileRes?.duration : title.originalRes?.duration) ??
      (title.scheduledDurationSeconds != null
          ? Duration(seconds: title.scheduledDurationSeconds!)
          : null);
  final recordedBroadcastTimeRange = title.scheduledStart != null
      ? formatRecordedBroadcastTimeRangeJst(
          title.scheduledStart!,
          title.scheduledDurationSeconds,
        )
      : null;
  final bool hasExplicitQueue =
      playlistQueue != null && playlistQueue.isNotEmpty;
  final ({RegisteredNasne reg, RecordedTitle title})? nextTarget =
      hasExplicitQueue
          ? playlistQueue.first
          : _resolveNextRecordedEpisode(
              container: container,
              currentReg: reg,
              currentTitle: title,
            );
  final remainingQueue = hasExplicitQueue && playlistQueue.length > 1
      ? playlistQueue.sublist(1)
      : null;
  final initialChannelMeta = _resolveCachedRecordedChannelMetadata(
    container,
    reg,
    title,
  );
  return PlayerScreen(
    title: title.title,
    session: session,
    isInProgressRecording: title.recordingFlag,
    initialStart: initialStart,
    knownDuration: knownDuration,
    recordedChannelName: title.channelName,
    initialRecordedChannelNumber: initialChannelMeta.number,
    initialRecordedChannelLogo: initialChannelMeta.logo,
    loadRecordedChannelMetadata: () =>
        _loadRecordedChannelMetadata(container, reg, title),
    recordedBroadcastTimeRange: recordedBroadcastTimeRange,
    recordedScheduledStart: title.scheduledStart,
    recordedBroadcastingType: title.channel?.broadcastingType,
    recordedServiceId: title.channel?.serviceId,
    programDetailTitle: title.title,
    programDetailMeta: detailMeta,
    programDetailBody: detailBody,
    canSwitchQuality: canSwitchQuality,
    currentUseMobile: useMobile,
    initialCornerNotice: initialCornerNotice,
    nextEpisodeTitle: nextTarget?.title.title,
    onPlayNextEpisode: nextTarget != null
        ? (playerContext, stopCurrentSession) async {
            try {
              await _reportResumePositionWithContainer(
                container: container,
                reg: reg,
                titleId: title.id,
                position: Duration.zero,
              );
            } catch (_) {}
            await stopCurrentSession();
            final nextTitle = nextTarget.title;
            final nextReg = nextTarget.reg;
            final nextRes = useMobile
                ? (nextTitle.mobileRes ??
                      nextTitle.originalRes ??
                      nextTitle.res.first)
                : (nextTitle.originalRes ??
                      nextTitle.mobileRes ??
                      nextTitle.res.first);
            final PlaybackSession nextSession;
            try {
              final nextChecker = nextTitle.recordingFlag
                  ? buildNasneRecordingActiveChecker(
                      container.read(deviceServicesProvider(nextReg)).metadata,
                      nextTitle.id,
                    )
                  : null;
              nextSession = await engine.startPlayback(
                nextTitle,
                nextRes,
                isChaseRecording: nextTitle.recordingFlag,
                isRecordingStillActive: nextChecker,
              );
            } on NasneError {
              return null;
            }
            if (!playerContext.mounted) {
              await nextSession.stop();
              return null;
            }
            final nextEngine =
                container.read(deviceServicesProvider(nextReg)).playback;
            return _buildRecordedPlayerScreen(
              container: container,
              reg: nextReg,
              engine: nextEngine,
              title: nextTitle,
              session: nextSession,
              useMobile: useMobile,
              initialStart: null,
              detailMeta: _formatRecordedDetailMeta(nextTitle),
              detailBody: formatProgramDetailBody(
                description: nextTitle.description,
                longDescription: nextTitle.longDescription,
              ),
              initialCornerNotice: '次のエピソードを再生します',
              playlistQueue: remainingQueue,
            );
          }
        : null,
    onSwitchQuality: canSwitchQuality
        ? (
            playerContext,
            nextUseMobile,
            currentPosition,
            stopCurrentSession,
          ) async {
            await stopCurrentSession();
            final nextRes = nextUseMobile
                ? title.mobileRes!
                : title.originalRes!;
            final prevRes = useMobile
                ? (title.mobileRes ?? title.originalRes ?? title.res.first)
                : (title.originalRes ?? title.mobileRes ?? title.res.first);
            var actualUseMobile = nextUseMobile;
            String? notice;
            PlaybackSession nextSession;
            final chaseChecker = title.recordingFlag
                ? buildNasneRecordingActiveChecker(
                    container.read(deviceServicesProvider(reg)).metadata,
                    title.id,
                  )
                : null;
            try {
              nextSession = await engine.startPlayback(
                title,
                nextRes,
                isChaseRecording: title.recordingFlag,
                isRecordingStillActive: chaseChecker,
              );
              notice = nextUseMobile ? 'モバイル画質に切り替えました' : '元画質に切り替えました';
            } on NasneError {
              actualUseMobile = useMobile;
              nextSession = await engine.startPlayback(
                title,
                prevRes,
                isChaseRecording: title.recordingFlag,
                isRecordingStillActive: chaseChecker,
              );
              notice = '画質を切り替えられませんでした（元の画質で継続）';
            }
            if (!playerContext.mounted) {
              await nextSession.stop();
              return null;
            }
            return _buildRecordedPlayerScreen(
              container: container,
              reg: reg,
              engine: engine,
              title: title,
              session: nextSession,
              useMobile: actualUseMobile,
              initialStart:
                  currentPosition > Duration.zero ? currentPosition : null,
              detailMeta: detailMeta,
              detailBody: detailBody,
              initialCornerNotice: notice,
            );
          }
        : null,
    // Leaving the player reports where the viewing stopped (plan 102), so
    // the unit's resume point follows even after in-player quality switching.
    onResumePosition: (position) => _reportResumePositionWithContainer(
      container: container,
      reg: reg,
      titleId: title.id,
      position: position,
    ),
    // The chapter points load as the player opens (plan 112); the service
    // validates them against the listed duration.
    loadChapters: () => container
        .read(deviceServicesProvider(reg))
        .titles
        .fetchChapters(
          title.id,
          durationSeconds: title.scheduledDurationSeconds ?? 0,
        ),
    seekThumbnailSource: SeekThumbnailSource(
      loadMap: () => container
          .read(deviceServicesProvider(reg))
          .titles
          .fetchThumbnailMap(title.id),
      loadEntry: (entry) => container
          .read(deviceServicesProvider(reg))
          .titles
          .fetchThumbnailEntry(title.id, entry),
    ),
  );
}

Future<void> _showDeleteRefusal(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('削除できません'),
      content: Text(message),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

class TitlesScreen extends ConsumerStatefulWidget {
  const TitlesScreen({super.key});

  @override
  ConsumerState<TitlesScreen> createState() => _TitlesScreenState();
}

class _TitlesScreenState extends ConsumerState<TitlesScreen> {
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
    final uiStyle = ref.watch(appUiStyleProvider);
    setAppTorneTypography(uiStyle.isTorne);
    if (uiStyle.isClassic) {
      return const TitlesClassicView();
    }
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
        : _TitleList(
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
    final showLegacyAppBar = reg == null || activeDlna != null;
    return PopScope(
      canPop: !inSelection,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inSelection) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        appBar: showLegacyAppBar
            ? AppBar(
                title: Text(
                  '録画済み',
                  style: appDisplayHeadingTextStyle(),
                ),
                actions: [
                  if (reg != null && activeDlna == null)
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: '更新',
                      onPressed: () =>
                          unawaited(refreshTitlesTabProviders(ref, activeRegs)),
                    ),
                ],
              )
            : null,
        body: body,
      ),
    );
  }
}

Future<void> refreshTitlesTabProviders(
  WidgetRef ref,
  List<RegisteredNasne> activeRegs,
) async {
  for (final r in activeRegs) {
    ref.invalidate(titlesProvider(r));
    ref.invalidate(titleCountsProvider(r));
  }
  await Future.wait([
    for (final r in activeRegs)
      ref.read(titlesProvider(r).future).then<void>((_) {}, onError: (_) {}),
  ]);
}

class _TitleList extends ConsumerStatefulWidget {
  const _TitleList({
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
  ConsumerState<_TitleList> createState() => _TitleListState();
}

class _TitleListState extends ConsumerState<_TitleList> {
  final _searchController = TextEditingController();
  late final PageController _pageController = PageController();
  final FocusNode _topChromeFocusNode = FocusNode(debugLabel: 'titlesTopChrome');
  final FocusNode _sortTabFocusNode = FocusNode(debugLabel: 'titlesSortTab');
  final FocusNode _searchBarFocusNode = FocusNode(debugLabel: 'titlesSearchBar');
  final FocusNode _listFocusNode = FocusNode(debugLabel: 'titlesList');
  late final Map<int, bool Function()> _tabBackHandlers;
  late final Map<int, bool Function()> _tabInitialFocusHandlers;
  bool _pendingInitialListFocus = false;
  String _query = '';
  bool _searchTitle = true;
  bool _searchDescription = true;
  TitleSortOrder _sort = TitleSortOrder.recordedNewest;
  String? _channelKey;
  String? _genre;
  int? _weekday;
  bool _unwatchedOnly = false;
  bool _lockedOnly = false;
  String? _nasneHostFilter;
  int _nasnePageIdx = 0;
  final Set<String> _expandedGroups = {};
  int _headerDropEpoch = 0;
  int _listStaggerEpoch = 0;
  int _sortFlipEpoch = 0;
  bool _lastAnimWasFlip = false;
  Map<String, double> _preSortTopByKey = {};
  final Map<int, Map<String, BuildContext>> _rowContextsByPage = {};
  bool _filtersDirty = false;
  // Session snapshot of already-seen NEW title keys so brand-new unwatched
  // titles show Red NEW during their first visit and switch to Cyan-Purple NEW
  // on the next visit/restart while still unwatched.
  Set<String>? _seenBeforeVisit;
  final Set<String> _recordedInVisit = <String>{};

  void _captureSeenSnapshotAndRecord(
    Iterable<RecordedTitle> titles,
    Map<RecordedTitle, RegisteredNasne> ownerByTitle,
    RegisteredNasne fallbackReg,
  ) {
    final notifier = ref.read(seenNewTitlesProvider.notifier);
    final persisted = ref.read(seenNewTitlesProvider);
    if (_seenBeforeVisit == null && notifier.isLoaded) {
      _seenBeforeVisit = Set<String>.from(persisted);
    }
    if (_seenBeforeVisit == null) return;
    final newlySeen = <String>[];
    for (final t in titles) {
      if (!t.newFlag) continue;
      final owner = ownerByTitle[t] ?? fallbackReg;
      final k = ownedItemKey(owner, t.id);
      if (!_seenBeforeVisit!.contains(k) && _recordedInVisit.add(k)) {
        newlySeen.add(k);
      }
    }
    if (newlySeen.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(ref.read(seenNewTitlesProvider.notifier).markSeen(newlySeen));
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _tabBackHandlers = ref.read(tabBackHandlersProvider);
    _tabInitialFocusHandlers = ref.read(tabInitialFocusHandlersProvider);
    _tabBackHandlers[AppTabs.titles] = _handleTitlesBack;
    _tabInitialFocusHandlers[AppTabs.titles] = _focusInitialTitlesTarget;
    unawaited(_loadPersistedFilters());
  }

  List<FocusNode> _sortedFocusableDescendants(FocusNode root) {
    final targets = root.traversalDescendants
        .where(
          (n) =>
              n.canRequestFocus &&
              !n.skipTraversal &&
              n.context != null &&
              n.rect.width > 0 &&
              n.rect.height > 0,
        )
        .toList();
    targets.sort((a, b) => a.rect.center.dx.compareTo(b.rect.center.dx));
    return targets;
  }

  bool _focusLeftNavigationRail(double referenceY) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return false;
    final leftEdge = box.localToGlobal(Offset.zero).dx;
    if (leftEdge <= 1.0) return false;
    final scope =
        FocusManager.instance.primaryFocus?.nearestScope ??
        _topChromeFocusNode.nearestScope;
    if (scope == null) return false;
    final leftNodes = scope.traversalDescendants.where((n) {
      if (!n.canRequestFocus || n.skipTraversal || n.context == null) {
        return false;
      }
      final r = n.rect;
      return r.width > 0 && r.height > 0 && r.right <= leftEdge + 2.0;
    }).toList();
    if (leftNodes.isEmpty) return false;
    leftNodes.sort(
      (a, b) => (a.rect.center.dy - referenceY).abs().compareTo(
        (b.rect.center.dy - referenceY).abs(),
      ),
    );
    leftNodes.first.requestFocus();
    return true;
  }

  bool _focusFirstListItem() {
    final nodes = _listFocusNode.traversalDescendants
        .where(
          (n) =>
              n.canRequestFocus &&
              !n.skipTraversal &&
              n.context != null &&
              n.rect.width > 0 &&
              n.rect.height > 0,
        )
        .toList();
    if (nodes.isEmpty) return false;
    nodes.sort((a, b) => a.rect.top.compareTo(b.rect.top));
    nodes.first.requestFocus();
    return true;
  }

  bool _focusKeywordInput() {
    final targets = _sortedFocusableDescendants(_searchBarFocusNode);
    if (targets.isEmpty) return false;
    targets.first.requestFocus();
    return true;
  }

  bool _focusSortTab() {
    if (_sortTabFocusNode.canRequestFocus && _sortTabFocusNode.context != null) {
      _sortTabFocusNode.requestFocus();
      return true;
    }
    final targets = _sortedFocusableDescendants(_topChromeFocusNode);
    if (targets.isEmpty) return false;
    targets.first.requestFocus();
    return true;
  }

  bool _focusInitialTitlesTarget() {
    if (_focusFirstListItem()) {
      _pendingInitialListFocus = false;
      return true;
    }
    _pendingInitialListFocus = true;
    return _focusKeywordInput();
  }

  /// Fire TV multi-step Back handler for Titles:
  /// 1st Back (from list) -> Keyword input (Right -> Filter settings)
  /// 2nd Back (from search bar) -> Sort tab (Right -> Multi-select)
  /// 3rd Back (from top header) -> returns false so AppShell focuses left rail.
  bool _handleTitlesBack() {
    if (widget.selectionMode) {
      widget.onExitSelectionMode();
      return true;
    }
    if (_listFocusNode.hasFocus) {
      return _focusKeywordInput();
    }
    if (_searchBarFocusNode.hasFocus) {
      return _focusSortTab();
    }
    if (_topChromeFocusNode.hasFocus) {
      return false;
    }
    return false;
  }

  KeyEventResult _handleTopChromeKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final targets = _sortedFocusableDescendants(_topChromeFocusNode);
    if (targets.isEmpty) return KeyEventResult.ignored;
    final curIdx = targets.indexWhere((n) => n.hasPrimaryFocus || n.hasFocus);
    final cur = curIdx >= 0 ? targets[curIdx] : targets.first;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (curIdx < 0) {
        targets.first.requestFocus();
      } else if (curIdx + 1 < targets.length) {
        targets[curIdx + 1].requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (curIdx > 0) {
        targets[curIdx - 1].requestFocus();
      } else {
        _focusLeftNavigationRail(cur.rect.center.dy);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      final searchTargets = _sortedFocusableDescendants(_searchBarFocusNode);
      if (searchTargets.isNotEmpty) {
        final targetDx = cur.rect.center.dx;
        searchTargets.sort(
          (a, b) => (a.rect.center.dx - targetDx).abs().compareTo(
            (b.rect.center.dx - targetDx).abs(),
          ),
        );
        searchTargets.first.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSearchBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final targets = _sortedFocusableDescendants(_searchBarFocusNode);
    if (targets.isEmpty) return KeyEventResult.ignored;
    final curIdx = targets.indexWhere((n) => n.hasPrimaryFocus || n.hasFocus);
    final cur = curIdx >= 0 ? targets[curIdx] : targets.first;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (curIdx < 0) {
        targets.first.requestFocus();
      } else if (curIdx + 1 < targets.length) {
        targets[curIdx + 1].requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (curIdx > 0) {
        targets[curIdx - 1].requestFocus();
      } else {
        _focusLeftNavigationRail(cur.rect.center.dy);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      final topTargets = _sortedFocusableDescendants(_topChromeFocusNode);
      if (topTargets.isNotEmpty) {
        final targetDx = cur.rect.center.dx;
        topTargets.sort(
          (a, b) => (a.rect.center.dx - targetDx).abs().compareTo(
            (b.rect.center.dx - targetDx).abs(),
          ),
        );
        topTargets.first.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_focusFirstListItem()) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _loadPersistedFilters() async {
    final store = ref.read(keyValueStoreProvider);
    final raw = await store.read(TorneTitleFilterState.storageKey);
    if (!mounted || _filtersDirty) return;
    final restored = TorneTitleFilterState.tryDecodeJson(raw);
    if (restored == null) return;
    setState(() {
      _query = restored.query;
      _searchController.text = restored.query;
      _searchTitle = restored.searchTitle;
      _searchDescription = restored.searchDescription;
      _channelKey = restored.channelKey;
      _genre = restored.genre;
      _weekday = restored.weekday;
      _unwatchedOnly = restored.unwatchedOnly;
      _lockedOnly = restored.lockedOnly;
      _nasneHostFilter = restored.nasneHostFilter;
    });
  }

  void _persistFilters() {
    _filtersDirty = true;
    final snapshot = TorneTitleFilterState(
      query: _query,
      searchTitle: _searchTitle,
      searchDescription: _searchDescription,
      channelKey: _channelKey,
      genre: _genre,
      weekday: _weekday,
      unwatchedOnly: _unwatchedOnly,
      lockedOnly: _lockedOnly,
      nasneHostFilter: _nasneHostFilter,
    );
    unawaited(
      ref
          .read(keyValueStoreProvider)
          .write(TorneTitleFilterState.storageKey, snapshot.encodeJson()),
    );
  }

  Map<String, BuildContext> _contextsForPage(int pageIdx) =>
      _rowContextsByPage.putIfAbsent(pageIdx, () => <String, BuildContext>{});

  void _snapshotMountedRowTops() {
    final activeMap = _rowContextsByPage[_nasnePageIdx] ??
        (_rowContextsByPage.isNotEmpty
            ? _rowContextsByPage.values.first
            : const <String, BuildContext>{});
    final snap = <String, double>{};
    for (final entry in activeMap.entries.toList()) {
      final ctx = entry.value;
      if (!ctx.mounted) continue;
      final obj = ctx.findRenderObject();
      if (obj is RenderBox && obj.attached && obj.hasSize) {
        snap[entry.key] = obj.localToGlobal(Offset.zero).dy;
      }
    }
    _preSortTopByKey = snap;
  }

  @override
  void dispose() {
    if (_tabBackHandlers[AppTabs.titles] == _handleTitlesBack) {
      _tabBackHandlers.remove(AppTabs.titles);
    }
    if (_tabInitialFocusHandlers[AppTabs.titles] == _focusInitialTitlesTarget) {
      _tabInitialFocusHandlers.remove(AppTabs.titles);
    }
    _rowContextsByPage.clear();
    _topChromeFocusNode.dispose();
    _sortTabFocusNode.dispose();
    _searchBarFocusNode.dispose();
    _listFocusNode.dispose();
    _searchController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _clearFilters({bool showResetToast = false}) {
    setState(() {
      _searchController.clear();
      _query = '';
      _searchTitle = true;
      _searchDescription = true;
      _channelKey = null;
      _genre = null;
      _weekday = null;
      _unwatchedOnly = false;
      _lockedOnly = false;
      _nasneHostFilter = null;
      _lastAnimWasFlip = false;
      _listStaggerEpoch++;
    });
    _persistFilters();
    if (showResetToast && mounted) {
      showSnack(context, '検索・絞り込み条件をすべてリセットしました');
    }
  }

  void _cycleSortOrder() {
    _snapshotMountedRowTops();
    final orders = TitleSortOrder.values;
    final nextIdx = (orders.indexOf(_sort) + 1) % orders.length;
    setState(() {
      _sort = orders[nextIdx];
      _lastAnimWasFlip = true;
      _sortFlipEpoch++;
    });
  }

  void _setNasnePage(int idx, int pageCount) {
    final clamped = idx.clamp(0, pageCount - 1);
    setState(() => _nasnePageIdx = clamped);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        clamped,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  String _unitLabel(List<RegisteredNasne> activeRegs, int unitIdx) {
    final reg = activeRegs[unitIdx];
    final name = reg.friendlyName.trim();
    return name.isNotEmpty ? name : 'nasne ${unitIdx + 1}';
  }

  @override
  Widget build(BuildContext context) {
    _tabBackHandlers[AppTabs.titles] = _handleTitlesBack;
    _tabInitialFocusHandlers[AppTabs.titles] = _focusInitialTitlesTarget;
    ref.listen<int>(tabIndexProvider, (prev, next) {
      if (prev != AppTabs.titles && next == AppTabs.titles) {
        // Re-snapshot seen IDs on each return visit to Titles so titles seen
        // on the previous visit transition from Red NEW to Cyan-Purple NEW.
        final persisted = ref.read(seenNewTitlesProvider);
        setState(() {
          _seenBeforeVisit = Set<String>.from(persisted);
          _recordedInVisit.clear();
          _headerDropEpoch++;
        });
      }
    });
    // Watch seenNewTitlesProvider so once async KV load settles we snapshot it.
    ref.watch(seenNewTitlesProvider);
    final p = TornePalette.of(context);
    final uiMode = ref.watch(uiControlModeProvider);
    final thumbShape = ref.watch(titleThumbShapeProvider);
    final historyEntries = ref.watch(titleSearchHistoryProvider);
    final reg = widget.reg;
    final activeRegs = widget.activeRegs;
    final isMultiNasne = activeRegs.length > 1;
    final unitNumberByHost = <String, int>{
      for (var i = 0; i < activeRegs.length; i++) activeRegs[i].host: i + 1,
    };

    final List<RecordedTitle> allTitles;
    final ownerByTitle = Map<RecordedTitle, RegisteredNasne>.identity();
    final List<RecordedTitle> visibleScopeTitles;
    final Map<String, List<RecordedTitle>> titlesByHost = {
      for (final r in activeRegs) r.host: <RecordedTitle>[],
    };
    final Map<String, TitleCounts?> countsByHost = {};
    final bool stillLoading;
    final bool hasAnySnapshot;
    final bool loadFailed;
    final Object? firstError;
    final List<String> failedLabels;

    if (!isMultiNasne) {
      final progress = ref.watch(titlesProvider(reg));
      final counts = ref.watch(titleCountsProvider(reg)).value;
      countsByHost[reg.host] = counts;
      final snapshot = progress.value;
      allTitles = snapshot?.titles ?? const <RecordedTitle>[];
      for (final t in allTitles) {
        ownerByTitle[t] = reg;
        titlesByHost[reg.host]?.add(t);
      }
      visibleScopeTitles = allTitles;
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
      var anySnapshot = false;
      var anyLoading = false;
      Object? err;
      final failed = <String>[];

      for (final r in activeRegs) {
        final c = ref.watch(titleCountsProvider(r)).value;
        countsByHost[r.host] = c;
        final progress = ref.watch(titlesProvider(r));
        final snapshot = progress.value;
        if (snapshot != null) {
          anySnapshot = true;
          for (final t in snapshot.titles) {
            ownerByTitle[t] = r;
            combinedAll.add(t);
            titlesByHost[r.host]?.add(t);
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
    final channelChoices = titleChannelChoices(allTitles);
    final genreChoices = titleGenreChoices(allTitles);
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
      weekday: _weekday,
      unwatchedOnly: _unwatchedOnly,
      lockedOnly: _lockedOnly,
    );
    final hasAnyFilter = filter.isActive || nasneHostFilter != null;
    final filteredView = hasAnyFilter
        ? applyTitleListView(visibleScopeTitles, filter: filter, sort: _sort)
        : null;
    final filteredCount = filteredView?.length;

    final channelAssetsByHost = <String, RecordedChannelAssets>{
      for (final r in activeRegs)
        r.host: watchRecordedChannelAssets(ref, r),
    };
    _captureSeenSnapshotAndRecord(allTitles, ownerByTitle, reg);

    // Build `011 NHK総合1・秋田` display labels for the filter dropdown.
    final channelDisplayLabels = <String, String>{};
    for (final t in allTitles) {
      final key = titleChannelKey(t);
      if (key == null || channelDisplayLabels.containsKey(key)) continue;
      final owner = ownerByTitle[t] ?? reg;
      final meta = resolveRecordedMetaFromAssets(
        t,
        channelAssetsByHost[owner.host],
      );
      if (meta.number != null && !key.startsWith(meta.number!)) {
        channelDisplayLabels[key] = '${meta.number} $key';
      } else {
        channelDisplayLabels[key] = key;
      }
    }

    final pageCount = isMultiNasne ? activeRegs.length + 1 : 1;
    final safePageIdx = _nasnePageIdx.clamp(0, pageCount - 1);
    final useCarousel = isMultiNasne && !hasAnyFilter && !widget.selectionMode;

    // Count strip text (HTML spec: `○件ヒット` / `全○件` / `全○件:nasne名`)
    final String stripText;
    if (stillLoading) {
      stripText = filteredCount != null
          ? '読み込み中… $filteredCount件ヒット'
          : '読み込み中… 全${allTitles.length}件';
    } else if (hasAnyFilter && filteredCount != null) {
      stripText = '$filteredCount件ヒット';
    } else if (useCarousel && safePageIdx > 0) {
      final pageReg = activeRegs[safePageIdx - 1];
      final pc = countsByHost[pageReg.host];
      final pt = titlesByHost[pageReg.host] ?? const [];
      final unitCount = pc?.count ?? pt.length;
      stripText = '全$unitCount件:${_unitLabel(activeRegs, safePageIdx - 1)}';
    } else if (isMultiNasne) {
      var sum = 0;
      var hasCount = false;
      for (final r in activeRegs) {
        final c = countsByHost[r.host];
        if (c != null) {
          sum += c.count;
          hasCount = true;
        }
      }
      stripText = '全${hasCount ? sum : visibleScopeTitles.length}件';
    } else {
      final c = countsByHost[reg.host];
      stripText = '全${c?.count ?? visibleScopeTitles.length}件';
    }

    // Selected targets across current visible scope for floating drawer
    final checkedTargetsAll =
        <({String key, RegisteredNasne reg, RecordedTitle title})>[
          for (final t in visibleScopeTitles)
            if (widget.batchSelectedKeys.contains(
              ownedItemKey(ownerByTitle[t] ?? reg, t.id),
            ))
              (
                key: ownedItemKey(ownerByTitle[t] ?? reg, t.id),
                reg: ownerByTitle[t] ?? reg,
                title: t,
              ),
        ];

    final topInset = MediaQuery.paddingOf(context).top;
    // 44px top bar + 22px count strip + 43px search toolbar = 109px (HTML exact)
    final headerTotalH = topInset + 109.0 + (failedLabels.isNotEmpty ? 22.0 : 0.0);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            unawaited(refreshTitlesTabProviders(ref, activeRegs)),
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): () =>
            unawaited(refreshTitlesTabProviders(ref, activeRegs)),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () =>
            unawaited(refreshTitlesTabProviders(ref, activeRegs)),
      },
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: p.canvasGradient),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final twoPane = constraints.maxWidth >= twoPaneBreakpoint;

            Future<void> openSingleDrawer(
              RecordedTitle t,
              RegisteredNasne owner,
              String itemKey,
            ) async {
              final unitIdx = unitNumberByHost[owner.host] ?? 1;
              await showTorneRightActionDrawer(
                context: context,
                actions: [
                  if (!t.recordingFlag)
                    TorneDrawerAction(
                      label: t.protectFlag ? 'ロック解除' : 'ロックする',
                      icon: t.protectFlag
                          ? Icons.lock_open_rounded
                          : Icons.lock_rounded,
                      onTap: () => unawaited(
                        setRecordedTitleProtection(
                          context: context,
                          ref: ref,
                          reg: owner,
                          title: t,
                          protect: !t.protectFlag,
                        ),
                      ),
                    ),
                  if (!t.recordingFlag)
                    TorneDrawerAction(
                      label: t.newFlag ? '視聴済みにする' : '未視聴に戻す',
                      icon: t.newFlag
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      onTap: () => unawaited(
                        setRecordedTitleNewFlag(
                          context: context,
                          ref: ref,
                          reg: owner,
                          title: t,
                          isNew: !t.newFlag,
                        ),
                      ),
                    ),
                  TorneDrawerAction(
                    label: '番組情報を見る',
                    icon: Icons.info_outline_rounded,
                    onTap: () =>
                        widget.onSelect(t, owner, isMultiNasne, twoPane),
                  ),
                  TorneDrawerAction(
                    label: '再生する',
                    icon: Icons.play_arrow_rounded,
                    onTap: () => unawaited(
                      launchRecordedTitlePlayback(
                        context: context,
                        ref: ref,
                        reg: owner,
                        title: t,
                      ),
                    ),
                  ),
                  if (resumeStartOf(t) != null)
                    TorneDrawerAction(
                      label: 'はじめから再生',
                      icon: Icons.replay_rounded,
                      onTap: () => unawaited(
                        launchRecordedTitlePlayback(
                          context: context,
                          ref: ref,
                          reg: owner,
                          title: t,
                          forceFromStart: true,
                        ),
                      ),
                    ),
                  TorneDrawerAction(
                    label: t.recordingFlag ? '録画を停止して削除' : '削除する',
                    icon: Icons.delete_outline_rounded,
                    onTap: () => unawaited(
                      deleteRecordedTitle(
                        context: context,
                        ref: ref,
                        reg: owner,
                        title: t,
                      ),
                    ),
                  ),
                ],
                headerNote: isMultiNasne ? 'nasne $unitIdx' : null,
              );
            }

            Future<void> openBatchDrawer({
              List<({RegisteredNasne reg, RecordedTitle title})>?
              overrideTargets,
              List<TorneDrawerAction> leadingActions = const [],
              String? fallbackHeaderNote,
            }) async {
              final List<({RegisteredNasne reg, RecordedTitle title})>
              effectiveTargets =
                  overrideTargets ??
                  [
                    for (final x in checkedTargetsAll)
                      (reg: x.reg, title: x.title),
                  ];
              if (effectiveTargets.isEmpty && leadingActions.isEmpty) return;
              final allTargets = [
                for (final x in effectiveTargets) (reg: x.reg, title: x.title),
              ];
              final nonRec = [
                for (final x in effectiveTargets)
                  if (!x.title.recordingFlag) (reg: x.reg, title: x.title),
              ];
              final allLocked =
                  nonRec.isNotEmpty && nonRec.every((x) => x.title.protectFlag);
              final allNew =
                  nonRec.isNotEmpty && nonRec.every((x) => x.title.newFlag);
              final deletable = [
                for (final x in effectiveTargets)
                  if (canBatchDeleteRecordedTitle(x.title))
                    (reg: x.reg, title: x.title),
              ];
              await showTorneRightActionDrawer(
                context: context,
                headerNote: effectiveTargets.isNotEmpty
                    ? '選択中 ${effectiveTargets.length}件'
                    : fallbackHeaderNote,
                actions: [
                  ...leadingActions,
                  if (allTargets.isNotEmpty)
                    TorneDrawerAction(
                      label: '連続再生する',
                      icon: Icons.play_arrow_rounded,
                      onTap: () => unawaited(
                        launchContinuousRecordedPlayback(
                          context: context,
                          ref: ref,
                          targets: allTargets,
                        ),
                      ),
                    ),
                  if (nonRec.isNotEmpty)
                    TorneDrawerAction(
                      label: allLocked ? 'ロック解除' : 'ロックする',
                      icon: allLocked
                          ? Icons.lock_open_rounded
                          : Icons.lock_rounded,
                      onTap: () => unawaited(
                        setRecordedTitlesProtectionBatch(
                          context: context,
                          ref: ref,
                          targets: nonRec,
                          protect: !allLocked,
                        ),
                      ),
                    ),
                  if (nonRec.isNotEmpty)
                    TorneDrawerAction(
                      label: allNew ? '視聴済みにする' : '未視聴に戻す',
                      icon: allNew
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      onTap: () => unawaited(
                        setRecordedTitlesNewFlagBatch(
                          context: context,
                          ref: ref,
                          targets: nonRec,
                          isNew: !allNew,
                        ),
                      ),
                    ),
                  if (effectiveTargets.isNotEmpty)
                    TorneDrawerAction(
                      label: '選択をすべて解除',
                      icon: Icons.check_circle_outline_rounded,
                      onTap: widget.onExitSelectionMode,
                    ),
                  if (deletable.isNotEmpty)
                    TorneDrawerAction(
                      label: '削除する (${deletable.length}件)',
                      icon: Icons.delete_outline_rounded,
                      onTap: () => unawaited(
                        batchDeleteRecordedTitles(
                          context: context,
                          ref: ref,
                          targets: deletable,
                          onCompleted: widget.onExitSelectionMode,
                        ),
                      ),
                    ),
                ],
              );
            }

          Widget buildListArea() {
            if (loadFailed) {
              return Padding(
                padding: EdgeInsets.fromLTRB(12, headerTotalH + 12, 12, 12),
                child: ErrorView(
                  message: userMessageForError(firstError!),
                  onRetry: () {
                    for (final r in activeRegs) {
                      ref.invalidate(titlesProvider(r));
                    }
                  },
                ),
              );
            }
            if (!hasAnySnapshot) {
              return const Center(child: CircularProgressIndicator());
            }
            if (useCarousel) {
              return PageView.builder(
                controller: _pageController,
                itemCount: pageCount,
                onPageChanged: (idx) => setState(() => _nasnePageIdx = idx),
                itemBuilder: (_, idx) {
                  final pageList = idx == 0
                      ? visibleScopeTitles
                      : (titlesByHost[activeRegs[idx - 1].host] ??
                            const <RecordedTitle>[]);
                  return _buildTitleListScroll(
                    pageIdx: idx,
                    reg: reg,
                    isMultiNasne: isMultiNasne,
                    unitNumberByHost: unitNumberByHost,
                    thumbShape: thumbShape,
                    uiMode: uiMode,
                    topPadding: headerTotalH + 4,
                    list: pageList,
                    ownerByTitle: ownerByTitle,
                    channelAssetsByHost: channelAssetsByHost,
                    stillLoading: stillLoading,
                    filter: filter,
                    hasAnyFilter: hasAnyFilter,
                    twoPane: twoPane,
                    onOpenSingleDrawer: openSingleDrawer,
                    onOpenBatchDrawer: openBatchDrawer,
                  );
                },
              );
            }
            return _buildTitleListScroll(
              pageIdx: 0,
              reg: reg,
              isMultiNasne: isMultiNasne,
              unitNumberByHost: unitNumberByHost,
              thumbShape: thumbShape,
              uiMode: uiMode,
              topPadding: headerTotalH + 4,
              list: visibleScopeTitles,
              ownerByTitle: ownerByTitle,
              channelAssetsByHost: channelAssetsByHost,
              stillLoading: stillLoading,
              filter: filter,
              hasAnyFilter: hasAnyFilter,
              twoPane: twoPane,
              onOpenSingleDrawer: openSingleDrawer,
              onOpenBatchDrawer: openBatchDrawer,
            );
          }

          if (_pendingInitialListFocus &&
              uiMode.isTv &&
              hasAnySnapshot &&
              visibleScopeTitles.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !_pendingInitialListFocus) return;
              if (ref.read(tabIndexProvider) != AppTabs.titles) {
                _pendingInitialListFocus = false;
                return;
              }
              if (_focusFirstListItem()) {
                _pendingInitialListFocus = false;
              }
            });
          }

          final Widget mainStack = Stack(
            children: [
              Positioned.fill(
                child: Focus(
                  focusNode: _listFocusNode,
                  canRequestFocus: false,
                  skipTraversal: true,
                  child: buildListArea(),
                ),
              ),
              // HTML spec: search toolbar belongs to body (does NOT drop with
              // `.top-chrome-drop`), while top bar + count strip + sort/filter
              // tabs drop cleanly into place via TorneHeaderDropEntrance.
              Positioned(
                top: topInset + 66.0 + (failedLabels.isNotEmpty ? 22.0 : 0.0),
                left: 0,
                right: 0,
                child: Focus(
                  focusNode: _searchBarFocusNode,
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _handleSearchBarKeyEvent,
                  child: _buildTorneSearchToolbar(
                    p: p,
                    uiMode: uiMode,
                    historyEntries: historyEntries,
                    channelChoices: channelChoices,
                    channelDisplayLabels: channelDisplayLabels,
                    genreChoices: genreChoices,
                    activeRegs: activeRegs,
                    channelKey: channelKey,
                    genre: genre,
                    nasneHostFilter: nasneHostFilter,
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: TorneHeaderDropEntrance(
                  triggerEpoch: _headerDropEpoch,
                  child: Focus(
                    focusNode: _topChromeFocusNode,
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _handleTopChromeKeyEvent,
                    child: _buildTorneTopChrome(
                    p: p,
                    uiMode: uiMode,
                    topInset: topInset,
                    isMultiNasne: isMultiNasne,
                    useCarousel: useCarousel,
                    safePageIdx: safePageIdx,
                    activeRegs: activeRegs,
                    hasAnyFilter: hasAnyFilter,
                    stripText: stripText,
                    failedLabels: failedLabels,
                    historyEntries: historyEntries,
                    channelChoices: channelChoices,
                    channelDisplayLabels: channelDisplayLabels,
                    genreChoices: genreChoices,
                    channelKey: channelKey,
                    genre: genre,
                    nasneHostFilter: nasneHostFilter,
                  ),
                  ),
                ),
              ),
              if (widget.batchSelectedKeys.isNotEmpty)
                Positioned(
                  right: 12,
                  bottom: 12 + MediaQuery.paddingOf(context).bottom,
                  child: _TorneFloatingSelectionPill(
                    count: widget.batchSelectedKeys.length,
                    onPressed: () => unawaited(openBatchDrawer()),
                  ),
                ),
            ],
          );

          final Widget leftPane = mainStack;

          if (!twoPane) return leftPane;
          RecordedTitle? selected;
          RegisteredNasne? selectedOwner;
          final allLoadedForDetail = applyTitleListView(
            visibleScopeTitles,
            filter: filter,
            sort: _sort,
          );
          for (final t in allLoadedForDetail) {
            final owner = ownerByTitle[t] ?? reg;
            if (ownedItemKey(owner, t.id) == widget.selectedKey) {
              selected = t;
              selectedOwner = owner;
              break;
            }
          }
          return Row(
            children: [
              Expanded(flex: 5, child: leftPane),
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
      ),
      ),
    );
  }

  Widget _buildTorneTopChrome({
    required TornePalette p,
    required UiControlMode uiMode,
    required double topInset,
    required bool isMultiNasne,
    required bool useCarousel,
    required int safePageIdx,
    required List<RegisteredNasne> activeRegs,
    required bool hasAnyFilter,
    required String stripText,
    required List<String> failedLabels,
    required List<TitleSearchHistoryEntry> historyEntries,
    required List<String> channelChoices,
    required Map<String, String> channelDisplayLabels,
    required List<String> genreChoices,
    required String? channelKey,
    required String? genre,
    required String? nasneHostFilter,
  }) {
    final pageCount = isMultiNasne ? activeRegs.length + 1 : 1;
    final pageLabels = <String>[
      'すべてのビデオ',
      for (var i = 0; i < activeRegs.length; i++) _unitLabel(activeRegs, i),
    ];
    final currentHeading = hasAnyFilter
        ? '絞り込み結果'
        : (useCarousel ? pageLabels[safePageIdx] : 'すべてのビデオ');
    final prevHeading =
        useCarousel && safePageIdx > 0 ? pageLabels[safePageIdx - 1] : null;
    final nextHeading = useCarousel && safePageIdx < pageCount - 1
        ? pageLabels[safePageIdx + 1]
        : null;
    final groupTitles = ref.watch(groupTitlesProvider);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Translucent top chrome bar (44px matching HTML CSS so 56px tabs hit count-strip midpoint)
            Container(
              height: topInset + 44,
              padding: EdgeInsets.only(top: topInset, left: 72, right: 8),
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
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: IgnorePointer(
                      ignoring: hasAnyFilter,
                      child: AnimatedSlide(
                        offset: hasAnyFilter
                            ? const Offset(0, -0.18)
                            : Offset.zero,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: hasAnyFilter ? 0.0 : 1.0,
                          duration: const Duration(milliseconds: 160),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedBuilder(
                                animation: _pageController,
                                builder: (_, child) {
                                  double dx = 0.0;
                                  if (isMultiNasne &&
                                      useCarousel &&
                                      _pageController.hasClients &&
                                      _pageController
                                          .position
                                          .haveDimensions) {
                                    final curPage =
                                        _pageController.page ??
                                        safePageIdx.toDouble();
                                    final delta = curPage - safePageIdx;
                                    dx = (-delta * 96.0 * 0.28).clamp(
                                      -36.0,
                                      36.0,
                                    );
                                  }
                                  return Transform.translate(
                                    offset: Offset(dx, 0),
                                    child: child,
                                  );
                                },
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (isMultiNasne && useCarousel) ...[
                                      SizedBox(
                                        width: 64,
                                        child: prevHeading != null
                                            ? _TornePeekHeadingButton(
                                                label: prevHeading,
                                                textAlign: TextAlign.right,
                                                onPressed: () => _setNasnePage(
                                                  safePageIdx - 1,
                                                  pageCount,
                                                ),
                                              )
                                            : null,
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Flexible(
                                      child: Text(
                                        currentHeading,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: appGothicTextStyle(
                                          TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (isMultiNasne && useCarousel) ...[
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 64,
                                        child: nextHeading != null
                                            ? _TornePeekHeadingButton(
                                                label: nextHeading,
                                                textAlign: TextAlign.left,
                                                onPressed: () => _setNasnePage(
                                                  safePageIdx + 1,
                                                  pageCount,
                                                ),
                                              )
                                            : null,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (isMultiNasne && useCarousel) ...[
                                const SizedBox(height: 3),
                                TorneDebossedPageDots(
                                  count: pageCount,
                                  currentIndex: safePageIdx,
                                  onSelect: (i) => _setNasnePage(i, pageCount),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  // HTML spec: top-right is empty on touch (pull-to-refresh &
                  // filter modal replace refresh/folder icons). On TV remote,
                  // show the pink-lit toggleable `複数選択` button.
                  if (uiMode.isTv)
                    _TorneRemoteMultiSelectButton(
                      key: const ValueKey('titles_multi_select_button'),
                      active: widget.selectionMode,
                      onPressed: () {
                        if (widget.selectionMode) {
                          widget.onExitSelectionMode();
                        } else {
                          widget.onEnterSelectionMode();
                        }
                      },
                    )
                  else
                    const SizedBox(width: 64),
                ],
              ),
            ),

            // Translucent dark count strip with deep top inner shadow
            Container(
              height: 22,
              decoration: BoxDecoration(
                gradient: p.countStripGradient,
                boxShadow: [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.30),
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Top deep inset shadow matching `inset 0 4px 7px rgba(0,0,0,0.78)`
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 8,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0xC7000000),
                              Color(0x40000000),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        stripText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: appCountTextStyle(
                          TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: p.textCountStrip,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Partial failure banner if any unit failed
            if (failedLabels.isNotEmpty)
              Container(
                color: Theme.of(
                  context,
                ).colorScheme.errorContainer.withValues(alpha: 0.9),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                child: Text(
                  '一部の nasne に接続できませんでした（${failedLabels.join('、')}）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appGothicTextStyle(
                    TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
          ],
        ),

        // Left-top glossy black Sort Tab (60×56)
        Positioned(
          top: topInset,
          left: 8,
          child: TorneDarkTab(
            focusNode: _sortTabFocusNode,
            width: 60,
            height: 56,
            padding: const EdgeInsets.fromLTRB(3, 12, 3, 5),
            tooltip: 'ソート順を切り替え',
            onPressed: _cycleSortOrder,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _sort.torneLabel,
                    maxLines: 1,
                    softWrap: false,
                    style: appGothicTextStyle(
                      const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'ソート順',
                    maxLines: 1,
                    softWrap: false,
                    style: appGothicTextStyle(
                      TextStyle(
                        fontSize: 9,
                        color: p.sortTabText.withValues(alpha: 0.9),
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Sliding Gold Active-Filter Tab (54×56) -> opens 検索条件設定 modal
        Positioned(
          top: topInset,
          left: 72,
          child: TorneGoldFilterTab(
            visible: hasAnyFilter,
            onPressed: () {
              _openTitleFilterModal(
                context: context,
                channelChoices: channelChoices,
                channelDisplayLabels: channelDisplayLabels,
                genreChoices: genreChoices,
                activeRegs: activeRegs,
                channelKey: channelKey,
                genre: genre,
                nasneHostFilter: nasneHostFilter,
                groupTitles: groupTitles,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTorneSearchToolbar({
    required TornePalette p,
    required UiControlMode uiMode,
    required List<TitleSearchHistoryEntry> historyEntries,
    required List<String> channelChoices,
    required Map<String, String> channelDisplayLabels,
    required List<String> genreChoices,
    required List<RegisteredNasne> activeRegs,
    required String? channelKey,
    required String? genre,
    required String? nasneHostFilter,
  }) {
    final groupTitles = ref.watch(groupTitlesProvider);
    return Container(
      height: 43,
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
      decoration: BoxDecoration(
        gradient: p.searchStripGradient,
        border: Border(
          bottom: BorderSide(color: Colors.black.withValues(alpha: 0.14)),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 16, color: p.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: TorneSearchInputBar(
              controller: _searchController,
              committedQuery: _query,
              isTv: uiMode.isTv,
              hintText: 'キーワード',
              dialogTitle: 'タイトル・番組詳細で検索',
              commitOnEnterOnly: true,
              onCommit: (trimmed) {
                setState(() {
                  _query = trimmed;
                  _lastAnimWasFlip = false;
                  _listStaggerEpoch++;
                });
                _persistFilters();
                if (trimmed.isNotEmpty) {
                  unawaited(
                    ref
                        .read(titleSearchHistoryProvider.notifier)
                        .addSearch(trimmed),
                  );
                }
              },
              onClear: () {
                final hadCommitted = _query.isNotEmpty;
                setState(() {
                  _query = '';
                  if (hadCommitted) {
                    _lastAnimWasFlip = false;
                    _listStaggerEpoch++;
                  }
                });
                _persistFilters();
              },
              onOpenHistory: (anchorCtx) async {
                final entries = [
                  for (final h in historyEntries)
                    (keyword: h.keyword, locked: h.locked),
                ];
                final selected = await showTorneHistoryDropdown(
                  context: context,
                  anchorContext: anchorCtx,
                  entries: entries,
                  currentQuery: _query,
                  onToggleLock: (kw) => ref
                      .read(titleSearchHistoryProvider.notifier)
                      .toggleLock(kw),
                  onClearUnlocked: () => ref
                      .read(titleSearchHistoryProvider.notifier)
                      .clearUnlocked(),
                );
                if (selected == null || !mounted) return;
                _searchController.text = selected;
                setState(() {
                  _query = selected;
                  _lastAnimWasFlip = false;
                  _listStaggerEpoch++;
                });
                _persistFilters();
              },
            ),
          ),
          const SizedBox(width: 6),
          Torne3DButton(
            width: 30,
            height: 30,
            borderRadius: 6,
            innerRadius: 4,
            padding: EdgeInsets.zero,
            tooltip: '検索条件設定',
            onPressed: () {
              _openTitleFilterModal(
                context: context,
                channelChoices: channelChoices,
                channelDisplayLabels: channelDisplayLabels,
                genreChoices: genreChoices,
                activeRegs: activeRegs,
                channelKey: channelKey,
                genre: genre,
                nasneHostFilter: nasneHostFilter,
                groupTitles: groupTitles,
              );
            },
            child: const Text(
              '•••',
              style: TextStyle(fontSize: 11.5, letterSpacing: 0.5),
            ),
          ),
        ],
      ),
    );
  }

  void _openTitleFilterModal({
    required BuildContext context,
    required List<String> channelChoices,
    required Map<String, String> channelDisplayLabels,
    required List<String> genreChoices,
    required List<RegisteredNasne> activeRegs,
    required String? channelKey,
    required String? genre,
    required String? nasneHostFilter,
    required bool groupTitles,
  }) {
    unawaited(
      showTorneTitleFilterDialog(
        context: context,
        channelChoices: channelChoices,
        channelDisplayLabels: channelDisplayLabels,
        genreChoices: genreChoices,
        activeRegs: activeRegs,
        initialChannelKey: channelKey,
        initialGenre: genre,
        initialWeekday: _weekday,
        initialNasneHost: nasneHostFilter,
        initialUnwatchedOnly: _unwatchedOnly,
        initialLockedOnly: _lockedOnly,
        initialSearchTitle: _searchTitle,
        initialSearchDescription: _searchDescription,
        initialGroupTitles: groupTitles,
        onUpdate: ({
          String? channelKey,
          String? genre,
          int? weekday,
          String? nasneHost,
          bool? unwatchedOnly,
          bool? lockedOnly,
          bool? searchTitle,
          bool? searchDescription,
          bool? groupTitles,
          bool resetAll = false,
        }) {
          if (resetAll) {
            _clearFilters(showResetToast: true);
            return;
          }
          if (groupTitles != null &&
              groupTitles != ref.read(groupTitlesProvider)) {
            ref.read(groupTitlesProvider.notifier).set(groupTitles);
          }
          setState(() {
            _channelKey = channelKey;
            _genre = genre;
            _weekday = weekday;
            _nasneHostFilter = nasneHost;
            if (unwatchedOnly != null) {
              _unwatchedOnly = unwatchedOnly;
            }
            if (lockedOnly != null) {
              _lockedOnly = lockedOnly;
            }
            if (searchTitle != null) {
              _searchTitle = searchTitle;
            }
            if (searchDescription != null) {
              _searchDescription = searchDescription;
            }
            _lastAnimWasFlip = false;
            _listStaggerEpoch++;
          });
          _persistFilters();
        },
      ),
    );
  }

  /// Scrollable card list for one pane (handles progressive loading per plan 100).
  Widget _buildTitleListScroll({
    required int pageIdx,
    required RegisteredNasne reg,
    required bool isMultiNasne,
    required Map<String, int> unitNumberByHost,
    required TitleThumbShape thumbShape,
    required UiControlMode uiMode,
    required double topPadding,
    required List<RecordedTitle> list,
    required Map<RecordedTitle, RegisteredNasne> ownerByTitle,
    required Map<String, RecordedChannelAssets> channelAssetsByHost,
    required bool stillLoading,
    required TitleListFilter filter,
    required bool hasAnyFilter,
    required bool twoPane,
    required Future<void> Function(
      RecordedTitle title,
      RegisteredNasne owner,
      String itemKey,
    )
    onOpenSingleDrawer,
    required Future<void> Function({
      List<({RegisteredNasne reg, RecordedTitle title})>? overrideTargets,
      List<TorneDrawerAction> leadingActions,
      String? fallbackHeaderNote,
    })
    onOpenBatchDrawer,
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
              const Text('ビデオがありません'),
              const SizedBox(height: 8),
              Torne3DButton(
                width: 140,
                height: 34,
                onPressed: () => _clearFilters(showResetToast: true),
                child: const Text('設定をリセット'),
              ),
            ],
          ),
        );
      }
      return const Center(child: Text('ビデオがありません'));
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
            const Text('ビデオがありません'),
            const SizedBox(height: 8),
            Torne3DButton(
              width: 140,
              height: 34,
              onPressed: () => _clearFilters(showResetToast: true),
              child: const Text('設定をリセット'),
            ),
          ],
        ),
      );
    }

    final groupTitles = ref.watch(groupTitlesProvider);
    final List<Object> rows;
    // HTML spec: flatten folders into individual episodes whenever any filter/search is active.
    if (groupTitles && !hasAnyFilter) {
      final groups = groupRecordedTitles(view, sort: _sort);
      rows = [
        for (final group in groups)
          group.isFolder ? group : group.titles.first,
      ];
    } else {
      rows = [for (final t in view) t];
    }

    final pageRowContexts = _contextsForPage(pageIdx);
    final showCheckCircle = !uiMode.isTv || widget.selectionMode;

    Widget buildSingleCardWidget(
      RecordedTitle t, {
      bool indented = false,
      double decorationOpacity = 1.0,
    }) {
      final owner = ownerByTitle[t] ?? reg;
      final itemKey = ownedItemKey(owner, t.id);
      final channelMeta = resolveRecordedMetaFromAssets(
        t,
        channelAssetsByHost[owner.host],
      );
      final deletable = canBatchDeleteRecordedTitle(t);
      final isChecked = widget.batchSelectedKeys.contains(itemKey);
      final unitIdx = unitNumberByHost[owner.host] ?? 1;
      final detailSnippet =
          filter.searchDescription && filter.query.trim().isNotEmpty
          ? extractTitleDetailSearchSnippet(t, filter.query)
          : null;

      void handleTap() {
        if (widget.selectionMode) {
          widget.onToggleBatchSelection(itemKey);
          return;
        }
        widget.onSelect(t, owner, isMultiNasne, twoPane);
      }

      void handleToggleCheck() {
        widget.onToggleBatchSelection(itemKey);
      }

      void handleLongPress() {
        if (widget.selectionMode) {
          if (widget.batchSelectedKeys.isEmpty) {
            widget.onToggleBatchSelection(itemKey);
            unawaited(
              onOpenBatchDrawer(
                overrideTargets: [(reg: owner, title: t)],
              ),
            );
          } else {
            unawaited(onOpenBatchDrawer());
          }
          return;
        }
        unawaited(onOpenSingleDrawer(t, owner, itemKey));
      }

      final seenBefore = _seenBeforeVisit;
      final newBadgeKind = resolveTitleNewBadgeKind(
        t,
        previouslySeen: seenBefore?.contains(itemKey),
      );

      return TorneSingleTitleCard(
        key: ValueKey('title:$itemKey'),
        reg: owner,
        title: t,
        unitNumber: unitIdx,
        showNasneBadge: isMultiNasne,
        thumbShape: thumbShape,
        channelLogo: channelMeta.logo,
        channelNumber: channelMeta.number,
        selected: !widget.selectionMode && itemKey == widget.selectedKey,
        checked: isChecked,
        showCheckCircle: showCheckCircle,
        deletableInSelection: deletable,
        selectionMode: widget.selectionMode,
        searchQuery: filter.query,
        searchTitle: filter.searchTitle,
        detailSnippet: detailSnippet,
        indentedChild: indented,
        newBadgeKindOverride: newBadgeKind,
        decorationOpacity: decorationOpacity,
        onTap: handleTap,
        onLongPress: handleLongPress,
        onToggleCheck: handleToggleCheck,
      );
    }

    return RefreshIndicator(
      edgeOffset: topPadding,
      onRefresh: () => refreshTitlesTabProviders(ref, widget.activeRegs),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          4,
          topPadding,
          4,
          72 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final row = rows[i];
          if (row is TitleGroup) {
            final rowKey = 'group:${row.key}';
            final expanded = _expandedGroups.contains(row.key);
            final childKeys = <String>[
              for (final child in row.titles)
                ownedItemKey(ownerByTitle[child] ?? reg, child.id),
            ];
            final folderChecked =
                childKeys.isNotEmpty &&
                childKeys.every(widget.batchSelectedKeys.contains);
            return _TorneAnimatedListRow(
              key: ValueKey('anim:$rowKey'),
              rowKey: rowKey,
              index: i,
              flipEpoch: _sortFlipEpoch,
              staggerEpoch: _listStaggerEpoch,
              lastAnimWasFlip: _lastAnimWasFlip,
              preSortTopByKey: _preSortTopByKey,
              rowContexts: pageRowContexts,
              child: TorneFolderTitleCard(
                key: ValueKey(rowKey),
                group: row,
                expanded: expanded,
                checked: folderChecked,
                showCheckCircle: showCheckCircle,
                thumbShape: thumbShape,
                selectionMode: widget.selectionMode,
                newBadgeKindOverride: resolveFolderNewBadgeKind(
                  row.titles,
                  isPreviouslySeen: _seenBeforeVisit == null
                      ? null
                      : (child) {
                          final owner = ownerByTitle[child] ?? reg;
                          return _seenBeforeVisit!.contains(
                            ownedItemKey(owner, child.id),
                          );
                        },
                ),
                onTap: () {
                  setState(() {
                    if (!_expandedGroups.add(row.key)) {
                      _expandedGroups.remove(row.key);
                    }
                  });
                },
                onToggleCheck: () {
                  final next = Set<String>.from(widget.batchSelectedKeys);
                  if (folderChecked) {
                    next.removeAll(childKeys);
                  } else {
                    next.addAll(childKeys);
                  }
                  widget.onSetBatchSelection(next);
                },
                onLongPress: () {
                  final allFolderTargets = [
                    for (final child in row.titles)
                      (reg: ownerByTitle[child] ?? reg, title: child),
                  ];
                  if (widget.selectionMode) {
                    final selectedInFolder = childKeys
                        .where(widget.batchSelectedKeys.contains)
                        .length;
                    final folderActions = <TorneDrawerAction>[
                      if (!folderChecked && childKeys.isNotEmpty)
                        TorneDrawerAction(
                          label: 'このフォルダ内をすべて選択 (全${childKeys.length}件)',
                          icon: Icons.library_add_check_rounded,
                          onTap: () {
                            final next = Set<String>.from(
                              widget.batchSelectedKeys,
                            )..addAll(childKeys);
                            widget.onSetBatchSelection(next);
                          },
                        ),
                      if (selectedInFolder > 0)
                        TorneDrawerAction(
                          label: 'このフォルダ内の選択を解除',
                          icon: Icons.deselect_rounded,
                          onTap: () {
                            final next = Set<String>.from(
                              widget.batchSelectedKeys,
                            )..removeAll(childKeys);
                            widget.onSetBatchSelection(next);
                          },
                        ),
                      TorneDrawerAction(
                        label: expanded ? 'フォルダを閉じる' : 'フォルダを開く',
                        icon: expanded
                            ? Icons.folder_open_rounded
                            : Icons.folder_rounded,
                        onTap: () {
                          setState(() {
                            if (!_expandedGroups.add(row.key)) {
                              _expandedGroups.remove(row.key);
                            }
                          });
                        },
                      ),
                    ];
                    unawaited(
                      onOpenBatchDrawer(
                        leadingActions: folderActions,
                        fallbackHeaderNote: 'フォルダ (全${row.titles.length}本)',
                      ),
                    );
                    return;
                  }
                  final targets = [
                    for (final child in row.titles)
                      if (!child.recordingFlag)
                        (reg: ownerByTitle[child] ?? reg, title: child),
                  ];
                  final allLocked =
                      targets.isNotEmpty &&
                      targets.every((x) => x.title.protectFlag);
                  final allNew =
                      targets.isNotEmpty &&
                      targets.every((x) => x.title.newFlag);
                  unawaited(
                    showTorneRightActionDrawer(
                      context: context,
                      actions: [
                        if (targets.isNotEmpty)
                          TorneDrawerAction(
                            label: allLocked ? 'ロック解除' : 'ロックする',
                            icon: allLocked
                                ? Icons.lock_open_rounded
                                : Icons.lock_rounded,
                            onTap: () => unawaited(
                              setRecordedTitlesProtectionBatch(
                                context: context,
                                ref: ref,
                                targets: targets,
                                protect: !allLocked,
                              ),
                            ),
                          ),
                        if (targets.isNotEmpty)
                          TorneDrawerAction(
                            label: allNew ? '視聴済みにする' : '未視聴に戻す',
                            icon: allNew
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_rounded,
                            onTap: () => unawaited(
                              setRecordedTitlesNewFlagBatch(
                                context: context,
                                ref: ref,
                                targets: targets,
                                isNew: !allNew,
                              ),
                            ),
                          ),
                        TorneDrawerAction(
                          label: '連続再生する',
                          icon: Icons.play_arrow_rounded,
                          onTap: () => unawaited(
                            launchContinuousRecordedPlayback(
                              context: context,
                              ref: ref,
                              targets: allFolderTargets,
                            ),
                          ),
                        ),
                        TorneDrawerAction(
                          label: expanded ? 'フォルダを閉じる' : 'フォルダを開く',
                          icon: expanded
                              ? Icons.folder_open_rounded
                              : Icons.folder_rounded,
                          onTap: () {
                            setState(() {
                              if (!_expandedGroups.add(row.key)) {
                                _expandedGroups.remove(row.key);
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  );
                },
                childrenBuilder: (decOpacity) => [
                  for (var ci = 0; ci < row.titles.length; ci++)
                    _TorneAnimatedListRow(
                      key: ValueKey(
                        'anim:child:${ownedItemKey(ownerByTitle[row.titles[ci]] ?? reg, row.titles[ci].id)}',
                      ),
                      rowKey:
                          'title:${ownedItemKey(ownerByTitle[row.titles[ci]] ?? reg, row.titles[ci].id)}',
                      index: ci,
                      flipEpoch: _sortFlipEpoch,
                      staggerEpoch: 0,
                      lastAnimWasFlip: _lastAnimWasFlip,
                      preSortTopByKey: _preSortTopByKey,
                      rowContexts: pageRowContexts,
                      child: buildSingleCardWidget(
                        row.titles[ci],
                        indented: true,
                        decorationOpacity: decOpacity,
                      ),
                    ),
                ],
              ),
            );
          }
          final title = row as RecordedTitle;
          final singleRowKey =
              'title:${ownedItemKey(ownerByTitle[title] ?? reg, title.id)}';
          return _TorneAnimatedListRow(
            key: ValueKey('anim:$singleRowKey'),
            rowKey: singleRowKey,
            index: i,
            flipEpoch: _sortFlipEpoch,
            staggerEpoch: _listStaggerEpoch,
            lastAnimWasFlip: _lastAnimWasFlip,
            preSortTopByKey: _preSortTopByKey,
            rowContexts: pageRowContexts,
            child: buildSingleCardWidget(title),
          );
        },
      ),
    );
  }
}

/// Coordinates Sort FLIP flying-cards interpolation and Filter stagger entrance
/// without raw Timers so animations dispose cleanly in runtime and widget tests.
class _TorneAnimatedListRow extends StatefulWidget {
  const _TorneAnimatedListRow({
    super.key,
    required this.rowKey,
    required this.index,
    required this.flipEpoch,
    required this.staggerEpoch,
    required this.lastAnimWasFlip,
    required this.preSortTopByKey,
    required this.rowContexts,
    required this.child,
  });

  final String rowKey;
  final int index;
  final int flipEpoch;
  final int staggerEpoch;
  final bool lastAnimWasFlip;
  final Map<String, double> preSortTopByKey;
  final Map<String, BuildContext> rowContexts;
  final Widget child;

  @override
  State<_TorneAnimatedListRow> createState() => _TorneAnimatedListRowState();
}

class _TorneAnimatedListRowState extends State<_TorneAnimatedListRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1.0,
  );
  double _flipDy = 0.0;
  bool _modeFlip = false;
  int _staggerDelayMs = 0;

  @override
  void initState() {
    super.initState();
    widget.rowContexts[widget.rowKey] = context;
    if (widget.lastAnimWasFlip && widget.flipEpoch > 0) {
      _scheduleFlip(isFreshMount: true);
    } else if (!widget.lastAnimWasFlip && widget.staggerEpoch > 0) {
      _startStagger();
    }
  }

  void _scheduleFlip({required bool isFreshMount}) {
    final preTop = widget.preSortTopByKey[widget.rowKey];
    if (isFreshMount && preTop == null) {
      _modeFlip = true;
      _flipDy = 110.0;
      _controller.duration = const Duration(milliseconds: 340);
      unawaited(_controller.forward(from: 0.0));
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final obj = context.findRenderObject();
      if (obj is! RenderBox || !obj.attached || !obj.hasSize) return;
      final afterTop = obj.localToGlobal(Offset.zero).dy;
      final dy = ((preTop ?? (afterTop + 110.0)) - afterTop).clamp(
        -900.0,
        900.0,
      );
      if (dy.abs() <= 1.0) return;
      setState(() {
        _modeFlip = true;
        _flipDy = dy;
      });
      _controller.duration = const Duration(milliseconds: 340);
      unawaited(_controller.forward(from: 0.0));
    });
  }

  @override
  void didUpdateWidget(covariant _TorneAnimatedListRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rowKey != widget.rowKey ||
        !identical(oldWidget.rowContexts, widget.rowContexts)) {
      if (oldWidget.rowContexts[oldWidget.rowKey] == context) {
        oldWidget.rowContexts.remove(oldWidget.rowKey);
      }
      widget.rowContexts[widget.rowKey] = context;
    }
    if (widget.flipEpoch != oldWidget.flipEpoch) {
      _scheduleFlip(isFreshMount: false);
    } else if (widget.staggerEpoch != oldWidget.staggerEpoch &&
        widget.staggerEpoch > 0) {
      _startStagger();
    }
  }

  void _startStagger() {
    _modeFlip = false;
    _flipDy = 0.0;
    _staggerDelayMs = math.min(widget.index, 8) * 18;
    _controller.duration = Duration(milliseconds: 220 + _staggerDelayMs);
    unawaited(_controller.forward(from: 0.0));
  }

  @override
  void dispose() {
    if (widget.rowContexts[widget.rowKey] == context) {
      widget.rowContexts.remove(widget.rowKey);
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, child) {
        if (_controller.value >= 0.999) return child!;
        if (_modeFlip) {
          final t = const Cubic(
            0.22,
            1.0,
            0.36,
            1.0,
          ).transform(_controller.value);
          return Transform.translate(
            offset: Offset(0, _flipDy * (1.0 - t)),
            child: child,
          );
        }
        final totalMs = 220.0 + _staggerDelayMs;
        final startRatio = (_staggerDelayMs / totalMs).clamp(0.0, 0.8);
        final rawT = ((_controller.value - startRatio) / (1.0 - startRatio))
            .clamp(0.0, 1.0);
        final t = const Cubic(0.22, 1.0, 0.36, 1.0).transform(rawT);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 10.0 * (1.0 - t)),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Compact 16:9 thumbnail (or fallback visual) for the 1/4-width left
/// column in the Fire TV detail header.
class _TitleCompactThumbnail extends ConsumerWidget {
  const _TitleCompactThumbnail({required this.reg, required this.title});

  final RegisteredNasne reg;
  final RecordedTitle title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    if (title.recordingFlag) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.fiber_manual_record,
            size: 36,
            color: theme.colorScheme.error,
          ),
        ),
      );
    }
    final bytes = ref
        .watch(titleThumbnailProvider((reg: reg, titleId: title.id)))
        .value;
    final placeholder = AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.movie_outlined,
          size: 36,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    if (bytes == null) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: NasneThumbnailImage(
          bytes: bytes,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder,
        ),
      ),
    );
  }
}

/// The protection row of the title detail (plan 98): the
/// state in the same label/value shape as the other rows,
/// plus the switch that flips it on the unit. [onChanged] is
/// null while an update is in flight, which disables the
/// switch.
class _ProtectionRow extends StatefulWidget {
  const _ProtectionRow({required this.protect, required this.onChanged});

  final bool protect;
  final ValueChanged<bool>? onChanged;

  @override
  State<_ProtectionRow> createState() => _ProtectionRowState();
}

class _ProtectionRowState extends State<_ProtectionRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final focusBorderColor = isDark ? Colors.amberAccent : Colors.amber;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onFocusChange: (focused) {
          if (_focused != focused) setState(() => _focused = focused);
        },
        onTap: widget.onChanged == null
            ? null
            : () => widget.onChanged!(!widget.protect),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focused ? focusBorderColor : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 98,
                child: Text(
                  '保護',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(child: Text(widget.protect ? '保護あり' : 'なし')),
              ExcludeFocus(
                child: Switch(
                  value: widget.protect,
                  onChanged: widget.onChanged,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Detail page for narrow layouts.
class TitleDetailPage extends ConsumerWidget {
  const TitleDetailPage({
    super.key,
    required this.reg,
    required this.titleId,
    this.showNasneName = false,
  });

  final RegisteredNasne reg;
  final String titleId;
  final bool showNasneName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(titlesProvider(reg));
    final regs =
        ref.watch(registrationsProvider).value ?? const <RegisteredNasne>[];
    final effectiveShowNasneName = showNasneName || regs.length > 1;
    return Scaffold(
      appBar: AppBar(title: const Text('タイトルの詳細')),
      body: asyncSection(progress.whenData((stage) => stage.titles), (list) {
        for (final t in list) {
          if (t.id == titleId) {
            return TitleDetailView(
              reg: reg,
              title: t,
              showNasneName: effectiveShowNasneName,
              autofocusPlay: true,
              onDeleted: () => Navigator.of(context).pop(),
            );
          }
        }
        return const Center(child: Text('タイトルが見つかりません'));
      }, onRetry: () => ref.invalidate(titlesProvider(reg))),
    );
  }
}

/// The title detail optimized for Fire TV D-pad navigation:
/// 1/4-width thumbnail + 3/4-width title & key metadata on top,
/// action buttons immediately underneath, and a scrollable full
/// programme detail section below (supporting D-pad scrolling).
/// Defaults to the saved playback quality setting and allows per-visit
/// override.
class TitleDetailView extends ConsumerStatefulWidget {
  const TitleDetailView({
    super.key,
    required this.reg,
    required this.title,
    this.showNasneName = false,
    this.onDeleted,
    this.playFocusNode,
    this.autofocusPlay = false,
  });

  final RegisteredNasne reg;
  final RecordedTitle title;
  final bool showNasneName;

  /// Runs after this title was deleted from the detail view
  /// (plan 86.3): the pushed detail page goes back to the list.
  /// Null in the two-pane layout, where the refreshed list
  /// simply stops resolving the selection.
  final VoidCallback? onDeleted;
  final FocusNode? playFocusNode;
  final bool autofocusPlay;

  @override
  ConsumerState<TitleDetailView> createState() => _TitleDetailViewState();
}

class _TitleDetailViewState extends ConsumerState<TitleDetailView> {
  /// Optional per-visit quality override (`DR` / `3倍` / `モバイル`).
  /// Null until changed on this detail screen; falls back to the saved
  /// settings default without overwriting it.
  PlaybackQuality? _qualityChoice;

  /// A playback start is in flight (plan 35). Starting takes a
  /// second or more (credentials -> HEAD -> AKE -> proxy); the
  /// build-13 field log showed a second tap in that window
  /// starting a whole second session, whose player screen then
  /// shared — and dropped — the first one's wakelock. While a
  /// start is in flight the button is disabled and _play is
  /// re-entrancy-guarded.
  bool _starting = false;

  /// A protection update is in flight (plan 98). The switch is
  /// disabled meanwhile: a second flip would be built from the
  /// same listed document as the first, and the two updates
  /// have no order between them worth having.
  final _scrollController = ScrollController();
  bool _protectBusy = false;
  bool _stopBusy = false;

  RegisteredNasne get reg => widget.reg;
  RecordedTitle get title => widget.title;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TitleDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title.id != widget.title.id ||
        oldWidget.reg.host != widget.reg.host) {
      _qualityChoice = null;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
  }

  void _scrollDetailBy(double delta) {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final target = (pos.pixels + delta).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    _scrollController.animateTo(
      target.toDouble(),
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
    );
  }

  Future<void> _stopRecording() async {
    if (_stopBusy) return;
    setState(() => _stopBusy = true);
    try {
      await stopRecordingTitleFlow(
        context: context,
        container: ProviderScope.containerOf(context, listen: false),
        reg: reg,
        title: title,
        askKeepOrDelete: true,
        onDeleted: widget.onDeleted,
      );
    } finally {
      if (mounted) setState(() => _stopBusy = false);
    }
  }

  Future<void> _toggleProtection(bool protect) async {
    if (_protectBusy) return;
    setState(() => _protectBusy = true);
    try {
      await setRecordedTitleProtection(
        context: context,
        ref: ref,
        reg: reg,
        title: title,
        protect: protect,
      );
    } finally {
      if (mounted) setState(() => _protectBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = title;
    final protectValue = t.protectFlag;
    final channelAssets = watchRecordedChannelAssets(ref, reg);
    final allChannels = <Channel>[
      ...channelAssets.terrestrialChannels,
      ...channelAssets.bsChannels,
      ...channelAssets.csChannels,
    ];
    final detailMeta = resolveRecordedMetaFromAssets(t, channelAssets);
    final credentialSummary = ref.watch(credentialSummaryProvider);
    final credentialsMissing =
        credentialSummary.hasValue && credentialSummary.value == null;
    final availableQualities = t.res.availableQualities;
    final PlaybackQuality preferredQuality =
        _qualityChoice ?? ref.watch(playbackQualityChoiceProvider);
    final effectiveQuality =
        t.res.effectiveQuality(preferredQuality) ?? PlaybackQuality.dr;
    final channelText =
        t.channelName ?? channelDisplayName(allChannels, t.channel);
    final metaParts = <String>[
      if (widget.showNasneName) nasneDisplayLabel(reg),
      if (t.scheduledStart != null)
        formatDateTimeWithWeekdayJst(t.scheduledStart!),
      if (t.scheduledDurationSeconds != null)
        formatDurationSeconds(t.scheduledDurationSeconds!),
      channelText,
      if (t.recordingFlag) '録画中',
    ];
    final fullDetailBody = formatProgramDetailBody(
      description: t.description,
      longDescription: t.longDescription,
    );
    return ListView(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 1,
              child: _TitleCompactThumbnail(reg: reg, title: t),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (detailMeta.logo != null ||
                      detailMeta.number != null ||
                      channelText.isNotEmpty) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (detailMeta.logo != null) ...[
                          ChannelLogoPlate(
                            bytes: detailMeta.logo!,
                            width: 36,
                            height: 20,
                            darkSurface:
                                Theme.of(context).brightness == Brightness.dark,
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (detailMeta.number != null) ...[
                          Text(
                            detailMeta.number!,
                            style: appChannelNumberTextStyle(
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                fontSize: 13.5,
                                height: 1.15,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (channelText.isNotEmpty)
                          Expanded(
                            child: Text(
                              channelText,
                              style: appChannelNameTextStyle(
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  BroadcastTitleHeading(
                    rawTitle: t.title,
                    style: Theme.of(context).textTheme.titleLarge,
                    maxLines: 3,
                    darkSurface: Theme.of(context).brightness == Brightness.dark,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    metaParts.join(' ・ '),
                    style: appDateTimeTextStyle(
                      Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (t.resumePointSeconds != null &&
                      t.resumePointSeconds! > 0) ...[
                    const SizedBox(height: 4),
                    FieldRow(
                      label: '再開位置',
                      value: formatDurationSeconds(t.resumePointSeconds!),
                      valueStyle: appDateTimeTextStyle(),
                    ),
                  ],
                  if (t.recordingFlag)
                    FieldRow(
                      label: '保護',
                      value: t.protectFlag ? '保護あり' : 'なし',
                    )
                  else
                    _ProtectionRow(
                      protect: protectValue,
                      onChanged: _protectBusy ? null : _toggleProtection,
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              focusNode: widget.playFocusNode,
              autofocus: widget.autofocusPlay,
              onPressed: _starting ? null : () => _play(context, ref),
              icon: const Icon(Icons.play_arrow),
              label: const Text('再生'),
            ),
            if (t.recordingFlag)
              OutlinedButton.icon(
                key: const ValueKey('title_detail_stop_recording_button'),
                onPressed: (_starting || _stopBusy) ? null : _stopRecording,
                icon: Icon(
                  Icons.stop_circle_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                label: Text(
                  _stopBusy ? '停止中...' : '録画を停止',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            OutlinedButton.icon(
              onPressed: (_starting || _stopBusy)
                  ? null
                  : () => deleteRecordedTitle(
                      context: context,
                      ref: ref,
                      reg: reg,
                      title: title,
                      onDeleted: widget.onDeleted,
                    ),
              icon: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.error,
              ),
              label: Text(
                'このタイトルを削除',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
            if (availableQualities.length >= 2)
              SegmentedButton<PlaybackQuality>(
                segments: [
                  for (final q in availableQualities)
                    ButtonSegment(
                      value: q,
                      label: Text(t.res.qualityLabel(q)),
                    ),
                ],
                selected: {effectiveQuality},
                onSelectionChanged: (selection) =>
                    setState(() => _qualityChoice = selection.first),
              ),
          ],
        ),
        if (credentialsMissing) ...[
          const SizedBox(height: 8),
          const Text('録画の再生には資格情報のインポートが必要です。'),
        ],
        if (fullDetailBody != null && fullDetailBody.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 8),
          Text(
            '番組詳細',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Focus(
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                _scrollDetailBy(120);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                  _scrollController.hasClients &&
                  _scrollController.position.pixels > 0) {
                _scrollDetailBy(-120);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Text(
              key: const ValueKey('title_detail_program_body'),
              fullDetailBody,
              style: appDetailBodyTextStyle(
                Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await launchRecordedTitlePlayback(
        context: context,
        ref: ref,
        reg: reg,
        title: title,
        qualityOverride: _qualityChoice,
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }
}

/// Focusable pink floating action pill shown when 1+ titles are checked.
class _TorneFloatingSelectionPill extends StatefulWidget {
  const _TorneFloatingSelectionPill({
    required this.count,
    required this.onPressed,
  });

  final int count;
  final VoidCallback onPressed;

  @override
  State<_TorneFloatingSelectionPill> createState() =>
      _TorneFloatingSelectionPillState();
}

class _TorneFloatingSelectionPillState
    extends State<_TorneFloatingSelectionPill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return Builder(
      builder: (pillCtx) {
        void activate() {
          showTorneTapRing(pillCtx, borderRadius: BorderRadius.circular(999));
          widget.onPressed();
        }

        return FocusableActionDetector(
          onShowFocusHighlight: (v) {
            if (_focused != v) setState(() => _focused = v);
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(
              LogicalKeyboardKey.select,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.enter,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.numpadEnter,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.gameButtonA,
              includeRepeats: false,
            ): ActivateIntent(),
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
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: activate,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _focused
                        ? p.focusAmber
                        : Colors.white.withValues(alpha: 0.45),
                    width: _focused ? 2.2 : 1.0,
                  ),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFFE11D74), Color(0xFFB01056)],
                  ),
                  boxShadow: [
                    const BoxShadow(
                      color: Color(0x59000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                    if (_focused)
                      BoxShadow(
                        color: p.focusAmber.withValues(alpha: 0.45),
                        blurRadius: 8,
                        spreadRadius: 1.5,
                      ),
                  ],
                ),
                child: Text(
                  '選択中 ${widget.count}件・操作メニュー ›',
                  style: appGothicTextStyle(
                    const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Focusable adjacent nasne heading label in multi-nasne top bar.
class _TornePeekHeadingButton extends StatefulWidget {
  const _TornePeekHeadingButton({
    required this.label,
    required this.textAlign,
    required this.onPressed,
  });

  final String label;
  final TextAlign textAlign;
  final VoidCallback onPressed;

  @override
  State<_TornePeekHeadingButton> createState() =>
      _TornePeekHeadingButtonState();
}

class _TornePeekHeadingButtonState extends State<_TornePeekHeadingButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(
          LogicalKeyboardKey.select,
          includeRepeats: false,
        ): ActivateIntent(),
        SingleActivator(
          LogicalKeyboardKey.enter,
          includeRepeats: false,
        ): ActivateIntent(),
        SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          includeRepeats: false,
        ): ActivateIntent(),
        SingleActivator(
          LogicalKeyboardKey.gameButtonA,
          includeRepeats: false,
        ): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed();
            return null;
          },
        ),
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
            decoration: _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: p.focusAmber, width: 1.6),
                  )
                : null,
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: widget.textAlign,
              style: appGothicTextStyle(
                TextStyle(
                  fontSize: 10.5,
                  color: _focused
                      ? p.textPrimary
                      : p.textMuted.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Top-right Fire TV remote multi-select toggle button: normal 3D convex
/// button when off, glossy pink gradient with white text when active.
class _TorneRemoteMultiSelectButton extends StatefulWidget {
  const _TorneRemoteMultiSelectButton({
    super.key,
    required this.active,
    required this.onPressed,
  });

  final bool active;
  final VoidCallback onPressed;

  @override
  State<_TorneRemoteMultiSelectButton> createState() =>
      _TorneRemoteMultiSelectButtonState();
}

class _TorneRemoteMultiSelectButtonState
    extends State<_TorneRemoteMultiSelectButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = TornePalette.of(context);
    if (!widget.active) {
      return Torne3DButton(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        tooltip: '複数選択モードを開始',
        onPressed: widget.onPressed,
        child: const Text(
          '複数選択',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
        ),
      );
    }
    return Builder(
      builder: (btnCtx) {
        void activate() {
          showTorneTapRing(btnCtx, borderRadius: BorderRadius.circular(6));
          widget.onPressed();
        }

        return FocusableActionDetector(
          onShowFocusHighlight: (v) {
            if (_focused != v) setState(() => _focused = v);
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(
              LogicalKeyboardKey.select,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.enter,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.numpadEnter,
              includeRepeats: false,
            ): ActivateIntent(),
            SingleActivator(
              LogicalKeyboardKey.gameButtonA,
              includeRepeats: false,
            ): ActivateIntent(),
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
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: activate,
              child: Tooltip(
                message: '複数選択モードを終了',
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFFFF63B3), Color(0xFFD81B6E)],
                    ),
                    border: Border.all(
                      color: _focused
                          ? p.focusAmber
                          : const Color(0xFFFBCFE8),
                      width: _focused ? 2.0 : 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: p.focusAmber,
                        blurRadius: 0,
                        spreadRadius: _focused ? 1.5 : 0,
                      ),
                    ],
                  ),
                  child: Text(
                    '複数選択',
                    style: appGothicTextStyle(
                      const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
