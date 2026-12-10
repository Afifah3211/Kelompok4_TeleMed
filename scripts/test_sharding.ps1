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

# Remove only a portion of the synthetic records. Thresholds should reduce
# active shards 3 -> 2 -> 1 while retaining and re-routing the remaining rows.
foreach ($patientId in $created | Select-Object -First 4) {
  Invoke-RestMethod -Method Delete -Uri "$base/patients/$patientId" | Out-Null
}
$scaledInTwo = Invoke-RestMethod -Method Get -Uri "$base/shards"
Write-Host "Scale-in tahap 1: active=$($scaledInTwo.active_shards), total=$($scaledInTwo.total_records)"
if ($scaledInTwo.active_shards -ne 2 -or $scaledInTwo.total_records -ne 4) {
  throw "Scale-in 3 ke 2 gagal atau jumlah data berubah tidak semestinya."
}
$remaining = @($created | Select-Object -Skip 4)
foreach ($patientId in $remaining) {
  $read = Invoke-RestMethod -Method Get -Uri "$base/patients/$patientId"
  if (-not $read.full_name.StartsWith("UAS shard demo $runId")) {
    throw "Data pasien $patientId hilang setelah scale-in ke dua shard."
  }
}
Write-Host "Validasi scale-in 3 -> 2: keempat data yang tersisa tetap dapat dibaca."

foreach ($patientId in $remaining | Select-Object -First 2) {
  Invoke-RestMethod -Method Delete -Uri "$base/patients/$patientId" | Out-Null
}
$scaledIn = Invoke-RestMethod -Method Get -Uri "$base/shards"
Write-Host "Scale-in tahap 2: active=$($scaledIn.active_shards), total=$($scaledIn.total_records)"
if ($scaledIn.active_shards -ne 1 -or $scaledIn.total_records -ne 2) {
  throw "Scale-in 2 ke 1 gagal atau dua data tersisa tidak terjaga."
}
$finalRecords = @($remaining | Select-Object -Skip 2)
foreach ($patientId in $finalRecords) {
  $read = Invoke-RestMethod -Method Get -Uri "$base/patients/$patientId"
  if (-not $read.full_name.StartsWith("UAS shard demo $runId")) {
    throw "Data pasien $patientId hilang setelah scale-in ke satu shard."
  }
}
Write-Host "Validasi scale-in 2 -> 1: dua data tersisa tetap dapat dibaca."

# Clean synthetic data only after successful scale-in/read-back validation.
foreach ($patientId in $finalRecords) {
  Invoke-RestMethod -Method Delete -Uri "$base/patients/$patientId" | Out-Null
}
$clean = Invoke-RestMethod -Method Get -Uri "$base/shards"
if ($clean.active_shards -ne 1 -or $clean.total_records -ne 0) {
  throw "Pembersihan data sintetis setelah validasi gagal."
}
Write-Host "BERHASIL: scale-out 1 -> 3 dan scale-in 3 -> 2 -> 1; data tersisa terbukti tetap terbaca sebelum cleanup." -ForegroundColor Green
