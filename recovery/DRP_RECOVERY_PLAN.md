# Disaster Recovery Plan (DRP) — TeleMed

## Tujuan dan cakupan

DRP praktikum memiliki dua prosedur. Restore drill database terisolasi pada satu laptop memvalidasi backup tanpa mengganggu data demo. Prosedur failover lintas-host opsional mengirim dump terenkripsi dan objek MinIO ke laptop standby; saat primary gagal, operator melakukan promosi manual.

Hasil drill yang sudah tercatat sebelumnya adalah **full-database restore ke database uji pada host yang sama**. Drill tersebut bukan uji server/host mati atau failover. Konfigurasi failover lintas-host baru dianggap terbukti setelah mengikuti [Panduan Failover](../FAILOVER_GUIDE.md), melakukan restore pada laptop kedua, dan mencatat durasi serta kehilangan data aktual. Tidak ada klaim bahwa aplikasi otomatis berpindah host.

## Arsitektur dan penyimpanan

| Komponen | Fungsi | Batas perlindungan |
|---|---|---|
| Volume Docker `pgdata` | Menjaga data saat container PostgreSQL diganti/restart | Tidak melindungi dari kerusakan host/disk yang sama |
| `pg_dump -Fc` di `/backups/dump` | Backup logis database tiap 6 jam dan backup manual | RPO terjadwal mengikuti dump terakhir yang dapat direstore |
| `pg_basebackup` di `/backups/base` | Backup fisik harian | Belum digunakan dalam prosedur restore praktikum |
| Arsip WAL di volume `wal_archive` | Menyimpan segmen WAL PostgreSQL | Arsip WAL tersedia, tetapi restore PITR dari base + WAL belum diuji |
| Salinan terenkripsi di `./offsite` | Salinan file dump/base/WAL, AES-256-CBC | Folder berada di host primary yang sama; sendiri tidak tahan kehilangan host |
| Mirror MinIO pada volume `backups` | Salinan objek saat ini dari bucket aplikasi | Lokal di primary; bukan salinan versioning/policy/identity MinIO |
| MinIO host standby (opsional) | Dump DB terenkripsi terbaru dan objek yang dimirror | Lintas-host pada LAN; hanya tersedia jika endpoint, jaringan, key, dan job sinkronisasi sehat |

Jadwal yang dikonfigurasi: dump logis tiap 6 jam, base backup harian, sinkronisasi objek dan pengiriman ke standby tiap 5 menit, retensi lokal 7 hari, retensi salinan folder 30 hari, dan pemeriksaan integritas harian. Sinkronisasi tiap lima menit tidak menjadikan snapshot dump lebih baru; umur snapshot database tetap mengikuti dump enam jam. RPO objek 5 menit adalah target konfigurasi yang harus dibuktikan dengan mengukur waktu sync aktual. `./offsite` sendiri adalah salinan tambahan pada host yang sama, bukan pemenuhan 3-2-1 lintas lokasi.

## Target dan cara menyatakan hasil

| Ukuran | Target praktikum | Interpretasi |
|---|---:|---|
| RTO failover lintas-host | Target awal ≤ 30 menit (manual) | Ukur sejak primary dinyatakan gagal sampai aplikasi standby dapat dipakai dan validasi selesai. Belum terbukti sebelum drill di host kedua. |
| RTO restore drill lokal | Target ≤ 5 menit | Hanya mengukur restore dan validasi database uji pada host yang sama; tidak mewakili pemulihan seluruh layanan. |
| RPO database | Target sekitar 6 jam ditambah durasi dump/sinkronisasi | Berdasarkan jadwal dump, bukan jaminan. Jika job gagal, RPO bertambah; verifikasi umur dump terenkripsi terakhir di standby. |
| Objek MinIO | Sinkronisasi dijadwalkan tiap 5 menit | Target interval job, bukan jaminan; hitung kehilangan berdasarkan waktu sinkronisasi terakhir yang sukses saat drill. |
| RPO latihan restore | 0 perubahan relatif terhadap dump yang baru dibuat | Berlaku hanya karena dump latihan dibuat segera sebelum restore drill; bukan RPO produksi dan bukan bukti PITR. |

