# ポート番号の変更方法（Windows）

標準: Flutter Web **8080** / Dart API **8081**。例: **18080** / **18081** に変更する場合。

1. アプリを完全終了し、`main.dart`、`server.dart`、`saison_launcher.ps1`、BATをバックアップ。
2. `saison_launcher.ps1` の `$webPort = 8080` を `18080` に変更。
3. `server.dart` のAPI待受ポート `8081` を `18081` に変更。待受アドレスは **127.0.0.1** のまま。
4. `lib/main.dart` のAPI URL（例 `http://127.0.0.1:8081`）を `http://127.0.0.1:18081` に変更。
5. `server.dart` のCORS/Origin許可元に `http://localhost:18080`（必要なら `http://127.0.0.1:18080`）を設定。旧ポートを不要に許可し続けないこと。
6. 起動BATや他のスクリプトで8080/8081を参照していれば合わせて変更。
7. 再起動し `http://localhost:18080` で表示・CSV更新・保存を確認。

> これは手動変更の手順です。サーバーコードの実際の変数名やOrigin検証方式はバージョンによって異なるため、該当箇所を検索して変更してください。CORS許可だけでは認証になりません。APIを0.0.0.0で公開しないでください。

Windowsで競合確認: `netstat -ano | findstr :8080`、PID確認: `tasklist /FI "PID eq 12345"`。
