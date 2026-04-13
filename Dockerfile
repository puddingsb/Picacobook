# =============================================================================
# PicaboBook — Multi-stage Dockerfile
# Builds: Go backend + Python scraper + Flutter web → single production image
# =============================================================================

# ---------- Stage 1: Build Flutter web ----------
FROM ghcr.io/cirruslabs/flutter:3.32.2 AS flutter-build
WORKDIR /app
COPY app/ .
RUN flutter pub get && \
    flutter build web --release \
      --dart-define=PICA_BACKEND_URL=/api

# ---------- Stage 2: Build Go backend ----------
FROM golang:1.25.3-bookworm AS go-build
WORKDIR /backend
COPY backend/go.mod backend/go.sum ./
RUN go mod download
COPY backend/ .
RUN CGO_ENABLED=0 GOOS=linux go build -o /picabobook-server ./cmd/server

# ---------- Stage 3: Production image ----------
FROM python:3.14-slim-bookworm

# System deps for Playwright Chromium
RUN apt-get update && apt-get install -y --no-install-recommends \
    libnss3 libatk1.0-0 libatk-bridge2.0-0 libcups2 libdrm2 \
    libxkbcommon0 libxcomposite1 libxdamage1 libxrandr2 libgbm1 \
    libpango-1.0-0 libcairo2 libasound2 libxshmfence1 \
    fonts-noto-cjk ca-certificates && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /opt/picabobook

# Copy Go binary
COPY --from=go-build /picabobook-server ./backend/picabobook-server

# Copy Flutter web build
COPY --from=flutter-build /app/build/web ./web

# Copy scraper source
COPY scraper/ ./scraper/

# Install Python deps + Playwright browsers
RUN cd scraper && \
    pip install --no-cache-dir -e . && \
    python -m playwright install chromium

# Default env
ENV DATABASE_URL=postgres://picabobook:picabobook@postgres:5432/picabobook?sslmode=disable \
    PICA_MASTER_KEY="" \
    PICA_DEFAULT_USER_EMAIL=demo@picabobook.local \
    PICA_SCRAPER_DIR=/opt/picabobook/scraper \
    PICA_SCRAPER_PYTHON=/usr/local/bin/python \
    PICA_BACKEND_URL=http://127.0.0.1:8080

EXPOSE 8080

CMD ["./backend/picabobook-server"]
