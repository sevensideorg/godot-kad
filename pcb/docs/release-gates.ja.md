# B7 リリース判定

対象は PCB Studio v0.0.1.0 の安定版・実務利用の受け入れ。ユーザー指定の機能検証用 `v0.0.1.0-alpha` は、[alpha配布計画](alpha-plan.ja.md)の限定した条件で別途公開する。alpha公開をこの表の合格とは扱わない。

試験には使い捨ての作業ディレクトリを使い、判定単位をソースのコミットと配布物の SHA-256 で識別する。同じバージョン番号でも成果物が変われば再検証する。

| 工程 | 実装 | 合格条件 |
| --- | --- | --- |
| B7-1 復旧 | 既存のトランザクション保存に直前世代を追加。Projects と CLI で新規ファイルに復旧 | 編集確定後にコアを強制終了しても、版・未保存表示・Undo が復元される。外部変更や最新世代の破損があっても元ファイルを上書きしない |
| B7-2 大規模基板 | 配置重複の候補を絞り、内部照会から不要なデータ生成を除く。分布の異なる基板で試験 | GUI で1,000部品を一括回転。CLI で5,000部品・10,000パッドの読込、編集、再起動、保存、Undo を測定。件数、警告、復元後のバイト一致を確認 |
| B7-3 導入と更新 | 配布時にファイル一覧とハッシュを生成。ユーザー単位に別フォルダーへ導入し、検証後に起動先を切替 | 空の環境から起動でき、同一版の再導入は冪等。破損した更新は拒否し、更新・ロールバックでも設計と履歴が残る |
| B7-4 Windows 実機 | x64 と ARM64 の配布物を生成し、実行形式と内容を確認。各実機で同じ導入試験と操作試験を実行 | Windows 11 の各 CPU で新規導入、GUI 起動、CLI 連携、編集、強制終了からの復旧、更新、ロールバックの記録が揃う |
| B7-5 試作 | 4層の表示灯基板で出力一式の同一性と電気検査を確認。製造先と実測の記録を分ける | 製造先ビューアとの照合、発注承認、受入検査、通電記録が揃う。公開には別途承認が必要 |

## 判定の原則

自動試験と実機試験は別々に記録する。欠落、失敗、別ビルドの記録があれば保留とする。試作発注やリリース公開を自動化しない。

## 再現手順

1. ソースの `pcb` でホスト向けビルド後、KiCad 9、pcbnew、検査用 Python 依存を用意し、`./scripts/test.ps1 -Evidence ./out/evidence` を実行する。全試験終了後に tests.json が PASS に変わる。測定時間は機種依存の参考値。
2. Windows 向けに build と package を x64 と arm64 で実行する。アーカイブの SHA-256 を確認し、各 ZIP を `out/bundles/x64` と `out/bundles/arm64` に展開する。展開先の `./install.ps1 -Action Verify` で PE 形式と全ファイルを再確認する。ハッシュは破損検出用で、配布元の身元は保証しない。
3. Windows 11 の各実機に新しいテスト用ユーザーを用意し、展開先で `./acceptance.ps1 -Work "$HOME/PCB test"` を実行する。作業先は未作成で展開先の外を選ぶ。実行ファイルが同じでマニフェストだけが異なる2世代を用い、更新経路を検査する。生成された acceptance.json を `out/evidence/<CPU>/` へコピーする。
4. 実機で GUI を開き、表示倍率、ショートカット、3D、保存、再起動を確認する。使い捨て基板で未保存の回転を確定し、テストユーザーのコアを強制終了後に再接続する。版と姿勢を確認し、復旧コピー作成と Undo を試す。各 CPU の記録と同じ場所に device.json を置く。
5. `./skills/pcb-cli/templates/led-board.ps1 -Pcb ./out/pcb -Directory ./out -Name Beacon -Layers 4 -Hierarchy -Fabrication` で表示灯基板を作成する。同じ作業環境で同じ版の基板と製造出力を維持する。製造先のプレビューで外形、銅箔順、めっき穴、マスク、シルク、部品方向を確認する。実部品の定格、極性、フットプリント、公差を照合してから別途発注承認を受ける。
6. 試作基板の受入時に外観、寸法、導通と電源短絡の有無を確認する。設計に合った電流制限下で電圧・消費電流・発光を測定し、結果を `out/evidence/prototype.json` に記録する。
7. 次のコマンドで集計する。出力には各 bundle.json と製造用 manifest.json の SHA-256 が含まれる。未充足時は HOLD（終了値1）、全項目が揃うと READY_FOR_REVIEW。記録の真偽や測定値の適否は担当者が原本を確認する。

```powershell
./scripts/release-check.ps1 -Board ./out/Beacon/Beacon.kicad_pcb -Fabrication ./out/Beacon/fabrication -Bundles ./out/bundles -Evidence ./out/evidence
```

### 記録のひな形

各実機の device.json に対応する配布物と試験者を記録する。

```json
{"bundleSha256":"","machine":"","tester":"","checkedAt":"","interactive":false,"crashRecovery":false}
```

prototype.json の製造先確認、承認、受入検査には各記録の参照を記載し、測定値は数値、結果は PASS または FAIL で記録する。識別子や実名を含む証跡は公開リポジトリに置かない。

```json
{"manifestSha256":"","serial":"","tester":"","checkedAt":"","fabricatorReview":"","orderApproval":"","inspection":"","volts":null,"milliamps":null,"result":""}
```
