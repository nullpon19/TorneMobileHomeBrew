# TorneMobileHomeBrew Fire TV 暫定対応 改修ログ (`firetv-mod`)

本ドキュメントは、アップストリーム `mar1mo-41414/TorneMobileHomeBrew` に対する Fire TV Stick 向け暫定対応の変更点・技術的知見・再適用手順をまとめた保守用ログです（認証鍵や端末固有値などの秘密情報は一切含みません）。

---

## 1. 概要・ベースライン

- **アップストリーム元**: `mar1mo-41414/TorneMobileHomeBrew` (`main` コミット `78d74a8`, `v1.5.0+47`)
- **ローカル改修ブランチ**: `firetv-mod`（リモートへはプッシュしないローカル運用）
- **アプリ識別子 (`applicationId`)**: `com.markun.tmhb.firetv`
  - 公式版 (`com.markun.tmhb`) と同一端末へ共存インストール可能にするため分離しています。
- **検証実機・動作前提**:
  - Fire TV Stick (`AFTKRT` / Fire OS 8 / Android 11 SDK 30 / 32-bit `armeabi-v7a` / RAM 約 1.7 GB / `/data` 空き約 6.3 GB)
  - 配信画質: 設定画面でデフォルト画質（初期値 `元画質 (DR)` / `モバイル`）を選択でき、番組詳細・TV視聴詳細でその回のみの画質切替も可能（第 1 弾ではモバイル固定、第 5 弾で任意選択へ拡張）。DTCP-IP over LAN / Tailscale VPN / モバイル回線車載利用を想定。

---

## 2. 時系列の改修履歴

### 第1弾: Fire TV 暫定対応ベース (`1e8c0f4`)
- Fire TV リモコン（D-pad / Select / Back / Up / Down / Left / Right）で実用操作できるよう基盤を整備。
- **アプリ識別子・ランチャー対応**: `applicationId` を `com.markun.tmhb.firetv` に分離、`LEANBACK_LAUNCHER` カテゴリおよび TV バナー (`tv_banner.png`) を追加。
- **ビルド環境整理**: JDK 21 / Flutter SDK / Android SDK 導入時の後片付け手順 (`CLEANUP_BUILD_ENV.md`) を追加。
- **起動時音量 & Tailscale ガード (`lib/app/firetv_helper.dart`, `lib/ui/tailscale_guard.dart`, `MainActivity.kt`)**:
  - アプリ起動時のメディア音量最大化（`setMediaVolumeMax`）。
  - nasne 未到達かつ VPN 未使用時に Tailscale 接続確認・起動誘導を行うガード UI を追加。
- **証明書設定 (`lib/ui/dtcp_credential_screen.dart`)**:
  - 2 カラム入力（Cert / Private Key）＋上部に主要アクションボタンを配置し、`DocumentsUI` が存在しない Fire OS でも読み込めるアプリ内ファイルピッカーを実装（`READ_EXTERNAL_STORAGE` / `MANAGE_EXTERNAL_STORAGE` 経由で `getAppFilesDirPath` / `listCredentialCandidateFiles` / `readFileBytes` を利用）。
- **番組一覧・詳細 (`lib/ui/titles_screen.dart`, `lib/ui/live_screen.dart`)**:
  - Fire TV 向けにサムネイル 1/4 ＋タイトル 3/4 のヘッダー構成と上部再生ボタンへ最適化。
  - 当初は安全のため nasne モバイル画質 (`quality=mobile`) 固定化。
- **再生画面 (`lib/ui/player_screen.dart`, `lib/main.dart`)**:
  - フルスクリーン再生、D-pad リモコンによる再生/一時停止/シーク/チャプター送り/音声切替・情報 OSD、全体的な Amber フォーカス枠 (`_buildTheme`) を実装。

### 第2弾: ビルド時個人プリセット対応 (`a1307e1`)
- `--dart-define-from-file` 経由で個人の DTCP-IP 証明書・秘密鍵・nasne 登録情報をビルド時に注入できる `FireTvPreset` (`lib/app/firetv_preset.dart`) を追加。
- 初回起動時のみ自動投入（`firetv_preset_cred_applied` / `firetv_preset_nasne_applied` フラグで管理）し、手動削除・編集や再復元ボタン (`dtcp_credential_screen.dart`) と共存できるよう設計。

### 第3弾: 実機録画再生 ANR・クラッシュ解消 (`b6cce9a`)
- **事象**: Live は読み込み中くるくるが出ず黒画面のまま待機し、録画再生は音声のみ約 30 秒流れた後、`reason=6 ANR`（メインスレッド CPU 99%）でアプリが落ちる問題を実機ログから特定。
- **原因**: Fire OS 8 (`armeabi-v7a` 32-bit) ＋ Flutter 3.50（UI/プラットフォームスレッド統合）環境では、純粋 Dart の `pointycastle` による AES-128-CBC 復号が DTCP-IP バースト転送時にメインスレッド CPU を占有し続けていた。
- **対策**:
  1. C 言語 FIPS-197 T-table 実装のネイティブ AES-128-CBC (`android/app/src/main/cpp/tmhb_aes.c`, `CMakeLists.txt` `-O3`, `lib/core/dtcp/native_aes.dart`, `dtcp_crypto.dart`) を導入し、`libtmhb_fcntl.so` へ FFI オフロード。
  2. `DtcpProxy` (`lib/core/dtcp/dtcp_proxy.dart`) に 4ms ごとの協調的イベントループ譲歩を追加し、UI/入力応答を確保。
  3. メモリ制約のある Android/Fire TV 向けに初期録画デマクサバッファを軽量化 (`player_cache_policy.dart`: `androidRecordingDemuxerMaxBytes` = 8 MiB / `Back` = 4 MiB)。
  4. `PlayerScreen` に Live/録画共通の初期読み込み＆バッファリング中スピナー表示を追加。

### 第4弾: シークバー HUD・車載用長時間バッファ・無制限自動再接続・中華フォント修正 (`1097fd7`, `a329107`)
1. **録画再生シークバー HUD (`lib/ui/player_screen.dart`, `lib/ui/titles_screen.dart`)**:
   - 下部オーバーレイ型のシークバー HUD（左/右などの操作で表示し 3 秒後に自動消灯、リモコンフォーカスを奪わないため左右連打・長押しが可能）。
   - 操作バッジ、番組タイトル、`現在位置 / 総時間`、残り時間、先読み済みバッファバー、チャプター目盛り、シーク直後のプレビュー＆700ms 保持を表示。nasne メタデータ由来の `knownDuration` フォールバックを `titles_screen.dart` から受け渡し、フル OSD 下部と `_buildSeekBarSection` を共通化（設定中バッファ表示バッジも併記）。
2. **録画・Live 別バッファ時間設定とディスクキャッシュ (`lib/ui/player_cache_policy.dart`, `settings_screen.dart`, `MainActivity.kt`, `bootstrap.dart`, `main.dart`)**:
   - **録画のバッファ時間（先読み）**: `標準 (0秒)` / `30秒` / `1分` / `3分` / `5分`（デフォルト）/ `10分` / `15分` / `30分` / `45分` / `60分` を設定画面「再生」から選択可能。再生開始は約 5 秒 (`cache-pause-wait` <= 5) で素早く始めつつ裏で設定時間まで先読みし、60 秒以上では `cache-on-disk=yes` ＋ `demuxer-cache-dir=<tempDir>/mpv_cache`（前方最大 `1200 MiB`、後方最大 `150 MiB`）を使用。Android `StatFs` (`getCacheAvailableBytes`) により必ず `512 MiB` 以上の空き容量 (`minFreeDiskReserveBytes`) を残存保護。
   - **Live のバッファ時間（遅延再生）**: `標準 (0秒)`（デフォルト）/ `15秒` / `30秒` / `1分` / `3分` / `5分` から選択可能。radiko 風の事前蓄積 (`cache-pause-initial=yes`) 中に「バッファ蓄積中… X / Y秒」＋プログレスバーを表示。
3. **2 段階無制限自動再接続＆Fire TV フォーカス修正 (`lib/core/dtcp/dtcp_proxy.dart`, `dtcp_playback.dart`, `lib/app/providers.dart`, `player_screen.dart`)**:
   - **プロキシ層 (`DtcpProxy` / `DtcpMediaFetcher` / `PlaybackKeySource`)**: Android (`autoReconnect: Platform.isAndroid`) では回数上限を設けず（バックオフ `3秒 -> 5秒 -> 8秒 -> 10秒`、受信再開でリセット）、`resetClient()` ＋ `forceReauthenticate()`（AKE 再認証）で録画/Live 双方を復旧。一時エラー時のタイムシーク維持 (`_isTransientReconnectError`)、Live 再オープン時の `409 Conflict` 回避・旧ハンドラ解放 (`_PlaintextQueue.notify()` / `isSuperseded`)、`bufferOutput = false`（auto-gzip 抑止）も適用。
   - **プレイヤー層 (`PlayerScreen`)**: プレイヤー画面が開いている間は無制限で自動再開カウントダウン＆ウォッチドッグを実行。中断バナー・エラー画面上の明示的な `FocusNode.requestFocus()`、`FocusTraversalGroup`、Select/Enter キー即時再開でリモコン閉じ込めを解消。
4. **Fire OS 中華フォント（「中華グリフ」）対策 (`lib/main.dart`)**:
   - `TmhbApp` の `MaterialApp` に `locale: const Locale('ja', 'JP')`, `supportedLocales: const [Locale('ja', 'JP')]`, `localizationsDelegates: GlobalMaterialLocalizations.delegates` を設定し、`builder` 内でも `DefaultTextStyle.merge(style: const TextStyle(locale: Locale('ja', 'JP')))` を補完。

### 第5弾: 操作性・UI改善（10秒シーク統一・画質選択解除・IME閉じ込め防止・EPG枠フォーカス・ナイトモード）(`58566ca`)
1. **リモコン左右シーク幅を 10 秒へ統一 (`lib/ui/player_screen.dart`)**:
   - `PlayerScreen.rewindStep` (`-10秒`) と `PlayerScreen.forwardStep` (`+10秒`) をどちらも 10 秒に揃えて早送りも 10 秒刻みに統一し、HUD アイコン・OSD ボタンも `Icons.forward_10` / `+10秒` へ更新（バッファ計算および `バッファ: X / 設定 Y` 表示は従来のまま維持）。
2. **再生画質固定の解除と詳細画面での都度切替 (`lib/app/providers.dart`, `settings_screen.dart`, `titles_screen.dart`, `live_screen.dart`)**:
   - `PlaybackQualityNotifier` のモバイル固定ロックを解除し、設定画面「再生」に「デフォルト再生画質」（`元画質 (DR)` / `モバイル`、初期値＝`元画質`、`firetv_default_use_mobile` で永続化・旧固定キーはリセット）を追加。
   - `TitleDetailView` / `LiveChannelDetailView` では「再生」「視聴」ボタン横にその回限りの `SegmentedButton<bool>` を配置し、グローバルのデフォルト設定値を書き換えずに都度切替できるよう変更。
3. **バッファ設定 UI 整理 (`lib/ui/settings_screen.dart`)**:
   - 「Live のバッファ時間（遅延再生）」を上に、「録画のバッファ時間（先読み）」を下に配置変更し、「30〜60分はモバイル回線のギガ消費にご注意ください」および「（車載おすすめ）」表記を削除。
4. **全テキスト入力欄のダイアログ化による `FireTVIME` 閉じ込め防止 (`lib/ui/widgets.dart`, ほか 5 画面計 7 箇所)**:
   - 生の `TextField` を直接配置せず、決定キー／タップ時のみ `_FireTvTextInputDialog` を開く `FireTvTextInputField` を作成。
   - 適用先: `settings_screen.dart`（手動登録 IP/ホスト名）、`dtcp_credential_screen.dart`（証明書・秘密鍵 2 欄）、`titles_screen.dart`（タイトル検索）、`epg_search_screen.dart`（キーワード検索、`autofocus: true` も解除）、`schedule_form.dart`（長さ・条件 ID・録画先 3 欄）。
5. **番組表 (`EpgScreen`) のフォーカス表示をくっきりした太枠線へ変更 (`lib/ui/epg_screen.dart`)**:
   - `_EventTile` を `StatefulWidget` 化し、`InkWell.focusColor` を `Colors.transparent` にして背景色混濁を防いだうえで、`DecoratedBox(position: DecorationPosition.foreground)` による 3px 高コントラスト枠線（ライト時濃アンバー／ナイト時 `amberAccent`）をフォーカス時のみ前面描画。
6. **ナイトモード追加 (`lib/app/providers.dart`, `lib/main.dart`, `settings_screen.dart`)**:
   - `NightModeNotifier` / `nightModeProvider` (`firetv_night_mode`、初期値 `false`＝ライト) を追加し、設定画面「表示」→「ナイトモード」スイッチで即座にダークテーマへ切替可能に拡張（`segmentedButtonTheme` のフォーカス枠もライト/ダーク双方に対応）。

### 第6弾: EPG赤フォーカス枠・録画済み自動番組まとめ・終了確認ダイアログ (`0aa3de7`)
1. **番組表 (`EpgScreen`) ライトモード選択枠を赤に変更 (`lib/ui/epg_screen.dart`)**:
   - `_EventTileState.build` におけるライトモード時の 3px 前面フォーカス枠色を `#D32F2F`（Material Red 700）へ変更（ナイトモード時は `Colors.amberAccent`、背景 `focusColor` は透明のまま維持）。
2. **録画済み一覧の torne mobile 風シリーズ自動まとめ (`lib/app/providers.dart`, `lib/ui/title_list_filter.dart`, `lib/ui/titles_screen.dart`)**:
   - 既定 ON・`firetv_group_titles` で永続化する `GroupTitlesNotifier` / `groupTitlesProvider` と、一覧フィルタバー上の `'番組まとめ'` `FilterChip` を追加。
   - ARIB 番組記号・話数表記 (`#N`, `第N話`, `Vol.N`, `▽▼「『【`, ` 〜` 等) の正規化（パス 1）と、空白・明示区切りおよび 6 文字以上の数字開始境界のみを許可する安全マージ（パス 2）により、単発や別番組の誤統合を防ぎつつ 2 本以上の同シリーズ番組を折りたたみフォルダ `TitleGroup` へ自動集約。
   - フォルダ row (`_TitleGroupTile`) に開/閉フォルダアイコン、シリーズ名、JST 放送期間 (`YYYY/MM/DD 〜 YYYY/MM/DD`)、保護/未視聴 (`NEW`) アイコン、`全 ○ 本`、開閉シェブロンを表示し、選択時はリスト内にインデント＋縦ガイド線付きで各回をインライン展開。
   - フォルダ自体の並び順および展開後の各回順ともに、一覧で選択中の並び替え（録画日時新しい順・古い順・タイトル順）に連動。
3. **戻るボタンによるアプリ終了確認ダイアログ (`lib/ui/app_shell.dart`)**:
   - `AppShell` を `ConsumerStatefulWidget` 化し、ルートを `PopScope(canPop: false)` で保護。子画面・ダイアログが開いていないルート状態で戻るキーを押した場合に `'アプリを終了しますか？'`（初期フォーカス `'キャンセル'`／`'終了する'` で `SystemNavigator.pop()`）を表示し、多重オープンは `_exitDialogOpen` で抑止。

### 第7弾: 録画終端での誤再接続修正と再生完了時自動復帰 (`dd60d62`)
1. **録画正常終了 (EOF) 時のプロキシ無制限再接続防止 (`lib/core/services/dtcp_playback.dart`, `lib/core/dtcp/dtcp_proxy.dart`)**:
   - `DtcpPlaybackEngine._start` から `isLive` を `DtcpProxy.start` へ伝播し、非 Seekable 経路（モバイル画質などサイズ・尺欠如時）でエラー無しの正常 EOF を再接続対象とするのを Live 視聴限定に修正（通信エラー発生時の無制限再接続は維持）。
   - Seekable 録画経路でエラー無し (`producer.error == null`) のまま宣言サイズ (`totalBytes`) 未満でストリームが終わった場合、末尾付近（残り 2 MiB または 2% 以内）の1回確認または 2 回一致で実 EOF バイト (`_eofByte`) を確定して応答を正常クローズするよう修正（以降 `_eofByte` 以降の Range 要求は即 416 を返却）。
2. **プレイヤー終端ガードと再生完了時の自動一覧/詳細復帰 (`lib/ui/player_error_policy.dart`, `lib/ui/player_screen.dart`)**:
   - `isNearRecordedEnd`（録画で残り 8 秒以内、30 秒以下の短尺は 2 秒以内）を追加。
   - `mpv` の `completed=true` 通知時、および終端付近でのバッファ後停止／ストールタイムアウト／末尾エラー時にすべての自動再接続／ストール監視タイマーを止めて正常終了扱いとし、再生画面を閉じて録画一覧／詳細画面へ自動で戻るよう変更（通常のレジューム位置ゼロ報告は従来通り動作、終端での手動一時停止時は停止状態を維持）。

### 第8弾: 再生中 OSD からの番組詳細（半画面スクロール）表示 (`9a63f48`)
1. **OSD「番組詳細」ボタンと上半分スクロールオーバーレイ (`lib/ui/player_screen.dart`)**:
   - 番組の `description` と `longDescription` を重複なく結合する `formatProgramDetailBody` と、画面縦幅 45% 以内（上半分）にタイトル・メタ情報・全文を表示する `ProgramDetailOverlayPanel` を追加。
   - 詳細本文が存在する番組のみ OSD の「閉じる」手前に `'番組詳細'` ボタンを表示し、表示中は OSD 自動消灯タイマーを一時停止。Fire TV リモコンの上下キー（長押し連続スクロール対応）で全文スクロールでき、決定キー・戻るキー（またはパネル内「閉じる」）で再生画面を閉じずに詳細エリアのみ閉じて OSD ボタンへフォーカスを戻します。
2. **録画・TV視聴詳細画面からのメタデータ引き渡し (`lib/ui/titles_screen.dart`, `lib/ui/live_screen.dart`)**:
   - 録画済み詳細画面・Live 視聴詳細画面の双方で、番組タイトル・放送日時／チャンネル／ジャンル・詳細文（詳細画面上で 2 行省略または省略していた内容）を `PlayerScreen` へ渡すように拡張。

