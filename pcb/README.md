# PCB Studio v0.0.1.0  ·  Development Preview

[動作確認した範囲](docs/verification-preview.ja.md) ・ [基板エディター](docs/pcb-workspace.png) ・ [配線の拡大表示](docs/copper-detail.png) ・ [3D 表示](docs/3d-review.png)

Windows 11 x64・ARM64 向け開発プレビュー。**大切な基板はプロジェクトごと複製し、コピーを使用してください。** 部品を移動・回転・反転しても配線は追従しません。Orbit サンプルは接続に未完成箇所のある操作試験用です。製造には使えません。

## 新規基板とプロジェクト

起動時または **Ctrl+N** で [Projects](docs/projects.png) を開きます。**New project** に名前と保存先の親フォルダーを入力し、プレビューを見ながら幅・高さ・厚さを mm 単位で指定します。初期値は 80 × 50 mm、厚さ 1.6 mm です。

- **Create project** は新しいフォルダーに同名の `.kicad_pro` と `.kicad_pcb` を作成します。既存フォルダーには上書きしません。基板は原点から右下に広がる長方形の基板で、部品・配線・名前付きネットは空です。外部の `.kicad_sch` は出力時に生成します。
- **A** で最初の部品を配置し、**N** でネットを作成してパッドに割り当てます。**O** で外形を編集し、**Ctrl+S** で基板を保存します。製造前に基板の仕様と設計ルールを確認してください。
- **Recent projects** には直近12件を表示します。ダブルクリックで開き、**Show folder** で保存先を表示できます。**Remove from list** は履歴の項目だけを外します。
- 未保存の変更がある状態での切り替えは、**Save and continue** で保存、**Keep in session** でファイルを変更せずセッションに保持、**Cancel** で中止できます。
- **Ctrl+O** またはファイルのドロップで `.kicad_pcb` や `.kicad_pro` を開けます。プロジェクトを選ぶと同じ場所にある同名の基板を開きます。基板名が異なる場合は基板ファイルを直接選択してください。

### [レイヤースタック](docs/stackup.png)

- 新規作成時の **Layers** で 2・4・6・8 層を選びます。既定は2層、各銅箔は 0.035 mm です。
- 既存基板は **Layers → Layer stack…** で層数、板厚、各銅箔と層間の厚さを変更できます。**Balance FR4** で絶縁層に残りの厚さを均等配分できます。銅箔と絶縁層の合計を板厚に合わせ、**Apply stack** で反映します。断面図では銅箔を強調表示します。製造先の積層仕様を確認してください。
- 配線やゾーンなどが残る層は削除できません。先に移動・削除してください。独自材料など未対応の積層は KiCad で編集します。層構成の変更はまとめて Undo できます。変更後はゾーンを再充填し、DRC を実行してください。
- 2D では表層を赤、裏層を青、貫通パッドとビアを金色で表示します。配線中は作業層の配線が最前面になります。拡大するとパッド番号と、幅や長さに余裕のある配線・パッドのネット名が表示されます。**Layers → Net labels** でネット名を非表示にできます。
- **Layers** のチェックで表示、色見本で表示色を設定します。4層以上では **Via to** で配線の移動先を選びます。貫通ビアはすべての銅箔層を通ります。ブラインドビア・埋め込みビアは未対応です。
- **F6** で3Dに切り替え、**Core** をオフにすると内層を確認できます。外層や部品も必要に応じて非表示にしてください。

CLI では既存の親フォルダーを指定します。新規作成時は `--layers 4` などで層数を指定できます。既存基板の変更には [setStackup](contracts/v1/stackup.schema.json) を使います。

```powershell
.\pcb.exe new --directory . --name "Sensor Hub" --width 80mm --height 50mm --thickness 1.6mm --json
.\pcb.exe inspect --board ".\Sensor Hub\Sensor Hub.kicad_pro" --json
```

## 回路図から基板へ

[回路図とネットクラスの画面](docs/circuit.png) ・ [統合CADの計画と制限](docs/integrated-cad.ja.md)

1. **F5** で Schematic に切り替えます。**Symbol** でシンボルを選び、**Choose footprint…** でパッド番号が一致する部品を選んで配置します。**A** でフットプリントから始めることもできます。基板にも同じ部品が仮配置されます。シンボルをドラッグしても基板上の部品は動きません。Inspector の **Value** は Enter で確定します。
2. 端子を2つクリックして結線します。両方が未割り当てなら名前欄を使えます。空欄のときは自動命名します。片方が接続済みならそのネットを使います。異なるネットの統合は **N** から明示的に行います。端子をクリックして **Delete** で接続を解除します。
3. **ERC** の指摘を選ぶと該当部品へ移動します。未割り当て、単独端子、出力同士の接続などを調べます。端子種別が不明なときは受動端子として扱うため、電源や信号方向は別途確認してください。
4. **Rules** でクラス名、配線幅、最小間隔、ビア外径・穴径を mm 単位で入力し、所属ネットを選んで **Apply**。幅と径は新規配線の初期値です。配線ガイドと内蔵 DRC は全体設定と双方のクラスで最大の間隔を使います。
5. **F5** で基板に戻り、部品位置を調整して配線します。**F7** で基板を検査し、**Ctrl+S** で保存、**F8** で出力します。シート座標とクラスは基板の `PCBStudio.Design.v1` に保存します。KiCad のプロジェクトルールは更新しません。

### [シンボルライブラリ](docs/symbol-library.png)

- 抵抗・コンデンサ・ダイオード・LED・2極と4極のコネクタ・スイッチを同梱しています。**Assign to selection** で既存部品のシンボルだけを変更できます。パッド番号とピン番号の集合が一致する必要があります。
- **Open .kicad_sym…** で図形・ピン位置・電気的種別・複数ユニットを取り込みます。ユニットごとに配置でき、基板部品とBOMは共有します。未解決の継承・代替ボディは対象外です。
- **ERC** は出力同士の衝突や、電源入力に電源出力がない場合も指摘します。受動端子のコネクタから給電する場合など、実際の回路に照らして確認してください。

### 部品の作成と修正

