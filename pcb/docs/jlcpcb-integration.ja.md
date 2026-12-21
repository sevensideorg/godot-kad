# E1 調査と E2〜E6 実装計画

調査日 2026-12-20 UTC。公開された公式ページをHTTPで取得し本文を確認した。認証済みAPIへの接続、申請、問い合わせ送信は実施していない。本書は調査時の計画。今回の実装範囲と未対応事項は [利用手順](supplier-workflow.ja.md) を参照。

**結論**

公式APIによる検索と、許諾されたCADデータの取り込みを組み合わせる。JLCPCB Components APIはEDA向けの部品情報提供を明示しており、最初の接続候補になる。LCSC APIも公式の検索・詳細・価格・在庫・差分更新を公開している。ただしLCSC在庫だけではJLCPCBの実装可否を確定できない。

3社のデータベースやCADアセットを丸ごと製品へ同梱できる許諾は確認できなかった。E2は利用者が保有するCSV/JSONと模擬応答で着手できる。ライブ接続とアセット同梱は各ソースの契約・ライセンスに合わせる。

**公式資料で確認できた取得経路**

| サービス | 確認できた内容 | 接続条件・限界 | 実装判断 |
|---|---|---|---|
| JLCPCB | [JLCAPI][S1]にComponents APIを掲載。部品仕様、リアルタイム価格・在庫、EDA/ERPへの組み込みを案内 | アカウント登録、API申請、アプリ作成、開発検証。本調査で[Docs][S2]は本文のない表示枠まで取得。認証方式、SKU上限、Basic/Extended、PCBA適合、CAD取得、キャッシュ条件は未確認 | Components APIを第一候補。公開案内だけで不足するフィールドを実装済み扱いにしない |
| LCSC | [API List][S5]で部品検索、カテゴリ一覧、詳細、メーカー一覧、変更通知を公開 | [申請案内][S4]は審査後に資格情報を発行。[詳細仕様ページ][S8]のフィールド本文は取得できず。CADアセット配信は確認できない | 公式APIで部品仕様と調達情報を補完。JLCPCB実装情報は別の出典を持つ |
| EasyEDA Std | [エディタAPI][S10]と公開ファイル形式、[ライブラリのソース/Altium形式への書き出し][S11]、[ソースJSON書き出し][S12]を確認 | API文書は編集中の設計を操作するJavaScript拡張。外部サービス向け部品カタログREST APIの保証は確認できない | 利用者の許諾済み書き出しファイルを最初の入力にする |
| EasyEDA Pro | [拡張APIガイド][S14]を公開 | StdとProの形式・APIは別物。Std変換器をそのまま使えない | Proは独立した読み込みアダプタとして追加 |
| EasyEDA 3D | Stdの[3D書き出し][S13]はOBJを案内。材質を含む独自OBJの分割も説明 | OBJをSTEPの検証済みソリッドに自動昇格させる根拠はない | OBJは表示用。メーカーSTEPまたはD5の寸法定義からソリッドを用意 |

LCSCの公開された読み取りAPIは以下。ベースURLと本番権限は契約時に確認する。

| 操作 | パス |
|---|---|
| Categories | `/rest/api/agent/product/v1/categories` |
| CategoryItemList | `/rest/api/agent/product/v1/categoricalitemlist` |
| SearchKeywords | `/rest/api/agent/product/v1/keywordsearch` |
| ProductDetails | `/rest/api/agent/product/v1/productdetails` |
| Manufacturers | `/rest/api/agent/product/v1/manufacturers` |
| ProductChangeNotifications | `/rest/api/agent/product/v1/productchangenotifications` |

[Basic Rules][S6]ではページサイズは既定100・最大500。CategoryItemListと変更通知の深いページングは応答のnextOffsetを逐次利用し、セッションは5分有効。一般説明のoffsetは1始まりのページ値であり、DBの行オフセットと混同しない。SearchKeywords/ProductDetailsの参考上限は200回/分、10,000回/日。実際の上限はログイン後の表示を優先する。

