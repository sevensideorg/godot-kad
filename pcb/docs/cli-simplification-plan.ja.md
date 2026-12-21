# CLI簡略化レビューと実装プラン

初回調査対象は `86c8ca9`。CLI、ネイティブcore、全leaf Skillと呼び出し例を確認した。
第1〜2段階は実装済み。関連するleafと共通テンプレートも更新した。
第3段階の検査集約・要約と、第4段階の全テンプレート再整理は今後の対象。
利用方法・出力と失敗時の扱いは [CLI workflows](cli.md) を参照。

## 調査結果

42部品・4層のRepresentativeを、別の状態ディレクトリで読み取った。
`plan`/`diff`はR1のX方向1mm移動を評価しただけで、apply/saveは行っていない。
以下はUTF-8 JSONのバイト数であり、トークン数ではない。

| 現行操作 | 応答サイズ | 問題・判断 |
| --- | ---: | --- |
| inspect | 732,257 B | ゾーン182KB、配線168KB、部品125KB、回路図82KB等を毎回返す |
| query --filter U1 | 16,985 B | パッドを含む部品全体。部分一致検索なので編集対象の確定には追加判定が必要 |
| query --limit 1 | 2,192 B | 小さい部品なら既存queryでも十分。全queryの置換は不要 |
| query --type pads --filter U1 | 18,035 B | 必要なピンだけを直接取得する手段がない |
| schematic | 82,452 B | 全シートのシンボル・定義・原図等がまとまる |
| plan / diff | 各185,086 B | dataは同一。beforeZoneの塗り形状だけで182,223 B |
| schema / doctor | 2,703 / 3,258 B | サイズより反復が問題。doctorは外部ツールの確認も行う |
| erc / verify | 3,412 / 2,128 B | この基板では小さい。検出事項が増えた場合の詳細分離が有効 |
| history | 116 B | この測定セッションでは履歴なし。編集履歴が長い場合は別途測定する |

`move-one.ps1`はversion/schema/doctor/inspect/plan/diff/apply/historyの8呼び出し。
`session.ps1`も編集ごとにinspect/plan/diff/applyを行う。`plan`は既に変更差分を返し、
coreのplan/diffは同じevaluate処理を使う。apply時にも再評価されるため、
直前のplan結果をレビュー済みなら独立したdiff呼び出しを省略できる。

## 設計方針

- 短い別名を大量に増やすより、応答量・往復回数・入力JSONの重複を減らす。
- 現行コマンド、完全なJSON、終了コード、GUI向けプロトコルを維持する。
  要約は明示的な`--brief`か、新しい軽量コマンドから利用する。
- boardId、revision、transaction、警告、検査範囲、未検査・競合の状態を残す。
  `ok:true`はコマンド成功であり、設計の合格とは区別する。
- BOARDの位置引数は共通処理にする。`--board`も残し、両指定は拒否する。
  複数基板からの暗黙選択や、グローバルな「最後に開いた基板」は導入しない。
- 詳細は新規レポートファイルへ保存できるようにし、要約から辿れるようにする。
  部分出力・上書き・失敗時の片付けは共通処理にする。

## 第1段階：軽量な読み取りと共通出力（実装済み）

利用例：

```sh
pcb status board.kicad_pcb
pcb get board.kicad_pcb U1
pcb query --board board.kicad_pcb --type pads --filter U1 --brief --limit 20
```

- `status`：boardId、revision、dirty、件数、レイヤー、refill要否、Undo/Redo対象を返す。
  core側で回路図・全履歴・形状プロファイルの生成を避ける。保存済みファイルだけではなく、
  未保存の適用済み編集を反映する。
- `get`：部品の正確な参照名またはUUIDを解決し、姿勢・ロック・操作capabilitiesを返す。
  U1/U10を区別する。欠落・重複は候補を返して停止する。パッド詳細は明示的に要求する。
- 既存query/schematic/library/symbols/catalog searchに、要約・対象限定・ページ情報を順次追加。
  まず共通出力処理を作り、必要なら単純な列選択を追加する。汎用クエリ言語は作らない。
- `--report FILE`は完全なJSON、`--brief`は必須状態・件数・少数の対象情報を返す。
  省略時は件数、次ページまたはレポートの所在を示す。警告や未検査を空に見せない。

目標：statusは代表基板で2KB以下、get U1はパッド詳細なしで4KB以下。
大規模基板ではcore側の投影も確認し、端末出力だけを削って計算負荷を隠さない。

## 第2段階：planのレビューと適用を短くする（実装済み）

利用例：

```sh
pcb plan board.kicad_pcb --revision 12 --input edits.json --output plan.json --brief
pcb apply --board board.kicad_pcb --input plan.json --brief
```

- 現行のplan結果をレビュー結果として使い、通常のSkillから重複diffを外す。
  diff自体は再確認・既存スクリプト向けに残す。
- 既知のrevisionをフラグから入力できるようにする。JSON内にも版があれば一致を要求する。
  boardId・transaction・追加UUID・ライブラリ原文は既存の正規化処理で確定する。
- 要約には対象ID、before/afterの姿勢、接続影響の件数と完全性、ゾーン塗り直し、警告を残す。
  beforeZoneの塗りキャッシュ等は詳細レポートへ分離する。適用するplan.jsonでは、
  正規化済みoperations・transaction・追加UUID・埋め込み部品原文を完全に保持する。
- applyはレビュー済みの同じplanを使う。保存後に別のライブラリから再生成しない。
  競合時に最新revisionへ自動で差し替えて適用しない。
- applyの短い結果からrevision、transaction、変更IDを再利用する。既知の対象・版がある場合に
  全inspectや全historyを繰り返さない。saveは別操作として維持する。

