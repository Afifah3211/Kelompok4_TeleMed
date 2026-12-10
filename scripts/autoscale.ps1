<#
Windows PowerShell runner for the Docker Compose backend autoscaler.
Example: .\scripts\autoscale.ps1 -MinReplicas 1 -MaxReplicas 5
#>
param(
  [string]$Service = "backend",
  [int]$MinReplicas = 1,
  [int]$MaxReplicas = 5,
  [double]$UpThreshold = 60,
  [double]$DownThreshold = 20,
  [int]$IntervalSeconds = 10,
  [int]$CooldownSeconds = 40,
  [double]$LimitCpus = 0.5,
  [int]$DurationSeconds = 0,
  [string]$LogFile = "autoscale.log",
  [string[]]$ComposeFiles = @("docker-compose.yml", "docker-compose.dev.yml")
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$composeArgs = @()
foreach ($file in $ComposeFiles) {
  $composePath = Join-Path $root $file
  if (-not (Test-Path -LiteralPath $composePath)) {
    throw "File Compose tidak ditemukan: $composePath"
  }
  $composeArgs += @("-f", $composePath)
}
$logPath = if ([IO.Path]::IsPathRooted($LogFile)) { $LogFile } else { Join-Path $root $LogFile }

if ($MinReplicas -lt 1 -or $MaxReplicas -lt $MinReplicas) {
  throw "Replica bounds tidak valid: MinReplicas harus >= 1 dan MaxReplicas >= MinReplicas."
}
if ($IntervalSeconds -lt 1 -or $CooldownSeconds -lt 0 -or $LimitCpus -le 0) {
  throw "Interval, cooldown, atau limit CPU tidak valid."
}
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
  throw "Docker CLI tidak ditemukan."
}

$configOutput = & docker compose @composeArgs config --quiet 2>&1
if ($LASTEXITCODE -ne 0) {
  throw "Konfigurasi Docker Compose gagal: $($configOutput -join ' ')"
}
$services = @(& docker compose @composeArgs config --services 2>&1)
if ($LASTEXITCODE -ne 0 -or $Service -notin $services) {
  throw "Service '$Service' tidak ditemukan pada file Compose yang dipilih. Service tersedia: $($services -join ', ')"
}

if (-not (Test-Path $logPath)) {
  "timestamp,replicas,avg_cpu_pct_of_limit,action" | Set-Content -LiteralPath $logPath -Encoding utf8
}

$lastScale = [DateTimeOffset]::MinValue
$startedAt = [DateTimeOffset]::Now
Write-Host "[autoscale] service=$Service min=$MinReplicas max=$MaxReplicas up>$UpThreshold% down<$DownThreshold% interval=$($IntervalSeconds)s"

while ($DurationSeconds -le 0 -or ([DateTimeOffset]::Now - $startedAt).TotalSeconds -lt $DurationSeconds) {
  $idsOutput = @(& docker compose @composeArgs ps -q $Service 2>&1)
  if ($LASTEXITCODE -ne 0) {
    Write-Warning "Gagal membaca container $Service dari Compose: $($idsOutput -join ' ')"
    Start-Sleep -Seconds $IntervalSeconds
    continue
  }
  $ids = @($idsOutput | Where-Object { $_ -match '^[0-9a-f]{12,64}$' })
  if ($ids.Count -eq 0) {
    Write-Warning "Service '$Service' ada di Compose, tetapi belum memiliki container yang berjalan."
    Start-Sleep -Seconds $IntervalSeconds
    continue
  }

  $statsOutput = @(& docker stats --no-stream --format "{{.CPUPerc}}" @ids 2>&1)
  if ($LASTEXITCODE -ne 0) {
    Write-Warning "Gagal membaca CPU container: $($statsOutput -join ' ')"
    Start-Sleep -Seconds $IntervalSeconds
    continue
  }
  $stats = @($statsOutput | Where-Object { $_ -match '^\s*[0-9]+([.,][0-9]+)?%\s*$' })
  if ($stats.Count -eq 0) {
    Write-Warning "Docker tidak mengembalikan nilai CPU yang bisa dibaca untuk $Service."
    Start-Sleep -Seconds $IntervalSeconds
    continue
  }

  $cpuValues = foreach ($stat in $stats) {
    $parsed = 0.0
    $numeric = ([string]$stat).Trim().TrimEnd('%')
    if ([double]::TryParse($numeric, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
      $parsed
    }
  }
  if (-not $cpuValues) {
    Write-Warning "Tidak ada nilai CPU valid dari docker stats."
    Start-Sleep -Seconds $IntervalSeconds
    continue
  }

  $replicas = $ids.Count
  $averageCpu = (($cpuValues | Measure-Object -Average).Average / $LimitCpus)
  $action = "hold"
  $target = $replicas
  $cooldownElapsed = ([DateTimeOffset]::Now - $lastScale).TotalSeconds -ge $CooldownSeconds

  if ($cooldownElapsed) {
    if ($averageCpu -gt $UpThreshold -and $replicas -lt $MaxReplicas) {
      $target = $replicas + 1
      $action = "scale_out"
    } elseif ($averageCpu -lt $DownThreshold -and $replicas -gt $MinReplicas) {
      $target = $replicas - 1
      $action = "scale_in"
    }
  }

  $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
  $cpuText = $averageCpu.ToString("0.0", [Globalization.CultureInfo]::InvariantCulture)
  "$timestamp,$replicas,$cpuText,$action" | Add-Content -LiteralPath $logPath -Encoding utf8
  Write-Host "[$timestamp] replicas=$replicas avgCPU=$($cpuText)% -> $action"

  if ($target -ne $replicas) {
    & docker compose @composeArgs up -d --no-deps --no-recreate --scale "$Service=$target" $Service
    if ($LASTEXITCODE -ne 0) { throw "Docker Compose gagal mengubah $Service ke $target replika." }
    $lastScale = [DateTimeOffset]::Now
  }
  Start-Sleep -Seconds $IntervalSeconds
}
