# Production di k3s

Production berjalan sebagai satu Pod di k3s. MariaDB dan MinIO tetap di host. Manifest cluster ada di repo GitOps yang terpisah; repo ini hanya menghasilkan image dan mencatat versinya.

## Dari merge sampai jalan

1. Push ke `main` menjalankan semua test, termasuk E2E smoke.
2. Job `publish-image` membangun image ARM64, mengujinya dengan pembatasan production, lalu mengirimnya ke `ghcr.io/quenzvezda/solusi-erp`.
3. Job `deploy-production` menulis digest image ke `image.yaml` di branch `deploy/production`.
4. Flux di cluster membaca branch itu setiap menit dan mengganti Pod.
5. Sebelum versi baru start, database didump. Kalau dump gagal, versi baru tidak dijalankan.
6. Versi yang tidak siap diganti kembali dengan image sebelumnya. Hasilnya dikirim ke Discord.

CI hijau berarti versi baru sudah tercatat, bukan berarti sudah sehat.

CI tidak punya akses ke server maupun repo GitOps. Branch `deploy/production` hanya berisi `image.yaml` dan tidak boleh di-merge ke `main`.

Setiap deploy menghentikan Pod lama sebelum Pod baru start, jadi aplikasi mati sebentar dan semua pengguna harus login ulang.

## Rollback tidak mengembalikan database

Flyway berjalan saat aplikasi start. Rollback otomatis hanya mengganti image, sehingga versi lama berjalan di atas skema yang sudah dimigrasi.

| Kejadian | Setelah rollback |
|---|---|
| Migrasi selesai, lalu aplikasi gagal | Versi lama berjalan, karena Flyway mengabaikan migrasi yang lebih baru. Versi perbaikan bisa langsung di-deploy |
| Migrasi berhenti di tengah | Versi lama tetap berjalan, tetapi sebagian perubahan skema sudah masuk karena MariaDB tidak membatalkan DDL. Versi perbaikan ditolak Flyway sampai database dipulihkan dari dump |

Pada kedua kejadian, versi lama hanya aman kalau migrasinya sebatas menambah tabel atau kolom.

Karena itu, tulis migrasi yang tetap bisa dipakai versi sebelumnya. Untuk menghapus atau mengganti nama kolom, pakai dua rilis: rilis pertama berhenti memakainya, rilis kedua menghapusnya.

## Image

- Berjalan sebagai uid 10001 dengan root filesystem read-only. Hanya `/app/logs` dan `/tmp` yang bisa ditulis.
- Heap Java paling banyak separuh limit memori container (`-XX:MaxRAMPercentage=50`).
- Konfigurasi lewat environment variable yang sama dengan [.env.example](../../.env.example).

Coba di komputer lokal:

```bash
docker compose --env-file .env.example up -d --wait storage
docker build -t solusi-erp:local .
bash scripts/ci/image-smoke.sh solusi-erp:local   # Linux; memakai port 8080 dan 3306
```

## Object storage

CI memakai Versity Gateway dari service `storage` di [docker-compose.yml](../../docker-compose.yml), sama seperti di komputer developer. Production masih memakai MinIO sampai [rencana pemindahannya](STORAGE-MIGRATION.md) dijalankan. Keduanya diakses lewat API S3 dan environment variable `MINIO_*` yang sama.