**Footprint Library → New / edit part…** で寸法・ピッチ・穴・マスク／ペースト・ピン名と種別を編集します。CLIは `pcb part preview/create/revise/show/install` を使用します。既存の版は上書きせず、3Dアセットは番号付きパッドと型番で照合します。保存済みの版からシンボルとフットプリントをまとめて配置・Undoできます。[契約・作例・制限](docs/part-authoring.md)を参照してください。

### [階層シート](docs/sheets.png)

**+ Child** で子シートを作り、上部のパスで切り替えます。**Move selection to…** で選択した部品を別のシートに移動します。基板位置・ネットは維持します。**Edit sheet** から改名と空シートの削除ができます。生成回路ではネット名を共有します。取り込んだ回路図ではローカル／グローバル／階層ポートを区別し、元の階層はソース編集後に **Sync** で反映します。シートをまたぐ配線は **N** で同じネットを割り当てます。左の部品一覧または ERC から所属シートへ移動できます。

**Sync** で KiCad 9 のルート回路図を選び、[AI Review の差分](docs/sync.png)を確認します。青枠は追加する部品の仮配置、赤枠は削除候補です。**Discard** で破棄、**Apply** で部品・ネット・パッド割り当てをまとめて反映し、**Ctrl+Z** で一括して戻せます。

- 初回は部品番号とピン番号で照合し、原文を保持した回路図では以降の改番・値変更をUUIDで追跡します。基板位置と配線は維持します。回路図にない部品を残すには **Keep board parts missing from the schematic** を選びます。`board_only` は常に残します。
- パッケージ・端子構成の不一致やロック部品の削除は競合として止めます。追加部品はライブラリから仮配置します。適用後は配置・配線を確認し、**F7** で検査してください。
- KiCad回路図の図形・配線・ラベル・階層・シンボル配置を保持します。出力はKiCadで読み戻して接続を照合し、不一致なら公開前に止めます。取り込んだグラフの接続・階層変更はソース編集→Syncで行います。詳細は[回路図の契約と制限](docs/schematic.md)。

5 V 表示灯の例を作るには次を実行します。KiCad 9 がない環境では `-Fabrication` を外してください。実機での動作は未確認です。

```powershell
.\skills\pcb-cli\templates\led-board.ps1 -Pcb .\pcb.exe -Directory . -Fabrication -Hierarchy
```

## 部品の追加・複製・削除

**A** または **Add** で [Footprint Library](docs/library.png) を開きます。ライブラリ名と部品名を空白区切りで絞り込めます。例として `Starter R_0603` を検索し、パッド番号と寸法を確認してから **Reference** と **Value** を指定します。

| 操作 | 動作 |
| --- | --- |
| Place footprint | 表面に仮配置します。基板上でクリックして確定、右クリックか Esc で取り消します。 |
| Change footprint… | Inspector から差し替えをプレビューします。番号が一意で実装方式が一致するパッドの UUID とネットを保持します。ロック済み、外部回路図にリンクされた部品や独自フィールド付きの部品は対象外です。 |
| Ctrl+D | 選択した部品の相対位置・角度・面を保ち、別の参照番号で複製します。配置ロックは解除されます。 |
| Delete | 確認後に選択した部品を削除します。配線とビアは残ります。ロック部品や未対応部品が含まれると全件中止します。 |

**追加・複製した部品のパッドにネットは割り当てられません。** 回路図にも未接続のシンボルとして表示します。**N** でネットを割り当ててから配線してください。複数部品の操作は **Ctrl+Z** でまとめて元に戻せます。**Ctrl+S** で保存します。

同梱の Starter は試作用の抵抗・コンデンサ・LED・ピンヘッダー計7種類です。KiCad 9 の標準ライブラリ、`PCB_FOOTPRINT_DIR`、`KICAD9_FOOTPRINT_DIR` も検索します。**Open folder…** で `.pretty` またはその親を指定すると、そのフォルダーと Starter が対象になります。**Default libraries** で戻せます。対応形式は KiCad 9 の表面用 `.kicad_mod`（20241229、2 MiB まで）です。カスタムパッド、基板切り抜きなどを含む形状は配置できません。[CLI の部品操作仕様](contracts/v1/parts.schema.json)

## ネットとパッドの編集

**N** またはツールバーの **Nets** で [Net Editor](docs/nets.png) を開きます。部品を選択しておくと対象のパッドに絞り込めます。Inspector の **Electrical → Assign pad nets…** からも開けます。

1. 左の一覧からネットを選びます。下の名前欄に入力し、**Create** で新規作成、**Rename** で選択中のネットを改名します。改名してもネット番号と接続は維持されます。
2. 右で部品名や `U1.1` などを検索します。**All pads** は全パッド、**Unassigned** は未割り当て、**On target net** は選択ネットのパッドを表示します。
3. パッドを選択して **Assign to …** で割り当て、**Unassign** で解除します。Ctrl または Shift で複数選択できます。対象は固有の UUID と番号がある銅箔パッドです。
4. 不要なネットは **Delete** で削除できます。パッド、配線、ビア、ゾーンなどで使用中のネットは保護されます。最後のパッドを解除して、同じ操作で削除することもできます。
5. **Current net** と **Proposed net** を確認し、**Apply changes** でまとめて反映します。**Esc** で破棄、反映後は **Ctrl+Z** で一括取り消し、**Ctrl+S** で保存できます。

パッドの割り当てを変更しても既存配線やビアのネットは変わりません。必要な配線を修正し、ゾーンの再充填後に **F7** で DRC を実行してください。内蔵の回路図には即時反映されます。外部ファイルへの自動書き込みは行いません。グループや未対応のゾーンを含む基板では編集できません。[CLI 入力仕様](contracts/v1/nets.schema.json)

## 寸法線、注記、シルク印刷

**S** で [Draw ツール](docs/silk.png) を開きます。表面は **F.SilkS**、裏面は **B.SilkS** です。裏面文字は表から見ると鏡文字になります。**F6** の [3D Preview](docs/silk-3d.png) で **View → Bottom** を選ぶと裏から読めます。

