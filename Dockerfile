# ============================================================
# MediSync Telemedicine Platform - Frontend Dockerfile
# Teknologi: React 19 + Vite → Nginx (production static server)
# Arsitektur: Multi-stage build
#   Stage 1 (builder): Build React app dengan Vite
#   Stage 2 (nginx):   Serve static assets via Nginx
# ============================================================

# ── STAGE 1: Build React Application ────────────────────────
FROM node:20-alpine AS builder

WORKDIR /app

# Install dependencies from the lockfile without running third-party lifecycle scripts.
COPY package*.json ./
RUN npm ci --ignore-scripts

# Salin semua source code frontend
COPY . .

# Default API URL relatif (/api) untuk reverse proxy Nginx
ARG VITE_API_URL=/api
ENV VITE_API_URL=$VITE_API_URL

# Build production bundle
RUN npm run build

# ── STAGE 2: Nginx Production Server ────────────────────────
FROM nginx:1.27-alpine AS production

# Metadata image
LABEL maintainer="Kelompok4 TeleMed"
LABEL app="medisync-frontend"
LABEL version="1.0.0"
LABEL description="MediSync Frontend - React SPA via Nginx"

# Hapus default config Nginx & salin custom config
RUN rm /etc/nginx/conf.d/default.conf \
    && sed -i -e '/^[[:space:]]*user[[:space:]]\+nginx;/d' \
              -e 's#/var/run/nginx.pid#/tmp/nginx.pid#' \
              -e 's#/run/nginx.pid#/tmp/nginx.pid#' /etc/nginx/nginx.conf \
    && grep -Eq '^[[:space:]]*pid[[:space:]]+/tmp/nginx.pid;' /etc/nginx/nginx.conf \
    && mkdir -p /var/cache/nginx/files \
    && chown -R nginx:nginx /var/cache/nginx /var/run /var/log/nginx
COPY nginx.conf /etc/nginx/conf.d/medisync.conf

# Salin build output dari stage builder
COPY --from=builder /app/dist /usr/share/nginx/html
RUN chown -R nginx:nginx /usr/share/nginx/html

# Run Nginx unprivileged on a high port.
USER nginx
EXPOSE 8080

# Health check container
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -qO- http://localhost:8080/health || exit 1

# Nginx berjalan di foreground
CMD ["nginx", "-g", "daemon off;"]
