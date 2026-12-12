# Caddy 이미지: React 빌드 결과와 Caddyfile을 담는다. 빌드 컨텍스트는 저장소 루트다: docker build -f infra/caddy/Dockerfile .
# 1단계(Node)에서 화면을 빌드하고, 2단계(Caddy)에는 결과 파일만 담는다. (docs/02-architecture.md 8장)

# ---------- 1단계: 화면 빌드 ----------
FROM node:24.24.0-alpine AS build
WORKDIR /app

# package-lock.json이 바뀌지 않으면 설치 단계를 캐시에서 재사용한다.
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund

# 린트와 테스트는 CI에서 실행한다. 여기서는 타입 검사(tsc)와 빌드만 한다.
COPY frontend/ ./
RUN npm run build

# ---------- 2단계: 실행 ----------
FROM caddy:2.11.9-alpine

COPY infra/caddy/Caddyfile /etc/caddy/Caddyfile
COPY --from=build /app/dist /srv

# Caddy가 살아 있고 설정을 읽었는지 컨테이너 안의 관리 API로 확인한다.
# Alpine에서 localhost는 IPv6(::1)로 먼저 해석되고 관리 API는 IPv4에서만 열리므로 127.0.0.1로 적는다.
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 \
    CMD wget -q --spider http://127.0.0.1:2019/config/ || exit 1
