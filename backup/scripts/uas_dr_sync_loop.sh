#!/usr/bin/env bash
# Opt-in UAS drill: repeatedly snapshot PostgreSQL and mirror the snapshot plus
# MinIO objects to the configured standby. This is periodic backup, not streaming
# replication; a crash can still lose writes newer than the last successful run.
set -u

interval="${DR_DEMO_SYNC_INTERVAL_SECONDS:-30}"
if ! [[ "$interval" =~ ^[0-9]+$ ]] || [ "$interval" -lt 10 ]; then
  echo "[UAS-DR] DR_DEMO_SYNC_INTERVAL_SECONDS harus angka minimal 10 detik." >&2
  exit 2
fi

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [UAS-DR] $*"; }

if [ -z "${DR_STANDBY_ENDPOINT:-}" ]; then
  log "ERROR: DR_STANDBY_ENDPOINT belum dikonfigurasi; job berhenti."
  exit 2
fi

log "Mode demo aktif; siklus snapshot dan sinkronisasi berjalan setiap sekitar ${interval} detik."
while true; do
  if /scripts/dump_logis.sh && /scripts/sync_minio.sh && /scripts/sync_standby.sh; then
    log "Siklus berhasil. Periksa log ini sebelum mematikan Server 1."
  else
    log "ERROR: siklus gagal; jangan matikan Server 1 dan jangan menganggap data sudah tersalin."
  fi
  sleep "$interval"
done
