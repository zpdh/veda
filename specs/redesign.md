# Veda Redesign — Architecture & Working Agreements

Status: **proposed** (2026-12-18). Supersedes `api_spec.md`, `backend_spec.md`,
`database_spec.md`, `frontend_spec.md` once implemented.

## 0. Product scope

Source of truth is the official Monumenta API (`https://api.playmonumenta.com`):
`/leaderboards`, `/leaderboards/:objective` (paginated, `limit` 1–100),
`/advancements`, `/advancement/:usernameOrUuid`, `/advleaderboard`, plus catalog
endpoints. CORS is `*`.

**Keep**
- Browsing all ~199 objectives across 12 categories, with pagination.
- Player search + player profile: rank/score on every objective the player appears on.
- Veda weight and the Global (weight) leaderboard — computed by Veda, not in the upstream API.
- Top-10 badges and achievement completion progress.

**Drop**
- `veda-scraper` (removed from supermodule and compose; repo archived separately).
- `veda-bot` changes — the bot is unused for now; leave its submodule untouched
  (its calls will not match v1; accepted until it is revived).
- Snapshot ingestion endpoint, shared-secret auth, PostgreSQL, Redis, Alembic.
- Playtime / estimated playtime UI. (The weight formula still uses estimated time
  internally from static config; nothing playtime-related is exposed in the API/UI
  until Monumenta exposes playtime publicly.)

**Future hooks**
- If Monumenta ships `GET /leaderboards/player/:player` or playtime, swap the
  gateway/store implementation behind the existing Veda endpoint contracts.

## 1. Repository layout (submodules kept)

```
veda/                       # supermodule: specs, docs, compose, Makefile, README
├── specs/                  # design contracts
├── docs/features/*.feature # BDD contracts, one file per workstream
├── veda-backend/           # FastAPI BFF (submodule)
├── veda-frontend/          # React/Vite app (submodule)
├── veda-bot/               # Discord bot (submodule)
└── docker-compose.yml
```

Each workstream owns exactly one submodule so parallel workers never touch the
same files. The supermodule is bumped once at integration time. Commit rules:
small, one-line, logical commits; no pushes without approval.

## 2. Backend — FastAPI BFF over the Monumenta API

### 2.1 Runtime model

Two data paths, no database:

1. **Live proxy (cached):** `/leaderboards/:objective` pages and advancement
   lookups are fetched from the Monumenta API through a pooled `httpx.AsyncClient`,
   with an in-process async TTL cache + single-flight dedupe, and stale-if-error
   fallback.
2. **Snapshot-backed:** weight leaderboard and player lookups are served from an
   immutable snapshot built by an ingest job. Weight cannot be computed per
   request (199 objectives × paginated score lists per request is too slow and
   abusive to upstream), so a cron/scheduled ingest pulls everything, computes
   weight and a per-player index, and writes an atomic snapshot file.

### 2.2 Snapshot

- Job entrypoint: `python -m app.jobs.ingest`.
- Steps: fetch `/leaderboards` → fetch every objective's pages (`limit=100`,
  bounded concurrency 8) → build `Snapshot` (objective metadata + entries,
  computed weights, player index keyed by lowercase name) → persist atomically
  to `data/snapshots/snapshot-<timestamp>.json.gz` with a `latest` pointer
  (write temp + rename), keep last N.
- API loads the latest snapshot at startup, watches the pointer for changes, and
  swaps the in-memory snapshot atomically. A run with no snapshot still serves
  proxy routes; snapshot routes return `503 ERR_SNAPSHOT_UNAVAILABLE` and
  `/api/v1/meta` reports `snapshot: null`.
- Ingest can also run as an optional in-process background task
  (`SNAPSHOT_REFRESH_SECONDS`) for single-container deploys; the external cron
  path is the default recommendation.

### 2.3 Weight

- Formula is unchanged (segmented linear/exponential playtime curve,
  `15*sqrt(groupSize/4)` leaderboard weight, rank boosts 1/2/3 = 6/4/2 %,
  normalized-HHI diversification penalty up to 30 %).
- Config lives in `config/leaderboards.json`:
  `{ "<objective>": { "estimatedTimePerCompletionMinutes": 15, "groupSize": 4 } }`.
- Objectives missing from config are still listed and rankable but excluded from
  weight (`weighted: false`). The 11 legacy IDs from the old DB seed are mapped to
  the new API objective IDs (e.g. `TwistedXWins`, `Zenith`, `ZenithAscension`,
  `Aurora`, `Hexfall`, `SKT`, `SKTS`, `SKTH`, `GodsporeWins`, `Portal`,
  `MasqueradersRuin`, `SKRCombatRooms`, `SKRPuzzleRooms`); the final mapping is
  reviewed by the owner before ingest is enabled.
