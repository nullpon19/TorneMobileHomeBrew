/// Composition root (plan 12.2 / 12.7): Riverpod providers that wire
/// the domain interfaces to their transport implementations. UI and
/// tests depend on the interfaces only; swapping an implementation
/// (e.g. a mock in tests, or a future transport for a newly
/// discovered path) is an override here, never a UI change.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../core/core.dart';
import '../ui/app_typography.dart';
import '../ui/auto_record_policy.dart';
import '../ui/live_chase_policy.dart';
import '../ui/player_cache_policy.dart';
import '../ui/player_deinterlace_policy.dart';
import '../ui/schedule_destination.dart';
import '../ui/subtitle_style_policy.dart';
import 'ake_socket.dart';
import 'app_icon.dart';
import 'arib_sound.dart';
import 'auto_record_checker.dart';
import 'debug_log.dart';
import 'desktop_window.dart';
import 'external_browser.dart';
import 'file_pick.dart';
import 'firetv_helper.dart';
import 'log_export.dart';
import 'log_folder.dart';
import 'log_share.dart';
import 'multicast_lock.dart';
import 'pip_controller.dart';
import 'playback_event_ring_log.dart';
import 'ui_control_mode.dart';
import 'wakelock.dart';

final httpClientProvider = Provider<http.Client>((ref) {
  final io = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 6;
  final client = IOClient(io);
  ref.onDispose(client.close);
  return client;
});

/// Sleep suppression for the player screen (plan 32, reworked in
/// plan 35): a hand-rolled platform channel flips the OS switch
/// and reads it back, so the debug log shows whether the setting
/// actually stuck.
final wakelockGuardProvider = Provider<WakelockGuard>(
  (ref) => NativeWakelockGuard(),
);

/// The single app-wide wakelock coordinator (plan 35): player
/// screens open sessions on it, and the OS lock is held while
/// any session is playing — one screen ending can no longer drop
/// the lock from under another that is still playing (the
/// build-13 field log showed exactly that).
final playbackWakelockProvider = Provider<PlaybackWakelock>(
  (ref) => PlaybackWakelock(
    guard: ref.watch(wakelockGuardProvider),
    diag: ref.watch(diagLogProvider),
  ),
);

/// Discovery chain (plan 16.3, revised for mixed Sony + Buffalo homes):
/// SSDP and unicast subnet scan both run and their results are merged,
/// deduplicated by host, so SSDP-silent units (e.g. Buffalo NS-N100) are not
/// missed when another unit answers SSDP first. On Android the SSDP step
/// holds a WifiManager.MulticastLock while searching (plan 17).
final discoveryServiceProvider = Provider<DiscoveryService>(
  (ref) => CompositeDiscoveryService([
    SsdpDiscoveryService(
      client: ref.watch(httpClientProvider),
      lockGuard: MethodChannelMulticastLockGuard(),
    ),
    SubnetScanDiscoveryService(client: ref.watch(httpClientProvider)),
  ]),
);

/// Discovery service dedicated to generic DLNA / DTCP-IP MediaServers.
final dlnaDiscoveryProvider = Provider<SsdpDiscoveryService>(
  (ref) => SsdpDiscoveryService(
    client: ref.watch(httpClientProvider),
    lockGuard: MethodChannelMulticastLockGuard(),
  ),
);

final registrationServiceProvider = Provider<RegistrationService>(
  (ref) => WebApiRegistrationService(client: ref.watch(httpClientProvider)),
);

/// Defaults to in-memory; the app entry point overrides this with a
/// file-backed store in the documents directory (app/bootstrap.dart).
final registrationStoreProvider = Provider<RegistrationStore>(
  (ref) => InMemoryRegistrationStore(),
);

final keyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

/// The key-value store behind the channel cache. Caches live in
/// their own files, away from the settings file: they are
/// rewritten on every fetch while settings are near-fixed, and
/// the standing rule is that writers of different volatility
/// never share a file (plan 96). Defaults to in-memory; the app
/// entry point overrides it (app/bootstrap.dart).
final channelCacheStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

final channelCacheProvider = Provider<ChannelCache>(
  (ref) => ChannelCache(ref.watch(channelCacheStoreProvider)),
);

/// Key-value store backing [channelLogoCacheProvider] in its own JSON file.
final channelLogoCacheStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

final channelLogoCacheProvider = Provider<ChannelLogoCache>(
  (ref) => ChannelLogoCache(ref.watch(channelLogoCacheStoreProvider)),
);

/// The key-value store behind the programme-guide accumulation
/// cache — its own file again (plan 96). The guide is by far the
/// largest value in the app and is rewritten on every guide
/// fetch, so it shares a file with nothing else.
final epgGuideCacheStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

/// The DTCP-IP credential vault (Phase 5, plan 26.4). The pair
/// itself is read only by the playback engine; the UI uses the
/// summary provider below.
final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => SecureCredentialStore(),
);

/// The key-value store behind [srmStoreProvider]. The SRM is
/// DTCP protocol state (a revocation list) rewritten during AKE,
/// so it lives in its own file, away from both the settings file
/// and the caches (plan 96). Defaults to in-memory; the app
/// entry point overrides it (app/bootstrap.dart).
final srmKeyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

/// SRM persistence: signed public data in its own key-value
/// store (plan 26.4; split out in plan 96).
final srmStoreProvider = Provider<KeyValueSrmStore>(
  (ref) => KeyValueSrmStore(ref.watch(srmKeyValueStoreProvider)),
);

/// Non-sensitive facts about the imported pair for the settings UI
/// (presence, device ID, certificate fingerprint). Invalidated
/// after import / delete.
final credentialSummaryProvider = FutureProvider<CredentialSummary?>((
  ref,
) async {
  final credentials = await ref.watch(credentialStoreProvider).load();
  return credentials == null ? null : CredentialSummary.of(credentials);
});

/// Whether the programme guide shows subchannels (plan 25;
/// default off), persisted in the key-value store.
class ShowSubchannelsNotifier extends Notifier<bool> {
  static const _key = 'epg_show_subchannels';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (value != null && value == 'true' && !state) state = true;
    });
    return false;
  }

  Future<void> set(bool value) async {
    _dirty = true;
    state = value;
    await ref.read(keyValueStoreProvider).write(_key, value ? 'true' : 'false');
  }
}

final showSubchannelsProvider = NotifierProvider<ShowSubchannelsNotifier, bool>(
  ShowSubchannelsNotifier.new,
);

/// Programme-guide genres the viewer does not watch
/// (Discord request, 2026-11-21): events of these genres
/// paint blank in the guide grid, so the guide only draws
/// the eye to programmes of genres the viewer cares about.
/// Persisted in the key-value store as the comma-separated
/// ARIB level-1 values.
class HiddenEpgGenresNotifier extends Notifier<Set<int>> {
  static const _key = 'epg_hidden_genres';
  bool _dirty = false;

  @override
  Set<int> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final restored = decode(raw);
      if (restored.isNotEmpty && state.isEmpty) state = restored;
    });
    return const {};
  }

  /// The stored form: comma-separated level-1 values.
  /// Anything unparsable is dropped, never fatal.
  static Set<int> decode(String? raw) {
    final values = <int>{};
    for (final part in (raw ?? '').split(',')) {
      final value = int.tryParse(part.trim());
      if (value != null) values.add(value);
    }
    return values;
  }

  Future<void> setHidden(int genreLevel1, bool hidden) async {
    _dirty = true;
    final next = {...state};
    if (hidden) {
      next.add(genreLevel1);
    } else {
      next.remove(genreLevel1);
    }
    state = next;
    final sorted = next.toList()..sort();
    await ref.read(keyValueStoreProvider).write(_key, sorted.join(','));
  }
}

final hiddenEpgGenresProvider =
    NotifierProvider<HiddenEpgGenresNotifier, Set<int>>(
      HiddenEpgGenresNotifier.new,
    );

/// Default playback quality preference: `false` = original quality (`元画質`),
/// `true` = mobile transcode (`モバイル`). Per-title / per-channel choices on
/// the detail screens override only that playback session without mutating
/// this default.
class PlaybackQualityNotifier extends Notifier<bool> {
  static const _key = 'firetv_default_use_mobile';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (value == 'true' && !state) {
        state = true;
      } else if (value == 'false' && state) {
        state = false;
      }
    });
    return false;
  }

  Future<void> set(bool useMobile) async {
    _dirty = true;
    state = useMobile;
    await ref.read(keyValueStoreProvider).write(_key, '$useMobile');
  }
}

final playbackQualityProvider = NotifierProvider<PlaybackQualityNotifier, bool>(
  PlaybackQualityNotifier.new,
);

/// Explicit playback quality preference (`DR` / `3倍` / `モバイル`), migrating
/// seamlessly from the legacy `firetv_default_use_mobile` boolean key.
class PlaybackQualityChoiceNotifier extends Notifier<PlaybackQuality> {
  static const _key = 'playback_quality';
  static const _legacyKey = 'firetv_default_use_mobile';
  bool _dirty = false;

  @override
  PlaybackQuality build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final explicit = parsePlaybackQuality(raw);
      if (explicit != null) {
        if (state != explicit) state = explicit;
        return;
      }
      final legacyRaw = await store.read(_legacyKey);
      if (!ref.mounted || _dirty) return;
      final migrated = playbackQualityFromLegacyUseMobile(legacyRaw);
      if (migrated != null && state != migrated) {
        state = migrated;
      }
    });
    return PlaybackQuality.dr;
  }

  Future<void> set(PlaybackQuality quality) async {
    _dirty = true;
    state = quality;
    final store = ref.read(keyValueStoreProvider);
    await store.write(_key, quality.value);
    final useMobile = quality == PlaybackQuality.mobile;
    await store.write(_legacyKey, '$useMobile');
    ref.read(playbackQualityProvider.notifier).set(useMobile);
  }
}

