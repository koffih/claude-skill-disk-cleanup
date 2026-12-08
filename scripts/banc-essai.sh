#!/bin/bash
# Banc d'essai du nettoyage, a lancer dans un conteneur JETABLE, jamais sur un serveur :
#
#   docker run --rm --cap-add SYS_PTRACE -v <reference>:/ref:ro ubuntu:24.04 bash /ref/banc-essai.sh
#   (SYS_PTRACE : root la possede sur un vrai serveur. Sans elle, le banc verifie
#   qu'aucune copie de depot n'est retiree.)
#   (non-regression root : monter aussi l'ancienne version, -v <ancien.sh>:/banc/ancien.sh:ro)
#
# Pose un compte dev, des caches dont une entree est utilisee par un processus vivant,
# des donnees, un navigateur installe, un lien vers un dossier a proteger, une crontab
# existante, puis installe en --utilisateur, passe en complet et en hebdomadaire, et
# verifie ce qui DOIT partir comme ce qui DOIT survivre. Sortie : nombre d'echecs.
set -u
echc=0
ok()  { echo "OK    $*"; }
ko()  { echo "ECHEC $*"; echc=$((echc+1)); }
existe()  { [ -e "$1" ] && ok "survit : $1" || ko "a disparu : $1"; }
disparu() { [ -e "$1" ] && ko "toujours la : $1" || ok "supprime : $1"; }

apt-get update -qq >/dev/null 2>&1; apt-get install -y -qq cron procps util-linux git e2fsprogs >/dev/null 2>&1
useradd -m -s /bin/bash dev
H=/home/dev
vieux() { touch -d '40 days ago' "$@"; }
su dev -c '
H=$HOME
mkdir -p $H/.npm/_npx/vivant/node_modules $H/.npm/_npx/mort/node_modules $H/.npm/_logs
mkdir -p $H/.cache/uv/archive-v0/vivant $H/.cache/uv/archive-v0/mort $H/.cache/uv/autre
mkdir -p $H/.cache/ms-playwright/chromium $H/.local/share/uv/tools/x $H/donnees $H/precieux
for d in .npm/_npx/vivant .npm/_npx/mort .cache/uv/archive-v0/vivant .cache/uv/archive-v0/mort .cache/uv/autre; do
  head -c 6000000 /dev/zero > $H/$d/gros.bin; done
echo garde > $H/precieux/a-garder.txt; echo base > $H/donnees/base.db; echo nav > $H/.cache/ms-playwright/chromium/chrome
ln -s $H/precieux $H/.cache/uv/autre/lien-vers-precieux
echo vieux > $H/.npm/_logs/ancien.log; echo neuf > $H/.npm/_logs/recent.log
mkdir -p $H/.cursor-server/bin/linux-x64/v1 $H/.cursor-server/bin/linux-x64/v2
mkdir -p $H/.npm/_cacache/content-v2; echo c > $H/.npm/_cacache/content-v2/x
echo x > /tmp/dev-vieux.txt
'
vieux $H/.npm/_logs/ancien.log /tmp/dev-vieux.txt $H/.cursor-server/bin/linux-x64/v1
echo root > /tmp/root-vieux.txt; vieux /tmp/root-vieux.txt
# Un outil vivant execute depuis chaque entree "vivant" (comme npx et uvx).
cp /bin/sleep $H/.npm/_npx/vivant/node_modules/outil; cp /bin/sleep $H/.cache/uv/archive-v0/vivant/outil; chown -R dev: $H
su dev -c "cd $H/.npm/_npx/vivant && setsid ./node_modules/outil 600 >/dev/null 2>&1 &"
su dev -c "setsid $H/.cache/uv/archive-v0/vivant/outil 600 >/dev/null 2>&1 &"
sleep 1

