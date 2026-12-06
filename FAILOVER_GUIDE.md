# Panduan failover manual TeleMed (dua laptop)

## Model yang disediakan

- Mode biasa tetap satu laptop dan memakai `docker-compose.yml`; tidak perlu host kedua.
- Mode DR menambahkan satu laptop standby yang menerima dump PostgreSQL terenkripsi dan salinan objek MinIO dari primary.
- Failover **manual**, bukan otomatis. Operator memastikan primary sudah dihentikan/terisolasi (fencing), merestore standby, lalu mengarahkan pengguna ke alamat standby.
- Dump PostgreSQL dibuat tiap 6 jam. Mengirimnya tiap 5 menit tidak mengubah umur snapshot; target RPO database sekitar 6 jam ditambah waktu pembuatan/pengiriman dump, jika semua job berhasil. Mirror objek MinIO dijalankan tiap 5 menit; ukur umur sinkronisasi terakhir yang sukses untuk mengetahui kehilangan objek aktual.
- Target awal untuk failover manual lintas-host adalah RTO ≤ 30 menit; ukur mulai dari outage sampai aplikasi di standby lolos validasi. RPO database dihitung dari waktu dump terverifikasi terakhir, bukan dari frekuensi job sync.

`mc mirror` menyalin objek saat ini. Ini bukan replikasi bucket penuh: version history, kebijakan bucket, dan pengaturan identitas MinIO tidak dipulihkan. Salinan ini juga bukan arsip immutable; overwrite yang rusak dapat ikut tersalin. Lihat dokumentasi [mc mirror](https://docs.min.io/aistor/reference/cli/mc-mirror/).

## Siapkan host standby satu kali

1. Clone/pull repository yang sama di laptop kedua, salin `.env` dan `secrets/backup_key.txt` melalui cara privat. Kunci harus sama dengan primary agar dump bisa didekripsi. Jangan commit kedua file tersebut. Pada `.env` standby, kosongkan `DR_STANDBY_ENDPOINT=` agar daemon standby tidak mengirim backup kembali ke primary saat dipromosikan.
2. Pastikan `MINIO_ACCESS_KEY` dan `MINIO_SECRET_KEY` di `.env` standby sama dengan `DR_STANDBY_ACCESS_KEY` dan `DR_STANDBY_SECRET_KEY` pada primary. Gunakan kredensial kuat untuk demo di LAN.
3. Di `.env` standby, set `DR_STANDBY_BIND_IP` ke alamat interface LAN laptop standby (bukan `0.0.0.0` bila bisa dihindari). Izinkan TCP 19000 dari alamat primary saja pada firewall.
4. Jalankan MinIO penerima saja:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml up -d minio
```

5. Catat IP LAN standby, misalnya `192.168.1.50`. Port 19000 adalah endpoint S3 penerima; console tidak perlu dibuka ke LAN. Jangan port-forward port ini ke internet; batasi firewall ke IP primary. Endpoint contoh memakai HTTP untuk lab jaringan privat, jadi gunakan VPN atau TLS bila melewati jaringan yang tidak sepenuhnya dipercaya.

## Aktifkan pengiriman dari primary

Di `.env` primary, isi `DR_STANDBY_ENDPOINT` dengan `http://IP_STANDBY:19000`, serta samakan access key, secret key, dan bucket dengan `.env` standby. Kemudian rebuild/aktifkan backup daemon:

```powershell
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --build backup
```

Job mengirim dump terenkripsi terbaru dan objek bucket aplikasi ke MinIO standby setiap lima menit. Pantau tanpa menampilkan `.env` atau secret:

```powershell
docker compose logs --tail 100 backup
```

Untuk mengisi snapshot pertama tanpa menunggu jadwal enam jam:

```powershell
docker compose exec backup /scripts/dump_logis.sh
docker compose exec backup /scripts/sync_standby.sh
```

## Saat primary gagal: promosi standby

1. Pastikan primary benar-benar mati atau terisolasi dari pengguna dan jaringan aplikasi. Jangan jalankan dua primary yang menerima penulisan bersamaan.
2. Pada standby, nyalakan database, storage, dan backup service:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml up -d db minio backup
```

3. Periksa bahwa service sehat. Lalu jalankan restore **hanya pada standby**. Skrip akan mengganti database `telemed` standby dari dump terakhir dan memirror objek chat; database yang ada pada standby akan dihapus terlebih dahulu.

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml exec -e FAILOVER_CONFIRM=YES backup /scripts/failover_restore.sh
```

4. Jika restore sukses, jalankan aplikasi di standby:

```powershell
docker compose -f docker-compose.yml -f docker-compose.standby.yml up -d --build backend frontend
```

5. Akses `http://IP_STANDBY:8080`, validasi login, konsultasi/rekam medis, dan gambar chat. Catat waktu mulai outage, waktu layanan pulih, waktu snapshot dump, serta objek/data yang hilang. RTO/RPO adalah hasil pengukuran drill, bukan angka yang dijamin konfigurasi.

## Catatan beban dan kapasitas

Mode default autoscaler membatasi backend ke dua replika untuk laptop 8 GB. Pengujian mengikuti target praktikum 10, 100, 500, dan 1000 VU. Generator dapat dijalankan pada laptop berbeda dari host aplikasi agar konsumsi sumber daya keduanya tidak saling mengganggu. Contoh:

```powershell
.\run_stress.ps1 -BaseUrl http://IP_HOST_APLIKASI:8080 -Levels 10,100,500,1000 -Hold 1m
```

Ekspos aplikasi ke jaringan hanya pada LAN tepercaya dan atur firewall.
