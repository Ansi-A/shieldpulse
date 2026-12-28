---
title: ShieldPulse API
emoji: 🛡️
colorFrom: gray
colorTo: blue
sdk: docker
app_port: 7860
pinned: false
---

# ShieldPulse Core API (Hugging Face Docker Space)

Zero-knowledge FastAPI backend for ShieldPulse.

## Required Space Secrets (Settings → Variables and secrets)

Add these two **Repository Secrets** (never commit them to Git):

1. `DATABASE_URL` — Your PostgreSQL connection string (e.g. free **Neon Postgres**: `postgresql://user:pass@ep-xxxx.neon.tech/neondb?sslmode=require`)
2. `JWT_SECRET_KEY` — A strong random 64-character hex string (generate with `openssl rand -hex 32`)

Optional Variable:
- `APP_ENV` = `production`

## Verify Live Deployment

Once your Space shows **Running**, test:
- `https://<your-username>-<your-space-name>.hf.space/health` → should return `{"status":"ok",...}`

Then paste `https://<your-username>-<your-space-name>.hf.space` into **ShieldPulse → Settings → Advanced & Diagnostics → Server address**.
