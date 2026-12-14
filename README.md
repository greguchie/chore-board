# chore-board

[![CI](https://github.com/greguchie/chore-board/actions/workflows/ci.yml/badge.svg)](https://github.com/greguchie/chore-board/actions/workflows/ci.yml)

A chore-tracking app built with Node.js and TypeScript.

## Getting started

```bash
npm install
npm run dev
```

## Run with Docker

The whole backend (API, PostgreSQL 18, Redis 8) with one command. Needs Docker Desktop.

```bash
cp .env.example .env    # set JWT_ACCESS_SECRET and POSTGRES_PASSWORD (see the comments)
docker compose up --build -d
curl localhost:3000/health
```

Migrations run automatically before the API starts. The API runs in production mode
(JSON logs, no `/docs`); data lives in Docker volumes and survives restarts.
`docker compose down` stops everything (`-v` also deletes the data). Port 3000 must be
free, so stop `npm run dev` first or use `API_PORT=3001 docker compose up -d`.
The API is only reachable from this computer (`127.0.0.1`); set `API_BIND=0.0.0.0` to
test from a phone on the same network.

## Scripts

- `npm run dev` runs the app with auto-reload
- `npm run build` compiles TypeScript to `dist/`
- `npm start` runs the compiled build

## Live API

Hosted on Railway's free plan: https://api-production-825b57a6.up.railway.app/health
(the iOS app's Release build uses it). How it's deployed: [`docs/deployment.md`](docs/deployment.md).

## API docs

- REST: [`openapi.yaml`](openapi.yaml), browsable at `http://localhost:3000/docs` in development
- Real-time (WebSocket at `/ws`): [`docs/realtime.md`](docs/realtime.md)
- Push notifications on the Simulator: [`ios/push-samples/`](ios/push-samples/README.md)

## Branching

- `main` is always working and only changes through pull requests
- Branch names: `feature/<name>`, `fix/<name>`, `chore/<name>`
- Small commits, one purpose per branch

## Database setup

Requires PostgreSQL. Create the database and apply migrations:

```bash
createdb chore_board
cp .env.example .env
npm run migrate -- up
```
