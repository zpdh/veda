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

Env (`.env.example`): `MONUMENTA_API_URL`, `CORS_ORIGINS`, `SNAPSHOT_DIR`,
`SNAPSHOT_REFRESH_SECONDS`, `SNAPSHOT_KEEP`, `LEADERBOARD_CONFIG_PATH`,
`LOG_LEVEL`. No secrets required.

Endpoints (`/api/v1`): `/leaderboards`, `/leaderboards/weight`,
`/leaderboards/{objective}?page=&limit=`, `/players?q=&limit=`,
`/players/{player}`, `/players/{player}/achievements`, `/meta`, `/healthz`.
See `specs/redesign.md` for contracts and error codes.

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

- **Frontend:** Vercel (or the bundled nginx Docker image).
- **Backend:** Docker image from `veda-backend/`, with a cron job running
  `python -m app.jobs.ingest` (or set `SNAPSHOT_REFRESH_SECONDS` for in-process
  refresh). Snapshot volume persists `data/snapshots`.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
