# PCB Studio 0.1.0  ·  Editor Foundation

[動作確認した範囲](docs/verification-v0.1.ja.md) ・ [実行画面](docs/editor-v0.1.png)

Windows 11 x64 向け開発プレビュー。**大切な基板はプロジェクトごと複製し、コピーを使用してください。** 移動しても配線は追従しません。サンプルは接続に未完成箇所のある操作試験用です。製造には使えません。

## 実行

Windows では ZIP を書き込み可能な場所に展開し、同じフォルダーに全ファイルを残して `PCB Studio.exe` を起動します。署名なしの試験ビルドです。Linux では展開先で `./"PCB Studio.x86_64"` を実行します。どちらも同梱の orbit.kicad_pcb が最初に開きます。

- **Ctrl+O** またはファイルのドロップで KiCad 9 基板を開きます。Hierarchy で検索、Layers で表示切替、Nets でハイライト、Project で部品を選択します。
- **Q** でパン、**V** で選択、**W** で移動、**F** で全体表示。中ボタンはパン、ホイールは拡縮、Esc でドラッグ破棄。矢印は軸を限定します。右が +X、下が +Y。原点はファイルの座標系を維持します。
- Inspector の X/Y に mm 単位で入力し Enter で確定します。ドラッグは表示用の精度で処理するため、厳密な座標指定には数値入力か CLI を使ってください。**Ctrl+Z / Ctrl+Y** で共有履歴を操作し、**Ctrl+S** で元ファイルに保存します。保存の前後には KiCad で検査してください。
- タブのドラッグでドックを移動し、右端のメニューから Float current tab で別窓にします。別窓を閉じると戻ります。Default Layout は初期配置を復元します。ツールキーは Preferences から設定できます。
- **AI Review** は CLI で作成したプランを Load plan から読み込みます。差分を確認して Apply を押すまで基板に反映されません。

## CLI とスキル

展開先で PowerShell 7 を使用します。例の移動は提案の作成までです。新規の出力先を使用してください。

```powershell
.\pcb.exe doctor --json
.\pcb.exe schema --json
.\pcb.exe inspect --board .\orbit.kicad_pcb --json
.\pcb.exe query --board .\orbit.kicad_pcb --filter U2 --json
.\skills\pcb-cli\templates\move-one.ps1 -Pcb .\pcb.exe -Board .\orbit.kicad_pcb -Reference U2 -Plan .\review.json
.\pcb.exe history --board .\orbit.kicad_pcb --json
```

スキルは [skills/pcb-cli/SKILL.md](skills/pcb-cli/SKILL.md) です。個人環境への自動登録は行いません。JSON 仕様は contracts/v1 にあります。

## 制限と復旧

- 対象は KiCad 9 の `20241229` 形式です。移動は UUID のある表面の単純な SMD 部品に限定します。ゾーン・グループを含む基板、ロック済み部品、スルーホール、カスタムパッド等の移動は拒否します。表示は直線と矩形の外形、直線配線、ビア、パッド、部品の概略です。曲線やゾーンの全形状、内層、実際の機構形状を表示できません。部品プレビューは模式図です。
- 回転、裏返し、ロックの変更、複数選択、配線編集、3D 基板、組み込み DRC・製造出力は未実装です。制約、衝突や電気的な正しさを保証しません。KiCad は同梱していません。
- 変更は明示的に保存するまで基板ファイルに書き込みません。ユーザーごとのローカルセッションは終了後も保持されます。Windows は `%APPDATA%\pcb-studio\sessions`、Linux は `$XDG_CONFIG_HOME/pcb-studio/sessions`（既定では ~/.config 配下）に原文と編集履歴を含む平文の復旧ファイルを保存します。プライベートなデータとして管理してください。不要な編集は閉じる前に Undo で取り消してください。
- 外部変更で保存を拒否された場合は上書きを試みず、ディスク上の最新版を別名で複製して開き直してください。競合時の自動マージはありません。応答が途切れたら履歴を確認してから操作してください。バックグラウンドのコアは通信が15分途絶えると終了します。
- Go のローカル接続処理がユーザーごとに C++23 コアを自動起動します。Windows は名前付きパイプ、Linux は Unix ドメインソケットです。Godot 4.8 と GDScript から常駐 CLI の標準入出力を介して同じコアに接続し、約450ミリ秒間隔で版の変化を照会します。Godot エディタ専用 API への依存はありません。

## ソースからのビルド

リポジトリの pcb ディレクトリで実行します。Windows は Visual Studio 2022 の C++ x64 開発環境、CMake 3.22 以上、Go 1.24.5 以上、PowerShell 7.3 以上、Godot 4.8 stable と対応するエクスポートテンプレートが必要です。初回ビルド時は Go モジュールと nlohmann/json 3.11.3 の取得にネットワークを使います。ローカルに対応版があれば CMake はそちらを優先します。

```powershell
.\scripts\build.ps1
.\scripts\test.ps1
.\scripts\package.ps1 -Target windows
godot --path desktop
```

Godot 実行ファイルは -Godot で指定できます。CLI とコアだけの場合は build と test に -NativeOnly を付けます。Linux も GCC 14 と同じスクリプトを使えます。パッケージ作成は -Target linux です。バイナリは out に出力されます。配布物のライセンスは licenses を参照してください。エディタアイコンは同じリポジトリの editor/icons からの抜粋です。
