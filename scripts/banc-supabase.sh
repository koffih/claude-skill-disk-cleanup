#!/bin/bash
# Banc d'essai Supabase et plafonds permanents, dans un Docker-dans-Docker JETABLE :
#
#   ./banc-supabase.sh            depuis un poste qui a Docker (lance le banc)
#
# Le banc ne touche jamais le Docker de l'hote : tout tourne dans un conteneur
# docker:dind privilegie, supprime a la fin. Il verifie, sur une fausse base
# Supabase (image etiquetee supabase/postgres) :
#  - detection automatique de Logflare, et refus d'une base qui n'est pas Supabase ;
#  - essai qui n'efface rien, LOGFLARE_CONTENEUR=non qui coupe ;
#  - retention reglable (30 jours puis 7) ;
#  - grosse table : copie, TRUNCATE, reinsertion ; petite table : DELETE ;
#  - plafond WAL auto a 1GB, puis checkpoint qui coupe un creneau au-dela ;
#  - troncature d'un journal de conteneur, redemarrage du lecteur (vector) et
#    de lui seul ;
#  - daemon.json : ecrit s'il manque, fusionne s'il existe, laisse si autre pilote ;
#  - journald : SystemMaxUse pose une fois, jamais par-dessus un reglage existant.
# Sortie : nombre d'echecs.
set -u
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ "${1:-}" != interieur ]; then
  nom="banc-nettoyage-$$"
  docker run -d --privileged --name "$nom" docker:dind >/dev/null || exit 2
  trap 'docker rm -f "$nom" >/dev/null 2>&1' EXIT
  docker exec "$nom" sh -c 'apk add -q bash coreutils findutils util-linux procps python3 grep sed >/dev/null' || exit 2
  docker cp "$ICI/." "$nom:/ref" >/dev/null
  docker exec "$nom" bash /ref/banc-supabase.sh interieur
  exit $?
fi

# ---------------------------------------------------------------- interieur
echc=0
ok()  { echo "OK    $*"; }
ko()  { echo "ECHEC $*"; echc=$((echc+1)); }
for i in $(seq 60); do docker info >/dev/null 2>&1 && break; sleep 1; done
docker pull -q postgres:17-alpine >/dev/null && docker pull -q busybox >/dev/null || { echo "images introuvables"; exit 2; }
docker tag postgres:17-alpine supabase/postgres:banc
docker tag busybox banc/vector:banc

pg() { docker run -d --name "$1" -e POSTGRES_USER=supabase_admin -e POSTGRES_PASSWORD=banc "$2" \
  -c wal_level=logical -c max_wal_size=64MB -c min_wal_size=32MB >/dev/null; }
pg supabase-db supabase/postgres:banc
pg faux-db postgres:17-alpine
for c in supabase-db faux-db; do
  for i in $(seq 60); do docker exec "$c" pg_isready -U supabase_admin >/dev/null 2>&1 && break; sleep 1; done
  sleep 2
  docker exec "$c" psql -U supabase_admin -qc "create database _supabase" >/dev/null
done
sql() { docker exec -i "$1" psql -U supabase_admin -d _supabase -v ON_ERROR_STOP=1 -tAq; }
remplir() { # conteneur
  sql "$1" <<'SQL'
create schema _analytics;
create table _analytics.log_events_gros (id bigint, body text, "timestamp" timestamp);
create table _analytics.log_events_petit (id bigint, body text, "timestamp" timestamp);
insert into _analytics.log_events_gros select g, repeat('x',200), now() - interval '40 days' from generate_series(1,250000) g;
insert into _analytics.log_events_gros select g, repeat('x',200), now() - interval '1 day' from generate_series(1,20000) g;
insert into _analytics.log_events_petit select g, 'vieux', now() - interval '40 days' from generate_series(1,1000) g;
insert into _analytics.log_events_petit select g, 'mi', now() - interval '20 days' from generate_series(1,500) g;
insert into _analytics.log_events_petit select g, 'neuf', now() - interval '1 day' from generate_series(1,100) g;
SQL
}
remplir supabase-db; remplir faux-db
compte() { echo "select count(*) from _analytics.$2" | sql "$1"; }

# Conteneurs : un bavard (journal a tronquer), un lecteur de journaux, une appli.
docker run -d --name bavard busybox sh -c 'i=0; while [ $i -lt 30000 ]; do echo "ligne de journal bavarde numero $i ................................................"; i=$((i+1)); done; sleep 3600' >/dev/null
docker run -d --name supabase-vector banc/vector:banc sleep 3600 >/dev/null
docker run -d --name appli busybox sleep 3600 >/dev/null
sleep 4
debut() { docker inspect -f '{{.State.StartedAt}}' "$1"; }
V0=$(debut supabase-vector); A0=$(debut appli)

