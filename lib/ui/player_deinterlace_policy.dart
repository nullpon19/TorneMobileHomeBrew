/// Deinterlace mode policy (plan 187): maps viewer preference (`off` / `auto`
/// / `on`) to mpv's portable `deinterlace` property (`no` / `auto` / `yes`).
library;

enum DeinterlaceMode {
  off,
  auto,
  on;

  String get shortLabel => switch (this) {
    DeinterlaceMode.off => 'しない',
    DeinterlaceMode.auto => '自動',
    DeinterlaceMode.on => '常時オン',
  };

  String get description => switch (this) {
    DeinterlaceMode.off => 'インターレース解除を行いません。従来どおりの表示です。',
    DeinterlaceMode.auto =>
      'インターレース映像のときだけ解除します。'
          'モバイル画質のようなプログレッシブ映像には適用されません。',
    DeinterlaceMode.on =>
      '映像の形式にかかわらず常に解除します。'
          '「自動」で効かない映像向けです。プログレッシブ映像も処理するため、'
          '端末によっては動作が重くなります。',
  };
}

DeinterlaceMode parseDeinterlaceMode(String? raw) {
  for (final mode in DeinterlaceMode.values) {
    if (mode.name == raw) return mode;
  }
  return DeinterlaceMode.auto;
}

String deinterlacePropertyFor(DeinterlaceMode mode) => switch (mode) {
  DeinterlaceMode.off => 'no',
  DeinterlaceMode.auto => 'auto',
  DeinterlaceMode.on => 'yes',
};