### 第9弾: OSD 循環フォーカストラップ＆高視認性強調・EPG 黒フォーカス枠＆予約済み赤枠／編集導線 (`b5f6be3`)
1. **再生中 OSD ボタンバーの循環フォーカストラップ＆強調スタイル (`lib/ui/player_screen.dart`)**:
   - OSD 操作ボタン列を専用 `FocusScopeNode` ベースの `PlayerOsdButtonBar` に変更し、右端から右で左端・左端から左へループし、上下矢印（複数行時は行間移動、単一行時は同ボタン維持）でもフォーカスが OSD 外へ逃げないように制御（万一ルートへ外れても矢印キーで先頭ボタンへ復帰）。
   - `osdButtonStyle()` によりフォーカス中ボタンを明るい金色背景・黒文字／黒アイコン・白 2.5px 枠線に反転強調。
2. **番組表ライト時フォーカス枠の黒枠化・録画予約済み赤枠＆「予約を編集」導線 (`lib/ui/epg_screen.dart`, `lib/ui/epg_search_screen.dart`)**:
   - ライトモード時の EPG タイルフォーカス枠色を `#D32F2F` から黒枠 (`Colors.black`, 3px) へ変更（ナイトモード時は `Colors.amberAccent` 維持）。
   - `schedulesProvider` と照合 (`parseScheduleEventId` / `findMatchingSchedule`) し、予約済み番組タイルを 2.5px の赤枠（ライト `#D32F2F` / ナイト `redAccent`）＋時刻横の赤ドットで囲い表示（予約済み＋フォーカス時は外側黒/金枠＋内側赤枠を併用描画）。
   - 予約済み番組の詳細ダイアログ（EPG・番組検索双方）では「録画予約」の代わりに **`'予約を編集'`** ボタンを表示し、押下で `ScheduleDetailPage`（編集／時刻変更／削除）を開くように変更。

### 第10弾: ホーム画面 2 カラム並列・高さ揃え＆リモコン下端スクロール対応 (`a724098`)
1. **ホーム画面のペアカード 2 カラム化＆高さ揃え (`lib/ui/home_screen.dart`, `lib/ui/widgets.dart`)**:
   - 横幅 `homeTwoColumnBreakpoint` (`600dp`) 以上（Fire TV／タブレット等）で、「本体情報」＋「HDD」および「ネットワーク」＋「B-CAS」をそれぞれ `_PairedSectionRow` (`IntrinsicHeight` + `Row(crossAxisAlignment: CrossAxisAlignment.stretch)`) により 2 カラム並列・同高さで配置。
   - 外側・中央マージンを上下カードと統一 (`12dp`) し、狭幅画面（スマホサイズ）では従来の縦 1 カラム表示を維持。
2. **ホーム画面のリモコン D-pad フォーカス＆最下部スクロール対応 (`lib/ui/widgets.dart`, `lib/ui/home_screen.dart`)**:
   - `SectionCard` に `margin`・`focusable`・`scrollController` 対応を追加し、ホーム画面の全 6 セクションカードをフォーカス可能化（ライト時黒枠 3px / ダーク時 `amberAccent` 3px、レイアウトズレなし、エラー時「再試行」ボタンへのフォーカス移動も両立）。
   - `_StatusList` の `ListView` に `ScrollController` と `scrollCacheExtent: ScrollCacheExtent.pixels(2000)` を設定し、全カード常時探索可能にしたうえでフォーカス追従 (`Scrollable.ensureVisible`)、画面縦幅超えカードの段階スクロール、および最下段到達時の最下部スクロールを実装。

### 第11弾: OSD 戻るキー修正＆「メニューを閉じる」化・プリセット廃止＆Download 権限対応・SegmentedButton 個別強調・EPG 上部バー統合 (`341cc5b`)
1. **再生中 OSD の戻るキー挙動修正＆「メニューを閉じる」変更 (`lib/ui/player_screen.dart`)**:
   - `PopScope(canPop: false)` ＋ `resolvePlayerBackOutcome`（詳細パネル／OSD クローズ直後の `450ms` 二重発火抑止）を導入し、OSD や番組詳細表示中にリモコンの戻るキーを押しても再生終了せず **`番組詳細のみ閉じる → OSD のみ閉じる → 再生終了`** の順に動作するよう修正。
   - OSD 右端ボタンのラベルを `'閉じる'` から **`'メニューを閉じる'`**（`playerOsdCloseMenuLabel`）へ変更し、OSD メニューを閉じるボタンであることを明確化。
2. **内蔵プリセットの完全廃止＆ `/sdcard/Download` 読み取り対応 (`lib/app/firetv_preset.dart` 削除, `lib/main.dart`, `lib/app/providers.dart`, `lib/ui/dtcp_credential_screen.dart`, `AndroidManifest.xml`, `MainActivity.kt`)**:
   - 第2弾で導入していた個人プリセット関連コード（`firetv_preset.dart`, `fireTvPresetProvider`, 起動時シード処理, `'内蔵プリセットを読み込む'` ボタン）を完全削除し、ビルド時注入を使わないクリーン APK 運用へ移行。
   - Android 11 / Fire OS 8（`targetSdk=36`）で `/sdcard/Download` 上の `.env` ファイルを参照できるよう `AndroidManifest.xml` に `MANAGE_EXTERNAL_STORAGE` を追加し、`MainActivity.kt` で `Environment.isExternalStorageManager()` 判定および設定画面 (`MANAGE_APP_ALL_FILES_ACCESS_PERMISSION`) 誘導＋`onActivityResult` 自動再スキャンに対応。
3. **`SegmentedButton` の個別セグメント強調テーマ (`lib/main.dart`)**:
   - `segmentedButtonTheme` の外枠 `side` を通常枠のまま維持し、**フォーカス中のセグメント単体のみ** 背景をアンバー／金色・文字とアイコンを黒に反転させることで、「地デジ」「BS」などセットボタン群のフォーカス位置を明確化（全画面の `SegmentedButton` に一括適用）。
4. **番組表上部バー統合＆戻る／メニューキー一発上部ジャンプ (`lib/ui/app_shell.dart`, `lib/ui/epg_screen.dart`)**:
   - 横幅 `epgInlineBandBreakpoint` (`600dp`) 以上では `AppBar` 内に `[地デジ | BS]` セレクタと検索・更新アイコンを横 1 列に統合（タイトル横に `'戻る / メニューで上部へ'` ヒントを表示）。
   - `AppShell` に `tabBackHandlersProvider` を追加し、番組グリッド閲覧中に戻るキーまたはリモコンのメニュー (`contextMenu` / `info`) キーを押すと 0 時台まで上スクロールせず一発で上部バー（`地デジ`/`BS`）へフォーカス復帰（上部バー上での戻るキーで従来どおり終了確認ダイアログを表示）。

### 第12弾: Fire OS 8「すべてのファイル」権限付与時の設定画面クラッシュ修正 (`26886a2`)
- **事象・原因 (`android/app/src/main/AndroidManifest.xml`)**: Fire OS 8 実機で「ファイルとメディア → すべてのファイル」を選んだ際、OS 設定アプリ (`ManageAppPermissionsActivity.grantStoragePermissionV2`) が内部で `READ_EXTERNAL_STORAGE` に続けて `WRITE_EXTERNAL_STORAGE` を付与しようとし、マニフェスト未宣言による `SecurityException` で設定アプリ自体がクラッシュして `MANAGE_EXTERNAL_STORAGE` が付与されない問題を実機ログから特定。
- **対策**: `AndroidManifest.xml` に `<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>` を追加宣言。

### 第13弾: 番組表の左メニュー復帰修正＆Live 事前バッファ進捗表示修正 (`4c86497`)
1. **番組表グリッドからの左メニュー (`NavigationRail`) 復帰修正 (`lib/ui/epg_screen.dart`)**:
   - `_GuideView` 内のグリッドラッパーを `FocusScope` から `Focus(canRequestFocus: false, skipTraversal: true)` へ変更し、`FocusScope` 既定の境界停止 (`TraversalEdgeBehavior.stop`) によるフォーカス閉じ込めを解消。メニュー／戻るキーでの一発上部バー移動を保ったまま、グリッド左端・日付バー・上部バー（`地デジ`）のどこからでも左キーで左メニューへ抜けられるよう修正。
2. **Live 事前バッファ「バッファ蓄積中… X / Y秒」の進捗更新修正 (`lib/ui/player_screen.dart`)**:
   - `demuxer-cache-duration` の変更通知に加えて、`_player.stream.bufferingPercentage`（`mpv` の `cache-buffering-state`）、`_player.stream.buffer`（`demuxer-cache-time`）の初期位置からの増分、および事前蓄積中のみ動作する `500ms` 間隔の直接プロパティポーリング (`getProperty`) を統合（算出ロジックを `computePreBufferSeconds` として関数化）。再生前の「0秒 / 30秒」が進行しない問題と再生中 OSD バッファ表示の鮮度を改善。

### 第14弾: Live 事前バッファ実測カウント進行＆早期切替バグ修正 (`b58c83e`)
1. **Live 事前蓄積中の「0秒」停滞解消 (`lib/core/services/interfaces.dart`, `lib/core/dtcp/dtcp_proxy.dart`, `lib/core/services/dtcp_playback.dart`, `lib/ui/player_screen.dart`)**:
   - `DtcpProxy` / `_DtcpPlaybackSession` にオプショナルな転送カウンタ (`StreamTransferMetrics`: `servedBytes`, `firstByteServedAt`, `lastByteServedAt`) を公開。
   - `player_screen.dart` で `useDiskCache=false`（1分未満設定）時に `cache-on-disk=no` を明示設定し、`500ms` ポーリングへ `demuxer-cache-state` JSON の `cache-duration` 読み取り (`parseDemuxerCacheStateDuration`) を追加。
   - シーク不可の Live MPEG-TS で `mpv` の全キャッシュ系プロパティが `0` のまま推移する間は、`advanceLiveTransferSeconds` によりプロキシから実際に復号済みデータが届き始めて流入が続いている時間（上流停止時は自動一時停止）をフォールバック進捗として `computePreBufferSeconds` へ供給し、秒数と下部水色バーが滑らかに進行するよう修正。
2. **初期プリバッファ完了前の「バッファリング中…」誤切替抑止 (`lib/ui/player_screen.dart`)**:
   - `shouldLatchInitialPlaybackStarted`（`_initialPlaybackStarted` ラッチ）を導入し、映像解像度通知 (`width > 0`) が先に届いても `mpv` の初期待ち (`_buffering == true`) が明けて実再生に入るまで「バッファ蓄積中… X / Y秒」表示を維持するよう修正。

### 第15弾: 右画面「戻る」で左メニュー該当機能へ復帰＆再生終了確認ダイアログ (`b90cd80`)
1. **トップ階層での右画面「戻る」→左メニュー（現在表示中のタブ）復帰 (`lib/ui/app_shell.dart`)**:
   - `NavigationRail` へ `_railFocusNode` と各タブのラベルキー (`_railLabelKeys`) を割り当て、ワイドレイアウトで右画面操作中に戻るキーを押した場合、アプリ終了確認を出さずに左メニューの**現在開いている機能項目**へフォーカスを戻すよう改善（左メニュー上にフォーカスがある状態で戻るを押したときのみ `'アプリを終了しますか？'` を表示）。
   - `epg_screen.dart` の既存 `tabBackHandlersProvider[AppTabs.epg]` を活かし、**番組表グリッド内のみ 2 段階**（1回目で上部バー `地デジ/BS`、2回目で左メニュー `'番組表'`、3回目で終了確認）を維持。また `Navigator.push` で開く深い階層の画面は従来どおり 1 つ前の画面へそのまま戻ります。
2. **再生中「戻る」ボタンへの終了確認ダイアログ追加 (`lib/ui/player_screen.dart`)**:
   - `resolvePlayerBackOutcome` に `confirmExit`（`errorOpen` / `exitConfirmOpen` 引数）と `showPlayerExitConfirmDialog` を追加。
   - 番組詳細表示中・OSD 表示中は従来どおり確認なしで閉じ、通常再生中（プリバッファ／中断バナー表示中を含む）に戻るを押したときのみ **`'再生を終了しますか？'`** ダイアログを表示（初期フォーカス `'再生を続ける'`・`'終了する'` 選択時のみ `pop`・キャンセル時はプレイヤー側へフォーカス復帰）。開始エラー画面 (`_error != null`) は確認なしで即終了。

### 第16弾: `radiko` 表記削除＆`<activity android:banner>` 明記 (`f6630bd`, `392bbc6`)
1. **Live バッファ設定説明などからの `radiko` 表記削除 (`lib/ui/settings_screen.dart`, `lib/ui/player_cache_policy.dart`, `test/firetv_mod_test.dart`, `f6630bd`)**:
   - 設定画面 Live バッファ選択ダイアログの説明文・コードコメント・テスト名から `radiko` 表記を削除。
2. **Activity レベルの TV バナー宣言補強 (`android/app/src/main/AndroidManifest.xml`, `android/app/src/main/res/drawable/tv_banner.png`, `392bbc6`)**:
   - `<application>` だけでなく `<activity android:name=".MainActivity">` にも `android:banner="@drawable/tv_banner"` を明記し、汎用 `res/drawable/tv_banner.png` も配置して Android TV / カスタムランチャー互換を強化。

### 第17弾: 番組表の整数局幅フィット化＆右端スナップバウンス修正 (`3016574`)
1. **表示幅に応じた整数列フィット幅の算出 (`lib/ui/epg_screen.dart`)**:
   - `_GuideView` のグリッド領域を `LayoutBuilder` で計測し、`resolveEpgChannelWidth`（156〜210dp の範囲で表示幅を整数等分）で 1 局あたりの列幅を自動決定するよう変更（Fire TV `960dp` 環境の 5 局地域では 5 列きっちり `maxScrollExtent == 0` に収まり、5 局目の右端切れを解消）。
2. **`_ChannelSnapPhysics` の動的列幅追従＆右端非バウンス化 (`lib/ui/epg_screen.dart`)**:
   - `_ChannelSnapPhysics` に実際の `channelWidth` を渡し、さらに `resolveEpgSnapTarget` で `maxScrollExtent` を有効な吸着先として扱うよう修正。最右列での上下スクロール時に 0 側へ押し戻される横バウンスを根本解消。

### 第18弾: 公開前仕上げ（タイトル統一・ホーム初期フォーカス・EPG赤塗り＆時刻バー・Live 録画競合＆OSD通知）(`89d8f42`)
1. **タイトル統一 (`lib/ui/home_screen.dart`, `lib/ui/settings_screen.dart`, `test/widget_test.dart`)**:
   - ホーム画面の AppBar タイトルおよび設定画面最下部のバージョン表記を `torne HB FireTV` に統一。
2. **ホーム起動・読み込み時の左メニューフォーカス固定 (`lib/ui/app_shell.dart`)**:
   - 起動直後に左 `NavigationRail`（`ホーム`）へフォーカスを当て、`OrderedTraversalPolicy`・非表示タブへの `ExcludeFocus`・`registrationsProvider` / `selectedRegistrationProvider` 完了時ガードにより、右キーまたはポインタ操作で右ペインへ移らない限り左メニューにフォーカスを残すよう制御。
3. **番組表の録画予約済み表示切替＆時刻列赤太ボーダー (`lib/app/providers.dart`, `lib/ui/settings_screen.dart`, `lib/ui/epg_screen.dart`)**:
   - `epgReservedStyleProvider`（`firetv_epg_reserved_style`）を追加し、設定画面「番組表」セクションから `赤塗りつぶし`（既定・ダーク／ライト共通 `#C62828` 背景＋白文字・白ドット）と `赤枠` を切り替え可能化。
   - 時刻列 `_TimeRuler` 右端に、地デジ・BS・CS すべての予約および取得済み `recordingFlag` 番組を合算マージ (`buildEpgRulerReservedSpans`) した `4dp` 幅の赤太ボーダーを表示。
4. **Live 視聴中の他チャンネル録画競合検知・TV視聴表示・OSD／右上5秒通知 (`lib/ui/live_recording_policy.dart`, `lib/core/services/interfaces.dart`, `lib/core/dtcp/dtcp_proxy.dart`, `lib/core/services/dtcp_playback.dart`, `lib/ui/live_screen.dart`, `lib/ui/player_screen.dart`)**:
   - `StreamTransferMetrics` / `DtcpProxy` に連続再接続エラー数 (`consecutiveReconnectErrors`) を追加。
   - Live 再生中に別チャンネルの録画（90 秒前リード含む）が始まって停止／再接続失敗した際、無駄な無限リトライを即座に止めて `showLiveRecordingConflictDialog` を表示し、決定キー 1 回で録画中チャンネル（品質自動フォールバック付き）へ切り替えられるよう実装。
   - TV視聴一覧・詳細画面およびプレイヤー OSD 上部（`LIVE` 横）へ赤い `● 録画中` バッジを表示し、視聴中の同一チャンネルで録画が始まった／終了したタイミングで画面右上に 5 秒間の `録画中` / `録画終了` 通知を表示。
5. **テスト＆ビルド整備 (`test/epg_test.dart`, `test/firetv_mod_test.dart`, `FIRETV_MOD_LOG.md`, `CLEANUP_BUILD_ENV.md`, `README.md`)**:
   - 全テスト全パス・`dart analyze` 問題ゼロを確認し、公開ブランチ用にドキュメント内のローカルパス表現を汎用表記へ清掃。

### 第19弾: 録画競合ダイアログのフォーカス・バナー遮断＆番組表「現在時刻の赤ライン」リアルタイム更新 (`e1b3640`)
1. **録画競合ダイアログ表示中の背後バナー・フォーカス奪取を完全遮断 (`lib/ui/player_screen.dart`)**:
   - `shouldSuppressPlayerInterruption` を追加し、競合確定時に即座に `_conflictHandled = true`・`_autoResumeDisabled = true`、全タイマー＆全ストリーム購読 (`_subscriptions`) の解除、中断バナー／OSD 非表示化を行ってから `_player.stop()` → `widget.session.stop()` の順で安全に停止するよう修正。
   - すべての再生／中断／エラー／再接続／フォーカス要求ハンドラへ `_conflictHandled || _switchingChannel` ガードを追加し、プロキシ停止直後の `Failed to open ...` で背後の中断バナーが再出現して「今すぐ再開」へフォーカスが奪われる問題を根治。