# Crontab existante a preserver.
su dev -c '(echo "30 4 * * * /home/dev/sauvegarde.sh") | crontab -'
cp -r /ref /home/dev/ref; chown -R dev: /home/dev/ref
echo "--- installation (1re fois)"
su dev -c 'cd ~/ref && ./installer-sur-serveur.sh --utilisateur --heure 03:30' > /tmp/install1.log 2>&1; echo "code $?"
cat /tmp/install1.log | sed 's/^/    /' | tail -40
su dev -c 'NETTOYAGE_CONF=$HOME/.local/share/nettoyage-disque/nettoyage-disque.conf VIEILLES_VERSIONS=1 true'
echo "VIEILLES_VERSIONS=1" >> $H/.local/share/nettoyage-disque/nettoyage-disque.conf
echo "--- passage hebdomadaire"
su dev -c 'NETTOYAGE_CONF=$HOME/.local/share/nettoyage-disque/nettoyage-disque.conf ~/.local/share/nettoyage-disque/nettoyage-disque.sh hebdomadaire'; echo "code $?"
tail -25 $H/.local/state/nettoyage-disque/journal.log | sed 's/^/    /'
echo "--- relance de l'installeur (idempotence)"
su dev -c 'cd ~/ref && ./installer-sur-serveur.sh --utilisateur --heure 03:30' >/dev/null 2>&1; echo "code $?"

echo "=== verdicts"
existe $H/.npm/_npx/vivant/node_modules/outil
disparu $H/.npm/_npx/mort
existe $H/.cache/uv/archive-v0/vivant/outil
disparu $H/.cache/uv/archive-v0/mort
disparu $H/.cache/uv/autre
existe $H/precieux/a-garder.txt
existe $H/donnees/base.db
existe $H/.cache/ms-playwright/chromium/chrome
existe $H/.local/share/uv/tools/x
disparu $H/.npm/_logs/ancien.log
disparu $H/.npm/_cacache/content-v2
existe $H/.npm/_logs/recent.log
disparu /tmp/dev-vieux.txt
existe /tmp/root-vieux.txt
disparu $H/.cursor-server/bin/linux-x64/v1
existe $H/.cursor-server/bin/linux-x64/v2
pgrep -f archive-v0/vivant/outil >/dev/null && ok "outil uv toujours vivant" || ko "outil uv tue"
n=$(su dev -c 'crontab -l' | grep -c '^# nettoyage-disque debut'); [ "$n" = 1 ] && ok "un seul bloc crontab" || ko "$n blocs crontab"
su dev -c 'crontab -l' | grep -q sauvegarde.sh && ok "ligne crontab existante gardee" || ko "ligne crontab perdue"
[ "$(su dev -c 'crontab -l' | grep -c nettoyage-disque.sh)" = 3 ] && ok "trois lignes planifiees" || ko "lignes planifiees"
[ -s $H/.local/state/nettoyage-disque/dernier-passage ] && ok "temoin ecrit : $(cat $H/.local/state/nettoyage-disque/dernier-passage)" || ko "temoin absent"
grep -q "root requis" $H/.local/state/nettoyage-disque/journal.log && ok "ce qui exige root est annonce" || ko "rien d'annonce"
[ ! -e /var/log/nettoyage-disque.log ] && ok "aucune ecriture dans /var/log" || ko "ecrit dans /var/log"
# Repli : un reglage qui impose /var/log ne doit pas faire ecrire dans le vide.
printf 'JOURNAL=/var/log/nettoyage-disque.log\nTEMOIN=/var/lib/nettoyage-disque/dernier-passage\n' > /tmp/conf-root.conf; chmod 644 /tmp/conf-root.conf
rm -f $H/.local/state/nettoyage-disque/journal.log
su dev -c 'NETTOYAGE_CONF=/tmp/conf-root.conf ~/.local/share/nettoyage-disque/nettoyage-disque.sh complet' 2>/tmp/repli.err
[ -s $H/.local/state/nettoyage-disque/journal.log ] && [ ! -s /tmp/repli.err ] && ok "repli du journal vers le compte" || ko "repli du journal : $(cat /tmp/repli.err)"
# Non-regression en root : memes actions annoncees par l'ancien et le nouveau script.
mkdir -p /root/.npm/_npx/z; head -c 11000000 /dev/zero > /root/.npm/_npx/z/f
if [ -f /banc/ancien.sh ]; then
  # Meme perimetre que l'ancien (root seul) ; l'inventaire de fin d'essai est neuf.
  echo 'UTILISATEURS_CACHES=root' > /tmp/conf-nr.conf
  bash /banc/ancien.sh essai hebdomadaire 2>&1 | sed 1d | grep -v '^  fin' > /tmp/a.txt
  NETTOYAGE_CONF=/tmp/conf-nr.conf bash /ref/nettoyage-disque.sh essai hebdomadaire 2>&1 | sed 1d | sed '/---- inventaire/,$d' | grep -v '^  fin' > /tmp/b.txt
  if diff /tmp/a.txt /tmp/b.txt >/dev/null; then ok "root : essai identique a l'ancien script ($(wc -l < /tmp/b.txt) lignes)"; else ko "root : essai different"; diff /tmp/a.txt /tmp/b.txt; fi