- **Dim** で2点を選ぶと、**Dwgs.User** に整列寸法を作成します。**Offset** は符号付きの距離です。端点を動かすと長さを再計算します。文字や図形も **Drawing** を選ぶと製造用シルクに出ません。
- **Text** は配置位置をクリックして、文字、文字高、角度、線幅を指定します。寸法は mm 単位です。
- **Line** と **Box** は始点と終点、**Circle** は中心と円周上の点をクリックします。極性マークには **Solid fill** を使えます。
- **Polygon** は頂点を順にクリックします。**Backspace** で直前の点を戻せます。最初の点を繰り返さず、3点以上で **Enter** を押して閉じます。
- 既存の文字・図形は基板上か Inspector の一覧で選択します。ドラッグで移動し、ハンドルで変形できます。**Delete** は選択したシルクを削除します。
- 部品番号は独立して移動できます。部品を回転・反転しても移動先に追従します。部品番号の削除、ロック中の部品やグループを含む基板の編集はできません。

**Apply** または **Enter** で反映、**Esc** で下書きを破棄します。**Ctrl+Z** で取り消し、**Ctrl+S** で保存します。文字は標準書体の中央揃え1行に対応します。画像の直接取り込みには未対応です。プレビューの書体と線幅は概略です。製造前に KiCad で DRC と Gerber を確認してください。[CLI 入力仕様](contracts/v1/silk.schema.json)

## 基板外形・取付穴

**O** で [Edge ツール](docs/outline.png) を開きます。寸法は mm 単位です。**Apply** で反映し、**Esc** で下書きを破棄します。**F6** で [3D 表示](docs/outline-3d.png) を確認できます。

| 操作 | 使い方 |
| --- | --- |
| Box | 長方形を作成します。左上の X・Y と幅・高さを指定するか、角をドラッグします。Shift を押しながらドラッグすると頂点を個別に移動できます。 |
| Draw | 外周を順にクリックし、Enter または右クリックで閉じて確定します。Backspace で直前の点を戻します。確定後は辺のダブルクリックで頂点を追加、頂点の右クリックで削除します。 |
| Radius | All corners または個別の頂点を選びます。水平・垂直な辺が交わる直角に円弧を付けます。0 で角に戻ります。 |
| Notch | 幅と深さを入力し、水平・垂直な辺の切り欠き中心をクリックします。 |
| Cutout | 基板内部の長方形の開口を作ります。左上の位置と幅・高さを指定します。 |
| Hole | 非めっき取付穴（NPTH）の中心と直径を指定します。このツールで追加した穴と内部開口は一覧から選んで移動・寸法変更・削除できます。 |

単一外周の直線多角形（3〜256頂点）、対応する角丸と長方形の開口を編集できます。ロックやグループ、未対応の曲線を含む外形は読み取り専用です。既存部品の穴は部品の一部として扱います。外形変更に部品・配線・ゾーンの輪郭は追従しません。再充填後に **Edge → F7** で KiCad DRC を実行し、銅箔との間隔や部品位置を確認してください。保存は **Ctrl+S** です。[CLI の外形操作仕様](contracts/v1/mechanical.schema.json) も参照してください。

## 銅箔ゾーンとGNDベタ

1. **Z** で [Zone ツール](docs/zones.png) を開き、Net を **GND**、Layer で対象の銅箔層を選びます。パッドの接続方式、クリアランス、最小幅、優先度を指定できます。
2. **Board outline → Create** で基板を覆う長方形を作ります。再充填時に KiCad が Edge.Cuts に沿って銅箔を切り取ります。任意の形なら **Draw** で頂点を順にクリックし、Enter または右クリックで確定します。
3. 自動再充填が終わったら、2D と 3D で形状を確認します。**F7** で KiCad DRC を実行し、**Ctrl+S** で保存します。

既存ゾーンを選び、頂点をドラッグ、辺をダブルクリックして頂点を追加、頂点を右クリックして削除します。**Apply** で反映、**Esc** で下書きを破棄、**Delete** でゾーンを削除します。配置・配線・輪郭を変更すると古い充填を解除します。**Refill needed** の間は DRC と製造出力が止まります。

**Auto refill after edits** は既定でオンです。デスクトップでの編集が一段落するとバックグラウンドで全ゾーンを再充填します。自動再充填は直前の編集と一緒に Undo・Redo できます。手動の **Refill all** は独立した履歴になります。CLI から編集した場合は `pcb refill` を明示的に実行します。

再充填には KiCad 9 の `pcbnew` を読み込める Python が必要です。自動検出できない場合は **PCB_KICAD_PYTHON** に Python 実行ファイルの絶対パスを設定して起動します。処理にはプロジェクトの一時コピーを使います。[CLI の操作仕様](contracts/v1/zones.schema.json) も参照してください。

対象は銅箔1層ごとの単一輪郭、3〜1,024頂点の直線多角形です。ロック、禁止領域、複数層のゾーンなどがあると編集が制限されます。ゾーンがある基板では F7 で KiCad DRC を使います。

## 配線中に接続と間隔を確認する

**X → Routing** で手動、**Walk around**（迂回）、**Shove**（押しのけ）を選びます。支援モードは **Finish** で局所的な経路を提案します。**AI Review** で差分を見て **Apply** または **Discard** を選びます。押しのける配線は両端を維持し、ロックや途中の分岐があれば迂回を試みます。経路が見つからなければ折れ点を変更してください。

CLI の `plan` に `"routing":"avoid"` または `"routing":"shove"` と `"clearance":"0.2mm"` を指定できます。閉じた対応外形、充填済みの対応ゾーン、同一ネットの新規配線・ビア合計128件までが対象です。

[GNDベタ上での配線例](docs/zone-guides.png)

