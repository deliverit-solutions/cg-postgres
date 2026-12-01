# Obraz PostgreSQL 18 + PostGIS 3.x z sortowaniem C.UTF-8.
# Binaria PostgreSQL i PostGIS pochodzą z pakietów Debiana/PGDG, bez modyfikacji (patrz NOTICE).
FROM postgres:18-trixie

# C.UTF-8: baza tworzona przez initdb sortuje w porządku bajtowym ('Z' < 'a').
ENV LANG=C.UTF-8

LABEL org.opencontainers.image.source="https://github.com/deliverit-solutions/cg-postgres" \
      org.opencontainers.image.description="PostgreSQL 18 + PostGIS 3.x (LANG=C.UTF-8)" \
      org.opencontainers.image.licenses="PostgreSQL AND GPL-2.0-or-later"

# Wersji pakietu celowo NIE przypinamy: cotygodniowa przebudowa ma łapać poprawki Debiana/PGDG.
# Strażnikiem jest test/smoke.sh — sprawdza, że minor PostGIS zgadza się z tagiem obrazu.
RUN apt-get update \
    && apt-get install --no-install-recommends -y \
        postgresql-18-postgis-3 \
        postgresql-18-postgis-3-scripts \
    && rm -rf /var/lib/apt/lists/*

# Celowo BEZ skryptu w /docker-entrypoint-initdb.d: obraz dostarcza rozszerzenie, ale go nie tworzy.
# CREATE EXTENSION postgis wykonuje ten, kto zakłada schemat bazy.