2. **番組表「現在時刻の赤ライン」の 15 秒リアルタイム更新 (`lib/ui/epg_screen.dart`)**:
   - 従来の静的描画を独立した軽量 `StatefulWidget`（`EpgNowIndicatorLine` ＋ `computeEpgNowOffset`）へ分離し、番組表全体の再構築やフォーカス揺れを起こさず 15 秒周期およびアプリ復帰 (`AppLifecycleState.resumed`) 時に秒単位の端数を含めて自動再配置・日跨ぎ消去するよう修正。
   - テスト更新・回帰テスト 4 件追加後、`dart analyze` 問題ゼロ＆全 637 テスト合格を確認。

### 第20弾: リモコンフォーカス全画面総点検修正・TV視聴/番組表の自動更新・複数台 nasne 統合対応
1. **番組表「検索・更新」到達不能問題の根治＆全画面 D-pad フォーカス総点検 (`lib/ui/epg_screen.dart`, `lib/ui/app_shell.dart`, `lib/ui/schedules_screen.dart`, `lib/ui/schedule_form.dart`, `lib/ui/settings_screen.dart`, `lib/ui/titles_screen.dart`, `lib/ui/widgets.dart`, `lib/main.dart`, `lib/ui/epg_search_screen.dart`, `lib/ui/playback_launcher.dart`, `lib/ui/dtcp_credential_screen.dart`)**:
   - **番組表上部バー／日付バー／グリッド遷移修正**: スクロールアウトした番組タイルが `AppBar` 背後に隠れて方向探索を横取りする問題を解消するため、`AppBar` 内（`地デジ ⇄ BS ⇄ 番組検索 ⇄ 更新`）と日付チップ列・表示領域内先頭タイル間の明示的 D-pad 遷移を制御（`左メニュー` 復帰＆戻る／メニューでの一発上部ジャンプも維持）。
   - **右ペイン上キー制御 (`lib/ui/app_shell.dart`)**: `_rightPaneFocusNode` により、`ホーム` 上端（`本体情報` カード等）や `TV視聴`（`地デジ/BS` タブ）から上キーを押した際、`NavigationRail` へ逃げずにその画面の `AppBar`「更新」ボタン等へ確実に移動するよう改善。
   - **予約画面 `新規予約` ボタンの上部バー移動＆D-pad 時刻選択**: 到達困難だった右下の `FloatingActionButton` を廃し `AppBar` 上部（`更新` 横）へ配置。`schedule_form.dart` のアナログ時計ピッカーを D-pad 増減ボタン式 `FireTvTimePickerDialog` へ置換。
   - **設定／録画済み詳細／各種ダイアログのフォーカス統一**: `登録済み nasne` 行全体をタップで操作メニュー（切替／検証／解除）が開くよう改善し、バッファ選択ダイアログの二重フォーカスを単一ノード (`_BufferOptionTile`) へ解消。録画済み詳細の「保護」行を単一フォーカス＋黄枠強調 (`_ProtectionRow`) 化。削除確認・エラー・再生確認・番組詳細 (`EpgEventDetailDialog` 上下スクロール＋既定ボタン `autofocus`) および `ChipThemeData` / `InputDecorationTheme` のフォーカス枠を統一。
2. **TV視聴・番組表の表示時シームレス自動更新 (`lib/ui/live_screen.dart`, `lib/ui/epg_screen.dart`, `lib/ui/widgets.dart`)**:
   - タブ切り替え表示時およびアプリ復帰 (`AppLifecycleState.resumed`) 時、ならびに番組表 `地デジ ⇄ BS` 切替時に `skipLoadingOnReload: true` 付きで裏更新を行い、スクロール位置・選択状態・フォーカスを保ったまま最新番組・予約状態を反映。
3. **複数台 nasne 統合モード（1台環境は現行仕様を 100% 維持）(`lib/ui/multi_nasne_policy.dart`, `lib/ui/live_recording_policy.dart`, `lib/ui/live_screen.dart`, `lib/ui/player_screen.dart`, `lib/ui/schedules_screen.dart`, `lib/ui/schedule_form.dart`, `lib/ui/titles_screen.dart`, `lib/ui/epg_screen.dart`, `lib/ui/epg_search_screen.dart`, `lib/ui/home_screen.dart`, `lib/ui/tailscale_guard.dart`)**:
   - 登録 nasne が 1 台のみの環境では追加ラベルや切替 UI・追加通信を一切行わず従来どおり動作し、**2 台以上登録時のみ** 以下の統合モードを有効化。
   - **TV視聴・視聴中自動フェイルオーバー**: 全稼働 nasne のチャンネルをサービス統合表示し、開始時に空きチューナー（次点：同チャンネル録画中）の nasne を自動選択。視聴中に録画開始でチューナーが奪われた際、別 nasne に空きがあれば視聴を止めず自動切替＋右上 5 秒通知（全台録画中の場合のみ競合ダイアログを表示）。
   - **録画予約・自動振り分け**: 全 nasne の予約を `[nasne名]` 付きで統合表示（複合キーで ID 重複分離）。新規・番組表からの予約は既定「自動選択」とし、全 nasne で競合チェック後、競合せず HDD 空き容量が最大の nasne へ自動登録。
   - **録画済み・番組表・ホーム・Tailscale**: 録画済み一覧を全 nasne 横断統合（「全 nasne / 個別 nasne」フィルタ＆シリーズまとめ対応、`Map.identity` で ID 衝突安全分離）。番組表／検索は全 nasne の予約・録画状態を合算表示。ホーム画面上部に機器切替バーを追加し、Tailscale ガードはいずれかの登録 nasne に到達できれば待機ダイアログを抑止。
   - テスト追加・更新後、`dart analyze` 問題ゼロ＆全 647 テスト合格を確認。

### 第21弾: Live OSD 録画開始／停止・番組表録画停止・右上30秒通知・OSDバッジ統一・デフォルト録画画質・録画失敗管理
1. **Live 視聴中 OSD の録画開始／停止＆番組表詳細の録画停止 (`lib/ui/live_recording_policy.dart`, `lib/ui/player_screen.dart`, `lib/ui/live_screen.dart`, `lib/ui/epg_screen.dart`)**:
   - `buildImmediateLiveRecordingSchedule` と `isScheduleCurrentlyRecording` を追加し、Live OSD に未録画時は「この番組を録画」（確認ダイアログで番組名＋既定録画画質を表示→`X_GetConflictList` 衝突検査・EPG 一致時は `eventId` 連携で `X_CreateRecordSchedule`、複数台環境で衝突時は別空き nasne 自動振り分け）、録画中は「録画を停止」（確認ダイアログ→`X_DeleteRecordSchedule`）を追加。
   - 番組表／検索詳細ダイアログ (`EpgEventDetailDialog` / `showEpgEventDetail`) で、現在録画中の番組に限り「録画中」小バッジと「録画を停止」ボタンを表示。
2. **Live 右上録画通知の 30 秒延長＆OSD バッジ統一 (`lib/ui/live_recording_policy.dart`, `lib/ui/player_screen.dart`)**:
   - `liveRecordingCornerNoticeDuration = Duration(seconds: 30)` を定義し、視聴中チャンネルでの録画開始・終了に伴う画面右上通知を 5 秒 → 30 秒に延長。
   - `buildPlayerOsdStatusBadge` を追加し、OSD ヘッダー内の「録画中」バッジを `LIVE` と同じ角丸 4px 箱・余白・12px 太字フォント・同一高さに統一。
3. **デフォルト録画画質設定 (`lib/app/providers.dart`, `lib/ui/settings_screen.dart`, `lib/ui/schedule_form.dart`)**:
   - `defaultRecordingQualityProvider` (`firetv_default_recording_quality`, `DR`=100 / `3倍`=230, 既定 `DR`) を追加し、設定画面「録画・予約」の切替・予約作成フォーム初期値（非同期復元追従＋手動変更時固定ガード）・Live 即時録画へ連動。
4. **予約画面での「録画失敗 (`recNgList`)」管理＆ホーム画面同期 (`lib/core/models/live_status.dart`, `lib/ui/format.dart`, `lib/ui/multi_nasne_policy.dart`, `lib/app/providers.dart`, `lib/ui/schedules_screen.dart`, `lib/ui/home_screen.dart`)**:
   - `RecNgItem` へ `desiredQualityMode` / `ngID` 解析と `recNgQualityModeLabel` (`101`/`230` → `3倍`) を追加し、同一 `id` 重複を防ぐ複合キー `recNgDismissKey`・時系列マージ `mergeAndFilterRecNgItems`・永続化 `dismissedRecNgKeysProvider` を実装。
   - `SchedulesScreen` 上部に「予約一覧 / 録画失敗 (N)」切替、詳細ページ／2 ペイン詳細、個別削除「この履歴を削除」、一括「すべて削除」を追加し、ホーム画面 `_RecNgSection` とも即時同期。
5. **現状差分ドキュメント作成・テスト強化 (`FIRETV_CHANGES.md`, `test/firetv_mod_test.dart`)**:
   - 公式 v1.5.0 からの現在の変更仕様一覧＋今回追加機能の別枠解説をまとめたローカル専用資料 `FIRETV_CHANGES.md` を新規作成（公開ブランチ `firetv` には非掲載）。
   - Phase 22 単体・ウィジェットテスト 5 件を追加し、`dart analyze` 問題ゼロおよび全 652 テスト合格を確認。

### 第22弾: Live 起動45秒遅延対策・停止状態即時反映・OSD バッファデザイン統一・Live 追いつきボタン・左右 2 段階チャンネル切替カード
1. **Live 起動時間短縮 (`lib/core/dtcp/dtcp_proxy.dart`, `lib/ui/player_cache_policy.dart`, `lib/ui/player_screen.dart`, `lib/ui/live_screen.dart`)**:
   - `DtcpProxy._handleLegacy` で `HEAD`（`Accept-Ranges: none` 付き `200 OK`）および `Range:`（`416 Range Not Satisfiable` + `Accept-Ranges: none`）プローブを `_claimed` / `_legacyGeneration` と切り離して即応し、`mpv`/`FFmpeg` の初回プローブによる 1 本目 Live ストリーム誤切断を解消。
   - Live MPEG-TS 再生開始時に `demuxer-lavf-analyzeduration=1.5` および品質別 `demuxer-lavf-probesize`（モバイル `512 KiB` / DR `2 MiB`）を設定し、初回フレーム到達計測ログを追加。
   - `_fetchFreshSchedules` に 4 秒タイムアウト＋キャッシュフォールバックを付与。
2. **Live 視聴中「録画を停止」後の状態・バッジ即時反映 & 右上カスタム通知バグ修正 (`lib/ui/live_recording_policy.dart`, `lib/ui/live_screen.dart`, `lib/ui/player_screen.dart`)**:
   - nasne が録画ファイル確定・一覧反映を終える前の再取得で停止済み予約が復活する現象を防ぐため、`schedulesWithoutId` / `schedulesExcludingIds` / `ensureSchedulePresent` および `reconcileLiveRecordingSchedules`（停止済み ID ガード `_stoppedScheduleIds`）を導入。
   - `shouldShowPlayerCornerNotice`（`PlayerCornerNotice`）に分離し、`_cornerRecordingNotice == null` のときでも `_customCornerNoticeText` が確実に表示されるよう修正。
3. **OSD バッファバッジデザイン統一 (`lib/ui/player_screen.dart`)**:
   - `buildPlayerOsdStatusBadge` に `textColor` / `border` 引数を追加し、`_buildBufferBadge()` を `Color(0xB3000000)`（暗い半透明黒）＋ `Colors.white24` 枠＋白文字・角丸 `4px`・`fontSize: 12`・`height: 1.2` で `LIVE` / `録画中` と完全統一。
4. **Live 一時停止後「最新に追いつく」ハイブリッド機能 (`lib/core/services/interfaces.dart`, `lib/core/dtcp/dtcp_proxy.dart`, `lib/core/services/dtcp_playback.dart`, `lib/ui/player_screen.dart`)**:
   - 世代安全な `_pumpGeneration` 付きの `LiveEdgeResettable.resetToLiveEdge()` を `DtcpProxy` / `_DtcpPlaybackSession` に追加。
   - `canSeekWithinLiveCache` により、Live バッファあり＆停止時間 <= バッファ設定時間かつキャッシュ末尾に余裕がある場合は mpv キャッシュ末尾シークで無中断ジャンプ、それ以外は AKE 再認証なしでプロキシの上流を張り直し最新放送時刻へ即再接続。
5. **Live 左右キー 2 段階チャンネル切替カード (`lib/ui/live_channel_switch_policy.dart`, `lib/ui/live_screen.dart`, `lib/ui/player_screen.dart`)**:
   - 放送波（地デジ／BS／CS）内の前後チャンネルをループ解決する `LiveChannelSwitchEntry` / `adjacentLiveChannelIndex` と、TV視聴／EPG 双方の起動経路およびフェイルオーバー後にも切替リストを引き継ぐ `_resolveLiveSwitchContext` / `_switchLivePlayerToChannel`（旧セッション停止前競合チェック＋キャンセル時再生継続＋複数台空きチューナー選択）を実装。
   - `PlayerScreen` に `LiveChannelSwitchPreviewCard`（左右端スライドカード・チャンネル名／番組名／放送時間・5 秒自動消灯・`PlayerBackOutcome.closeChannelPreview`・決定／2 回目押し切替）を実装。
   - `test/firetv_proxy_reconnect_test.dart`・`test/firetv_mod_test.dart` にテスト追加後、`dart analyze` 問題ゼロ・全 658 テスト合格を確認（直後の緊急修正 `d2f3b22` で FFmpeg 初回 `Range: bytes=0-` を `416` で弾かないよう `_parseRangeStart` による `rangeStart > 0` 判定へ改善）。

### 第23弾: チャンネル切替カード「コの字」枠線なし＆ライト白背景・OSD画質切替・追いかけ再生＆可変倍速自動追いつき
1. **チャンネル切替カードの「コの字」・枠線なし・ライト／ナイト配色 (`lib/ui/player_screen.dart`)**:
   - `LiveChannelSwitchPreviewCard` の外側余白・アンバー枠線（`border`）を撤去し、画面端（`left == 0` / `right == 1280`）へ密着させ、内側 2 角のみ `14px` 角丸・画面端側内側パディング `22px` に調整。
   - `Theme.of(context).brightness` に連動し、ダーク時は `Color(0xD90D1117)`＋白文字、ライト時は高不透明白背景（`Color(0xF5FFFFFF)`）＋インディゴ見出し（`#3949AB`）＋黒系文字へ切替。
2. **視聴中 OSD 画質切替（Live・録画済み両方） (`lib/ui/player_screen.dart`, `lib/ui/live_screen.dart`, `lib/ui/titles_screen.dart`)**:
   - `PlayerScreen` に `canSwitchQuality` / `currentUseMobile` / `onSwitchQuality` と `osdQualityButtonLabel`（`画質: 元画質` / `画質: モバイル`）および `_suppressResumeReportOnDispose`（切替元終了時のレジューム誤上書き防止）を追加し、確認ダイアログなしの即時画質切替 `_executeQualitySwitch()`（共通停止ヘルパー `_stopPlaybackForReplacement()` 共有）を実装。
   - `live_screen.dart` では単一チューナー解放後に新画質を試し、録画中エンコーダー競合時は `NasneError` を捕捉して元画質へ安全復帰＋右上通知・後続の左右チャンネル切替／フェイルオーバーへ新画質を引き継ぎ。
   - `titles_screen.dart` では `_buildRecordedPlayerScreen` と `ProviderContainer` ベースの `_reportResumePositionWithContainer` を切り出し、`pushReplacement` 後も途中再生位置（`initialStart`）とレジューム保存・チャプター取得が安全に維持されるよう配線。
3. **Live 一時停止〜未追いつき限定「追いかけ再生」UI・現在位置へ・可変倍速自動追いつき (`lib/ui/player_cache_policy.dart`, `lib/ui/player_screen.dart`)**:
   - `computeMpvBufferPlan` に `liveUseMobile` と `MpvBufferPlan.cachePause` を追加し、Live バッファ `0 秒` でも `cache=yes` / `cache-on-disk=yes` / `readaheadSeconds >= 300`（モバイル `21 MiB/分`・DR `110 MiB/分`、空き `512 MiB` 保護クランプ）＋ `cache-pause-initial=no` / `cache-pause=no` で起動待ちゼロのまま最大 5 分の一時停止蓄積に対応（`test/player_cache_policy_test.dart` 保護のため `mpvCacheMode` は不変）。
   - `liveCatchUpSpeedForLagSeconds`（`>120秒: 2倍`, `>30秒: 1.5倍`, `>1.5秒: 1.25倍`, 下りヒステリシス付き）と `osdLiveStatusBadgeSpec`（`LIVE` 赤 vs 一時停止中 `一時停止` / 再生中 `追いかけ再生` / `追いかけ再生 X倍` `#EF6C00`）を追加。
   - `PlayerScreen` に一時停止検知 `_markLivePaused`・500ms 追従タイマー `_liveCatchUpTimer`・自動変速 `_updateLiveCatchUpSpeed`（Live 設定バッファ分を差し引いた超過バッファ＋推定ラグで判定）・`等速に戻す`/`倍速追いかけ` トグル `_toggleLiveAutoCatchUp`・自動追いつき完了時 OSD フォーカス保護 `_finishLiveCatchUp` を実装し、`現在位置へ` ボタンおよび `追いかけ再生` バッジを一時停止後〜追いつき完了までの間のみ表示するよう改善。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - `plans live initial buffering and timeouts`（DR 時の 512 MiB 保護クランプ含む）および `LiveChannelSwitchPreviewCard` テスト（枠線なし・画面端接地・Light 白背景）を更新し、Phase 25 ポリシーテストを追加して `dart analyze` (`No issues found!`) および全 659 テスト合格を確認。

### 第24弾：テレビ並み字幕サイズ・書体/縁取り/背景カスタマイズ & 放送局準拠 ARIB 字幕表示修正
1. **同梱フォント & 設定 UI / 永続化 (`assets/fonts/`, `pubspec.yaml`, `lib/app/providers.dart`, `lib/ui/settings_screen.dart`, `lib/ui/subtitle_settings_screen.dart`)**:
   - `assets/fonts/` に Google Fonts 由来の `LINESeedJP-Regular.ttf`（SIL OFL 1.1）および `KosugiMaru-Regular.ttf`（Apache 2.0）と各ライセンス文書を同梱し、`pubspec.yaml` へ `LINESeedJP` / `KosugiMaru` として登録。
   - `SubtitleSettingsNotifier`（`firetv_subtitle_settings`、`!ref.mounted` 破棄ガード付き）を `providers.dart` に追加し、`SettingsScreen` の `再生` セクションから開ける `SubtitleSettingsScreen`（上部 190dp ライブプレビュー＋サイズ 3 段階・フォント 5 種・縁取り 3 段階・背景色 3 種・透明度 5 段階・`初期設定に戻す`）を実装。