変更通知は基本情報または価格の変更を対象とし、在庫変動は変更抽出の条件に含まれない[S5]。したがって差分同期だけで在庫を最新にできない。429・430、業務エラー、権限/IPエラーを区別する。認証仕様とsandboxの存在は[S6][S7]で確認した。公開仕様に従って実装し、シークレットをDB・ログ・プロジェクトへ保存しない。

公開サイトの検索内部APIや第三者コンバータの存在を、公式のアクセス契約や元データの再配布許諾の根拠にはしない。無償API申請とデータの自由な再配布も別条件になる。

**商用利用・保存・再配布**

| 対象 | 商用設計・アプリ連携 | ローカル保存 | 製品への同梱・第三者への再配布 |
|---|---|---|---|
| JLCPCBサイト本文・画像・CAD等 | [一般規約 VI][S3]は一般資料の利用を制限。商用データ連携はAPI個別条件の確認が必要 | 例外指定がない文書・動画のdownloadはpersonal / informational / noncommercial目的に限定 | copy / distribute / create derivative works等の制限を明記。一括同梱を許可されたとは判断できない |
| JLCPCB Components API応答 | [公式案内][S1]は企業・EDA/ERP連携を想定 | 保持期間、共有範囲、契約終了後の扱いは未確認 | 再配信やDB配布の許諾は未確認 |
| LCSC API応答 | [公式案内][S4]は企業の業務連携を想定 | 変更通知によるデータ同期は想定されるが、保持期間・用途の詳細許諾は未確認 | [規約のIntellectual Property][S9]は付属ライセンスで明示された範囲を超える権利を付与しない。DB再配布権は確認できない |
| EasyEDAの自作設計 | [Std FAQ][S15]は個人・business・教育での使用を明示 | ローカル保存・ソース書き出しを案内[S12][S15] | 自作物の権利と、含まれる第三者ライブラリの権利を個別に確認 |
| EasyEDAシステム/ユーザーライブラリ、3D | 書き出し手段は確認済み。商用転用できる一律ライセンスは今回未確認 | 書き出しできることから、第三者アプリの恒久キャッシュ許諾まで推定しない | 個別ライセンス・権利者の許諾を記録。変換後のデータも元の条件を引き継ぐ可能性がある |
| OSHWLAB公開プロジェクト | [Pro FAQ][S16]には個人が共有するプロジェクトのcommercialisationを認めない旨の記述がある | 公開ダウンロードと商用許諾を混同しない | 当該FAQは公開プロジェクトについての記述。全ライブラリの包括ライセンスへ拡張解釈しない |
| メーカーの図面・STEP | メーカーが定める利用条件による | 図面・CADの条件による | ダウンロード可能でも再配布が許可されるとは限らない |
| 自前の寸法定義・形状 | 作成者が利用可能な資料と権利に基づいて作る | プロジェクトに保存できる設計にする | 出典、権利、生成物のライセンスを確認して選択的に配布 |

JLCPCB規約VIの主要文言は “personal, informational, and noncommercial purposes only” と “you may not copy, distribute … create derivative works …”。同じ条項に特定文書で別途認める例外がある。一般規約だけでAPIの企業利用を全面否定せず、API個別契約を確認する。

EasyEDAの `/page/legal` は本環境からHTTP 403で本文未確認。CC BY、CC BY-SA、MIT等のライセンスをライブラリ全体に適用できるとは結論しない。一般の商用EDA使用許可と個々のシンボル・フットプリント・3Dのライセンスを別に記録する。これらは公開文書から判断できる範囲の整理であり、個別契約の法的解釈を確定するものではない。

**API申請・問い合わせ時に確定したい事項**

未送信。回答が必要な機能だけをライブ公開の条件にする。ローカル読み込み、DB、検査、出力の開発は進められる。

