# Spesifikasi Arsitektur TeleMed

## Tujuan

TeleMed adalah aplikasi telemedis dan rekam medis elektronik untuk pasien, dokter, dan admin. Dokter menerbitkan resep sebagai bagian dari rekam medis; pasien membaca resepnya di portal. Aplikasi tidak memiliki akun apoteker atau modul stok farmasi. Frontend menyediakan alur UI berbasis peran; backend FastAPI menyediakan autentikasi, API, audit log, serta integrasi PostgreSQL dan penyimpanan file.

## Komponen dan alur

```text
Browser :8080 -> frontend (Nginx + React SPA)
                    | /api/* -> backend (FastAPI :8000)
                    | /files/chat/* -> Nginx Edge Cache -> MinIO (S3 API :9000)
                    |                    ^
                    |                    | URL signature validation
                    | /api/chat/* -> backend (FastAPI)
                                      |       |
                                      v       v
                                  PostgreSQL  MinIO
backup -> PostgreSQL; arsip WAL -> volume wal_archive
```

Mode normal menjalankan service pada satu host melalui jaringan Docker Compose `telemed_net`. Backend FastAPI stateless dapat direplikasi di belakang Nginx. PostgreSQL, MinIO, dan Nginx masing-masing tetap satu instance pada host tersebut. PostgreSQL tidak dipublikasikan ke host di Compose utama; profile pengembangan memetakannya ke `127.0.0.1:5433`.

Mode DR opsional menggunakan host standby terpisah. Backup job primary mengirim dump PostgreSQL terenkripsi dan mirror objek MinIO ke S3 API MinIO standby. Saat primary gagal, operator mengisolasi primary, menjalankan restore database dan objek pada standby, lalu menaikkan backend/frontend. Ini adalah failover manual tanpa quorum, fencing otomatis, atau replikasi database sinkron. Detail dan batasannya ada di [Panduan Failover](FAILOVER_GUIDE.md).

## Tanggung jawab layanan

| Layanan | Tanggung jawab | Persistensi / akses |
|---|---|---|
| frontend | Build dan sajikan React; reverse proxy API dan gambar chat | Port 8080 |
| backend | REST API, JWT/RBAC, audit, pesan chat, metadata DB, akses MinIO | Stateless; bisa direplikasi |
| db | PostgreSQL 16, data klinis, WAL archive | `pgdata`, `wal_archive` |
| backup | Dump logis, base backup, off-site encryption, retensi, mirror objek MinIO dan pengiriman standby opsional | `backups`, `./offsite`, Docker secret |
| minio | Penyimpanan objek gambar chat; mode standby menerima salinan objek dan dump terenkripsi | `minio_data`; UI/API loopback di mode dev, port LAN 19000 hanya pada mode standby |

## Ketersediaan, keamanan, dan pemulihan

- Healthcheck digunakan untuk menunggu dependensi database/backend siap.
- Nginx memakai DNS internal Docker untuk menemukan replika backend.
- Backend memvalidasi JWT dan role untuk endpoint terproteksi; kredensial dan key deployment harus diganti dari nilai demo.
- Pesan chat dan metadata gambar terikat pada konsultasi di PostgreSQL. Hanya pasien pemilik konsultasi dan dokter yang ditugaskan dapat membaca/mengirim chat melalui API.
- URL gambar CDN `/files/chat/{key}` memakai tanda tangan HMAC berumur satu jam yang divalidasi backend lewat Nginx `auth_request`; cache tetap memeriksa tanda tangan pada setiap request. Port S3 MinIO tidak dipublikasikan ke host di Compose utama.
- Backup PostgreSQL dan target RTO/RPO dijelaskan di [recovery/DRP_RECOVERY_PLAN.md](recovery/DRP_RECOVERY_PLAN.md).

## Batasan rancangan praktikum

Mode normal tetap satu host sehingga replikasi backend membantu kapasitas dan toleransi kegagalan container backend, bukan kegagalan host. Cache CDN Nginx bersifat lokal pada instance frontend. Host standby adalah opsi untuk latihan pemulihan lintas host; operator harus mempromosikannya manual. `./offsite` pada primary sendiri bukan salinan lintas host. RTO/RPO harus dilaporkan berdasarkan hasil eksperimen, bukan hanya target dokumen.
