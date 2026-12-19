# Veda

**Live site:** [veda-utils.vercel.app](https://veda-utils.vercel.app)

Veda is a leaderboard and player statistics tracker for the Minecraft server
[Monumenta](https://playmonumenta.com/), built on top of the official
[Monumenta API](https://api.playmonumenta.com). It serves a REST API and a web
UI, and adds Veda-specific features: a computed Global weight leaderboard, a
player index across all objectives, and top-10 badges.

## Overview

```
veda/
├── specs/redesign.md       # architecture & contracts (source of truth)
├── docs/features/          # BDD feature contracts
├── veda-backend/           # FastAPI BFF over the Monumenta API (submodule)
├── veda-frontend/          # React + Vite web app (submodule)
├── veda-bot/               # Discord bot (submodule, currently unused)
├── scripts/gh.mjs          # GitHub REST helper for workers
└── docker-compose.yml
```

```mermaid
flowchart LR
    MONU["api.playmonumenta.com"]
    subgraph BACKEND["veda-backend (no database)"]
        API["FastAPI /api/v1"]
        SNAP[("snapshot (gzip JSON)")]
        ING["app.jobs.ingest (cron)"]
    end
    FE["veda-frontend"]
    MONU -->|"live proxy + TTL cache"| API
    MONU --> ING --> SNAP --> API
    FE -->|"REST /api/v1"| API
```

The scraper, PostgreSQL, Redis and snapshot ingestion endpoint are retired.
The backend proxies live leaderboard pages and advancement lookups from the
Monumenta API, while a scheduled ingest job builds an immutable local snapshot
used for the weight leaderboard and player profiles.

## Development

Requirements: Python 3.12+, Node.js 20+.

### Backend

```bash
cd veda-backend
python -m venv .venv && .venv/Scripts/pip install -e ".[dev]"   # Windows
# source .venv/bin/activate && pip install -e ".[dev]"          # Unix
uvicorn app.main:app --reload
python -m app.jobs.ingest      # build/refresh data/snapshots
```

Checks: `ruff check app tests`, `basedpyright app tests`, `pytest -q`.

Env (`.env.example`): `MONUMENTA_API_URL`, `PLAYER_HEAD_BASE_URL`,
`PLAYER_HEAD_CACHE_DIR`, `PLAYER_HEAD_CACHE_MAX_FILES`, `CORS_ORIGINS`,
`SNAPSHOT_DIR`, `SNAPSHOT_REFRESH_SECONDS`, `SNAPSHOT_KEEP`,
`LEADERBOARD_CONFIG_PATH`, `LOG_LEVEL`. No secrets required.

Endpoints (`/api/v1`): `/leaderboards`, `/leaderboards/weight`,
`/leaderboards/{objective}?page=&limit=`, `/players?q=&limit=`,
`/players/{player}`, `/players/{player}/head`, `/players/{player}/achievements`,
`/meta`, `/healthz`. See `specs/redesign.md` for contracts and error codes.

### Frontend

```bash
cd veda-frontend
npm ci
npm run dev            # Vite dev server (proxies /api to localhost:8000)
npm run check:colors   # enforces tokens-only colors
npm run lint && npm run typecheck && npm run test && npm run build
npm run test:e2e       # Playwright smoke tests
```

`VITE_API_URL` selects the backend origin (defaults to same-origin `/api`).

## Deployment

No database, Redis or secrets are required. External dependencies are
`api.playmonumenta.com` (data) and `minotar.net` (player head renders).

- **Frontend:** Vercel static build (`veda-frontend/vercel.json`) or the bundled
  nginx Docker image. Vercel should reach the backend either through
  `VITE_API_URL` (plus `CORS_ORIGINS` on the backend) or an `/api/*` rewrite;
  the nginx image proxies `/api/` to the compose `backend` service.
- **Backend:** Docker image from `veda-backend/`, single instance with a
  persistent volume for `data/` (`veda-backend/render.yaml` wires a Render web
  service with a 1 GB disk and in-process refresh every 6 hours). Alternatively
  run an external cron for `python -m app.jobs.ingest` writing to the same
  snapshot volume.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
