# 部品カタログからJLCPCB出力まで

バージョンは0.0.1.0。ローカルの許諾済みデータを使うE2〜E6の経路を実装した。JLCPCB/LCSCのライブAPI接続は未実装。EasyEDA Stdのフットプリント形状、Proの単独部品・旧形式・プロジェクトZIP内の選択部品、BOM全体の組合せ最適化に対応した。公式部品データや実発注による検証は行っていない。

| 工程 | 今回利用できる機能 | 残る範囲 |
|---|---|---|
| E2 | SQLite、CSV/JSON import、検索、詳細、更新競合、時刻・権利管理 | 公式API資格情報、応答フィールド、個別契約に基づくライブアダプタ、保持期間に応じた自動削除 |
| E3 | KiCad symbol/footprint、EasyEDA Stdの対応形状、Proスナップショット・旧配列形式・ZIP部品選択、OBJ表示、既存STEP読み込み | 工程全体の回路図・基板変換、元のシンボル図形の完全再現、外部DBからのCAD取得 |
| E4 | UUIDによる選定、差分、競合検出、カタログのD5モデル版との接続、共通描画と部品情報表示 | 選定は専用sidecarに保存。基板のUndo履歴とは独立 |
| E5 | 仕様範囲の照合、Basic優先の候補順位、BOM全体の費用/Extended種類数最適化、在庫/価格期限、MOQ/発注単位、数量別概算 | 回路の電気的互換性判定、ライブ在庫 |
| E6 | 同一版のGerber/drill/BOM/CPL、C番号、明示回転補正、数量検査、manifest | JLCPCB実装プレビューと製造承認、部品固有回転の実データ |

**カタログの用意**

    pcb catalog import --db parts.db --input offers.json --json

CSVは同じ名前の列を使い、配列やオブジェクトはセル内のJSONで表す。[JSON仕様](../contracts/v1/catalog.schema.json)と[入力説明](../skills/pcb-part-search/references/catalog.md)を参照。

取得時刻fetchedAt、有効期限validUntil、source、rightsの根拠は必須。cacheがallowedのデータだけ保存する。日時が古い更新、重複SKU、無効な価格が含まれる入力はトランザクション全体を取り消す。権利条件に従い更新・削除する。SQLiteをアプリへ同梱し、CGoを使わずWindows x64/ARM64に対応する。

catalog searchは検索、catalog showは詳細を返す。catalog refresh --input FILEは利用者が新たに取得したデータの更新取り込み。ネットワークへ接続するコマンドではない。

LCSC在庫からJLCPCB実装対応を推測しない。assemblyを設定できるproviderはjlcpcbのみ。サービス、Basic/Extended等の区分、在庫、価格、取得時刻を同じ部品の別情報として扱う。未取得値はnullまたはunknownで保持する。

**候補比較と選定**

    pcb sourcing suggest --db parts.db --input requirements.json --json

指定した仕様範囲を満たす候補を比較する。仕様値は単位を正規化し、欠損値は適合扱いにしない。候補には未確認項目を付ける。ピン互換性を保証する結果ではない。

実基板のUUIDをquery/inspectで取得し、bindingsを用意する。

    pcb sourcing plan --board board.kicad_pcb --revision 12 --db parts.db --input selection.json --output plan.json --json
    pcb sourcing apply --board board.kicad_pcb --revision 12 --db parts.db --input plan.json --json
    pcb sourcing check --board board.kicad_pcb --db parts.db --boards 5 --spares 2 --json

planのbeforeとbindingsを比較してから適用する。applyは選定表全体の置換。残す部品をbindingsに含める。基板ID、revision、選定表のダイジェストが変わった場合は再計画する。board.sourcing.jsonにUUID、供給元、SKU、メーカー、MPN、モデル版、回転補正を保存する。基板ファイルは保存・変更しない。返されたpreviousは選定表の復元用に保持できる。

メーカー/MPNが基板にある場合は一致を確認する。フットプリント名も照合する。3Dアセットが必要な場合はカタログのassetにD5のid/versionを指定する。既存.parts.jsonと矛盾すると解決を止める。UIでは3DのReload partsで再読込し、部品カードとInspectorの説明にも供給元SKUを表示する。

sourcing checkのreadyは供給元データと配置補正の検査結果。ERC、DRC、回路仕様、実装機の部品方向は別途確認する。sparesはSKUごとの追加個数。金額は通貨ごとの百万分の一単位で返す。送料・税・未取得の実装費は0として合算しない。