final playbackQualityChoiceProvider =
    NotifierProvider<PlaybackQualityChoiceNotifier, PlaybackQuality>(
      PlaybackQualityChoiceNotifier.new,
    );

/// Persisted deinterlace preference (`off` / `auto` / `on`, default `auto`).
class DeinterlaceModeNotifier extends Notifier<DeinterlaceMode> {
  static const _key = 'video_deinterlace_mode';
  bool _dirty = false;

  @override
  DeinterlaceMode build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final parsed = parseDeinterlaceMode(raw);
      if (state != parsed) state = parsed;
    });
    return DeinterlaceMode.auto;
  }

  Future<void> set(DeinterlaceMode mode) async {
    _dirty = true;
    state = mode;
    await ref.read(keyValueStoreProvider).write(_key, mode.name);
  }
}

final deinterlaceModeProvider =
    NotifierProvider<DeinterlaceModeNotifier, DeinterlaceMode>(
      DeinterlaceModeNotifier.new,
    );

/// The app store directory (file stores and the debug log
/// destination, plan 28; location rule in plan 47).
/// The bootstrap overrides this with the real directory; null in
/// tests / headless contexts (debug logging then stays off).
final storeDirectoryProvider = Provider<Directory?>((ref) => null);

/// Directory reserved for mpv `cache-on-disk` temporary files on Fire TV.
final mpvCacheDirectoryProvider = Provider<Directory?>((ref) => null);

/// Preloaded persisted buffer/chase defaults injected by [fileStoreContainer]
/// so first playback after app start never suffers an async read race.
final initialRecordedBufferSecondsProvider = Provider<int>(
  (ref) => defaultRecordedBufferSeconds,
);
final initialRecordedPreBufferWaitSecondsProvider = Provider<int>(
  (ref) => defaultRecordedPreBufferWaitSeconds,
);
final initialLiveBufferSecondsProvider = Provider<int>(
  (ref) => defaultLiveBufferSeconds,
);
final initialChaseRetentionPolicyProvider =
    Provider<ChaseRecordingRetentionPolicy>(
      (ref) => ChaseRecordingRetentionPolicy.ask,
    );

/// Key-value storage key for pending orphaned chase recordings cleanup.
const String pendingChaseCleanupStorageKey = 'firetv_pending_chase_cleanup';

/// Persisted recorded playback buffer target in seconds (default 5 min).
class RecordedBufferSecondsNotifier extends Notifier<int> {
  static const storageKey = 'firetv_recorded_buffer_seconds';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    final initial = ref.watch(initialRecordedBufferSecondsProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty) return;
      final parsed = raw == null ? null : int.tryParse(raw);
      if (parsed != null &&
          recordedBufferOptionsSeconds.contains(parsed) &&
          parsed != state) {
        state = parsed;
      }
    });
    return initial;
  }

  Future<void> set(int seconds) async {
    if (!recordedBufferOptionsSeconds.contains(seconds)) return;
    _dirty = true;
    state = seconds;
    await ref.read(keyValueStoreProvider).write(storageKey, '$seconds');
  }
}

final recordedBufferSecondsProvider =
    NotifierProvider<RecordedBufferSecondsNotifier, int>(
      RecordedBufferSecondsNotifier.new,
    );

/// Persisted recorded startup pre-buffer wait in seconds (default 5s).
class RecordedPreBufferWaitSecondsNotifier extends Notifier<int> {
  static const storageKey = 'firetv_recorded_pre_buffer_wait_seconds';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    final initial = ref.watch(initialRecordedPreBufferWaitSecondsProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty) return;
      final parsed = raw == null ? null : int.tryParse(raw);
      if (parsed != null &&
          recordedPreBufferWaitOptionsSeconds.contains(parsed) &&
          parsed != state) {
        state = parsed;
      }
    });
    return initial;
  }

  Future<void> set(int seconds) async {
    if (!recordedPreBufferWaitOptionsSeconds.contains(seconds)) return;
    _dirty = true;
    state = seconds;
    await ref.read(keyValueStoreProvider).write(storageKey, '$seconds');
  }
}

final recordedPreBufferWaitSecondsProvider =
    NotifierProvider<RecordedPreBufferWaitSecondsNotifier, int>(
      RecordedPreBufferWaitSecondsNotifier.new,
    );

/// Persisted live playback initial buffer target in seconds (default 0 = off).
class LiveBufferSecondsNotifier extends Notifier<int> {
  static const storageKey = 'firetv_live_buffer_seconds';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    final initial = ref.watch(initialLiveBufferSecondsProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty) return;
      final parsed = raw == null ? null : int.tryParse(raw);
      if (parsed != null &&
          liveBufferOptionsSeconds.contains(parsed) &&
          parsed != state) {
        state = parsed;
      }
    });
    return initial;
  }

  Future<void> set(int seconds) async {
    if (!liveBufferOptionsSeconds.contains(seconds)) return;
    _dirty = true;
    state = seconds;
    await ref.read(keyValueStoreProvider).write(storageKey, '$seconds');
  }
}

final liveBufferSecondsProvider =
    NotifierProvider<LiveBufferSecondsNotifier, int>(
      LiveBufferSecondsNotifier.new,
    );

/// Persisted chase-playback temporary recording retention policy
/// (default `ask` = prompt user every time).
class ChaseRecordingRetentionPolicyNotifier
    extends Notifier<ChaseRecordingRetentionPolicy> {
  static const storageKey = 'firetv_chase_recording_retention_policy';
  bool _dirty = false;

  @override
  ChaseRecordingRetentionPolicy build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    final initial = ref.watch(initialChaseRetentionPolicyProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty || raw == null) return;
      final parsed = ChaseRecordingRetentionPolicy.fromStorage(raw);
      if (parsed != state) {
        state = parsed;
      }
    });
    return initial;
  }

  Future<void> set(ChaseRecordingRetentionPolicy policy) async {
    _dirty = true;
    state = policy;
    await ref
        .read(keyValueStoreProvider)
        .write(storageKey, policy.storageValue);
  }
}

final chaseRecordingRetentionPolicyProvider =
    NotifierProvider<
      ChaseRecordingRetentionPolicyNotifier,
      ChaseRecordingRetentionPolicy
    >(ChaseRecordingRetentionPolicyNotifier.new);

/// Persisted video hardware/software decoding mode.
///
/// A stored choice always wins. When nothing is stored yet on a TV device:
/// - Existing installs (which already have registered nasne entries) keep
///   the legacy `auto` (hardware-preferred) mode and persist it so updates
///   never silently switch a working 4K Max setup to software decoding.
/// - Fresh TV installs (no registered nasne yet) start from `software`
///   (plan 193) and persist it so the viewer can later switch to hardware
///   in Settings if desired.
class VideoHwdecModeNotifier extends Notifier<VideoHwdecMode> {
  static const _key = 'firetv_video_hwdec_mode';
  bool _dirty = false;

  @override
  VideoHwdecMode build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    final regStore = ref.watch(registrationStoreProvider);
    final isTv = ref.watch(isAndroidTvProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (raw != null) {
        for (final mode in VideoHwdecMode.values) {
          if (mode.name == raw && state != mode) {
            state = mode;
            return;
          }
        }
        return;
      }
      if (!isTv) return;
      final existingRegs = await regStore.loadAll();
      if (!ref.mounted || _dirty) return;
      final resolved = existingRegs.isNotEmpty
          ? VideoHwdecMode.auto
          : defaultVideoHwdecMode(isTv: true);
      if (state != resolved) {
        state = resolved;
      }
      await store.write(_key, resolved.name);
    });
    return VideoHwdecMode.auto;
  }

  Future<void> set(VideoHwdecMode mode) async {
    _dirty = true;
    state = mode;
    await ref.read(keyValueStoreProvider).write(_key, mode.name);
  }
}

final videoHwdecModeProvider =
    NotifierProvider<VideoHwdecModeNotifier, VideoHwdecMode>(
      VideoHwdecModeNotifier.new,
    );

/// Theme appearance preference across platforms (`system` follows OS dark/light
/// on touch/desktop while staying light on TV).
enum AppThemePreference { system, light, dark }

/// Maps [preference] to a Material [ThemeMode]; TV keeps explicit light/dark
/// and treats `system` as [ThemeMode.light] so Fire TV visuals stay unchanged.
ThemeMode resolveEffectiveThemeMode({
  required AppThemePreference preference,
  required bool isTv,
}) {
  return switch (preference) {
    AppThemePreference.dark => ThemeMode.dark,
    AppThemePreference.light => ThemeMode.light,
    AppThemePreference.system => isTv ? ThemeMode.light : ThemeMode.system,
  };
}

AppThemePreference? _parseAppThemePreference(String? raw) {
  for (final value in AppThemePreference.values) {
    if (value.name == raw) return value;
  }
  return null;
}

/// Persisted theme preference with backward-compatible migration from the legacy
/// `firetv_night_mode` boolean key.
class AppThemePreferenceNotifier extends Notifier<AppThemePreference> {
  static const _key = 'app_theme_mode';
  static const _legacyKey = 'firetv_night_mode';
  bool _dirty = false;

