/// Home screen 3D assistant overlay ("ナスカ") with automatic bottom avoidance,
/// "ナス" speech bubbles, TV focus-transparency, and classic Office assistant
/// "お前を消す方法" dialog on touch/desktop platforms.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'home_assistant_3d.dart';
import 'multi_nasne_policy.dart';

const String nasukaDismissQuery = 'お前を消す方法';

/// Vivid tornef-inspired blue used to highlight quoted programme titles inside
/// Nasuka's speech balloon.
const Color nasukaProgramHighlightColor = Color(0xFF0B5ED7);

String _clipNasukaTitle(String raw, {int maxLen = 15}) {
  final cleaned = raw
      .replaceAll(
        RegExp(
          r'[\[［【](?:字|デ|二|多|解|新|終|再|初|無|料|Ｓ|S|Ｈ|H|Ｎ|N|吹|双|手|映|生|前|後|天|交|販)[\]］】]',
        ),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final base = cleaned.isEmpty ? raw.trim() : cleaned;
  return base.length > maxLen ? '${base.substring(0, maxLen)}…' : base;
}

/// Builds styled [TextSpan] segments for the first [visibleChars] runes of
/// [text], highlighting quoted programme titles (`「...」`) in crisp blue even
/// mid-typewriter before the closing `」` has been revealed.
List<InlineSpan> buildNasukaSpeechSpans(
  String text, {
  required int visibleChars,
  required TextStyle baseStyle,
  Color programColor = nasukaProgramHighlightColor,
}) {
  final runes = text.runes.toList(growable: false);
  final limit = visibleChars.clamp(0, runes.length);
  if (limit <= 0) return const <InlineSpan>[];

  final shown = String.fromCharCodes(runes.sublist(0, limit));
  final programStyle = baseStyle.copyWith(
    color: programColor,
    fontWeight: FontWeight.w700,
  );
  final spans = <InlineSpan>[];
  final buf = StringBuffer();
  var inQuote = false;

  void flush() {
    if (buf.isEmpty) return;
    spans.add(
      TextSpan(
        text: buf.toString(),
        style: inQuote ? programStyle : baseStyle,
      ),
    );
    buf.clear();
  }

  for (final code in shown.runes) {
    final ch = String.fromCharCode(code);
    if (ch == '「' && !inQuote) {
      flush();
      inQuote = true;
      buf.write(ch);
    } else if (ch == '」' && inQuote) {
      buf.write(ch);
      flush();
      inQuote = false;
    } else {
      buf.write(ch);
    }
  }
  flush();
  return spans;
}

String? _nasukaTopicKey(String rawTitle, String? genre) {
  final t = '${rawTitle.toLowerCase()} ${(genre ?? '').toLowerCase()}';
  if (t.contains('推理') ||
      t.contains('探偵') ||
      t.contains('サスペンス') ||
      t.contains('ミステリー') ||
      t.contains('事件') ||
      t.contains('刑事') ||
      t.contains('科捜研') ||
      t.contains('相棒')) {
    return 'mystery';
  }
  if (t.contains('sf') ||
      t.contains('未来') ||
      t.contains('宇宙') ||
      t.contains('ロボット') ||
      t.contains('サイエンス') ||
      t.contains('科学')) {
    return 'scifi';
  }
  if (t.contains('アニメ') || t.contains('anime') || t.contains('特撮') || t.contains('ヒーロー')) {
    return 'anime';
  }
  if (t.contains('映画') || t.contains('シネマ') || t.contains('ロードショー') || t.contains('劇場版')) {
    return 'movie';
  }
  if (t.contains('スポーツ') ||
      t.contains('野球') ||
      t.contains('サッカー') ||
      t.contains('バスケ') ||
      t.contains('ラグビー') ||
      t.contains('相撲') ||
      t.contains('ゴルフ') ||
      t.contains('テニス') ||
      t.contains('駅伝') ||
      t.contains('フィギュア') ||
      t.contains('試合')) {
    return 'sports';
  }
  if (t.contains('グルメ') ||
      t.contains('料理') ||
      t.contains('めし') ||
      t.contains('飯') ||
      t.contains('ラーメン') ||
      t.contains('スイーツ') ||
      t.contains('食堂') ||
      t.contains('クッキング')) {
    return 'gourmet';
  }
  if (t.contains('旅') ||
      t.contains('散歩') ||
      t.contains('さんぽ') ||
      t.contains('鉄道') ||
      t.contains('電車') ||
      t.contains('バス旅') ||
      t.contains('温泉')) {
    return 'travel';
  }
  if (t.contains('音楽') ||
      t.contains('ライブ') ||
      t.contains('ミュージック') ||
      t.contains('歌') ||
      t.contains('コンサート') ||
      t.contains('フェス')) {
    return 'music';
  }
  if (t.contains('歴史') ||
      t.contains('大河') ||
      t.contains('時代劇') ||
      t.contains('戦国') ||
      t.contains('幕末') ||
      t.contains('忍者')) {
    return 'history';
  }
  if (t.contains('ドラマ')) return 'drama';
  if (t.contains('ドキュメンタリー') ||
      t.contains('密着') ||
      t.contains('特集') ||
      t.contains('教養') ||
      t.contains('美術') ||
      t.contains('クラシック')) {
    return 'documentary';
  }
  if (t.contains('ゲーム') || t.contains('eスポーツ') || t.contains('対局') || t.contains('将棋') || t.contains('囲碁')) {
    return 'game';
  }
  if (t.contains('ニュース') || t.contains('報道') || t.contains('ワイド') || t.contains('天気')) {
    return 'news';
  }
  if (t.contains('動物') ||
      t.contains('ねこ') ||
      t.contains('いぬ') ||
      t.contains('猫') ||
      t.contains('犬') ||
      t.contains('自然') ||
      t.contains('どうぶつ')) {
    return 'animal';
  }
  if (t.contains('バラエティ') || t.contains('お笑い') || t.contains('クイズ') || t.contains('コント')) {
    return 'variety';
  }
  return null;
}

String? _nasukaTopicKeyFromEpgGenre(EpgEvent ev) {
  final byText = _nasukaTopicKey(ev.title ?? '', ev.shortText);
  if (byText != null) return byText;
  return switch (ev.genreLevel1) {
    0x0 => 'news',
    0x1 => 'sports',
    0x3 => 'drama',
    0x4 => 'music',
    0x5 => 'variety',
    0x6 => 'movie',
    0x7 => 'anime',
    0x8 => 'documentary',
    _ => null,
  };
}

String? _nasukaTopicQuip(
  String rawTitle,
  String? genre, {
  required bool isSchedule,
  int seed = 0,
}) {
  final topic = _nasukaTopicKey(rawTitle, genre);
  if (topic == null) return null;
  final clipped = _clipNasukaTitle(rawTitle);
  final variants = switch (topic) {
    'mystery' => isSchedule
        ? [
            '「$clipped」を予約してるんナスね！真実はいつもひとつ…名探偵ナスカにおまかせナス！',
            '推理モノの「$clipped」予約中ナスな！メガネがキラッと光っちゃうナス〜♪',
          ]
        : [
            '録画の「$clipped」、犯人が気になりすぎるナス…！オイラといっしょに推理するナス！',
            '「$clipped」のトリック、もう解けたナスか？名探偵モード発動ナス〜♪',
          ],
    'scifi' => isSchedule
        ? [
            '「$clipped」予約ばっちりナスね♪ 未来のひみつ道具みたいなワクワク感ナス〜！',
            '「$clipped」が楽しみナス！プロペラ回して未来へ飛んでいきたいナスよ〜♪',
          ]
        : [
            '「$clipped」の録画発見ナス！ポケットから飛び出すくらい夢がいっぱいナスね〜♪',
            '「$clipped」を観て未来に思いをはせるのも最高ナスよ〜！',
          ],
    'anime' => isSchedule
        ? [
            'アニメの「$clipped」予約してるんナスね♪ オイラもいっしょに観たいナス〜！',
            '「$clipped」の放送待ちきれないナス！変身マントなびかせて正座待機ナスよ〜！',
            '「$clipped」予約バッチリナスね！ネタバレ回避してリアルタイム級で楽しむナス♪',
          ]
        : [
            '「$clipped」の録画発見ナス！アニメタイム最高ナスよね〜♪',
            '録画の「$clipped」、おやつ片手にじっくり堪能するナスよ〜！',
            '「$clipped」が観られるのを待ってるナス♪ 続きが気になりすぎるナス！',
          ],
    'movie' => isSchedule
        ? [
            '映画「$clipped」の予約ナスね！ポップコーン山盛り用意して待つナスよ〜♪',
            '「$clipped」を録っておけば、おうちがいつでも映画館ナスね〜！',
          ]
        : [
            '録画してる映画「$clipped」、休日にじっくり観るのも素敵ナスね〜！',
            '部屋をちょっと暗くして「$clipped」を観ると臨場感バツグンナスよ♪',
          ],
    'sports' => isSchedule
        ? [
            '「$clipped」の予約ナスね！オイラも応援フラッグ振って全力応援するナス！',
            '「$clipped」の熱い戦い、見逃さないように予約ばっちりナスな〜♪',
          ]
        : [
            '「$clipped」の名勝負、もうチェックしたナスか？ワクワクするナスね〜♪',
            '「$clipped」のスーパープレイ、何回でもリピートしたくなるナスよ！',
          ],
    'gourmet' => isSchedule
        ? [
            '「$clipped」予約してるナス〜！観てたらおなかすいちゃいそうナス…♪',
            'コック帽かぶって「$clipped」の放送を待機中ナス！絶対おいしいやつナスよ〜！',
          ]
        : [
            '「$clipped」っておいしそうナス〜！夜中に観ると飯テロ注意ナスよ！',
            '録画の「$clipped」を観て、今夜のごはんを決めるのも楽しいナスね〜♪',
          ],
    'travel' => isSchedule
        ? [
            '「$clipped」予約中ナスね♪ おうちにいながら旅行気分を満喫できるナス〜！',
            '「$clipped」の景色、きっと素敵ナスよ！オイラも一緒に旅したいナス〜！',
          ]
        : [
            '「$clipped」を観てのんびり旅気分にひたるのも最高ナスよね〜♪',
            '録画の「$clipped」、いつか行ってみたいスポットが見つかりそうナス！',
          ],
    'music' => isSchedule
        ? [
            '「$clipped」予約ばっちりナスね♪ ヘッドホン着けてノリノリで待つナス〜！',
            '「$clipped」のライブ感、最高そうナス！オイラもリズム刻んじゃうナス♪',
          ]
        : [
            '「$clipped」の録画あるナスよ！リズムに合わせてぷかぷかするナス〜♪',
            '作業用BGMがわりに「$clipped」を流すのもご機嫌ナスね〜！',
          ],
    'history' => isSchedule
        ? [
            '「$clipped」予約してるんナスね！ハチマキ締めて歴史のロマンを感じるナス〜！',
            '「$clipped」は渋くてカッコいいチョイスナスな〜！放送が楽しみナス♪',
          ]
        : [
            '録画の「$clipped」、じっくり観ると学びがいっぱいナスよね〜！',
            '「$clipped」の時代ロマン、ニンジャ気分でこっそり観賞するナスよ！',
          ],
    'drama' => isSchedule
        ? [
            'ドラマ「$clipped」の予約ナスね！次回予告だけでソワソワするナス〜！',
            '「$clipped」しっかり予約済みナス！展開が気になりすぎるナスね〜♪',
          ]
        : [
            'ドラマ「$clipped」が待ってるナスよ〜！ハンカチ用意して観るナスか？♪',
            '録画の「$clipped」、一気見したら止まらなくなっちゃいそうナス！',
          ],
    'documentary' => isSchedule
        ? [
            '「$clipped」を予約するなんて通ナスね〜！知的好奇心がくすぐられるナス♪',
            '「$clipped」予約ばっちりナス！新しい発見がいっぱいありそうナスよ〜！',
          ]
        : [
            '録画の「$clipped」、コーヒー片手にゆったり観ると最高ナスね〜♪',
            '「$clipped」みたいな深い番組って、観終わったあとも余韻が残るナス！',
          ],
    'game' => isSchedule
        ? [
            '「$clipped」の予約ナスね！アツい一手から目が離せないナス〜！',
            '「$clipped」予約中ナス♪ どっちが勝つかオイラもワクワクするナス！',
          ]
        : [
            '「$clipped」の録画、名シーンをスローで見返すのも楽しいナスよ〜！',
            '録画の「$clipped」を観ると、自分でも遊びたくなっちゃうナスね♪',
          ],
    'news' => isSchedule
        ? [
            '「$clipped」もしっかり予約してるんナスね！情報通でえらいナス〜♪',
            '「$clipped」で最新トピックを逃さずキャッチナスね！さっすがナス〜！',
          ]
        : [
            '「$clipped」で最新チェックナスね！倍速再生でサクッと確認も便利ナスよ♪',
            '「$clipped」をチェックして今日も物知りパワーアップナス〜♪',
          ],
    'animal' => isSchedule
        ? [
            '「$clipped」予約してるんナスね♪ オイラみたいなカワイイ子も出るナスか〜？',
            'もふもふ癒やしの「$clipped」予約済みナスね！心がほっこりするナス〜♪',
          ]
        : [
            '「$clipped」観て癒やされるのもいいナスよね〜♪ オイラもモフられたいナス！',
            '疲れた日は「$clipped」の動物たちにたっぷり癒やされるナスよ〜♪',
          ],
    'variety' => isSchedule
        ? [
            '「$clipped」予約中ナスね！いっぱい笑って元気チャージするナスよ〜♪',
            '「$clipped」は絶対おもしろいやつナス！家族みんなで笑うのもいいナスね〜♪',
          ]
        : [
            '疲れたときは「$clipped」観て笑うのがいちばんナス〜♪',
            '録画の「$clipped」でひと笑いしてリフレッシュするナスよ〜！',
          ],
    _ => null,
  };
  if (variants == null || variants.isEmpty) return null;
  return variants[seed.abs() % variants.length];
}

/// Builds a varied entrance greeting when Nasuka first splashes onto Home.
String buildNasukaEntryGreeting({
  DateTime? now,
  List<RecordSchedule>? schedules,
  List<RecordedTitle>? titles,
  List<EpgGuide>? epgGuides,
  int seed = 0,
}) {
  final current = now ?? DateTime.now();
  final pool = <String>[];

  // Dynamic context-aware greetings
  if (schedules != null && schedules.isNotEmpty) {
    final upcoming = schedules
        .where((s) => s.start.isAfter(current))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    if (upcoming.isNotEmpty) {
      final firstTitle = upcoming.first.title?.trim();
      if (firstTitle != null && firstTitle.isNotEmpty) {
        final clipped = _clipNasukaTitle(firstTitle);
        final diffMin = upcoming.first.start.difference(current).inMinutes;
        if (diffMin <= 90) {
          pool.add('ざっぱーん！もうすぐ「$clipped」の録画時間ナスよ！スタンバイOKナスか〜？');
        } else {
          pool.add('お待たせナス！次の予約「$clipped」もオイラが見守ってるナスよ〜♪');
        }
      }
    }
  }
  if (titles != null && titles.isNotEmpty) {
    final unwatched = titles
        .where((t) => !t.recordingFlag && (t.newFlag || t.lastPlaybackTime == null))
        .toList();
    if (unwatched.isNotEmpty) {
      final sample = unwatched[seed.abs() % unwatched.length];
      final clipped = _clipNasukaTitle(sample.title);
      pool.add('ざっぱーん！未視聴の「$clipped」がキミを待ってるナスよ〜♪');
      pool.add('登場ナス！今日は「$clipped」あたりから観ちゃうナスか〜？♪');
    }
  }
  if (epgGuides != null && epgGuides.isNotEmpty) {
    final futureEvents = <EpgEvent>[
      for (final g in epgGuides)
        for (final s in g.services)
          for (final e in s.events)
            if (e.start.isAfter(current) &&
                e.start.isBefore(current.add(const Duration(hours: 24))) &&
                (e.title ?? '').trim().isNotEmpty)
              e,
    ];
    if (futureEvents.isNotEmpty) {
      final pick = futureEvents[seed.abs() % futureEvents.length];
      final clipped = _clipNasukaTitle(pick.title ?? '');
      pool.add('ざっぱーん！番組表で見つけた「$clipped」、ちょっと気になってるナス〜♪');
    }
  }

  // Time-of-day greetings
  final h = current.hour;
  if (h >= 5 && h < 8) {
    pool.addAll(const [
      'ふわぁ…ざっぱーん！早起きえらいナス〜！今日もいい一日ナスよ♪',
      'おはようナス！朝イチのテレビチェック、オイラもお手伝いするナス〜！',
    ]);
  } else if (h >= 8 && h < 11) {
    pool.addAll(const [
      'ざっぱーん！おはようナス♪ 今日もすてきな番組と出会うナスよ〜！',
      'シャキーンと登場ナス！朝のニュースも録画チェックもおまかせナス♪',
    ]);
  } else if (h >= 11 && h < 15) {
    pool.addAll(const [
      'ざっぱーん！こんにちはナス♪ お昼休みの息抜きテレビタイムナスか〜？',
      'ぽかぽか登場ナス！午後の予定の前に予約チェックしちゃうナスよ〜♪',
    ]);
  } else if (h >= 15 && h < 18) {
    pool.addAll(const [
      'おやつの時間にざっぱーん！こんにちはナス〜♪ 今夜の番組探すナスか？',
      '夕方パトロール開始ナス！ゴールデンタイムの予約はばっちりナスか〜？',
    ]);
  } else if (h >= 18 && h < 23) {
    pool.addAll(const [
      'ざっぱーん！こんばんはナス♪ 今日もおつかれさまナス〜！',
      '夜のテレビタイムに参上ナス！今夜はどんな番組を楽しむナスか〜？♪',
      'おかえりナス〜！のんびり録画を観て疲れをふきとばすナスよ♪',
    ]);
  } else {
    pool.addAll(const [
      'こっそりざっぱーん…！深夜の秘密基地タイム、オイラも起きてるナスよ♪',
      '夜更かし仲間発見ナス！深夜番組ってなんであんなに面白いんナスかね〜♪',
    ]);
  }

  // Weekday & season greetings
  if (current.weekday == DateTime.friday && h >= 17) {
    pool.add('ハッピー花金ざっぱーん！週末の録画タイムが待ちきれないナス〜♪');
  } else if (current.weekday == DateTime.saturday ||
      current.weekday == DateTime.sunday) {
    pool.add('休日のんびり登場ナス〜♪ たまった録画を一気見するチャンスナスよ！');
  } else if (current.weekday == DateTime.monday && h < 12) {
    pool.add('月曜も元気にざっぱーん！今週も好きな番組を力にして乗り切るナスよ♪');
  }

  final m = current.month;
  if (m == 12 && current.day >= 20) {
    pool.add('年末特番ラッシュにざっぱーん！HDDの空き容量チェックが勝負ナスよ〜♪');
  } else if (m == 1 && current.day <= 7) {
    pool.add('あけおめざっぱーん！今年も楽しいテレビライフを一緒に満喫するナス〜♪');
  } else if (m >= 3 && m <= 5) {
    pool.add('春風みたいにざっぱーん！新番組のチェックはもう済んだナスか〜？♪');
  } else if (m >= 6 && m <= 8) {
    pool.add('夏だ水しぶきだざっぱーん！涼しいお部屋でテレビ鑑賞さいこうナス〜♪');
  } else if (m >= 9 && m <= 11) {
    pool.add('秋の夜長にざっぱーん！じっくり映画やドラマを観る季節ナスね〜♪');
  } else {
    pool.add('さむい日もあったかざっぱーん！ぬくぬくしながらテレビ観るナスよ〜♪');
  }

  // Classic fun splash greetings
  pool.addAll(const [
    'ざっぱーん！オイラはナスカナス！よろしくナス〜！',
    'ぽよんっと登場ナス！今日もキミのテレビライフを応援するナスよ♪',
    'よっ、呼んだナスか？呼ばれてなくても泳いで来ちゃったナス〜！',
    '浮き輪から華麗にジャーンプ！ナスカただいま参上ナス〜♪',
    'ぷかぷか登場ナス！なにか面白い番組あったら教えてほしいナスよ〜！',
    'シャキッと登場ナス！つつくと色んな仕草を披露しちゃうかもナス…♪',
    'ばしゃーん！水しぶきは画面の内側だから拭かなくて大丈夫ナスよ〜！',
    'やっほーナス！今日も nasne はご機嫌にスタンバイ中ナス♪',
    'くるっと回転して登場ナス！今日の気分に合う番組を一緒に探すナスよ〜！',
  ]);

  return pool[seed.abs() % pool.length];
}

/// Builds a cute tornef-inspired Nasuka line ending in "ナス" using already-cached
/// Home / schedule / recorded-title / EPG data (zero extra network requests).
String buildNasukaComment({
  DateTime? now,
  List<HddDetail>? hdds,
  LiveStatus? liveStatus,
  List<RecNgItem>? recNg,
  Set<String> dismissedRecNgKeys = const {},
  RegisteredNasne? reg,
  List<RecordSchedule>? schedules,
  List<RecordedTitle>? titles,
  List<EpgGuide>? epgGuides,
  int nasneCount = 1,
  int seed = 0,
}) {
  final current = now ?? DateTime.now();
  final pool = <String>[];

  // 1) HDD capacity lines (keep index 0 contract for low-HDD test!)
  if (hdds != null) {
    for (final d in hdds) {
      final info = d.info;
      if (info == null || info.totalBytes <= 0) continue;
      final freeRatio = info.freeBytes / info.totalBytes;
      final freeGb = (info.freeBytes / (1024 * 1024 * 1024)).round();
      if (freeRatio < 0.15) {
        pool.addAll([
          'HDD の空きがピンチナス！そろそろ整理するナスよ…',
          'HDD がパンパン気味ナス…！大事な番組の前に整理してあげるナスよ〜',
          '残り容量が赤信号ナス！そろそろお掃除タイムナスね〜！',
          'HDD の残りが約 ${freeGb}GB ナス！大作特番の前に空きを作っておくナスよ！',
          'うわっ、HDD がもうギュウギュウナス！観終わった番組を断捨離するナス〜！',
        ]);
      } else if (freeRatio < 0.50) {
        pool.addAll([
          'HDD がいい感じににぎやかになってきたナス〜♪ 録画消化も楽しむナス！',
          '録りためた番組、そろそろ一気見するチャンスナスよ〜♪',
          'HDD の空きは残り約 ${freeGb}GB ナス！まだまだ観たい番組がいっぱいナスね♪',
          '録画コレクションが充実してきたナス〜！観終わったぶんの整理もぼちぼちナスね♪',
        ]);
      } else {
        pool.addAll([
          'HDD の空き、まだまだ余裕ナス！録りまくるナス〜♪',
          'HDD が広々してるナス〜！気になる番組はどんどん予約しちゃおナス！',
          '空き容量たっぷりナス！映画も連ドラもドンと来いナス〜♪',
          '空き容量が約 ${freeGb}GB もあるナス！広々プールみたいで気持ちいいナス〜♪',
        ]);
      }
      break;
    }
  }

  // 2) Rec-NG lines (keep first item contract for RecNg test!)
  if (recNg != null && reg != null) {
    final visibleNg = recNg
        .where((item) => !dismissedRecNgKeys.contains(recNgDismissKey(reg, item)))
        .toList();
    if (visibleNg.isNotEmpty) {
      final count = visibleNg.length;
      pool.addAll([
        '録画失敗が $count 件あるみたいナス…確認しておくナス！',
        'おっと、録画失敗が $count 件見つかったナス！チェックしてあげるナスよ！',
        '録画できなかった番組が $count 件あるナス…次こそバッチリ録るナス！',
      ]);
      final ngSample = visibleNg[seed.abs() % visibleNg.length];
      final ngTitle = ngSample.title?.trim();
      if (ngTitle != null && ngTitle.isNotEmpty) {
        final clipped = _clipNasukaTitle(ngTitle);
        pool.add('「$clipped」が録画失敗してたみたいナス…再放送がないか番組表で探すナスよ！');
      }
    }
  }

  // Collect future EPG events from already-cached guides (zero extra traffic).
  final reservedNormTitles = <String>{
    if (schedules != null)
      for (final s in schedules)
        if (s.title != null && s.title!.trim().isNotEmpty)
          _clipNasukaTitle(s.title!, maxLen: 24).toLowerCase(),
  };
  final futureEpg = <EpgEvent>[];
  if (epgGuides != null && epgGuides.isNotEmpty) {
    final seenTitles = <String>{};
    for (final g in epgGuides) {
      for (final svc in g.services) {
        for (final ev in svc.events) {
          if (!ev.start.isAfter(current)) continue;
          if (ev.start.isAfter(current.add(const Duration(days: 3)))) continue;
          final rawEvTitle = (ev.title ?? '').trim();
          if (rawEvTitle.isEmpty) continue;
          final norm = _clipNasukaTitle(rawEvTitle, maxLen: 24).toLowerCase();
          if (norm.isEmpty ||
              reservedNormTitles.contains(norm) ||
              !seenTitles.add(norm)) {
            continue;
          }
          futureEpg.add(ev);
        }
      }
    }
  }

  EpgEvent? pickEpgRecommendation({String? preferTopic, required int salt}) {
    if (futureEpg.isEmpty) return null;
    if (preferTopic != null) {
      final sameTopic = futureEpg
          .where((e) => _nasukaTopicKeyFromEpgGenre(e) == preferTopic)
          .toList();
      if (sameTopic.isNotEmpty) {
        return sameTopic[salt.abs() % sameTopic.length];
      }
    }
    return futureEpg[salt.abs() % futureEpg.length];
  }

  // 3) Schedules + cross-recommendations
  final upcomingSchedules = <RecordSchedule>[];
  if (schedules != null && schedules.isNotEmpty) {
    upcomingSchedules.addAll(
      schedules.where((s) => s.start.isAfter(current)),
    );
    upcomingSchedules.sort((a, b) => a.start.compareTo(b.start));

    if (upcomingSchedules.isNotEmpty) {
      final next = upcomingSchedules.first;
      final nextTitle = next.title?.trim();
      final diffMin = next.start.difference(current).inMinutes;
      if (nextTitle != null && nextTitle.isNotEmpty) {
        final clipped = _clipNasukaTitle(nextTitle);
        if (diffMin <= 120) {
          final minLabel = diffMin < 1 ? 'もうすぐ' : 'あと約 $diffMin 分で';
          pool.add('$minLabel「$clipped」の録画が始まるナス〜！ソワソワしてきたナス♪');
          pool.add('$minLabel「$clipped」がスタートナス！チューナーの準備は万端ナスよ〜！');
        } else {
          pool.add('次の予約は「$clipped」ナスね！たのしみすぎて待ちきれないナス〜♪');
          pool.add('「$clipped」の予約、しっかり覚えてるナスよ！バッチリ録っておくナス♪');
        }
      }

      final picked = upcomingSchedules[seed.abs() % upcomingSchedules.length];
      final pickedTitle = picked.title?.trim();
      if (pickedTitle != null && pickedTitle.isNotEmpty) {
        final quip = _nasukaTopicQuip(
          pickedTitle,
          null,
          isSchedule: true,
          seed: seed,
        );
        if (quip != null) {
          pool.add(quip);
        } else {
          final clipped = _clipNasukaTitle(pickedTitle);
          pool.add('「$clipped」を予約してるんナスね♪ センスばっちりナス〜！');
        }

        // Cross-recommend an unreserved EPG programme based on this schedule!
        final topic = _nasukaTopicKey(pickedTitle, null);
        final rec = pickEpgRecommendation(preferTopic: topic, salt: seed + 3);
        if (rec != null) {
          final srcClip = _clipNasukaTitle(pickedTitle, maxLen: 13);
          final recClip = _clipNasukaTitle(rec.title ?? '', maxLen: 13);
          if (srcClip != recClip) {
            if (topic != null && _nasukaTopicKeyFromEpgGenre(rec) == topic) {
              pool.addAll([
                '「$srcClip」を予約してるなら、番組表の「$recClip」もきっと好きナスよ〜♪',
                'ひらめいたナス！「$srcClip」とあわせて「$recClip」もチェックしてみないナスか？',
              ]);
            } else {
              pool.add(
                '「$srcClip」の予約ナイスナス！ついでに番組表の「$recClip」も面白そうだったナスよ〜♪',
              );
            }
          }
        }
      }

      if (upcomingSchedules.length >= 2) {
        final a = upcomingSchedules[seed.abs() % upcomingSchedules.length];
        final b =
            upcomingSchedules[(seed.abs() + 1) % upcomingSchedules.length];
        final tA = a.title?.trim();
        final tB = b.title?.trim();
        if (tA != null && tB != null && tA.isNotEmpty && tB.isNotEmpty && tA != tB) {
          final cA = _clipNasukaTitle(tA, maxLen: 12);
          final cB = _clipNasukaTitle(tB, maxLen: 12);
          pool.add(
            '「$cA」に「$cB」まで予約してるんナスね！豪華ラインナップでワクワクナス〜♪',
          );
        }
      }
    }

    final hasConflict = schedules.any(
      (s) => s.conflictId != null && s.conflictId!.isNotEmpty,
    );
    if (hasConflict) {
      pool.addAll(const [
        'あっ、予約がかぶってる番組があるみたいナス！確認しておくと安心ナスよ〜！',
        '予約の時間が重なってる番組を発見ナス！優先度をチェックしておくナスよ！',
      ]);
    }

    pool.addAll([
      '録画予約が ${schedules.length} 件も入ってるナス！たのしみがいっぱいでワクワクナス♪',
      '予約リストに ${schedules.length} 件スタンバイ中ナス！nasne がんばるナスよ〜！',
    ]);
  }

  // 4) Recorded titles + cross-recommendations with schedules & EPG
  if (titles != null && titles.isNotEmpty) {
    final recordingNow = titles.where((t) => t.recordingFlag).toList();
    final nonRecording = titles.where((t) => !t.recordingFlag).toList();
    final resumable = nonRecording
        .where((t) => (t.resumePointSeconds ?? 0) > 60)
        .toList();
    final unwatched = nonRecording
        .where((t) => t.newFlag || t.lastPlaybackTime == null)
        .toList();
    final protected = nonRecording.where((t) => t.protectFlag).toList();

    if (recordingNow.isNotEmpty) {
      final recItem = recordingNow[seed.abs() % recordingNow.length];
      final clipped = _clipNasukaTitle(recItem.title);
      pool.addAll([
        'ただいま「$clipped」を全力で録画中ナス！追っかけ再生もできちゃうナスよ♪',
        '「$clipped」を録画中ナス〜！オイラがちゃんと見張ってるから安心ナス！',
      ]);
    }

    if (resumable.isNotEmpty) {
      final item = resumable[seed.abs() % resumable.length];
      final clipped = _clipNasukaTitle(item.title);
      pool.addAll([
        '「$clipped」の続き、気になってるんじゃないナスか〜？♪',
        '途中で止めてた「$clipped」、そろそろ続きを観ちゃうナス？',
        '「$clipped」の途中からすぐ再開できるナスよ！続きが待ちきれないナス〜♪',
      ]);
    }
    if (unwatched.isNotEmpty) {
      final item = unwatched[seed.abs() % unwatched.length];
      final clipped = _clipNasukaTitle(item.title);
      pool.addAll([
        '「$clipped」まだ観てないみたいナス？ネタバレ踏む前に観ちゃうナスよ〜！',
        '未視聴の「$clipped」が待ってるナス〜♪ いっしょに観ようナス！',
        '録画したままの「$clipped」、今こそ開封の儀ナスよ〜♪',
      ]);

      // Cross-combine upcoming schedule + unwatched recorded title!
      if (upcomingSchedules.isNotEmpty) {
        final schedTitle = upcomingSchedules.first.title?.trim();
        if (schedTitle != null && schedTitle.isNotEmpty) {
          final cSched = _clipNasukaTitle(schedTitle, maxLen: 12);
          final cTitle = _clipNasukaTitle(item.title, maxLen: 12);
          if (cSched != cTitle) {
            pool.add(
              '「$cSched」の予約を待つ間に、録画済みの「$cTitle」を観ちゃうのも賢いナスよ〜♪',
            );
          }
        }
      }
    }
    if (protected.isNotEmpty) {
      final item = protected[seed.abs() % protected.length];
      final clipped = _clipNasukaTitle(item.title);
      pool.addAll([
        '保護してる「$clipped」、すっごくお気に入りなんナスね〜！大事に守るナス♪',
        '「$clipped」は永久保存版の宝物ナスね！王冠級の殿堂入りナス〜♪',
      ]);
    }
    if (nonRecording.isNotEmpty) {
      final sample = nonRecording[seed.abs() % nonRecording.length];
      final quip = _nasukaTopicQuip(
        sample.title,
        sample.genre,
        isSchedule: false,
        seed: seed,
      );
      if (quip != null) pool.add(quip);

      // Cross-recommend an EPG programme based on recorded taste!
      final topic = _nasukaTopicKey(sample.title, sample.genre);
      final rec = pickEpgRecommendation(preferTopic: topic, salt: seed + 7);
      if (rec != null) {
        final cRecTitle = _clipNasukaTitle(sample.title, maxLen: 13);
        final cEpg = _clipNasukaTitle(rec.title ?? '', maxLen: 13);
        if (cRecTitle != cEpg) {
          if (topic != null && _nasukaTopicKeyFromEpgGenre(rec) == topic) {
            pool.addAll([
              '録画の「$cRecTitle」が好きなら、番組表の「$cEpg」も絶対おすすめナスよ〜♪',
              '「$cRecTitle」ファンのキミに朗報ナス！番組表に「$cEpg」を見つけたナスよ！',
            ]);
          } else {
            pool.add(
              '「$cRecTitle」を観終わったら、番組表の「$cEpg」を予約してみるのはどうナスか〜？♪',
            );
          }
        }
      }
    }

    if (unwatched.length >= 2) {
      final a = unwatched[seed.abs() % unwatched.length];
      final b = unwatched[(seed.abs() + 1) % unwatched.length];
      if (a.id != b.id) {
        final cA = _clipNasukaTitle(a.title, maxLen: 12);
        final cB = _clipNasukaTitle(b.title, maxLen: 12);
        pool.add(
          '「$cA」と「$cB」、どっちから観るか迷っちゃうナスね〜！贅沢な悩みナス♪',
        );
      }
    }

    if (unwatched.isNotEmpty) {
      pool.add(
        '録画が ${titles.length} 本あって、未視聴が ${unwatched.length} 本ナス！今日はどれ観ちゃうナスか〜？♪',
      );
    } else {
      pool.add('録画が ${titles.length} 本そろってるナス！お気に入りをもう一回観るのもアリナスよ〜♪');
    }
  }

  // 5) Standalone cached EPG picks
  if (futureEpg.isNotEmpty) {
    final ev = futureEpg[(seed.abs() + 11) % futureEpg.length];
    final clipped = _clipNasukaTitle(ev.title ?? '');
    pool.addAll([
      '番組表をのぞいてたら「$clipped」を発見したナス！ちょっと気になるナスね〜♪',
      '虫眼鏡で番組表をパトロールしたら「$clipped」があったナスよ！どうナスか〜？',
    ]);
  }

  // 6) Live broadcast status
  final presentTitle = liveStatus?.eitPf.present?.title?.trim();
  if (presentTitle != null && presentTitle.isNotEmpty) {
    final clipped = _clipNasukaTitle(presentTitle);
    pool.addAll([
      'いまは「$clipped」を放送中ナスな〜♪',
      '「$clipped」がやってるナス！ちょっと覗いてみるナスか〜？',
      'テレビでは「$clipped」がオンエア中ナスよ〜！',
      'いま流れてる「$clipped」、オイラも一緒に観たいナス〜♪',
    ]);
  }

  // 7) Multi-nasne awareness
  if (nasneCount > 1) {
    pool.addAll([
      '$nasneCount 台の nasne が力を合わせて大活躍中ナス！頼もしすぎるナス〜♪',
      'nasne が $nasneCount 台あると裏番組もへっちゃらナスね！最強布陣ナス〜！',
    ]);
  }

  // 8) Time-of-day lines
  final hour = current.hour;
  if (hour >= 5 && hour < 8) {
    pool.addAll(const [
      '早起きは三文の徳ナス！朝のニュースと天気でシャキッとスタートナス♪',
      'ふわぁ…まだちょっとねむいけど、朝イチの録画チェックはバッチリナス！',
      '朝の空気って気持ちいいナスね〜！コーヒーと一緒にテレビタイムナスか？♪',
    ]);
  } else if (hour >= 8 && hour < 11) {
    pool.addAll(const [
      'おはようございますナス♪ 今日もすてきな番組に出会えるナスな〜！',
      'おはようナス！朝のニュースと天気はもうチェックしたナスか？',
      'いい朝ナス〜！録画予約のチェックも今のうちナスよ♪',
      'ふわぁ…おはようナス！きょうも元気に泳ぎまわるナスよ〜！',
    ]);
  } else if (hour >= 11 && hour < 15) {
    pool.addAll(const [
      'こんにちはナス♪ お昼の番組チェックもおまかせナス！',
      'お昼ごはん食べながら観る録画って、なんであんなに楽しいんナスかね〜♪',
      'ぽかぽか気分でぷかぷか中ナス〜♪ のんびりテレビタイムもいいナスね！',
      '午後のエネルギー補給に、ちょっとひと息お茶タイムナス〜♪',
    ]);
  } else if (hour >= 15 && hour < 18) {
    pool.addAll(const [
      'こんにちはナス！午後のひと休みに録画消化なんてどうナスか〜？',
      'おつかれさまナス！気になる特番、番組表で探してみるナス？♪',
      'おやつの時間ナスよ〜！ポップコーンかクッキー用意するナスか？♪',
      'そろそろ夕方のニュースの時間ナスね！今夜の予約もチェックしとくナス！',
    ]);
  } else if (hour >= 18 && hour < 23) {
    pool.addAll(const [
      'こんばんはナス♪ 今夜は見逃せない番組あるナスか〜？',
      'こんばんはナス！ゴールデンタイムの録画予約はバッチリナスか？',
      '今日もおつかれさまナス〜♪ ゆっくりテレビ楽しんでほしいナス！',
      'よるごはん食べながら録画を観るのって、しあわせナスよね〜♪',
      '今夜はどんな気分ナスか？笑う系、泣ける系、それとも映画ナスか〜？♪',
    ]);
  } else {
    pool.addAll(const [
      'こんな深夜まで起きてるんナスか？夜更かし仲間ナスな〜♪',
      '深夜番組ってなんだか秘密基地みたいでワクワクするナスよね〜！',
      '夜更かしもいいけど、眠くなったら録画してぐっすり寝るナスよ〜！',
      'うとうと…はっ！オイラぜんぜん眠くないナスよ〜！たぶんナス…',
      '深夜のテレビって独特のゆるさがあってクセになるナスよね〜♪',
      'この時間にグルメ番組を観るのは危険ナス…でも観ちゃうんナスよね〜！',
    ]);
  }

  // 9) Weekday & seasonal flavor
  switch (current.weekday) {
    case DateTime.monday:
      pool.add('月曜日はちょっと気合がいるナスね！ごほうび録画を用意しておくナスよ♪');
    case DateTime.wednesday:
      pool.add('週のまんなか水曜日ナス！折り返し地点は好きな番組でチャージナス〜♪');
    case DateTime.friday:
      pool.add('やったね金曜日ナス！今夜は夜ふかし一気見解禁ナスか〜？♪');
    case DateTime.saturday:
      pool.add('土曜日はテレビ天国ナス〜♪ 昼間からのんびり録画消化も最高ナス！');
    case DateTime.sunday:
      pool.add('日曜の夜は少しさみしいけど、来週のワクワク番組を予約しちゃうナスよ♪');
    default:
      break;
  }

  final month = current.month;
  if (month >= 3 && month <= 5) {
    pool.addAll(const [
      '春は新番組がいっぱい始まる季節ナス！番組表のチェックが楽しいナスね〜♪',
      'ぽかぽか陽気でうっかり居眠りしそうナス…はっ、起きてるナスよ！',
    ]);
  } else if (month >= 6 && month <= 8) {
    pool.addAll(const [
      '暑い日は涼しいお部屋で録画三昧がいちばんナスよ〜♪',
      '夏の水しぶきはオイラの得意分野ナス！今日もスイスイ泳ぐナス〜！',
    ]);
  } else if (month >= 9 && month <= 11) {
    pool.addAll(const [
      '秋の夜長は長編映画や連ドラ一気見にぴったりナスよね〜♪',
      '読書の秋もいいけど、録画の秋・番組表の秋も最高ナス〜！',
    ]);
  } else {
    pool.addAll(const [
      '寒い季節はあったかい飲み物片手にテレビが一番ナスね〜♪',
      '年末・特番シーズンは長時間番組が多いからHDD残量に要注意ナスよ！',
    ]);
  }

  // 10) Parody costume / prop / tornef-style chatter & app tips (huge pool!)
  pool.addAll(const [
    // Parody & costume lines (trigger detective / robotCat / chef / hero / crown / ninja!)
    '真実はいつもひとつナス！見逃した名シーンも録画があればバッチリ推理できるナスよ！',
    'メガネをキラッと光らせる練習中ナス！名探偵っぽく見えてるナスか〜？♪',
    '未来のひみつ道具みたいに、四次元ポケットから好きな番組がポンッと出たら最高ナスね〜♪',
    '青いロボット猫になってプロペラで飛んでみたいナス！ピンクの扉でどこでもテレビ鑑賞ナス〜！',
    'コック帽かぶって特製の目玉焼きを焼いてる気分ナス！グルメ番組が観たくなってきたナス〜♪',
    '真っ赤なマントをなびかせて、キミの大切な録画データを悪の容量不足から守るナス！',
    '黄金の王冠が似合ってるナスか？今夜はテレビの王様気分でのんびり楽しむナスよ〜♪',
    'ニンジャのように音もなくバックグラウンドで録画完了ナス！手裏剣シュパッとキメるナス！',
    // Prop & gesture themed lines
    'サングラスをかけてクールにキメてみたナス！どうナスか、ちょっとカッコいいナスか？♪',
    'ヘッドホンで音楽番組を聴くとテンション爆上がりナス〜♪ 音符といっしょにダンスナス！',
    'ポップコーン用意したナスよ〜！映画もアニメも準備万端ナス♪',
    'ちょっとお茶を入れてほっと一息つくナス〜♪ 休憩も大事ナスよね！',
    '虫眼鏡で番組表を隅から隅までチェック中ナス！隠れた名番組を見つけるナスよ！',
    'テレビ情報誌をペラペラめくるみたいに、番組表を眺めるのが大好きナス〜♪',
    'リモコンをポチポチ押す真似してるナス！チャンネル切替もサクサクナスよ♪',
    'ぴこーん！いいことひらめいたナス！今日は普段見ないジャンルに冒険してみるナスか？',
    '応援フラッグをぶんぶん振ってキミの一日を全力応援するナス！フレーフレーナス！',
    // Classic Nasuka personality & cute chatter
    'オイラはナスカナス！よろしくナス〜♪',
    'ナスじゃなくてナスカナスよ…たぶん♪',
    '語尾がナスでも野菜じゃないナス！イルカとトリのいいとこ取りナス！',
    'ひれをパタパタして待ってるナス〜♪',
    'くるっと回ると背中もカラフルなんナスよ！見て見てナス〜！',
    'ホームの隅っこ、意外と居心地いいナスな〜♪',
    '5回連打されるとついつい嬉しくなって出てきちゃうんナス…♪',
    'オイラを軽くつつくと色んな仕草をするナスよ！長押しは…ヒミツナス…！',
    'あれ、いまオイラのことチラッと見たナスか？照れるナス〜♪',
    '虹色のトサカ、今日もツヤツヤに整えてきたナス！どうナスか？♪',
    'ぷかぷか浮いてるの、実はけっこう腹筋つかうんナス…えへへナス',
    '仰向けにぷか〜っと浮くの、最高にリラックスできるナスよ〜♪',
    '8の字にスイスイ泳ぐの、イルカ界でもなかなかの腕前ナスでしょ！',
    'ぴょんぴょん跳ねるの、けっこう得意なんナスよ〜！',
    'ごろーんって回転するの、目が回らないからすごいナスでしょ！',
    'オイラのウィンク、ちゃんと見てくれたナスか？えへへナス♪',
    'キミがテレビ観てると、オイラまでうれしくなっちゃうナス♪',
    'オイラ、水の中でも画面の中でもスイスイ泳げるナスよ！',
    'ちょっとくらい積ん録があっても気にしないナス！マイペースが一番ナスよ♪',
    'おやつと飲み物を用意したら、映画館気分の完成ナス〜！',
    'なにかおもしろい番組見つけたら、オイラにも教えてほしいナス〜♪',
    'よっ、待ってたナス！今日は何を見る気分ナスか〜？♪',
    '今日もキミのテレビライフを全力サポートするナス〜！',
    '今日も nasne が元気に動いてて何よりナス！',
    'えっ、オイラのお腹がすいてないかって？電波と笑顔がエネルギー源ナスよ〜！',
    '画面の端っこからキミの視聴スタイルをそっと研究してるナス〜♪',
    'うっかり寝落ちしても録画があれば安心ナス！文明の利器ってすごいナスね〜',
    'たまには字幕オンでじっくりセリフを味わうのも映画通っぽくて素敵ナスよ♪',
    '録画タイトルがズラッと並んでるのを見ると、宝物庫みたいでワクワクするナス！',
    'CMのあいだに飲み物を取りに行くタイムアタック、地味に燃えるナスよね〜！',
    'むかし観たかった特番が再放送されてないか、ときどき検索してみるのもアリナスよ♪',
    'オイラの鼻ちょうちん、割らないようにそっとしておいてほしいナス…Zzz…はっ！',
    'あーっ、テレビの前でゴロゴロしてる時間って世界一しあわせナスよね〜♪',
    'きょうもナイスなテレビ日和ナス！さあて何から観ようナスか〜♪',
    // App features & helpful tips
    '録画タイムシフトなら、ちょっと止めても追っかけられるナスよ！',
    '実況コメントをオンにすると、みんなで見るみたいで楽しいナス〜♪',
    'お気に入りの番組は毎回予約にしておくと録り忘れなしナス！',
    'nasne のチューナーは 1 つナス！裏番組の重なりには気をつけるナスよ〜',
    '見逃しそうなドラマは今のうちに予約チェックしておくナス♪',
    '字幕をオンにすると、聞き取りにくいセリフもバッチリナス！',
    '週末の特番シーズンは HDD の空きチェックが大事ナスよ〜！',
    'たまには普段見ないチャンネルをザッピングするのも面白いナスよ♪',
    '再生速度をちょっと上げると、録りため消化がはかどるナス！',
    '外から見るときはモバイル画質にすると安定しやすいナスよ〜',
    'チャプタースキップを使うとテンポよく見られるナスよ！',
    'お気に入り録画は保護しておくと安心ナスね〜♪',
    'ちょっとひと息ついたら、録画一覧をのぞいてみるナス？♪',
    'リモコン操作もタッチ操作も、お好みでどうぞナス〜！',
    '番組表を眺めてるだけでも時間があっという間ナスな〜♪',
    '次に何を見るか迷ったら、一番古い録画から消化するのもアリナスよ！',
    'PinP にしてみると、オイラのひみつのフレームが見られるかもナス…？♪',
    '番組表はピンチで拡大縮小できるナスよ！見やすいサイズで探すナス♪',
    'キーワード検索を使えば、好きなタレントさんの出演番組も一発ナス！',
    'アンテナレベルが気になるときは設定の診断モニターが頼りになるナスよ！',
    '複数選択モードを使えば、観終わった番組をまとめてお掃除できるナス〜♪',
    '番組まとめ機能をオンにすると、シリーズものがフォルダにスッキリ収まるナスよ♪',
  ]);

  final idx = seed.abs() % pool.length;
  return pool[idx];
}

/// Chooses a fitting gesture, prop, or parody costume synced to [speechText].
NasukaAction pickNasukaActionForSpeech(String speechText, math.Random rng) {
  final s = speechText;
  if (s.contains('真実') || s.contains('推理') || s.contains('探偵') || s.contains('メガネ') || s.contains('トリック')) {
    return NasukaAction.detective;
  }
  if (s.contains('未来') || s.contains('ポケット') || s.contains('プロペラ') || s.contains('ひみつ道具') || s.contains('ピンクの扉')) {
    return NasukaAction.robotCat;
  }
  if (s.contains('グルメ') || s.contains('おいし') || s.contains('飯テロ') || s.contains('おなか') || s.contains('コック') || s.contains('ごはん')) {
    return NasukaAction.chefHat;
  }
  if (s.contains('マント') || s.contains('ヒーロー') || s.contains('変身') || s.contains('守る')) {
    return NasukaAction.heroCape;
  }
  if (s.contains('王冠') || s.contains('王様') || s.contains('永久保存') || s.contains('宝物') || s.contains('豪華')) {
    return NasukaAction.royalCrown;
  }
  if (s.contains('ニンジャ') || s.contains('手裏剣') || s.contains('歴史') || s.contains('時代') || s.contains('ハチマキ')) {
    return NasukaAction.ninja;
  }
  if (s.contains('サングラス') || s.contains('クール') || s.contains('カッコいい')) {
    return NasukaAction.sunglasses;
  }
  if (s.contains('ポップコーン') || s.contains('映画') || s.contains('おやつ') || s.contains('アニメ')) {
    return NasukaAction.popcorn;
  }
  if (s.contains('ヘッドホン') || s.contains('音楽') || s.contains('リズム') || s.contains('ライブ') || s.contains('BGM')) {
    return NasukaAction.headphones;
  }
  if (s.contains('応援') || s.contains('フラッグ') || s.contains('名勝負') || s.contains('フレーフレー') || s.contains('スポーツ')) {
    return NasukaAction.cheerFlag;
  }
  if (s.contains('ひらめい') || s.contains('ぴこーん') || s.contains('おすすめ') || s.contains('朗報')) {
    return rng.nextBool() ? NasukaAction.ideaBulb : NasukaAction.magnifier;
  }
  if (s.contains('虫眼鏡') || s.contains('パトロール') || s.contains('発見') || s.contains('検索')) {
    return NasukaAction.magnifier;
  }
  if (s.contains('リモコン') || s.contains('チャンネル') || s.contains('ポチポチ') || s.contains('ザッピング')) {
    return NasukaAction.remoteClick;
  }
  if (s.contains('番組表') || s.contains('情報誌') || s.contains('予約')) {
    return rng.nextBool() ? NasukaAction.readGuide : NasukaAction.remoteClick;
  }
  if (s.contains('お茶') || s.contains('コーヒー') || s.contains('飲み物') || s.contains('ひと息') || s.contains('ほっこり')) {
    return NasukaAction.teaBreak;
  }
  if (s.contains('ねむ') || s.contains('うとうと') || s.contains('居眠り') || s.contains('鼻ちょうちん') || s.contains('寝落ち')) {
    return NasukaAction.snooze;
  }
  if (s.contains('照れる') || s.contains('えへへ') || s.contains('モフ')) {
    return NasukaAction.blushShy;
  }
  if (s.contains('うれし') || s.contains('しあわせ') || s.contains('大好き') || s.contains('ありがとう')) {
    return NasukaAction.heartPop;
  }
  if (s.contains('仰向け') || s.contains('ぷか〜っと') || s.contains('のんびり')) {
    return NasukaAction.backFloat;
  }
  if (s.contains('8の字') || s.contains('スイスイ') || s.contains('泳')) {
    return NasukaAction.figureEight;
  }
  const all = [
    NasukaAction.wink,
    NasukaAction.flap,
    NasukaAction.spin,
    NasukaAction.swim,
    NasukaAction.hop,
    NasukaAction.peek,
    NasukaAction.barrelRoll,
    NasukaAction.nod,
    NasukaAction.bounceSpin,
    NasukaAction.snooze,
    NasukaAction.blushShy,
    NasukaAction.heartPop,
    NasukaAction.backFloat,
    NasukaAction.figureEight,
    NasukaAction.remoteClick,
    NasukaAction.popcorn,
    NasukaAction.magnifier,
    NasukaAction.sunglasses,
    NasukaAction.headphones,
    NasukaAction.teaBreak,
    NasukaAction.readGuide,
    NasukaAction.ideaBulb,
    NasukaAction.cheerFlag,
    NasukaAction.detective,
    NasukaAction.robotCat,
    NasukaAction.chefHat,
    NasukaAction.heroCape,
    NasukaAction.royalCrown,
    NasukaAction.ninja,
  ];
  return all[rng.nextInt(all.length)];
}

double _nasukaActionDurationFor(NasukaAction action) => switch (action) {
  NasukaAction.wink => 1.15,
  NasukaAction.flap => 1.35,
  NasukaAction.spin => 1.4,
  NasukaAction.swim => 2.1,
  NasukaAction.hop => 1.45,
  NasukaAction.peek => 1.85,
  NasukaAction.barrelRoll => 1.55,
  NasukaAction.nod => 1.35,
  NasukaAction.bounceSpin => 1.6,
  NasukaAction.snooze => 2.8,
  NasukaAction.blushShy => 2.1,
  NasukaAction.heartPop => 2.0,
  NasukaAction.backFloat => 2.6,
  NasukaAction.figureEight => 2.5,
  NasukaAction.remoteClick => 2.2,
  NasukaAction.popcorn => 2.4,
  NasukaAction.magnifier => 2.4,
  NasukaAction.sunglasses => 2.3,
  NasukaAction.headphones => 2.6,
  NasukaAction.teaBreak => 2.6,
  NasukaAction.readGuide => 2.5,
  NasukaAction.ideaBulb => 2.2,
  NasukaAction.cheerFlag => 2.2,
  NasukaAction.detective => 2.8,
  NasukaAction.robotCat => 3.2,
  NasukaAction.chefHat => 2.6,
  NasukaAction.heroCape => 2.6,
  NasukaAction.royalCrown => 2.6,
  NasukaAction.ninja => 2.5,
  NasukaAction.float => 1.0,
};

/// Builds a cute Nasuka encouragement line ending in "ナス" shown while
/// playback is buffering or taking time to load.
String buildNasukaLoadingComment({
  required bool isBuffering,
  required bool isChasePlayback,
  int seed = 0,
}) {
  final pool = <String>[
    if (isChasePlayback) ...const [
      '録画タイムシフトの準備中ナス♪ 追っかけ再生もうすぐナス！',
      '裏録画しながらしっかり準備してるナスよ〜！',
      'タイムシフトのデータを丁寧に繋いでるナス〜♪',
      '録画しながら同時に観るなんて未来技術ナスね〜！もう少しナス！',
    ],
    if (isBuffering) ...const [
      'いま一生懸命バッファを貯めてるナス〜！がんばるナス♪',
      'バッファ貯金中ナス！貯まればスムーズに見られるナスよ〜',
      '電波をぎゅっとキャッチ中ナス！がんばれ回線ナス〜！',
      '回線がちょっと混んでるかもナス…もう少しだけ待つナスよ〜！',
      '通信の波をスイスイ乗りこなしてデータ集め中ナス〜♪',
    ],
    'もう少しで映像が届くはずナス！いっしょに待つナスよ〜♪',
    'パタパタ泳いでデータを運んでるナス〜！えっほえっほナス！',
    'もうちょいナス！オイラもそばで待ってるナスよ〜♪',
    'くるっと回って応援してるナス〜！フレーフレーナス！',
    '読み込み中ナス♪ 飲み物でも用意して待つナスか〜？',
    'データがどんどん届いてるナス！あと少しナスよ〜♪',
    'じっくり準備中ナス！焦らずのんびり待つナス〜',
    '遠くの nasne から一生懸命運んできてるナスよ〜！',
    'バタ足で読み込みを応援中ナス！もうすぐ始まるナス♪',
    'ちょっと深呼吸タイムナス〜♪ すぐ始まるナスよ！',
    'ひれをパタパタして電波を引き寄せてるナス〜！',
    '今まさに映像を組み立ててる最中ナスよ〜♪',
    'わくわく待機中ナス♪ キミの好きな番組かな〜？',
    'プロペラ全開で映像を引っ張ってきてるナス〜！もうすぐナス！',
    'ポップコーンの準備はできたナスか？まもなく開演ナスよ〜♪',
    'レンズをピカピカに磨いて準備中ナス！くっきり映るナスよ〜！',
    '応援フラッグ振って読み込みブースト中ナス！がんばれナス〜！',
    'お茶をひとくち飲んでる間に始まるはずナス〜♪',
    '手裏剣みたいに高速でデータを届けてるナス！シュパッとなす〜！',
    '名探偵ナスカの推理によると…あとほんの数秒で映るはずナス！',
    'ピンクの扉のむこうから映像がもうすぐやってくるナスよ〜♪',
    '映像のウォームアップ中ナス！ばっちり仕上がってきたナスよ♪',
  ];
  return pool[seed.abs() % pool.length];
}

/// Costume and prop showcase actions cycled by the remote fast-forward / yellow
/// trigger on the Home screen so Fire TV viewers can enjoy every transformation.
const List<NasukaAction> nasukaShowcaseActions = <NasukaAction>[
  NasukaAction.detective,
  NasukaAction.robotCat,
  NasukaAction.chefHat,
  NasukaAction.heroCape,
  NasukaAction.royalCrown,
  NasukaAction.ninja,
  NasukaAction.remoteClick,
  NasukaAction.popcorn,
  NasukaAction.magnifier,
  NasukaAction.sunglasses,
  NasukaAction.headphones,
  NasukaAction.teaBreak,
  NasukaAction.readGuide,
  NasukaAction.ideaBulb,
  NasukaAction.cheerFlag,
];

/// Returns a dedicated "ナス" reaction line matching the given costume or prop
/// showcase [action].
String buildNasukaShowcaseComment(NasukaAction action, {int seed = 0}) {
  final pool = switch (action) {
    NasukaAction.detective => const [
      '真実はいつもひとつナス！録画残量もしっかりチェックするナスよ！',
      '名探偵ナスカ見参ナス！メガネと赤い蝶ネクタイ、キマってるナスか？',
      '犯人は…この番組表の中にいるナス！虫眼鏡でズバッと推理ナス！',
    ],
    NasukaAction.robotCat => const [
      '未来の四次元ポケットから、お気に入り番組を出してあげるナス〜♪',
      'プロペラ全開で空も飛べるナス！ピンクの扉でリビング直行ナスよ〜！',
      '鈴がチリンと鳴ったナス！ひみつ道具で録画ライフもバッチリナス♪',
    ],
    NasukaAction.chefHat => const [
      'コック帽をかぶったらグルメ番組が見たくなってきたナス〜♪',
      '今夜のメニューは特選録画フルコースナス！召し上がれナス〜！',
      '美味しい料理番組は夜中に見るとお腹が鳴るナスね〜♪',
    ],
    NasukaAction.heroCape => const [
      '真っ赤なマントでキミの録画予約を守り抜くナス！シャキーンナス！',
      '正義のヒーローナスカ、ただいま参上ナス！録画失敗は許さないナス！',
      '風になびくマント、カッコいいナスか？今日もテレビの見張り番ナス！',
    ],
    NasukaAction.royalCrown => const [
      '黄金の王冠を授かったナス！今夜はとっておきの特番タイムナス♪',
      '王様気分でゆったり鑑賞タイムナス〜！リモコンは王の杖ナスよ！',
      'キラキラの王冠どうナスか？録画ライブラリはオイラの宝物庫ナス♪',
    ],
    NasukaAction.ninja => const [
      'ニンニン！忍法・早送り視聴の術でサクッとチェックするナス！',
      '手裏剣シュパッと参上ナス！裏録画も忍びのように静かにこなすナス！',
      '影分身して見たい番組を全部チェックしたい気分ナス〜！ニンニン！',
    ],
    NasukaAction.remoteClick => const [
      'リモコンをピッと押して、どのチャンネルにしようか迷うナス〜♪',
      'ピピッと選局ごっこナス！キミのおすすめチャンネルはどこナスか？',
    ],
    NasukaAction.popcorn => const [
      'ポップコーンを用意したナス！映画や特番をじっくり楽しむ準備万端ナス♪',
      'モグモグ…映画のお供といえばやっぱりポップコーンナスね〜♪',
    ],
    NasukaAction.magnifier => const [
      '虫眼鏡で番組表のすみずみまでチェック中ナス！掘り出し物あるかな？',
      'じっくり観察ナス〜！細かいミニ番組も見逃さないナスよ！',
    ],
    NasukaAction.sunglasses => const [
      'サングラスでクールにキメてみたナス！どうナスか、似合うナスか？',
      'キラッとクールなナスカナス！アクション映画が見たくなるナスね〜♪',
    ],
    NasukaAction.headphones => const [
      'ヘッドホンで音楽番組をノリノリで聴いてるナス〜♪ ズンチャッチャ！',
      'いい音に包まれてご機嫌ナス♪ ライブ録画も最高ナスね〜！',
    ],
    NasukaAction.teaBreak => const [
      'ほっと一息お茶タイムナス〜♪ 録画整理の合間にひと休みナス！',
      'あったかいお茶がしみるナス〜♪ ゆっくりテレビを楽しむナスよ！',
    ],
    NasukaAction.readGuide => const [
      '番組表をパラパラめくって今夜の見どころを探してるナス〜♪',
      'ふむふむ…今週も面白そうな番組がいっぱい載ってるナスよ！',
    ],
    NasukaAction.ideaBulb => const [
      'ピコーン！見たい番組を思いついたナス！予約忘れはないナスか？',
      'ひらめいたナス！録画済みの続きを観るなら今がチャンスナスよ♪',
    ],
    NasukaAction.cheerFlag => const [
      '応援フラッグを振って全力応援ナス！フレーフレーナス〜♪',
      'スポーツ観戦もライブも全力で盛り上げるナスよ〜！ゴーゴーナス！',
    ],
    _ => const [
      'ナスカにおまかせナス！今日も楽しくテレビを観るナスよ〜♪',
    ],
  };
  return pool[seed.abs() % pool.length];
}

/// Remote / keyboard shortcut actions supported while Nasuka is visible on the
/// Home screen without stealing TV focus.
enum NasukaRemoteShortcutAction {
  /// Speak a new context-aware comment with a linked pose/costume.
  speakNext,

  /// Cycle through costume & prop showcase actions with a matching line.
  cycleShowcase,

  /// Replay the most recent speech line from the start of the typewriter effect.
  replayLast,
}

/// Maps a hardware key event to a Nasuka Home-screen shortcut, or `null` when
/// the key should pass through untouched.
///
/// Uses keys unused on the Home screen:
/// - Fire TV Play/Pause (`▶‖`), Play, TV Blue button, or keyboard `N` (when not
///   typing in a text field) -> [NasukaRemoteShortcutAction.speakNext]
/// - Fire TV Fast-Forward (`⏩`) or TV Yellow button ->
///   [NasukaRemoteShortcutAction.cycleShowcase]
/// - Fire TV Rewind (`⏪`) -> [NasukaRemoteShortcutAction.replayLast]
NasukaRemoteShortcutAction? resolveNasukaRemoteShortcut(
  KeyEvent event, {
  required bool isEditingText,
}) {
  if (event is! KeyDownEvent) return null;
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.mediaPlayPause ||
      key == LogicalKeyboardKey.mediaPlay ||
      key == LogicalKeyboardKey.colorF3Blue) {
    return NasukaRemoteShortcutAction.speakNext;
  }
  if (!isEditingText && key == LogicalKeyboardKey.keyN) {
    return NasukaRemoteShortcutAction.speakNext;
  }
  if (key == LogicalKeyboardKey.mediaFastForward ||
      key == LogicalKeyboardKey.colorF2Yellow) {
    return NasukaRemoteShortcutAction.cycleShowcase;
  }
  if (key == LogicalKeyboardKey.mediaRewind) {
    return NasukaRemoteShortcutAction.replayLast;
  }
  return null;
}