目標：移動レビューの要約を代表例で4KB以下へ。初回の部品移動をget→plan→applyの3呼び出し、
対象IDと版が既知ならplan→applyの2呼び出しにする。追加のdoctorやdiffは必要な場合だけ実行する。
単純操作の専用move/rotate等は、この削減だけで不足する場合に追加を検討する。

## 第3段階：検査・出力・部品選定の要約

- drc/erc/verify/models/plotsに共通の短い結果を用意する。engine、scope、coverage、stale、
  findings件数、unverified、詳細レポートを残す。verifyの不一致と未検証を区別する。
- 将来の`check BOARD --intent intent.json`は、同じスナップショットに対する意図・ERC・
  内部DRCをまとめる薄い呼び出し元とする。検査ロジック自体は複製しない。
  外部検査は明示的に選択し、未導入時に内部検査へ黙って切り替えない。
- 各検査の結果をpass/fail/incomplete/blocked等で区別する。0件かつ未検査ありを合格にしない。
  実行中の編集、ルール・カタログの変更、zone refill前後を検証する。
- exportは出力先・manifest・形式別件数・検査結果を要約。BOM等の内容はファイルで読む。
  製造出力の保存先・形式・検査指定は明示したままにする。
- catalog search/sourcing suggest/optimizeは候補の要点を返し、showで詳細を取得する。
  価格の通貨・数量条件、在庫不明、期限、権利、pinCompatibility、feasible/optimal/terminationは省略しない。
  part/assetの電気設計と3D形状の区別は維持する。

## 第4段階：Skillとテンプレートの整合

- 起動確認は作業開始時や実行ファイル変更時にまとめる。公開版番号が固定されているため、
  version文字列だけで能力を永続キャッシュしない。外部ツールの導入変更は再確認できるようにする。
- 全体像が必要ならinspect、通常確認はstatus/get、対象が既知なら直前結果を再利用する。
  必要なleafだけを開き、詳細の説明は既存referencesへ寄せる。
- PowerShellの例から共通ロジックをnative Go CLIへ寄せる。既存スクリプトは互換性確認と例として残す。
- 古い説明も修正する。例：verification.mdはゾーン・穴を一律に内部DRC対象外と記載しているが、
  現行coreは対応ゾーンとdrill obstaclesを扱う。実際のcoverageとexcludedの範囲に合わせる。
- 新規ロジックは共通の引数解決、出力、plan正規化へ集約し、コマンドごとの別実装を増やさない。

## 各段階の検証・完了条件

1. 小基板、42部品、5,000部品で応答バイト数・CLI回数・実行時間を記録する。
   トークン数を示す場合は使用したtokenizerも明記する。
2. fullとbriefでrevision・対象・警告・検査状態が一致し、省略箇所を詳細から取得できること。
3. U1/U10、参照名重複、グループ、ロック、未対応形状、競合、再試行、Undo/Redoを検証する。
4. 要約化の前後でplan.json、適用後の基板、保存・再読込、Undo結果が一致すること。
5. CLI/coreのみのCloud構成と、既存CLI契約・GUI連携を回帰検証する。

## 第1〜2段階の測定

Linux x64で別セッションを用い、CLI起動・IPC・JSON受信を含めて測定した。
通常読み取りは同じコマンドを3回実行した中央値。初回のcore起動と基板読込は除く。
15部品のOrbit、42部品のRepresentative、生成した5,000部品基板を使った。
時間は環境負荷に依存し、以下は性能保証ではない。サイズは完全な応答JSONのバイト数。

| 基板 | inspect | status | get（パッドなし） | inspect / status / get の時間 |
| --- | ---: | ---: | ---: | --- |
| Orbit（15部品） | 180,757 B | 498 B | 1,259 B | 46.9 / 46.3 / 12.4 ms |
| Representative（42部品） | 732,257 B | 542 B | 1,300 B | 168.7 / 12.8 / 9.3 ms |
| 5,000部品 | 15,109,316 B | 428 B | 1,243 B | 4,580 / 13.7 / 23.5 ms |

初回statusは各182 / 155 / 701 ms。status/getと部品・パッドのbrief queryは
coreの全project生成を避ける。schematic等は既存の生成経路を維持し、計算量まで
削減したとは扱わない。`--report`併用時は完全な選択結果を生成する。
RepresentativeのR1移動は、従来plan 185,086 Bからbrief 3,480 Bへ縮小した。
同一planの重複diffが不要になり、通常の初回編集はget→plan→applyの3回で行える。
本測定は読み取りと計画だけで、元基板へのapply/saveはしていない。

## 検証結果

- Linux x64のnative coreを再ビルドし、Go vetと全体テストを実行。
  Goの100件が通過（追加8件を含む）、任意の外部依存に関する3件は未実行。
- `PCB_TEST_LARGE=1`・`PCB_TEST_RENDER=1`で5,000部品、CLI/coreのみの設計とPNG/SVG、
  LED作例からの製造出力、GUI共有・Undo・画像UUIDハンドオフ、各Editor機能の回帰が通過。
- 新規ケースは完全一致・重複参照・パッド選択・カスタム形状とグループ・ロック、
  full/briefの一致、ページング、生成UUID・部品原文の固定、CAS競合・再試行、
  Undo/Redo・保存再読込、部品・配線・ビア・ネット・層・ゾーン変更後のstatusを確認。
- レポート先の事前競合では編集しない。適用中に出力先が競合するケースでも、
  既存ファイルを上書きせず、適用済みrevisionと`operationSucceeded:true`を保持する。
- 最終調整後は追加8件とGo vetを再実行。第3段階は検査要約の仕様を固めてから着手する。