  @override
  AppThemePreference build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final parsed = _parseAppThemePreference(raw);
      if (parsed != null) {
        if (state != parsed) state = parsed;
        return;
      }
      final legacy = await store.read(_legacyKey);
      if (!ref.mounted || _dirty) return;
      if (legacy == 'true' && state != AppThemePreference.dark) {
        state = AppThemePreference.dark;
      } else if (legacy == 'false' && state != AppThemePreference.light) {
        state = AppThemePreference.light;
      }
    });
    return AppThemePreference.system;
  }

  Future<void> set(AppThemePreference preference) async {
    _dirty = true;
    state = preference;
    final store = ref.read(keyValueStoreProvider);
    await store.write(_key, preference.name);
    if (preference == AppThemePreference.dark) {
      await store.write(_legacyKey, 'true');
    } else if (preference == AppThemePreference.light) {
      await store.write(_legacyKey, 'false');
    } else {
      await store.delete(_legacyKey);
    }
  }
}

final appThemePreferenceProvider =
    NotifierProvider<AppThemePreferenceNotifier, AppThemePreference>(
      AppThemePreferenceNotifier.new,
    );

/// Effective [ThemeMode] factoring in TV vs non-TV platform rules.
final effectiveThemeModeProvider = Provider<ThemeMode>((ref) {
  final pref = ref.watch(appThemePreferenceProvider);
  final isTv = ref.watch(uiControlModeProvider).isTv;
  return resolveEffectiveThemeMode(preference: pref, isTv: isTv);
});

/// Dark-mode boolean view over [appThemePreferenceProvider] (kept for TV toggle
/// and existing callers/tests).
class NightModeNotifier extends Notifier<bool> {
  @override
  bool build() => ref.watch(appThemePreferenceProvider) == AppThemePreference.dark;

  Future<void> set(bool enabled) async {
    await ref
        .read(appThemePreferenceProvider.notifier)
        .set(enabled ? AppThemePreference.dark : AppThemePreference.light);
  }
}

final nightModeProvider = NotifierProvider<NightModeNotifier, bool>(
  NightModeNotifier.new,
);

/// Persisted preference for automatic series folder grouping in Recorded Titles
/// (default on).
class GroupTitlesNotifier extends Notifier<bool> {
  static const _key = 'firetv_group_titles';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (raw == 'true' && !state) {
        state = true;
      } else if (raw == 'false' && state) {
        state = false;
      }
    });
    return true;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final groupTitlesProvider = NotifierProvider<GroupTitlesNotifier, bool>(
  GroupTitlesNotifier.new,
);

/// Thumbnail presentation style on the Recorded Titles screen.
enum TitleThumbShape { circle, rect }

/// Persisted preference for Recorded Titles thumbnail geometry (default circle).
class TitleThumbShapeNotifier extends Notifier<TitleThumbShape> {
  static const _key = 'torne_title_thumb_shape';
  bool _dirty = false;

  @override
  TitleThumbShape build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (raw == TitleThumbShape.rect.name && state != TitleThumbShape.rect) {
        state = TitleThumbShape.rect;
      } else if (raw == TitleThumbShape.circle.name &&
          state != TitleThumbShape.circle) {
        state = TitleThumbShape.circle;
      }
    });
    return TitleThumbShape.circle;
  }

  Future<void> set(TitleThumbShape shape) async {
    _dirty = true;
    state = shape;
    await ref.read(keyValueStoreProvider).write(_key, shape.name);
  }
}

final titleThumbShapeProvider =
    NotifierProvider<TitleThumbShapeNotifier, TitleThumbShape>(
      TitleThumbShapeNotifier.new,
    );

/// One saved keyword entry in the Recorded Titles search history.
class TitleSearchHistoryEntry {
  const TitleSearchHistoryEntry({required this.keyword, this.locked = false});

  final String keyword;
  final bool locked;

  TitleSearchHistoryEntry copyWith({String? keyword, bool? locked}) =>
      TitleSearchHistoryEntry(
        keyword: keyword ?? this.keyword,
        locked: locked ?? this.locked,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'keyword': keyword,
    'locked': locked,
  };

  static TitleSearchHistoryEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final kw = (raw['keyword'] as String? ?? '').trim();
    if (kw.isEmpty) return null;
    return TitleSearchHistoryEntry(
      keyword: kw,
      locked: raw['locked'] == true,
    );
  }
}

/// Persisted keyword search history for Recorded Titles (with pin/lock support).
class TitleSearchHistoryNotifier extends Notifier<List<TitleSearchHistoryEntry>> {
  static const _key = 'torne_title_search_history';
  static const int maxEntries = 20;
  bool _dirty = false;

  @override
  List<TitleSearchHistoryEntry> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null || raw.isEmpty) return;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final parsed = [
            for (final item in decoded) ?TitleSearchHistoryEntry.fromJson(item),
          ];
          if (ref.mounted && !_dirty) {
            state = List.unmodifiable(parsed);
          }
        }
      } catch (_) {
        // Ignore corrupt persisted history payloads.
      }
    });
    return const <TitleSearchHistoryEntry>[];
  }

  Future<void> _persist(List<TitleSearchHistoryEntry> next) async {
    state = List.unmodifiable(next);
    final encoded = jsonEncode([for (final e in next) e.toJson()]);
    await ref.read(keyValueStoreProvider).write(_key, encoded);
  }

  Future<void> addSearch(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    _dirty = true;
    final lower = trimmed.toLowerCase();
    final existingIdx = state.indexWhere((e) => e.keyword.toLowerCase() == lower);
    final wasLocked = existingIdx >= 0 ? state[existingIdx].locked : false;
    final rest = [
      for (var i = 0; i < state.length; i++)
        if (i != existingIdx) state[i],
    ];
    final next = <TitleSearchHistoryEntry>[
      TitleSearchHistoryEntry(keyword: trimmed, locked: wasLocked),
      ...rest,
    ];
    while (next.length > maxEntries) {
      final dropIdx = next.lastIndexWhere((e) => !e.locked);
      if (dropIdx < 0) break;
      next.removeAt(dropIdx);
    }
    await _persist(next);
  }

  Future<void> toggleLock(String keyword) async {
    final lower = keyword.trim().toLowerCase();
    if (lower.isEmpty) return;
    _dirty = true;
    final next = [
      for (final e in state)
        if (e.keyword.toLowerCase() == lower)
          e.copyWith(locked: !e.locked)
        else
          e,
    ];
    await _persist(next);
  }

  /// Removes all unlocked entries while keeping locked/pinned entries intact.
  /// Returns the number of entries removed.
  Future<int> clearUnlocked() async {
    final before = state.length;
    final kept = [for (final e in state) if (e.locked) e];
    final removed = before - kept.length;
    if (removed == 0) return 0;
    _dirty = true;
    await _persist(kept);
    return removed;
  }
}

final titleSearchHistoryProvider =
    NotifierProvider<TitleSearchHistoryNotifier, List<TitleSearchHistoryEntry>>(
      TitleSearchHistoryNotifier.new,
    );

/// Persisted set of recorded-title keys (`host::id`) that have already been
/// seen once on the titles list. Enables faithful first-view-only red NEW ->
/// 2nd+ view cyan-purple NEW transitions while still unwatched (`newFlag`).
class SeenNewTitlesNotifier extends Notifier<Set<String>> {
  static const _key = 'torne_seen_new_titles_v1';
  static const int _maxIds = 3000;
  bool _loaded = false;
  bool _dirty = false;

  bool get isLoaded => _loaded;

  @override
  Set<String> build() {
    _loaded = false;
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted) return;
      _loaded = true;
      if (_dirty || raw == null || raw.isEmpty) return;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final parsed = <String>{
            for (final item in decoded)
              if (item is String && item.isNotEmpty) item,
          };
          if (ref.mounted && !_dirty) {
            state = Set.unmodifiable(parsed);
          }
        }
      } catch (_) {}
    });
    return const <String>{};
  }

  Future<void> markSeen(Iterable<String> keys) async {
    final toAdd = <String>[
      for (final k in keys)
        if (k.isNotEmpty && !state.contains(k)) k,
    ];
    if (toAdd.isEmpty) return;
    _dirty = true;
    final merged = <String>[...state, ...toAdd];
    final trimmed = merged.length > _maxIds
        ? merged.sublist(merged.length - _maxIds)
        : merged;
    state = Set.unmodifiable(trimmed.toSet());
    await ref.read(keyValueStoreProvider).write(_key, jsonEncode(trimmed));
  }
}

final seenNewTitlesProvider =
    NotifierProvider<SeenNewTitlesNotifier, Set<String>>(
      SeenNewTitlesNotifier.new,
    );

/// Persisted filter state for the t○rne-style Recorded Titles view so search
/// keywords and filter conditions survive tab switches and restarts until reset.
class TorneTitleFilterState {
  const TorneTitleFilterState({
    this.query = '',
    this.searchTitle = true,
    this.searchDescription = true,
    this.channelKey,
    this.genre,
    this.weekday,
    this.unwatchedOnly = false,
    this.lockedOnly = false,
    this.nasneHostFilter,
  });

  static const storageKey = 'torne_title_filter_prefs_v1';

  final String query;
  final bool searchTitle;
  final bool searchDescription;
  final String? channelKey;
  final String? genre;
  final int? weekday;
  final bool unwatchedOnly;
  final bool lockedOnly;
  final String? nasneHostFilter;

  String encodeJson() => jsonEncode(<String, Object?>{
    'query': query,
    'searchTitle': searchTitle,
    'searchDescription': searchDescription,
    'channelKey': channelKey,
    'genre': genre,
    'weekday': weekday,
    'unwatchedOnly': unwatchedOnly,
    'lockedOnly': lockedOnly,
    'nasneHostFilter': nasneHostFilter,
  });

