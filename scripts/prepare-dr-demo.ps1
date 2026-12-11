param(
  [string[]]$ComposeFiles = @(
    "docker-compose.yml",
    "docker-compose.dev.yml",
    "docker-compose.cluster-demo.yml",
    "docker-compose.dr-demo.yml"
  )
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
  $argsList = @()
  foreach ($file in $ComposeFiles) {
    if (-not (Test-Path -LiteralPath $file)) { throw "File Compose tidak ditemukan: $file" }
    $argsList += @("-f", $file)
  }

  & docker compose @argsList config --quiet
  if ($LASTEXITCODE -ne 0) { throw "Konfigurasi Compose tidak valid." }

  Write-Host "Membuat snapshot database terbaru..."
  & docker compose @argsList exec -T backup /scripts/dump_logis.sh
  if ($LASTEXITCODE -ne 0) { throw "Dump database gagal; jangan lanjutkan failover." }

  Write-Host "Menyinkronkan objek MinIO dan snapshot terenkripsi ke Server 2..."
  & docker compose @argsList exec -T backup /scripts/sync_minio.sh
  if ($LASTEXITCODE -ne 0) { throw "Mirror MinIO gagal; jangan lanjutkan failover." }
  & docker compose @argsList exec -T backup /scripts/sync_standby.sh
  if ($LASTEXITCODE -ne 0) { throw "Pengiriman ke Server 2 gagal; jangan lanjutkan failover." }

  Write-Host "Selesai. Cocokkan log backup dengan Server 2, lalu pastikan baris sukses terbaru terlihat sebelum mematikan Server 1."
}
finally {
  Pop-Location
}