- デスクトップCAD、利用者自身のAPIキー、Windows ARM64/x64からの接続可否。LCSCのIP許可条件と利用者ごとの契約形態。
- Components APIにJLCPCB実装可否、Basic/Extended/キャンペーン区分、実装在庫、最小数量、価格段階、適用サービス、部品固有回転が含まれるか。
- 応答のローカル保持期間、オフライン利用、バックアップ、社内共有、プロジェクトへの固定保存、契約終了後の削除条件。
- 応答の加工・AIへの入力、第三者モデル提供者への送信、検索結果の画面表示、アプリユーザーへの提供の範囲。
- シンボル・フットプリント・3Dを外部CADで利用、変換、保存、プロジェクト共有、公開リポジトリ/製品に同梱できるか。データ種別ごとのライセンスと帰属表示。
- 正式なレート上限、差分同期、価格通貨、時点、終了/版変更時の扱い。

**共通設計**

Go CLIを入口とし、供給元アダプタは検索、詳細、在庫更新、CAD取得の対応可否を返す。GodotやSkillにHTTP処理を重複させない。D4の照合、D5の生成と既存のplan → diff → apply、revision競合処理、明示saveを再利用する。

既存 `assets/parts/<id>/<version>/` を維持する。先の提案にあった `assets/parts/lcsc/C番号/版` の追加階層は採用せず、例として `lcsc-C12345` をIDにする。供給元ID、製造者、MPN、包装SKUを別々に保持する。同じ製造者型番に複数のC番号がある場合も無条件に統合しない。

データは次の関係で扱う。

| レコード | 主な項目 | 更新方針 |
|---|---|---|
| 部品 | manufacturer、MPN、仕様値・単位、パッケージ、出典、確認状態 | 曖昧な製造者名や単位を自動確定しない |
| 供給元部品 | provider、SKU/C番号、製造者部品との対応 | LCSCとJLCPCBの対応根拠を記録 |
| 提供条件 | provider、service、stock、MOQ、orderMultiple、価格段階、currency、fetchedAt、validUntil | 在庫/価格を形状の版から独立させる |
| 実装情報 | JLCPCB実装可否、区分、取扱サービス、sourcing、確認時点 | unknownを対応済みに置き換えない |
| CAD | symbol、footprint、modelの各版、source URL、license、改変記録、hash、検証状態 | 3種の検証状態を独立管理 |
| プロジェクト選定 | component UUID、SKU、CAD版、取得時点、設計要件、代替候補 | 現行 `.parts.json` と既存履歴に統合 |

権利情報はcommercialUse、cache、projectShare、redistributeをそれぞれallowed / denied / unknownで表す。根拠URLまたは個別契約参照を付ける。未知の許諾が影響する保存・配布だけを制限し、検索結果の出典表示や利用者自身のデータでの設計を不要に停止させない。再配布可能な同梱アセットは別manifestに明記する。

**E2　ローカル部品DBと検索**

1. `catalog` のJSON契約を先に決め、SQLiteに部品・供給元SKU・提供条件・出典を保存する。Windows x64/ARM64を保てるGoドライバーを選び、CGo依存は必要性を評価する。スキーマ版とトランザクション移行を用意する。
2. 利用者が提供するCSV/JSONのimport、MPN/C番号/仕様条件検索、詳細表示、JSON出力を先に作る。単位、数量、通貨、欠損値、同名メーカーを扱う。検索は読み取り専用。
3. JLCPCB、LCSC、fileのアダプタ境界を定義する。承認されたAPIのみ接続し、未取得フィールドはunknownで返す。DB全件取得を初期要件にしない。
4. 供給元ごとのレート制御、タイムアウト、キャンセル、429/430の待機・停止、キャッシュ時刻、契約に基づく削除を実装する。LCSCのnextOffsetと在庫の明示更新を分ける。
5. 予定CLIは `pcb catalog import`、`search`、`show`、`refresh`。`pcb schema` と `doctor` に能力と依存関係を追加する。API資格情報はプロジェクトから分離する。

