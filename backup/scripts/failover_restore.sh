#!/usr/bin/env bash
# Destructive promotion helper. Run only on the standby after fencing primary.
set -euo pipefail

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [FailoverRestore] $*"; }

if [ "${FAILOVER_CONFIRM:-}" != "YES" ]; then
  log "Set FAILOVER_CONFIRM=YES only after confirming this is the standby and primary is fenced."
  exit 2
fi

KEY_FILE=/run/secrets/backup_key
BUCKET="${DR_STANDBY_BUCKET:-telemed-dr-backups}"
RESTORE_DIR=/backups/restore
ENCRYPTED="$RESTORE_DIR/latest.dump.enc"
DUMP="$RESTORE_DIR/latest.dump"
scheme=http
[ "${MINIO_USE_SSL:-false}" = "true" ] && scheme=https
: "${MINIO_ACCESS_KEY:?MINIO_ACCESS_KEY harus dikonfigurasi pada host standby}"
: "${MINIO_SECRET_KEY:?MINIO_SECRET_KEY harus dikonfigurasi pada host standby}"
: "${PGPASSWORD:?PGPASSWORD harus dikonfigurasi pada host standby}"
mkdir -p "$RESTORE_DIR"
trap 'rm -f "$DUMP"' EXIT

mc alias set telemed-local "$scheme://${MINIO_ENDPOINT:-minio:9000}" \
  "$MINIO_ACCESS_KEY" "$MINIO_SECRET_KEY" >/dev/null
mc cp "telemed-local/$BUCKET/database/latest.dump.enc" "$ENCRYPTED"
if [ ! -s "$ENCRYPTED" ]; then
  log "ERROR: No encrypted database dump found in standby MinIO."
  exit 1
fi
openssl enc -d -aes-256-cbc -pbkdf2 -in "$ENCRYPTED" -out "$DUMP" -pass "file:$KEY_FILE"
pg_restore --list "$DUMP" >/dev/null

# Restore the application object bucket from the standby's mirrored objects.
mc mb --ignore-existing "telemed-local/${MINIO_BUCKET:-telemed-files}" >/dev/null
mc mirror --overwrite "telemed-local/$BUCKET/minio-files" \
  "telemed-local/${MINIO_BUCKET:-telemed-files}"

export PGHOST="${PGHOST:-db}" PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-telemed_admin}" PGDATABASE="${PGDATABASE:-telemed}"
export PGPASSWORD

log "Mengganti database standby $PGDATABASE dari snapshot terenkripsi."
dropdb --if-exists --force "$PGDATABASE"
createdb -O "$PGUSER" "$PGDATABASE"
pg_restore --exit-on-error --no-owner --no-privileges -d "$PGDATABASE" "$DUMP"
log "Restore database dan mirror objek selesai. Verifikasi data, lalu jalankan backend/frontend di host standby."
