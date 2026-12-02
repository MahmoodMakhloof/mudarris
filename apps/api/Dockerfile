# Build context is the repository root:  docker build -f apps/api/Dockerfile -t mudarris-api .
FROM node:22.22-alpine AS build
RUN corepack enable
WORKDIR /repo
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY apps/api/package.json apps/api/
RUN pnpm install --frozen-lockfile
COPY apps/api apps/api
RUN pnpm --filter api build \
 && pnpm --filter api deploy --legacy --prod /out \
 && cp -r apps/api/dist /out/dist \
 && cp -r apps/api/migrations /out/migrations

FROM node:22.22-alpine
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build --chown=node:node /out /app
USER node
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=5 \
  CMD wget -qO- "http://127.0.0.1:${PORT:-3000}/health" >/dev/null || exit 1
CMD ["node", "dist/main.js"]