合格条件は同一MPN/異なる包装SKU、欠損在庫、通貨違い、仕様単位の換算、オフライン、途中同期の復旧を扱えること。1万件の生成データで検索のp50/p95とメモリを記録する。ライブ値の正確性と生成データの試験を混同しない。

**E3　CADデータの取り込み**

1. 取得に必要な出典・許諾・版を指定してから、EasyEDA Stdの許諾済みJSON、KiCadのsymbol/pretty、ローカルSTEP/OBJを読む。HTTP取得は公式経路が確認できたソースに追加する。
2. 解析と正規化を分ける。Std/Proを区別し、未対応の多ユニット、非整数ピン、スロット、銅ポリゴン等を黙って近似しない。寸法、軸、原点、面、回転を正規化する。
3. symbolとfootprintのピン/パッド対応、露出パッド、同一番号の複数パッド、固定脚、極性を照合する。既存の `defineSymbol` とfootprint処理に渡す。
4. 3Dは既存asset処理へ渡す。OBJは材質付き表示メッシュとして保存し、STEPのソリッドとは別の能力を返す。D5へOBJ読み込みを足しても干渉検査の合格根拠にしない。
5. 予定CLIは `pcb part import`。一時領域で検証後に新しい版を確定し、既存アセットや基板を自動置換しない。

合格条件は抵抗、LED、SOT、露出パッドIC、同名別形状のUSB、複数ユニットの作例。ピン対応、単位、裏面、モデル姿勢、ライセンス保持、未対応形式の説明を試験する。実データを試験用fixtureとしてリポジトリへ置く場合も再配布条件を確認する。

**E4　D4・D5統合と不足アセット**

1. カタログ選択から部品UUIDとCAD版を紐付ける。既存 `.parts.json` を拡張し、型番とC番号の変更をdiffで見せる。版の固定を維持する。
2. 不足する形状はメーカーSTEP、図面に基づく形状定義、寸法付き写真の順にD5で作る。標準封止形状はパラメータを共有する。
3. シンボル欠損と3D欠損を別扱いにする。電気的ピン機能の裏付けが不足する場合は回路適合を確定せず、見た目だけの不足はprovisionalモデルで継続できる。
4. CLI、部品一覧、Inspector、3DでC番号、選定理由、出典、検証状態を共用する。アセット更新だけでパッドやネットが変わらないことを守る。

合格条件は未収録コネクタの作成、別基板再利用、過去版へ戻す操作、部品固有データと標準パッケージの共有、配布可能データだけのbundle出力。交換にピン対応差がある場合は通常の設計変更として検査する。

**E5　JLCPCB実装を考慮した選定**

1. 回路の電圧、電流、許容差、温度、ピン機能、封止形状の必須条件で候補を絞る。電気的互換性は `pcb-circuit` の判断で、C番号だけから推定しない。
2. 基板枚数×実装数、発注単位、MOQ、予備数量を指定して必要数を求める。JLCPCBの実装在庫とLCSC購入在庫を別表示する。
3. Basic優先、Extendedの種類数削減、価格、入手性、CAD検証状態を比較する。キャンペーン区分や実装手数料は取得時点と根拠を持ち、固定料金をコードへ埋め込まない。
4. 通貨、数量段階、部品費、実装費、送料/税等を区別して概算する。取得できない費用を0円にしない。提示する代替品は必要な設計変更も説明する。
5. 予定CLIは `pcb sourcing check` と `suggest`。要求・時点・候補の理由をJSONで保存する。出力直前に必要部品を再取得する。

合格条件は在庫変動、BasicからExtendedへの変更、ピン非互換の安価品、複数C番号、手数料不明、供給元不通。実装情報がない場合は「未確認」として候補を示し、JLCPCB対応済みと報告しない。

**E6　JLCPCB用BOM/CPLと注文前確認**

