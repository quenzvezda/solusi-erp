#!/usr/bin/env bash
# Uji image dengan pembatasan yang sama seperti di production: bukan root, root
# filesystem read-only, tanpa capability, dan memori dibatasi. Service
# storage dari docker-compose.yml harus sudah berjalan di localhost:9000.
#   image-smoke.sh <image>
set -euo pipefail
IMAGE=${1:?image}
APP=erp-smoke DB=erp-smoke-db URL=http://localhost:8080 PASSWORD=smoke-test
JAR="$(mktemp)"

cleanup() {
  status=$?
  if [ "$status" -ne 0 ]; then docker logs --tail 80 "$APP" 2>&1 || true; fi
  docker rm -f -v "$APP" "$DB" >/dev/null 2>&1 || true
  docker volume rm "$APP-logs" >/dev/null 2>&1 || true
  rm -f "$JAR"
}
trap cleanup EXIT

start_app() {
  docker run -d --name "$APP" --network host \
    --read-only --tmpfs /tmp:size=256m --volume "$APP-logs:/app/logs" \
    --cap-drop ALL --security-opt no-new-privileges --memory 1536m --cpus 2 \
    -e DB_URL=jdbc:mariadb://127.0.0.1:3306/erp -e DB_USERNAME=erp -e DB_PASSWORD="$PASSWORD" \
    -e MINIO_ENDPOINT=http://localhost:9000 \
    -e SERVER_SERVLET_SESSION_COOKIE_SECURE=false \
    "$IMAGE" >/dev/null
  local start=$SECONDS
  until [ "$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$URL/login")" = 200 ]; do
    [ "$(docker inspect -f '{{.State.Running}}' "$APP")" = true ] || { echo "Aplikasi berhenti saat start"; return 1; }
    ((SECONDS - start < 180)) || { echo "Aplikasi belum siap setelah 180 detik"; return 1; }
    sleep 1
  done
  echo "$1: siap dalam $((SECONDS - start)) detik"
}

docker run -d --name "$DB" -p 127.0.0.1:3306:3306 \
  -e MARIADB_DATABASE=erp -e MARIADB_USER=erp -e MARIADB_PASSWORD="$PASSWORD" \
  -e MARIADB_RANDOM_ROOT_PASSWORD=1 mariadb:10.11 >/dev/null
for i in {1..60}; do
  docker exec "$DB" healthcheck.sh --connect --innodb_initialized >/dev/null 2>&1 && break
  [ "$i" -lt 60 ] || { echo "MariaDB gagal start"; exit 1; }
  sleep 1
done

start_app "Database kosong"
sql() { docker exec "$DB" mariadb -N -uerp -p"$PASSWORD" erp -e "$1"; }
expected=$(find src/main/resources/db/migration -name 'V*.sql' | wc -l)
applied=$(sql "SELECT COUNT(*) FROM flyway_schema_history WHERE success = 1 AND type = 'SQL'")
[ "$applied" -eq "$expected" ] || { echo "Migrasi: $applied dari $expected"; exit 1; }
echo "Migrasi: $applied"

csrf=$(curl -fsS -c "$JAR" "$URL/login" | grep -oE 'name="_csrf"[^>]*value="[^"]+"' | head -1 | sed -E 's/.*value="([^"]+)"/\1/')
[ -n "$csrf" ] || { echo "Halaman login tanpa token CSRF"; exit 1; }
target=$(curl -fsS -o /dev/null -w '%{redirect_url}' -b "$JAR" -c "$JAR" \
  --data-urlencode "username=admin" --data-urlencode "password=admin123" --data-urlencode "_csrf=$csrf" "$URL/login")
case "$target" in
  "" | *error*) echo "Login gagal: '$target'"; exit 1 ;;
esac
echo "Login: $target"

docker exec "$APP" test -s /app/logs/erp.log
[ "$(docker exec "$APP" id -u)" = 10001 ]
docker stats --no-stream --format 'Memori: {{.MemUsage}}' "$APP"

docker stop -t 30 "$APP" >/dev/null
docker rm "$APP" >/dev/null
start_app "Database terisi"
[ "$(sql "SELECT COUNT(*) FROM flyway_schema_history WHERE success = 0")" = 0 ]
echo "Image lolos"