class HomeAssistantOverlay extends ConsumerStatefulWidget {
  const HomeAssistantOverlay({
    super.key,
    required this.reg,
    required this.avoidBottomListenable,
  });

  final RegisteredNasne? reg;
  final ValueListenable<bool> avoidBottomListenable;

  @override
  ConsumerState<HomeAssistantOverlay> createState() =>
      _HomeAssistantOverlayState();
}

class _HomeAssistantOverlayState extends ConsumerState<HomeAssistantOverlay>
    with SingleTickerProviderStateMixin {
  static const Duration _enterDuration = Duration(milliseconds: 1900);
  static const Duration _exitDuration = Duration(milliseconds: 2300);

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  double _idleTime = 0.0;
  double _stageSeconds = 0.0;
  NasukaAction _action = NasukaAction.float;
  double _actionSeconds = 0.0;
  double _actionDuration = 1.0;

  HomeAssistantStage _lastStage = HomeAssistantStage.hidden;
  int _lastSeq = -1;
  bool _officeBalloonOpen = false;
  bool _autoDismissSad = false;
  String? _speechText;
  int _speechSeq = 0;
  bool _isTypingSpeech = false;
  int _commentCounter = 0;
  final List<String> _recentLines = <String>[];
  String? _lastSpokenText;
  int _showcaseCursor = 0;
  bool _showcaseCursorInitialized = false;
  NasukaAction _lastNonFloatAction = NasukaAction.float;

  Timer? _actionTimer;
  Timer? _speechTimer;
  Timer? _speechHideTimer;
  Timer? _entrySpeechTimer;

  final math.Random _rng = math.Random();
  final ValueNotifier<Nasuka3dPose> _poseNotifier = ValueNotifier<Nasuka3dPose>(
    const Nasuka3dPose(
      stage: HomeAssistantStage.hidden,
      stageProgress: 0.0,
      idleTime: 0.0,
      action: NasukaAction.float,
      actionProgress: 0.0,
    ),
  );

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _cancelAllTimers();
    _ticker.dispose();
    _poseNotifier.dispose();
    super.dispose();
  }

  void _cancelAllTimers() {
    _actionTimer?.cancel();
    _actionTimer = null;
    _speechTimer?.cancel();
    _speechTimer = null;
    _speechHideTimer?.cancel();
    _speechHideTimer = null;
    _entrySpeechTimer?.cancel();
    _entrySpeechTimer = null;
  }

  void _syncTicker(HomeAssistantStage stage, bool tickerEnabled) {
    final shouldRun = stage != HomeAssistantStage.hidden && tickerEnabled;
    if (shouldRun && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _handleStageTransition(HomeAssistantState state) {
    if (state.stage == _lastStage && state.triggerSeq == _lastSeq) return;
    _lastStage = state.stage;
    _lastSeq = state.triggerSeq;

    switch (state.stage) {
      case HomeAssistantStage.hidden:
        _cancelAllTimers();
        _stageSeconds = 0.0;
        _action = NasukaAction.float;
        _actionSeconds = 0.0;
        _autoDismissSad = false;
        if (_officeBalloonOpen || _speechText != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _officeBalloonOpen = false;
              _speechText = null;
            });
          });
        }
      case HomeAssistantStage.entering:
        _cancelAllTimers();
        _stageSeconds = 0.0;
        _action = NasukaAction.float;
        _actionSeconds = 0.0;
        _autoDismissSad = false;
        if (_officeBalloonOpen || _speechText != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _officeBalloonOpen = false;
              _speechText = null;
            });
          });
        }
        _entrySpeechTimer = Timer(const Duration(milliseconds: 550), () {
          if (!mounted) return;
          if (ref.read(homeAssistantProvider).stage ==
                  HomeAssistantStage.entering ||
              ref.read(homeAssistantProvider).stage ==
                  HomeAssistantStage.idle) {
            final greeting = _pickUniqueEntryGreeting();
            _showComment(greeting, triggerAction: false);
          }
        });
      case HomeAssistantStage.idle:
        _stageSeconds = 0.0;
        _autoDismissSad = false;
        _scheduleNextAction();
        _scheduleNextSpeech();
      case HomeAssistantStage.dismissingAuto:
        _cancelAllTimers();
        _stageSeconds = 0.0;
        _action = NasukaAction.float;
        _actionSeconds = 0.0;
        _autoDismissSad = false;
        if (_officeBalloonOpen || _speechText != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _officeBalloonOpen = false;
              _speechText = null;
            });
          });
        }
      case HomeAssistantStage.exiting:
        _cancelAllTimers();
        _stageSeconds = 0.0;
        _action = NasukaAction.float;
        _actionSeconds = 0.0;
        _autoDismissSad = false;
        if (_officeBalloonOpen || _speechText != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _officeBalloonOpen = false;
              _speechText = null;
            });
          });
        }
    }
    _emitPose(state.stage);
  }

  bool _hasCached(Object provider) {
    final container = ProviderScope.containerOf(context, listen: false);
    return container.allProviders().any((p) => p.provider == provider);
  }

  List<EpgGuide> _readCachedEpgGuides(RegisteredNasne? reg) {
    if (reg == null) return const <EpgGuide>[];
    final guides = <EpgGuide>[];
    for (final provider in [
      epgGuideProvider(reg),
      bsEpgGuideProvider(reg),
      csEpgGuideProvider(reg),
    ]) {
      if (_hasCached(provider)) {
        final g = ref.read(provider).value;
        if (g != null && g.services.isNotEmpty) {
          guides.add(g);
        }
      }
    }
    return guides;
  }

  String _pickUniqueEntryGreeting() {
    final reg = widget.reg;
    final schedules =
        (reg != null && _hasCached(schedulesProvider(reg)))
        ? ref.read(schedulesProvider(reg)).value
        : null;
    final titles =
        (reg != null && _hasCached(titlesProvider(reg)))
        ? ref.read(titlesProvider(reg)).value?.titles
        : null;
    final guides = _readCachedEpgGuides(reg);
    final seed = _rng.nextInt(10000);
    return buildNasukaEntryGreeting(
      schedules: schedules,
      titles: titles,
      epgGuides: guides,
      seed: seed,
    );
  }

  String _pickNextComment() {
    final reg = widget.reg;
    final hdds =
        (reg != null && _hasCached(hddDetailsProvider(reg)))
        ? ref.read(hddDetailsProvider(reg)).value
        : null;
    final liveStatus =
        (reg != null && _hasCached(liveStatusProvider(reg)))
        ? ref.read(liveStatusProvider(reg)).value
        : null;
    final recNg =
        (reg != null && _hasCached(recNgProvider(reg)))
        ? ref.read(recNgProvider(reg)).value
        : null;
    final schedules =
        (reg != null && _hasCached(schedulesProvider(reg)))
        ? ref.read(schedulesProvider(reg)).value
        : null;
    final titles =
        (reg != null && _hasCached(titlesProvider(reg)))
        ? ref.read(titlesProvider(reg)).value?.titles
        : null;
    final guides = _readCachedEpgGuides(reg);
    final nasneCount = _hasCached(registrationsProvider)
        ? (ref.read(registrationsProvider).value?.length ?? 1)
        : 1;

    String chosen = '';
    for (var attempt = 0; attempt < 12; attempt++) {
      final seed = _commentCounter++ + _rng.nextInt(97);
      chosen = buildNasukaComment(
        hdds: hdds,
        liveStatus: liveStatus,
        recNg: recNg,
        dismissedRecNgKeys: ref.read(dismissedRecNgKeysProvider),
        reg: reg,
        schedules: schedules,
        titles: titles,
        epgGuides: guides,
        nasneCount: nasneCount,
        seed: seed,
      );
      if (!_recentLines.contains(chosen)) break;
    }
    _recentLines.add(chosen);
    if (_recentLines.length > 24) {
      _recentLines.removeAt(0);
    }
    return chosen;
  }

  void _triggerAction(NasukaAction next) {
    _actionTimer?.cancel();
    _action = next;
    _lastNonFloatAction = next;
    _actionSeconds = 0.0;
    _actionDuration = _nasukaActionDurationFor(next);
  }

  void _scheduleNextAction() {
    _actionTimer?.cancel();
    final delayMs = 4200 + _rng.nextInt(2800);
    _actionTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      final st = ref.read(homeAssistantProvider).stage;
      if (st != HomeAssistantStage.idle) return;
      const choices = [
        NasukaAction.wink,
        NasukaAction.flap,
        NasukaAction.spin,
        NasukaAction.swim,
        NasukaAction.hop,
        NasukaAction.peek,
        NasukaAction.barrelRoll,
        NasukaAction.nod,
        NasukaAction.bounceSpin,
        NasukaAction.snooze,
        NasukaAction.blushShy,
        NasukaAction.heartPop,
        NasukaAction.backFloat,
        NasukaAction.figureEight,
        NasukaAction.remoteClick,
        NasukaAction.popcorn,
        NasukaAction.magnifier,
        NasukaAction.sunglasses,
        NasukaAction.headphones,
        NasukaAction.teaBreak,
        NasukaAction.readGuide,
        NasukaAction.ideaBulb,
        NasukaAction.cheerFlag,
        NasukaAction.detective,
        NasukaAction.robotCat,
        NasukaAction.chefHat,
        NasukaAction.heroCape,
        NasukaAction.royalCrown,
        NasukaAction.ninja,
      ];
      var picked = choices[_rng.nextInt(choices.length)];
      if (picked == _lastNonFloatAction) {
        picked = choices[_rng.nextInt(choices.length)];
      }
      _triggerAction(picked);
    });
  }

  void _scheduleNextSpeech() {
    _speechTimer?.cancel();
    final delayMs = 10500 + _rng.nextInt(5500);
    _speechTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      final st = ref.read(homeAssistantProvider).stage;
      if (st != HomeAssistantStage.idle) return;
      if (!_officeBalloonOpen && ref.read(tabIndexProvider) == AppTabs.home) {
        _showComment(_pickNextComment(), triggerAction: true);
      }
      _scheduleNextSpeech();
    });
  }

  void _showComment(String text, {bool triggerAction = false}) {
    _speechHideTimer?.cancel();
    _lastSpokenText = text;
    if (triggerAction &&
        ref.read(homeAssistantProvider).stage == HomeAssistantStage.idle) {
      var nextAct = pickNasukaActionForSpeech(text, _rng);
      if (nextAct == _lastNonFloatAction) {
        nextAct = pickNasukaActionForSpeech('', _rng);
      }
      _triggerAction(nextAct);
    }
    setState(() {
      _speechText = text;
      _speechSeq++;
      _isTypingSpeech = true;
    });
    final runeCount = text.runes.length;
    final displayMs = (2800 + runeCount * 82).clamp(4800, 8600);
    _speechHideTimer = Timer(Duration(milliseconds: displayMs), () {
      if (!mounted) return;
      setState(() {
        _speechText = null;
        _isTypingSpeech = false;
      });
    });
  }

  void _handleInteractiveTap() {
    _entrySpeechTimer?.cancel();
    _entrySpeechTimer = null;
    if (_officeBalloonOpen) {
      _closeOfficeBalloon();
      return;
    }
    final text = _pickNextComment();
    _showComment(text, triggerAction: true);
    _scheduleNextSpeech();
  }

  void _handleShowcaseCycle() {
    _entrySpeechTimer?.cancel();
    _entrySpeechTimer = null;
    if (!_showcaseCursorInitialized) {
      _showcaseCursor = _rng.nextInt(nasukaShowcaseActions.length);
      _showcaseCursorInitialized = true;
    }
    var nextAction =
        nasukaShowcaseActions[_showcaseCursor % nasukaShowcaseActions.length];
    _showcaseCursor = (_showcaseCursor + 1) % nasukaShowcaseActions.length;
    if (nextAction == _lastNonFloatAction) {
      nextAction =
          nasukaShowcaseActions[_showcaseCursor % nasukaShowcaseActions.length];
      _showcaseCursor = (_showcaseCursor + 1) % nasukaShowcaseActions.length;
    }
    _triggerAction(nextAction);
    final line = buildNasukaShowcaseComment(
      nextAction,
      seed: _commentCounter++ + _rng.nextInt(31),
    );
    _showComment(line, triggerAction: false);
    _scheduleNextSpeech();
  }

  void _handleReplayLastSpeech() {
    _entrySpeechTimer?.cancel();
    _entrySpeechTimer = null;
    final last = _lastSpokenText;
    if (last == null || last.isEmpty) {
      _handleInteractiveTap();
      return;
    }
    if (ref.read(homeAssistantProvider).stage == HomeAssistantStage.idle) {
      _triggerAction(pickNasukaActionForSpeech(last, _rng));
    }
    _showComment(last, triggerAction: false);
    _scheduleNextSpeech();
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (!mounted) return false;
    if (ref.read(tabIndexProvider) != AppTabs.home) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    final stage = ref.read(homeAssistantProvider).stage;
    if (stage != HomeAssistantStage.idle &&
        stage != HomeAssistantStage.entering) {
      return false;
    }
    if (_officeBalloonOpen) return false;

    final editing =
        FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    final action = resolveNasukaRemoteShortcut(event, isEditingText: editing);
    if (action == null) return false;

    switch (action) {
      case NasukaRemoteShortcutAction.speakNext:
        _handleInteractiveTap();
      case NasukaRemoteShortcutAction.cycleShowcase:
        _handleShowcaseCycle();
      case NasukaRemoteShortcutAction.replayLast:
        _handleReplayLastSpeech();
    }
    return true;
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    final dtSec = _lastTick == Duration.zero
        ? (1.0 / 60.0)
        : ((elapsed - _lastTick).inMicroseconds / 1000000.0).clamp(0.0, 1.0);
    _lastTick = elapsed;

    final state = ref.read(homeAssistantProvider);
    if (state.stage == HomeAssistantStage.hidden) {
      _syncTicker(state.stage, false);
      return;
    }

    _idleTime += dtSec;

    if (state.stage == HomeAssistantStage.entering) {
      _stageSeconds += dtSec;
      if (_stageSeconds >= _enterDuration.inMilliseconds / 1000.0) {
        _emitPose(HomeAssistantStage.entering);
        ref.read(homeAssistantProvider.notifier).markEntered();
        return;
      }
    } else if (state.stage == HomeAssistantStage.exiting) {
      _stageSeconds += dtSec;
      if (_stageSeconds >= _exitDuration.inMilliseconds / 1000.0) {
        _emitPose(HomeAssistantStage.exiting);
        ref.read(homeAssistantProvider.notifier).markExited();
        return;
      }
    } else if (_action != NasukaAction.float) {
      _actionSeconds += dtSec;
      if (_actionSeconds >= _actionDuration) {
        _action = NasukaAction.float;
        _actionSeconds = 0.0;
        _scheduleNextAction();
      }
    }

    _emitPose(state.stage);
  }

  void _emitPose(HomeAssistantStage stage) {
    final stageProgress = switch (stage) {
      HomeAssistantStage.entering =>
        (_stageSeconds / (_enterDuration.inMilliseconds / 1000.0)).clamp(0.0, 1.0),
      HomeAssistantStage.exiting =>
        (_stageSeconds / (_exitDuration.inMilliseconds / 1000.0)).clamp(0.0, 1.0),
      _ => 0.0,
    };
    final actionProgress = _action == NasukaAction.float || _actionDuration <= 0
        ? 0.0
        : (_actionSeconds / _actionDuration).clamp(0.0, 1.0);
    _poseNotifier.value = Nasuka3dPose(
      stage: stage,
      stageProgress: stageProgress,
      idleTime: _idleTime,
      action: _action,
      actionProgress: actionProgress,
      speaking:
          _speechText != null &&
          _isTypingSpeech &&
          stage != HomeAssistantStage.exiting &&
          stage != HomeAssistantStage.dismissingAuto,
      sad:
          stage == HomeAssistantStage.exiting ||
          (stage == HomeAssistantStage.dismissingAuto && _autoDismissSad),
    );
  }

  void _openOfficeBalloon() {
    if (_officeBalloonOpen) return;
    _speechHideTimer?.cancel();
    setState(() {
      _speechText = null;
      _officeBalloonOpen = true;
    });
  }

  void _closeOfficeBalloon() {
    if (!_officeBalloonOpen) return;
    setState(() => _officeBalloonOpen = false);
  }

  void _triggerDismissFromOffice() {
    setState(() {
      _officeBalloonOpen = false;
      _speechText = null;
      _autoDismissSad = false;
    });
    ref.read(homeAssistantProvider.notifier).startDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final assistant = ref.watch(homeAssistantProvider);
    final isTv = ref.watch(uiControlModeProvider).isTv;
    final tickerEnabled = TickerMode.valuesOf(context).enabled;

    _handleStageTransition(assistant);
    _syncTicker(assistant.stage, tickerEnabled);

    if (assistant.stage == HomeAssistantStage.hidden) {
      return const SizedBox.shrink();
    }

    final width = MediaQuery.sizeOf(context).width;
    final charSize = width < 480
        ? const Size(132, 116)
        : const Size(164, 144);
    // Nasuka's head sits slightly left-of-center (~56% from the right edge of charSize).
    final double tailTipFromRight = charSize.width * 0.56;
    final showAutoDismissBalloon =
        assistant.stage == HomeAssistantStage.dismissingAuto;
    final showInteractiveOfficeBalloon =
        !isTv &&
        _officeBalloonOpen &&
        assistant.stage != HomeAssistantStage.exiting &&
        assistant.stage != HomeAssistantStage.dismissingAuto;

    Widget buildCharacterArea({required bool interactive}) {
      final canvas = RepaintBoundary(
        child: SizedBox(
          width: charSize.width,
          height: charSize.height,
          child: ValueListenableBuilder<Nasuka3dPose>(
            valueListenable: _poseNotifier,
            builder: (context, pose, _) => CustomPaint(
              painter: Nasuka3dPainter(pose: pose),
              size: charSize,
            ),
          ),
        ),
      );
      if (!interactive) return canvas;
      return GestureDetector(
        key: const ValueKey('nasukaCharacterTapTarget'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (assistant.stage == HomeAssistantStage.exiting ||
              assistant.stage == HomeAssistantStage.dismissingAuto) {
            return;
          }
          _handleInteractiveTap();
        },
        onLongPress: () {
          if (assistant.stage == HomeAssistantStage.exiting ||
              assistant.stage == HomeAssistantStage.dismissingAuto) {
            return;
          }
          _openOfficeBalloon();
        },
        onSecondaryTap: () {
          if (assistant.stage == HomeAssistantStage.exiting ||
              assistant.stage == HomeAssistantStage.dismissingAuto) {
            return;
          }
          _openOfficeBalloon();
        },
        child: canvas,
      );
    }

    final content = ValueListenableBuilder<bool>(
      valueListenable: widget.avoidBottomListenable,
      builder: (context, avoidBottom, _) {
        final double bottomOffset =
            (avoidBottom ? 124 : 12) + MediaQuery.paddingOf(context).bottom;
        return AnimatedPositioned(
          key: const ValueKey('nasukaOverlayPosition'),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          right: 12,
          bottom: bottomOffset,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (showAutoDismissBalloon)
                _ClassicOfficeBalloon(
                  key: ValueKey('nasukaAutoDismissBalloon_${assistant.triggerSeq}'),
                  tailTipFromRight: tailTipFromRight,
                  autoPlayDismiss: true,
                  onSearchPressedVisual: () {
                    if (!mounted) return;
                    setState(() => _autoDismissSad = true);
                    _emitPose(ref.read(homeAssistantProvider).stage);
                  },
                  onDismissTriggered: _triggerDismissFromOffice,
                )
              else if (showInteractiveOfficeBalloon)
                _ClassicOfficeBalloon(
                  tailTipFromRight: tailTipFromRight,
                  onDismissTriggered: _triggerDismissFromOffice,
                )
              else if (_speechText != null &&
                  assistant.stage != HomeAssistantStage.exiting)
                _NasukaSpeechBubble(
                  key: ValueKey('nasukaSpeechBubble_$_speechSeq'),
                  text: _speechText!,
                  tailTipFromRight: tailTipFromRight,
                  onTypingFinished: () {
                    if (!mounted || !_isTypingSpeech) return;
                    setState(() => _isTypingSpeech = false);
                  },
                ),
              Align(
                heightFactor: 0.88,
                alignment: Alignment.bottomCenter,
                child: buildCharacterArea(interactive: !isTv),
              ),
            ],
          ),
        );
      },
    );

    if (isTv) {
      return ExcludeFocus(
        excluding: true,
        child: IgnorePointer(
          ignoring: true,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [content],
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (showInteractiveOfficeBalloon)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _closeOfficeBalloon,
            ),
          ),
        content,
      ],
    );
  }
}

