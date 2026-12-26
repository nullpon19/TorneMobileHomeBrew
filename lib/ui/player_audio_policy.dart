/// Live audio startup policy (fork import: tak's torne mobile HB KAI):
/// 1) Hold transient per-packet `"Error decoding audio."` errors at live start
///    for up to 12 seconds so playback can prove itself healthy instead of
///    failing immediately.
/// 2) Shorten OpenSL / mpv audio buffer only on Android 9 (API 28) handheld
///    live playback.
library;

const Duration liveAudioStartupRecoveryWindow = Duration(seconds: 12);

bool isLiveAudioPacketError(String error) {
  final normalized = error.trim();
  return normalized == 'Error decoding audio.' ||
      normalized == 'Error decoding audio';
}

enum LiveAudioStartupDecision { notApplicable, hold, surface }

class LiveAudioStartupRecovery {
  LiveAudioStartupRecovery({this.window = liveAudioStartupRecoveryWindow});

  final Duration window;

  DateTime? _firstHeldAt;
  bool _finished = false;

  bool get pending => _firstHeldAt != null && !_finished;

  LiveAudioStartupDecision onError(
    String error, {
    required bool live,
    required bool alreadyPlaying,
    required DateTime now,
  }) {
    if (!live || alreadyPlaying || !isLiveAudioPacketError(error)) {
      return LiveAudioStartupDecision.notApplicable;
    }
    if (_finished) return LiveAudioStartupDecision.surface;
    _firstHeldAt ??= now;
    if (now.difference(_firstHeldAt!) >= window) {
      _finished = true;
      return LiveAudioStartupDecision.surface;
    }
    return LiveAudioStartupDecision.hold;
  }

  bool onPlaybackStarted() {
    final wasPending = pending;
    _finished = true;
    return wasPending;
  }

  bool onWindowExpired() {
    if (!pending) return false;
    _finished = true;
    return true;
  }

  void reset() {
    _firstHeldAt = null;
    _finished = false;
  }
}

Map<String, String> android9LiveAudioOptions({
  required bool isAndroid,
  required bool live,
  required bool tvVariant,
  required int? androidSdkInt,
}) => isAndroid && live && !tvVariant && androidSdkInt == 28
    ? const {'opensles-buffer-size-in-ms': '72', 'audio-buffer': '0.08'}
    : const {};
