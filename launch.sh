#!/usr/bin/env bash
# Shop öffnen: Coming-Soon-Seite aus, Suchmaschinen dürfen indexieren.
# Erst ausführen, wenn Impressum, Datenschutz, AGB, Widerruf, Zahlung und Versand stehen.
set -euo pipefail
cd "$(dirname "$0")"
read -r -p "Shop jetzt öffentlich machen? (ja/nein) " answer
[ "$answer" = "ja" ] || { echo "Abgebrochen."; exit 0; }
docker compose run --rm -T wpcli wp option update woocommerce_coming_soon no
docker compose run --rm -T wpcli wp option update blog_public 1
touch data/.launched
echo "Der Shop ist jetzt öffentlich."