class _NasukaSpeechBubble extends StatefulWidget {
  const _NasukaSpeechBubble({
    super.key,
    required this.text,
    required this.tailTipFromRight,
    this.onTypingFinished,
  });

  final String text;
  final double tailTipFromRight;
  final VoidCallback? onTypingFinished;

  @override
  State<_NasukaSpeechBubble> createState() => _NasukaSpeechBubbleState();
}

class _NasukaSpeechBubbleState extends State<_NasukaSpeechBubble> {
  Timer? _stepTimer;
  late List<int> _runes;
  int _visibleCount = 0;

  @override
  void initState() {
    super.initState();
    _runes = widget.text.runes.toList(growable: false);
    _visibleCount = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stepTimer == null && _visibleCount < _runes.length) {
      final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (disableAnim) {
        _visibleCount = _runes.length;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onTypingFinished?.call();
        });
      } else {
        _scheduleNextChar(const Duration(milliseconds: 28));
      }
    }
  }

  @override
  void didUpdateWidget(covariant _NasukaSpeechBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _stepTimer?.cancel();
      _stepTimer = null;
      _runes = widget.text.runes.toList(growable: false);
      final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (disableAnim) {
        _visibleCount = _runes.length;
        widget.onTypingFinished?.call();
      } else {
        _visibleCount = 0;
        _scheduleNextChar(const Duration(milliseconds: 28));
      }
    }
  }

  void _scheduleNextChar(Duration delay) {
    _stepTimer?.cancel();
    _stepTimer = Timer(delay, () {
      if (!mounted) return;
      if (_visibleCount >= _runes.length) {
        widget.onTypingFinished?.call();
        return;
      }
      final nextChar = String.fromCharCode(_runes[_visibleCount]);
      setState(() => _visibleCount++);
      if (_visibleCount >= _runes.length) {
        widget.onTypingFinished?.call();
        return;
      }
      final isPausePunct =
          nextChar == '。' ||
          nextChar == '、' ||
          nextChar == '！' ||
          nextChar == '？' ||
          nextChar == '…' ||
          nextChar == '♪';
      _scheduleNextChar(Duration(milliseconds: isPausePunct ? 95 : 34));
    });
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const baseStyle = TextStyle(
      color: Color(0xFF111111),
      fontSize: 12.5,
      height: 1.32,
    );
    return _UnifiedSpeechBalloon(
      tailTipFromRight: widget.tailTipFromRight,
      minWidth: math.max(156.0, widget.tailTipFromRight + 36.0),
      maxWidth: 256.0,
      shadowBlur: 6.0,
      child: Text.rich(
        TextSpan(
          style: baseStyle,
          children: buildNasukaSpeechSpans(
            widget.text,
            visibleChars: _visibleCount,
            baseStyle: baseStyle,
          ),
        ),
      ),
    );
  }
}