  static TorneTitleFilterState? tryDecodeJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final q = decoded['query'];
      final st = decoded['searchTitle'];
      final sd = decoded['searchDescription'];
      final ch = decoded['channelKey'];
      final gn = decoded['genre'];
      final wd = decoded['weekday'];
      final uw = decoded['unwatchedOnly'];
      final lk = decoded['lockedOnly'];
      final nh = decoded['nasneHostFilter'];
      return TorneTitleFilterState(
        query: q is String ? q : '',
        searchTitle: st is bool ? st : true,
        searchDescription: sd is bool ? sd : true,
        channelKey: ch is String && ch.isNotEmpty ? ch : null,
        genre: gn is String && gn.isNotEmpty ? gn : null,
        weekday: wd is int && wd >= 1 && wd <= 7 ? wd : null,
        unwatchedOnly: uw is bool ? uw : false,
        lockedOnly: lk is bool ? lk : false,
        nasneHostFilter: nh is String && nh.isNotEmpty ? nh : null,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Visual style for scheduled/reserved programme tiles in the EPG grid.
enum EpgReservedStyle { fill, border }

/// Persisted EPG reserved-programme highlight style (default solid red fill).
class EpgReservedStyleNotifier extends Notifier<EpgReservedStyle> {
  static const _key = 'firetv_epg_reserved_style';
  bool _dirty = false;

  @override
  EpgReservedStyle build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (raw == EpgReservedStyle.border.name &&
          state != EpgReservedStyle.border) {
        state = EpgReservedStyle.border;
      } else if (raw == EpgReservedStyle.fill.name &&
          state != EpgReservedStyle.fill) {
        state = EpgReservedStyle.fill;
      }
    });
    return EpgReservedStyle.fill;
  }

  Future<void> set(EpgReservedStyle style) async {
    _dirty = true;
    state = style;
    await ref.read(keyValueStoreProvider).write(_key, style.name);
  }
}

final epgReservedStyleProvider =
    NotifierProvider<EpgReservedStyleNotifier, EpgReservedStyle>(
      EpgReservedStyleNotifier.new,
    );

/// Supported default recording quality modes (`desiredQualityMode` in XSRS).
const int recordingQualityDr = 100;
const int recordingQualityX3 = 230;
const List<int> recordingQualityOptions = [
  recordingQualityDr,
  recordingQualityX3,
];

/// Persisted default recording quality mode for new schedules and immediate
/// live recordings (default `DR` = `100`).
class DefaultRecordingQualityNotifier extends Notifier<int> {
  static const _key = 'firetv_default_recording_quality';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final parsed = raw == null ? null : int.tryParse(raw);
      if (parsed != null &&
          recordingQualityOptions.contains(parsed) &&
          parsed != state) {
        state = parsed;
      }
    });
    return recordingQualityDr;
  }

  Future<void> set(int qualityMode) async {
    if (!recordingQualityOptions.contains(qualityMode)) return;
    _dirty = true;
    state = qualityMode;
    await ref.read(keyValueStoreProvider).write(_key, '$qualityMode');
  }
}

final defaultRecordingQualityProvider =
    NotifierProvider<DefaultRecordingQualityNotifier, int>(
      DefaultRecordingQualityNotifier.new,
    );

/// Persisted set of composite `recNgList` entry keys dismissed in the app UI
/// (individual delete / clear-all). Nasne `recNgListGet` is read-only.
class DismissedRecNgKeysNotifier extends Notifier<Set<String>> {
  static const _key = 'firetv_dismissed_rec_ng_keys';
  bool _dirty = false;

  @override
  Set<String> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null || raw.isEmpty) return;
      final restored = _decode(raw);
      if (restored.isNotEmpty) {
        state = {...state, ...restored};
      }
    });
    return const {};
  }

  static Set<String> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      return {
        for (final entry in decoded)
          if (entry is String && entry.isNotEmpty) entry,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> _save(Set<String> next) async {
    final sorted = next.toList()..sort();
    await ref.read(keyValueStoreProvider).write(_key, jsonEncode(sorted));
  }

  Future<void> dismiss(String key) async {
    if (key.isEmpty || state.contains(key)) return;
    _dirty = true;
    final next = {...state, key};
    state = next;
    await _save(next);
  }

  Future<void> dismissAll(Iterable<String> keys) async {
    final next = {...state};
    var changed = false;
    for (final k in keys) {
      if (k.isNotEmpty && next.add(k)) changed = true;
    }
    if (!changed) return;
    _dirty = true;
    state = next;
    await _save(next);
  }
}

final dismissedRecNgKeysProvider =
    NotifierProvider<DismissedRecNgKeysNotifier, Set<String>>(
      DismissedRecNgKeysNotifier.new,
    );

/// Persisted subtitle visual customization settings (font, size, edge, and
/// background color/opacity).
class SubtitleSettingsNotifier extends Notifier<SubtitleSettings> {
  static const _key = 'firetv_subtitle_settings';
  bool _dirty = false;

  @override
  SubtitleSettings build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null || raw.isEmpty) return;
      final restored = SubtitleSettings.fromJsonString(raw);
      if (restored != state) {
        state = restored;
      }
    });
    return SubtitleSettings.defaults;
  }

  Future<void> _update(SubtitleSettings next) async {
    if (next == state) return;
    _dirty = true;
    state = next;
    await ref.read(keyValueStoreProvider).write(_key, next.toJsonString());
  }

  Future<void> setSize(SubtitleSizePreset size) =>
      _update(state.copyWith(size: size));

  Future<void> setFont(SubtitleFontFamily font) =>
      _update(state.copyWith(font: font));

  Future<void> setEdge(SubtitleEdgeStyle edge) =>
      _update(state.copyWith(edge: edge));

  Future<void> setBackgroundColor(SubtitleBackgroundColorPreset color) =>
      _update(state.copyWith(backgroundColor: color));

  Future<void> setBackgroundOpacity(int opacityPercent) {
    if (!subtitleBackgroundOpacityOptions.contains(opacityPercent)) {
      return Future.value();
    }
    return _update(state.copyWith(backgroundOpacityPercent: opacityPercent));
  }

  Future<void> resetDefaults() async {
    if (state == SubtitleSettings.defaults) return;
    _dirty = true;
    state = SubtitleSettings.defaults;
    await ref.read(keyValueStoreProvider).write(_key, state.toJsonString());
  }
}

final subtitleSettingsProvider =
    NotifierProvider<SubtitleSettingsNotifier, SubtitleSettings>(
      SubtitleSettingsNotifier.new,
    );

/// Persisted subtitle ON/OFF toggle retained across channels, recordings,
/// and app restarts (defaults to OFF).
class SubtitlesEnabledNotifier extends Notifier<bool> {
  static const _key = 'firetv_subtitles_enabled';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return false;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final subtitlesEnabledProvider =
    NotifierProvider<SubtitlesEnabledNotifier, bool>(
      SubtitlesEnabledNotifier.new,
    );

/// Persisted ARIB superimpose (`0x38`) display toggle (defaults to ON).
class SuperimposeEnabledNotifier extends Notifier<bool> {
  static const _key = 'firetv_superimpose_enabled';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return true;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final superimposeEnabledProvider =
    NotifierProvider<SuperimposeEnabledNotifier, bool>(
      SuperimposeEnabledNotifier.new,
    );

/// Persisted ARIB superimpose built-in chime sound toggle (defaults to ON).
class SuperimposeSoundEnabledNotifier extends Notifier<bool> {
  static const _key = 'firetv_superimpose_sound_enabled';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return true;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final superimposeSoundEnabledProvider =
    NotifierProvider<SuperimposeSoundEnabledNotifier, bool>(
      SuperimposeSoundEnabledNotifier.new,
    );

/// Persisted Niconico Jikkyo visual & mapping settings (Phase 40).
class JikkyoSettingsNotifier extends Notifier<JikkyoSettings> {
  static const _key = 'firetv_jikkyo_settings';
  bool _dirty = false;