- **Ratsnest** は全ネットの未接続箇所を細線で結びます。充填済みの銅箔を経由する接続も反映します。件数の横の **＊** は、未充填のゾーンを除いた暫定値です。
- **Route / Via** では、別ネットとの間隔が **DRC → Internal → Min gap**（既定 0.20 mm）を下回る区間を赤く表示します。ゾーンのクリアランスが大きければそちらを優先します。**J** で警告位置を順に拡大し、非表示の対象も表示します。
- **Nets** でネットを選び、**Show net zones** とスライダーで銅箔の表示と不透明度を調整します。**All nets** では一括変更できます。設定は 2D と 3D に反映され、非表示でも間隔チェックは続きます。
- 警告は現在の充填形状に対する目安です。配線を確定して再充填すると銅箔の形は変わります。確定後に **F7** でプロジェクトのルールを確認してください。

## 基板を立体表示する

展開したフォルダーの **PCB Studio.exe** を起動し、中央の **3D Preview** タブを開きます。通常の配置では **F6** で Scene と切り替えられます。3D 表示に KiCad のインストールは不要です。

| 操作 | 結果 |
| --- | --- |
| 左ドラッグ / 右または中ドラッグ / ホイール | 選択部品を中心に回転 / 平行移動 / カーソル位置を中心に拡大・縮小 |
| 右上のキューブ / **View** | 面をクリックして正対。メニューから **Top**（表）、**Bottom**（裏）、四方向の側面、**Isometric**（等角）を選択 |
| **Ortho / Perspective** | 平行投影と透視投影を切り替え |
| **Mask** | 外層の配線と銅箔ゾーンに緑のレジスト色を重ねて表示。オフでレイヤー色を確認 |
| クリック / Shift または Ctrl ＋ クリック | 部品を選択 / 選択に追加または解除。Scene、Hierarchy、Inspector に連動 |
| **Fit** または **Home** / **Focus** または **F** | 基板全体 / 選択した部品を画面に収める |
| **Parts / Copper / Refs / Core** | 部品、銅箔、シルクと部品番号、基材を個別に表示。Layers と Nets の表示条件も反映 |
| **Lift** | 部品を各面から最大12 mm 浮かせ、下のパッドや配線を確認。実際の配置は変わりません |

下端には基板の幅・高さ・板厚と表示中の版を示します。確定した変更は未保存でも反映されます。編集中の下書きは Scene で確認してください。

**Simplified parts** はパッド配置から推定した簡易部品です。部品一覧と Inspector の画像も同じ形状を使い、個別に割り当てた STEP は反映しません。外形を推定した場合は **Estimated outline**、板厚に既定値の 1.6 mm を使った場合は **Default thickness** と表示します。[精度と制限](docs/verification-v0.8.ja.md)も確認してください。

### [STEP と部品間干渉](docs/step-review.png)

部品を1つ選び **STEP…** でモデルを割り当てます。**Clear STEP** で解除できます。**Check 3D** はローカルの STEP / STP を読み込み、重なった部品を赤で表示します。**Report** に部品番号、交差体積、読み込み失敗を表示します。DNP、簡易形状、基板本体との干渉は検査対象外です。変更後は再検査してください。CLI は `pcb models --board board.kicad_pcb --json` です。

STEP と Gerber の検査は別途 Python 環境を使います。Windows の設定例です。アプリを同じシェルから起動してください。依存パッケージを利用できない場合も通常の編集は可能です。

```powershell
py -3.12 -m venv .review
$env:PCB_REVIEW_PYTHON = (Resolve-Path .review\Scripts\python.exe).Path
& $env:PCB_REVIEW_PYTHON -m pip install -r review-requirements.txt
```

## 製造用データを出力する

1. KiCad 9 をインストールし、`pcb doctor --json` の data.kicadCli.exports で利用できる形式を確認します。Windows では PATH に加えて標準の KiCad 9.0 の bin フォルダーも探します。
2. **Export** または **F8** でパネルを開きます。確定済みの編集は未保存でも反映されます。下書きは先に確定または破棄してください。
3. 形式と出力先を指定して **Generate files** を押します。フォルダーアイコンで既存の親フォルダーを選ぶと、基板名と版から新しいフォルダー名を提案します。既存のファイルやフォルダーは上書きしません。処理中は Cancel で中止できます。
4. **Outputs** で生成物とサイズ、SHA-256 を確認できます。**Open folder** で実際の出力先を開きます。右の入力欄は次回用の新しい名前に切り替わります。
5. **Include KiCad DRC / sheet ERC** を選択すると同じ版の検査結果を添付します。**Review DRC** から該当箇所に移動できます。検査で指摘があってもファイルを生成します。出力中に基板を編集した場合は旧版と表示し、旧版の指摘への移動を止めます。

| 形式 | 内容 |
| --- | --- |
| Gerber X2 | 有効な銅箔、マスク、ペースト、シルク、外形の各層と .gbrjob。パネルに対象と未定義のマスク層を表示します。 |
| Excellon | メートル法、絶対座標。メッキ穴 PTH と非メッキ穴 NPTH を別ファイルに出力します。 |
| STEP | 穴とビア穴を含む基板本体。部品の3Dモデルは含みません。 |
| BOM | 値とフットプリント別の部品番号、数量。DNP と部品表対象外の部品を除外します。 |
| Pick and place | 両面の実装位置、角度、実装面を KiCad の mm 単位の CSV で出力します。DNP は除外します。 |
| KiCad schematic | ルートと子シート、専用プロジェクトとシンボルライブラリ。取り込んだ原文を保持し、複数ユニット・階層・接続をKiCadで読み戻して照合します。DRC 添付時は ERC も同梱します。 |

**Outputs → [Gerbers](docs/gerber-review.png)** で各層とめっき穴・非めっき穴を重ねます。ホイールで拡大、ドラッグで移動、**Folder…** で別のフォルダーを開きます。CLI は `pcb plots --board board.kicad_pcb --directory fabrication --json` です。検査結果は `data.issues` で確認します。

出力のマニフェストを使い、基板・版・ルール、各ファイルの SHA-256、層順、DRC の有無と指摘を確認します。別フォルダーに移すと基板 ID が変わります。製造先のルールとビューアでも照合してください。

CLI では --format を省略すると Gerber・Excellon・STEP の3形式、--drc を追加すると KiCad のレポートも含めます。GUI ではレポートを既定で有効にしています。