else echo "(pas d'ancienne version montee : non-regression root sautee)"; fi
bash /ref/nettoyage-disque.sh complet; grep -q "1 entrees supprimees" /var/log/nettoyage-disque.log && ok "root : passage reel dans /var/log" || ko "root : passage reel"
# Next.js : copie imbriquee laissee par un deploiement (declaree et non declaree),
# vrai cache a garder, fichier du cache appartenant a root dans une appli de dev.
mkdir -p /opt/app/.next/cache/images /opt/app/.next/cache/cache/cache/images /srv/autre/.next/cache/cache/webpack
echo img > /opt/app/.next/cache/images/img; head -c 3000000 /dev/zero > /opt/app/.next/cache/cache/cache/images/vieux
echo w > /srv/autre/.next/cache/cache/webpack/x; chown -R dev: /opt/app; chown root: /opt/app/.next/cache/images/img
echo 'NEXT_DOSSIERS="/opt/app"' > /tmp/conf-next.conf
NETTOYAGE_CONF=/tmp/conf-next.conf bash /ref/nettoyage-disque.sh complet
existe /opt/app/.next/cache/images/img
disparu /opt/app/.next/cache/cache
disparu /srv/autre/.next/cache/cache
tail -40 /var/log/nettoyage-disque.log | grep -q "ANOMALIE : cache Next.js imbrique" && ok "copie imbriquee signalee" || ko "copie imbriquee non signalee"
tail -40 /var/log/nettoyage-disque.log | grep -q "cache d'un autre compte" && ok "cache d'un autre compte annonce" || ko "cache d'un autre compte non annonce"