# systemd simule : dossier temoin et systemctl factice.
mkdir -p /run/systemd/system /etc/systemd
printf '#!/bin/sh\necho "$@" >> /tmp/systemctl.log\n' > /usr/local/bin/systemctl; chmod +x /usr/local/bin/systemctl
printf '[Journal]\n#SystemMaxUse=\n' > /etc/systemd/journald.conf

S=/ref/nettoyage-disque.sh
J=/var/log/nettoyage-disque.log
printf 'DOCKER_LOG_MAX_MO=1\nUTILISATEURS_CACHES=root\n' > /tmp/base.conf

echo "--- 1. essai : rien ne doit changer"
NETTOYAGE_CONF=/tmp/base.conf bash $S essai > /tmp/essai.txt 2>&1
grep -q "logflare : base _supabase trouvee dans supabase-db" /tmp/essai.txt && ok "essai : Logflare detecte dans supabase-db" || ko "essai : detection"
grep -q "trouvee dans faux-db" /tmp/essai.txt && ko "essai : faux-db pris pour Supabase" || ok "essai : faux-db ignore (image non Supabase)"
grep -q "log_events_gros : 250000 lignes a supprimer (copie, TRUNCATE" /tmp/essai.txt && ok "essai : grosse table annoncee par copie" || ko "essai : annonce grosse table"
grep -q "docker restart supabase-vector" /tmp/essai.txt && ok "essai : redemarrage du lecteur annonce" || ko "essai : redemarrage non annonce"
grep -q "plafond permanent des journaux Docker" /tmp/essai.txt && ok "essai : daemon.json annonce" || ko "essai : daemon.json non annonce"
grep -q "plafond permanent du journal systemd" /tmp/essai.txt && ok "essai : journald annonce" || ko "essai : journald non annonce"
[ "$(compte supabase-db log_events_gros)" = 270000 ] && ok "essai : grosse table intacte" || ko "essai : grosse table modifiee"
[ ! -e /etc/docker/daemon.json ] && ok "essai : daemon.json non ecrit" || ko "essai : daemon.json ecrit"
[ ! -e /etc/systemd/journald.conf.d/nettoyage-disque.conf ] && ok "essai : journald non ecrit" || ko "essai : journald ecrit"
[ "$(debut supabase-vector)" = "$V0" ] && ok "essai : lecteur non redemarre" || ko "essai : lecteur redemarre"

echo "--- 2. LOGFLARE_CONTENEUR=non : module coupe"
printf 'LOGFLARE_CONTENEUR=non\nDOCKER_LOG_OPTS_PERMANENT=0\nJOURNALD_PERMANENT=""\nLECTEURS_JOURNAUX_MOTIF=""\nDOCKER_LOG_MAX_MO=1000\n' > /tmp/non.conf
NETTOYAGE_CONF=/tmp/non.conf bash $S complet
[ "$(compte supabase-db log_events_petit)" = 1600 ] && ok "non : rien efface" || ko "non : des lignes effacees"

echo "--- 3. retention 30 jours"
printf 'LOGFLARE_JOURS=30\nDOCKER_LOG_OPTS_PERMANENT=0\nJOURNALD_PERMANENT=""\nLECTEURS_JOURNAUX_MOTIF=""\nDOCKER_LOG_MAX_MO=1000\nWAL_SLOT_PLAFOND=""\n' > /tmp/trente.conf
NETTOYAGE_CONF=/tmp/trente.conf bash $S complet
[ "$(compte supabase-db log_events_petit)" = 600 ] && ok "30 j : 40 j effaces, 20 j gardes" || ko "30 j : $(compte supabase-db log_events_petit) lignes au lieu de 600"

