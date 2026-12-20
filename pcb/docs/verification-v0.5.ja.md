# PCB Studio 0.5.0 手動配線とビア編集の検証

[操作手順](../README.md) ・ [配線中の画面](editor-v0.5.png) ・ [配線用 JSON](../contracts/v1/routing.schema.json)

## 実施結果

| 対象 | 確認した動作 |
| --- | --- |
| Godot 4.8 | パッドからのネット取得、45° の曲げ順、直線、折れ点の取り消し、ビアと層切替、経路単位の Undo / Redo。既存の線幅・始点の編集、ビアのドラッグと表裏の端点追従、外径・穴径の変更、保存、削除、単独のビア追加 |
| セッション | CLI で別の変更が確定したときの下書き破棄、AI Review でのビア追加案の確認と適用。過去の配置履歴を読み込み、配置・配線・ビアを含む操作を保存。コア再起動後の Undo と保存で原本にバイト単位で一致 |
| Go と C++ | Linux と Wine 10 上の Windows x64 で TestBoardWorkflow、TestCheckpoint、TestArrange、TestRouting、TestExistingCopper が成功。異なるネットの同層接触、重複、未知のネット、無効寸法、ロック、版の競合、再送、既存項目の変更・削除を検証 |
| KiCad 9.0.2 | Orbit 原本と KiCad で保存し直したコピーで、配線144本とビア16個を照合。2本とビア1個を追加し、別ファイルとして再読込後に座標、幅、層、外径、穴径を更新、削除、Undo。保存後の形状とネットを pcbnew で確認 |
| 回帰試験 | GUI と CLI の共有、1,000部品の回転、KiCad との配置比較、PowerShell による配置案と配線案の作成に成功。出力をそれぞれ Draft 2020-12 の JSON Schema で検証 |

## 再実行

pcb ディレクトリで `./scripts/build.ps1` と `./scripts/test.ps1` を実行する。KiCad の Python モジュール pcbnew が入った Linux では次の比較試験も別途実行する。

```sh
/usr/bin/python3 tests/kicad_routing.py
/usr/bin/python3 tests/kicad_placement.py
```

検証環境は Debian 13 x86-64、Go 1.24.5、GCC 14、Godot 4.8 stable、PowerShell 7.5。Windows 用には MinGW-w64 と Go クロスビルド、Godot 公式テンプレートを使用。Windows 11 実機、署名、インストーラー、フォークからのエンジン再ビルドは未検証。

## 対応範囲

- KiCad 9 の表裏2層基板で、ゾーン・グループ・円弧配線を含まない場合に編集できる。貫通ビアと直線セグメントが対象。ロックや特殊なビア形状、UUID の欠落・重複で編集できない項目は inspect の editable で識別できる。
- 変更した配線・ビアと異なるネットの銅箔やパッドとの直接接触を簡易検査する。円・長円以外のパッドは矩形で近似する。複雑な形状では見逃しや過剰な判定があり得る。クリアランス、基板端、穴間隔、断線、ネットクラスの適合は判定しない。実プロジェクトのコピーで KiCad の DRC を行う。
- ビア移動で追従するのは、同じネットでビア中心と座標が一致する直線端のみ。途中で交差する線やパッド、部品の移動には追従しない。削除やネット変更で接続が失われる場合がある。押しのけ配線や自動修復は行わない。
