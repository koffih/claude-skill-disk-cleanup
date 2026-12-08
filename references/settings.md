# Settings that matter

The settings file is sourced by the script. Put only what differs from the
defaults. Data paths (database, uploads, backups) NEVER go there.

| Setting | Default | Meaning |
|---|---|---|
| `SEUIL_URGENCE` | 88 | percent: below it, the hourly check does nothing |
| `SEUIL_ALERTE` | 90 | percent: still above after cleaning means an alert |
| `JOURNAL`, `TEMOIN` | `/var/log/...`, `/var/lib/...` (root); `~/.local/state/nettoyage-disque/` (no root) | journal and witness; without root an unwritable path falls back to the account folder |
| `UTILISATEURS_CACHES` | `auto` | accounts whose caches and tool logs are cleaned. `auto` = root and every human account (UID >= 1000, home under /home) as root, the running account otherwise; a list only narrows it |
| `CACHES_UTILISATEUR` | uv, pip, deno, typescript, go-build, npx, bun | per-account caches; any entry a live process uses is spared |
| `DOCKER_IMAGES_TOUTES` | 1 | 1 = every unused image older than `DOCKER_IMAGES_AGE`; 0 = dangling only. Use 0 when tagged rollback images exist |
| `DOCKER_LOG_MAX_MO` | 100 | container json logs above this are truncated (root only) |
| `PURGES_SUPPLEMENTAIRES` | empty | `"glob|days"` or `"glob|days|name"`, files only |
| `JOURNAUX_A_PLAFONNER` | empty | `"glob|MB"`: append-only logs cut back to their last 512 KB, same inode |
| `DOSSIERS_HEBDO` | empty | `"folder|days"`, weekly only |
| `VIEILLES_VERSIONS` | 0 | weekly: old IDE server versions (Cursor, VS Code, Windsurf, Devin), Claude Code versions and Claude Code plugin versions; the newest (the manifest one for plugins), any running one and plugin versions under 7 days are kept |
| `IDE_DISTANTS_INTERDITS` | 0 | 1 on a server where only a terminal may enter: idle remote IDE servers (`IDE_DISTANTS`) removed every night, replaced by an immutable empty file (chmod 000, chattr +i) that blocks reinstall; lift with `chattr -i` then `rm` |
| `RELEASES_DOSSIERS` | `auto` | link-based deploys (`releases/<v>` with a `current` link next to it), found under `NEXT_RACINES`; keeps link targets, releases in use and the `RELEASES_GARDER` (3) newest; empty turns it off |
| `NEXT_COPIES_JOURS` | empty | weekly: dated build copies `.next-*` in `NEXT_DOSSIERS` older than N days removed (unless in use); empty = only counted by the inventory |
| `PM2_LOGS_MUETS_JOURS` | 30 | PM2 log files silent that long and opened by no process (a process that is gone) are removed |
| `INVENTAIRE_HEURES`, `INVENTAIRE_SEUIL_MO` | 24, 100 | disk still above `SEUIL_ALERTE` after cleaning: inventory of what fills it (IDE servers, clones with unpushed work, other accounts' caches, releases, build copies, stopped PM2 processes, Docker) joined to the alert at most once per period; items under the size are not cited |
| `ALERTE_REPETER_HEURES` | 24 | an identical alert (numbers aside) is sent again only after this, unless the disk got worse |
| `LOGFLARE_CONTENEUR` | `auto` | self-hosted Supabase: found by itself (container of image `supabase/postgres` holding `_supabase._analytics`); `non` turns it off; or a container name |
| `LOGFLARE_JOURS` | 7 | days of Logflare logs kept. Per server: a client who wants a month sets 30 (`installer-sur-serveur.sh --logflare-jours 30`) |
| `LOGFLARE_GROS_LOT` | 200000 | above this many rows to delete in one table, copy what is kept, TRUNCATE, reinsert in one transaction instead of a DELETE that writes as much WAL |
| `WAL_SLOT_PLAFOND` | `auto` | `1GB` when Logflare is found; cap on WAL held by replication slots, with a CHECKPOINT when a slot is already above |
| `JOURNALD_PERMANENT` | 500M | root: writes `SystemMaxUse` in `/etc/systemd/journald.conf.d/` once, only if none is set; empty = never |
| `DOCKER_LOG_OPTS_PERMANENT` | 1 | root: adds json-file `log-opts` (50m x 3) to `/etc/docker/daemon.json` if missing, merged, validated by `dockerd --validate`, old file kept; Docker is never restarted |
| `LECTEURS_JOURNAUX_MOTIF` | `vector\|fluent\|promtail\|logspout\|filebeat\|grafana/alloy` | image pattern of log readers restarted after a container log truncation (they freeze otherwise); only them, never the app |
| `NEXT_DOSSIERS` | empty | Next.js apps: optimized image cache by age, webpack cache weekly; never `fetch-cache`; warns when the cache belongs to another account than the app |
| `NEXT_RACINES` | `/opt /srv /var/www /home` | where to look for nested `.next/cache/cache` copies, which Next never reads; empty turns it off |
| `COPIES_DEPOTS` | `1` | weekly: removes an abandoned copy of a git repo (a folder without `.git` that mirrors a repo of the machine: `essai-*`, a session's scratch copy, a hand-made backup) only when EVERY file is already in that repo's history (any version), files the repo ignores and `COPIES_REGENERABLES` aside, nothing changed for `COPIES_JOURS` (7) days, no process inside, and no nginx, apache, caddy, systemd, cron, pm2, Docker mount or symlink naming it. A copy holding one unknown file is kept and named with that file. `0` = only listed by the inventory. Also: `COPIES_MIN_MO` (100), `COPIES_FICHIERS_MAX` (50000), `COPIES_RACINES` (empty = home folders and `/opt`), `COPIES_MARQUEURS`, `COPIES_REGENERABLES` |
| `ALERTE_CMD` | empty | command receiving the alert message; alerts always go to the system journal too |

Never add to the caches: `.local/share/uv` and `.local/bin` (installed
tools), `.cache/ms-playwright` and `.cache/puppeteer` (installed browsers),
`.bun/bin`, a vector index, an embedding model cache.