2. **放送局準拠 ARIB ASS パーサ・段差なし描画・消去タイミング修正 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/subtitle_overlay.dart`, `lib/ui/player_screen.dart`)**:
   - `PlayerScreen` では `SubtitleViewConfiguration(visible: false)` と `sub-ass=yes` / `sub-visibility=no` / `sub-fix-timing=yes` / `sub-clear-on-seek=yes` を設定し、`PlayerSubtitleOverlay` へ移行。
   - `parseAssPlayRes` / `parseAribAssSubtitle` / `resolveRawSubtitleCues` により `\pos`・`\an`・`\1c`/`\c`・同一 Y 行の X 順マージを解析し、`{\p1}...{\p0}` ベクトル描画や制御文字・`\uFFFD` を除去しつつ ARIB 囲み記号（`[字]` 等）や矢印（`→`）を正規化（Android `libaribb24` 非対応のビットマップ DRCS 外字は `〓` に統一）。
   - `TextStyle.backgroundColor` を使わずブロック単位 `Container`＋`StrutStyle(forceStrutHeight: true)`＋枠線＋塗り `Stack` により背景段差を根絶し、`sub-text`/`sub-text-ass` の 250ms 同期ポーリングと `SubtitleActiveWindowTracker`（900ms 超の新発話で過去 7 行滞留を抑止しつつ 2 行バーストや接頭辞更新・plain→ASS 昇格を統合、再生経過時計に基づく 5.5〜9.5 秒自動消去で一時停止中は維持）を実装。
3. **検証 (`test/firetv_mod_test.dart`)**:
   - Phase 26 の単体・ウィジェットテスト 8 件（設定永続化・サイズ／縁取り計算・ARIB 正規化・ASS 解析・ウィンドウ追跡・`SettingsScreen` → `SubtitleSettingsScreen` 操作・`PlayerSubtitleOverlay` 配置／`StrutStyle` 検証）を追加し、`dart analyze` (`No issues found!`) および全 667 テスト合格を確認。

### 第25弾（Phase 27：ARIB TS 座標・消去抽出、`aribb24` 数分後滞留・白文字化修正、1 行ごとピル＆左寄せ＆サイズ再調整、字幕 ON/OFF 永続化、Live バッファ表示統一、左メニュー→右ペインフォーカス遷移）

1. **生 MPEG-TS / TTS からの ARIB 座標・消去抽出 (`lib/core/dtcp/arib_ts_caption_tap.dart`, `lib/core/services/interfaces.dart`, `lib/core/dtcp/dtcp_proxy.dart`, `lib/core/services/dtcp_playback.dart`)**:
   - FFmpeg 6.0 `libavcodec/libaribb24.c`（L277 `// TODO: positioning`）が座標を ASS `\pos` へ出力しない実態を特定し、`DtcpProxy` の平文出力（`_handleLegacy` / `_handleSeekable` / `resetToLiveEdge`）に `AribTsCaptionTap`（188B TS / 192B TTS 自動同期、マルチパケット PAT/PMT による caption PID 特定、ARIB PES 境界の即時フラッシュ、`data_group_id` 第1言語フィルタ、CSI `SWF`/`SDF`/`SDP`/`SSM`/`SHS`/`SVS`/`ACPS`/`APS` 座標解析、`SS3 0x60` デフォルトマクロのゼロ幅処理、および `TIME`+`CS` / 単独 `CS` 消去イベント抽出）を実装し、`AribCaptionLayoutSource` 境界経由で `PlayerScreen` へ供給。
2. **`aribb24` 累積リークによる滞留・白文字化対策、サイズ再調整、1 行ごと左寄せピル＆ON/OFF 永続化 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/subtitle_overlay.dart`, `lib/ui/subtitle_settings_screen.dart`, `lib/app/providers.dart`, `lib/ui/player_screen.dart`)**:
   - `nkoriyama/aribb24` `decoder.c` の `i_control_time +=` 累積リークが `mpv/sub/sd_ass.c` の固定 500 バイト `last_text` バッファを溢れさせて数分後に滞留・音ズレ／字幕ズレ・色タグ落ち（白文字化）を起こす根本原因を特定。`sub-fix-timing=no`、常時 250ms 同期ポーリング、途切れ ASS 末尾クリーンアップ、`shouldResetAribSubtitleDecoder` による映像／音声無影響な字幕トラック単独リセット（`sid=no`→`sid=id`）、`SubtitleActiveWindowTracker`（`mpvSubStartSeconds` 変化・3 行上限）および TS 座標・消去照合（`resolveAribPtsOffset` / `findMatchingAribLayoutEvent` / `hasAribClearSinceCaption` / `applyAribLayoutToCues`）を実装。
   - 文字サイズプリセットを `小 (3.8%)` / `中（標準）(4.8%)` / `大 (6.0%)` へ再調整し、`splitSubtitleCueLines`＋`PlayerSubtitleOverlay` で 1 行ごと個別の角丸ピル背景・左寄せ（`TextAlign.left` / `CrossAxisAlignment.start`）・上下/X 座標追従へ刷新（`SubtitleSettingsScreen` プレビューも同様）。
   - `SubtitlesEnabledNotifier`（`subtitlesEnabledProvider`、`firetv_subtitles_enabled`、既定 `false`）を追加し、`SubtitleSettingsScreen` 先頭スイッチおよび `PlayerScreen` のチャンネル切替・録画切替・再起動を跨いで字幕 ON/OFF を維持。
3. **Live バッファリング表示統一 & 左メニュー右ペインフォーカス遷移 (`lib/ui/player_screen.dart`, `lib/ui/app_shell.dart`)**:
   - `shouldLatchInitialPlaybackStarted` の早期ラッチ抑止と `liveLoadingOverlaySpec`・連続ポーリングにより、Live 開始時（`0 秒` 設定含む）から途中再バッファまで全ケースを **`バッファ蓄積中… X秒`（目標時 `X秒 / Y秒`）＋進捗バー** に統一。
   - `AppShellState.select` に `_focusRightPaneFirst()` を追加し、初回起動時の左メニュー `'ホーム'` 初期フォーカスおよび右ペインからの戻るキー復帰を維持したまま、左メニュー項目押下時に右ペイン先頭へ自動遷移。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - `AribTsCaptionTap`（188B/192B、`SDP`+`SS3 0x60` 座標、副言語 `data_group_id=2` 除外、DTS/PTS ラップアラウンド、デコーダ自動リセット条件、途中切れ ASS 除去）、行分割ピル描画、字幕 ON/OFF 永続化、`liveLoadingOverlaySpec` / 早期ラッチ抑止、`AppShell` 左メニュー→右ペインフォーカス遷移のテストを追加し、`dart analyze` (`No issues found!`) および全 673 テスト合格を確認。

### 第26弾（Phase 28：字幕色復帰＆表示ブレ根絶、左右話者分離、`LINE Seed JP 太字`・影 2 種・16:9 プレビュー、Live 0 秒表示整理、TV 風 Live OSD）

1. **字幕の色保持・表示ブレ根絶・左右話者ブロック分離 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/subtitle_overlay.dart`, `lib/ui/player_screen.dart`)**:
   - `_player.stream.subtitle` が `sub-text-ass` / `sub-start` より先に届いた際の白文字先行登録＆ `SubtitleCue.dedupeKey` 同一判定による色付き ASS 破棄バグを修正：`SubtitleActiveWindowTracker` で同一テキストの色付き ASS 到着時に色・スタイルをインプレース昇格させ、`player_screen.dart` では `Future.wait` による 5 プロパティ一括同時取得と最大 2 回（45ms）の不整合・`sub-start` 据え置き待避ガードにより、表示直後の座標・幅ブレと白文字化を同時に解消。
   - `resolveRawSubtitleCues(atomicSnapshot: true)` による柔軟な ASS/プレーン照合、`findMatchingAribLayoutEvent` の将来先行 TS イベント誤マッチ抑止（`preferredMaxFutureSeconds: 0.6`）、および `PlayerSubtitleOverlay._clusterSubtitleBlocks` の横位置（`xThreshold = 0.14`）分離により、左右の別話者が 1 ブロックへ合体しないよう改善。
2. **フォント追加・表記整理・サイズ微調整・影 2 種・16:9 等比率プレビュー (`assets/fonts/LINESeedJP-Bold.ttf`, `pubspec.yaml`, `lib/ui/subtitle_style_policy.dart`, `lib/ui/subtitle_settings_screen.dart`)**:
   - `LINESeedJP-Bold.ttf`（SIL OFL 1.1）を同梱・登録し、`LINE Seed JP（太字）` を追加（`丸ゴシック` の表記も簡潔化）。サイズ倍率を `小 (4.2%)` / `中（標準）(5.2%)` / `大 (6.4%)` へ微調整。
   - `SubtitleEdgeStyle` に排他 5 択（`なし` / `縁取り（細め）` / `縁取り（太め）` / `影（右下）` / `影（ズレなし・厚め）`）＋ `resolveSubtitleTextShadows` を導入し、設定画面を `ChoiceChip` 選択および仮想 `960×540` `FittedBox` 内蔵の **16:9 比率プレビュー** へ刷新（`小` と `中` の下限張り付きを解消）。
3. **Live 0 秒待機表示の整理 & TV 風 Live OSD (`lib/ui/player_screen.dart`, `lib/ui/live_screen.dart`)**:
   - `liveLoadingOverlaySpec` / `_shouldPollLiveBuffering` を更新し、Live バッファ `0 秒` 設定時は `'読み込み中…'`（秒数・バーなし）、`>= 5 秒` 設定時のみ `'バッファ蓄積中… X秒 / Y秒'`＋進捗バーに統一。
   - `PlayerOsdClockOverlay`（OSD 表示中の左上 `HH:mm` 時刻）、`LiveOsdProgramInfo` / `resolveLiveOsdProgramInfo`、`LiveOsdProgramSection`（現番組名・放送予定時間・残り分数・進行グラフバー・次番組名＆放送時間）を実装し、`live_screen.dart` `_buildLivePlayerScreen` から既存 EPG キャッシュ＆バックグラウンド取得を配線。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - 色昇格・先行イベント除外・左右話者分離・影 2 種描画・16:9 プレビュー拡大縮小・TV 風 Live OSD（番組切替跨ぎ含む）および `0 秒` 時 `'読み込み中…'` の単体／ウィジェットテストを更新・追加し、`dart analyze` (`No issues found!`) および全 676 テスト合格を確認。

### 第27弾（Phase 29：字幕サイズ拡大・放送枠中央基準・折り返し 1 行ピル・番組終了点滅抑止・`影（中央）` 強化・`Google Sans` + `LINE Seed JP` UI 化＆字幕書体整理）

1. **アプリ全体の標準 UI 書体化 & 左上時計デザイン刷新 (`assets/fonts/`, `pubspec.yaml`, `lib/main.dart`, `lib/ui/player_screen.dart`)**:
   - SIL OFL 1.1 の静的 TTF 3 ウェイト（`GoogleSans-Regular.ttf`, `GoogleSans-Medium.ttf`, `GoogleSans-Bold.ttf`）および `GoogleSans-OFL.txt` を `assets/fonts/` に同梱し、`pubspec.yaml` へ `GoogleSans`（weight `400`/`500`/`700`）を登録。
   - `lib/main.dart` の `ThemeData`（ライト／ナイト双方）および `DefaultTextStyle.merge` へ `fontFamily: 'GoogleSans'` ＋ `fontFamilyFallback: const ['LINESeedJP', 'NotoSansCJK', 'sans-serif']` を適用し、UI 全体で英数字 `Google Sans`＋日本語 `LINE Seed JP` を標準化。
   - `PlayerOsdClockOverlay` を背景・枠線なしの `44dp` 純粋 `GoogleSans` 白文字＋`SubtitleEdgeStyle.thickShadow` 影付きへ刷新。
2. **字幕サイズ 1 段階拡大・書体 4 択統合・`影（中央）` 強化 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/subtitle_settings_screen.dart`)**:
   - `resolveSubtitleFontSize` を 1 段階拡大（`小 5.2%` / `中（標準） 6.4%` / `大 7.6%`、上限 `76.0`）し、既定書体を `SubtitleFontFamily.kosugiMaru`（`丸ゴシック`）へ変更。
   - `SubtitleFontFamily` を 4 択（`ゴシック体`〔`LINESeedJP` w400〕、`ゴシック体（太字）`〔`LINESeedJP` w700〕、`丸ゴシック`〔`KosugiMaru` w400〕、`明朝体`〔`serif`〕）へ整理し、旧設定文字列 `'lineSeedJp'` / `'lineSeedJpBold'` のマイグレーションを維持。
   - `SubtitleEdgeStyle.thickShadow` の表示名を `'影（中央）'` へ変更し、8 方向の対称黒シャドウ（オフセット総和ゼロ）で視認性を強化。プレビュー例文を `'テレビ並みの字幕 →'` / `normalizedX: 0.14` へ揃えて大サイズでも 1 行に収まるよう調整。
3. **放送枠中央基準・自動折り返し 1 行ピル分割・点滅＆座標フラッシュ根絶 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/subtitle_overlay.dart`, `lib/ui/player_screen.dart`)**:
   - `SubtitleCue.endNormalizedX` を追加し、`parseAribAssSubtitle` / `splitSubtitleCueLines` / `applyAribLayoutToCues` で放送字幕ボックスの横範囲を伝播。`PlayerSubtitleOverlay._buildBlock` で `TextPainter.getLineBoundary`（`MediaQuery.textScalerOf(context)`・`+2.0px` 切り上げ余裕付き）により自動折り返し行も 1 行ごとの密接ピルへ分割し、小・中サイズ縮小時は `(minX + maxEndX) * 0.5 * viewW` の放送枠中央基準へ配置。
   - `player_screen.dart` `_syncSubtitleTick` に `subtitleCaptionSignature` / `shouldSuppressClearedSubtitle`（`_suppressedCaptionSignature`）を導入し、番組終了直前に `mpv` が残す同一字幕の 2Hz 再表示・再消去点滅を根絶。あわせて消去時も `_lastSeenSubStartSeconds` を保持し、`waitingForTsLayout` 最大 3 回（45ms）待避で TS 座標到着前の瞬間位置ブレを解消。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - `TmhbApp` `GoogleSans`+`LINESeedJP` テーマ、サイズ・書体 4 択・`影（中央）`、`PlayerOsdClockOverlay`、消去済み再表示抑止、自動折り返し 1 行ピル＆放送枠中央配置テストを追加・更新し、`dart analyze` (`No issues found!`) および全 679 テスト合格を確認。

### 第28弾（Phase 30：単一多角形字幕背景＆密行間、`影（中央）` ＆時計影／ウェイト調整、OSD フェード＆枠なしバッファ 3 秒更新、チャンネル切替カード矢印アイコン化）

1. **字幕の隙間なし単一多角形背景＆行間詰め (`lib/ui/subtitle_overlay.dart`)**:
   - `TextStyle.height` および `_strutStyle` を `1.28` → `1.20` へ詰め、行間ギャップをなくした `SubtitleUnifiedBackgroundBox` / `RenderSubtitleUnifiedBackgroundBox` ＋ `buildUnifiedSubtitlePolygonPath` を実装。複数行でも背景を 1 つの閉多角形（外角・段差内角とも `radius: 5.0` 角丸、微差は外縁へ吸着）として 1 回のみ塗ることで、行間の隙間も半透明 2 重塗りも出さずに 2 行目以降の末尾ぴったりで切り落とせるように改善。