- Pure domain module; golden-value unit tests.

### 2.4 API surface (`/api/v1`, JSON, camelCase)

| Method | Path | Source | Notes |
| --- | --- | --- | --- |
| GET | `/leaderboards` | snapshot (or live cached) | `{ objectives: [{ objective, displayName, category, weighted }] }` |
| GET | `/leaderboards/weight` | snapshot | `{ generatedAt, entries: [{ rank, player, weight }] }` |
| GET | `/leaderboards/{objective}?page=&limit=` | live proxy + TTL | mirrors upstream: `{ objective, displayName, category, page, limit, total, scores: [{ name, score, rank }] }` |
| GET | `/players?q=&limit=` | snapshot | prefix search over player index, `{ players: string[] }` |
| GET | `/players/{player}` | snapshot | `{ player, weight, weightRank, totalEntries, entries: [{ objective, displayName, category, score, rank, total, weighted }] }`; 404 `ERR_PLAYER_NOT_FOUND` |
| GET | `/players/{player}/achievements` | live cached | `{ player, completed, total }` — see §2.5 for the exact algorithm |
| GET | `/meta` | snapshot | `{ snapshot: { generatedAt, objectives, players } \| null }` |
| GET | `/healthz` | — | liveness |

Removed: `POST /leaderboards/snapshot`, `/players/` full-list download,
playtime fields, old leaderboard/entry IDs.

Error envelope: `{ errorCode, message, details }`. Codes:
`ERR_INVALID_REQUEST` (422), `ERR_PLAYER_NOT_FOUND` / `ERR_NOT_FOUND` (404),
`ERR_SNAPSHOT_UNAVAILABLE` (503), `ERR_UPSTREAM_UNAVAILABLE` (502),
`ERR_UPSTREAM_TIMEOUT` (504), `ERR_RATE_LIMITED` (429), `ERR_INTERNAL` (500).

### 2.5 Advancement progress algorithm (fixes the current wrong count)

Verified against the Monumenta website (`AdvancementProgress.tsx`,
`parsePlayerAdvancements`) and the API's own `/advleaderboard` (2026-12-18:
`wucatgoty` → 924; the old Veda method gave 929 and the old hard-coded total
was 1362).

1. Fetch definitions `GET /advancements` (cache 1 h). Build
   `eligible = { id: def for id, def in definitions.items() if id != "DataVersion" and not def.limited_edition }`
   and `total = len(eligible)` (currently 1378 — not a constant).
2. Fetch player data `GET /advancement/{player}` (cache 10 min).
3. `completed = sum(1 for id in eligible if player_data.get(id, {}).get("done") is True)`.
   - Exclude limited-edition advancements from both numerator and denominator.
   - Ignore `DataVersion` and any player key that is not a known definition
     (removed/renamed advancements).
   - Definitions are the source of truth for what exists; do not count group/root
     entries separately.
4. Response `{ player, completed, total }`.

### 2.6 Folder structure

```
veda-backend/
├── app/
│   ├── main.py                 # app factory, lifespan, middleware wiring
│   ├── core/
│   │   ├── config.py           # pydantic-settings (env boundary only)
│   │   ├── errors.py           # AppError, codes, handlers
│   │   ├── http.py             # shared httpx.AsyncClient lifecycle
│   │   ├── cache.py            # async TTL cache + single-flight
│   │   ├── logging.py
│   │   └── middleware.py       # CORS, request id, timing
│   ├── domain/
│   │   ├── models.py           # frozen dataclasses (slots=True)
│   │   ├── weight.py           # pure formula
│   │   └── advancements.py     # pure completion-counting logic
│   ├── ports.py                # typing.Protocol interfaces (MonumentaGateway, SnapshotStore, AsyncCache)
│   ├── integrations/monumenta/ # only place that knows upstream
│   │   ├── client.py           # implements MonumentaGateway; retries, backoff
│   │   └── schemas.py          # Pydantic wire models -> mapped to domain dataclasses
│   ├── snapshot/
│   │   ├── store.py            # implements SnapshotStore: atomic read/write, hot reload
│   │   └── builder.py          # snapshot assembly + player index
│   ├── features/
│   │   ├── leaderboards/{router,service,schemas}.py
│   │   ├── players/{router,service,schemas}.py
│   │   └── advancements/{router,service,schemas}.py
│   └── jobs/ingest.py          # python -m app.jobs.ingest
├── config/leaderboards.json
├── data/                       # gitignored snapshots
├── tests/{unit,integration}
├── Dockerfile, pyproject.toml, .env.example
```

