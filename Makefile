.PHONY: backend ingest frontend dev test

backend:
	cd veda-backend && . .venv/bin/activate && uvicorn app.main:app --reload

ingest:
	cd veda-backend && . .venv/bin/activate && python -m app.jobs.ingest

frontend:
	cd veda-frontend && npm run dev

dev:
	(cd veda-backend && . .venv/bin/activate && uvicorn app.main:app --reload) & \
	(cd veda-frontend && npm run dev) & \
	wait

test:
	cd veda-backend && . .venv/bin/activate && ruff check app tests && basedpyright app tests && pytest -q
	cd veda-frontend && npm run check:colors && npm run lint && npm run typecheck && npm run test && npm run build