2. **`影（中央）` と左上時計影の独立・広域化＆時計ウェイト 1 段細字化 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/player_screen.dart`)**:
   - 字幕 `SubtitleEdgeStyle.thickShadow` を中心（`Offset.zero`）4 層の半透明広域シャドウ（最大ぼかし `0.62 * fontSize` / 上限 `30px`）へ変更し、厚みを Phase 28 と Phase 29 の中間に抑えつつ広がりを約 2 倍に拡大。
   - `PlayerOsdClockOverlay` に独立した軽めの 3 層広域シャドウ `resolveOsdClockTextShadows(44)` を実装し、フォントウェイトを実質 `700` 相当（`w600`）から 1 段細い `FontWeight.w500`（`GoogleSans-Medium`）へ変更。
3. **OSD バッファ枠線削除・3 秒間引き更新・OSD フェードアニメーション・単色三角アイコン化 (`lib/ui/player_screen.dart`)**:
   - `_buildBufferBadge()` の白枠線（`Border.all`）を削除し、`shouldRefreshOsdBufferBadge`（`playerOsdBufferBadgeRefreshInterval = 3s`）と `_syncDisplayedBufferBadge` で表示中の数値更新を 3 秒間隔へ間引きしてちらつきを解消。
   - `_PlayerScreenState` に `TickerProviderStateMixin` ＋ `_osdFadeController`（`180ms` / `160ms`、`ExcludeFocus` / `IgnorePointer` 即時返却付き）を導入し、OSD と左上時計の表示／非表示を滑らかにフェード。
   - `LiveChannelSwitchPreviewCard` の `'◀'` / `'▶'` 文字（`GoogleSans` 下でカラー絵文字フォールバックする問題）を、テキスト色一致の単色ベクター `Icons.play_arrow`（`Transform.flip` 反転）へ置換。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - `buildUnifiedSubtitlePolygonPath`（L 字内/外ステップ・微差吸着）、`resolveOsdClockTextShadows` vs `thickShadow`、`shouldRefreshOsdBufferBadge`、`PlayerOsdClockOverlay` フェード透過、枠なしバッファバッジ、単色矢印アイコンテストを追加・更新し、`dart analyze` (`No issues found!`) および全 682 テスト合格を確認。

### 第29弾（Phase 31：Dart 直接 ARIB 字幕デコードによる録画／バッファ破壊根絶、シークバー水色統一、画質中立アイコン化、録画 OSD 2 段表記化）

1. **ARIB 字幕の Dart 直接デコード＆録画／バッファ保護 (`lib/core/arib_b24.dart`, `lib/core/dtcp/arib_ts_caption_tap.dart`, `lib/ui/subtitle_style_policy.dart`, `lib/ui/player_screen.dart`)**:
   - **原因究明**: 録画済み再生（および Live バッファあり／追いかけ再生）で数十秒おきに「バッファリング中…」停止＋バッファ `0` 戻りが起きていたのは、`shouldResetAribSubtitleDecoder`（`playbackTime - subStart > 14s` 等の過剰条件）により `_resetAribSubtitleDecoder` が `sid=no→id` を送信し、`Accept-Ranges: bytes` な録画ストリーム上で `mpv` がキャッシュ全破棄＋再シークを起こしていたためと特定。
   - **Dart 直接デコード化**: `arib_b24.dart` に単一セル復号ヘルパー `decodeAribB24OneByteCell` / `decodeAribB24TwoByteCell` を追加し、`AribTsCaptionTap`（リングバッファ `400 → 2400` 件拡張・重複 PES 置換・横方向話者分離・`startsWithClear`・16 種標準マクロ `0x60..0x6F`・C1/`COL` 話者色・DRCS `〓`）でテキストまで直接デコード。`resolveDirectAribPtsOffset`（`demuxer-start-time` / `firstStreamPtsSeconds` / `sub-start` 校正）および `resolveDirectAribTsSubtitleCues`（増分追記マージ・`TIME+CS`/単独 `CS` 消去・33bit ラップアラウンド対応）を `PlayerScreen._syncSubtitleTick` の最優先パスへ組み込み、録画・Live 問わず長時間の連続再生でも `libaribb24` や `mpv` の 500B 制限に依存しない表示を実現。
   - **安全ガード＆初回選択整理**: `shouldResetAribSubtitleDecoder` を 500B 溢れ直前 (`340B / 440B`) のみに絞り、`canResetAribSubtitleDecoderSafely` で Live 0 秒・非追いかけ再生・先読み 5 秒以下以外での `sid` 切替を完全禁止。さらに `_open()` で最初から `sid = _subtitlesOn ? 'auto' : 'no'` を設定し、`_applySubtitleSelection()` も既選択時の重複設定をスキップして開始直後の無駄な再シークを排除。
2. **シークバー水色統一・画質中立アイコン化・録画 OSD 2 段構成 (`lib/ui/format.dart`, `lib/ui/titles_screen.dart`, `lib/ui/player_screen.dart`)**:
   - `_buildSeekBarSection`（OSD・シーク HUD 双方）と `_buildSeekHud` のアクションチップ枠／アイコンをすべて `Colors.lightBlueAccent`（水色）へ統一。
   - `osdQualityButtonIcon` を新設し、解像度ラベル（元画質が SD の番組等）に左右されない中立アイコン `Icons.video_settings` へ統一。
   - `formatRecordedBroadcastTimeRangeJst` および `RecordedOsdProgramSection` を追加し、`titles_screen.dart` から `channelName`・放送日時範囲を `PlayerScreen` へ伝播（画質切替時も維持）して、録画 OSD を Live と同じ 2 段構成（上段：チャンネル名＋バッファ／下段：番組名＋`2026/11/24 (火) 18:00–18:03`）に刷新。
3. **検証 (`test/firetv_mod_test.dart`)**:
   - `shouldResetAribSubtitleDecoder` 更新に加え、`AribTsCaptionTap.parseAribStatementBody`（漢字/仮名/色/マクロ/DRCS/左右話者分離）、`resolveDirectAribTsSubtitleCues`（追記/消去/ラップアラウンド）、`canResetAribSubtitleDecoderSafely`、`formatRecordedBroadcastTimeRangeJst`、`osdQualityButtonIcon`、`RecordedOsdProgramSection` のテストを追加し、`dart analyze` (`No issues found!`) および全 685 テスト合格を確認。

### 第30弾（Phase 32：ARIB DRCS 絵文字・外字ビットマップのリアルタイム解析＆インライン字幕描画）

1. **ARIB DRCS ビットマップ解析＆キャッシュ (`lib/core/dtcp/arib_ts_caption_tap.dart`)**:
   - **原因究明**: 音符（`♪`）や通常矢印（`→`）が正しく表示される一方で『ローカル路線バスの旅』等で末尾の局独自絵文字・外字が `〓` に化けていたのは、放送波の DRCS ビットマップデータユニット（`0x30` 1バイト DRCS-1..15 / `0x31` 2バイト DRCS-0）および字幕管理グループ（`data_group_id` `0x00`/`0x20`）をスキップし、すべての DRCS 文字を一律 `'〓'` に置換していたためと特定。
   - **リアルタイム抽出・キャッシュ実装**: `AribDrcsGlyph` を導入し、字幕管理グループ（`0x00`/`0x20`、PTS 無し PES 許容）および字幕文グループ（`0x01`/`0x21`）の双方から `0x30`/`0x31` 非圧縮ビットマップ（`mode == 0` 1bpp 単色および `mode == 1` 2bpp/4bpp/8bpp 多階調）を事前解析して最大 `512` 件 LRU キャッシュ（`resetFraming()` では保持、`resetAll()` で消去）。さらに `ESC` による DRCS 面番号（`0x40..0x4F`）を保持し、1バイト/2バイト間の衝突を分離しつつ 2バイト DRCS-0 の先頭コード `0x2121` が空白扱いされないよう修正（未定義コードのみ `'〓'` へフォールバック）。
2. **DRCS モデル統合＆インライン字幕描画 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/player_screen.dart`, `lib/ui/subtitle_overlay.dart`)**:
   - `SubtitleStyledSpan.drcsGlyph`、改行分割（`splitSubtitleCueLines`）、重複判定（`SubtitleCue.dedupeKey` / `_cuesEqual`）、および直接解決（`resolveDirectAribTsSubtitleCues`）へ `drcsGlyph` を統合。
   - `PlayerSubtitleOverlay` へ `AribDrcsGlyphWidget`（`CustomPaint` による水平ラン結合描画・多階調アルファ・話者色・縁取り/`Paint.stroke`・右下/中央シャドウ追従）を追加し、自動折り返し計測 `_splitCueIntoVisualLines` に `PlaceholderDimensions` と `\uFFFC` 長一致スライス（`SubtitleUnifiedBackgroundBox` 連携）を組み込み。
3. **検証 (`test/firetv_mod_test.dart`)**:
   - 字幕管理グループ `0x00` での 1バイト DRCS-1（`0x4121`, 1bpp）・字幕文内 `0x31` での 2バイト DRCS-0（`0x2121`, 2bpp 4階調）・未定義 DRCS `〓` フォールバック・キャッシュ保持/消去テスト、および `AribDrcsGlyphWidget` の縁取り/中央影/狭幅自動折り返し多角形背景ウィジェットテストを追加し、`dart analyze` (`No issues found!`) および全 687 テスト合格を確認。

### 第31弾（Phase 33：Live 長時間視聴・CM 跨ぎ時の字幕タイムズレ＆過去字幕再表示根絶）

1. **直接 ARIB クロックの `libaribb24` 時刻リーク隔離＆CM 無字幕区間維持 (`lib/ui/subtitle_style_policy.dart`, `lib/ui/player_screen.dart`)**:
   - **原因究明**: Live 視聴開始約 10 分前後で開始当初の過去字幕が突如再表示され、その後しばらくすると正しい現在字幕に戻る現象の原因を特定。`resolveDirectAribPtsOffset` が裏でリーク累積している `mpv`（`libaribb24`）の `sub-start` および `playbackTime - firstStreamPtsSeconds` を参照していたことで基準オフセットが一時的に前方シフトしていた点、および 2 分超の CM 無字幕区間で `resolveDirectAribTsSubtitleCues` が `handled: false` を返してリーク済み `libaribb24` 側へ一時フォールバックしていた点の 2 点が原因。
   - **修正内容**: `resolveDirectAribPtsOffset` から `mpvSubStartSeconds` と `playbackTime - firstStreamPtsSeconds` の参照を完全撤廃し、Pure TS/demuxer 原点（`-demuxerStartTimeSeconds` / `-firstStreamPtsSeconds` / raw `0.0`）のみに固定。さらに `resolveDirectAribTsSubtitleCues` は整合済みストリームであれば 2 分超 CM 等の無字幕区間でも `handled: true`（空表示）を維持し、`PlayerScreen._syncSubtitleTick` でも毎ティック `demuxer-start-time` を最新化してオフセット変化時の診断ログを出力するよう改修。
2. **検証 (`test/firetv_mod_test.dart`)**:
   - `mpvSubStartSeconds` に `+600s` のリーク値が入っても過去字幕を再生せず最新字幕を維持すること、無 `demuxerStartTimeSeconds` 時でも `-firstStreamPtsSeconds` へ固定されること、生 PTS 再生 (`0.0`)、および 2 分超 CM 無字幕区間での `handled: true` 維持 / 非整合時 `handled: false` の回帰テストを追加し、`dart analyze` (`No issues found!`) および全 689 テスト合格を確認。

### 第32弾（Phase 34：Fire OS 6/7 対応・1GB厳格DRバッファガード・API28以下 `mpv` 初期化ハング対策・映像デコード方式切替）

1. **案A：対応 OS 拡大と `setsockopt` JNI 互換化 (`android/app/build.gradle.kts`, `android/app/src/main/cpp/tmhb_fcntl.c`, `android/app/src/main/kotlin/com/markun/tmhb/MainActivity.kt`, `lib/app/firetv_helper.dart`, `lib/app/bootstrap.dart`, `lib/main.dart`)**:
   - **原因究明**: Fire TV Stick 4K Max 第1世代（Fire OS 7 / Android 9 / API 28）で「パッケージの解析中に問題が発生しました」となったのは `minSdk = 29` による不一致のため。また `Os.setsockoptInt` は API 26 導入のため API 25 以下（Fire OS 6）で `NoSuchMethodError` リスクがあった。
   - **修正内容**: `minSdk = 24`（Android 7.0+ / Fire OS 6〜8）へ引き下げ、`tmhb_fcntl.c` に `Java_com_markun_tmhb_FcntlCompat_nativeSetsockoptInt` を追加して `AkeSocketConnection.connect` を `FcntlCompat.setsockoptInt` に統一（R8 keep 適用済み）。さらに `listCredentialCandidateFiles()` へ `Downloads`（複数形）フォルダ走査を追加し、`getAndroidSdkInt` (`Build.VERSION.SDK_INT`) を `androidSdkIntProvider` 経由で起動時解決。
2. **空き容量 1 GiB 厳格保護・元画質 (DR) 基準バッファガード＆おすすめ表示 (`lib/ui/player_cache_policy.dart`, `lib/ui/settings_screen.dart`)**:
   - `minFreeDiskReserveBytes` を `512 MiB → 1024 MiB`（1 GiB）へ引き上げ、`computeMpvBufferPlan` でも前後キャッシュ合計が `availableDiskBytes - 1 GiB` 以内に収まるよう厳格ガード。
   - DR 基準（`110 MiB/分`）の `estimateBufferDiskBytes` と `evaluateBufferOptions`（`1.5 GiB` 余裕時はディスク先読みを、余裕不足時は RAM `30秒` を「おすすめ」、1 GiB 未満になる選択肢を「容量不足」で選択＆フォーカス不可）を実装し、`SettingsScreen` のバッファ選択ダイアログへ端末空き容量表示とともに統合。
3. **Fire OS 7 以下 `media_kit` 初期化永久ハング対策＆映像デコード方式切替 (`lib/app/mpv_compat.dart`, `lib/app/providers.dart`, `lib/ui/player_screen.dart`, `lib/ui/settings_screen.dart`)**:
   - **実機ログ解析知見**: 第1世代ログ 10 本を解析した結果、(a) API 28 以下の `execmem` 非制限＋`InitializerNativeCallable` 経路で `mpv_initialize()` 後に `mpv_set_wakeup_callback()` が登録される際のエッジトリガ競合による 45 秒無通信ハング、(b) DR (MPEG-2 1080i) での MediaCodec 詰まり、の 2 点を特定。
   - **修正内容**: API 28 以下（`shouldUseLegacySyncMpvInit`）に限り `PlayerConfiguration(async: false)` ＋ FFI `mpv_wakeup` キック (`kickMpvEventLoop`) を適用（Fire OS 8 等 API 29+ は無変更）。さらに `VideoHwdecMode`（`標準（自動）` / `MPEG-2 のみソフトウェア` / `すべてソフトウェア`）を `videoHwdecModeProvider` (`firetv_video_hwdec_mode`)・設定 UI・`PlayerScreen` へ実装し、`hwdec-current` / `video-codec` / `vo-configured`・初期化所要時間・wakeup kick の診断ログを追加。
4. **検証 (`test/firetv_mod_test.dart` ＆ Release APK 実ビルド検証)**:
   - 1 GiB 制約反映と `shouldUseLegacySyncMpvInit` / `evaluateBufferOptions` / `VideoHwdecModeNotifier` / `SettingsScreen` バッファガード＆デコード方式ウィジェットテストを追加し、`dart analyze` (`No issues found!`) および `test/firetv_mod_test.dart`（109 件全パス）、全テスト（692 件パス・上流 `test/epg_genre_test.dart:177` の 23 時台日付跨ぎ 1 件のみ失敗）を確認。
   - 署名付き Release APK (`113,258,047` bytes / SHA-256 `134098e4...`) で `minSdkVersion:'24'`・`armeabi-v7a` / `arm64-v8a` 両 ABI の `nativeSetsockoptInt` / `nativeFcntlInt` / `tmhb_aes128_cbc_decrypt` シンボル・APK v2 署名 (`CN=torne HB FireTV`) を確認。

### 第33弾（Phase 35：Live 視聴中の番組情報鮮度維持・左右CH切替カード動的更新・番組詳細オンデマンド化＆境界自動クローズ・CS 誤参照修正）

1. **左右チャンネル切替カードの現在番組動的解決 (`lib/ui/live_channel_switch_policy.dart`, `lib/ui/player_screen.dart`, `lib/ui/live_screen.dart`)**:
   - `ResolvedLiveSwitchProgram` / `resolveLiveSwitchEntryProgram` および共通 EPG 抽出ヘルパー (`sortEpgEventsByStart` / `findActiveEpgEvent`) を実装し、現在放送帯の全サービス EPG マップ (`initialLiveBandGuideEvents` / `loadLiveBandGuideEvents`) からカード表示時点の番組名・放送時間を動的解決するよう修正。
   - EPG が未取得または CS 等で一致が無くスナップショットが終了時刻を過ぎている場合（`isStale`）はスロットリング付き（最短 20 秒間隔）で `onRefreshLiveChannels` (`liveChannelsProvider` invalidate＋再取得) をバックグラウンド実行してカードを即時更新し、チャンネル切替後の新規 `PlayerScreen` へも最新メタデータを引き継ぐよう改善 (`_resolveChannelFromSwitchContext`)。
2. **OSD「番組詳細」のオンデマンド生成＆番組境界自動クローズ＋録画確認ダイアログ同期 (`lib/ui/player_screen.dart`)**:
   - Live 視聴中の「番組詳細」を常時生成からボタン押下時オンデマンド生成 (`resolveLiveProgramDetail` / `formatEpgEventDetailBody` / `formatLiveChannelDetailMeta`) へ変更し、未一致／期限切れ時のみ `EPG → liveChannelsProvider` の順で裏取得 (`_loadLiveDetailOnDemand`)。次の番組へ切り替わった直後は古い詳細本文が混入しないよう保護し、詳細表示中に番組境界を跨いだ場合は `shouldCloseLiveDetailOnBoundary` により自動で閉じる挙動を実装（再度開くと新番組の詳細を読み込む）。
   - 「この番組を録画」確認ダイアログの番組名も、開始時の固定値ではなく現在時刻の解決済み番組名 (`resolveLiveOsdProgramInfo`) を参照するよう修正。
3. **CS 放送波の地デジ誤参照バグ修正＆録画フォールバック改善 (`lib/ui/live_screen.dart`)**:
   - `_buildLivePlayerScreen` と `_startCurrentLiveRecording` が「BS か否か」の 2 択で CS 視聴時に誤って地デジの EPG／チャンネル一覧を参照していた不具合を修正し、`terrestrialBroadcastingType` / `bsBroadcastingType` / `csBroadcastingType` を厳密分離。さらに `_startCurrentLiveRecording` では EPG 未一致かつ開始時スナップショットが期限切れだった場合に `liveChannelsProvider` を 1 回最新化してから録画予約を組み立てるよう改善。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - `resolveLiveSwitchEntryProgram`・`LiveChannelSwitchPreviewCard`（動的/静的互換）・`formatEpgEventDetailBody`・`resolveLiveProgramDetail`（境界更新・古い説明非漏洩・CS フォールバック）・`shouldCloseLiveDetailOnBoundary` の単体/ウィジェットテストを追加。

### 第34弾（Phase 36：番組表/詳細画面戻り時の「録画中」誤表示根絶・直前視聴番組/カーソル自動同期＆ポップアップ補強）

1. **「録画中」バッジの放送中番組厳格判定 (`lib/ui/live_recording_policy.dart`, `lib/ui/live_screen.dart`, `lib/ui/epg_screen.dart`)**:
   - `isProgramMatchingActiveRecording` を追加し、表示中の番組が現在放送中（`programEnd > now`）かつ実行中予約の時間帯と重なるときのみ `● 録画中` を表示するよう厳格化（同じチャンネルで次の B 番組を途中録画し始めた際に、期限切れ A 番組詳細へ「録画中」が誤表示される不具合を構造的に防止）。
   - 番組表ポップアップ（`showEpgEventDetail`）の `recordingNow` 判定にも `event.end.isAfter(now)` ガードを追加し、`findMatchingSchedule` では途中時刻開始の即時録画（`eventId == 0`）も終了時刻一致＋枠内開始なら該当番組（B 番組）へ正しく紐づくよう補強。
2. **「チャンネルの詳細」＆ TV視聴一覧の EPG 動的解決＋再取得 (`lib/ui/live_screen.dart`)**:
   - `resolveLiveChannelDisplay` を実装し、`LiveChannelDetailView` と `_LiveList` が古い `LiveChannel` スナップショットではなく EPG キャッシュ（地デジ/BS）の現在番組を即座に表示するよう改善（`openLiveChannelForEpg` でも期限切れキャッシュ検知時に `liveChannelsProvider` を自動再取得）。
