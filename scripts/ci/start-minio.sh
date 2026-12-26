#!/usr/bin/env bash
# Jalankan MinIO di port 9000 untuk test CI.
#
# Image Docker dan binary resmi MinIO sudah ditarik dari peredaran, jadi server
# dibangun dari source. Commit ini adalah RELEASE.2025-09-07T16-13-09Z, versi yang
# dipakai production; checksum source diverifikasi Go lewat sum.golang.org.
set -euo pipefail
COMMIT=07c3a429bfed433e49018cb0f78a52145d4bedeb
BIN_DIR="${MINIO_BIN_DIR:-$HOME/.cache/erp-minio}/$COMMIT"
DATA_DIR="$(mktemp -d)"
LOG="$DATA_DIR/server.log"

if [ ! -x "$BIN_DIR/minio" ]; then
  echo "Membangun MinIO dari commit $COMMIT"
  GOBIN="$BIN_DIR" CGO_ENABLED=0 go install -trimpath -ldflags="-s -w" "github.com/minio/minio@$COMMIT"
fi

MINIO_ROOT_USER=minioadmin MINIO_ROOT_PASSWORD=minioadmin \
  nohup "$BIN_DIR/minio" server "$DATA_DIR/data" --address :9000 >"$LOG" 2>&1 &

for i in {1..30}; do
  if curl -fsS http://localhost:9000/minio/health/live >/dev/null 2>&1; then
    echo "MinIO siap setelah ${i} detik"
    exit 0
  fi
  sleep 1
done
echo "MinIO gagal start"
cat "$LOG"
exit 1
