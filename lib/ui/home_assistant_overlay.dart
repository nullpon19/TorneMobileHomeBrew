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

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'home_assistant_3d.dart';
import 'multi_nasne_policy.dart';

const String nasukaDismissQuery = 'お前を消す方法';

String _clipNasukaTitle(String raw, {int maxLen = 16}) {
  final cleaned = raw
      .replaceAll(RegExp(r'[\[［【](?:字|デ|二|多|解|新|終|再|初|無|Ｓ|S|Ｈ|H|Ｎ|N|吹)[\]］】]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final base = cleaned.isEmpty ? raw.trim() : cleaned;
  return base.length > maxLen ? '${base.substring(0, maxLen)}…' : base;
}

String? _nasukaTopicQuip(String rawTitle, String? genre, {required bool isSchedule}) {
  final t = '${rawTitle.toLowerCase()} ${(genre ?? '').toLowerCase()}';
  final clipped = _clipNasukaTitle(rawTitle);
  if (t.contains('アニメ') || t.contains('anime') || t.contains('特撮')) {
    return isSchedule
        ? 'アニメの「$clipped」予約してるんナスね♪ オイラもいっしょに観たいナス〜！'
        : '「$clipped」の録画発見ナス！アニメタイム最高ナスよね〜♪';
  }
  if (t.contains('映画') || t.contains('シネマ') || t.contains('ロードショー')) {
    return isSchedule
        ? '映画「$clipped」の予約ナスね！ポップコーン用意して待つナスよ〜♪'
        : '録画してる映画「$clipped」、休日にじっくり観るのも素敵ナスね〜！';
  }
  if (t.contains('スポーツ') ||
      t.contains('野球') ||
      t.contains('サッカー') ||
      t.contains('バスケ') ||
      t.contains('ラグビー') ||
      t.contains('相撲') ||
      t.contains('ゴルフ') ||
      t.contains('試合')) {
    return isSchedule
        ? '「$clipped」の予約ナスね！オイラもひれパタパタで全力応援するナス！'
        : '「$clipped」の名勝負、もうチェックしたナスか？ワクワクするナスね〜♪';
  }
  if (t.contains('グルメ') ||
      t.contains('料理') ||
      t.contains('めし') ||
      t.contains('飯') ||
      t.contains('旅') ||
      t.contains('散歩') ||
      t.contains('さんぽ')) {
    return isSchedule
        ? '「$clipped」予約してるナス〜！観てたらおなかすいちゃいそうナス…♪'
        : '「$clipped」っておいしそう＆楽しそうナス〜！夜中に観ると飯テロナスよ！';
  }
  if (t.contains('音楽') || t.contains('ライブ') || t.contains('ミュージック') || t.contains('歌')) {
    return isSchedule
        ? '「$clipped」予約ばっちりナスね♪ オイラもノリノリで泳いじゃうナス〜！'
        : '「$clipped」の録画あるナスよ！リズムに合わせてぷかぷかするナス〜♪';
  }
  if (t.contains('ドラマ')) {
    return isSchedule
        ? 'ドラマ「$clipped」の予約ナスね！続きが気になりすぎるナス〜！'
        : 'ドラマ「$clipped」が待ってるナスよ〜！ハンカチ用意して観るナスか？♪';
  }
  if (t.contains('ニュース') || t.contains('報道') || t.contains('ワイド')) {
    return isSchedule
        ? '「$clipped」もしっかり予約してるんナスね！情報通でえらいナス〜♪'
        : '「$clipped」で最新チェックナスね！キミってしっかり者ナス〜♪';
  }
  if (t.contains('動物') || t.contains('ねこ') || t.contains('いぬ') || t.contains('猫') || t.contains('犬') || t.contains('自然')) {
    return isSchedule
        ? '「$clipped」予約してるんナスね♪ オイラみたいなカワイイ子も出るナスか〜？'
        : '「$clipped」観て癒やされるのもいいナスよね〜♪ オイラもモフられたいナス！';
  }
  if (t.contains('バラエティ') || t.contains('お笑い') || t.contains('クイズ')) {
    return isSchedule
        ? '「$clipped」予約中ナスね！いっぱい笑って元気チャージするナスよ〜♪'
        : '疲れたときは「$clipped」観て笑うのがいちばんナス〜♪';
  }
  return null;
}

/// Builds a cute tornef-inspired Nasuka line ending in "ナス" using already-cached
/// Home / schedule / recorded-title data (zero extra network requests).
String buildNasukaComment({
  DateTime? now,
  List<HddDetail>? hdds,
  LiveStatus? liveStatus,
  List<RecNgItem>? recNg,
  Set<String> dismissedRecNgKeys = const {},
  RegisteredNasne? reg,
  List<RecordSchedule>? schedules,
  List<RecordedTitle>? titles,
  int seed = 0,
}) {
  final current = now ?? DateTime.now();
  final pool = <String>[];

  if (hdds != null) {
    for (final d in hdds) {
      final info = d.info;
      if (info == null || info.totalBytes <= 0) continue;
      final freeRatio = info.freeBytes / info.totalBytes;
      if (freeRatio < 0.15) {
        pool.addAll(const [
          'HDD の空きがピンチナス！そろそろ整理するナスよ…',
          'HDD がパンパン気味ナス…！大事な番組の前に整理してあげるナスよ〜',
          '残り容量が赤信号ナス！そろそろお掃除タイムナスね〜！',
        ]);
      } else if (freeRatio < 0.50) {
        pool.addAll(const [
          'HDD がいい感じににぎやかになってきたナス〜♪ 録画消化も楽しむナス！',
          '録りためた番組、そろそろ一気見するチャンスナスよ〜♪',
        ]);
      } else {
        pool.addAll(const [
          'HDD の空き、まだまだ余裕ナス！録りまくるナス〜♪',
          'HDD が広々してるナス〜！気になる番組はどんどん予約しちゃおナス！',
          '空き容量たっぷりナス！映画も連ドラもドンと来いナス〜♪',
        ]);
      }
      break;
    }
  }

  if (recNg != null && reg != null) {
    final visibleNg = recNg
        .where((item) => !dismissedRecNgKeys.contains(recNgDismissKey(reg, item)))
        .length;
    if (visibleNg > 0) {
      pool.addAll([
        '録画失敗が $visibleNg 件あるみたいナス…確認しておくナス！',
        'おっと、録画失敗が $visibleNg 件見つかったナス！チェックしてあげるナスよ！',
        '録画できなかった番組が $visibleNg 件あるナス…次こそバッチリ録るナス！',
      ]);
    }
  }

  if (schedules != null && schedules.isNotEmpty) {
    final upcoming = schedules
        .where((s) => s.start.isAfter(current))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    if (upcoming.isNotEmpty) {
      final next = upcoming.first;
      final nextTitle = next.title?.trim();
      final diffMin = next.start.difference(current).inMinutes;
      if (nextTitle != null && nextTitle.isNotEmpty) {
        final clipped = _clipNasukaTitle(nextTitle);
        if (diffMin <= 120) {
          final minLabel = diffMin < 1 ? 'もうすぐ' : 'あと約 $diffMin 分で';
          pool.add('$minLabel「$clipped」の録画が始まるナス〜！ソワソワしてきたナス♪');
        } else {
          pool.add('次の予約は「$clipped」ナスね！たのしみすぎて待ちきれないナス〜♪');
        }
      }
      final picked = upcoming[seed.abs() % upcoming.length];
      final pickedTitle = picked.title?.trim();
      if (pickedTitle != null && pickedTitle.isNotEmpty) {
        final quip = _nasukaTopicQuip(pickedTitle, null, isSchedule: true);
        if (quip != null) {
          pool.add(quip);
        } else {
          final clipped = _clipNasukaTitle(pickedTitle);
          pool.add('「$clipped」を予約してるんナスね♪ センスばっちりナス〜！');
        }
      }
    }

    final hasConflict = schedules.any(
      (s) => s.conflictId != null && s.conflictId!.isNotEmpty,
    );
    if (hasConflict) {
      pool.add('あっ、予約がかぶってる番組があるみたいナス！確認しておくと安心ナスよ〜！');
    }

    pool.addAll([
      '録画予約が ${schedules.length} 件も入ってるナス！たのしみがいっぱいでワクワクナス♪',
      '予約リストに ${schedules.length} 件スタンバイ中ナス！nasne がんばるナスよ〜！',
    ]);
  }

  if (titles != null && titles.isNotEmpty) {
    final nonRecording = titles.where((t) => !t.recordingFlag).toList();
    final resumable = nonRecording
        .where((t) => (t.resumePointSeconds ?? 0) > 60)
        .toList();
    final unwatched = nonRecording
        .where((t) => t.newFlag || t.lastPlaybackTime == null)
        .toList();
    final protected = nonRecording.where((t) => t.protectFlag).toList();

    if (resumable.isNotEmpty) {
      final item = resumable[seed.abs() % resumable.length];
      final clipped = _clipNasukaTitle(item.title);
      pool.addAll([
        '「$clipped」の続き、気になってるんじゃないナスか〜？♪',
        '途中で止めてた「$clipped」、そろそろ続きを観ちゃうナス？',
      ]);
    }
    if (unwatched.isNotEmpty) {
      final item = unwatched[seed.abs() % unwatched.length];
      final clipped = _clipNasukaTitle(item.title);
      pool.addAll([
        '「$clipped」まだ観てないみたいナス？ネタバレ踏む前に観ちゃうナスよ〜！',
        '未視聴の「$clipped」が待ってるナス〜♪ いっしょに観ようナス！',
      ]);
    }
    if (protected.isNotEmpty) {
      final item = protected[seed.abs() % protected.length];
      final clipped = _clipNasukaTitle(item.title);
      pool.add('保護してる「$clipped」、すっごくお気に入りなんナスね〜！大事に守るナス♪');
    }
    if (nonRecording.isNotEmpty) {
      final sample = nonRecording[seed.abs() % nonRecording.length];
      final quip = _nasukaTopicQuip(
        sample.title,
        sample.genre,
        isSchedule: false,
      );
      if (quip != null) pool.add(quip);
    }

    if (unwatched.isNotEmpty) {
      pool.add(
        '録画が ${titles.length} 本あって、未視聴が ${unwatched.length} 本ナス！今日はどれ観ちゃうナスか〜？♪',
      );
    } else {
      pool.add('録画が ${titles.length} 本そろってるナス！お気に入りをもう一回観るのもアリナスよ〜♪');
    }
  }

  final presentTitle = liveStatus?.eitPf.present?.title?.trim();
  if (presentTitle != null && presentTitle.isNotEmpty) {
    final clipped = _clipNasukaTitle(presentTitle);
    pool.addAll([
      'いまは「$clipped」を放送中ナスな〜♪',
      '「$clipped」がやってるナス！ちょっと覗いてみるナスか〜？',
      'テレビでは「$clipped」がオンエア中ナスよ〜！',
    ]);
  }

  final hour = current.hour;
  if (hour >= 5 && hour < 11) {
    pool.addAll(const [
      'おはようございますナス♪ 今日もすてきな番組に出会えるナスな〜！',
      'おはようナス！朝のニュースと天気はもうチェックしたナスか？',
      'いい朝ナス〜！録画予約のチェックも今のうちナスよ♪',
      'ふわぁ…おはようナス！きょうも元気に泳ぎまわるナスよ〜！',
    ]);
  } else if (hour >= 11 && hour < 17) {
    pool.addAll(const [
      'こんにちはナス♪ お昼の番組チェックもおまかせナス！',
      'こんにちはナス！午後のひと休みに録画消化なんてどうナスか〜？',
      'おつかれさまナス！気になる特番、番組表で探してみるナス？♪',
      'ぽかぽか気分でぷかぷか中ナス〜♪ のんびりテレビタイムもいいナスね！',
    ]);
  } else if (hour >= 17 && hour < 23) {
    pool.addAll(const [
      'こんばんはナス♪ 今夜は見逃せない番組あるナスか〜？',
      'こんばんはナス！ゴールデンタイムの録画予約はバッチリナスか？',
      '今日もおつかれさまナス〜♪ ゆっくりテレビ楽しんでほしいナス！',
      'よるごはん食べながら録画を観るのって、しあわせナスよね〜♪',
    ]);
  } else {
    pool.addAll(const [
      'こんな深夜まで起きてるんナスか？夜更かし仲間ナスな〜♪',
      '深夜番組ってなんだか秘密基地みたいでワクワクするナスよね〜！',
      '夜更かしもいいけど、眠くなったら録画してぐっすり寝るナスよ〜！',
      'うとうと…はっ！オイラぜんぜん眠くないナスよ〜！たぶんナス…',
    ]);
  }

  pool.addAll(const [
    'オイラはナスカナス！よろしくナス〜♪',
    'ナスじゃなくてナスカナスよ…たぶん♪',
    '語尾がナスでも野菜じゃないナス！イルカとトリのいいとこ取りナス！',
    'ひれをパタパタして待ってるナス〜♪',
    'くるっと回ると背中もカラフルなんナスよ！見て見てナス〜！',
    'ホームの隅っこ、意外と居心地いいナスな〜♪',
    '5回連打されるとついつい嬉しくなって出てきちゃうんナス…♪',
    '録画タイムシフトなら、ちょっと止めても追っかけられるナスよ！',
    '実況コメントをオンにすると、みんなで見るみたいで楽しいナス〜♪',
    'お気に入りの番組は毎回予約にしておくと録り忘れなしナス！',
    'nasne のチューナーは 1 つナス！裏番組の重なりには気をつけるナスよ〜',
    '見逃しそうなドラマは今のうちに予約チェックしておくナス♪',
    '字幕をオンにすると、聞き取りにくいセリフもバッチリナス！',
    '週末の特番シーズンは HDD の空きチェックが大事ナスよ〜！',
    'ぷかぷか浮いてるの、実はけっこう腹筋つかうんナス…えへへナス',
    '今日もキミのテレビライフを全力サポートするナス〜！',
    'たまには普段見ないチャンネルをザッピングするのも面白いナスよ♪',
    '再生速度をちょっと上げると、録りため消化がはかどるナス！',
    '外から見るときはモバイル画質にすると安定しやすいナスよ〜',
    'あれ、いまオイラのことチラッと見たナスか？照れるナス〜♪',
    '虹色のトサカ、今日もツヤツヤに整えてきたナス！どうナスか？♪',
    'チャプタースキップを使うとテンポよく見られるナスよ！',
    'お気に入り録画は保護しておくと安心ナスね〜♪',
    '今日も nasne が元気に動いてて何よりナス！',
    'ちょっとひと息ついたら、録画一覧をのぞいてみるナス？♪',
    'リモコン操作もタッチ操作も、お好みでどうぞナス〜！',
    'オイラ、水の中でも画面の中でもスイスイ泳げるナスよ！',
    '番組表を眺めてるだけでも時間があっという間ナスな〜♪',
    '次に何を見るか迷ったら、一番古い録画から消化するのもアリナスよ！',
    'よっ、待ってたナス！今日は何を見る気分ナスか〜？♪',
    'ぴょんぴょん跳ねるの、けっこう得意なんナスよ〜！',
    'キミがテレビ観てると、オイラまでうれしくなっちゃうナス♪',
    'PinP にしてみると、オイラのひみつのフレームが見られるかもナス…？♪',
    'ごろーんって回転するの、目が回らないからすごいナスでしょ！',
    'なにかおもしろい番組見つけたら、オイラにも教えてほしいナス〜♪',
    'ちょっとくらい積ん録があっても気にしないナス！マイペースが一番ナスよ♪',
    'おやつと飲み物を用意したら、映画館気分の完成ナス〜！',
    'オイラのウィンク、ちゃんと見てくれたナスか？えへへナス♪',
  ]);

  final idx = seed.abs() % pool.length;
  return pool[idx];
}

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
    ],
    if (isBuffering) ...const [
      'いま一生懸命バッファを貯めてるナス〜！がんばるナス♪',
      'バッファ貯金中ナス！貯まればスムーズに見られるナスよ〜',
      '電波をぎゅっとキャッチ中ナス！がんばれ回線ナス〜！',
      '回線がちょっと混んでるかもナス…もう少しだけ待つナスよ〜！',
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
  ];
  return pool[seed.abs() % pool.length];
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
  int _commentCounter = 0;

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
  }

  @override
  void dispose() {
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
            _showComment('ざっぱーん！オイラはナスカナス！よろしくナス！');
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

  void _scheduleNextAction() {
    _actionTimer?.cancel();
    final delayMs = 4500 + _rng.nextInt(3000);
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
      ];
      _action = choices[_rng.nextInt(choices.length)];
      _actionSeconds = 0.0;
      _actionDuration = switch (_action) {
        NasukaAction.wink => 1.15,
        NasukaAction.flap => 1.35,
        NasukaAction.spin => 1.4,
        NasukaAction.swim => 2.1,
        NasukaAction.hop => 1.45,
        NasukaAction.peek => 1.85,
        NasukaAction.barrelRoll => 1.55,
        NasukaAction.nod => 1.35,
        NasukaAction.bounceSpin => 1.6,
        NasukaAction.snooze => 2.6,
        NasukaAction.float => 1.0,
      };
    });
  }

  void _scheduleNextSpeech() {
    _speechTimer?.cancel();
    final delayMs = 10500 + _rng.nextInt(5500);
    _speechTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      final st = ref.read(homeAssistantProvider).stage;
      if (st != HomeAssistantStage.idle) return;
      if (!_officeBalloonOpen) {
        final reg = widget.reg;
        final text = buildNasukaComment(
          hdds: reg == null ? null : ref.read(hddDetailsProvider(reg)).value,
          liveStatus: reg == null ? null : ref.read(liveStatusProvider(reg)).value,
          recNg: reg == null ? null : ref.read(recNgProvider(reg)).value,
          dismissedRecNgKeys: ref.read(dismissedRecNgKeysProvider),
          reg: reg,
          schedules: reg == null ? null : ref.read(schedulesProvider(reg)).value,
          titles: reg == null
              ? null
              : ref.read(titlesProvider(reg)).value?.titles,
          seed: _commentCounter++,
        );
        _showComment(text);
      }
      _scheduleNextSpeech();
    });
  }

  void _showComment(String text) {
    _speechHideTimer?.cancel();
    setState(() => _speechText = text);
    _speechHideTimer = Timer(const Duration(milliseconds: 5200), () {
      if (!mounted) return;
      setState(() => _speechText = null);
    });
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
          if (_officeBalloonOpen) {
            _closeOfficeBalloon();
          } else {
            _openOfficeBalloon();
          }
        },
        child: canvas,
      );
    }

    final content = ValueListenableBuilder<bool>(
      valueListenable: widget.avoidBottomListenable,
      builder: (context, avoidBottom, _) {
        final double bottomOffset = avoidBottom ? 124 : 12;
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
                  text: _speechText!,
                  tailTipFromRight: tailTipFromRight,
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

class _NasukaSpeechBubble extends StatelessWidget {
  const _NasukaSpeechBubble({
    required this.text,
    required this.tailTipFromRight,
  });

  final String text;
  final double tailTipFromRight;

  @override
  Widget build(BuildContext context) {
    return _UnifiedSpeechBalloon(
      tailTipFromRight: tailTipFromRight,
      minWidth: math.max(150.0, tailTipFromRight + 34.0),
      maxWidth: 248.0,
      shadowBlur: 6.0,
      child: Text(
        text,
        style: const TextStyle(
          color: Color(0xFF111111),
          fontSize: 12.5,
          height: 1.3,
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
        NasukaAction.float,
        NasukaAction.spin,
      ];
      _action = cycle[(_seed + _idleTime.floor()) % cycle.length];
      _actionDuration = switch (_action) {
        NasukaAction.spin => 1.5,
        NasukaAction.flap => 1.4,
        NasukaAction.swim => 2.5,
        NasukaAction.hop => 1.45,
        NasukaAction.peek => 1.8,
        NasukaAction.barrelRoll => 1.55,
        NasukaAction.nod => 1.35,
        NasukaAction.bounceSpin => 1.6,
        NasukaAction.wink => 1.15,
        _ => 2.0,
      };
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