**Patterns**
- **Dataclasses + Protocols as the internal style.** Domain models are
  `@dataclass(frozen=True, slots=True)` with `tuple[...]` collections; pure
  functions operate on them. Dependencies are described by `typing.Protocol`
  ports in `app/ports.py` (`MonumentaGateway`, `SnapshotStore`, `AsyncCache`);
  services receive ports via constructor injection and never import concrete
  clients. Concrete adapters (`integrations/monumenta/client.py`,
  `snapshot/store.py`, `core/cache.py`) implement the protocols; tests pass
  in-memory fakes satisfying the same protocols. `runtime_checkable` only where
  `isinstance` is actually needed.
- **Pydantic stays at the edges**: FastAPI request/response schemas in
  `features/*/schemas.py` (camelCase aliases) and upstream wire validation in
  `integrations/monumenta/schemas.py`; both map to/from domain dataclasses.
  No Pydantic in domain or service layers.
- Layering: `router` (HTTP, validation, response DTO) → `service` (orchestration,
  depends on Protocols) → adapters (I/O). Domain models have no I/O.
- DI via FastAPI `Depends` and `app.state` container; no module-level mutable
  singletons besides settings.
- Outbound HTTP: pooled client, connect timeout 5 s / read 15 s, 2 retries with
  exponential backoff on 5xx/timeouts, no retry on 4xx; upstream 404 maps to
  domain not-found, other failures to 502/504.
- Caching: TTL per resource (leaderboard page 5 min, advancement 10 min,
  objective list 1 h); single-flight so concurrent misses share one upstream call;
  serve stale entry if refresh fails.
- Config via env: `MONUMENTA_API_URL`, `CORS_ORIGINS`, `SNAPSHOT_DIR`,
  `SNAPSHOT_REFRESH_SECONDS`, `LOG_LEVEL`. No secrets required.
- Tests: pytest + `httpx.ASGITransport`, `respx` for upstream, temp snapshot dirs;
  ruff + basedpyright; CI runs lint/typecheck/tests/build. No SQLAlchemy, Alembic,
  Redis, SlowAPI or auth code remains.

## 3. Frontend — React + Vite upgrade

### 3.1 Stack

React 19, TypeScript strict, Vite 8, React Router 7 (data router), TanStack Query 5,
Tailwind CSS 4, native `fetch` client (drop axios), Vitest + Testing Library + MSW,
Playwright smoke tests, oxlint. No global state library: URL search params and the
Query cache hold state.

### 3.2 Folder structure

```
veda-frontend/src/
├── main.tsx
├── app/
│   ├── router.tsx              # createBrowserRouter, lazy routes, errorElement
│   ├── providers.tsx           # QueryClientProvider, ErrorBoundary
│   └── layout/{AppLayout,Header,Footer,MobileNav}.tsx
├── core/
│   ├── styles/{tailwind.css,tokens.css}  # tokens.css = only file with raw colors
│   ├── api/{client.ts,errors.ts,queryClient.ts}
│   ├── components/             # Button, Card, Table, Badge, Skeleton,
│   │                           # EmptyState, ErrorState, Pagination, Combobox
│   ├── hooks/                  # useDebouncedValue, useMediaQuery, useQueryParamState
│   ├── lib/{format.ts,cn.ts,constants.ts}
│   └── types/
├── features/
│   ├── home/pages/HomePage.tsx
│   ├── leaderboards/
│   │   ├── api/{keys.ts,queries.ts,types.ts}
│   │   ├── components/{LeaderboardPicker,CategoryFilter,ScoreTable,ScoreRow,WeightTable,Pagination}.tsx
│   │   └── pages/LeaderboardsPage.tsx
│   ├── players/
│   │   ├── api/{keys.ts,queries.ts,types.ts}
│   │   ├── components/{PlayerSearch,PlayerHeader,PlayerStats,RankingList,Badges,AchievementProgress}.tsx
│   │   └── pages/{PlayersPage,PlayerPage}.tsx
│   └── advancements/{api,components}/
└── assets/
```

**Patterns**
- Feature isolation: features never import each other; shared code lives in
  `core`. Each feature exposes its public surface through `index.ts`.
- Data layer: typed `apiClient` wrapper (base URL, query builder, AbortSignal
  passthrough, timeout, error normalization to `ApiError` from the Veda error
  envelope). Per-feature `keys.ts` + `queries.ts` using `queryOptions`; hooks
  wrap `useQuery`/`useInfiniteQuery`. Query client defaults: no retry on 4xx,
  1 retry on network/5xx, `staleTime` 5–10 min for slow-moving data.
