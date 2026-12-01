# cg-postgres

Obraz Dockera **PostgreSQL 18 + PostGIS 3.x** z sortowaniem `C.UTF-8`, na platformy `linux/amd64` i `linux/arm64`.
Budowany z oficjalnego `postgres:18-trixie` plus pakiety `postgresql-18-postgis-3` z repozytorium PGDG
(bez modyfikacji, patrz `NOTICE`).

```
ghcr.io/deliverit-solutions/cg-postgres
```

## Co jest w obrazie

- PostgreSQL 18 z oficjalnego obrazu `postgres:18-trixie` (Debian trixie) — ten sam entrypoint i te same zmienne
  środowiskowe (`POSTGRES_PASSWORD`, `POSTGRES_DB`, …).
- Pakiety `postgresql-18-postgis-3` i `postgresql-18-postgis-3-scripts` z PGDG: rozszerzenie `postgis` jest
  dostępne, ale **nie jest tworzone** (patrz niżej).
- `ENV LANG=C.UTF-8` — baza zakładana przez `initdb` ma `datcollate = C.UTF-8`.

## Tagi

| Tag | Znaczenie | Kiedy używać |
|---|---|---|
| `18-3.7` | tag **ruchomy** — ostatnia przebudowa (co tydzień) | praca lokalna, gdy zależy Ci na bieżących poprawkach |
| `18-3.7-RRRRMMDD` | tag **niezmienny** — data budowy w UTC | CI i wszędzie tam, gdzie wynik ma być powtarzalny |

W `18-<minor>` liczba po myślniku to minor PostGIS. Jest on w tagu, bo ma wynikać z zawartości obrazu —
pilnuje tego test dymny (patrz niżej). Tam, gdzie liczy się powtarzalność, przypinaj **tag z datą** i podbijaj
go świadomie.

**Tag z datą powstaje raz.** Na jedną datę UTC przypada jeden tag `18-3.7-RRRRMMDD`: pierwsza publikacja danego
dnia wygrywa, a kolejna tego samego dnia aktualizuje wyłącznie tag ruchomy (workflow zostawia komunikat
`::notice::`, że tagu datowanego nie ruszył). Poprawka wypchnięta tego samego dnia dostanie więc tag datowany
dopiero następnego dnia — przy kolejnym zaplanowanym albo ręcznym uruchomieniu workflow w innym dniu UTC.

## Wersja PostGIS