**BOM全体の最適化**

    pcb sourcing optimize --db parts.db --input bom.json --timeout 30s --json

同じSKUへの需要を合算し、数量単価、MOQ、発注単位、在庫とSKUごとの段取り費を評価する。objective=extendedはExtended種類数を優先し同数なら費用で比較する。objective=costは費用を優先する。対象は指定された候補と最小必要数量の発注方針に限定する。[入力と結果](../skills/pcb-part-search/references/optimization.md)を参照。

探索完了時だけoptimal=trueとなる。ノード上限や時間切れの場合はoptimal=falseで、その時点の候補があれば返す。解がない途中結果を実装不可能と解釈しない。includeSetupFees=falseでは部品代だけを最適化し、trueでは既知の段取り費も加算する。送料・税は別扱い。結果を確認してから通常のsourcing planへ渡す。

**CAD取り込み**

    pcb part import --input manifest.json --output PROJECT --json

新規のassets/cad/id/version/を作る。[マニフェスト仕様](../skills/pcb-part-import/references/import.md)のsource、rightsとファイルを指定する。フットプリントとシンボルを既存C++パーサーで検査し、原本のライセンス・ハッシュをcad.jsonに残す。

EasyEDA Stdでは多角形・楕円パッド、長穴、矩形、円、円弧、曲線、文字、塗りつぶし領域、基板切り欠き、寸法輪郭、銅箔領域を取り込む。[形状別の対応](../skills/pcb-part-import/references/import.md)を参照。楕円の近似誤差は0.00025 mmと座標丸めの範囲に限定する。複雑な銅形状と切り欠きは保持して初期配置できるが、PCB Studioの対話編集と内部検査では読み取り専用として扱う。実際の銅箔・間隔はKiCadで検査する。

Proは同じコマンドの `format: easyeda-pro` で取り込む。単独ドキュメントはDOCHEAD形式とDOCTYPE付き旧配列形式に対応する。ZIPはfilesの代わりにarchiveとselect.deviceを指定し、UUIDからsymbol/footprintを解決する。曖昧な場合はdata.devices等に候補を返す。UUIDと物理ピン番号を照合し、ZIP原文・選択文書・ハッシュを保存する。基板座標は原点を差し引きYを反転する。シンボルは生成レイアウト、字体はKiCadのものになる。自前データに加え、MITのOpenSTM旧形式プロジェクトから選択した2部品をKiCadのPro読み込み結果と照合した。未対応形状はエラーにし、工程全体の回路図・配線は変換しない。

STEP/寸法定義は既存pcb assetを使用する。OBJはsource.kindをobj、source.fileを相対ファイルに指定する。三角形化済み、mm、Z-upを前提に中立色のメッシュを作る。外部マテリアルは読み込まず、ソリッド検査へ昇格させない。写真からの寸法指定はD5と共通。

**JLCPCB出力**

    pcb export --profile jlcpcb --board board.kicad_pcb --revision 12 --db parts.db --boards 5 --output fabrication --json

Gerber、drill、通常のBOM/pos、jlcpcb-bom.csv、jlcpcb-cpl.csv、DRCとmanifestを新規フォルダーへ出力する。BOMはC番号・値・フットプリント別にまとめる。CPLはKiCad 9のmm位置と面を共用し、選定表のrotationをKiCad角度へ加算する。裏面に一律の符号反転を追加しない。rotationEvidenceがない補正は採用しない。

出力中に基板・選定表・参照する価格在庫が変わると公開を止める。DNPや基板専用部品は除外する。BOMとCPLの部品集合を照合し、時刻、選定、ハッシュをmanifestに残す。通常のexportと同様、DRC違反はレポートと警告を必ず確認する。APIによる購入・注文・支払いは行わない。

**検証**

Go試験は1万件の生成データの検索時間、古い更新、許諾拒否、単位換算、価格段階、在庫不足、競合を検査する。LED基板の裏面・回転を含む選定からBOM/CPLまでを実CLIとKiCad 9で検査し、元ファイルの不変と失敗時に出力が残らないことを確認する。ローカルCAD取り込みと未対応形状の拒否も試験に含む。これらのSKUと提供条件は合成データであり、JLCPCBの実在庫や実装可能性を示すものではない。
