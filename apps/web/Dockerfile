# Build context is the repository root:  docker build -f apps/web/Dockerfile -t mudarris-web .
# Phase 0 outputs (tokens dist, brand assets) are committed, so only the web build runs here (preflight C15).
FROM node:22.22-alpine AS build
RUN corepack enable
WORKDIR /repo
ENV NEXT_TELEMETRY_DISABLED=1
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY apps/api/package.json apps/api/
COPY apps/web/package.json apps/web/
COPY packages/tokens/package.json packages/tokens/
COPY packages/brand/package.json packages/brand/
RUN pnpm install --frozen-lockfile --filter web...
COPY packages/tokens packages/tokens
COPY packages/brand packages/brand
COPY packages/mudarris_design/fonts packages/mudarris_design/fonts
COPY apps/web apps/web
# `pnpm build` runs the prebuild step (copies brand assets into public/).
RUN pnpm -C apps/web build

FROM node:22.22-alpine
ENV NODE_ENV=production PORT=3000 HOSTNAME=0.0.0.0 NEXT_TELEMETRY_DISABLED=1
WORKDIR /app
# Standalone trace (monorepo layout: server at apps/web/server.js). It already includes the OG fonts and HarfBuzz
# WASM via outputFileTracingIncludes; the explicit font copy below is a belt-and-braces guarantee for og.ts, which
# reads ../../packages/mudarris_design/fonts relative to process.cwd() (= /app/apps/web).
COPY --from=build --chown=node:node /repo/apps/web/.next/standalone ./
COPY --from=build --chown=node:node /repo/apps/web/.next/static ./apps/web/.next/static
COPY --from=build --chown=node:node /repo/apps/web/public ./apps/web/public
COPY --from=build --chown=node:node /repo/packages/mudarris_design/fonts ./packages/mudarris_design/fonts
USER node
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=5 \
  CMD wget -qO- http://127.0.0.1:3000/healthz >/dev/null || exit 1
CMD ["node", "apps/web/server.js"]