```powershell
.\pcb.exe export --board .\orbit.kicad_pcb --output .\orbit-demo --drc --json
.\pcb.exe export --board .\orbit.kicad_pcb --format step --output .\orbit-body --json
.\skills\pcb-cli\templates\export-board.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Format gerber,drill -OutputDirectory .\orbit-plots -IncludeDrc
```

[manifest.json の仕様](contracts/v1/export.schema.json) に従い、対象版、未保存の有無、対象層、KiCad バージョン、設定ファイル、各ファイルのサイズとハッシュ、警告を記録します。出力の成功は製造適合性を示しません。**Orbit は未接続箇所があり、表裏のマスク層が未定義です。発注には使用しないでください。** 実基板ではあらかじめ KiCad でゾーンを再充填し、プロジェクト固有のルール、全層と穴の位置、設計寸法を確認してください。


## クリアランスと接続を検査する

1. **Run DRC** または **F7** で、現在の版をバックグラウンドで検査します。確定済みで未保存の編集を含みます。編集中の下書きは先に確定または破棄してください。実行中は Cancel で中止できます。
2. 画面下の **DRC** タブで検査方式と条件を選びます。既定は **Internal**、Min gap は **0.20 mm** です。Orbit で 0.25 mm に変更して再実行すると Clearance 15件を試せます。
3. **Clearance** は異なるネットの間隔不足、**Unconnected** は同一ネット内の未接続、**Dangling** は開放端・ビアの警告です。KiCad のその他の指摘は **Other** に入ります。部品名、ネット名、UUID などで検索できます。
4. 行をクリックすると基板上の対象位置へズームします。右の **Finding** の **A / B** で各位置に移動し、**Frame finding** で両方を表示します。**Prev / Next** は絞り込み後の一覧を巡回します。移動時は両面・部品・配線・ビアを表示し、ネットの表示制限を解除します。**Clear marker** で印を消し、**Home** で全体表示に戻せます。
5. 基板の版が変わるとマーカーを消し、古い結果からの移動を止めます。同じ基板と設定で再検査すると、新規・継続・解消の件数を表示します。**New** は新規だけに絞り込みます。比較は同じ画面で直前に完了した検査が対象です。外部のルールファイルを変更した場合も再実行してください。

| 方式 | 対象と注意点 |
| --- | --- |
| Internal | 共通銅形状によるカスタムパッド、穴、直線・円弧、貫通ビア、充填済みゾーンの部分検査。近似境界は警告と未検証範囲で示します。マスク・基板端・環状リング・KiCad独自規則は対象外です。 |
| KiCad 9 | 別途インストールした kicad-cli で PCB DRC を実行。プロジェクトの規則を使います。Min gap の設定は適用しません。検出位置は KiCad が返す項目座標です。位置情報のない指摘は詳細のみ表示します。 |

KiCad 9 を使う場合は kicad-cli を PATH に追加してください。Windows では標準の Program Files 配下の KiCad 9.0 も探します。元の基板と同名の .kicad_pro と .kicad_dru があれば検査用コピーに含めます。設定がない場合は KiCad の既定値が使われるため、Finding で対象ファイルを確認してください。プロジェクト固有のライブラリ、参照パス、規則の有効性は実プロジェクトでも確認してください。

```powershell
.\pcb.exe doctor --json
.\pcb.exe drc --board .\orbit.kicad_pcb --clearance 0.25mm --json
.\pcb.exe drc --board .\orbit.kicad_pcb --engine kicad --json
.\skills\pcb-cli\templates\check-drc.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Report .\before.json
# 同じ基板を編集してから実行
.\skills\pcb-cli\templates\check-drc.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Report .\after.json -Baseline .\before.json
```

終了コード 0 はレポート生成成功を表します。違反の有無は data.counts と data.findings、対象の版は revision と data.stale、未検証範囲は data.coverage で確認します。[DRC レスポンス仕様](contracts/v1/drc.schema.json) の座標は nm 単位の文字列です。検査に通っても電気的な正しさや製造適合性は保証できません。


## 手動配線する

| キー | 操作 |
| --- | --- |
| **X** Route | Inspector で面と線幅を選び、パッド・ビア・配線端から開始します。空白から始める場合は Net を指定します。クリックで折れ点を置きます。 |
| **Space** | 45° の斜線を先に置くか後に置くかを切り替えます。自由な角度の直線は Path で Straight を選びます。 |
| **T** Via | 配線中はカーソル位置に貫通ビアを置いて配線層を切り替えます。単独で使う場合はネット・外径・穴径を設定してクリックします。 |
| **Backspace / Esc** | 直前の操作を1つ戻す / 下書きを破棄する。別ツールに切り替えても下書きは消えます。 |
| **Enter / 右クリック** | 最後にクリックした点までを確定します。途中のビアも含めて Ctrl+Z でまとめて戻せます。 |
| **C** Copper | ビアや配線をクリックして選択します。ビアや線の端をドラッグするか、Inspector で座標・寸法・ネット・配線層を編集し、Apply で確定します。Delete は選択した1件だけを削除します。 |

**Move connected ends** は、ビア中心と完全に重なる同一ネットの配線端を一緒に動かします。非表示の面も含みます。ビアだけ移動するときはチェックを外してください。配線中は表示中のパッド中心・配線端・ビアに自動で吸着します。別のクライアントが基板を更新すると古い下書きは破棄されます。

2・4・6・8層で、対応する直線配線と貫通ビアを編集します。既存円弧は読み取り専用の障害物として扱い、一部のグループがあるだけで基板全体を停止しません。未検証の銅箔・ゾーンは検査範囲に表示して操作を制限します。異なるネットへの直接接触などを簡易検査します。配線の確定時には断線・クリアランス・基板外へのはみ出しを検査しません。編集後に Run DRC を実行してください。**Ctrl+S で保存した後は KiCad で DRC を実行してください。**


## 部品の移動と接続

