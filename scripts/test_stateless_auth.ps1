# Verify that one JWT remains valid while Nginx routes requests to backend replicas.
# Run after the stack is up and JWT_STATELESS_AUTH=true is set in .env.
# Example: .\scripts\test_stateless_auth.ps1 -BaseUrl http://localhost:8080 -MinimumInstances 2
param(
  [string]$BaseUrl = "http://localhost:8080",
  [string]$Username = "budi@email.com",
  [string]$Password = $env:SEED_PASSWORD,
  [int]$RequestCount = 40,
  [int]$MinimumInstances = 2
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($Password) -and (Test-Path ".env")) {
  $seedLine = Get-Content ".env" | Where-Object { $_ -match '^\s*SEED_PASSWORD\s*=' } | Select-Object -Last 1
  if ($seedLine) {
    $Password = ($seedLine -split '=', 2)[1].Trim().Trim('"').Trim("'")
  }
}
if ([string]::IsNullOrWhiteSpace($Password)) {
  throw "SEED_PASSWORD belum diatur. Isi di .env atau berikan -Password."
}
if ($RequestCount -lt 1 -or $MinimumInstances -lt 1) {
  throw "RequestCount dan MinimumInstances harus minimal 1."
}

$base = $BaseUrl.TrimEnd('/')
$login = Invoke-RestMethod -Method Post -Uri "$base/api/auth/login" `
  -ContentType "application/json" `
  -Body (@{ username = $Username; password = $Password } | ConvertTo-Json -Compress)
if ([string]::IsNullOrWhiteSpace($login.token)) {
  throw "Login tidak mengembalikan JWT."
}

$headers = @{ Authorization = "Bearer $($login.token)" }
$instances = @{}
$authModes = @{}
$failures = 0
for ($i = 1; $i -le $RequestCount; $i++) {
  try {
    $response = Invoke-RestMethod -Method Get -Uri "$base/api/auth/session-check" -Headers $headers
    if (-not $response.authenticated) { $failures++; continue }
    $instance = [string]$response.instance
    if ($instance) { $instances[$instance] = 1 + [int]$instances[$instance] }
    $authModes[[string]$response.auth_mode] = 1
  } catch {
    $failures++
  }
}

Write-Host "Permintaan: $RequestCount | Gagal: $failures | Replika teramati: $($instances.Count)"
Write-Host "Mode autentikasi: $(@($authModes.Keys) -join ', ')"
$instances.GetEnumerator() | Sort-Object Name | ForEach-Object {
  Write-Host ("  {0}: {1} request" -f $_.Name, $_.Value)
}

if ($failures -gt 0) { throw "Sebagian request session-check gagal; periksa log backend dan konfigurasi JWT." }
if ($authModes.Count -ne 1 -or -not $authModes.ContainsKey("stateless-jwt")) {
  throw "JWT_STATELESS_AUTH belum aktif pada backend yang merespons."
}
if ($instances.Count -lt $MinimumInstances) {
  throw "JWT tetap diterima, tetapi hanya terlihat $($instances.Count) replika; target minimal $MinimumInstances."
}
Write-Host "BERHASIL: token yang sama diterima oleh $($instances.Count) replika backend." -ForegroundColor Green
