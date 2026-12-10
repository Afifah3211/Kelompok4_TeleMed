param(
  [string]$BaseUrl = "http://localhost:8080",
  [int]$RequestCount = 50,
  [int]$MinimumWorkers = 2
)

$ErrorActionPreference = "Stop"
$workers = @{}
for ($i = 0; $i -lt $RequestCount; $i++) {
  $response = Invoke-WebRequest -UseBasicParsing -Uri "$($BaseUrl.TrimEnd('/'))/health"
  $worker = [string]$response.Headers["X-Frontend-Node"]
  if ([string]::IsNullOrWhiteSpace($worker)) {
    throw "Header X-Frontend-Node tidak ada; edge/frontend belum memuat konfigurasi terbaru."
  }
  $workers[$worker] = 1 + [int]$workers[$worker]
}

Write-Host "Request=$RequestCount; frontend workers=$($workers.Count)"
$workers.GetEnumerator() | Sort-Object Name | ForEach-Object {
  Write-Host ("  {0}: {1}" -f $_.Name, $_.Value)
}
if ($workers.Count -lt $MinimumWorkers) {
  throw "Trafik belum mencapai minimal $MinimumWorkers frontend workers."
}
Write-Host "BERHASIL: edge membagi trafik ke beberapa frontend worker." -ForegroundColor Green