Inspector の **Transform → Routing** で方式を選びます。**Fixed** は既存配線を保持し、開いた端点とネットの島数を差分・Consoleに示します。**Reconnect** は、既存配線・分岐・ロックを動かさず局所再接続線を追加します。移動と追加線はまとめて Undo でき、経路を作れなければ全体を変更しません。ゾーンが変わった場合は再充填後のrevisionでDRCを実行してください。[判定範囲とAPI](docs/geometry.md)

## 部品を揃える

1. Scene で U2、U3、U1 を Shift クリックして選択します。Inspector の **Arrange → Active part** で基準を U1 にします。選び直さずに基準だけ変更できます。
2. **Align Y** の中央を押して各部品の原点を U1 と同じ高さにします。水色の枠と破線が移動案です。この例では U2 の移動先が Y1 と重なるため、枠が赤くなり警告が表示されます。**Cancel / Esc** で破棄します。**Apply** は変更を1件の履歴にまとめます。保存は別操作です。
3. **Distribute → Along X** を押します。Pitch が空欄なら X 座標の両端を固定し、間にある U1 を X = 35.5 mm に移す案になります。任意の正のピッチを mm で入力すると、Active part を固定して全員の原点間隔を揃えます。自動配置は3部品以上、指定ピッチは2部品以上で使えます。

| 操作 | 基準 |
| --- | --- |
| Align X の左・中央・右 | 全パッドを囲む矩形の左端、部品原点の X、矩形の右端 |
| Align Y の左・中央・右 | 全パッドを囲む矩形の上端、部品原点の Y、矩形の下端 |
| Transform → Active position | 基準部品の絶対 X/Y を入力し Enter。選択全体が同じ量だけ移動 |
| Transform → Move by | 選択全体の相対移動量を mm で入力し Enter。確定後は入力値が0に戻る |
| Scene で矢印キー / Shift + 矢印キー | Move または Select でグリッド1目盛 / 0.01 mm ずつ移動。短い連続入力はまとめて Undo |

等間隔配置の順番は指定軸の座標順で、同じ座標では選択順を使います。基準を切り替えた部品は選択順の最後になります。位置・角度・表裏は操作対象だけ変更し、既存配線は固定します。ロックや未対応部品を含む一括編集は中止します。プレビュー中に他のクライアントが版を更新した場合は再計算してください。

**重なり警告は概算です。** 部品と同じ面にある対応部品のパッド寸法から外接矩形を計算します。角丸や楕円のパッドも矩形として扱います。実装外形、部品の高さ、異なる面、銅箔間隔、基板境界は判定しません。前からある重なりも含み、最大100組を表示します。警告があっても確定できます。実基板は KiCad の DRC で確認してください。

## 実行

Windows では ZIP を書き込み可能な場所に展開し、同じフォルダーに全ファイルを残して `PCB Studio.exe` を起動します。署名なしの試験ビルドです。Linux では展開先で `./"PCB Studio.x86_64"` を実行します。サンプルを試すには Projects の **Open sample** で同梱の orbit.kicad_pcb を開きます。

- **Ctrl+O** またはファイルのドロップで KiCad 9 基板を開きます。Hierarchy で検索、Layers で表示切替、Nets でハイライト、Project で部品を選択します。
- **Q** でパン、**V** で選択、**W** で移動。中ボタンでパン、ホイールでカーソル位置を中心に拡縮、Esc でドラッグを破棄します。赤・緑のハンドルは移動方向を軸に限定します。右が +X、下が +Y。原点はファイルの座標系を維持します。
- **F** で選択範囲、**Home** で全体を表示します。選択・移動ツールでは **Ctrl + 右ドラッグ** で指定範囲を拡大できます。部品・パッド・配線・ビアにカーソルを置くと詳細が表示されます。左下の倍率は直近の全体表示を 100% とした値です。
- **Shift または Ctrl を押しながらクリック**すると選択を追加・解除します。空白からドラッグすると範囲内に原点がある部品を選択します。Shift を併用すると追加選択になります。Hierarchy でも複数選択できます。Scene で **Ctrl+A** を押すと、検索に一致する表示中の部品を選択します。
- **W** で選択中の部品をドラッグすると、相対位置を保って一括移動します。**E / Shift+E** で反時計回り / 時計回りに90°回転、**B** で左右に鏡映し、表裏の層を入れ替えます。裏面は [B] と青色の表面実装パッドが目印です。
- ツールバーの **Active pivot** は最後に選択したオレンジ枠の部品を中心に全体を変換します。**Individual** は各部品の原点を固定します。Inspector で選択数・基準部品・ロック数・パッド数を確認できます。
- **L** は選択全体をロックし、全件がロック済みのときは解除します。ロックは [L] と鍵アイコンで表示します。ロック済み部品や編集対象外の部品を含む一括移動・回転・反転は全件を中止します。1回の操作は最大1,000部品、Undo も1回です。
- **M** を押しドラッグすると距離と X/Y 差を計測します。Scene 右上でグリッド表示、グリッド吸着、パッド中心・ビア・配線端点への吸着を個別に切り替えられます。端点吸着は初期状態でオフです。Nets の Only show selected net は選択ネットに関係する部品・直線配線・ビアだけを表示します。
- 単一選択時は Inspector の Rotation に絶対角度を度単位で入力できます。X/Y に mm 単位で入力し Enter で確定します。ドラッグは表示用の精度で処理するため、厳密な座標指定には数値入力か CLI を使ってください。**Ctrl+Z / Ctrl+Y** で共有履歴を操作し、**Ctrl+S** で元ファイルに保存します。保存の前後には KiCad で検査してください。
- 左右・下の境界をドラッグして伸縮し、ダブルクリックでその境界だけ初期位置に戻せます。タブ右端のメニューで **Collapse panel** を選ぶと折りたたみ、矢印で再展開します。サイズと折りたたみ状態は終了時に保存されます。
- タブを別のタブ列にドラッグすると移動、ダブルクリックで最大化・復元します。**Shift+Space** はビューアを最大化・復元します。**Float current tab** で別窓にし、別窓を閉じると元のドックに戻ります。中クリックで閉じたタブは **Window** から開けます。
- 右上の **Layout** で **Default**（初期配置）、**PCB Design**、**Schematic**、**Routing**、**Review**、**3D Review** を切り替えます。**Save Layout As…** で現在のタブ配置、パネル寸法、別窓の位置とサイズを名前付きで保存できます。同名なら上書きします。
- **AI Review** は CLI で作成したプランを Load plan から読み込みます。差分を確認して Apply を押すまで基板に反映されません。

