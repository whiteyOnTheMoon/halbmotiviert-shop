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

for v in SITE_URL CLOUDFLARE_TUNNEL_TOKEN DB_NAME DB_USER DB_PASSWORD DB_ROOT_PASSWORD ADMIN_USER ADMIN_EMAIL ADMIN_PASSWORD SHOP_COUNTRY SHOP_EMAIL MAIL_FROM; do
  [ -n "${!v:-}" ] || { echo "Bitte in .env ausfüllen: $v"; exit 1; }
done
case "$SHOP_COUNTRY" in AT|DE) ;; *) echo "SHOP_COUNTRY muss AT oder DE sein."; exit 1 ;; esac
TAX_MODE="${TAX_MODE:-kleinunternehmer}"
case "$TAX_MODE" in kleinunternehmer|regel) ;; *) echo "TAX_MODE muss kleinunternehmer oder regel sein."; exit 1 ;; esac
MAIL_FROM_NAME="${MAIL_FROM_NAME:-halbmotiviert}"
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

step "Weitere Plugins: Stripe (Zahlungen), Login-Schutz, Zwei-Faktor-Anmeldung"
# Mails gehen über Microsoft 365 (mu-plugins/halbmotiviert-graph-mail.php). FluentSMTP würde das überschreiben.
if wp plugin is-installed fluent-smtp; then
  wp plugin deactivate fluent-smtp --quiet || true
  wp plugin uninstall fluent-smtp --quiet || true
fi
for plugin in woocommerce-gateway-stripe limit-login-attempts-reloaded two-factor; do
  wp plugin is-installed "$plugin" >/dev/null 2>&1 || wp plugin install "$plugin"
  wp plugin activate "$plugin" >/dev/null
done
wp language plugin install --all de_DE >/dev/null 2>&1 || true

step "Theme aktivieren"
wp theme install twentytwentyfive >/dev/null 2>&1 || true
wp theme activate halbmotiviert

step "Logo als Website-Icon (Browser-Tab, Lesezeichen, Handy-Startbildschirm)"
icon="$(wp option get site_icon 2>/dev/null | tr -d '[:space:]' || true)"
if [ -z "$icon" ] || [ "$icon" = 0 ]; then
  icon="$(wp media import /var/www/html/wp-content/themes/halbmotiviert/assets/brand/icon-512.png --title="halbmotiviert Icon" --porcelain | tr -d '[:space:]')"
  wp option update site_icon "$icon" >/dev/null
fi

