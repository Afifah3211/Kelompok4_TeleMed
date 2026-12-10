#!/usr/bin/env bash
# Send latest encrypted logical dump and chat objects to a second host's MinIO.
set -euo pipefail

if [ -f /etc/environment ]; then
  export $(grep -E '^(MINIO_|DR_STANDBY_|TZ|PATH)' /etc/environment | xargs -d '\n') 2>/dev/null || true
fi

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [SyncStandby] $*"; }

if [ -z "${DR_STANDBY_ENDPOINT:-}" ]; then
  exit 0
fi

KEY_FILE=/run/secrets/backup_key
if [ ! -s "$KEY_FILE" ]; then
  log "ERROR: backup encryption key is missing."
  exit 1
fi

endpoint="$DR_STANDBY_ENDPOINT"
if [[ "$endpoint" != https://* && "$endpoint" != http://* ]]; then
  endpoint="https://$endpoint"
fi
if [[ "$endpoint" == https://* ]]; then
  :
elif [[ "$endpoint" =~ ^http://(localhost|127\.0\.0\.1|host\.docker\.internal|minio-standby)(:[0-9]+)?(/.*)?$ ]]; then
  :
elif [[ "${DR_STANDBY_ALLOW_HTTP:-false}" == "true" && "$endpoint" =~ ^http://(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3})(:[0-9]+)?$ ]]; then
  log "WARNING: HTTP standby aktif untuk IP privat; gunakan hanya LAN lab tepercaya dan firewall terbatas."
else
  log "ERROR: endpoint standby eksternal wajib HTTPS. HTTP LAN privat hanya diizinkan dengan DR_STANDBY_ALLOW_HTTP=true."
  exit 1
fi
bucket="${DR_STANDBY_BUCKET:-telemed-dr-backups}"
scheme=http
[ "${MINIO_USE_SSL:-false}" = "true" ] && scheme=https

: "${MINIO_ACCESS_KEY:?MINIO_ACCESS_KEY harus dikonfigurasi di environment backup}"
: "${MINIO_SECRET_KEY:?MINIO_SECRET_KEY harus dikonfigurasi di environment backup}"
: "${DR_STANDBY_ACCESS_KEY:?DR_STANDBY_ACCESS_KEY harus dikonfigurasi untuk standby}"
: "${DR_STANDBY_SECRET_KEY:?DR_STANDBY_SECRET_KEY harus dikonfigurasi untuk standby}"
mc alias set telemed-primary "$scheme://${MINIO_ENDPOINT:-minio:9000}" \
  "$MINIO_ACCESS_KEY" "$MINIO_SECRET_KEY" >/dev/null
mc alias set telemed-standby "$endpoint" \
  "$DR_STANDBY_ACCESS_KEY" "$DR_STANDBY_SECRET_KEY" >/dev/null
mc mb --ignore-existing "telemed-standby/$bucket" >/dev/null

# Use the newest completed encrypted dump. The dump cadence defines the DB RPO;
# syncing it every 5 minutes does not make the database snapshot newer.
latest="$(find /offsite/dump -maxdepth 1 -type f -name 'telemed_*.dump.enc' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2-)"
if [ -n "$latest" ] && [ -s "$latest" ]; then
  mc cp "$latest" "telemed-standby/$bucket/database/latest.dump.enc" >/dev/null
else
  log "Belum ada dump terenkripsi; file database dilewati."
fi

# Object mirror transfers current object data, not bucket policies/version history.
mc mirror --overwrite "telemed-primary/${MINIO_BUCKET:-telemed-files}" \
  "telemed-standby/$bucket/minio-files"
log "Salinan dump terenkripsi dan objek MinIO selesai dikirim ke standby."