## CLI とスキル

CLI本体はPowerShellを必要としません。以下のスクリプト例にはPowerShell 7を使用します。
通常の編集は `get BOARD REF` → `plan --revision N --brief --output plan.json` → `apply --input plan.json --brief` で行えます。
状態だけなら `status BOARD`、詳細の分離には `--report NEW.json` を使います。[出力とレビューの仕様](docs/cli.md)。
例の移動は提案の作成までです。新規の出力先を使用してください。

```powershell
.\pcb.exe doctor --json
.\pcb.exe schema --json
.\pcb.exe inspect --board .\orbit.kicad_pcb --json
.\pcb.exe query --board .\orbit.kicad_pcb --filter U2 --json
.\skills\pcb-cli\templates\move-one.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Reference U2 -Plan .\review.json
.\pcb.exe history --board .\orbit.kicad_pcb --json
```

複数部品の回転案は次の例で作成できます。最後の U1 が回転中心です。各部品をその場で回す場合は -Individual を追加します。-Operation は rotate、flip、lock、unlock、align、distribute に対応します。出力は AI Review で確認できます。

```powershell
.\skills\pcb-cli\templates\plan-placement.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Reference U2,U3,U1 -Operation rotate -Plan .\rotate.json
.\skills\pcb-cli\templates\plan-placement.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Reference U2,U3,U1 -Operation align -Axis y -Edge origin -Plan .\align.json
.\skills\pcb-cli\templates\plan-placement.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Reference U2,U3,U1 -Operation distribute -Axis x -Pitch 15mm -Plan .\pitch.json
```

配線案の例です。未編集の Orbit のコピー上に、動作確認用の両端が開いた経路を計画します。表側の直線、貫通ビア、裏側の直線が1件のプランになります。AI Review で確認してから適用できます。

```powershell
.\skills\pcb-cli\templates\plan-route.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -NetName '+3V3' -Start 6mm,7mm -Via 12mm,7mm -End 15mm,10mm -Plan .\route.json
.\pcb.exe query --board .\orbit.kicad_pcb --type vias --json
.\pcb.exe query --board .\orbit.kicad_pcb --type segments --json
```

### Claude・Codex から設計を検査する

[9つのスキル](skills/pcb-cli/SKILL.md)を目的別に選べます。個人環境への自動登録は行いません。[LED 作例](skills/pcb-cli/templates/led-board.ps1)の作成後に、同じ版の接続と画像を確認する例です。

```powershell
$board = '.\Beacon\Beacon.kicad_pcb'
$rev = (.\pcb.exe inspect --board $board --json | ConvertFrom-Json).revision
.\pcb.exe verify --board $board --revision $rev --input .\skills\pcb-cli\templates\led.intent.json --json
.\pcb.exe render --board $board --revision $rev --view schematic --output sheet.png --json
.\pcb.exe render --board $board --revision $rev --view pcb --focus D1 --output led.png --json
.\pcb.exe render --board $board --revision $rev --view '3d' --angle iso --output board.png --json
```

`verify` は指定ネットの全端子・部品値・未使用端子と、割り当て済みカタログの定格を照合します（[intent](contracts/v1/intent.schema.json)）。定格の不明・期限切れは `unverified` に残ります。不一致でも検査が完了すると終了コードは 0 です。`data.matches`、`findings`、`ercFindings` を確認してください。配線の検査には `drc` を使います。

`render` は未保存の適用済み変更も含め、既存のファイルを上書きしません。2DのPNG/SVGはGodot・GPUなしで出力できます。3D/部品と`--backend godot`は同梱プレイヤー、またはGodot 4.8と描画環境が必要です。[構成と要件](docs/headless.md)・[出力と制約](docs/ai-design.ja.md)・[JSON 仕様](contracts/v1/)

### 部品を照合・作成する

`pcb resolve` は同じフォルダーの [部品指定ファイル](skills/pcb-part-resolve/references/matching.md) と基板を照合します。部品作成には STEP 検査と同じ Python 環境が必要です。作例の保存先を基板のあるフォルダーにします。

```powershell
.\pcb.exe asset --input .\skills\pcb-part-model\references\keyed.json --directory .\Beacon --json
$asset = '.\Beacon\assets\parts\keyed-2\2\part.json'
.\pcb.exe render --view part --asset $asset --board $board --focus J1 --angle top --output pads.png --json
.\pcb.exe resolve --board $board --json
```

`--asset` は試着用です。作例を表示するには `Beacon.parts.json` に `{"J1":{"asset":"keyed-2/2"}}` を指定し、3D の **Reload parts** で再読込します。STEP の割り当ては `setModel` で別途行います。[形状定義](skills/pcb-part-model/references/geometry.md)で版を変えると旧版を残して再生成できます。写真の寸法指定には既知の長さと画素位置を使います。

### 供給元部品とJLCPCB出力

SQLiteに許諾済みのCSV/JSONを読み込み、仕様・価格・在庫から候補を検索できます。選定はUUIDとrevisionに紐付けた差分で確認・適用します。

    pcb catalog import --db parts.db --input offers.json --json
    pcb catalog search --db parts.db --filter 0805 --json
    pcb sourcing check --board board.kicad_pcb --db parts.db --boards 5 --json
    pcb export --profile jlcpcb --board board.kicad_pcb --revision 12 --db parts.db --boards 5 --output fabrication --json

[入力・選定・CAD取り込みの手順](docs/supplier-workflow.ja.md)を参照してください。公式ライブAPI接続は未実装です。EasyEDA StdとProの対応形状を取り込み、複雑な銅形状は読み取り専用で保持します。BOM全体の選定にはsourcing optimizeを使えます。

## 導入と更新

アーカイブの SHA-256 を確認し、別のフォルダーに展開します。署名は付いていません。PowerShell 7.3 以降で展開先から実行します。

