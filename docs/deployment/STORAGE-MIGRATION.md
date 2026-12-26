# Memindahkan storage production dari MinIO ke Versity Gateway

> Status: rencana, belum dijalankan. Setiap tahap di server memerlukan persetujuan pemilik.

Proyek open source MinIO sudah diarsipkan dan tidak lagi menerbitkan binary maupun image. Penggantinya [Versity Gateway](https://github.com/versity/versitygw), server S3 yang menyimpan objek sebagai file biasa. Data yang dipindahkan adalah gambar tanda tangan di bucket `approval-signatures`.

Alamat, port, dan kredensial storage tidak berubah. Karena itu Secret ERP, manifest k3s, dan Nginx juga tidak berubah, ERP tidak perlu di-restart, dan presigned URL yang sudah dibuat tetap berlaku.

## Syarat sebelum mulai

- Perpindahan ERP ke k3s sudah selesai dan stabil. Jangan menggabungkan dua perubahan ini.
- Data MinIO sudah disalin ke luar server.
- Binary MinIO tetap disimpan. Tidak ada sumber resmi untuk mengunduhnya lagi, dan jalan kembali membutuhkannya.

Semua perintah di bawah dijalankan di shell root pada host storage. `<...>` diganti dengan nilai di server.

## 1. Pasang di port sementara

MinIO tetap melayani ERP selama tahap ini.

```bash
cd "$(mktemp -d)"
V=1.12.0; F=versitygw_${V}_linux_$(dpkg --print-architecture).deb
U=https://github.com/versity/versitygw/releases/download/v$V
curl -fsSLO $U/$F && curl -fsSLO $U/checksums.txt
grep " $F\$" checksums.txt | sha256sum -c - && dpkg -i $F
apt-get install -y rclone file

useradd --system --no-create-home --shell /usr/sbin/nologin erp-storage
install -m 600 /dev/null /etc/erp-storage.env
```

Ambil kredensial dari Secret ERP, karena nilai itulah yang harus diterima server baru. Perintah ini tidak menampilkannya.

```bash
nilai() { k3s kubectl -n <namespace> get secret <secret ERP> -o jsonpath="{.data.$1}" | base64 -d; }
U="$(nilai MINIO_ROOT_USER)"; P="$(nilai MINIO_ROOT_PASSWORD)"
case "$U$P" in *\'*) echo "Ada tanda kutip tunggal; tulis file ini lewat editor" ;; esac
[ -n "$U" ] && [ -n "$P" ] && cat > /etc/erp-storage.env <<EOF
ROOT_ACCESS_KEY_ID='$U'
ROOT_SECRET_ACCESS_KEY='$P'
VGW_PORT=127.0.0.1:9100
VGW_HEALTH=/health
EOF
unset U P
```

Buat `/etc/systemd/system/erp-storage.service`:

```ini
[Unit]
Description=ERP object storage (Versity Gateway)
After=network-online.target
Wants=network-online.target

[Service]
User=erp-storage
Group=erp-storage
EnvironmentFile=/etc/erp-storage.env
StateDirectory=erp-storage
StateDirectoryMode=0750
ExecStart=/usr/bin/versitygw posix /var/lib/erp-storage
Restart=always
RestartSec=5
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

```bash
systemctl daemon-reload && systemctl start erp-storage && sleep 2
curl -i http://127.0.0.1:9100/health   # 200 OK
```

## 2. Salin dan bandingkan

```bash
. /etc/erp-storage.env
for R in LAMA BARU; do
  export RCLONE_CONFIG_${R}_TYPE=s3 \
    RCLONE_CONFIG_${R}_ACCESS_KEY_ID="$ROOT_ACCESS_KEY_ID" \
    RCLONE_CONFIG_${R}_SECRET_ACCESS_KEY="$ROOT_SECRET_ACCESS_KEY"
done
unset ROOT_ACCESS_KEY_ID ROOT_SECRET_ACCESS_KEY
export RCLONE_CONFIG_LAMA_PROVIDER=Minio RCLONE_CONFIG_LAMA_ENDPOINT=http://127.0.0.1:9000
export RCLONE_CONFIG_BARU_PROVIDER=Other RCLONE_CONFIG_BARU_ENDPOINT=http://127.0.0.1:9100
B=approval-signatures

rclone copy lama:$B baru:$B
rclone check lama:$B baru:$B --download   # wajib "0 differences found"
```

`--download` membandingkan isi setiap file, bukan hanya ukuran atau ETag.

Periksa juga dari sisi database, karena setiap baris `appr_signatures` harus punya gambar:

```bash
cek_db() {
  mariadb -N <database> -e "SELECT storage_key FROM appr_signatures" | while read -r k; do
    [ "$(file -b --mime-type "/var/lib/erp-storage/$B/$k")" = image/png ] || echo "BERMASALAH: $k"
  done
}
cek_db   # tidak boleh ada keluaran
```

Kalau ada kunci yang bermasalah, cek apakah gambarnya memang sudah tidak ada di MinIO: `rclone lsf "lama:$B/<storage_key>"`. Catat dan putuskan dulu sebelum lanjut.

**Berhenti di sini kalau ada perbedaan.** ERP belum tersentuh.

## 3. Tukar

Pilih waktu saat tidak ada yang memproses approval. Storage mati beberapa detik, dan tanda tangan yang dikirim tepat saat itu gagal disimpan.

```bash
ss -ltnp | grep minio    # catat alamat API yang dipakai MinIO; "*:9000" ditulis ":9000"
mariadb -N <database> -e "SELECT COUNT(*), MAX(id) FROM appr_signatures"

rclone copy lama:$B baru:$B && rclone check lama:$B baru:$B --download

sed -i 's/^VGW_PORT=.*/VGW_PORT=<alamat API MinIO tadi>/' /etc/erp-storage.env
systemctl disable --now minio && systemctl restart erp-storage && systemctl enable erp-storage

mariadb -N <database> -e "SELECT COUNT(*), MAX(id) FROM appr_signatures"
```

Kalau hasil query sebelum dan sesudah berbeda, ada tanda tangan yang masuk di tengah proses. Jalankan `cek_db`; kalau ada gambar yang hilang, lakukan [jalan kembali](#jalan-kembali), lalu ulangi tahap ini.

ERP tidak perlu di-restart.

## 4. Verifikasi

- [ ] `cek_db` tidak menampilkan apa pun.
- [ ] Halaman monitoring ERP menampilkan storage dalam keadaan sehat.
- [ ] Tanda tangan **lama** tampil di halaman detail approval. Buka semuanya kalau jumlahnya sedikit; kalau banyak, paling sedikit yang paling lama, yang terbaru, dan satu di tengah.
- [ ] Approval **baru** bisa ditandatangani, dan gambarnya tampil.
- [ ] URL gambar yang signature-nya diubah satu karakter ditolak dengan 403. Pakai `curl`; proxy di depan server bisa menolak klien lain dengan 403 juga, sehingga hasilnya menyesatkan.
- [ ] Storage kembali jalan setelah `systemctl restart erp-storage`.

## 5. Backup file tanda tangan

Backup database saja tidak cukup, karena database hanya menyimpan lokasi gambar. Tambahkan folder storage ke backup harian, dan kirim ke luar server bersama dump database.

Tipe file disimpan sebagai extended attribute. `tar` biasa tidak menyalinnya, sehingga setelah dipulihkan gambar bisa dikirim sebagai `text/plain`.

```bash
# Backup
tar --xattrs --xattrs-include='user.*' -czf signatures.tar.gz -C /var/lib/erp-storage approval-signatures

# Pulihkan, saat erp-storage berhenti
tar --xattrs --xattrs-include='user.*' -xpzf signatures.tar.gz -C /var/lib/erp-storage
```

Jalankan backup satu kali, pulihkan ke folder lain, lalu periksa hasilnya dengan `getfattr -d <file>`. Pemindahan belum selesai sebelum pemulihan ini berhasil.

## Jalan kembali

Data MinIO tidak diubah sama sekali, jadi jalan kembali cukup menukar service. Tanda tangan yang dibuat setelah penukaran harus ikut disalin balik.

```bash
systemctl disable --now erp-storage
systemctl reset-failed minio   # hapus batas start setelah restart beruntun; pesan "not loaded" boleh diabaikan
systemctl enable --now minio

# Variabel dari tahap 2 harus ada di shell ini
rclone copy /var/lib/erp-storage/$B lama:$B --exclude '.sgwtmp/**' --ignore-existing
```

Setelah itu ulangi pemeriksaan tanda tangan lama dan baru di tahap 4.

Lakukan jalan kembali kalau ada tanda tangan yang tidak tampil dan penyebabnya tidak ditemukan dalam 15 menit.

## Bersih-bersih

Setelah 30 hari tanpa masalah, dan setelah backup baru pernah dipulihkan dengan sukses, data dan binary MinIO boleh dihapus. Penghapusan ini menutup jalan kembali, jadi perlu persetujuan tersendiri.

Versi Versity Gateway perlu diperbarui rutin. Pantau [advisory keamanannya](https://github.com/versity/versitygw/security/advisories), dan samakan versinya dengan `docker-compose.yml` supaya CI menguji versi yang dipakai production.

## Yang sudah dilatih

Latihan memakai data buatan, MinIO dengan versi yang sama seperti production, dan kelas storage ERP yang asli:

| Yang diuji | Hasil |
|---|---|
| Salin dan bandingkan isi | 31 file, 0 perbedaan |
| Tukar server saat klien ERP tetap hidup | 1,4 detik; semua gambar terbaca lewat Nginx tanpa restart |
| Presigned URL yang dibuat sebelum penukaran | Tetap berlaku |
| Jalan kembali, termasuk file yang dibuat setelah penukaran | 32 dari 32 file utuh |
| Unit systemd dan paket `.deb` di Ubuntu 24.04 (amd64) | Berjalan sebagai user `erp-storage` |
| Pulihkan backup dengan `--xattrs` | Isi dan tipe file sama |

Versity Gateway juga berjalan di runner ARM64 pada CI. Belum dilatih: langkah-langkah ini di server production dan pemeriksaan ke database-nya.