  @override
  JikkyoSettings build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null || raw.isEmpty) return;
      final restored = JikkyoSettings.fromJsonString(raw);
      if (restored != state) {
        state = restored;
      }
    });
    return JikkyoSettings.defaults;
  }

  Future<void> _update(JikkyoSettings next) async {
    if (next == state) return;
    _dirty = true;
    state = next;
    await ref.read(keyValueStoreProvider).write(_key, next.toJsonString());
  }

  Future<void> setOpacity(int opacityPercent) {
    if (opacityPercent < 0 || opacityPercent > 100) {
      return Future.value();
    }
    return _update(state.copyWith(opacityPercent: opacityPercent));
  }

  Future<void> setFontSizePercent(int percent) {
    if (percent < jikkyoFontSizePercentMin ||
        percent > jikkyoFontSizePercentMax) {
      return Future.value();
    }
    return _update(state.copyWith(fontSizePercent: percent));
  }

  Future<void> setSpeedPercent(int percent) {
    if (percent < jikkyoSpeedPercentMin || percent > jikkyoSpeedPercentMax) {
      return Future.value();
    }
    return _update(state.copyWith(speedPercent: percent));
  }

  Future<void> setBaseColorValue(int value) =>
      _update(state.copyWith(baseColorValue: 0xFF000000 | (value & 0xFFFFFF)));

  Future<void> setOutlineColorValue(int value) => _update(
    state.copyWith(outlineColorValue: 0xFF000000 | (value & 0xFFFFFF)),
  );

  Future<void> setOutlineWidthTenths(int tenths) {
    if (tenths < jikkyoOutlineWidthAuto ||
        tenths > jikkyoOutlineWidthTenthsMax) {
      return Future.value();
    }
    return _update(state.copyWith(outlineWidthTenths: tenths));
  }

  Future<void> setMaxPerSecond(int count) {
    if (count < 0 || count > jikkyoMaxPerSecondMax) {
      return Future.value();
    }
    return _update(state.copyWith(maxPerSecond: count));
  }

  Future<void> setUsePosterSize(bool enabled) =>
      _update(state.copyWith(usePosterSize: enabled));

  Future<void> setUsePosterPosition(bool enabled) =>
      _update(state.copyWith(usePosterPosition: enabled));

  /// Resets display settings only while preserving timing, NG words,
  /// fixed-comment filter, and channel mappings.
  Future<void> resetDisplay() => _update(state.resetDisplay());

  Future<void> setTextSize(JikkyoTextSizePreset size) =>
      _update(state.copyWith(textSize: size));

  Future<void> setSpeed(JikkyoSpeedPreset speed) =>
      _update(state.copyWith(speed: speed));

  Future<void> setMaxConcurrent(int count) {
    if (count < jikkyoMaxConcurrentMin || count > jikkyoMaxConcurrentMax) {
      return Future.value();
    }
    return _update(state.copyWith(maxConcurrentComments: count));
  }

  Future<void> setAvoidSubtitleArea(bool avoid) =>
      _update(state.copyWith(avoidSubtitleArea: avoid));

  Future<void> setLiveDelaySeconds(int seconds) {
    if (!jikkyoLiveDelayOptions.contains(seconds)) {
      return Future.value();
    }
    return _update(state.copyWith(liveDelaySeconds: seconds));
  }

  Future<void> setForceWhiteText(bool enabled) =>
      _update(state.copyWith(forceWhiteText: enabled));

  Future<void> setHideFixedComments(bool enabled) =>
      _update(state.copyWith(hideFixedComments: enabled));

  Future<void> addNgWord(String word) =>
      _update(state.withAddedNgWord(word));

  Future<void> removeNgWord(String word) =>
      _update(state.withoutNgWord(word));

  Future<void> clearNgWords() => _update(state.withoutAllNgWords());

  Future<void> setChannelOverride(
    String key,
    String jkIdOrOff, {
    String? label,
  }) =>
      _update(state.withChannelOverride(key, jkIdOrOff, label: label));

  Future<void> removeChannelOverride(String key) =>
      _update(state.withoutChannelOverride(key));

  Future<void> clearChannelOverrides() =>
      _update(state.withoutAllChannelOverrides());

  Future<void> resetDefaults() async {
    if (state == JikkyoSettings.defaults) return;
    _dirty = true;
    state = JikkyoSettings.defaults;
    await ref.read(keyValueStoreProvider).write(_key, state.toJsonString());
  }
}

final jikkyoSettingsProvider =
    NotifierProvider<JikkyoSettingsNotifier, JikkyoSettings>(
      JikkyoSettingsNotifier.new,
    );

/// Persisted Niconico Jikkyo ON/OFF toggle (defaults to OFF).
class JikkyoEnabledNotifier extends Notifier<bool> {
  static const _key = 'firetv_jikkyo_enabled';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return false;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final jikkyoEnabledProvider = NotifierProvider<JikkyoEnabledNotifier, bool>(
  JikkyoEnabledNotifier.new,
);

final jikkyoClientProvider = Provider<JikkyoClient>((ref) {
  final client = NxJikkyoClient();
  ref.onDispose(client.dispose);
  return client;
});

/// Persisted toggle for auto-playing the next episode inside a recorded series
/// folder (Phase 41, defaults to ON).
class AutoPlayNextEpisodeNotifier extends Notifier<bool> {
  static const _key = 'firetv_auto_play_next_episode';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return true;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final autoPlayNextEpisodeProvider =
    NotifierProvider<AutoPlayNextEpisodeNotifier, bool>(
      AutoPlayNextEpisodeNotifier.new,
    );

/// Persisted toggle for automatically entering PiP when switching away from
/// the app during playback (defaults ON on supported platforms such as iOS/Android).
class AutoPipOnBackgroundNotifier extends Notifier<bool> {
  static const _key = 'auto_pip_on_background';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return true;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final autoPipOnBackgroundProvider =
    NotifierProvider<AutoPipOnBackgroundNotifier, bool>(
      AutoPipOnBackgroundNotifier.new,
    );

/// Available auto-release delays (minutes) for non-PiP background pause (`0` = off).
const List<int> backgroundIdleReleaseMinuteChoices = [1, 3, 5, 10, 0];

/// Formats a background idle auto-release setting in Japanese.
String formatBackgroundIdleReleaseLabel(int minutes) =>
    minutes <= 0 ? '自動解放なし' : '$minutes分で解放';

/// Persisted auto-release timeout (in minutes, `0` = disabled, default `3`)
/// for releasing nasne connections left paused in the background outside PiP.
class BackgroundIdleReleaseMinutesNotifier extends Notifier<int> {
  static const _key = 'background_idle_release_minutes';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final parsed = int.tryParse(raw);
      if (parsed != null &&
          backgroundIdleReleaseMinuteChoices.contains(parsed) &&
          parsed != state) {
        state = parsed;
      }
    });
    return 3;
  }

  Future<void> set(int minutes) async {
    final normalized = backgroundIdleReleaseMinuteChoices.contains(minutes)
        ? minutes
        : 3;
    _dirty = true;
    state = normalized;
    await ref.read(keyValueStoreProvider).write(_key, '$normalized');
  }
}

final backgroundIdleReleaseMinutesProvider =
    NotifierProvider<BackgroundIdleReleaseMinutesNotifier, int>(
      BackgroundIdleReleaseMinutesNotifier.new,
    );

/// Platform-inferred default UI control mode, overridden in `main.dart` from the
/// live platform & Android TV flag (defaults to `tv` in unit/widget tests so
/// existing Fire TV test suites keep running without modification).
final defaultTargetUiControlModeProvider = Provider<UiControlMode>(
  (ref) => UiControlMode.tv,
);

/// Persisted user preference for UI control mode (`auto`, `tv`, `touch`, `desktop`).
class UiControlModePreferenceNotifier extends Notifier<UiControlModePreference> {
  static const _key = 'ui_control_mode_preference';
  bool _dirty = false;

  @override
  UiControlModePreference build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = UiControlModePreference.fromStorage(raw);
      if (restored != state) {
        state = restored;
      }
    });
    return UiControlModePreference.auto;
  }

  Future<void> set(UiControlModePreference preference) async {
    _dirty = true;
    state = preference;
    await ref.read(keyValueStoreProvider).write(_key, preference.storageValue);
  }
}

final uiControlModePreferenceProvider =
    NotifierProvider<UiControlModePreferenceNotifier, UiControlModePreference>(
      UiControlModePreferenceNotifier.new,
    );

final uiControlModeProvider = Provider<UiControlMode>((ref) {
  final pref = ref.watch(uiControlModePreferenceProvider);
  switch (pref) {
    case UiControlModePreference.auto:
      return ref.watch(defaultTargetUiControlModeProvider);
    case UiControlModePreference.tv:
      return UiControlMode.tv;
    case UiControlModePreference.touch:
      return UiControlMode.touch;
    case UiControlModePreference.desktop:
      return UiControlMode.desktop;
  }
});

/// Initial tab selected when the app boots (`tabIndex` matches `AppTabs` constants).
enum StartupTabPreference {
  home(0, 'ホーム'),
  live(1, 'TV視聴'),
  schedules(2, '予約'),
  titles(3, '録画済み'),
  epg(4, '番組表');

  const StartupTabPreference(this.tabIndex, this.label);

  final int tabIndex;
  final String label;

  String get storageValue => name;

  static StartupTabPreference fromStorage(String? raw) {
    for (final value in StartupTabPreference.values) {
      if (value.storageValue == raw) return value;
    }
    return StartupTabPreference.home;
  }
}

/// Preloaded initial startup tab injected before `runApp` (defaults to `home`).
final initialStartupTabProvider = Provider<StartupTabPreference>(
  (ref) => StartupTabPreference.home,
);

/// Enables sequential background prefetch after the startup tab settles
/// (enabled in real app `fileStoreContainer`, disabled by default in tests).
final startupPrefetchEnabledProvider = Provider<bool>((ref) => false);

/// Enables non-blocking `/status/updateCheck` lookup on Home
/// (enabled in real app `fileStoreContainer`, disabled by default in tests).
final softwareUpdateCheckEnabledProvider = Provider<bool>((ref) => false);

/// Persisted startup tab preference displayed and editable in Settings.
class StartupTabPreferenceNotifier extends Notifier<StartupTabPreference> {
  static const storageKey = 'startup_tab';
  bool _dirty = false;

  @override
  StartupTabPreference build() {
    _dirty = false;
    final initial = ref.watch(initialStartupTabProvider);
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = StartupTabPreference.fromStorage(raw);
      if (restored != state) {
        state = restored;
      }
    });
    return initial;
  }

  Future<void> set(StartupTabPreference preference) async {
    _dirty = true;
    state = preference;
    await ref
        .read(keyValueStoreProvider)
        .write(storageKey, preference.storageValue);
  }
}

final startupTabPreferenceProvider =
    NotifierProvider<StartupTabPreferenceNotifier, StartupTabPreference>(
      StartupTabPreferenceNotifier.new,
    );

