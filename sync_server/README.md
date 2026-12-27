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

## シークレット管理

OAuthシークレット・リフレッシュトークン・通知Webhookは絶対にGitにコミットしない。

```bash
npx wrangler secret put GOOGLE_CLIENT_ID
npx wrangler secret put GOOGLE_CLIENT_SECRET
npx wrangler secret put GOOGLE_REFRESH_TOKEN
npx wrangler secret put ALERT_WEBHOOK_URL
```
