#!/usr/bin/env bash
# Sichert Datenbank und wp-content (Uploads, Plugins) nach ./backups und behält 14 Tage.
# Täglich per Cron, z. B.: 30 3 * * * /home/ap/www/halbmotiviert/shop/backup.sh >> /home/ap/www/halbmotiviert/shop/backups/backup.log 2>&1
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p backups
ts="$(date +%F-%H%M)"

docker compose exec -T db sh -c 'exec mariadb-dump -u root -p"$MARIADB_ROOT_PASSWORD" --single-transaction --routines --databases "$MARIADB_DATABASE"' \
  | gzip > "backups/db-$ts.sql.gz"

# wp-content gehört dem Webserver-Nutzer, deshalb über einen Container packen.
docker compose run --rm -T --no-deps --entrypoint tar wpcli czf - -C /var/www/html wp-content > "backups/wp-content-$ts.tgz"

find backups -name 'db-*.sql.gz' -mtime +14 -delete
find backups -name 'wp-content-*.tgz' -mtime +14 -delete
echo "$(date '+%F %T') Backup fertig: db-$ts.sql.gz, wp-content-$ts.tgz"