# Lecons d'une production (2026-12) : disque plein que le nettoyage ne voyait pas.
echo "--- production pleine : serveurs d'IDE, collegues, versions publiees, alertes"
useradd -m alice; useradd -m bob
mkdir -p /home/alice/.cursor-server/bin/x /home/alice/.codeium /home/alice/.npm/_cacache/content-v2
head -c 3000000 /dev/zero > /home/alice/.cursor-server/bin/x/f; head -c 2000000 /dev/zero > /home/alice/.npm/_cacache/content-v2/y
chown -R alice: /home/alice
su alice -c 'cd ~ && git init -q projet && cd projet && head -c 2000000 /dev/urandom > gros.bin && git add . && git -c user.email=a@b.c -c user.name=a commit -qm x && echo modif >> gros.bin'
mkdir -p /home/bob/.devin-server/bin; cp /bin/sleep /home/bob/.devin-server/bin/outil; chown -R bob: /home/bob
su bob -c "setsid /home/bob/.devin-server/bin/outil 600 >/dev/null 2>&1 &"
R=/srv/site/releases; for v in r0 rx r1 r2 r3 r4 r5 r6; do mkdir -p $R/$v; echo v > $R/$v/f; done
touch -d '20 days ago' $R/r0 $R/rx $R/r1 $R/r2 $R/r3; touch -d '3 days ago' $R/r4; touch -d '2 days ago' $R/r5; touch -d '1 day ago' $R/r6
ln -s $R/r2 /srv/site/current; ln -s $R/r1 /srv/site/previous
(cd $R/r3 && setsid sleep 600 >/dev/null 2>&1 &)
for v in a b c d e; do mkdir -p /srv/donnees/releases/$v; echo d > /srv/donnees/releases/$v/f; done; touch -d '30 days ago' /srv/donnees/releases/*
mkdir -p /root/.pm2/logs; echo x > /root/.pm2/logs/disparu-out.log
setsid sleep 600 >> /root/.pm2/logs/muet-out.log 2>&1 &
sleep 1; touch -d '40 days ago' /root/.pm2/logs/disparu-out.log /root/.pm2/logs/muet-out.log
P=/root/.claude/plugins; mkdir -p $P/cache/m/p/1.0 $P/cache/m/p/1.5 $P/cache/m/p/2.0 $P/cache/m/q/0.1
echo '{"plugins":{"p@m":[{"installPath": "/root/.claude/plugins/cache/m/p/2.0"}]}}' > $P/installed_plugins.json
touch -d '40 days ago' $P/cache/m/p/1.0 $P/cache/m/p/2.0 $P/cache/m/q/0.1
mkdir -p /opt/app/.next-20261101 /opt/app/.next-dev-preview; echo b > /opt/app/.next-20261101/f; echo b > /opt/app/.next-dev-preview/f
touch -d '40 days ago' /opt/app/.next-20261101 /opt/app/.next-dev-preview
(cd /opt/app/.next-dev-preview && setsid sleep 600 >/dev/null 2>&1 &)
printf '#!/bin/sh\nprintf "%%s\\n----\\n" "$1" >> /tmp/alertes.txt\n' > /tmp/alerte.sh; chmod +x /tmp/alerte.sh
cat > /tmp/conf-prod.conf <<'EOF'
IDE_DISTANTS_INTERDITS=1
VIEILLES_VERSIONS=1
NEXT_DOSSIERS="/opt/app"
NEXT_COPIES_JOURS=14
INVENTAIRE_SEUIL_MO=1
SEUIL_ALERTE=0
ALERTE_CMD=/tmp/alerte.sh
EOF
sleep 1
NETTOYAGE_CONF=/tmp/conf-prod.conf bash /ref/nettoyage-disque.sh inventaire > /tmp/inv.txt 2>&1
sed 's/^/    /' /tmp/inv.txt | tail -25
grep -q "serveur d'IDE /home/alice/.cursor-server : .*au repos" /tmp/inv.txt && ok "inventaire : serveur d'IDE au repos chiffre" || ko "inventaire : serveur d'IDE"
grep -q "serveur d'IDE /home/bob/.devin-server : .*en service" /tmp/inv.txt && ok "inventaire : serveur d'IDE en service reconnu" || ko "inventaire : IDE en service"
grep -q "copie de depot /home/alice/projet : .*1 fichier(s) modifie(s)" /tmp/inv.txt && ok "inventaire : copie de depot et travail non pousse" || ko "inventaire : copie de depot"
grep -q "versions publiees /srv/site/releases : 8 versions" /tmp/inv.txt && ok "inventaire : versions publiees" || ko "inventaire : versions publiees"
grep -q "/srv/donnees/releases" /tmp/inv.txt && ko "inventaire : un dossier releases sans lien pris pour un deploiement" || ok "inventaire : releases sans lien ignore"
grep -q "copie de build /opt/app/.next-20261101" /tmp/inv.txt && ok "inventaire : copie de build datee" || ko "inventaire : copie de build"
existe $R/r0
existe /home/alice/.cursor-server/bin/x/f
NETTOYAGE_CONF=/tmp/conf-prod.conf bash /ref/nettoyage-disque.sh essai hebdomadaire > /tmp/essai-prod.txt 2>&1
grep -q "version publiee retiree : $R/r0" /tmp/essai-prod.txt && grep -q "\[essai\] verrou /home/alice/.cursor-server" /tmp/essai-prod.txt && ok "essai : retraits et verrous annonces" || ko "essai : annonces manquantes"
existe $R/r0
existe /home/alice/.cursor-server/bin/x/f
NETTOYAGE_CONF=/tmp/conf-prod.conf bash /ref/nettoyage-disque.sh hebdomadaire
NETTOYAGE_CONF=/tmp/conf-prod.conf bash /ref/nettoyage-disque.sh hebdomadaire
tail -60 /var/log/nettoyage-disque.log | sed 's/^/    /' | grep -vE '^\s+[0-9]+ Mo  ' | tail -30
f=/home/alice/.cursor-server; [ -f $f ] && [ ! -s $f ] && [ "$(stat -c %a $f)" = 0 ] && ok "serveur d'IDE retire et remplace par un verrou" || ko "verrou absent : $(ls -ld $f 2>&1)"
disparu /home/alice/.codeium
[ -f /home/alice/.warp ] && ok "verrou .warp pose d'avance" || ko "verrou .warp absent"
existe /home/bob/.devin-server/bin/outil
pgrep -f devin-server/bin/outil >/dev/null && ok "IDE en service non tue" || ko "IDE en service tue"
disparu /home/alice/.npm/_cacache/content-v2
existe /home/alice/projet/gros.bin
disparu $R/r0; disparu $R/rx
for v in r1 r2 r3 r4 r5 r6; do existe $R/$v; done
existe /srv/donnees/releases/a
disparu /root/.pm2/logs/disparu-out.log
existe /root/.pm2/logs/muet-out.log
disparu $P/cache/m/p/1.0; existe $P/cache/m/p/1.5; existe $P/cache/m/p/2.0; existe $P/cache/m/q/0.1
disparu /opt/app/.next-20261101; existe /opt/app/.next-dev-preview
n=$(grep -c '^----$' /tmp/alertes.txt 2>/dev/null); [ "$n" = 1 ] && ok "deux passages, une seule alerte" || ko "$n alertes pour deux passages identiques"
grep -q "hors de portee du nettoyage" /tmp/alertes.txt && ok "l'alerte dit ce qui remplit le disque" || ko "alerte sans inventaire"

# Root sans CAP_SYS_PTRACE (conteneur lance sans --cap-add SYS_PTRACE) : il ne voit
# pas le dossier courant des processus des autres comptes, donc aucune copie ne part.
PTRACE=0; [ $(( 0x$(awk '/^CapEff/ {print $2}' /proc/self/status) >> 19 & 1 )) = 1 ] && PTRACE=1
# Copies abandonnees d'un depot : un depot git, et des copies sans git qui le
# reprennent (ancienne version, node_modules, graphify-out, session de test ignoree).
D=/home/dev/depot; mkdir -p $D/src
( cd $D && git init -q && git config user.email banc@exemple && git config user.name banc
  echo '{"name":"x"}' > package.json; printf 'tests/.auth/\n' > .gitignore; echo v1 > src/a.ts; echo lisez > README.md
  git add -A && git commit -qm un && echo v2 > src/a.ts && git commit -qam deux )
copie() { mkdir -p $1/src $1/node_modules/lib $1/graphify-out $1/tests/.auth
  cp $D/package.json $D/.gitignore $D/README.md $1/; echo v1 > $1/src/a.ts
  head -c 2000000 /dev/urandom > $1/node_modules/lib/gros; head -c 1000000 /dev/urandom > $1/graphify-out/g.json
  echo session > $1/tests/.auth/admin.json; }
for c in ancien mutant recent occupe servi; do copie /home/dev/essai-$c; done
copie /home/dev/.local/share/outil-cache
echo 'version mutee' > /home/dev/essai-mutant/src/a.ts
mkdir -p /etc/nginx/sites-enabled; echo 'root /home/dev/essai-servi/public;' > /etc/nginx/sites-enabled/banc
chown -R dev: $D /home/dev/essai-* /home/dev/.local
for c in essai-ancien essai-mutant essai-occupe essai-servi .local/share/outil-cache; do find /home/dev/$c -exec touch -h -d '10 days ago' {} +; done
su dev -c "cd /home/dev/essai-occupe && setsid sleep 600 >/dev/null 2>&1 &"; sleep 1
printf 'COPIES_MIN_MO=1\n' > /tmp/conf-copies.conf
NETTOYAGE_CONF=/tmp/conf-copies.conf bash /ref/nettoyage-disque.sh complet
[ -d /home/dev/essai-ancien ] && ok "copie intacte apres le passage de nuit" || ko "copie retiree par le passage de nuit"
NETTOYAGE_CONF=/tmp/conf-copies.conf bash /ref/nettoyage-disque.sh inventaire > /tmp/inv-copies.txt 2>&1
if [ "$PTRACE" = 1 ]; then
  grep -q "copie de depot gardee /home/dev/essai-mutant .*1 fichier(s) introuvable(s).*src/a.ts" /tmp/inv-copies.txt && ok "copie gardee citee avec son fichier unique" || { ko "copie gardee non citee"; grep -i copie /tmp/inv-copies.txt; }
fi
NETTOYAGE_CONF=/tmp/conf-copies.conf bash /ref/nettoyage-disque.sh hebdomadaire
grep -E "copie (abandonnee|de depot)" /var/log/nettoyage-disque.log | tail -4 | sed 's/^/    /'
if [ "$PTRACE" = 1 ]; then disparu /home/dev/essai-ancien
else
  existe /home/dev/essai-ancien
  grep -q "copies de depots non examinees" /var/log/nettoyage-disque.log && ok "sans ptrace : aucune copie retiree" || ko "sans ptrace : rien d'annonce"
fi
existe /home/dev/essai-mutant
existe /home/dev/essai-recent
existe /home/dev/essai-occupe
existe /home/dev/essai-servi
existe /home/dev/depot/src/a.ts
existe /home/dev/.local/share/outil-cache/src/a.ts
grep -q "outil-cache" /tmp/inv-copies.txt && ko "dossier cache examine comme une copie" || ok "dossier cache ignore"
echo "=== $echc echec(s)"
exit $((echc > 0))