3. **最終視聴チャンネルの完全追跡＆詳細/番組表カーソル自動同期 (`lib/ui/player_screen.dart`, `lib/ui/live_screen.dart`, `lib/ui/epg_screen.dart`)**:
   - `PlayerScreen` に `onLivePlaybackFinished` を追加し、全 4 箇所の `Navigator.pushReplacement`（左右チャンネル切替・画質切替・フェイルオーバー・録画チャンネル切替）を跨いで本当に再生を閉じた瞬間の最終視聴チャンネルを返却 (`_pushReplacementPlayer`)。
   - `LiveChannelDetailPage`（および TV 視聴 2 ペイン `_LiveScreenState`）が戻り時に直前視聴チャンネル＆最新番組へ自動追従し、番組表（`_EpgScreenState`）へ戻った際も予約一覧更新後に該当バンド・当日・最終視聴番組のタイル（`findEpgTileTargetForLiveChannel`、サブチャンネル非表示時はメイン局フォールバック）へ縦横スクロール＆フォーカス移動するよう連携。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - Phase 36 単体・ウィジェットテスト 6 件（`isProgramMatchingActiveRecording`・`resolveLiveChannelDisplay`・`findMatchingSchedule` 途中録画・`showEpgEventDetail` 終了ガード・`findEpgTileTargetForLiveChannel`・`LiveChannelDetailView` EPG B番組＆CS 期限切れ非表示）を追加。

### 第35弾（Phase 37：TV視聴一覧の進捗グラフ／次番組／境界自動更新 ＆ Live 一時停止最大5分プレイバック／左右シーク）

1. **TV視聴一覧への進捗バー・次番組表示＆最短番組境界自動更新 (`lib/ui/live_screen.dart`)**:
   - `ResolvedLiveChannelDisplay` と `resolveLiveChannelDisplay` を拡張し、各チャンネルの放送経過進捗 (`progress`) および次の番組タイトル・時間帯（地デジ・BS EPG 連携、CS 等 EPG 非対応帯は現在番組進捗のみ）を解決できるよう実装。
   - 共通行コンポーネント `_LiveChannelListTile` で「局名＋録画中／時間・現在番組＋水色 `LinearProgressIndicator`／`[次]` 次番組名・時間」のコンパクト 3 段構成へ刷新（単一・複数台 nasne 両対応）。
   - `_LiveList` を `ConsumerStatefulWidget`（`WidgetsBindingObserver` 併用）化し、`computeNextLiveListRefresh` により「30 秒定期進捗更新」と「表示中チャンネル全体の最短終了時刻（＋1 秒）での即座番組切替＋裏 `liveChannelsProvider`/`schedulesProvider` 再取得（フォーカス維持）」を両立。
2. **Live 過去最大 5 分ディスクキャッシュ配分 (`lib/ui/player_cache_policy.dart`)**:
   - `computeMpvBufferPlan` における Live の過去キャッシュ上限 (`demuxerMaxBackBytes`) を従来の固定 `2 MiB` から最大 5 分（`livePauseTimeshiftSeconds = 300`：モバイル ~105 MiB / DR ~550 MiB）へ拡張し、既存の空き容量 1 GiB 厳格保護の下で先読み・過去バッファをバランス配分するよう修正（極小空き容量端末向けの低容量 RAM フォールバックも維持）。
3. **Live 一時停止／追いかけ／プレイバック中の左右 ±10 秒シーク・等速プレイバック・1本シークバー統合＆録画注意文 (`lib/ui/player_screen.dart`)**:
   - `mpv` の Live キャッシュシークを確実に有効化するため `_open` で `force-seekable=yes` / `demuxer-seekable-cache=yes` を設定し、`seekable-ranges` と `playback-time`/`time-pos` の座標系を揃えた (`resolveLiveCacheCoordinatePos`) 上で `seek <delta> relative+keyframes` によるキャッシュ内シークを実行。等速プレイバック中の自動終了誤発火も遮断し、右キー／「現在位置へ」／倍速追いつき時のみ CH 切替へ復帰。
   - キー押下時点の即時上限クランプ (`clampLivePendingSeekDelta`) と符号安全ヘルパー (`liveDirectionKeySeekDeltaSeconds`・二重反転バグ防止) を導入し、長押し／連打時もプレイバック可能範囲外へ進まず先頭で「これ以上戻れません」停止。一時停止解除時は未確定シークを先出し反映してから再生再開。通常 LIVE 中の自然先読み分は `現在位置 (LIVE)` 表記に統一。
   - シークバーを「番組トータル時間 1 本バー (`LiveProgramProgressBar` / `resolveLiveTimeshiftBarState`)」へ統一（戻れる限界の白目盛り＋ハイライト、LIVE 現在位置の赤ライン、再生位置の白丸サム、`戻れる範囲`／`現在位置からの遅れ` 表示）。OSD 非表示時は下部シーク HUD 単体で表示し、OSD 表示時は既存 `LiveOsdProgramSection` に統合（二重バー廃止）。
   - Live 通常視聴中（ライブ端・再生中）の左右キーは従来の 2 段階チャンネル切替、一時停止後または追いかけ／プレイバック中の左右キーは `-10秒` / `+10秒` 早戻し・早送り（ARIB 字幕オフセット `_aribPtsOffset` 維持）へ切替。左キーで戻してから決定キーで再開すると **等速 (1.0x) プレイバック**（`プレイバック` バッジ）、戻さず一時停止→再開時は従来の倍速追いかけ（OSD で相互切替可）。遅延再生中の「この番組を録画」確認ダイアログには `buildLiveRecordingConfirmContent` で注意書きを追加。
4. **検証 (`test/firetv_mod_test.dart`)**:
   - Phase 37 単体・ウィジェットテスト 8 件（Live 5 分過去キャッシュ＆ 1 GiB 保護分割、`seekable-ranges` / `clampLivePendingSeekDelta` / `resolveLiveCacheCoordinatePos`・シーク境界・ライブ端復帰、CH 切替ロック・プレイバックバッジ・録画注意文、`resolveLiveTimeshiftBarState` ＆ `LiveOsdProgramSection` 統合バー描画、`ResolvedLiveChannelDisplay` 進捗/次番組・最短境界タイマー計算、`LiveScreen` 960×540 描画）を追加。

### 第36弾（Phase 37.3 + 38：Live 4色バー＆下部シークHUDバッジ、EPG解析Isolate高速化＋スピナー、3桁チャンネル番号＆局ロゴ永続キャッシュ展開）

1. **Live 状態バッジの下部シーク HUD 展開＆4状態シークバー配色 (`lib/ui/player_screen.dart`)**:
   - `liveStatusPresentation` を新設し、OSD メニューおよび下部シークバー単体（`_buildSeekHud`）双方の右上へ共通バッジと連動バー色を適用（`LIVE`=赤／`一時停止`=緑 `#2E7D32`・バー `#66BB6A`／`追いかけ再生`=オレンジ／`プレイバック`=青・バー水色）。一時停止中に左キーで巻き戻している間は「`プレイバック`＋`一時停止`」の2バッジ＋水色バーを表示し、右キーで現在位置へ戻した際は一時停止単体へ復帰。下部シーク HUD 左端アクション枠色も同期。
2. **EPG 解析・キャッシュ処理の高速化＆別スレッド化＋読み込みスピナー (`lib/core/parsing/epg.dart`, `services/epg.dart`, `registration_store.dart`, `ui/live_screen.dart`)**:
   - `crc32Mpeg` を 256 エントリ参照テーブル化し、`_findSections` を全チャンネル総当たりから `(transportStreamId, networkId)` インデックス付き 1 パス走査へ最適化。
   - EPG バイナリ解凍／解析 (`parseEpgResponsePayload`)・キャッシュマージ・`EpgGuideCache` 大規模 JSON 読み書きを `Isolate.run` へ逃がし、BS 切替や番組表初回取得時のメインスレッド硬直を解消。
   - TV 視聴一覧（`_LiveList`）で地デジ／BS の EPG 初回取得中は「次の番組を読み込み中…」コンパクトスピナーを表示（取得完了で即非表示、CS は対象外）。一覧進捗バー色をライト `#0288D1`／ナイト `lightBlueAccent` へ調整。
3. **3桁チャンネル番号＆局ロゴ画像のディスクキャッシュ化＆全画面展開 (`lib/core/store/registration_store.dart`, `app/bootstrap.dart`, `app/providers.dart`, `app/state.dart`, `app/bs_epg_providers.dart`, `core/parsing/epg.dart`, `ui/channel_badge.dart`, `live_screen.dart`, `epg_screen.dart`, `player_screen.dart`)**:
   - ARIB 伝送仕様により `PLTE` / `tRNS` チャンクが省略された放送局ロゴ（Color Type 3）に対し、ARIB STD-B24 / TR-B14 規定の固定 129 色 CLUT から標準 `PLTE` + `tRNS`（PNG CRC-32 付き、ビット深度別エントリ上限対応）を補完する `normalizeAribLogoPng` を導入（既存 `ChannelLogoCache.load` 時も自動補完）。
   - `ChannelLogoCache` (`channel_logo_cache.json`) を新設し、取得済みロゴ PNG を永続保存（手動「更新」時のみキャッシュ削除＋再取得）。`csChannelsProvider` / `csChannelLogosProvider` もベストエフォート追加。
   - 共通部品 `ChannelLogoPlate`（背景枠・余白なしの `ClipRRect` 直接角丸描画）と `ChannelNumberBadge`（`031` / `101` 等の 3 桁番号、5 桁 UPnP `channelNr` 除外）を作成し、TV 視聴一覧ではロゴ直下へ背景・枠なしのシンプルテキスト（14.5dp 太字）表示、TV 視聴詳細／番組表 `_ChannelHeader`／プレイヤー OSD ヘッダー 1 行目／左右チャンネル切替カードへ統一展開。
4. **Live OSD リアルタイム更新・プレイバック番組またぎ同期・EPG 編成変更＆ロゴ更新耐性強化 (Phase 38.3 — `core/models/epg.dart`, `core/services/epg.dart`, `core/store/registration_store.dart`, `app/state.dart`, `app/bs_epg_providers.dart`, `ui/player_screen.dart`, `ui/live_screen.dart`, `ui/epg_screen.dart`)**:
   - `_openOsd()` の 1 秒タイマーから `shouldPollLiveCacheOnOsdTick` 条件で mpv キャッシュ範囲を毎秒ポーリングし、`hasLiveCacheRangeDisplayChanged`（`.round()` 変化検知含む）と確定タイマー `_osdOpen` 対応により、OSD を閉じずに「戻れる範囲」とシークバーがリアルタイム更新されるように修正。
   - `resolveLivePlaybackLagSeconds` / `resolveLivePlaybackClock` によりプレイバック・一時停止・追いかけ再生中の映像時刻を算出し、番組境界をまたいでも再生位置側の番組名・残り時間・次番組・シークバー・「番組詳細」（および自動クローズ判定）を正確に追従（録画確認ダイアログ・左上時計は現在時刻維持）。EPG 非対応バンド向けに視聴中番組履歴フォールバックも追加。
   - `mergeEpgGuideWithCache` で新 EPG と重複／同一 `eventId` 時間移動（±24h）した旧キャッシュ番組を確実に破棄して編成変更時の亡霊残存を解消。TV 視聴一覧でもリアルタイム有効な UPnP 情報を旧 EPG より優先（`resolveLiveChannelDisplay`）し、更新ボタン・15 分間隔の境界/再表示・プレイヤー OSD 10 分超過時サイレント再取得を整備。
   - `ChannelLogoCache` へ 7 日間 TTL（`channelLogoCacheMaxAge`）とチャンネル一覧署名（`buildChannelLogoSignature`：局追加・番号/局名変更検知）を導入しつつオフライン時フォールバックを維持し、`invalidateChannelLogosWithCacheReset` のキャッシュ削除先行 `await` と全更新ボタンでのチャンネル一覧無効化を修正。
5. **ライブ安定稼働復旧＆ストリーム基準時刻アンカー固定 (Phase 38.4 — `ui/live_screen.dart`, `ui/player_screen.dart`, `app/state.dart`, `app/bs_epg_providers.dart`, `core/store/registration_store.dart`)**:
   - **安定稼働最優先の再設計**: ライブ再生開始直後や OSD 表示中・TV 視聴再表示・番組境界で走っていた自動 EPG 再取得（`forceRefresh: true`・10分/15分タイマー再取得）とロゴ取得の `channelsProvider` 依存チェーン（および `savedAt` 欠落キャッシュの即時ミス判定）を撤去し、Phase 38.2 時点の軽快・安定した DTCP-IP 再生挙動を復元。`shouldPollLiveCacheOnOsdTick` も再生開始後かつ非バッファ中のみへ制限。
   - **一時停止・EOS 時の番組ズレ解消**: mpv の最新キャッシュ端が前進している間の実時刻からストリーム基準時刻 `_liveStreamEpoch` を記録・固定し、一時停止放置（バッファ満杯／上流 EOS）でキャッシュ端が停止しても `streamEpoch + 再生位置` から再生中の番組放送時刻を算出（例: 「みんなのうた」一時停止放置で「視点・論点」に変わらない）。併せてマルチ区間 `seekable-ranges` の全体最先端（`liveEdgeSeconds`）保持、`clampedDelta == 0` 時の `_livePendingSeekBaseSec` 残留解消、`mergeLiveProgramEventLists` による過去番組履歴の非破壊保持を実装。
6. **検証 (`test/epg_guide_cache_test.dart`, `test/firetv_mod_test.dart`)**:
   - 第25弾「一時停止」バッジ色アサーションを緑へ更新し、`liveStatusPresentation` 6パターン、`ChannelLogoCache`（レガシー自動補完・7日TTL・編成署名・オフラインフォールバック）、3桁番号解決、`crc32Mpeg` テーブル検証、`normalizeAribLogoPng`（8bit/4bit `dart:ui` 実 PNG デコード＆RGBA 画素一致確認）、`LiveProgramProgressBar`・`LiveChannelSwitchPreviewCard`・`LiveScreen` EPG スピナー＆ロゴ直下番号描画、Phase 38.3（OSD ポーリング・番組またぎシークバー＆詳細・UPnP 緊急編成優先・EPG マージ亡霊除去）テストを追加。

### 通常Live再生「再バッファ段階回復」 (`1.5.0+126`, `lib/ui/player_cache_policy.dart`, `lib/ui/player_screen.dart`, `test/live_buffer_and_chase_test.dart`)
- **背景（観測済みの事実）**:
  - 車載 Fire TV + mineo（ドコモ）回線 + FS040W ルーターでの自宅 nasne Live 視聴において、自宅回線（v6プラス）とテレビアンテナは安定している一方で、国道46号沿い（角館町西長野桂渕付近）の細い PREMIUM 4G 帯など短時間の切断が頻発する区間では、60秒設定でも再生開始後に `cache-pause-wait` が 15 秒へ落ち、等速再生ではライブ先端からの遅れ（バッファ）が設定値へ戻らない構造になっていた。
  - 加えて中断後の自動再開 `_resume()` は `_initialPlaybackStarted = false` へ戻すことで `plan.cachePauseWaitSeconds`（例: 300秒）を全量待ちする経路を共用しており、長時間設定での再接続待ちが過大になっていた。
- **設計・実装内容**:
  - **対象範囲**: 通常Live（`widget.live && !widget.isChasePlayback`）のみ。録画済み・追いかけ再生・既存の `computeMpvBufferPlan` 戻り値は変更しない。
  - **純粋ポリシー `LiveRebufferRecoveryPolicy` (`lib/ui/player_cache_policy.dart`)**:
    - ラダー基準 `[15, 30, 60, 120]` と設定値上限を組み合わせる `buildLiveRebufferRecoveryLadder` を追加（`0`→`[0]` 無効、`15`→`[15]` 無効、`30`→`[15, 30]`、`60`→`[15, 30, 60]`、`180`→`[15, 30, 60, 120, 180]`、`300`→`[15, 30, 60, 120, 300]`）。
    - 上昇条件: 直近 180 秒（`liveRebufferEscalationWindow`）以内に持続再バッファ（3 秒以上、`kMinInstabilityRebufferDuration`）または中断が 2 回目（`liveRebufferEscalationThreshold`）に達すると 1 レベル上昇し、以後は窓内 2 回以上のたびに上限まで上昇。`LiveInstabilityDetector` の `dismiss` や `onToggleChaseMode` と独立し、同一枯渇エピソードでの二重カウントを `_sustainedRebufferRecordedForCurrentStall` で抑止。ユーザー一時停止・チャンネル切替・録画競合対応中はカウントしない。
    - 下降条件: 実再生中かつバッファ残量が `target - 1.5` 秒以上（`liveRebufferStableMarginSeconds`）を連続 5 分（`liveRebufferDecayStableDuration`）維持したら 1 レベル下降。残量不足またはユーザー一時停止時は安定カウントを 0 リセット（レベルは維持）。1 秒周期 `_proxyReconnectTimer` に相乗りし 60 秒ごとに評価。下降時は `cache-pause-wait` を即時反映し、通知は出さない。
    - リセットと保持: チャンネル切替（新画面生成）と明示的な再開始（`_retryFromStartError` → `_open(resetRecovery: true)`）のみレベル 0 へリセット。同一セッション内の一時停止・再開、および内部的な `_open()` 再実行ではレベルを保持。OSD でのバッファ設定変更時は `reconfigure()` で維持可能な範囲にクランプして引き継ぐ。
  - **目標適用・案Aフォールバック (`lib/ui/player_screen.dart`)**:
    - `_activeRebufferWaitSeconds`（再バッファ・ストール監視・オーバーレイ分母・トップアップ復帰用）と `_activePreBufferWaitSeconds`（初回 `_open()` のみ設定値全量、`_resume()` はバックグラウンド自動解放復帰も含め一括で段階目標）へ分離。
    - レベル上昇時はコーナー通知を 1 回表示（表記は `_formatOverlaySeconds` 準拠: `30秒` / `1分` / `2分` / `3分` / `5分`）し、`cache-pause-wait` を即時更新。持続再バッファ判定時点（3 秒）で未再開ならストールタイマーを新目標基準 `max(30, target + 20)` 秒へ張り直し、`_rebufferRecoveryActiveTargetSeconds` で目標を保持。
    - 案Aの強制一時停止フォールバック: まず `cache-pause-wait` 変更で待機し、もし mpv が旧目標のまま目標未達で再開（`buffering=false` / `playing=true` / ポーリング）してきた瞬間だけ `_player.pause()` で強制一時停止（`_rebufferRecoveryToppingUp`）して目標まで蓄積する。
    - ストール・再開ウォッチドッグ: `computeEffectiveStallTimeout` は `max(30, 現在目標 + 20)` 秒、`computeResumeWatchdogTimeout` は `max(45, 現在目標 + 30)` 秒で段階目標に連動（先送り最大 2 回 × 10 秒は維持）。
    - リングログ（ホスト名・IP アドレス・資格情報なし）: `rebuffer_escalate`（`level`, `target`, `countInWindow`, `ahead`, `reconn`）、`rebuffer_decay`（`level`, `target`, `stableSeconds`）、`rebuffer_start`（既存項目に加え `level`, `target`）、および案A判別用の `rebuffer_recovery_enforced_pause` / `rebuffer_recovery_complete`（`enforcedPause=false/true`, `cacheFull`）を追加。