- Routing: `/` home, `/leaderboards?objective=&category=&page=`,
  `/players?q=`, `/players/:playerName`; lazy route modules + Suspense skeletons;
  prefetch on hover/focus; 404 and route error elements.
- URL is the state: objective/category/page/search term round-trip through search
  params and are shareable.

### 3.3 Design tokens (single source of truth for all color/style values)

Today colors are scattered: `src/styles/tailwind.css` defines ad-hoc
`--color-veda-*` values, `PlaytimeDistributionCard.tsx` hard-codes eight hex
colors, opacity variants like `border-veda-border/40` are picked per component,
and `src/index.css` still holds unused Vite boilerplate with another palette.

- `core/styles/tokens.css` is the **only** file allowed to contain raw color
  values. It defines two layers as CSS custom properties:
  1. **Primitives** — the palette (neutrals, accent, rank gold/silver/bronze,
     category hues, status hues), named by role-free scales.
  2. **Semantic tokens** — `--surface-base`, `--surface-raised`,
     `--surface-overlay`, `--surface-glass`, `--border-subtle`,
     `--border-strong`, `--text-primary`, `--text-secondary`, `--text-muted`,
     `--accent`, `--accent-foreground`, `--focus-ring`, `--rank-1/2/3`,
     `--category-<name>`, `--status-danger`, plus a small spacing/radius/
     shadow/motion scale.
- Tailwind 4 maps semantics through `@theme inline` (e.g.
  `--color-surface-raised: var(--surface-raised)`), so components write
  `bg-surface-raised text-secondary border-subtle` — no `veda-*` prefix, no
  `bg-[#...]`, no `/40` opacity guesswork (variants are tokens themselves).
- Delete `src/index.css`; one stylesheet entry (`core/styles/tailwind.css`
  importing `tokens.css`). Remove the `glass` ad-hoc utility in favor of token
  values.
- Category colors come from a typed `categoryToken(category)` map with a neutral
  fallback; new categories never invent a color inline.
- SVG icons use `currentColor` or `var(--token)`; no baked hex fills.
- Enforcement: CI check (oxlint restricted-pattern or small script) fails on
  hex/rgb/hsl literals and arbitrary color utilities (`bg-[`, `text-[`, …)
  outside `tokens.css`. Contrast of semantic text/surface pairs checked for AA.

### 3.4 Visual overhaul + usability + performance

- Keep the dark identity and atmospheric backgrounds, but formalize design tokens
  in Tailwind `@theme` (neutral surfaces, one accent, gold/silver/bronze rank
  colors, spacing/radius scale) and stop using ad-hoc hex values.
- Stronger hierarchy: sticky header with active nav state and mobile menu;
  category filter chips; tables with sticky headers, zebra/hover states, medal
  styling for top 3, tabular numerals; skeletons instead of bare "Loading...";
  dedicated empty/error/retry states; debounced, keyboard-accessible player
  combobox (ARIA) replacing the current list-filter input.
- Accessibility: semantic tables, labels, visible focus, AA contrast,
  `prefers-reduced-motion`.
- Performance: route-level code splitting, initial JS < 150 KB gzip, LCP < 2.5 s,
  preloaded font with `display: swap`, responsive WebP backgrounds with
  `fetchpriority`, `content-visibility` for long lists, memoized rows, prefetching.
- Tests: Vitest + RTL component/hook tests, MSW handlers, Playwright smoke
  (home, leaderboards, player profile), CI lint/typecheck/test/build.

## 4. Bot

Out of scope for now — unused. Do not modify `veda-bot`.

## 5. Swarm workstreams (after design approval)

Write `docs/features/*.feature` first, then run workers in parallel with
non-overlapping ownership:

1. `backend-core` — app shell, config, errors, middleware, Monumenta gateway,
   cache, health/meta.
2. `backend-snapshot` — domain models, weight formula + config, snapshot
   store/builder, ingest job, unit tests.
3. `backend-features` — leaderboards/players/advancements routers, services,
   DTOs, integration tests (depends on contracts from 1–2, not their files).
4. `frontend-foundation` — app shell, router, providers, core api client/query
   client, design tokens, UI primitives.
5. `frontend-leaderboards` — leaderboards feature (proxy endpoint, filters,
   pagination, weight board).
6. `frontend-players` — players feature (search, profile, badges, achievements).
7. `integration` — supermodule specs/README/compose/Makefile, remove scraper
   submodule, verify end-to-end, bump submodule pointers.
