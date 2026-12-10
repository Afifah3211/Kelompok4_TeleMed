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
  [string]$BaseUrl = "http://edge:8080",
  [string]$MinioUrl = "http://minio:9000",
  [string]$SeedPassword = $env:SEED_PASSWORD,
  [int[]]$Levels  = @(10, 100, 500, 1000),
  [string]$Ramp   = "30s",
  [string]$Hold   = "1m",
  [int]$CooldownSec = 45
)

New-Item -ItemType Directory -Force -Path "k6/results" | Out-Null
$k6dir = (Resolve-Path "k6").Path
if ([string]::IsNullOrWhiteSpace($SeedPassword) -and (Test-Path ".env")) {
  $seedLine = Get-Content ".env" | Where-Object { $_ -match '^\s*SEED_PASSWORD\s*=' } | Select-Object -Last 1
  if ($seedLine) {
    $SeedPassword = ($seedLine -split '=', 2)[1].Trim().Trim('"').Trim("'")
  }
}
if ([string]::IsNullOrWhiteSpace($SeedPassword)) {
  throw "SEED_PASSWORD belum diatur. Isi variabel SEED_PASSWORD di .env atau berikan -SeedPassword."
}
$allowedLevels = @(10, 100, 500, 1000)
$invalidLevels = @($Levels | Where-Object { $_ -notin $allowedLevels })
if ($invalidLevels.Count -gt 0) {
  throw "Level VU harus mengikuti target praktikum: 10, 100, 500, 1000. Nilai tidak valid: $($invalidLevels -join ', ')"
}

foreach ($v in $Levels) {
  Write-Host "`n===== $Tag : $v VU | Script: $Script =====" -ForegroundColor Cyan
  $dockerArgs = @("run", "--rm")
  if ($BaseUrl -eq "http://edge:8080") {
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
    "-e", "RAMP=$Ramp",
    "-e", "TAG=$Tag",
    "-e", "HOLD=$Hold",
    "-e", "K6_WEB_DASHBOARD=true",
    "-e", "K6_WEB_DASHBOARD_EXPORT=/k6/results/${Tag}_${v}vu.html",
    "grafana/k6", "run", "/k6/$Script"
  )
  & docker @dockerArgs
  if ($LASTEXITCODE -ne 0) {
    throw "k6 gagal pada level $v VU (exit code $LASTEXITCODE)."
  }
  Write-Host "Selesai $v VU. Istirahat $CooldownSec detik biar sistem adem..." -ForegroundColor Yellow
  Start-Sleep -Seconds $CooldownSec
}

if ($Script -eq "stress_cdn.js" -or $Tag -eq "cdn") {
  Write-Host "`nSemua level selesai. Buat grafik gabungan:  python k6/plot_cdn.py" -ForegroundColor Green
} else {
  Write-Host "`nSemua level selesai. Buat grafik gabungan:  python k6/plot_results.py $Tag" -ForegroundColor Green
}