step "Seiten mit festen Adressen (Menü und Fußzeile verlinken auf diese)"
# Seite finden oder anlegen: zuerst die in WordPress, WooCommerce oder Germanized hinterlegte,
# dann eine mit passender Adresse, sonst neu mit Platzhalter. Vorhandene Texte bleiben unangetastet.
ensure_page() {
  local slug="$1" title="$2" content="$3"; shift 3
  local id="" opt
  for opt in "$@"; do
    id="$(wp option get "$opt" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ "$id" =~ ^[0-9]+$ ]] && [ "$id" != 0 ] && [ "$(wp post get "$id" --field=post_type 2>/dev/null)" = page ]; then break; fi
    id=""
  done
  [ -n "$id" ] || id="$(wp post list --post_type=page --name="$slug" --post_status=any --field=ID 2>/dev/null | head -n1 | tr -d '[:space:]')"
  if [ -z "$id" ]; then
    local template=""; [ "$slug" = ueber-uns ] && template="--page_template=page-plain"
    id="$(wp post create - --post_type=page --post_status=publish --post_title="$title" --post_name="$slug" $template --porcelain < "content/$content" | tr -d '[:space:]')"
    echo "   angelegt: /$slug/"
  else
    wp post update "$id" --post_name="$slug" --post_status=publish >/dev/null
    echo "   vorhanden: /$slug/"
  fi
  for opt in "$@"; do wp option update "$opt" "$id" >/dev/null; done
}
ensure_page ueber-uns "Über uns" ueber-uns.html
ensure_page impressum "Impressum" rechtstext-platzhalter.html woocommerce_imprint_page_id
ensure_page datenschutz "Datenschutzerklärung" rechtstext-platzhalter.html wp_page_for_privacy_policy woocommerce_data_security_page_id
ensure_page agb "AGB" rechtstext-platzhalter.html woocommerce_terms_page_id
ensure_page widerrufsbelehrung "Widerrufsbelehrung" rechtstext-platzhalter.html woocommerce_revocation_page_id
ensure_page versand-und-zahlung "Versand und Zahlung" rechtstext-platzhalter.html woocommerce_shipping_costs_page_id woocommerce_payment_methods_page_id
shop_id="$(wp option get woocommerce_shop_page_id 2>/dev/null | tr -d '[:space:]' || true)"
[[ "$shop_id" =~ ^[0-9]+$ ]] && [ "$shop_id" != 0 ] && wp post update "$shop_id" --post_name=shop >/dev/null || true
wp rewrite flush --hard >/dev/null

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
wp option update woocommerce_tax_display_shop incl
wp option update woocommerce_tax_display_cart incl
if [ "$TAX_MODE" = kleinunternehmer ]; then
  # Kleinunternehmer: keine Umsatzsteuer berechnen oder ausweisen. Germanized zeigt den Hinweis dazu.
  wp option update woocommerce_calc_taxes no
  wp option update woocommerce_prices_include_tax yes
  wp option update woocommerce_gzd_small_enterprise yes >/dev/null 2>&1 || true
else
  wp option update woocommerce_calc_taxes yes
  wp option update woocommerce_prices_include_tax yes
  wp option update woocommerce_gzd_small_enterprise no >/dev/null 2>&1 || true
fi
wp option update woocommerce_weight_unit kg
wp option update woocommerce_dimension_unit cm
wp option update woocommerce_enable_reviews no
wp option update woocommerce_onboarding_profile '{"skipped":true}' --format=json
wp option update woocommerce_task_list_hidden yes

step "E-Mail-Adressen"
wp option update admin_email "$SHOP_EMAIL"
wp option update woocommerce_email_from_name "$MAIL_FROM_NAME"
wp option update woocommerce_email_from_address "$MAIL_FROM"
wp option update woocommerce_stock_email_recipient "$SHOP_EMAIL"
for mail in new_order cancelled_order failed_order; do
  if wp option get "woocommerce_${mail}_settings" >/dev/null 2>&1; then
    wp option patch update "woocommerce_${mail}_settings" recipient "$SHOP_EMAIL" >/dev/null 2>&1 \
      || wp option patch insert "woocommerce_${mail}_settings" recipient "$SHOP_EMAIL" >/dev/null
  else
    wp option update "woocommerce_${mail}_settings" "{\"enabled\":\"yes\",\"recipient\":\"$SHOP_EMAIL\"}" --format=json >/dev/null
  fi
done

step "Datenschutzfreundlich: keine Tracking-Cookies, keine Datenweitergabe an WooCommerce"
# Bestellherkunft (Order Attribution) setzt Cookies im Browser der Kunden. Ohne sie braucht der Shop kein Cookie-Banner.
wp option update woocommerce_feature_order_attribution_enabled no
wp option update woocommerce_allow_tracking no
wp option update woocommerce_show_marketplace_suggestions no
wp option update woocommerce_feature_remote_logging_enabled no >/dev/null 2>&1 || true
wp option update woocommerce_analytics_enabled yes >/dev/null 2>&1 || true

step "Kundenkonten: Gastbestellung erlaubt, Passwort-Links statt Passwörtern per Mail"
wp option update woocommerce_enable_guest_checkout yes
wp option update woocommerce_enable_checkout_login_reminder yes
wp option update woocommerce_registration_generate_password yes
wp option update woocommerce_registration_generate_username yes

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
