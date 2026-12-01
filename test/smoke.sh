#!/usr/bin/env bash
# Test dymny obrazu cg-postgres.
# Użycie: test/smoke.sh <obraz> [minor_postgis] [platforma]
#   test/smoke.sh ghcr.io/deliverit-solutions/cg-postgres:18-3.7
#   test/smoke.sh cg-postgres:test 3.7 linux/amd64
#   test/smoke.sh ghcr.io/deliverit-solutions/cg-postgres@sha256:<digest> 3.7
# Oczekiwany minor PostGIS to drugi argument; gdy go brak, jest wyprowadzany z tagu obrazu
# w formie 18-<minor> lub 18-<minor>-RRRRMMDD (np. 18-3.7 -> 3.7). Tag niepasujący do wzorca
# bez jawnego minora to błąd — minor w tagu ma wynikać z zawartości obrazu.
# Odwołanie przez digest (obraz@sha256:…) nie ma tagu, więc minor jest wtedy OBOWIĄZKOWY.
# Bez publikowania portów: asercje idą przez `docker exec ... psql`.
# Zmienne: SMOKE_READY_TIMEOUT — limit oczekiwania na gotowość serwera w sekundach (domyślnie 180).
set -euo pipefail

usage() {
  echo "Użycie: $0 <obraz> [minor_postgis] [platforma]" >&2
  echo "  Dla odwołania przez digest (obraz@sha256:…) minor PostGIS jest obowiązkowy." >&2
  exit 2
}

if [[ $# -lt 1 || $# -gt 3 ]]; then
  usage
fi

IMAGE="$1"
EXPECTED_MINOR="${2:-}"
PLATFORM="${3:-}"
READY_TIMEOUT="${SMOKE_READY_TIMEOUT:-180}"

if [[ ! "$READY_TIMEOUT" =~ ^[0-9]+$ ]]; then
  echo "BŁĄD: SMOKE_READY_TIMEOUT musi być liczbą sekund, jest '$READY_TIMEOUT'" >&2
  exit 2
fi

if [[ -z "$EXPECTED_MINOR" ]]; then
  if [[ "$IMAGE" == *@sha256:* ]]; then
    echo "BŁĄD: odwołanie przez digest ('$IMAGE') nie ma tagu — podaj minor PostGIS jako drugi argument" >&2
    usage
  fi
  tag="${IMAGE##*/}"   # cg-postgres:18-3.7-20261201
  tag="${tag#*:}"      # 18-3.7-20261201 (bez tagu zostaje cała nazwa, nie pasuje do wzorca)
  if [[ "$tag" =~ ^18-([0-9]+\.[0-9]+)(-[0-9]{8})?$ ]]; then
    EXPECTED_MINOR="${BASH_REMATCH[1]}"
  else
    echo "BŁĄD: nie da się wyprowadzić minora PostGIS z tagu '$tag' (oczekiwano 18-<minor>[-RRRRMMDD]); podaj go jako drugi argument" >&2
    usage
  fi
fi

NAME="cg-postgres-smoke-$$-${RANDOM}"

cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

fail() {
  echo "BŁĄD: $*" >&2
  echo "--- logi kontenera (ostatnie 40 linii) ---" >&2
  docker logs --tail 40 "$NAME" >&2 || true
  exit 1
}

platform_args=()
if [[ -n "$PLATFORM" ]]; then
  platform_args=(--platform "$PLATFORM")
fi

echo "Start kontenera z obrazu $IMAGE${PLATFORM:+ ($PLATFORM)}, oczekiwany PostGIS $EXPECTED_MINOR.x"
docker run -d --name "$NAME" ${platform_args[@]+"${platform_args[@]}"} \
  -e POSTGRES_PASSWORD=smoke -e POSTGRES_DB=smoke "$IMAGE" >/dev/null \
  || { echo "BŁĄD: nie udało się uruchomić kontenera z obrazu $IMAGE" >&2; exit 1; }

# Oficjalny entrypoint startuje najpierw tymczasowy serwer initdb, który NIE nasłuchuje na TCP
# (tylko gniazdo unix), więc odpowiedź pg_isready -h 127.0.0.1 oznacza serwer docelowy.
# Czekamy do upływu limitu (SECONDS), a przy każdym obrocie sprawdzamy, że kontener nadal działa.
start=$SECONDS
while true; do
  running="$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)"
  if [[ "$running" != "true" ]]; then
    fail "kontener zakończył działanie przed gotowością serwera (po $((SECONDS - start)) s)"
  fi
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -U postgres -d smoke >/dev/null 2>&1; then
    break
  fi
  if (( SECONDS - start >= READY_TIMEOUT )); then
    fail "serwer PostgreSQL nie zgłosił gotowości w ${READY_TIMEOUT} s (upłynęło $((SECONDS - start)) s; pg_isready -h 127.0.0.1)"
  fi
  sleep 1
done
echo "OK  pg_isready -h 127.0.0.1 (po $((SECONDS - start)) s)"

# sql <zapytanie> -> wynik (bez wyrównania) albo kod != 0
sql() {
  docker exec -e PGPASSWORD=smoke "$NAME" \
    psql -h 127.0.0.1 -U postgres -d smoke -v ON_ERROR_STOP=1 -X -At -c "$1"
}

assert_eq() { # opis, zapytanie, oczekiwana wartość
  local desc="$1" query="$2" expected="$3" actual
  actual="$(sql "$query")" || fail "$desc: zapytanie zakończyło się błędem ($query)"
  [[ "$actual" == "$expected" ]] || fail "$desc: oczekiwano '$expected', jest '$actual' ($query)"
  echo "OK  $desc = $actual"
}

sql "CREATE EXTENSION postgis" >/dev/null || fail "CREATE EXTENSION postgis nie przeszło"
echo "OK  CREATE EXTENSION postgis"

version="$(sql "SELECT postgis_lib_version()")" || fail "postgis_lib_version() zakończyło się błędem"
[[ "$version" == "$EXPECTED_MINOR".* ]] \
  || fail "postgis_lib_version() powinno zaczynać się od $EXPECTED_MINOR., jest '$version' — PGDG zmieniło minor PostGIS? Podbij POSTGIS_MINOR w build.yml i tag obrazu (README)"
echo "OK  postgis_lib_version() = $version (minor $EXPECTED_MINOR)"

assert_eq "datcollate bazy" \
  "SELECT datcollate FROM pg_database WHERE datname = current_database()" "C.UTF-8"
assert_eq "sortowanie bajtowe 'Z' < 'a'" "SELECT 'Z' < 'a'" "t"
assert_eq "lower('Ł') = 'ł'" "SELECT lower('Ł')" "ł"

sql "CREATE EXTENSION btree_gist" >/dev/null || fail "CREATE EXTENSION btree_gist nie przeszło"
echo "OK  CREATE EXTENSION btree_gist"

echo "Test dymny zakończony powodzeniem: $IMAGE${PLATFORM:+ ($PLATFORM)}"