1. 既存 `cli/export.go` の同一revisionのsnapshot、Gerber、drill、BOM、pos、manifestを共用する。JLCPCB出力を既存exportのプロファイルとして追加する。
2. [公式KiCadガイド][S17]のBOM欄はComment、Designator、Footprint、JLCPCB/LCSC Part #。CPL欄はDesignator、Mid X、Mid Y、Rotation、Layer、単位mm。公式ガイドは現在KiCad 10を扱うため、アプリが対象とするKiCad 9のpos出力からの変換を別途試験する。
3. BOMとCPLの部品集合、DNP/基板専用部品、C番号・型番の一貫性、同じ値でも異なる実装品をまとめないことを検査する。裏面鏡映、基板原点と実装原点、角度の符号、部品固有ゼロ方向を検証する。
4. 回転補正は供給元SKUとfootprint版に紐付け、根拠を保存する。メーカー図面・信頼できる供給元データ・JLCPCBの実装プレビューと照合する。すべての裏面部品へ一律補正をかけない。
5. 一式にversion、revision、C番号対応、部品情報取得時刻、未解決事項、DRC/ERC、hashを記録する。契約上保存できない生データをmanifestへ複製しない。

合格条件は表裏LED/IC/コネクタ、非ゼロ原点、回転部品、DNP、欠損C番号、未確定部品での出力試験。JLCPCBへのアップロードと実装プレビューの確認は別の受入試験にし、自動的な注文・支払いを実装範囲に含めない。CLIの成功だけで実装方向の承認や製造承認を宣言しない。

**コードとSkillの配置**

共通のカタログ型・正規化・権利情報を `cli/catalog*.go` に置き、供給元HTTP処理とファイル形式の変換器を分ける。SQLiteファイルやAPI応答は既定でユーザーデータ領域に置き、アセット版と原本参照をプロジェクトに保持する。

追加Skillは `pcb-part-search` と `pcb-part-import` の2つを予定する。前者は条件と選定理由、後者は出典・形式・ピン対応の判断を担当する。既存 `pcb-circuit`、`pcb-part-resolve`、`pcb-part-model`、`pcb-export` を共用し、供給元ごとのSkillは増やさない。CLI契約を原本とし、本文は10〜15行程度、詳細は任意referencesへ置く。

実装順はE2のfile入力とDB → 承認済みライブ接続 → E3のローカル変換 → E4 → E5 → E6。APIの申請待ちでもfile入力を使って後続工程を検証できる。最初の統合作例は5 V LED基板とし、次にMCU・レギュレータ・USB-Cを含む基板で端子対応と回転を検証する。

**出典**

以下は調査日に確認した公開資料。APIログイン後だけの条件や、その後の改定は含まない。

[S1]: https://api.jlcpcb.com/
[S2]: https://api.jlcpcb.com/docs/start
[S3]: https://jlcpcb.com/help/article/Terms-%26-Conditions
[S4]: https://www.lcsc.com/agent
[S5]: https://www.lcsc.com/agent/list?urlKey=list
[S6]: https://www.lcsc.com/agent/basic-rules?urlKey=basic-rules
[S7]: https://www.lcsc.com/agent/authentication?urlKey=authentication
[S8]: https://www.lcsc.com/agent/docs?id=productDetails
[S9]: https://www.lcsc.com/help/terms-and-conditions
[S10]: https://docs.easyeda.com/en/API/1-How-to-Use-API/
[S11]: https://docs.easyeda.com/en/FAQ/Library/
[S12]: https://docs.easyeda.com/en/Export/Export-EasyEDA-Source-File/
[S13]: https://docs.easyeda.com/en/PCB/Export-3D-File/
[S14]: https://prodocs.easyeda.com/en/api/guide/
[S15]: https://docs.easyeda.com/en/FAQ/Editor/
[S16]: https://prodocs.easyeda.com/en/faq/others/
[S17]: https://jlcpcb.com/help/article/How-to-generate-the-BOM-and-Centroid-file-from-KiCAD
