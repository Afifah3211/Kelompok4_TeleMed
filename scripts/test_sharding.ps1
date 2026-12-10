# Exercises patient_id routing and automatic shard scale-out/scale-in.
# Start the local shard lab first:
#   docker compose --profile architecture-demo up -d --build shard-router
param(
  [string]$BaseUrl = "http://localhost:8081",
  [int]$RecordCount = 8
)

$ErrorActionPreference = "Stop"
if ($RecordCount -lt 7) { throw "RecordCount minimal 7 agar skala tiga shard dapat terpicu." }
$base = $BaseUrl.TrimEnd('/')
$reset = Invoke-RestMethod -Method Post -Uri "$base/reset"
Write-Host "Demo direset: active=$($reset.active_shards), records=$($reset.total_records) (hanya database sintetis shard-demo)."
$initial = Invoke-RestMethod -Method Get -Uri "$base/shards"
if ($initial.total_records -ne 0 -or $initial.active_shards -ne 1) {
  throw "Shard demo harus mulai kosong pada satu shard. Status awal: $($initial.total_records) data, $($initial.active_shards) shard."
}

$created = [System.Collections.Generic.List[int]]::new()
$runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
for ($i = 1; $i -le $RecordCount; $i++) {
  $record = Invoke-RestMethod -Method Post -Uri "$base/patients" -ContentType "application/json" -Body (@{ full_name = "UAS shard demo $runId $i"; notes = "synthetic local shard test" } | ConvertTo-Json -Compress)
  $created.Add([int]$record.patient_id)
  Write-Host ("write id={0} shard={1} active={2}" -f $record.patient_id, $record.shard, $record.active_shards)
}

$scaledOut = Invoke-RestMethod -Method Get -Uri "$base/shards"
Write-Host "Scale-out: active=$($scaledOut.active_shards), total=$($scaledOut.total_records)"
if ($scaledOut.active_shards -ne 3) { throw "Scale-out otomatis tidak mencapai tiga shard." }

foreach ($patientId in $created) {
  $read = Invoke-RestMethod -Method Get -Uri "$base/patients/$patientId"
  if (-not $read.full_name.StartsWith("UAS shard demo $runId")) {
    throw "Data pasien $patientId tidak ditemukan pada shard hasil hash."
  }
}
Write-Host "Routing/hash read-back: semua $($created.Count) record ditemukan."

foreach ($patientId in $created) {
  Invoke-RestMethod -Method Delete -Uri "$base/patients/$patientId" | Out-Null
}
$scaledIn = Invoke-RestMethod -Method Get -Uri "$base/shards"
Write-Host "Scale-in: active=$($scaledIn.active_shards), total=$($scaledIn.total_records)"
if ($scaledIn.total_records -ne 0 -or $scaledIn.active_shards -ne 1) {
  throw "Scale-in otomatis atau pembersihan data demo tidak berhasil."
}
Write-Host "BERHASIL: data tersebar ke tiga shard dan dikembalikan aman ke satu shard." -ForegroundColor Green