/// Lifecycle stage of the hidden Home 3D assistant ("ナスカ").
enum HomeAssistantStage { hidden, entering, idle, dismissingAuto, exiting }

/// State of the Home 3D assistant Easter egg.
class HomeAssistantState {
  const HomeAssistantState({
    required this.enabled,
    required this.stage,
    required this.triggerSeq,
  });

  final bool enabled;
  final HomeAssistantStage stage;
  final int triggerSeq;

  HomeAssistantState copyWith({
    bool? enabled,
    HomeAssistantStage? stage,
    int? triggerSeq,
  }) => HomeAssistantState(
    enabled: enabled ?? this.enabled,
    stage: stage ?? this.stage,
    triggerSeq: triggerSeq ?? this.triggerSeq,
  );
}

/// Persisted toggle & animation stage for the Home 3D assistant ("ナスカ").
/// Shared across all platforms; unlocked and dismissed via 5 rapid Home taps
/// or via the non-TV Office balloon ("お前を消す方法").
class HomeAssistantNotifier extends Notifier<HomeAssistantState> {
  static const storageKey = 'easter_egg_assistant_enabled';
  bool _dirty = false;

  @override
  HomeAssistantState build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty) return;
      if (raw == 'true' && state.stage == HomeAssistantStage.hidden) {
        state = HomeAssistantState(
          enabled: true,
          stage: HomeAssistantStage.entering,
          triggerSeq: state.triggerSeq + 1,
        );
      }
    });
    return const HomeAssistantState(
      enabled: false,
      stage: HomeAssistantStage.hidden,
      triggerSeq: 0,
    );
  }

  Future<void> toggleFromEasterEgg({bool autoDismissDialog = false}) async {
    switch (state.stage) {
      case HomeAssistantStage.hidden:
        await activate();
      case HomeAssistantStage.entering:
      case HomeAssistantStage.idle:
        if (autoDismissDialog) {
          startAutoDismiss();
        } else {
          startDismiss();
        }
      case HomeAssistantStage.dismissingAuto:
      case HomeAssistantStage.exiting:
        return;
    }
  }

  Future<void> activate() async {
    _dirty = true;
    state = HomeAssistantState(
      enabled: true,
      stage: HomeAssistantStage.entering,
      triggerSeq: state.triggerSeq + 1,
    );
    await ref.read(keyValueStoreProvider).write(storageKey, 'true');
  }

  void markEntered() {
    if (state.stage == HomeAssistantStage.entering) {
      state = state.copyWith(stage: HomeAssistantStage.idle);
    }
  }

  void startAutoDismiss() {
    if (state.stage == HomeAssistantStage.hidden ||
        state.stage == HomeAssistantStage.dismissingAuto ||
        state.stage == HomeAssistantStage.exiting) {
      return;
    }
    _dirty = true;
    state = HomeAssistantState(
      enabled: false,
      stage: HomeAssistantStage.dismissingAuto,
      triggerSeq: state.triggerSeq + 1,
    );
    unawaited(ref.read(keyValueStoreProvider).write(storageKey, 'false'));
  }

  void startDismiss() {
    if (state.stage == HomeAssistantStage.hidden ||
        state.stage == HomeAssistantStage.exiting) {
      return;
    }
    _dirty = true;
    state = HomeAssistantState(
      enabled: false,
      stage: HomeAssistantStage.exiting,
      triggerSeq: state.triggerSeq + 1,
    );
    unawaited(ref.read(keyValueStoreProvider).write(storageKey, 'false'));
  }

  void markExited() {
    if (state.stage == HomeAssistantStage.exiting) {
      state = state.copyWith(enabled: false, stage: HomeAssistantStage.hidden);
    }
  }
}

final homeAssistantProvider =
    NotifierProvider<HomeAssistantNotifier, HomeAssistantState>(
      HomeAssistantNotifier.new,
    );

/// Global UI presentation style:
/// - [AppUiStyle.classic]: default Material 3 UI (`GoogleSans` + `LINESeedJP`).
/// - [AppUiStyle.torne]: hidden torne-inspired UI (`LogoTypeGothic` + `KosugiMaru`
///   with torne layouts for Recorded Titles, EPG, and EPG Search).
enum AppUiStyle {
  classic,
  torne;

  bool get isClassic => this == AppUiStyle.classic;
  bool get isTorne => this == AppUiStyle.torne;
}

/// Persisted UI style Easter egg (`easter_egg_torne_ui_enabled`), defaulting
/// to [AppUiStyle.classic] and toggled by tapping/selecting the Settings tab
/// 5 times rapidly (mirroring the Home 5-tap trigger for ナスカ).
class AppUiStyleNotifier extends Notifier<AppUiStyle> {
  static const storageKey = 'easter_egg_torne_ui_enabled';
  bool _dirty = false;

  @override
  AppUiStyle build() {
    _dirty = false;
    setAppTorneTypography(false);
    ref.onDispose(() => setAppTorneTypography(false));
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      if (!ref.mounted || _dirty) return;
      if (raw == 'true') {
        setAppTorneTypography(true);
        state = AppUiStyle.torne;
      }
    });
    return AppUiStyle.classic;
  }

  Future<AppUiStyle> toggleFromEasterEgg() async {
    final next = state.isTorne ? AppUiStyle.classic : AppUiStyle.torne;
    await setStyle(next);
    return next;
  }

  Future<void> setStyle(AppUiStyle style) async {
    _dirty = true;
    setAppTorneTypography(style.isTorne);
    state = style;
    await ref
        .read(keyValueStoreProvider)
        .write(storageKey, style.isTorne ? 'true' : 'false');
  }
}

final appUiStyleProvider = NotifierProvider<AppUiStyleNotifier, AppUiStyle>(
  AppUiStyleNotifier.new,
);

/// Persisted player volume (`0.0..100.0`, defaults to `100.0`).
class PlayerVolumeNotifier extends Notifier<double> {
  static const _key = 'player_volume';
  bool _dirty = false;

  @override
  double build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final parsed = double.tryParse(raw);
      if (parsed == null) return;
      final clamped = parsed.clamp(0.0, 100.0).toDouble();
      if (clamped != state) {
        state = clamped;
      }
    });
    return 100.0;
  }

  Future<void> set(double volume) async {
    final clamped = volume.clamp(0.0, 100.0).toDouble();
    _dirty = true;
    state = clamped;
    await ref.read(keyValueStoreProvider).write(_key, clamped.toStringAsFixed(1));
  }
}

final playerVolumeProvider = NotifierProvider<PlayerVolumeNotifier, double>(
  PlayerVolumeNotifier.new,
);

/// Persisted player mute state (defaults to `false`).
class PlayerMutedNotifier extends Notifier<bool> {
  static const _key = 'player_muted';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return false;
  }

  Future<void> set(bool muted) async {
    _dirty = true;
    state = muted;
    await ref.read(keyValueStoreProvider).write(_key, '$muted');
  }
}

final playerMutedProvider = NotifierProvider<PlayerMutedNotifier, bool>(
  PlayerMutedNotifier.new,
);

/// Debug mode settings (plan 28): the master switch and the
/// enabled category set, persisted in the key-value store.
class DebugSettingsNotifier extends Notifier<DebugSettings> {
  static const _masterKey = 'debug_mode_enabled';
  static const _categoriesKey = 'debug_categories';
  static const _knownCategoriesKey = 'debug_categories_known';
  bool _dirty = false;

  @override
  DebugSettings build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final master = await store.read(_masterKey);
      if (!ref.mounted || _dirty) return;
      final categories = await store.read(_categoriesKey);
      if (!ref.mounted || _dirty) return;
      final knownCategories = await store.read(_knownCategoriesKey);
      if (!ref.mounted || _dirty) return;
      state = DebugSettings(
        master: master == 'true',
        categories: DebugSettings.decodeCategories(
          categories,
          knownRaw: knownCategories,
        ),
      );
      // Persist the migration so newly added switches default on once
      // while later explicit offs stay off across restarts.
      if (knownCategories != DebugSettings.encodeKnownCategories()) {
        await store.write(_categoriesKey, state.encodeCategories());
        await store.write(
          _knownCategoriesKey,
          DebugSettings.encodeKnownCategories(),
        );
      }
    });
    return const DebugSettings();
  }

  Future<void> setMaster(bool value) async {
    _dirty = true;
    state = state.copyWith(master: value);
    await ref.read(keyValueStoreProvider).write(_masterKey, '$value');
  }

  Future<void> setCategory(DiagCategory category, bool enabled) async {
    _dirty = true;
    final next = {...state.categories};
    if (enabled) {
      next.add(category);
    } else {
      next.remove(category);
    }
    state = state.copyWith(categories: next);
    final store = ref.read(keyValueStoreProvider);
    await store.write(_categoriesKey, state.encodeCategories());
    await store.write(
      _knownCategoriesKey,
      DebugSettings.encodeKnownCategories(),
    );
  }
}

final debugSettingsProvider =
    NotifierProvider<DebugSettingsNotifier, DebugSettings>(
      DebugSettingsNotifier.new,
    );

/// The app-wide diagnostics logger (plan 28). Reflects the current
/// debug settings on every record: master off, the category off,
/// or no store directory records nothing.
final diagLogProvider = Provider<DiagLog>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return const DiagLog.none();
  final sink = FileDebugLogSink(dir);
  return DiagLog((category, message) => sink.write(category, message), (
    category,
  ) {
    final settings = ref.read(debugSettingsProvider);
    return settings.master && settings.categories.contains(category);
  });
});

