# syntax=docker/dockerfile:1

# -----------------------------------------------------------------------------
# Stage 1: Builder — install production dependencies & compile native modules
# -----------------------------------------------------------------------------
FROM node:20-alpine3.21 AS builder

WORKDIR /app

# Build-time toolchains for native addons (e.g., better-sqlite3) and git deps
RUN apk add --no-cache \
    git \
    python3 \
    make \
    g++ \
    sqlite-dev

# Prevent Puppeteer from downloading Chromium/Chrome during dependency install
ENV PUPPETEER_SKIP_DOWNLOAD=true \
    PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true

COPY package*.json pnpm-lock.yaml ./

RUN npm install -g pnpm@9 && \
    pnpm install --prod --no-frozen-lockfile && \
    pnpm store prune

# -----------------------------------------------------------------------------
# Stage 2: Runtime — minimal production image for ARM64/AMD64 low-RAM hosts
# -----------------------------------------------------------------------------
FROM node:20-alpine3.21 AS runtime

ARG INSTALL_CHROMIUM=false

WORKDIR /app

# Runtime utilities (curl for HEALTHCHECK, tini for clean PID 1 signal handling)
# Optionally install Chromium (~350MB) only when Puppeteer/BTDigg stealth is needed
RUN apk add --no-cache \
    curl \
    tini \
    sqlite-libs \
    ca-certificates && \
    if [ "$INSTALL_CHROMIUM" = "true" ]; then \
      apk add --no-cache \
        chromium \
        nss \
        freetype \
        harfbuzz \
        ttf-freefont; \
    fi

ENV NODE_ENV=production \
    PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true \
    CHROMIUM_PATH=/usr/bin/chromium-browser \
    PORT=55771 \
    HOST=0.0.0.0

# Copy compiled production node_modules from builder
COPY --from=builder --chown=node:node /app/node_modules ./node_modules

# Copy application source
COPY --chown=node:node . .

# Ensure persistent SQLite cache directory exists and is owned by non-root user
RUN mkdir -p /app/data && chown -R node:node /app/data

USER node

EXPOSE 55771

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD sh -c 'curl -sf "http://127.0.0.1:${PORT:-55771}/manifest.json" >/dev/null || exit 1'

ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "--expose-gc", "server.js"]
