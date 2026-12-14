# syntax=docker/dockerfile:1

# Chore Board API image.
#   docker build -t chore-board-api .                  -> the API (final stage)
#   docker build --target migrate -t chore-board-migrate .   -> runs migrations
# The API needs DATABASE_URL, REDIS_URL and JWT_ACCESS_SECRET at runtime (see .env.example).

ARG NODE_VERSION=24

# Debian slim rather than Alpine: TypeScript 7's compiler ships glibc binaries.
FROM node:${NODE_VERSION}-bookworm-slim AS base
WORKDIR /app

# All dependencies (compiler, migration tool). Copying only the manifests first
# lets Docker reuse this layer until package*.json change.
FROM base AS deps
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts

FROM deps AS build
COPY tsconfig.json ./
COPY src ./src
RUN npm run build

# One-off job: apply database migrations, then exit.
FROM deps AS migrate
COPY migrations ./migrations
USER node
CMD ["node_modules/.bin/node-pg-migrate", "up"]

# Production dependencies only: no compiler, test tools or Newman in the final image.
FROM base AS prod-deps
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && npm cache clean --force

# Final stage: compiled JavaScript + production packages, running as a non-root user.
FROM node:${NODE_VERSION}-bookworm-slim AS runtime
ENV NODE_ENV=production \
    PORT=3000
WORKDIR /app
COPY --from=prod-deps --chown=root:root /app/node_modules ./node_modules
COPY --from=build --chown=root:root /app/dist ./dist
COPY package.json openapi.yaml ./
USER node
EXPOSE 3000
# The image has no curl; Node's built-in fetch checks /health (503 when Postgres or Redis is down).
HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
CMD ["node", "dist/index.js"]