/// Always-on lightweight ring-buffered playback event log under
/// `<store>/debug_logs/playback_events.log` (active even when verbose debug
/// logging is off). Null in tests/headless contexts without a store directory.
final playbackEventRingLogProvider = Provider<PlaybackEventRingLog?>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return null;
  return PlaybackEventRingLog(dir);
});

/// Shares the recorded debug logs through the OS share sheet
/// (plan 46). Null when there is no store directory (tests /
/// headless contexts) — the settings screen then hides the share
/// action, like the log destination display.
final debugLogSharerProvider = Provider<DebugLogSharer?>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return null;
  return DebugLogSharer(storeDirectory: dir);
});

/// Opens the debug log folder in the desktop file manager
/// (plan 71) — the desktop counterpart of the share action
/// above. Null under the same conditions as
/// [debugLogSharerProvider]; the settings screen shows the
/// folder action on desktop instead of the share action.
final debugLogFolderOpenerProvider = Provider<DebugLogFolderOpener?>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return null;
  return DebugLogFolderOpener(storeDirectory: dir);
});

/// Opens URLs in the system browser (e.g. registered unit's nasneHOME).
final externalBrowserOpenerProvider = Provider<ExternalBrowserOpener>(
  (ref) => ExternalBrowserOpener(),
);

/// Exports recorded debug logs into `Downloads/tmhb-log/` on Android / Fire TV.
final debugLogDownloadsExporterProvider = Provider<DebugLogDownloadsExporter?>((
  ref,
) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null || !Platform.isAndroid) return null;
  return DebugLogDownloadsExporter(storeDirectory: dir);
});

/// Picks a file's bytes for the credential import (plan 84).
/// Unlike the log actions above this needs no store directory,
/// so it is always available.
final fileBytesPickerProvider = Provider<FileBytesPicker>(
  (ref) => FileBytesPicker(),
);

/// Android `Build.VERSION.SDK_INT` resolved at bootstrap (`null` on non-Android/tests).
final androidSdkIntProvider = Provider<int?>((ref) => null);

/// Whether the current device is an Android TV / Fire TV device, resolved at bootstrap.
final isAndroidTvProvider = Provider<bool>((ref) => false);

/// Platform launcher-icon switcher (Android phone/tablet & iOS/iPadOS only).
final appIconSwitcherProvider = Provider<AppIconSwitcher>((ref) {
  final isAndroidTv = ref.watch(isAndroidTvProvider);
  return MethodChannelAppIconSwitcher(isAndroidTv: isAndroidTv);
});

/// Selected launcher icon persisted under [storageKey].
///
/// The recorded choice is confirmed only after the platform accepts a switch,
/// so a rejected switch (e.g. under LiveContainer) keeps the previous choice.
/// On Android phone/tablet, startup inspects enabled aliases and repairs any
/// mismatch against the stored choice.
class AppIconChoiceNotifier extends Notifier<AppIconChoice> {
  static const storageKey = 'app_icon_choice';

  Future<void> _queue = Future<void>.value();
  Object? _restoreStore;

  DiagLog get _diag => ref.read(diagLogProvider);

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  AppIconChoice build() {
    final store = ref.watch(keyValueStoreProvider);
    if (!identical(_restoreStore, store)) {
      _restoreStore = store;
      unawaited(_enqueue(() => _restoreAndReconcile(store)));
    }
    return AppIconChoice.katte;
  }

  Future<void> _restoreAndReconcile(KeyValueStore store) async {
    final raw = await store.read(storageKey);
    if (!ref.mounted) return;
    final stored = AppIconChoice.fromId(raw);
    final switcher = ref.read(appIconSwitcherProvider);
    if (!switcher.supportsStartupReconcile) {
      state = stored;
      return;
    }

    _diag(
      DiagCategory.ui,
      'app icon reconcile: stored=${stored.id} '
      'raw=${raw == null ? 'absent' : 'present'}',
    );
    final platform = await switcher.currentState();
    if (!ref.mounted) return;
    if (platform == null) {
      state = stored;
      _diag(
        DiagCategory.ui,
        'app icon reconcile: platform state unknown; '
        'keeping stored=${stored.id}',
      );
      return;
    }

    final enabled = platform.enabledChoices;
    final enabledText = enabled.isEmpty
        ? 'none'
        : enabled.map((choice) => choice.id).join(',');
    if (platform.isExactly(stored)) {
      state = stored;
      _diag(DiagCategory.ui, 'app icon reconcile: ok enabled=$enabledText');
      return;
    }

    _diag(
      DiagCategory.ui,
      'app icon reconcile: mismatch enabled=$enabledText '
      'stored=${stored.id}; repairing',
    );
    final repaired = await switcher.apply(stored);
    if (!ref.mounted) return;
    if (repaired) {
      state = stored;
      await store.write(storageKey, stored.id);
      _diag(DiagCategory.ui, 'app icon reconcile: repaired to ${stored.id}');
      return;
    }

    if (enabled.length == 1) {
      final actual = enabled.single;
      state = actual;
      await store.write(storageKey, actual.id);
      _diag(
        DiagCategory.ui,
        'app icon reconcile: repair failed; synced to '
        'actual=${actual.id}',
      );
      return;
    }

    state = stored;
    _diag(
      DiagCategory.ui,
      'app icon reconcile: repair failed with '
      'enabled=$enabledText; keeping stored=${stored.id}',
    );
  }

  /// Applies [choice] through the platform switcher and confirms it in state
  /// and storage only when accepted; on failure, the previous choice remains.
  Future<bool> set(AppIconChoice choice) {
    return _enqueue(() async {
      final previous = state;
      final store = ref.read(keyValueStoreProvider);
      final switcher = ref.read(appIconSwitcherProvider);
      _diag(
        DiagCategory.ui,
        'app icon switch: start ${previous.id} -> ${choice.id} '
        'supported=${switcher.isSupported}',
      );
      if (!switcher.isSupported) {
        state = choice;
        await store.write(storageKey, choice.id);
        _diag(
          DiagCategory.ui,
          'app icon switch: recorded ${choice.id} on an unsupported platform',
        );
        return false;
      }

      final applied = await switcher.apply(choice);
      if (!ref.mounted) return applied;
      if (applied) {
        state = choice;
        await store.write(storageKey, choice.id);
        _diag(DiagCategory.ui, 'app icon switch: success ${choice.id}');
        return true;
      }

      _diag(
        DiagCategory.ui,
        'app icon switch: failed ${choice.id}; keeping ${previous.id}',
      );
      return false;
    });
  }
}

final appIconChoiceProvider =
    NotifierProvider<AppIconChoiceNotifier, AppIconChoice>(
      AppIconChoiceNotifier.new,
    );

/// Display unit style in Pro antenna monitor mode.
enum AntennaDisplayUnit { combined, tester, nasne }

/// Persisted toggle for Pro mode on the antenna reception check screen
/// (default `false` = simple mode).
class AntennaProModeNotifier extends Notifier<bool> {
  static const _key = 'antenna_pro_mode';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final parsed = raw == 'true';
      if (state != parsed) state = parsed;
    });
    return false;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, enabled ? 'true' : 'false');
  }
}

final antennaProModeProvider =
    NotifierProvider<AntennaProModeNotifier, bool>(AntennaProModeNotifier.new);

/// Persisted display unit mode for Pro antenna monitor mode.
class AntennaDisplayUnitNotifier extends Notifier<AntennaDisplayUnit> {
  static const _key = 'antenna_display_unit';
  bool _dirty = false;

  @override
  AntennaDisplayUnit build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      for (final unit in AntennaDisplayUnit.values) {
        if (unit.name == raw && state != unit) {
          state = unit;
          return;
        }
      }
    });
    return AntennaDisplayUnit.combined;
  }

  Future<void> set(AntennaDisplayUnit unit) async {
    _dirty = true;
    state = unit;
    await ref.read(keyValueStoreProvider).write(_key, unit.name);
  }
}

final antennaDisplayUnitProvider =
    NotifierProvider<AntennaDisplayUnitNotifier, AntennaDisplayUnit>(
      AntennaDisplayUnitNotifier.new,
    );

/// Supported auto-stop timer durations in minutes (`0` = continuous).
const List<int> antennaAutoStopMinutesOptions = [5, 15, 30, 0];

/// Persisted auto-stop duration in minutes for the antenna monitor screen.
class AntennaAutoStopMinutesNotifier extends Notifier<int> {
  static const _key = 'antenna_auto_stop_minutes';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final parsed = int.tryParse(raw);
      if (parsed != null &&
          antennaAutoStopMinutesOptions.contains(parsed) &&
          state != parsed) {
        state = parsed;
      }
    });
    return 5;
  }

  Future<void> set(int minutes) async {
    if (!antennaAutoStopMinutesOptions.contains(minutes)) return;
    _dirty = true;
    state = minutes;
    await ref.read(keyValueStoreProvider).write(_key, '$minutes');
  }
}

final antennaAutoStopMinutesProvider =
    NotifierProvider<AntennaAutoStopMinutesNotifier, int>(
      AntennaAutoStopMinutesNotifier.new,
    );

/// Platform helper for Fire TV (volume max, Tailscale, local file scan).
final fireTvHelperProvider = Provider<FireTvHelper>((ref) => FireTvHelper());

/// Whether Tailscale is installed on an Android TV device. Always `false` on
/// non-Android/non-TV platforms or when Tailscale is not installed.
final tailscaleInstalledProvider = FutureProvider<bool>((ref) async {
  final helper = ref.watch(fireTvHelperProvider);
  final uiMode = ref.watch(uiControlModeProvider);
  if (!helper.isAndroid || !uiMode.isTv) return false;
  return helper.isTailscaleInstalled();
});