- **検証結果（ホスト側）**:
  - `flutter analyze --no-pub`: `No issues found! (ran in 5.1s)`
  - `flutter test --no-pub test/live_buffer_and_chase_test.dart test/app_version_test.dart test/error_messages_test.dart test/firetv_mod_test.dart`: 全 219 件パス（ラダー 0/15/30/60/180/300 秒、180 秒窓と失効、上限キャップ、安定 5 分下降と残量不足/一時停止でのリセット、リセット/OSD `reconfigure`、段階目標でのストール/再開ウォッチドッグ算出を含む）。
- **未確定事項・実機検証待ち（Fire TV 4K Max / 3rdGen）**:
  - バッファリング中の `cache-pause-wait` 動的変更が mpv 側で効くか未確認（実機リングログの `rebuffer_recovery_complete` における `enforcedPause=false` / `rebuffer_recovery_enforced_pause` 出現有無で判定予定）。
  - Wi-Fi 切断 10 秒 / 30 秒 / 60 秒 / 3 分 / 6 分でのレベル遷移と再開時間、60 秒設定で 30 秒切断 3 回時の挙動、安定区間 10 分での段階下降、チャンネル切替・一時停止・OSD 設定変更でのレベル保持/リセット。
  - 空き容量不足で RAM フォールバック（24 MiB）になった場合の `_isDemuxerCacheNearFull` 早期解除挙動と、強制一時停止→再開後に `_liveDelayedByPause` 誤遷移・再生速度変化が起きないこと。

---

## 3. 全変更・追加ファイル一覧 (vs アップストリーム `78d74a8`)

| 種別 / ファイル | 主な変更・追加内容 |
| :--- | :--- |
| `README.md` | 非公式 Fire TV フォークの明記・MIT ライセンス／共存注記を追加 |
| `CLEANUP_BUILD_ENV.md` | ビルド用に一時導入したツール・キャッシュ・作業ディレクトリの削除手順（ローカル用） |
| `FIRETV_CHANGES.md` | 公式 v1.5.0 からの現在の変更仕様まとめ＋追加機能別枠ドキュメント（ローカル専用） |
| `FIRETV_MOD_LOG.md` | 本ドキュメント（Fire TV 改修ログ・技術知見・再ビルド手順・ローカル専用） |
| `assets/fonts/` (`GoogleSans-Regular.ttf`, `GoogleSans-Medium.ttf`, `GoogleSans-Bold.ttf`, `GoogleSans-OFL.txt`, `LINESeedJP-Regular.ttf`, `LINESeedJP-Bold.ttf`, `KosugiMaru-Regular.ttf` ほかライセンス) | UI 標準用 `Google Sans`（Regular/Medium/Bold）および日本語/字幕用 `LINE Seed JP`（Regular/Bold）・`Kosugi Maru` のバンドルアセット |
| `pubspec.yaml` | `GoogleSans` (400/500/700) / `LINESeedJP` (Regular 400 / Bold 700) / `KosugiMaru` フォントファミリーのアセット登録を追加 |
| `android/app/build.gradle.kts` | `applicationId` を `com.markun.tmhb.firetv`、`minSdk` を `24`、`versionName` を `-firetv` に変更 |
| `android/app/src/main/AndroidManifest.xml` | TV 用 `LEANBACK_LAUNCHER` / `tv_banner`（`<application>` ＋ `<activity>` 双方） / `READ_EXTERNAL_STORAGE` + `WRITE_EXTERNAL_STORAGE` (`maxSdkVersion="32"`) + `MANAGE_EXTERNAL_STORAGE` 宣言 |
| `android/app/src/main/res/drawable/tv_banner.png` / `drawable-xhdpi/tv_banner.png` | Fire TV ホーム画面用バナー画像 |
| `android/app/src/main/cpp/CMakeLists.txt` | `tmhb_aes.c` (`-O3`) のビルド対象追加 |
| `android/app/src/main/cpp/tmhb_aes.c` | ネイティブ C T-table AES-128-CBC 復号実装 (`tmhb_aes128_cbc_decrypt` 等) |
| `android/app/src/main/cpp/tmhb_fcntl.c` | JNI `nativeFcntlInt` に加え `nativeSetsockoptInt` を追加し API 24〜25 の `setsockopt` 互換を確保 |
| `android/app/src/main/kotlin/com/markun/tmhb/MainActivity.kt` | `com.markun.tmhb/firetv_helper` MethodChannel（音量最大化・VPN/Tailscale・`MANAGE_EXTERNAL_STORAGE` 判定/設定誘導＋`Download`/`Downloads` 走査・`StatFs` 残容量 `getCacheAvailableBytes`・`getAndroidSdkInt`）、`FcntlCompat.setsockoptInt` |
| `lib/app/bootstrap.dart` | `fileStoreContainer` に `mpvCacheDirectory` / `androidSdkInt` オプション引数および `channel_logo_cache.json` (`channelLogoCacheStoreProvider`) を追加 |
| `lib/app/bs_epg_providers.dart` | BS に加え CS (`csChannelsProvider` / `csChannelLogosProvider`) およびロゴディスクキャッシュ参照・強制再取得ヘルパーを追加 |
| `lib/app/firetv_helper.dart` | Fire TV 向け Platform Channel ラッパー（`getCacheAvailableBytes()`・`getAndroidSdkInt()` ほか） |
| `lib/app/mpv_compat.dart` | API 28 以下向け同期 `mpv` 初期化判定 (`shouldUseLegacySyncMpvInit`) および FFI `mpv_wakeup` キック (`kickMpvEventLoop`) |
| `lib/app/providers.dart` | `PlaybackQualityNotifier` 任意設定化（既定 `元画質`）、`DefaultRecordingQualityNotifier`（既定 `DR`）、`DismissedRecNgKeysNotifier`、`NightModeNotifier`、`GroupTitlesNotifier`（既定 ON）、`EpgReservedStyleNotifier`（既定 `fill`）、`SubtitleSettingsNotifier`（`firetv_subtitle_settings`、`!ref.mounted` ガード付き）、`SubtitlesEnabledNotifier`（`firetv_subtitles_enabled`、既定 OFF）、`VideoHwdecModeNotifier`（`firetv_video_hwdec_mode`）、`mpvCacheDirectoryProvider`、`androidSdkIntProvider`、`channelLogoCacheStoreProvider` / `channelLogoCacheProvider`、録画/Live バッファ設定、`autoReconnect` 有効化 |
| `lib/app/state.dart` | `channelLogosProvider` へのディスクキャッシュ併用（`loadCachedOrFetchChannelLogos` / `clearChannelLogoCache`）および `invalidateDeviceData` 連携 |
| `lib/core/parsing/epg.dart` | `crc32Mpeg` 256 テーブル高速化、`_findSections` 1 パス線形走査化、`parseEpgResponsePayload` 追加 |
| `lib/core/services/epg.dart` | 大規模 EPG ペイロード解析・マージの `Isolate.run` バックグラウンドオフロード |
| `lib/core/store/registration_store.dart` | `ChannelLogoCache`（PNG 永続キャッシュ）追加および `EpgGuideCache` 大規模 JSON の `Isolate.run` 化 |
| `lib/ui/channel_badge.dart` | 3 桁チャンネル番号整形・照合 (`formatChannelNumber3Digit`, `resolveLiveChannelNumberLabel`) と `ChannelLogoPlate` / `ChannelNumberBadge` 共通部品 |
| `lib/core/models/live_status.dart` | `RecNgItem` へ `desiredQualityMode` / `ngID` 解析を追加 |
| `lib/core/arib_b24.dart` | ARIB STD-B24 単一セル復号ヘルパー `decodeAribB24OneByteCell` / `decodeAribB24TwoByteCell` を公開 |
| `lib/core/dtcp/arib_ts_caption_tap.dart` | 生 MPEG-TS (188B) / TTS (192B) から PAT/PMT/ARIB PES・CSI 座標 (`SDP`/`SSM`/`SVS`/`ACPS`/`APS`) と `TIME`/`CS` 消去イベント、および本文テキスト・C1/`COL` 話者色・16 種マクロ・字幕管理/文内 1B/2B DRCS ビットマップ (`AribDrcsGlyph`, 最大 512 件 LRU、未定義時 `〓`) を直接デコード抽出 (`AribTsCaptionTap`, 最大 2400 件・重複置換・横話者分離) |
| `lib/core/dtcp/native_aes.dart` | `libtmhb_fcntl.so` の Dart FFI バインディング |
| `lib/core/dtcp/dtcp_crypto.dart` | Android でのネイティブ AES 復号優先パス |
| `lib/core/dtcp/dtcp_proxy.dart` | 4ms ループ譲歩、`resetClient()`、`autoReconnect` 無制限バックオフ復帰（一時エラー時のタイムシーク保持）、AKE 再認証、Live 再オープン `409` 回避・旧ハンドラ解放、`HEAD`/`Range`(`416`+`Accept-Ranges: none`) プローブ分離、世代安全 `_pumpGeneration` ＋ `resetToLiveEdge()`、`bufferOutput = false`、`isLive` 限定 EOF 再接続、Seekable 正常 EOF 打ち切り & `_eofByte` 416、転送カウンタ公開、`_aribCaptionTap` 平文 TS 字幕抽出配線 |
| `lib/core/services/dtcp_playback.dart` | `PlaybackKeySource.forceReauthenticate()`、`DtcpPlaybackEngine(autoReconnect: ...)`、`isLive` 伝播、`_DtcpPlaybackSession` の `StreamTransferMetrics` / `LiveEdgeResettable` / `AribCaptionLayoutSource` 実装 |
| `lib/core/services/interfaces.dart` | 任意実装の転送メトリクス境界 `StreamTransferMetrics`、最新エッジ再接続境界 `LiveEdgeResettable`、および ARIB TS 座標／消去取得境界 `AribCaptionLayoutSource` を追加 |
| `lib/main.dart` | `mpv_cache` 初期化/清掃、`androidSdkInt` 解決、`ja-JP` ロケール固定 + `GoogleSans` ＋ `LINESeedJP` フォールバック標準フォント＆`DefaultTextStyle` 補完、ライト/ナイトモード両テーマ + フォーカス枠 (`ChipThemeData` / `InputDecorationTheme` / `FloatingActionButtonThemeData` 含む)・`SegmentedButton` 個別セグメント反転強調テーマ |
| `lib/ui/app_shell.dart` | Fire TV ナビゲーション/シェル調整、`TailscaleGuard` 統合、`OrderedTraversalPolicy` + `ExcludeFocus` による起動／ホーム初回読み込み時左メニューフォーカス固定、`_rightPaneFocusNode` ＋ `_focusRightPaneFirst()` によるメニュー選択時の右ペイン先頭への自動遷移・上キーの `AppBar` 遷移、戻るキーの左メニュー該当項目復帰・ルート終了確認ダイアログ |
| `lib/ui/dtcp_credential_screen.dart` | 2 カラム入力（`FireTvTextInputField` 化）・上部アクション・アプリ内ファイルピッカー・各ダイアログ `autofocus` 改善 |
| `lib/ui/epg_screen.dart` | 広幅画面 `AppBar` 1 列統合・スクロール後タイル横取り防止付き上部バー/日付チップ/表示内グリッド明示 D-pad 遷移＆左メニュー復帰維持、表示時/復帰時/帯域切替時シームレス自動更新 (`skipLoadingOnReload`)、整数局幅フィット＋右端吸着修正、`EpgEventDetailDialog` 上下スクロール・既定ボタン `autofocus`・終了済み番組「録画中」抑止 (`event.end.isAfter(now)`)・録画中「録画を停止」ボタン、複数台 nasne 予約・録画合算表示 (`findMatchingOwnedSchedule`・途中録画 `eventId==0` 終端一致対応)、試聴戻り時の直前視聴番組タイル自動スクロール＆カーソル復帰 (`findEpgTileTargetForLiveChannel`)、時刻列 `_TimeRuler` 右端赤太ボーダー、現在時刻赤ライン 15 秒リアルタイム更新 (`EpgNowIndicatorLine`) |
| `lib/ui/epg_search_screen.dart` | `FireTvTextInputField` (`autofocus` 有効化・決定キー入力)、複数台 nasne 横断の予約済み赤ドット＆詳細 `'予約を編集'` / `'録画を停止'` 連動 |
| `lib/ui/format.dart` | WebAPI `recNgListGet` 用の録画画質表記 `recNgQualityModeLabel` および録画 OSD 用の放送日時範囲表記 `formatRecordedBroadcastTimeRangeJst` を追加 |
| `lib/ui/home_screen.dart` | タイトルを `torne HB FireTV` に統一、2 台以上登録時の上端 nasne 切替バー、600dp 以上 2 カラム配置、全 6 カード D-pad フォーカス＆`scrollCacheExtent` 最下部スクロール対応、録画失敗カードのアプリ内削除同期 |
| `lib/ui/live_channel_switch_policy.dart` | Live 視聴中の左右 2 段階チャンネル切替モデル・インデックス計算 (`LiveChannelSwitchEntry`, `ChannelSwitchDirection`, `adjacentLiveChannelIndex`) および EPG 基準の現在番組動的解決 (`ResolvedLiveSwitchProgram`, `resolveLiveSwitchEntryProgram`, `sortEpgEventsByStart`, `findActiveEpgEvent`) |
| `lib/ui/live_recording_policy.dart` | チューナー録画競合検知・Live チャンネル照合・画面端録画通知 (`LiveRecordingCornerNotice` / 30 秒)・複数台フェイルオーバー候補保持・即時録画作成・放送中番組一致ガード (`isProgramMatchingActiveRecording`)・停止直後除外/合成ヘルパー (`schedulesWithoutId` / `schedulesExcludingIds` / `ensureSchedulePresent`)・録画実行中判定 |
| `lib/ui/live_screen.dart` | 表示時/復帰時シームレス自動更新、EPG 基準の現在番組解決 (`resolveLiveChannelDisplay`)・放送進捗バー・次番組表示 (`_LiveChannelListTile`)・最短番組境界自動更新 (`computeNextLiveListRefresh` / `_LiveList`) ＆厳格 `● 録画中` 判定、`LiveWatchedChannelTarget` / `LiveChannelDetailPage` 最終視聴チャンネル自動追従＆`openLiveChannelForEpg` 期限切れ自動再取得、複数台 nasne チャンネル統合・空きチューナー自動選択・視聴中自動フェイルオーバー、4 秒予約取得タイムアウト、OSD 即時録画／録画停止配線（期限切れ `liveChannelsProvider` 再取得・地デジ/BS/CS 厳密分岐修正）、Live OSD＆切替カード向け全バンド EPG ＆期限切れチャンネル一覧再取得配線 (`_bandGuideEventsMap`, `_hasStaleLiveBand`, `_resolveChannelFromSwitchContext`)、バンド内チャンネル切替コンテキスト解決＆事前競合チェック付き切替コールバック、OSD 画質切替（競合フォールバック・左右 CH 引き継ぎ付き）、デフォルト画質追従＋都度切替 |
| `lib/ui/multi_nasne_policy.dart` | 複数台 nasne 統合用ポリシー（サービス統合・空きチューナー優先選択・予約統合＆HDD 空き容量優先自動振り分け・`recNgList` 複合キー＆統合フィルタ・複合キー分離） |
| `lib/ui/playback_launcher.dart` | エラー／資格情報案内／未実装ダイアログの初期ボタン `autofocus` 対応 |
| `lib/ui/player_cache_policy.dart` | Android 向けデマクサバッファ削減設定、Live/録画別長時間バッファ・ディスクキャッシュ配分ポリシー (`MpvBufferPlan` / `computeMpvBufferPlan`：空き `1 GiB` 厳格保護＆Live 過去最大 5 分プレイバック用 `demuxerMaxBackBytes` 自動配分)、通常Live向け再バッファ段階回復ポリシー (`LiveRebufferRecoveryPolicy` / `buildLiveRebufferRecoveryLadder`)、DR 基準容量見積もり・おすすめ/容量不足評価 (`estimateBufferDiskBytes` / `evaluateBufferOptions` / `formatStorageBytes`)、`VideoHwdecMode` 定義、可変倍速追いかけ判定 (`liveCatchUpSpeedForLagSeconds`)、Live MPEG-TS 初期プローブ短縮定数 |
| `lib/ui/player_screen.dart` | フルスクリーン D-pad 操作（録画: ±10秒統一 / Live通常: 左右 2 段階「コの字」枠線なし＆ライト白背景＆単色ベクター矢印・EPG 動的解決＋期限切れ裏再取得対応 `LiveChannelSwitchPreviewCard` / Live 一時停止・遅延・プレイバック中: `force-seekable=yes`＋`demuxer-seekable-cache=yes`＋`seek <delta> relative+keyframes`・`clampLivePendingSeekDelta` 即時クランプ・`canSwitchLiveChannelOnDirectionKey` でCH切替抑止＋左右 ±10秒タイムシフトシーク・ARIB字幕オフセット維持・左戻し＋決定で等速 `プレイバック` 再開・現在位置到達でCH切替自動解除）、`pushReplacement` 跨ぎの最終視聴チャンネル通知 (`onLivePlaybackFinished` / `_pushReplacementPlayer`)、番組トータル 1 本統合バー (`LiveProgramProgressBar` / `resolveLiveTimeshiftBarState`：戻れる限界白目盛り＋LIVE赤線＋再生位置丸サム、OSD非表示時シークHUD単体／OSD表示時 `LiveOsdProgramSection` 統合)、OSD（`180ms`/`160ms` フェードアニメーション・非表示時即時操作返却、左上 44dp 純粋 `GoogleSans` `w500` 白字＋独立 3 層広域 `resolveOsdClockTextShadows`・枠なし `PlayerOsdClockOverlay` `HH:mm`、Live 現番組/時間/進行バー/次番組 `LiveOsdProgramSection`、Live 番組詳細オンデマンド取得＆境界跨ぎ自動クローズ `resolveLiveProgramDetail` / `shouldCloseLiveDetailOnBoundary`、録画済み 2 段構成ヘッダー＆`RecordedOsdProgramSection`、Live 一時停止時限定 `一時停止` / `プレイバック` / `追いかけ再生` バッジ・`±10秒`・`現在位置へ`・`等速に戻す`/`倍速追いかけ` 自動追いつき制御・Live/録画両対応 `Icons.video_settings` 中立アイコン付き `画質: 元画質/モバイル` 即時切替・枠線なし暗い半透明黒70%＆3秒間引き更新 `_buildBufferBadge`・`'この番組を録画'`〔確認ダイアログ現在番組名同期＋遅延中注意文 `buildLiveRecordingConfirmContent`〕/`'録画を停止'`〔停止ID即除外 `reconcileLiveRecordingSchedules`〕）、API 28 以下向け `async:false`＋`mpv_wakeup` キック・`VideoHwdecMode` 適用・`hwdec-current`/`video-codec`/`vo-configured` 診断ログ、独自 `PlayerSubtitleOverlay`（既定 `SubtitleView` 無効化・`sid` 直指定＆重複スキップ・`sub-fix-timing=no`・`AribTsCaptionTap`＋`resolveDirectAribTsSubtitleCues`〔DRCS グリフ＆`demuxer-start-time` 毎ティック更新・診断ログ含む〕による Dart 直接デコード最優先描画＋非 ARIB 時 `mpv` 一括取得フォールバック・`canResetAribSubtitleDecoderSafely` による録画/バッファ保護・`SubtitleActiveWindowTracker` 滞留防止＆色昇格・`shouldSuppressClearedSubtitle` 点滅抑止・`subtitlesEnabledProvider` 永続化）、Live 0 秒 `'読み込み中…'` / `>=5秒` `'バッファ蓄積中… X秒 / Y秒'` ＋進捗バー統一、終了確認、事前バッファ、`cache-on-disk`、無制限自動再開 |
| `lib/ui/schedule_form.dart` | `FireTvTextInputField` 化、`FireTvTimePickerDialog`（D-pad 時刻設定）、デフォルト録画画質連動、競合警告キャンセル `autofocus`、2 台以上登録時の「録画する nasne」指定／空き容量＆競合考慮の自動振り分け |
| `lib/ui/schedules_screen.dart` | `新規予約` の `AppBar` 上部移動（FAB 廃止）、詳細 `autofocusEdit`、複数台 nasne 予約時刻順統合一覧＆複合キー管理、「予約一覧 / 録画失敗」管理（詳細・個別削除・すべて削除） |
| `lib/ui/settings_screen.dart` | 手動登録欄 `FireTvTextInputField` 化、登録済み nasne 行タップメニュー（切替/検証/解除）、単一フォーカス＆`おすすめ`/`容量不足` 保護対応 `_BufferOptionTile`、ナイトモード・番組表予約表示設定・デフォルト録画画質・デフォルト再生画質切替・Live/録画バッファ設定（空き容量 1 GiB 保護＆DR 基準ガード付き）・`映像デコード方式` 設定・`字幕表示設定` エントリ・バージョン表記統一 |
| `lib/ui/subtitle_overlay.dart` | ARIB 字幕用独自オーバーレイ `PlayerSubtitleOverlay`（`TextPainter.getLineBoundary`＋`TextScaler`＋`PlaceholderDimensions` 行分割、`AribDrcsGlyphWidget` による放送波 DRCS 外字/絵文字インライン描画〔話者色・多階調・縁取り・影対応〕、`SubtitleUnifiedBackgroundBox` / `buildUnifiedSubtitlePolygonPath` による隙間＆2重塗りなしの単一多角形背景＋`height: 1.20` 密行間、X 座標差による話者ブロック分離・放送枠 `(minX + maxEndX)/2` 中央基準配置・ブロック内左寄せ・上下/X 放送局座標追従、`StrutStyle(forceStrutHeight: true)`、縁取り 2 種＋影 2 種描画） |
| `lib/ui/subtitle_settings_screen.dart` | 16:9 比率（仮想 `960×540` `FittedBox`）上部常時ライブプレビュー＋先頭 `字幕表示（再生時の既定）` スイッチ付き `SubtitleSettingsScreen`（サイズ 3 段階・書体 4 種・縁取り/影 5 種・背景色 3 種・透明度 5 段階・初期設定リセット） |
| `lib/ui/subtitle_style_policy.dart` | 字幕プリセット定義（`0.052`/`0.064`/`0.076`・`LINE Seed JP` 版 `ゴシック体`/`太字`＋既定 `丸ゴシック` 4 種整理＋旧キー移行・`'影（中央）'` 中心 4 層広域シャドウ＋`resolveSubtitleTextShadows`）、`SubtitleSettings` / `SubtitleStyledSpan.drcsGlyph`、`endNormalizedX`、消去再表示判定 `subtitleCaptionSignature`/`shouldSuppressClearedSubtitle`、`normalizeAribSubtitleSymbols`、`parseAssPlayRes` / `parseAribAssSubtitle`、`splitSubtitleCueLines`、`subtitleTextMatchesAss`、`resolveRawSubtitleCues`、`SubtitleActiveWindowTracker`、純ストリーム基準 `resolveDirectAribPtsOffset` / CM 維持付き `resolveDirectAribTsSubtitleCues`、TS 照合・`canResetAribSubtitleDecoderSafely` / 500B 溢れ限定 `shouldResetAribSubtitleDecoder` |
| `lib/ui/tailscale_guard.dart` | LAN 未到達/VPN オフ時の Tailscale 接続補助ガード（複数台時はいずれか到達で待機抑止） |
| `lib/ui/title_list_filter.dart` | 番組タイトル正規化 (`extractSeriesBaseTitle`)・2パス自動まとめ (`groupRecordedTitles` / `TitleGroup`) を追加 |
| `lib/ui/titles_screen.dart` | 1/4 サムネ詳細 UI、デフォルト画質追従＋都度切替、録画 OSD 向けチャンネル名＆放送日時範囲伝播（画質切替時維持）、再生中 OSD 画質切替向け `_buildRecordedPlayerScreen` ＆ `ProviderContainer` レジューム報告、保護行 `_ProtectionRow` の単一フォーカス＆黄枠強調、削除不能ダイアログ `autofocus`、検索欄 `FireTvTextInputField`、`'番組まとめ'` フォルダ化、2 台以上登録時の複数台横断一覧＆nasne フィルタ（ID 重複安全分離） |
| `lib/ui/widgets.dart` | `FireTvTextInputField` (`autofocus` 対応)、`confirmDialog` キャンセル `autofocus`、`asyncSection` `skipLoadingOnReload` 対応、`SectionCard` フォーカス枠・スクロール連動 |
| `test/credential_flow_test.dart` | 資格情報画面の `FireTvTextInputField` ダイアログ入力へ追従 |
| `test/dtcp_streaming_test.dart` | `DtcpProxy` の `servedBytes` / `firstByteServedAt` / `lastByteServedAt` 転送カウンタ検証を追加 |
| `test/epg_search_test.dart` | 番組検索画面の `FireTvTextInputField` ダイアログ入力・デバウンス動作へ追従 |
| `test/epg_test.dart` | `resolveEpgChannelWidth` 導入後の動的列幅境界スナップ検証へ追従 |
| `test/firetv_mod_test.dart` | Fire TV 改修全般（入力UI・ネイティブAES・バッファ設計・設定・ナイトモード・`SegmentedButton`・10秒シーク・EPG全般/赤塗り/時刻バー/検索更新D-pad移動・録画まとめ・戻る導線・録画競合検知＆通知・Home 2カラム＆初期フォーカス固定・全画面フォーカス総点検・自動更新・複数台 nasne 統合・Live停止即時反映/通知修正/左右枠なしコの字CH切替カード動的更新＆単色矢印アイコン/OSD画質切替＆中立アイコン/録画OSD 2段表示＆水色シークバー/追いかけ再生可変倍速追いつき/Live 5分プレイバック・左右シーク・CH切替ロック/Phase 26〜37 字幕カスタマイズ・Dart 直接 ARIB デコード＆`libaribb24` 隔離＆CM 無字幕維持・1B/2B DRCS 外字/絵文字ビットマップインライン描画＆安全リセット保護・色昇格＆話者分離・放送枠中央配置＆隙間なし単一多角形背景・点滅抑止・`影（中央）`＆時計影/細字化・OSDフェード＆枠なしバッファ3秒更新・`Google Sans` + `LINE Seed JP` UI書体・16:9 プレビュー・Live 0秒表示・TV 風 Live OSD・オンデマンド番組詳細＆境界自動クローズ・詳細/一覧/番組表戻り時録画中＆カーソル追従・TV視聴一覧進捗バー/次番組/境界自動更新・左メニュー右ペインフォーカス遷移）のテスト |
| `test/firetv_proxy_reconnect_test.dart` | 純 Dart 環境（実ループバック HTTP）での `DtcpProxy` 無制限自動再接続テスト（録画途中切断・Live 再オープン非 `409`・`HEAD`/`Range` 非切断 & `resetToLiveEdge`・Seekable 短め EOF 打ち切り・非 Seekable 録画 EOF 非再接続） |
| `test/playback_quality_test.dart` | 画質固定解除・初期 `元画質`・詳細都度切替非永続化へのテスト更新 |
| `test/ui_test.dart` | Fire TV UI 構成・ダイアログ入力・画質設定仕様・日本語 Material ローカライズ (`BackButton`) 反映 |
| `test/widget_test.dart` | `torne HB FireTV` タイトル統一への追従 |

