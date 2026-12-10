# DR lintas dua PC untuk demo UAS

## Yang didemokan dan batasannya

Server 1 menjalankan aplikasi utama. Server 2 menerima snapshot PostgreSQL terenkripsi dan salinan objek MinIO. Mode demo menjalankan `pg_dump` dan sinkronisasi setiap sekitar 30 detik. Setelah Server 1 dipastikan mati/terisolasi, operator memulihkan snapshot terakhir di Server 2 lalu menjalankan aplikasi di sana.

Ini **backup berkala dengan restore manual**, bukan replikasi database sinkron, bukan failover otomatis, dan tidak menjamin nol kehilangan data. Dump/sinkronisasi yang sedang berlangsung saat Server 1 mati dapat belum terkirim. Tunjukkan timestamp snapshot dan log sukses terakhir; ukur kehilangan aktual saat uji. Jangan mengklaim data lengkap kecuali semua baris uji yang dicatat sebelum pemadaman ditemukan di Server 2.

> Untuk HTTP ke MinIO PC lab, gunakan hanya LAN privat tepercaya, aktifkan `DR_STANDBY_ALLOW_HTTP=true` hanya pada Server 1, dan batasi firewall TCP 19000 agar hanya IP Server 1 yang dapat terhubung. Jangan port-forward port ini ke internet. HTTPS tetap pilihan yang dianjurkan.

## Persiapan Server 2 (PC lab)

1. Clone/pull repository yang sama. Buat `.env` lokal dari `.env.example`; buat `secrets/backup_key.txt` secara lokal. Salin `.env` dan kunci backup dari Server 1 dengan cara privat. Jangan commit keduanya. Kunci backup Server 1 dan Server 2 harus sama agar dump dapat didekripsi.
2. Pada `.env` Server 2, kosongkan `DR_STANDBY_ENDPOINT=`. Pastikan kredensial MinIO pada Server 2 sama dengan `DR_STANDBY_ACCESS_KEY` dan `DR_STANDBY_SECRET_KEY` yang akan dipakai Server 1.
3. Set `DR_STANDBY_BIND_IP` di `.env` Server 2 ke IP LAN PC lab, misalnya `192.168.1.50` (jangan `0.0.0.0` bila alamat spesifik tersedia). Atur Windows Firewall agar TCP 19000 hanya menerima IP LAN Server 1.
4. Di PC lab, jalankan MinIO penerima saja:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml up -d minio
docker compose -f docker-compose.yml -f docker-compose.standby.yml ps minio
```

Pastikan MinIO sehat dan endpoint LAN dapat dijangkau dari Server 1. Port 19000 adalah S3 API; console tidak perlu dibuka ke LAN.

## Aktifkan sync demo di Server 1

1. Pada `.env` Server 1 isi endpoint PC lab dan kredensial tujuan. Contoh:

```dotenv
DR_STANDBY_ENDPOINT=http://192.168.1.50:19000
DR_STANDBY_ALLOW_HTTP=true
```

Gunakan IP PC lab yang sebenarnya. Access key, secret key, dan bucket harus cocok dengan konfigurasi MinIO Server 2. Jangan kirim nilai rahasia ke chat atau commit.

2. Dari root repo Server 1, validasi konfigurasi dan aktifkan overlay demo:

```powershell
docker compose -f docker-compose.yml -f docker-compose.dev.yml -f docker-compose.cluster-demo.yml -f docker-compose.dr-demo.yml config --quiet
docker compose -f docker-compose.yml -f docker-compose.dev.yml -f docker-compose.cluster-demo.yml -f docker-compose.dr-demo.yml up -d --build db minio backup backend frontend edge
```

Overlay ini mengubah hanya proses `backup` agar mengambil snapshot dan mengirimkannya berkala. Layanan aplikasi, DB, dan CDN tetap berjalan seperti biasa.

3. Pantau log dan tunggu baris `[UAS-DR] Siklus berhasil`. Jangan matikan Server 1 jika ada siklus gagal:

```powershell
docker compose -f docker-compose.yml -f docker-compose.dev.yml -f docker-compose.cluster-demo.yml -f docker-compose.dr-demo.yml logs --tail 100 backup
```

Sesudah membuat data uji di web, tunggu minimal satu siklus **berhasil setelah data dibuat**. Untuk mengambil snapshot/sync langsung sebelum shutdown, jalankan:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\prepare-dr-demo.ps1
```

Skrip keluar dengan error bila dump, mirror objek, atau upload standby gagal. Catat timestamp keberhasilan dan data uji. Tetap tunggu sampai log menunjukkan siklus sukses setelah entri terakhir.

## Uji pemulihan di Server 2

1. Matikan/isolasi Server 1 setelah bukti siklus terakhir disimpan. Ini mencegah dua server menerima penulisan bersamaan.
2. Pada Server 2, nyalakan database, MinIO, dan backup tool:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml up -d db minio backup
docker compose -f docker-compose.yml -f docker-compose.standby.yml ps
```

3. Pulihkan snapshot terbaru **di Server 2 saja**. Perintah ini mengganti database `telemed` lokal Server 2:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml exec -e FAILOVER_CONFIRM=YES backup /scripts/failover_restore.sh
```

4. Jalankan aplikasi pada Server 2:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml up -d backend frontend edge
docker compose -f docker-compose.yml -f docker-compose.standby.yml ps
```

5. Buka `http://IP_SERVER_2:8080`, login, lalu validasi data uji terakhir dan lampiran chat. Bandingkan data dengan catatan Server 1. Catat waktu outage, waktu layanan pulih, timestamp dump yang direstore, dan baris/objek yang hilang bila ada. Hasil uji ini adalah **DR restore manual dengan snapshot berkala**; jangan sebut synchronous replication atau zero data loss.

## Kembali ke mode normal

Untuk menghentikan loop demo dan kembali ke backup berkala normal, jalankan dari Server 1:

```powershell
docker compose -f docker-compose.yml -f docker-compose.dev.yml -f docker-compose.cluster-demo.yml up -d --force-recreate backup
```

Jangan hapus volume database atau backup sebagai bagian dari prosedur ini.