/// Whether Tailscale appears installed on Android (mobile/TV) or iOS.
/// Used by the Settings "Tailscale を開く" tile (iOS always renders the tile
/// because `canOpenURL` can read false under sideload hosts).
final tailscaleAppInstalledProvider = FutureProvider<bool>((ref) async {
  final helper = ref.watch(fireTvHelperProvider);
  if (!helper.isAndroid && !helper.isIOS) return false;
  return helper.isTailscaleInstalled();
});

/// Signal counter incremented when the user manually launches Tailscale from
/// outside [TailscaleGuard] (e.g. the rail icon button), so returning to the app
/// waits for nasne reachability and resets stale connections.
class TailscaleLaunchSignalNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void notifyLaunched() => state++;
}

final tailscaleManualLaunchSignalProvider =
    NotifierProvider<TailscaleLaunchSignalNotifier, int>(
      TailscaleLaunchSignalNotifier.new,
    );

/// Cross-platform Picture-in-Picture / floating mini-window controller.
final pipControllerProvider = Provider<PipController>(
  (ref) => PipController(),
);

/// Cross-platform ARIB built-in chime sound player.
final aribSoundPlayerProvider = Provider<AribSoundPlayer>(
  (ref) => AribSoundPlayer(fireTvHelper: ref.watch(fireTvHelperProvider)),
);

/// Desktop fullscreen window controller (macOS / Windows).
final desktopWindowControllerProvider = Provider<DesktopWindowController>(
  (ref) => DesktopWindowController(),
);

final playbackEngineProvider = Provider<PlaybackEngine>(
  (ref) => DtcpPlaybackEngine(
    credentialStore: ref.watch(credentialStoreProvider),
    srmStore: ref.watch(srmStoreProvider),
    diag: ref.watch(diagLogProvider),
    traceLog: debugPrint,
    autoReconnect: true,
    akeConnectionFactory: (host, port) =>
        nativeAkeConnectionFactory(host, port, diag: ref.read(diagLogProvider)),
  ),
);

/// The per-device service bundle, assembled from a registration.
/// Control URLs come from [NasneDevice.direct] (the measured
/// fallback forms, plan 11.6) unless a described device is supplied.
class DeviceServices {
  const DeviceServices({
    required this.deviceInfo,
    required this.settings,
    required this.schedules,
    required this.titles,
    required this.metadata,
    required this.live,
    required this.playback,
  });

  final DeviceInfoService deviceInfo;
  final SettingsService settings;
  final ScheduleService schedules;
  final TitleCatalogService titles;
  final MetadataService metadata;
  final LiveCatalogService live;
  final PlaybackEngine playback;
}

DeviceServices assembleDeviceServices(
  RegisteredNasne reg, {
  NasneDevice? describedDevice,
  http.Client? client,
  KeyValueStore? epgCacheStore,
  KeyValueStore? srmKeyValueStore,
  CredentialStore? credentialStore,
  SrmStore? srmStore,
  DiagLog? diagLog,
  bool? autoReconnect,
}) {
  final device = describedDevice ?? NasneDevice.direct(reg.host);
  final plain = WebApiTransport(reg.host, client: client);
  final authed = WebApiTransport(
    reg.host,
    client: client,
    tokenProvider: reg.tokenProvider,
  );
  final soap = SoapTransport(client: client);
  final xsrs = device.controlUrl(SoapServices.scheduledRecording.serviceType);
  final cds = device.controlUrl(SoapServices.contentDirectory.serviceType);
  // X_PvrControl carries X_GetTitleInfo (chapters, plan
  // 112). Unlike the two services above it is not
  // load-bearing — a description without it simply has
  // no chapters — so it is passed through as nullable.
  final pvr = device.controlUrl(SoapServices.pvrControl.serviceType);
  if (xsrs == null || cds == null) {
    throw NasneError.validation(
      'providers',
      'device exposes no XSRS/ContentDirectory control URL',
    );
  }
  final metadata = CompositeMetadataService(
    dlna: DlnaMetadataService(soap: soap, controlUrl: cds),
    epg: WebApiEpgService(
      plain: plain,
      authed: authed,
      diag: diagLog ?? const DiagLog.none(),
      // Persistent guide accumulation (plan 23), backed by the
      // guide cache's own key-value store when one is wired.
      guideCache: epgCacheStore == null ? null : EpgGuideCache(epgCacheStore),
      cacheHost: reg.host,
    ),
  );
  return DeviceServices(
    deviceInfo: WebApiDeviceInfoService(plain),
    settings: WebApiSettingsService(authed),
    schedules: SoapScheduleService(
      soap: soap,
      controlUrl: xsrs,
      diagLog: diagLog,
    ),
    titles: SoapTitleCatalogService(
      soap: soap,
      xsrsControlUrl: xsrs,
      webApi: plain,
      metadata: metadata,
      pvrControlUrl: pvr,
    ),
    metadata: metadata,
    live: DlnaLiveCatalogService(metadata: metadata),
    playback: DtcpPlaybackEngine(
      credentialStore: credentialStore ?? SecureCredentialStore(),
      srmStore:
          srmStore ??
          KeyValueSrmStore(srmKeyValueStore ?? InMemoryKeyValueStore()),
      diag: diagLog ?? const DiagLog.none(),
      traceLog: debugPrint,
      autoReconnect: autoReconnect ?? true,
      akeConnectionFactory: (host, port) => nativeAkeConnectionFactory(
        host,
        port,
        diag: diagLog ?? const DiagLog.none(),
      ),
    ),
  );
}

final deviceServicesProvider = Provider.family<DeviceServices, RegisteredNasne>(
  (ref, reg) => assembleDeviceServices(
    reg,
    client: ref.watch(httpClientProvider),
    epgCacheStore: ref.watch(epgGuideCacheStoreProvider),
    srmKeyValueStore: ref.watch(srmKeyValueStoreProvider),
    credentialStore: ref.watch(credentialStoreProvider),
    srmStore: ref.watch(srmStoreProvider),
    diagLog: ref.watch(diagLogProvider),
  ),
);

/// Per-device remembered recording destination ('HDD' / 'USBHDD') (plan 191).
class RecordDestinationMemoryNotifier extends Notifier<Map<String, String>> {
  static const _key = 'record_destinations';
  bool _dirty = false;

  @override
  Map<String, String> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final restored = parseRecordDestinationMemory(raw);
      if (restored.isNotEmpty) state = restored;
    });
    return const {};
  }

  Future<void> remember(RegisteredNasne reg, String destinationId) async {
    if (!isRecordDestinationId(destinationId)) return;
    final key = nasneDisplayNameKey(reg);
    if (state[key] == destinationId) return;
    final next = {...state, key: destinationId};
    _dirty = true;
    state = Map.unmodifiable(next);
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeRecordDestinationMemory(next));
  }
}

final recordDestinationMemoryProvider =
    NotifierProvider<RecordDestinationMemoryNotifier, Map<String, String>>(
      RecordDestinationMemoryNotifier.new,
    );

/// State of おまかせ録画 rules; preserves corrupt stored values until explicit save.
class AutoRecordRulesState {
  const AutoRecordRulesState({required this.rules, this.corrupt = false});

  final List<AutoRecordRule> rules;
  final bool corrupt;
}

class AutoRecordRulesNotifier extends Notifier<AutoRecordRulesState> {
  static const _key = 'auto_record_rules';
  bool _dirty = false;

  @override
  AutoRecordRulesState build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final parsed = tryParseAutoRecordRules(raw);
      if (parsed == null) {
        state = const AutoRecordRulesState(rules: [], corrupt: true);
      } else if (parsed.isNotEmpty) {
        state = AutoRecordRulesState(rules: parsed);
      }
    });
    return const AutoRecordRulesState(rules: []);
  }

  Future<void> save(List<AutoRecordRule> rules) async {
    _dirty = true;
    state = AutoRecordRulesState(rules: List.unmodifiable(rules));
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeAutoRecordRules(rules));
    ref.read(diagLogProvider)(
      DiagCategory.autoRecord,
      'rules saved: count=${rules.length}',
    );
  }
}

final autoRecordRulesProvider =
    NotifierProvider<AutoRecordRulesNotifier, AutoRecordRulesState>(
      AutoRecordRulesNotifier.new,
    );

/// Persisted consumed-once map (ruleId -> eventKey) for おまかせ録画.
class AutoRecordConsumedNotifier extends Notifier<Map<String, String>> {
  static const _key = 'auto_record_consumed_once';
  bool _dirty = false;

  @override
  Map<String, String> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final restored = parseAutoRecordConsumed(raw);
      if (restored.isNotEmpty) state = restored;
    });
    return const {};
  }

  Future<void> replaceAll(Map<String, String> consumed) async {
    _dirty = true;
    state = Map.unmodifiable(consumed);
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeAutoRecordConsumed(consumed));
  }
}

final autoRecordConsumedProvider =
    NotifierProvider<AutoRecordConsumedNotifier, Map<String, String>>(
      AutoRecordConsumedNotifier.new,
    );

/// Session-only last result of an おまかせ録画 check run.
class AutoRecordLastResultNotifier extends Notifier<AutoRecordRunResult?> {
  @override
  AutoRecordRunResult? build() => null;

  void set(AutoRecordRunResult result) => state = result;
}

final autoRecordLastResultProvider =
    NotifierProvider<AutoRecordLastResultNotifier, AutoRecordRunResult?>(
      AutoRecordLastResultNotifier.new,
    );
