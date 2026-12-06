#!/usr/bin/env bash
# Mirror chat-upload objects to the backup volume on this host.
set -euo pipefail

if [ -f /etc/environment ]; then
  # Environment values in this project are simple KEY=value entries.
  export $(grep -E '^(MINIO_|TZ|PATH)' /etc/environment | xargs -d '\n') 2>/dev/null || true
fi

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [SyncMinIO] $*"; }

MINIO_ENDPOINT="${MINIO_ENDPOINT:-minio:9000}"
MINIO_BUCKET="${MINIO_BUCKET:-telemed-files}"
: "${MINIO_ACCESS_KEY:?MINIO_ACCESS_KEY harus dikonfigurasi di environment backup}"
: "${MINIO_SECRET_KEY:?MINIO_SECRET_KEY harus dikonfigurasi di environment backup}"
export MINIO_ACCESS_KEY MINIO_SECRET_KEY
MINIO_USE_SSL="${MINIO_USE_SSL:-false}"
scheme=http
[ "$MINIO_USE_SSL" = "true" ] && scheme=https

mkdir -p /backups/minio
mc alias set telemed-primary "$scheme://$MINIO_ENDPOINT" "$MINIO_ACCESS_KEY" "$MINIO_SECRET_KEY" >/dev/null
if ! mc ls "telemed-primary/$MINIO_BUCKET" >/dev/null 2>&1; then
  log "Bucket $MINIO_BUCKET belum tersedia; mirror dilewati sampai bucket siap."
  exit 0
fi
mc mirror --overwrite "telemed-primary/$MINIO_BUCKET" "/backups/minio/$MINIO_BUCKET"
log "Mirror objek bucket $MINIO_BUCKET selesai ke volume backup lokal."