echo "--- 4. passage reel par defaut (7 jours, auto)"
docker exec supabase-db psql -U supabase_admin -d postgres -qAtc "select pg_create_logical_replication_slot('cainophile_banc','pgoutput')" >/dev/null
NETTOYAGE_CONF=/tmp/base.conf bash $S complet
[ "$(compte supabase-db log_events_gros)" = 20000 ] && ok "grosse table : 20000 lignes recentes gardees" || ko "grosse table : $(compte supabase-db log_events_gros)"
tail -60 $J | grep -q "log_events_gros : 250000 lignes supprimees par copie et TRUNCATE, 20000 gardees" && ok "grosse table : passee par copie et TRUNCATE" || ko "grosse table : methode"
[ "$(compte supabase-db log_events_petit)" = 100 ] && ok "petite table : 100 lignes recentes gardees" || ko "petite table : $(compte supabase-db log_events_petit)"
[ "$(compte faux-db log_events_petit)" = 1600 ] && [ "$(compte faux-db log_events_gros)" = 270000 ] && ok "faux-db intacte" || ko "faux-db touchee"
w=$(docker exec supabase-db psql -U supabase_admin -d postgres -tAc "show max_slot_wal_keep_size")
[ "$w" = 1GB ] && ok "plafond WAL auto : 1GB" || ko "plafond WAL : $w"
taille=$(stat -c %s "$(docker inspect -f '{{.LogPath}}' bavard)")
[ "$taille" -lt 1048576 ] && ok "journal du bavard tronque ($taille octets)" || ko "journal du bavard : $taille octets"
[ "$(debut supabase-vector)" != "$V0" ] && ok "lecteur de journaux redemarre" || ko "lecteur non redemarre"
[ "$(debut appli)" = "$A0" ] && ok "appli non redemarree" || ko "appli redemarree"
python3 -c "import json;d=json.load(open('/etc/docker/daemon.json'));assert d['log-opts']=={'max-size':'50m','max-file':'3'}" && ok "daemon.json ecrit avec log-opts" || ko "daemon.json"
dockerd --validate --config-file /etc/docker/daemon.json >/dev/null 2>&1 && ok "daemon.json valide" || ko "daemon.json invalide"
grep -q '^SystemMaxUse=500M' /etc/systemd/journald.conf.d/nettoyage-disque.conf 2>/dev/null && ok "journald : SystemMaxUse=500M pose" || ko "journald : non pose"
grep -q "restart systemd-journald" /tmp/systemctl.log && ok "journald redemarre" || ko "journald non redemarre"
grep -q "ANOMALIE" <(tail -60 $J) && ko "anomalie inattendue : $(tail -60 $J | grep ANOMALIE)" || ok "aucune anomalie"

echo "--- 5. second passage : rien a reposer, rien a redemarrer"
V1=$(debut supabase-vector); : > /tmp/systemctl.log; cp -p /etc/docker/daemon.json /tmp/dj1
NETTOYAGE_CONF=/tmp/base.conf bash $S complet
[ "$(debut supabase-vector)" = "$V1" ] && ok "sans troncature, lecteur laisse tranquille" || ko "lecteur redemarre sans raison"
[ ! -s /tmp/systemctl.log ] && ok "journald non reecrit" || ko "journald reecrit"
cmp -s /etc/docker/daemon.json /tmp/dj1 && ok "daemon.json non reecrit" || ko "daemon.json reecrit"

echo "--- 6. creneau WAL au-dela du plafond : checkpoint"
docker exec supabase-db psql -U supabase_admin -d postgres -qc "create table bourre as select g, md5(g::text) m from generate_series(1,1500000) g" -c "drop table bourre" >/dev/null
avant=$(docker exec supabase-db psql -U supabase_admin -d postgres -tAc "select pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)::bigint/1048576 from pg_replication_slots where slot_name='cainophile_banc'")
printf 'WAL_SLOT_PLAFOND=64MB\nDOCKER_LOG_MAX_MO=1000\n' > /tmp/wal.conf
NETTOYAGE_CONF=/tmp/wal.conf bash $S complet
etat=$(docker exec supabase-db psql -U supabase_admin -d postgres -tAc "select wal_status from pg_replication_slots where slot_name='cainophile_banc'")
tail -30 $J | grep -q "checkpoint provoque : un creneau retenait" && ok "checkpoint provoque (creneau a ${avant} Mo)" || ko "pas de checkpoint (creneau a ${avant} Mo)"
[ "$etat" = lost ] && ok "creneau coupe par Postgres (wal_status=lost)" || ko "creneau : $etat"

echo "--- 7. daemon.json existant : fusion, et autre pilote laisse"
printf '{\n  "debug": false\n}\n' > /etc/docker/daemon.json
NETTOYAGE_CONF=/tmp/wal.conf bash $S complet
python3 -c "import json;d=json.load(open('/etc/docker/daemon.json'));assert d['debug'] is False and d['log-opts']['max-size']=='50m'" && ok "fusion : reglage existant garde, log-opts ajoute" || ko "fusion"
grep -q debug /etc/docker/daemon.json.avant-nettoyage-disque && ok "copie de l'ancien daemon.json gardee" || ko "copie absente"
printf '{"log-driver": "journald"}\n' > /etc/docker/daemon.json; cp /etc/docker/daemon.json /tmp/dj2
NETTOYAGE_CONF=/tmp/wal.conf bash $S complet
cmp -s /etc/docker/daemon.json /tmp/dj2 && ok "autre pilote de journaux : daemon.json laisse" || ko "pilote journald modifie"

echo "--- 8. journald deja regle par l'administrateur : jamais par-dessus"
rm -f /etc/systemd/journald.conf.d/nettoyage-disque.conf; printf '[Journal]\nSystemMaxUse=2G\n' > /etc/systemd/journald.conf
NETTOYAGE_CONF=/tmp/wal.conf bash $S complet
[ ! -e /etc/systemd/journald.conf.d/nettoyage-disque.conf ] && ok "journald : reglage existant respecte" || ko "journald : pose par-dessus"

echo "=== $echc echec(s)"
exit $((echc > 0))