```powershell
./install.ps1 -Action Verify
./install.ps1
& "$env:LOCALAPPDATA/PCB Studio/PCB Studio.ps1"
```

Linux の起動スクリプトは `~/.local/opt/pcb-studio/PCB Studio.ps1` です。導入先を変える場合は `-Root` を指定します。CLI の場所は `./install.ps1 -Action Path` で調べられます。

更新時はアプリと CLI を終了し、新しい展開先から同じ導入先に再度インストールします。旧版に戻すときは起動スクリプトに `-Rollback` を付けます。設計ファイル、セッション、設定には触れません。移行後のデータを旧版で開けるとは限りません。管理対象の versions フォルダーに設計を保存しないでください。

[実機検証と試作の手順](docs/release-gates.ja.md)

## 制限と復旧

**Projects → Recent projects → Recover copy…** で、選んだ基板の最新または直前のチェックポイントを新規ファイルに復旧できます。CLI は `pcb recover --board original.kicad_pcb --output recovered.kicad_pcb` です。直前の世代には `--previous` を指定します。最新版の破損や外部編集との競合時も元ファイルを変更しません。復旧対象は確定済みの基板だけです。モデル本体、ルールファイル、Undo 履歴はコピーされません。

- 対象は KiCad 9 の `20241229` 形式です。カスタムパッドやオフセット穴を共通形状で2D／3D表示し、形状編集と剛体配置を分離しています。`capabilities` の move／rotate／flip と理由を確認してください。既知の部品グループは一括変換できます。レイヤー別パッド形状・面取りなど未対応要素は `geometryIssues` に列挙します。複雑な銅箔の完全DRCは KiCad 9 が必要です。[形状・能力の契約](docs/geometry.md)
- 3D 表示では未対応のゾーンを省略します。内層は **Core** をオフにして確認できます。制約、衝突や電気的な正しさを保証しません。KiCad は同梱していません。
- 過去の開発版からの更新時は旧版を終了してください。旧版のコアに接続中と表示された場合、通信停止から約15分で旧版コアが終了します。v0.1 形式の履歴は読み込み時に変換し、次の変更確定時に新形式で記録します。配線を含む履歴は旧版で開かないでください。
- 変更は明示的に保存するまで基板ファイルに書き込みません。ユーザーごとのローカルセッションは終了後も保持されます。Windows は `%APPDATA%\pcb-studio\sessions`、Linux は `$XDG_CONFIG_HOME/pcb-studio/sessions`（既定では ~/.config 配下）に原文と編集履歴を含む平文の復旧ファイルを保存します。プライベートなデータとして管理してください。不要な編集は閉じる前に Undo で取り消してください。
- 外部変更で保存を拒否された場合は上書きを試みず、ディスク上の最新版を別名で複製して開き直してください。競合時の自動マージはありません。応答が途切れたら履歴を確認してから操作してください。バックグラウンドのコアは通信が15分途絶えると終了します。
- Go のローカル接続処理がユーザーごとに C++23 コアを自動起動します。Windows は名前付きパイプ、Linux は Unix ドメインソケットです。Godot 4.8 と GDScript から常駐 CLI の標準入出力を介して同じコアに接続し、約450ミリ秒間隔で版の変化を照会します。Godot エディタ専用 API への依存はありません。

## ソースからのビルド

リポジトリの pcb ディレクトリで実行します。Windows は Visual Studio 2022 の対象 CPU 用 C++ ビルドツール（x64 または ARM64）、CMake 3.22 以上、Go 1.24.5 以上、PowerShell 7.3 以上、Godot 4.8 stable と対応するエクスポートテンプレートが必要です。初回ビルド時は Go モジュールと nlohmann/json 3.11.3 の取得にネットワークを使います。ローカルに対応版があれば CMake はそちらを優先します。

```powershell
.\scripts\build.ps1
.\scripts\test.ps1
.\scripts\package.ps1 -Target windows
godot --path desktop
```

Windows で別の CPU 向けに作る場合は build と package の両方に `-Architecture arm64` または `-Architecture x64` を指定します。成果物は `out/windows-arm64` と `out/windows-x64` に分けます。テストとエディタにはホスト CPU 用のビルドを使います。Linux からの Windows ビルドには LLVM-MinGW の bin を PATH に追加し、build と package に `-Target windows` を指定します。別 CPU 向けの Linux ビルドでは build に `-ToolchainFile` で CMake ツールチェーンを指定します。

Godot 実行ファイルは -Godot で指定できます。CLI とコアだけの場合は build と test に -NativeOnly を付けます。Linux も GCC 14 と同じスクリプトを使えます。パッケージ作成は -Target linux です。バイナリは out に出力されます。配布物のライセンスは licenses を参照してください。整列・配線・DRC・出力のアイコンは本アプリ用の SVG、他のアイコンは同じリポジトリの editor/icons からの抜粋です。

### 描画の検証

ビルド後、画面を使える環境で実行します。最初のコマンドは Orbit の一時コピーで配線の継ぎ目、ビア、表示切替、移動とキャンセルを画素単位で検査し、ホバー、パン、伸縮中の描画の再利用と部品画像も確認します。次のコマンドには測定したい基板のコピーを指定してください。

```powershell
godot --path desktop --script "$PWD/tests/copper_render.gd" -- "$PWD/out/$(New-Guid)-render-test.kicad_pcb"
godot --path desktop --script "$PWD/tests/view_benchmark.gd" -- "$PWD/out/large.kicad_pcb"
```

同じ基板・描画環境で比較してください。1440×900 の画面で全体表示と10倍拡大を試し、ホバー・パネル伸縮・パンの各操作を4フレーム慣らしてから24フレーム測ります。さらに10倍でサイドパネルの長いドラッグ（expand）、下パネルの伸縮（bottom）、長いパン（sweep）を各96フレーム測ります。パッドが200個以上ある場合は全体表示で100個のパッドをたどり、最初の4回を除く96フレームも測ります。中央値と95パーセンタイルは描画完了通知までのフレーム時間です。描画命令数とプリミティブ数には周辺 UI も含みます。