class _ClassicOfficeBalloon extends StatefulWidget {
  const _ClassicOfficeBalloon({
    super.key,
    required this.onDismissTriggered,
    required this.tailTipFromRight,
    this.autoPlayDismiss = false,
    this.onSearchPressedVisual,
  });

  final VoidCallback onDismissTriggered;
  final double tailTipFromRight;
  final bool autoPlayDismiss;
  final VoidCallback? onSearchPressedVisual;

  @override
  State<_ClassicOfficeBalloon> createState() => _ClassicOfficeBalloonState();
}

class _ClassicOfficeBalloonState extends State<_ClassicOfficeBalloon> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  Timer? _typeTimer;
  Timer? _caretTimer;
  Timer? _autoDelayTimer;
  Timer? _autoPressTimer;
  Timer? _autoSubmitTimer;
  int _typedLength = 0;
  bool _optionsMenuVisible = false;
  bool _searchButtonPressed = false;
  bool _caretVisible = true;

  String get _lockedText => nasukaDismissQuery.substring(0, _typedLength);

  @override
  void initState() {
    super.initState();
    if (widget.autoPlayDismiss) {
      _caretTimer = Timer.periodic(const Duration(milliseconds: 450), (_) {
        if (!mounted) return;
        setState(() => _caretVisible = !_caretVisible);
      });
      _autoDelayTimer = Timer(const Duration(milliseconds: 350), _startTyping);
    } else {
      _startTyping();
    }
  }

  void _startTyping() {
    final step = widget.autoPlayDismiss
        ? const Duration(milliseconds: 130)
        : const Duration(milliseconds: 75);
    _typeTimer = Timer.periodic(step, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_typedLength >= nasukaDismissQuery.length) {
        timer.cancel();
        _typeTimer = null;
        if (widget.autoPlayDismiss) {
          _scheduleAutoSearchPress();
        }
        return;
      }
      setState(() {
        _typedLength++;
        if (!widget.autoPlayDismiss) {
          _syncControllerToLockedText();
        }
      });
    });
  }

  void _scheduleAutoSearchPress() {
    _autoPressTimer?.cancel();
    _autoPressTimer = Timer(const Duration(milliseconds: 550), () {
      if (!mounted) return;
      setState(() => _searchButtonPressed = true);
      widget.onSearchPressedVisual?.call();
      _autoSubmitTimer?.cancel();
      _autoSubmitTimer = Timer(const Duration(milliseconds: 420), () {
        if (!mounted) return;
        widget.onDismissTriggered();
      });
    });
  }

  @override
  void dispose() {
    _typeTimer?.cancel();
    _typeTimer = null;
    _caretTimer?.cancel();
    _caretTimer = null;
    _autoDelayTimer?.cancel();
    _autoDelayTimer = null;
    _autoPressTimer?.cancel();
    _autoPressTimer = null;
    _autoSubmitTimer?.cancel();
    _autoSubmitTimer = null;
    _controller.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _syncControllerToLockedText() {
    final target = _lockedText;
    _controller.value = TextEditingValue(
      text: target,
      selection: TextSelection.collapsed(offset: target.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: _UnifiedSpeechBalloon(
        tailTipFromRight: widget.tailTipFromRight,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        minWidth: 258.0,
        maxWidth: 268.0,
        shadowBlur: 8.0,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '何について調べますか？',
              style: TextStyle(
                color: Color(0xFF111111),
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(
                  color: const Color(0xFF7F9DB9),
                  width: 1.2,
                ),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 4,
              ),
              child: widget.autoPlayDismiss
                  ? ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 34),
                      child: Text(
                        '$_lockedText${_caretVisible ? '|' : ''}',
                        key: const ValueKey('nasukaAutoDismissInputText'),
                        maxLines: 2,
                        style: const TextStyle(
                          color: Color(0xFF111111),
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    )
                  : TextField(
                      key: const ValueKey('nasukaOfficeInput'),
                      controller: _controller,
                      focusNode: _inputFocusNode,
                      maxLines: 2,
                      minLines: 2,
                      cursorColor: const Color(0xFF111111),
                      style: const TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 13,
                        height: 1.3,
                      ),
                      inputFormatters: [
                        _LockedPrefixInputFormatter(() => _lockedText),
                      ],
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _ClassicWinButton(
                  key: const ValueKey('nasukaOfficeOptionsButton'),
                  prefix: 'オプション(',
                  hotkey: 'O',
                  suffix: ')',
                  onPressed: widget.autoPlayDismiss
                      ? null
                      : () {
                          setState(
                            () => _optionsMenuVisible = !_optionsMenuVisible,
                          );
                        },
                ),
                _ClassicWinButton(
                  key: const ValueKey('nasukaOfficeSearchButton'),
                  prefix: '検索(',
                  hotkey: 'S',
                  suffix: ')',
                  pressed: _searchButtonPressed,
                  onPressed: widget.autoPlayDismiss
                      ? null
                      : widget.onDismissTriggered,
                ),
              ],
            ),
            if (_optionsMenuVisible) ...[
              const SizedBox(height: 6),
              Container(
                width: 120,
                decoration: BoxDecoration(
                  color: const Color(0xFFF6F5EE),
                  border: Border.all(
                    color: const Color(0xFF666666),
                    width: 1.0,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 3,
                      offset: Offset(1, 2),
                    ),
                  ],
                ),
                child: InkWell(
                  key: const ValueKey('nasukaOfficeSayonaraItem'),
                  onTap: widget.onDismissTriggered,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Text(
                      'さようなら',
                      style: TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LockedPrefixInputFormatter extends TextInputFormatter {
  _LockedPrefixInputFormatter(this.readTarget);

  final String Function() readTarget;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final target = readTarget();
    return TextEditingValue(
      text: target,
      selection: TextSelection.collapsed(offset: target.length),
    );
  }
}

class _ClassicWinButton extends StatelessWidget {
  const _ClassicWinButton({
    super.key,
    required this.prefix,
    required this.hotkey,
    required this.suffix,
    required this.onPressed,
    this.pressed = false,
  });

  final String prefix;
  final String hotkey;
  final String suffix;
  final VoidCallback? onPressed;
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPressed,
      child: Transform.translate(
        offset: pressed ? const Offset(0, 1) : Offset.zero,
        child: Container(
          constraints: const BoxConstraints(minWidth: 96),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: pressed ? const Color(0xFFDDDCD0) : const Color(0xFFF3F2E8),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: pressed ? const Color(0xFF222222) : const Color(0xFF555555),
              width: pressed ? 1.4 : 1.0,
            ),
            boxShadow: pressed
                ? const []
                : const [
                    BoxShadow(
                      color: Color(0x22000000),
                      blurRadius: 1,
                      offset: Offset(0, 1),
                    ),
                  ],
          ),
          alignment: Alignment.center,
          child: Text.rich(
            TextSpan(
              style: const TextStyle(color: Color(0xFF111111), fontSize: 12),
              children: [
                TextSpan(text: prefix),
                TextSpan(
                  text: hotkey,
                  style: const TextStyle(decoration: TextDecoration.underline),
                ),
                TextSpan(text: suffix),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnifiedSpeechBalloon extends StatelessWidget {
  const _UnifiedSpeechBalloon({
    required this.child,
    required this.tailTipFromRight,
    this.tailTipFraction,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    this.minWidth = 0.0,
    this.maxWidth = 260.0,
    this.shadowBlur = 6.0,
  });

  static const double _tailHeight = 14.0;
  static const double _borderRadius = 10.0;

  final Widget child;
  final double tailTipFromRight;
  final double? tailTipFraction;
  final EdgeInsetsGeometry padding;
  final double minWidth;
  final double maxWidth;
  final double shadowBlur;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: minWidth, maxWidth: maxWidth),
      child: CustomPaint(
        painter: _UnifiedBalloonPainter(
          tailTipFromRight: tailTipFromRight,
          tailTipFraction: tailTipFraction,
          shadowBlur: shadowBlur,
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: _tailHeight),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _UnifiedBalloonPainter extends CustomPainter {
  const _UnifiedBalloonPainter({
    required this.tailTipFromRight,
    this.tailTipFraction,
    required this.shadowBlur,
  });

  static const double _tailHeight = _UnifiedSpeechBalloon._tailHeight;
  static const double _borderRadius = _UnifiedSpeechBalloon._borderRadius;

  final double tailTipFromRight;
  final double? tailTipFraction;
  final double shadowBlur;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= _tailHeight) return;
    final bodyBottom = math.max(_borderRadius * 2 + 2.0, size.height - _tailHeight);
    final r = math.min(_borderRadius, math.min(size.width * 0.25, bodyBottom * 0.4));
    final double tipX;
    final double baseLeft;
    final double baseRight;
    if (tailTipFraction != null) {
      tipX = (size.width * tailTipFraction!).clamp(
        r + 12.0,
        size.width - r - 12.0,
      );
      baseLeft = (tipX - 6.5).clamp(r + 2.0, size.width - r - 14.0);
      baseRight = (tipX + 6.5).clamp(baseLeft + 8.0, size.width - r - 2.0);
    } else {
      tipX = (size.width - tailTipFromRight).clamp(
        r + 18.0,
        size.width - r - 4.0,
      );
      baseRight = (tipX - 1.0).clamp(r + 14.0, size.width - r - 2.0);
      baseLeft = (baseRight - 13.0).clamp(r + 2.0, baseRight - 8.0);
    }

    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(size.width - r, 0)
      ..arcToPoint(
        Offset(size.width, r),
        radius: Radius.circular(r),
        clockwise: true,
      )
      ..lineTo(size.width, bodyBottom - r)
      ..arcToPoint(
        Offset(size.width - r, bodyBottom),
        radius: Radius.circular(r),
        clockwise: true,
      )
      ..lineTo(baseRight, bodyBottom)
      ..lineTo(tipX, size.height)
      ..lineTo(baseLeft, bodyBottom)
      ..lineTo(r, bodyBottom)
      ..arcToPoint(
        Offset(0, bodyBottom - r),
        radius: Radius.circular(r),
        clockwise: true,
      )
      ..lineTo(0, r)
      ..arcToPoint(
        Offset(r, 0),
        radius: Radius.circular(r),
        clockwise: true,
      )
      ..close();

    canvas.drawPath(
      path.shift(const Offset(1.5, 2.5)),
      Paint()
        ..color = const Color(0x38000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowBlur),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFFFFCC)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF1E1E1E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _UnifiedBalloonPainter oldDelegate) =>
      oldDelegate.tailTipFromRight != tailTipFromRight ||
      oldDelegate.tailTipFraction != tailTipFraction ||
      oldDelegate.shadowBlur != shadowBlur;
}

/// Compact 3D Nasuka companion shown above loading / buffering overlays when
/// Nasuka is enabled and waiting takes longer than [delay].
///
/// While unrevealed or unmounted, its [Ticker] stays stopped so normal video
/// playback incurs zero animation overhead.
class NasukaLoadingCompanion extends StatefulWidget {
  const NasukaLoadingCompanion({
    super.key,
    required this.isBuffering,
    required this.isChasePlayback,
    this.delay = const Duration(seconds: 2),
    this.compact = false,
  });

  final bool isBuffering;
  final bool isChasePlayback;
  final Duration delay;
  final bool compact;

  @override
  State<NasukaLoadingCompanion> createState() => _NasukaLoadingCompanionState();
}

class _NasukaLoadingCompanionState extends State<NasukaLoadingCompanion>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Timer? _revealTimer;
  Timer? _speechRotateTimer;
  Duration _lastTick = Duration.zero;
  double _idleTime = 0.0;
  double _actionSeconds = 0.0;
  double _actionDuration = 2.6;
  NasukaAction _action = NasukaAction.swim;
  bool _revealed = false;
  int _seed = 0;

  final math.Random _rng = math.Random();
  final ValueNotifier<Nasuka3dPose> _poseNotifier = ValueNotifier<Nasuka3dPose>(
    const Nasuka3dPose(
      stage: HomeAssistantStage.idle,
      stageProgress: 1.0,
      idleTime: 0.0,
      action: NasukaAction.swim,
      actionProgress: 0.0,
      speaking: true,
    ),
  );

  @override
  void initState() {
    super.initState();
    _seed = _rng.nextInt(10000);
    _ticker = createTicker(_onTick);
    if (widget.delay <= Duration.zero) {
      _revealNow();
    } else {
      _revealTimer = Timer(widget.delay, _revealNow);
    }
  }

  void _revealNow() {
    if (!mounted || _revealed) return;
    setState(() {
      _revealed = true;
    });
    if (!_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
    _speechRotateTimer = Timer.periodic(const Duration(milliseconds: 4500), (
      _,
    ) {
      if (!mounted) return;
      setState(() {
        _seed += 1;
      });
    });
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastTick = elapsed;
    _idleTime += dt;
    _actionSeconds += dt;
    if (_actionSeconds >= _actionDuration) {
      _actionSeconds = 0.0;
      const cycle = <NasukaAction>[
        NasukaAction.swim,
        NasukaAction.hop,
        NasukaAction.flap,
        NasukaAction.peek,
        NasukaAction.bounceSpin,
        NasukaAction.nod,
        NasukaAction.barrelRoll,
        NasukaAction.wink,
        NasukaAction.remoteClick,
        NasukaAction.popcorn,
        NasukaAction.cheerFlag,
        NasukaAction.headphones,
        NasukaAction.teaBreak,
        NasukaAction.ideaBulb,
        NasukaAction.detective,
        NasukaAction.robotCat,
        NasukaAction.heroCape,
        NasukaAction.ninja,
        NasukaAction.figureEight,
        NasukaAction.spin,
      ];
      _action = cycle[(_seed + _idleTime.floor()) % cycle.length];
      _actionDuration = _nasukaActionDurationFor(_action);
    }
    _poseNotifier.value = Nasuka3dPose(
      stage: HomeAssistantStage.idle,
      stageProgress: 1.0,
      idleTime: _idleTime,
      action: _action,
      actionProgress: (_actionSeconds / _actionDuration).clamp(0.0, 1.0),
      speaking: true,
    );
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _speechRotateTimer?.cancel();
    _ticker.dispose();
    _poseNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_revealed) return const SizedBox.shrink();
    final charW = widget.compact ? 76.0 : 96.0;
    final charH = widget.compact ? 66.0 : 84.0;
    final line = buildNasukaLoadingComment(
      isBuffering: widget.isBuffering,
      isChasePlayback: widget.isChasePlayback,
      seed: _seed,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _UnifiedSpeechBalloon(
            tailTipFromRight: 0,
            tailTipFraction: 0.46,
            maxWidth: widget.compact ? 230 : 280,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            child: Text(
              line,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: const Color(0xFF1A1A1A),
                fontSize: widget.compact ? 11.5 : 12.5,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            width: charW,
            height: charH,
            child: ValueListenableBuilder<Nasuka3dPose>(
              valueListenable: _poseNotifier,
              builder: (context, pose, _) => CustomPaint(
                size: Size(charW, charH),
                painter: Nasuka3dPainter(pose: pose),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
