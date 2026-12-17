# halbmotiviert Shop

WordPress mit WooCommerce für Tassen, Shirts und alles andere mit halbmotiviert-Sprüchen.
Läuft in Docker auf dem VPS, erreichbar über einen eigenen Cloudflare-Tunnel unter `halbmotiviert.de`.

```
~/www/halbmotiviert/
├── engine/                 die Instagram-Engine (eigenes Repository)
└── shop/                   dieses Repository
    ├── docker-compose.yml  vier Container: WordPress, MariaDB, Tunnel, WP-CLI (nur bei Bedarf)
    ├── .env                Zugangsdaten (nicht im Git)
    ├── data/               WordPress, Plugins, Uploads, Datenbank (nicht im Git)
    ├── backups/            tägliche Sicherungen (nicht im Git)
    ├── theme/              halbmotiviert-Theme (Child-Theme von Twenty Twenty-Five)
    ├── mu-plugins/         Sicherheits-Einstellungen, immer aktiv
    ├── config/php.ini      Upload-Grenzen
    ├── setup.sh            einmalige Einrichtung
    ├── launch.sh           Shop öffentlich schalten
    ├── backup.sh           Sicherung von Datenbank und Uploads
    └── wp.sh               WP-CLI, z. B. ./wp.sh plugin list
```

Im Git liegt nur, was du selbst gebaut hast. WordPress, WooCommerce und alle Plugins installiert
`setup.sh` auf dem Server, Bilder und Bestellungen bleiben in `data/` und werden per Backup gesichert.

---

## Einrichtung

### 1. Projekt holen

Eigenen Lese-Schlüssel für dieses Repository anlegen (GitHub erlaubt einen Deploy Key nur für ein Repository):

```bash
ssh-keygen -t ed25519 -f ~/.ssh/halbmotiviert_shop_deploy -N "" -C "vps-halbmotiviert-shop"
cat ~/.ssh/halbmotiviert_shop_deploy.pub
```

Die Zeile auf GitHub unter **halbmotiviert-shop › Settings › Deploy keys › Add deploy key** eintragen, ohne Schreibrechte. Dann:

```bash
cd ~/www/halbmotiviert
GIT_SSH_COMMAND="ssh -i ~/.ssh/halbmotiviert_shop_deploy -o IdentitiesOnly=yes" git clone git@github.com:whiteyOnTheMoon/halbmotiviert-shop.git shop
cd shop
git config core.sshCommand "ssh -i ~/.ssh/halbmotiviert_shop_deploy -o IdentitiesOnly=yes"
cp .env.example .env && chmod 600 .env
```

### 2. Cloudflare vorbereiten

1. **Alte DNS-Einträge entfernen:** In Cloudflare unter **DNS › Records** prüfen, ob es für `halbmotiviert.de` (Name `@`)
   oder `www` schon A-, AAAA- oder CNAME-Einträge gibt, z. B. eine Parkseite vom Domain-Anbieter. Diese löschen,
   sonst kann der Tunnel die Adressen nicht übernehmen. Den Eintrag `engine` nicht anfassen.
2. **Neuen Tunnel anlegen:** **Zero Trust › Networks › Tunnels › Create a tunnel**, Typ **Cloudflared**, Name `halbmotiviert-shop`.
   Bei der Installation **Docker** wählen und nur die Zeichenkette nach `--token` kopieren.
3. **Zwei öffentliche Hostnamen** im neuen Tunnel anlegen, beide mit Service **HTTP** und URL `wordpress:80`:
   - Subdomain leer, Domain `halbmotiviert.de`
   - Subdomain `www`, Domain `halbmotiviert.de`
4. Unter **SSL/TLS › Edge Certificates** die Option **Always Use HTTPS** einschalten.

### 3. .env ausfüllen

```bash
nano .env
```

Passwörter erzeugen mit `openssl rand -base64 24 | tr -d '/+='`. Werte in der `.env` brauchen keine Anführungszeichen, auch nicht mit Leerzeichen.

| Feld | Inhalt |
|---|---|
| `CLOUDFLARE_TUNNEL_TOKEN` | Token aus Schritt 2 |
| `DB_PASSWORD`, `DB_ROOT_PASSWORD` | zwei verschiedene, zufällige Passwörter |
| `ADMIN_USER` | dein WordPress-Benutzername, nicht `admin` |
| `ADMIN_EMAIL` | E-Mail für Admin-Hinweise und Passwort-Zurücksetzen |
| `ADMIN_PASSWORD` | langes, zufälliges Passwort |
| `SHOP_COUNTRY` | `AT` oder `DE`: das Land, aus dem du verkaufst |

### 4. Einrichten

```bash
./setup.sh
```

Das dauert beim ersten Mal ein paar Minuten. Danach:

- **Shop:** https://halbmotiviert.de zeigt eine Coming-Soon-Seite. Besucher sehen den Shop erst nach `./launch.sh`.
- **Admin:** https://halbmotiviert.de/wp-admin. Eingeloggt siehst du den Shop wie er wirklich aussieht.

`setup.sh` darf jederzeit erneut laufen, es überschreibt keine Inhalte.

---

## Was `setup.sh` einstellt

- WordPress auf Deutsch, Zeitzone aus `TZ`, schöne Links (`/produktname/`)
- WooCommerce: Euro, Preise inklusive MwSt., Verkauf und Versand nach Österreich und Deutschland
- **Germanized für WooCommerce**: Pflichtangaben für DE und AT, z. B. Grundpreise, Lieferzeiten,
  Button „zahlungspflichtig bestellen“ und Checkboxen für AGB und Widerruf
