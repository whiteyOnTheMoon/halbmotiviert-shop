#!/usr/bin/env bash
# Einmalige Einrichtung des Shops: WordPress auf Deutsch, WooCommerce, Germanized,
# halbmotiviert-Theme und Grundeinstellungen. Kann gefahrlos erneut ausgeführt werden.
set -euo pipefail
cd "$(dirname "$0")"

[ -f .env ] || { echo "Fehlt: .env (cp .env.example .env und ausfüllen)"; exit 1; }
# .env wie Docker Compose lesen: Werte dürfen Leerzeichen enthalten und werden nie als Befehl ausgeführt.
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"
  [[ -z "${line// }" || "$line" =~ ^[[:space:]]*# ]] && continue
  key="${line%%=*}"; val="${line#*=}"
  key="${key//[[:space:]]/}"
  [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
  if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
  export "$key=$val"
done < .env

for v in SITE_URL CLOUDFLARE_TUNNEL_TOKEN DB_NAME DB_USER DB_PASSWORD DB_ROOT_PASSWORD ADMIN_USER ADMIN_EMAIL ADMIN_PASSWORD SHOP_COUNTRY; do
  [ -n "${!v:-}" ] || { echo "Bitte in .env ausfüllen: $v"; exit 1; }
done
case "$SHOP_COUNTRY" in AT|DE) ;; *) echo "SHOP_COUNTRY muss AT oder DE sein."; exit 1 ;; esac
case "$ADMIN_USER" in admin|administrator|root) echo "Bitte einen anderen ADMIN_USER als '$ADMIN_USER' wählen."; exit 1 ;; esac

SITE_TITLE="${SITE_TITLE:-halbmotiviert}"
SITE_TAGLINE="${SITE_TAGLINE:-}"
TZ="${TZ:-Europe/Vienna}"

step() { printf '\n==> %s\n' "$*"; }
wp() { docker compose run --rm -T wpcli wp "$@"; }

step "Ordner anlegen"
mkdir -p data/db data/wordpress backups theme/assets/fonts

step "Schriften lokal speichern (keine Google-Server im Shop, wichtig für den Datenschutz)"
fetch_font() {
  local name="$1" file="$2"
  [ -s "theme/assets/fonts/$file" ] && return 0
  curl -fsSL "https://cdn.jsdelivr.net/fontsource/fonts/$name" -o "theme/assets/fonts/$file" \
    || echo "   Hinweis: $file konnte nicht geladen werden, der Shop nutzt dann eine Ersatzschrift."
}
fetch_font "dm-serif-display@latest/latin-400-normal.woff2" "dm-serif-display-400.woff2"
fetch_font "dm-serif-display@latest/latin-400-italic.woff2" "dm-serif-display-400-italic.woff2"
fetch_font "inter@latest/latin-400-normal.woff2" "inter-400.woff2"
fetch_font "inter@latest/latin-500-normal.woff2" "inter-500.woff2"
fetch_font "inter@latest/latin-600-normal.woff2" "inter-600.woff2"

step "Container starten"
docker compose up -d db wordpress tunnel

step "Warten, bis WordPress bereit ist"
for i in $(seq 1 60); do
  # Die Datenbank ist dank Healthcheck schon bereit, wenn WP-CLI startet. Hier nur auf die WordPress-Dateien warten.
  if [ -f data/wordpress/wp-config.php ] && [ -f data/wordpress/wp-includes/version.php ]; then break; fi
  [ "$i" = 60 ] && { echo "WordPress startet nicht. Logs: docker compose logs wordpress db"; exit 1; }
  sleep 5
done

step "WordPress installieren"
if ! wp core is-installed >/dev/null 2>&1; then
  wp core install --url="$SITE_URL" --title="$SITE_TITLE" --admin_user="$ADMIN_USER" \
    --admin_email="$ADMIN_EMAIL" --admin_password="$ADMIN_PASSWORD" --skip-email
fi

step "Deutsch und Zeitzone"
wp language core install de_DE --activate
wp option update timezone_string "$TZ"
wp option update date_format 'j. F Y'
wp option update time_format 'H:i'
wp option update start_of_week 1
[ -n "$SITE_TAGLINE" ] && wp option update blogdescription "$SITE_TAGLINE"

step "Schöne Links und Aufräumen"
wp rewrite structure '/%postname%/' --hard
wp plugin delete hello akismet >/dev/null 2>&1 || true
wp post delete 1 2 --force >/dev/null 2>&1 || true
wp option update default_comment_status closed
wp option update default_ping_status closed

step "WooCommerce und Germanized (Rechtstexte, Steuern und Bestellprozess für DE/AT)"
wp plugin install woocommerce --activate
wp plugin install woocommerce-germanized --activate
wp language plugin install --all de_DE >/dev/null 2>&1 || true
wp wc tool run install_pages --user="$ADMIN_USER" >/dev/null 2>&1 || true

step "Theme aktivieren"
wp theme install twentytwentyfive >/dev/null 2>&1 || true
wp theme activate halbmotiviert

step "Shop-Einstellungen"
wp option update woocommerce_default_country "$SHOP_COUNTRY"
wp option update woocommerce_currency EUR
wp option update woocommerce_currency_pos right_space
wp option update woocommerce_price_thousand_sep '.'
wp option update woocommerce_price_decimal_sep ','
wp option update woocommerce_price_num_decimals 2
wp option update woocommerce_allowed_countries specific
wp option update woocommerce_specific_allowed_countries '["AT","DE"]' --format=json
wp option update woocommerce_ship_to_countries ''
wp option update woocommerce_calc_taxes yes
wp option update woocommerce_prices_include_tax yes
wp option update woocommerce_tax_display_shop incl
wp option update woocommerce_tax_display_cart incl
wp option update woocommerce_weight_unit kg
wp option update woocommerce_dimension_unit cm
wp option update woocommerce_enable_reviews no
wp option update woocommerce_onboarding_profile '{"skipped":true}' --format=json
wp option update woocommerce_task_list_hidden yes

step "Shop vorerst geschlossen halten (Coming-Soon-Seite, nicht in Suchmaschinen)"
if [ ! -f data/.launched ]; then
  wp option update woocommerce_coming_soon yes
  wp option update woocommerce_store_pages_only no
  wp option update blog_public 0
fi

step "Automatische Updates für Plugins und Theme"
wp plugin auto-updates enable --all >/dev/null 2>&1 || true
wp theme auto-updates enable twentytwentyfive >/dev/null 2>&1 || true

cat <<EOF

Fertig.
  Shop:   $SITE_URL  (zeigt bis zum Start eine Coming-Soon-Seite)
  Admin:  $SITE_URL/wp-admin  (Benutzer: $ADMIN_USER)

Nächste Schritte stehen in der README unter "Nach der Einrichtung".
EOF
