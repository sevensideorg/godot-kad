# ライセンス・同梱物の棚卸し（Windows x64 alpha）

対象: ソースと公開済み `v0.0.1.0-alpha` のZIP・NSISペイロード。
元の配布元コミットは `4aef7eab4d4003353c00bac212872e3c0c7f4cc2`。
ZIPは167個のmanifest対象ファイルとbundle.json。実行物はGUI、PCK、CLI、core。
詳細は [同梱物一覧](../licenses/README.md)。

- MITを維持し、独自部分に `PCB Studio contributors` の著作権表示を追加。
  個々の権利の譲渡を示すものではない。Godotの既存表示・MIT本文は維持。
- Godot 4.8配布元のLICENSE/COPYRIGHTと変更前のリポジトリ版は一致。
  COPYRIGHTにはランタイム内ライブラリと既定フォントの通知を含む。
- 公開CLIの `go version -m` にある14依存のうち、go-isattyとgo-strftimeの
  MIT通知が不足。固定版モジュールキャッシュから原文を追加。
- modernc SQLiteのpublic-domain文、libc内netdbのMIT文も追加。
  netdb文は他ターゲット向けにも保持。既存のBSD/Go/mmap通知も維持。
- nlohmann/json 3.11.3、Clipper2、LLVM-MinGW、NSISの既存通知を確認。
  Clipper2のAngus Johnson表示とjsonヘッダの著作権年を一覧に補足。
- アイコン、既定フォント、生成モデル、合成サンプル、文書画像の出典を一覧化。
  KiCadライブラリの設計例外と、keyed-2の既存CC0指定に対応する全文を追加。
- KiCad、Python依存、仕入先DB、メーカーPDF、外部モデル集は同梱されない。
  ユーザーが取り込むデータの権利はアプリのMITとは別に扱う。

`scripts/notices.ps1` をZIPとインストーラーの作成時に実行する。
実バイナリの依存名・版を照合し、未確認版・置換モジュール・不足ファイルでは
作成を停止する。ネイティブ依存やアセット変更時には手動レビューも必要。
全依存の法的適合を自動判定するものではない。

公開済みZIP・EXEはソース修正だけでは更新されない。
`PCB-Studio-0.0.1.0-alpha-notices.zip` を元バイナリ向けの補足通知として作成する。
配布時には補足通知も一緒に渡す。次回パッケージには修正を同梱し、公開済み
ファイルを置換する場合はチェックサムも更新する。
