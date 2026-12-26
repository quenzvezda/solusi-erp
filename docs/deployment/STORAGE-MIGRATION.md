# Memindahkan storage production dari MinIO ke Versity Gateway

> Status: rencana, belum dijalankan. Setiap tahap di server memerlukan persetujuan pemilik.

Proyek open source MinIO sudah diarsipkan dan tidak lagi menerbitkan binary maupun image. Penggantinya [Versity Gateway](https://github.com/versity/versitygw), server S3 yang menyimpan objek sebagai file biasa. Data yang dipindahkan adalah gambar tanda tangan di bucket `approval-signatures`.

Alamat dan port storage tidak berubah, jadi Nginx, NetworkPolicy, dan manifest k3s tetap sama. Yang berubah hanya kredensial: server baru memakai kredensial baru, sehingga Secret ERP diganti dan Pod di-restart. Akibatnya, semua pengguna harus login ulang, dan presigned URL yang sudah dibuat tidak berlaku lagi. Halaman approval membuat URL baru setiap kali dibuka.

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

Buat kredensial baru langsung di server. Jangan memakai ulang kredensial MinIO, dan jangan menampilkan nilainya.

```bash
cat > /etc/erp-storage.env <<EOF
ROOT_ACCESS_KEY_ID=erp$(openssl rand -hex 8)
ROOT_SECRET_ACCESS_KEY=$(openssl rand -hex 32)
VGW_PORT=127.0.0.1:9100
VGW_HEALTH=/health
EOF
```

Simpan kredensial MinIO sekarang untuk menyalin data dan untuk jalan kembali:

```bash
install -m 600 /dev/null /root/minio-lama.env
read -rp 'Access key MinIO: ' U; read -rsp 'Secret key MinIO: ' P; echo
printf 'ROOT_ACCESS_KEY_ID=%q\nROOT_SECRET_ACCESS_KEY=%q\n' "$U" "$P" > /root/minio-lama.env; unset U P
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
systemctl daemon-reload && systemctl start erp-storage
curl -i http://127.0.0.1:9100/health   # 200 OK
```

## 2. Salin dan bandingkan

```bash
remote() {   # remote <LAMA|BARU> <file kredensial>
  . "$2"
  export RCLONE_CONFIG_$1_TYPE=s3 \
    RCLONE_CONFIG_$1_ACCESS_KEY_ID="$ROOT_ACCESS_KEY_ID" \
    RCLONE_CONFIG_$1_SECRET_ACCESS_KEY="$ROOT_SECRET_ACCESS_KEY"
  unset ROOT_ACCESS_KEY_ID ROOT_SECRET_ACCESS_KEY VGW_PORT VGW_HEALTH
}
remote LAMA /root/minio-lama.env
remote BARU /etc/erp-storage.env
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

Pilih waktu saat ERP tidak dipakai. ERP mati sebentar karena Pod di-restart, dan tanda tangan yang dikirim di antara penukaran dan restart gagal disimpan.

Siapkan dua fungsi ini di shell yang sama:

```bash
ganti_secret() {   # ganti_secret <file kredensial>
  ( . "$1"; printf 'stringData:\n  MINIO_ROOT_USER: "%s"\n  MINIO_ROOT_PASSWORD: "%s"\n' \
      "$ROOT_ACCESS_KEY_ID" "$ROOT_SECRET_ACCESS_KEY" ) |
    k3s kubectl -n <namespace> patch secret <secret ERP> --patch-file /dev/stdin
}
restart_erp() {
  k3s kubectl -n <namespace> delete pod -l <label ERP>
  k3s kubectl -n <namespace> rollout status deployment/<deployment ERP> --timeout=5m
}
```

Lalu tukar:

```bash
ss -ltnp | grep minio    # catat alamat API yang dipakai MinIO; "*:9000" ditulis ":9000"
mariadb -N <database> -e "SELECT COUNT(*), MAX(id) FROM appr_signatures"

rclone copy lama:$B baru:$B && rclone check lama:$B baru:$B --download

sed -i 's/^VGW_PORT=.*/VGW_PORT=<alamat API MinIO tadi>/' /etc/erp-storage.env
systemctl disable --now minio && systemctl restart erp-storage && systemctl enable erp-storage
ganti_secret /etc/erp-storage.env && restart_erp

mariadb -N <database> -e "SELECT COUNT(*), MAX(id) FROM appr_signatures"
```

ERP memeriksa bucket saat start. Kalau kredensialnya salah, Pod tidak akan siap; lakukan [jalan kembali](#jalan-kembali).

Kalau hasil query sebelum dan sesudah berbeda, ada tanda tangan yang masuk di tengah proses. Jalankan `cek_db`; kalau ada gambar yang hilang, lakukan jalan kembali, lalu ulangi tahap ini.

## 4. Verifikasi

- [ ] `cek_db` tidak menampilkan apa pun.
- [ ] Halaman monitoring ERP menampilkan storage dalam keadaan sehat.
- [ ] Tanda tangan **lama** tampil di halaman detail approval. Buka paling sedikit tiga: yang paling lama, yang terbaru, dan satu di tengah.
- [ ] Approval **baru** bisa ditandatangani, dan gambarnya tampil.
- [ ] Kredensial MinIO lama ditolak oleh server baru.
- [ ] URL gambar yang signature-nya diubah satu karakter ditolak dengan 403.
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

Data MinIO tidak diubah sama sekali, jadi jalan kembali cukup menukar service dan kredensial. Tanda tangan yang dibuat setelah penukaran harus ikut disalin balik.

```bash
systemctl disable --now erp-storage && systemctl enable --now minio

# Fungsi dan variabel dari tahap 2 dan 3 harus ada di shell ini
rclone copy /var/lib/erp-storage/$B lama:$B --exclude '.sgwtmp/**' --ignore-existing
ganti_secret /root/minio-lama.env && restart_erp
```

Setelah itu ulangi pemeriksaan tanda tangan lama dan baru di tahap 4.

Lakukan jalan kembali kalau ada tanda tangan yang tidak tampil dan penyebabnya tidak ditemukan dalam 15 menit.

## Bersih-bersih

Setelah 30 hari tanpa masalah, dan setelah backup baru pernah dipulihkan dengan sukses, data dan binary MinIO serta `/root/minio-lama.env` boleh dihapus. Penghapusan ini menutup jalan kembali, jadi perlu persetujuan tersendiri.

Versi Versity Gateway perlu diperbarui rutin. Pantau [advisory keamanannya](https://github.com/versity/versitygw/security/advisories), dan samakan versinya dengan `docker-compose.yml` supaya CI menguji versi yang dipakai production.

## Yang sudah dilatih

Latihan memakai data buatan, MinIO dengan versi yang sama seperti production, dan kelas storage ERP yang asli:

| Yang diuji | Hasil |
|---|---|
| Salin dan bandingkan isi | 31 file, 0 perbedaan |
| Tukar server | 1,4 detik |
| Klien ERP start ulang dengan kredensial baru | 31 dari 31 gambar terbaca, juga lewat Nginx |
| Kredensial dan presigned URL lama | Ditolak |
| Jalan kembali, termasuk file yang dibuat setelah penukaran | 32 dari 32 file utuh |
| Unit systemd dan paket `.deb` di Ubuntu 24.04 (amd64) | Berjalan sebagai user `erp-storage` |
| Pulihkan backup dengan `--xattrs` | Isi dan tipe file sama |

Belum dilatih: server ARM64, penggantian Secret dan restart Pod di k3s, dan pemeriksaan ke database production.