- **Stripe** für Zahlungen, **Limit Login Attempts Reloaded** gegen Passwort-Angriffe, **Two Factor** für die Zwei-Faktor-Anmeldung
- **Mailversand über Microsoft 365** (Microsoft Graph, eigenes Plugin in `mu-plugins/`), auch von freigegebenen Postfächern
- Theme **halbmotiviert**: Creme, Tinte, Rot, DM Serif Display und Inter wie auf Instagram.
  Die Schriften liegen auf deinem Server, es werden keine Google-Server angefragt (wichtig für die DSGVO)
- Kommentare und Bewertungen aus, Beispielinhalte gelöscht
- Automatische Updates für WordPress-Sicherheitsupdates, Plugins und das Eltern-Theme
- Härtung: kein XML-RPC, keine Code-Bearbeitung im Admin, Benutzernamen nicht auslesbar

### Seiten und Vorlagen

| Adresse | Inhalt |
|---|---|
| `/` | Startseite: Spruch mit Motivationsanzeige, Bestseller, Instagram |
| `/shop/` | alle Produkte |
| `/ueber-uns/` | kurze Geschichte von halbmotiviert, im Admin frei bearbeitbar |
| `/impressum/`, `/datenschutz/`, `/agb/`, `/widerrufsbelehrung/`, `/versand-und-zahlung/` | Rechtstexte, zuerst mit Platzhalter |
| alles Unbekannte | lustige 404-Seite: „Diese Seite war heute nicht motiviert.“ |

Kopf (Logo, Menü, Konto, Warenkorb), Fuß (Rechtstexte, Instagram) und die Coming-Soon-Seite kommen ebenfalls aus dem Theme.
Texte auf den Seiten änderst du im Admin. Änderungen an den Vorlagen selbst macht man hier im Repository,
damit sie bei einem `git pull` nicht verloren gehen. Wer im Website-Editor eine Vorlage ändert, überschreibt die Datei aus dem Theme.

## Nach der Einrichtung

1. **Germanized-Assistent** durchklicken, der beim ersten Aufruf im Admin startet.
   Wenn er nach Seiten fragt: die vorhandenen Seiten Impressum, AGB usw. auswählen, keine neuen anlegen.
2. **Rechtstexte einfügen:** Die Platzhalter in Impressum, Datenschutz, AGB, Widerruf, Versand und Zahlung ersetzen,
   z. B. mit einem Rechtstexte-Generator oder vom Anwalt. Für Österreich gibt es Muster bei der WKO.
3. **E-Mail-Versand:** App in Microsoft Entra anlegen und die drei `M365_…`-Werte in die `.env` eintragen,
   Schritt für Schritt in [GO-LIVE.md](GO-LIVE.md). Ohne das kommen keine Bestellbestätigungen an.
4. **Stripe verbinden:** **WooCommerce › Einstellungen › Zahlungen › Stripe** und mit deinem Stripe-Konto verbinden.
   Dort Karte, Apple Pay, Google Pay, Klarna und EPS einschalten. Erst im Testmodus eine Bestellung durchspielen.
5. **Print-on-Demand:** Wenn du dich für einen Anbieter entschieden hast, dessen Plugin installieren
   (z. B. Printful oder Gelato) und die Produkte anlegen. Die Startseite zeigt automatisch die beliebtesten.
6. **Instagram-Bio:** Link auf `halbmotiviert.de` setzen.
7. **Öffnen:** Wenn alles steht, `./launch.sh`.

Für mehr Schutz kannst du `/wp-admin` und `/wp-login.php` zusätzlich mit **Cloudflare Access**
hinter einen E-Mail-Login legen. Den Rest des Shops dabei nicht einschließen.

## Wartung

Alle Befehle im Ordner `~/www/halbmotiviert/shop`.

| Was | Befehl |
|---|---|
| Status | `docker compose ps` |
| Logs | `docker compose logs -f wordpress` |
| Tunnel-Logs | `docker compose logs -f tunnel` |
| Update dieses Repositorys | `git pull && ./setup.sh` |
| Neue Docker-Images | `docker compose pull && docker compose up -d` |
| WP-CLI | `./wp.sh <befehl>`, z. B. `./wp.sh plugin update --all` |
| Backup jetzt | `./backup.sh` |
| Shop öffnen | `./launch.sh` |

**Tägliches Backup** um 3:30 Uhr einrichten mit `crontab -e` und dieser Zeile:

```
30 3 * * * /home/ap/www/halbmotiviert/shop/backup.sh >> /home/ap/www/halbmotiviert/shop/backups/backup.log 2>&1
```

Die Backups liegen auf demselben Server. Lade sie ab und zu herunter, z. B. per FileZilla aus `shop/backups/`.

## Wenn etwas nicht klappt

- **Seite lädt nicht:** `docker compose logs tunnel`. Fehler zum Token heißt: `CLOUDFLARE_TUNNEL_TOKEN` prüfen.
  *Bad Gateway* heißt: Die Service-URL im Tunnel muss genau `http://wordpress:80` sein.
- **Endlose Weiterleitung beim Login:** In Cloudflare unter **SSL/TLS** den Modus auf **Full** stellen.
- **Bestellmails kommen nicht an:** SMTP fehlt, siehe „Nach der Einrichtung“, Punkt 3.
