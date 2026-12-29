# セゾン資産ダッシュボード

セゾン投信の投資信託を、手元のWindows PCで記録・可視化する**非公式・個人開発**のFlutter Webアプリです。セゾン投信株式会社の公式製品ではありません。

証券会社のアカウントにログインすることなく、保有する投資信託などの資産推移を確認するためのツールです。

各ファンド（セゾン投信のみ）が公式に公開している基準価額などのデータと、ローカルに保存した自身の保有情報を組み合わせることで、資産評価額の推移を確認できます。

## 🎯 開発の目的

自分の資産がどのように増減しているのかを、証券会社のサービスに依存せず、手軽に把握したいと考えて開発しました。

証券会社のログイン情報や口座連携を必要とせず、公開されているデータを利用して資産の推移を確認できる仕組みを目指しています。

NISAやジュニアNISAなどで長期的に保有している投資信託を確認するためなので、頻繁に売買する場合は不向きです。

## ⚙️ 仕組み

資産評価額の算出には、次の2種類の情報を使用します。

### ① 公開データ

各ファンドが公式に公開している基準価額などの情報を利用します。

### ② ローカルデータ

ユーザー自身が登録した以下の情報をローカルに保存します。

- 保有しているファンド
- 各ファンドの購入数量・保有数量

これらの情報を組み合わせることで、証券会社のアカウントにアクセスすることなく、保有資産の評価額やその推移を確認できます。

```mermaid
flowchart TD
    A["🌐 公式公開データ<br/>ファンドの基準価額・価格推移"]
    B["💻 ローカルデータ<br/>保有ファンド・保有数量"]

    A --> C["⚙️ 資産評価額を計算"]
    B --> C

    C --> D["📈 資産推移を表示"]

    E["🔒 証券会社へのログイン不要"]

    D --- E

    style A fill:#DBEAFE,stroke:#2563EB,color:#1E40AF
    style B fill:#FEF3C7,stroke:#D97706,color:#92400E
    style C fill:#F3F4F6,stroke:#6B7280,color:#111827
    style D fill:#DCFCE7,stroke:#16A34A,color:#166534
    style E fill:#F1F5F9,stroke:#64748B,color:#334155
```

## 🔒 データの管理とプライバシー

本ツールでは、証券会社のログイン情報を使用しません。

| データ | 取り扱い |
|---|---|
| 証券会社のログインID | 使用しない |
| 証券会社のパスワード | 使用しない |
| 証券口座との連携 | 不要 |
| 保有ファンド | ローカルに保存 |
| 購入数量・保有数量 | ローカルに保存 |
| ファンドの基準価額 | 公式公開データを利用 |

個人の認証情報に依存せず、
公開されている情報と自身の保有情報だけで
資産の状況を把握できることを重視しています。

**注意:** 評価額・約定金額は概算であり、税金・手数料・実際の約定結果を保証しません。実際の証券口座への注文は行いません。

## 動作環境
Windows 10/11、Google Chrome、Flutter SDKとDart SDK（Flutter付属）。`flutter doctor`で環境を確認してください。ネット接続は公式CSV取得時に必要です。

## インストール
1. このリポジトリをZIP取得または `git clone https://github.com/Ortias/saison-investment-dashboard.git` で取得。
2. Flutterプロジェクトの**ルート**（`pubspec.yaml` がある場所）で `flutter pub get` を実行。
3. `server.dart`、`lib/main.dart`、`web/`、`pubspec.yaml` が揃っていることを確認。
4. `start.bat` を実行。通常はChromeで `http://localhost:8080` が開きます。
5. 初回はCSV更新（自動）、記録開始日・初期保有口数の設定を行ってください。開始日より前の取引は登録できません。

> `web/` はFlutterプロジェクトのWeb用ディレクトリです。**プロジェクト全体を `web/` にコピーしないでください。** 既存の `web/index.html`、アイコン等をそのまま使い、`lib/`、`server.dart`、`pubspec.yaml` はプロジェクト直下の適切な場所に置きます。

## 起動・終了
`start.bat` は同じ場所の `saison_launcher.ps1` を呼び出します。終了はアプリ内の「アプリを終了」を使用してください。異常終了時は起動したコンソールを閉じ、残存プロセスを確認してください。

## ポート番号
標準は画面 **8080**、ローカルAPI **8081** です。競合した場合は [PORT_CHANGE.md](PORT_CHANGE.md) を参照。ポート変更は画面・API・CORS/Origin設定をセットで行います。

## データとバックアップ
資産情報はPC内の `saison_data.json` に保存されます。`saison_backups/` 等のバックアップも含め、GitHubへアップロードしないでください。バックアップは定期的に別ドライブへコピーし、復元時はアプリ停止後に作業してください。JSONを削除すると初期化されるため、削除前に必ず退避してください。

## スクリーンショット
<p align="center">
  <img src="./screenshots/Dashboard_Screen_Capture01.png" alt="dashboard_sample" width="48%">
  <img src="./screenshots/Holding_Units_Settings_Screenshot.png" alt="holdings_sample" width="48%">
</p>

<p align="center">
  <img src="./screenshots/Transaction_Registration_Screenshot.png" alt="transaction_sample" width="48%">
  <img src="./screenshots/cmd.png" alt="cmd_sample" width="48%">
</p>

## トラブルシューティング
- 起動しない: `flutter doctor`、`flutter pub get`、ポート競合、コンソールのエラーを確認。
- データが表示されない: Dart APIが起動しているか、CSV更新が成功したか確認。
- 422エラー: 記録開始日、約定日（CSVに基準価額がある日）、取引順、保有口数を確認。
- データ異常: 書き換えを続けず、バックアップを退避して原因を調査。

## ライセンスと免責
MITライセンス（[LICENSE](LICENSE)）。投資助言ではありません。利用者の責任で使用してください。公開前に [PUBLISH_CHECKLIST.md](PUBLISH_CHECKLIST.md) を完了してください。