`archive_timeout=60s` bukan bukti RPO 60 detik. RPO sekecil itu hanya boleh diklaim setelah pemulihan dari base backup dan seluruh rangkaian WAL diuji sampai target waktu.

## Skenario DR yang diuji

**Skenario:** database sumber dianggap mengalami kehilangan total; tim harus membangun ulang database dari backup. Untuk mencegah risiko pada data demo aktif, kehilangan disimulasikan dengan membuat database pemulihan kosong yang terisolasi, lalu merestore seluruh dump ke sana. Skrip membandingkan seluruh nama tabel publik dan jumlah baris setiap tabel antara sumber saat snapshot dan hasil restore.

**Batas simulasi:** database sumber tetap hidup dan tidak dihapus; API/frontend tidak dibuat mati. Karena itu, laporan menyebutnya uji pemulihan database penuh ke database pemulihan terisolasi, bukan uji kehilangan host atau outage seluruh sistem.

## Prosedur menjalankan DR restore drill

1. Jalankan Docker Compose dan tunggu service `db` serta `backup` aktif/healthy.
2. Pastikan tidak ada perubahan data aplikasi selama latihan, agar perbandingan jumlah baris merepresentasikan isi snapshot.
3. Dari PowerShell pada root repository, jalankan `./dr_test.ps1`.
4. Skrip meminta container `backup` membuat `pg_dump -Fc` ke `/backups/dump`, memeriksa arsip, lalu membuat database uji kosong.
5. Skrip merestore seluruh dump menggunakan `pg_restore`, membandingkan seluruh tabel dan jumlah baris, mengukur durasi restore+validasi, lalu menghapus database uji.
6. Simpan output terminal dan screenshot. Jalankan `docker compose ... ps` setelahnya untuk membuktikan service tetap berjalan.

Untuk mempertahankan database hasil restore agar diperiksa di pgAdmin, jalankan:

```powershell
$env:DR_TEST_KEEP_DB = '1'
.\dr_test.ps1
Remove-Item Env:DR_TEST_KEEP_DB
```

Database pemulihan akan bernama `telemed_dr_restore_<timestamp>`. Hapus database latihan tersebut secara manual setelah dokumentasi selesai; jangan hapus `telemed` atau volume `pgdata`.

## Kriteria sukses dan bukti laporan

- Dump penuh berhasil dibuat dan lolos pemeriksaan daftar arsip `pg_restore --list`.
- Restore ke database uji selesai tanpa error.
- Seluruh tabel publik dan jumlah baris sama dengan snapshot sumber.
- Durasi restore+validasi aktual tercatat dan dibandingkan dengan target RTO 300 detik.
- Waktu dump tercatat; RPO latihan dilabeli relatif terhadap dump latihan. RPO terjadwal dilaporkan terpisah.
- Screenshot: service Compose sehat, log pembuatan dump, tahap restore, hasil validasi, durasi/RTO, dan (opsional) database hasil restore di pgAdmin.

Backup otomatis dijalankan oleh cron. Restore dan promosi host standby dipicu operator secara manual; sistem tidak mendeteksi bencana, memutus primary, atau mengalihkan alamat pengguna sendiri. Untuk simulasi host mati gunakan prosedur [Panduan Failover](../FAILOVER_GUIDE.md), lalu ukur RTO dari outage sampai validasi aplikasi di standby. Jangan klaim RTO/RPO tercapai sebelum drill lintas-host berhasil. Dump database pada konfigurasi ini berjarak enam jam, sehingga target konservatif database adalah RPO hingga enam jam; mirror objek memiliki target lima menit jika sinkronisasi sukses.
