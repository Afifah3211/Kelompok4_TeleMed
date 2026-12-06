# ============================================================
# TeleMed - Jalankan stress test bertahap (PowerShell)
# Pemakaian (dari ROOT project, aplikasi harus sudah jalan):
#   .\run_stress.ps1 -Tag noscale               # 1 replika, tanpa autoscaler
#   .\run_stress.ps1 -Tag autoscale             # dengan autoscale.sh di WSL
#   .\run_stress.ps1 -Tag cdn -Script stress_cdn.js -Mode cdn
#   .\run_stress.ps1 -Tag origin -Script stress_cdn.js -Mode direct
# ============================================================
param(
  [string]$Tag    = "noscale",
  [string]$Script = "stress.js",
  [string]$Mode   = "cdn",
  [string]$BaseUrl = "http://frontend",
  [string]$MinioUrl = "http://minio:9000",
  [string]$SeedPassword = "medisync2026",
  [int[]]$Levels  = @(10, 100, 500, 1000),
  [string]$Hold   = "1m",
  [int]$CooldownSec = 45
)

New-Item -ItemType Directory -Force -Path "k6/results" | Out-Null
$k6dir = (Resolve-Path "k6").Path
$allowedLevels = @(10, 100, 500, 1000)
$invalidLevels = @($Levels | Where-Object { $_ -notin $allowedLevels })
if ($invalidLevels.Count -gt 0) {
  throw "Level VU harus mengikuti target praktikum: 10, 100, 500, 1000. Nilai tidak valid: $($invalidLevels -join ', ')"
}

foreach ($v in $Levels) {
  Write-Host "`n===== $Tag : $v VU | Script: $Script =====" -ForegroundColor Cyan
  $dockerArgs = @("run", "--rm")
  if ($BaseUrl -eq "http://frontend") {
    $dockerArgs += @("--network", "telemed_net")
  }
  $dockerArgs += @(
    "-v", "${k6dir}:/k6",
    "-e", "BASE_URL=$BaseUrl",
    "-e", "MINIO_URL=$MinioUrl",
    "-e", "MINIO_BUCKET=telemed-files",
    "-e", "MODE=$Mode",
    "-e", "SEED_PASSWORD=$SeedPassword",
    "-e", "VUS=$v",
    "-e", "TAG=$Tag",
    "-e", "HOLD=$Hold",
    "-e", "K6_WEB_DASHBOARD=true",
    "-e", "K6_WEB_DASHBOARD_EXPORT=/k6/results/${Tag}_${v}vu.html",
    "grafana/k6", "run", "/k6/$Script"
  )
  & docker @dockerArgs
  Write-Host "Selesai $v VU. Istirahat $CooldownSec detik biar sistem adem..." -ForegroundColor Yellow
  Start-Sleep -Seconds $CooldownSec
}

if ($Script -eq "stress_cdn.js" -or $Tag -eq "cdn") {
  Write-Host "`nSemua level selesai. Buat grafik gabungan:  python k6/plot_cdn.py" -ForegroundColor Green
} else {
  Write-Host "`nSemua level selesai. Buat grafik gabungan:  python k6/plot_results.py $Tag" -ForegroundColor Green
}
