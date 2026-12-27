# saber-sync-server

セルフホスト Saber フォーク向けの同期サーバー（Cloudflare Workers + D1 + R2 + Durable Objects）。
要件定義は [docs/sync-requirements.md](../docs/sync-requirements.md) を参照。

## セットアップ

```bash
cd sync_server
npm install
# 初回着手時に wrangler / types を最新化する場合:
# npm install -D wrangler@latest @cloudflare/workers-types@latest typescript@latest
npx wrangler dev
```

疎通確認：

```bash
curl http://localhost:8787/health
```

## リソース作成（Phase 1 以降）

```bash
npx wrangler d1 create saber-sync
npx wrangler r2 bucket create saber-sync-temp
```

作成後に `wrangler.toml` の該当コメントを外し、`database_id` を設定する。

## D1 マイグレーションとデバイス登録

```bash
# ローカル / リモートにスキーマ適用
npm run db:migrate:local
npm run db:migrate:remote
```

デバイストークンは平文ではなく SHA-256 ハッシュを `devices.token_hash` に保存する。

```bash
# トークン生成例（平文は端末側のみに保存し、ハッシュだけD1へ登録）
TOKEN=$(openssl rand -hex 32)
HASH=$(printf '%s' "$TOKEN" | shasum -a 256 | awk '{print $1}')
echo "TOKEN=$TOKEN"
echo "HASH=$HASH"
```

```sql
INSERT INTO devices (device_id, name, token_hash, created_at)
VALUES ('ipad-01', 'iPad', '<HASH>', unixepoch() * 1000);
```

失効させる場合：

```sql
UPDATE devices SET revoked_at = unixepoch() * 1000 WHERE device_id = 'ipad-01';
```

## シークレット管理

OAuthシークレット・リフレッシュトークン・通知Webhookは絶対にGitにコミットしない。

```bash
npx wrangler secret put GOOGLE_CLIENT_ID
npx wrangler secret put GOOGLE_CLIENT_SECRET
npx wrangler secret put GOOGLE_REFRESH_TOKEN
npx wrangler secret put GOOGLE_DRIVE_FOLDER_ID
npx wrangler secret put ALERT_WEBHOOK_URL
```

## Google Drive OAuth と復旧メモ（Phase 3）

1. Google Cloud Console で Drive API を有効化する。
2. OAuth 同意画面の公開ステータスを **必ず `In production`（未審査・自分のみ利用）** に変更してからリフレッシュトークンを取得する。
   - `Testing` のままだとリフレッシュトークンが 7 日で失効し、毎晩の Cron が止まる。
3. 取得した `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` / `GOOGLE_REFRESH_TOKEN` を `wrangler secret put` で登録する。
4. `wrangler.toml` の `[triggers]`（Cron）と `[[durable_objects.bindings]]` のコメントを外してデプロイする。
5. 退避先フォルダには `noteId/` サブフォルダ配下に `main`, `p`, `0`, `1`, ... がそのまま保存されるため、万一サーバーが停止しても Drive から手動でファイルを取り出して復元できる。
