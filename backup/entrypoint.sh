#!/usr/bin/env bash
# ============================================================
# TeleMed - Backup Daemon Entrypoint
# Memasang cron schedule, mengekspor environment variables,
# dan menjalankan cron service di foreground.
# ============================================================
set -euo pipefail

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] [Entrypoint] $*"
}

log "Memulai inisialisasi Backup Job daemon..."

# Pastikan direktori volume lokal & offsite siap (termasuk pitr untuk backend)
mkdir -p /backups/dump /backups/base /backups/pitr /backups/minio /offsite/dump /offsite/base /offsite/wal /wal_archive
# Backend memakai GID 10001 untuk menulis snapshot PITR. Beri akses hanya
# kepada owner dan grup bersama, dan pertahankan grup pada subdirektori baru.
chgrp -R 10001 /backups
chmod -R g+rwX,o-rwx /backups
find /backups -type d -exec chmod g+s {} +

# Ekspor environment variables ke /etc/environment agar dapat dibaca oleh proses cron
log "Mengekspor variabel lingkungan PG* & TZ ke /etc/environment..."
printenv | grep -E '^(PG|POSTGRES_|MINIO_|DR_STANDBY_|TZ|PATH)' > /etc/environment || true

# Cron Debian membaca jadwal sistem langsung dari /etc/cron.d.
log "Jadwal backup terpasang dari /etc/cron.d/backup_cron:"
grep -v '^#' /etc/cron.d/backup_cron | grep -v '^$' || true

log "Backup Job Daemon aktif. Menjalankan cron di foreground..."
exec cron -f