---

## 4. アップストリーム作者様向け技術メモ（Fire OS 8 / `AFTKRT` 実機知見）

1. **録画再生時の 30 秒 `reason=6 ANR`（32-bit ARMv7 + Flutter 3.50）**:
   - `AFTKRT` は 64-bit ではなく 32-bit `armeabi-v7a` 環境であり、さらに Flutter 3.50 では Dart UI とプラットフォームスレッドが統合されています。
   - 純 Dart の `pointycastle` で DTCP-IP PCP パケットを連続復号すると UI スレッドの CPU を 99% 占有してしまい、再生開始約 30 秒で OS の ANR 強制終了 (`reason=6`) を踏みます。
   - `tmhb_aes.c` によるネイティブ C 復号（`-O3`）と `DtcpProxy` の定期的なイベントループ譲歩（4ms ごと）を組み合わせることで劇的に解消しました。
2. **Fire OS 8 における漢字の中華フォント（「中華グリフ」）問題**:
   - Fire OS 8 の `/system/etc/fonts.xml` を確認したところ、`NotoSansCJK-Regular.ttc` に対して `<family lang="zh-Hans">`（TTC index 2）が `<family lang="ja">`（TTC index 0）よりも前に定義されています。
   - Dart/Flutter 側で明示的に日本語ロケールを渡さないと、Skia/Impeller が上位の `zh-Hans` グリフを選択し、多くの漢字が中国語字形で描画されます。
   - `MaterialApp` に `locale: const Locale('ja', 'JP')`, `supportedLocales: const [Locale('ja', 'JP')]`, `localizationsDelegates: GlobalMaterialLocalizations.delegates`（および保険として `DefaultTextStyle.merge(style: const TextStyle(locale: Locale('ja', 'JP')))`）を指定することで、確実に `lang="ja"` (index 0) が選択されるようになります。
   - ※副作用として Material の `BackButton` ツールチップが `'Back'` から `'戻る'` へ正しく日本語化されるため、テストで `tester.pageBack()`（英語ツールチップ決め打ち）を使っていた箇所は `find.byType(BackButton)` へ置き換える必要があります。
3. **Fire TV 固有の入力・フォーカス・OS 制約への配慮**:
   - **露出 `TextField` と `FireTVIME` フォーカス閉じ込め**: Fire OS では D-pad でフォーカスが `TextField` に当たっただけで IME キーボードが自動起動し、さらに矢印キーが IME 側に吸われて抜け出せなくなる挙動があります。入力欄を通常時は表示用ボックス (`FireTvTextInputField`) にし、決定キー押下時だけ `AlertDialog` 内の `TextField` を開くことで完全に回避できました。
   - **番組表 (EPG) タイルの選択視認性**: 番組タイルがジャンル別に色分けされているため、`focusColor` による薄い背景オーバーレイでは選択位置が非常に見づらくなります。`focusColor: Colors.transparent`＋前面 `DecoratedBox` の太枠線が有効でした。
   - **ファイル選択**: Fire OS は標準 `DocumentsUI` を持たない機種が多く、通常のファイルピッカー Intent が失敗します。アプリ内候補スキャンが有効でした。なお Fire OS 8 の「すべてのファイル」設定画面 (`ManageAppPermissionsActivity.grantStoragePermissionV2`) は `READ_EXTERNAL_STORAGE` と併せて `WRITE_EXTERNAL_STORAGE` も付与しようとするため、`MANAGE_EXTERNAL_STORAGE` 単独宣言では設定アプリ側が `SecurityException` でクラッシュします（`maxSdkVersion="32"` 付きで両方宣言することで回避）。
   - **サイドロード時のホーム画面バナー＆右上背景画像**: Fire OS 8 標準ランチャー (`com.amazon.tv.launcher`) は Amazon Appstore 経由のアプリについてサーバー側から横長バナーとフォーカス時右上背景画像 (`1920x1080`) を取得するため、サイドロード APK の場合は `android:banner` を `<application>` / `<activity>` 双方に設定しても標準ランチャー上ではグレー枠＋正方形アイコン表示にフォールバックし、右上背景も表示されない（Android TV や Projectivy 等のカスタムランチャーでは `android:banner` がそのまま有効になる）。
   - **中断バナー・エラー画面の `FocusNode` 喪失**: 再生中断バナーやエラー画面が出現した際、明示的に `FocusNode.requestFocus()` を行わないとリモコンで「再開」「戻る」が押せなくなります。
   - **車載・不安定回線とストレージ保護**: `libmpv.so` が `cache-on-disk` / `demuxer-cache-dir` に対応しているため、空き容量の少ない Fire TV Stick でも `StatFs` で `512 MiB` 以上の空きを死守しつつ長時間先読みを確保できます。また不安定回線での途中切断に備え、プロキシ側の自動再接続（AKE 再認証含む）＋ Live 再オープン許容が有効です。

---

## 5. アップストリーム更新時の再適用＆クリーン APK ビルド手順

### 5.1 リベース / 再適用時の注意箇所
アップストリーム更新後に `firetv-mod` をリベース／チェリーピックする際は、主に以下の競合ポイントを確認してください。
- `lib/ui/player_screen.dart` / `lib/ui/player_error_policy.dart`（フルスクリーン OSD / ±10秒シーク / シークバー HUD / 事前バッファ / 自動再開・フォーカス / 録画終了時自動復帰 / 戻るキー二重発火抑止）
- `lib/ui/title_list_filter.dart` / `lib/ui/titles_screen.dart` / `lib/ui/live_screen.dart` / `lib/ui/multi_nasne_policy.dart`（番組自動まとめ・折りたたみフォルダ・保護行単一フォーカス・自動更新・複数台チューナー選択/フェイルオーバー/横断タイトル統合）
- `lib/ui/dtcp_credential_screen.dart` / `lib/ui/settings_screen.dart` / `lib/ui/home_screen.dart` / `lib/ui/epg_screen.dart` / `lib/ui/epg_search_screen.dart` / `lib/ui/schedules_screen.dart` / `lib/ui/schedule_form.dart` / `lib/ui/widgets.dart` / `lib/ui/app_shell.dart`（各入力ダイアログ・D-pad 時刻選択・全画面フォーカス遷移・EPG 上部バー到達/自動更新・複数台予約統合/自動振り分け・Home 切替バー）
- `lib/core/dtcp/dtcp_proxy.dart` / `dtcp_crypto.dart` / `lib/core/services/dtcp_playback.dart`
- `lib/app/providers.dart` / `lib/main.dart` / `android/app/build.gradle.kts` / `AndroidManifest.xml` / `MainActivity.kt`

### 5.2 クリーン APK ビルド＆実機 Download 配置手順（個人情報をビルドに埋め込まない方式）
第11弾以降はビルド時プリセット注入を行わず、秘密情報ゼロのクリーンな APK をビルドします。資格情報は端末の `Download` フォルダへ `.env` ファイルを配置し、アプリ内ピッカー（「Download フォルダの権限を許可」→ 全ファイルアクセス許可後に選択）から取り込みます。

```bash
export PATH="$HOME/development/flutter/bin:$PATH"
export JAVA_HOME="$HOME/development/jdk-21/Contents/Home"
export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_SDK_ROOT="$HOME/Library/Android/sdk"
# リリース署名を使う場合のみ設定（未設定時は debug 鍵で署名）
export TMHB_KEY_PROPERTIES="$HOME/.android/tmhb-firetv-key.properties"

cd <repo-dir>
flutter build apk --release

# 出力 APK を任意の場所へコピーして Fire TV へインストール
cp build/app/outputs/flutter-apk/app-release.apk \
   ../TorneMobileHomeBrew/TorneMobileHomeBrew-1.5.0-firetv.apk
"$ANDROID_HOME/platform-tools/adb" connect <FIRETV_IP>:5555
"$ANDROID_HOME/platform-tools/adb" -s <FIRETV_IP>:5555 install -r \
   ../TorneMobileHomeBrew/TorneMobileHomeBrew-1.5.0-firetv.apk

# 必要に応じて資格情報ファイルを Fire TV の Download フォルダへ転送（取込後は端末から削除推奨）
"$ANDROID_HOME/platform-tools/adb" -s <FIRETV_IP>:5555 push \
   /path/to/credentials.env /sdcard/Download/credentials.env
```