Obraz ma ten minor PostGIS, który w danej chwili dostarcza PGDG dla PostgreSQL 18 (dziś **3.7.x**); starszych
minorów w repozytorium PGDG nie ma. Wersja pakietu nie jest przypięta, więc poprawki (3.7.x) wchodzą
z cotygodniową przebudową, a zmianę minora zatrzymuje test dymny (patrz „Zmiana minora PostGIS").

## Dlaczego `LANG=C.UTF-8`

Obraz ustawia `ENV LANG=C.UTF-8`, więc `initdb` tworzy bazę z `datcollate = C.UTF-8`: sortowanie w porządku
bajtowym (`'Z' < 'a'`), bez reguł językowych. Domyślne `en_US.UTF-8` obrazu bazowego daje inną kolejność wyników
(`ORDER BY`, indeksy tekstowe). Test dymny sprawdza `datcollate`, `'Z' < 'a'` i `lower('Ł')`.

## Rozszerzenie NIE jest tworzone w obrazie

W obrazie nie ma skryptu w `docker-entrypoint-initdb.d`. Pakiety PostGIS są zainstalowane (rozszerzenie jest
„dostępne"), ale `CREATE EXTENSION postgis` wykonuje ten, kto zakłada schemat bazy — na przykład migracja
aplikacji. Dzięki temu świeża baza przechodzi tę samą ścieżkę co każda inna, w której rozszerzenie trzeba
włączyć jawnie.

```sql
CREATE EXTENSION postgis;
SELECT postgis_lib_version();
```

## Budowa i test lokalny

```bash
# obraz dla platformy hosta (np. arm64 na Macu), z dwoma tagami; --no-cache --pull jak w CI
D=$(date -u +%Y%m%d)
docker build --no-cache --pull \
  -t ghcr.io/deliverit-solutions/cg-postgres:18-3.7 \
  -t ghcr.io/deliverit-solutions/cg-postgres:18-3.7-$D .

# test dymny: <obraz> [minor_postgis] [platforma]
test/smoke.sh ghcr.io/deliverit-solutions/cg-postgres:18-3.7
test/smoke.sh ghcr.io/deliverit-solutions/cg-postgres:18-3.7 3.7 linux/arm64

# odwołanie przez digest nie ma tagu, więc minor jest obowiązkowy
test/smoke.sh ghcr.io/deliverit-solutions/cg-postgres@sha256:<digest> 3.7
```

Gdy nie podasz minora, skrypt wyprowadza go z tagu (`18-3.7` i `18-3.7-RRRRMMDD` dają `3.7`); dla `obraz@sha256:…`
brak minora to błąd użycia (kod 2). Test uruchamia kontener bez publikowania portów (asercje przez
`docker exec … psql`), sprząta po sobie i kończy się kodem != 0 przy pierwszej nieudanej asercji.
Gotowości serwera czeka do limitu 180 s (zmienna `SMOKE_READY_TIMEOUT`, w sekundach); jeśli kontener zakończy
działanie wcześniej, test przerywa się od razu i pokazuje logi. Sprawdza: `pg_isready -h 127.0.0.1`,
`CREATE EXTENSION postgis`, że `postgis_lib_version()` zaczyna się od oczekiwanego minora,
`datcollate = 'C.UTF-8'`, `'Z' < 'a'`, `lower('Ł') = 'ł'` oraz `CREATE EXTENSION btree_gist`.

## CI i publikacja

Workflow `.github/workflows/build.yml` (wyzwalacze: push na `main`, pull request, cron w poniedziałek 04:17 UTC,
ręczne uruchomienie). Obie platformy budują się **natywnie**, bez QEMU: `linux/amd64` na `ubuntu-24.04`,
`linux/arm64` na `ubuntu-24.04-arm`. Obraz budowany jest zawsze od zera (`no-cache` + `pull`), bez cache'u
warstw — dzięki temu cotygodniowa przebudowa naprawdę pobiera poprawki Debiana/PGDG i wykrywa zmianę minora.

- **Pull request (i uruchomienia spoza `main`):** budowa z `load`, test dymny, **nic nie jest publikowane**;
  job ma wyłącznie `contents: read` (bez zapisu do pakietów).
- **Push, cron i ręczne uruchomienie na `main`:** każda platforma jest budowana, wypychana **po samym digeście**
  (bez tagu), pobierana z powrotem po digeście i testowana (`test/smoke.sh obraz@sha256:… $POSTGIS_MINOR`).
  Dopiero gdy obie platformy przejdą smoke, job `publish` nadaje tagi poleceniem `docker buildx imagetools create`
  na tych samych digestach, więc tagi dostają dokładnie te bajty, które przeszły test. Na koniec **sprawdza**
  (asercja, nie podgląd), że indeks zawiera `linux/amd64` i `linux/arm64`.
- Tag ruchomy `18-<minor>` jest nadawany za każdym razem, tag datowany `18-<minor>-RRRRMMDD` — raz na dzień UTC
  (patrz „Tagi").
- Minor PostGIS jest w jednym miejscu: zmienna `POSTGIS_MINOR` na górze pliku workflow.

Wersja pakietu PostGIS **nie jest przypięta** w `Dockerfile` — strażnikiem jest asercja minora w smoke.
Dependabot (`.github/dependabot.yml`, tygodniowo) pilnuje obrazu bazowego (bez podbić majora `postgres` —
zmiana prefiksu `18-` to świadoma decyzja) i wersji akcji (przypiętych do pełnych SHA z komentarzem wersji).

### Cron wyłączony po 60 dniach bez aktywności

GitHub **automatycznie wyłącza zaplanowane workflow** w repozytorium bez aktywności przez 60 dni (w zakładce
Actions pojawia się wtedy baner o wyłączeniu). Cotygodniowa przebudowa zatrzymuje się wtedy po cichu. Włącz ją
ponownie: GitHub → **Actions** → workflow `build` → **Enable workflow**, albo `gh workflow enable build`; potem
uruchom `gh workflow run build` (lub „Run workflow"), żeby od razu mieć świeży obraz. Aktywność w repo (np. merge
PR-a Dependabota) zeruje licznik, więc zwykle wystarcza regularnie przeglądać PR-y Dependabota.

## Zmiana minora PostGIS

Gdy PGDG przejdzie na inny minor (np. 3.8), cotygodniowa przebudowa **zawiedzie na smoke** i nic nie zostanie
opublikowane (stare tagi zostają). Co zrobić:

1. W `.github/workflows/build.yml` zmień `POSTGIS_MINOR` (np. `"3.8"`) i zmerge'uj do `main` — powstaną nowe
   tagi `18-3.8` i `18-3.8-RRRRMMDD`.
2. Zaktualizuj ten README (tagi, sekcja „Wersja PostGIS").
3. Tam, gdzie obraz jest przypięty tagiem z datą, podbij tag i uruchom testy.

Stary tag `18-3.7-RRRRMMDD` pozostaje dostępny, więc nic, co go przypina, nie psuje się do czasu podbicia.

## Widoczność pakietu GHCR

Pakiet utworzony przez workflow powstaje jako prywatny. Publicznym robi się go ręcznie:

1. GitHub → organizacja `deliverit-solutions` → **Packages** → `cg-postgres` → **Package settings**.
2. **Danger Zone → Change visibility → Public**.
3. Sprawdź anonimowy pull (bez `docker login ghcr.io`):
   `docker pull ghcr.io/deliverit-solutions/cg-postgres:18-3.7`.

Runnery arm64 `ubuntu-24.04-arm` są darmowe tylko w repozytoriach publicznych.

## Licencje

Patrz `NOTICE`: PostgreSQL (PostgreSQL License) i PostGIS (GPL-2.0-or-later) są redystrybuowane w postaci
niezmienionych pakietów Debiana/PGDG.
