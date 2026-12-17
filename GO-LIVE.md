# Checkliste bis zum Start

Was `setup.sh` automatisch einstellt, ist mit ⚙️ markiert. Alles andere geht nur in deinen Konten
(Microsoft 365, Stripe, Cloudflare, Rechtstexte-Dienst) und ist Schritt für Schritt beschrieben.

Ausgangslage: Einzelunternehmen in Österreich, Kleinunternehmer, Verkauf an Privatkunden in AT und DE,
Produktion und Versand über Shirtigo.

---

## 1. Update einspielen

In `.env` neu eintragen (siehe `.env.example`):

```
TAX_MODE=kleinunternehmer
SHOP_EMAIL=hello@halbmotiviert.de
MAIL_FROM=noreply@halbmotiviert.de
MAIL_FROM_NAME=halbmotiviert
```

Dazu kommen die drei `M365_…`-Werte aus Punkt 2. Dann:

```bash
cd ~/www/halbmotiviert/shop
git pull
docker compose up -d
./setup.sh
```

⚙️ Danach gilt:
- Admin-Mails, neue Bestellungen, Stornos und Lagerwarnungen gehen an `hello@`.
- Alle Mails an Kunden kommen von `noreply@` mit Antwortadresse `hello@`. Antwortet ein Kunde, landet es bei dir.
- Keine Umsatzsteuer auf Preisen, Germanized zeigt den Kleinunternehmer-Hinweis.
- Zwei-Faktor-Anmeldung ist installiert. Einschalten musst du sie selbst, siehe Punkt 6.
- Keine Tracking-Cookies: Die WooCommerce-Bestellherkunft ist aus, keine Daten gehen an WooCommerce.com.

---

## 2. E-Mail über Microsoft 365

`hello@` und `noreply@` sind freigegebene Postfächer. Die haben keine Lizenz und kein Passwort, man kann sich also
nicht mit ihnen anmelden. Der Shop meldet sich deshalb selbst als App bei Microsoft an und verschickt über
Microsoft Graph, ohne SMTP. Das erledigt `mu-plugins/halbmotiviert-graph-mail.php`, ohne zusätzliches Plugin.

Die App darf **nur als `noreply@` senden**, nicht als irgendein anderes Postfach der Firma. Das regelt Schritt C.

### A. App registrieren (https://entra.microsoft.com, als globaler Admin)

1. **Anwendungen › App-Registrierungen › Neue Registrierung**
   - Name: `halbmotiviert Shop`
   - Kontotypen: **Nur Konten in diesem Organisationsverzeichnis**
   - Umleitungs-URI: leer lassen
2. Auf der Übersichtsseite notieren: **Anwendungs-ID (Client)** und **Verzeichnis-ID (Mandant)**.
3. **Zertifikate & Geheimnisse › Neuer geheimer Clientschlüssel**, Beschreibung `VPS`, Ablauf 24 Monate.
   Den **Wert** sofort kopieren, er wird nur einmal angezeigt. Kalendereintrag 2 Wochen vor Ablauf.
4. **API-Berechtigungen:** hier **nichts** hinzufügen. Steht dort `User.Read`, darf es bleiben.
   Würdest du hier `Mail.Send` als Anwendungsberechtigung erteilen, dürfte die App als **jedes** Postfach senden.
5. **Unternehmensanwendungen** › `halbmotiviert Shop` öffnen und die **Objekt-ID** notieren.
   Achtung: Das ist eine andere ID als auf der Seite der App-Registrierung.

### B. In die `.env` auf dem VPS eintragen

```
M365_TENANT_ID=<Verzeichnis-ID>
M365_CLIENT_ID=<Anwendungs-ID>
M365_CLIENT_SECRET=<Wert des geheimen Schlüssels>
```

### C. Senderecht nur für `noreply@` (Exchange Online PowerShell)

Auf einem Windows-PC mit PowerShell oder in der **Cloud Shell** im Microsoft 365 Admin Center (Symbol `>_`):

```powershell
Install-Module ExchangeOnlineManagement -Scope CurrentUser   # nur einmal, in der Cloud Shell nicht nötig
Connect-ExchangeOnline

$appId    = "<Anwendungs-ID>"
$objectId = "<Objekt-ID aus Unternehmensanwendungen>"

New-ServicePrincipal -AppId $appId -ObjectId $objectId -DisplayName "halbmotiviert Shop"
New-ManagementScope -Name "halbmotiviert Shop Absender" -RecipientRestrictionFilter "PrimarySmtpAddress -eq 'noreply@halbmotiviert.de'"
New-ManagementRoleAssignment -App $appId -Role "Application Mail.Send" -CustomResourceScope "halbmotiviert Shop Absender"

# Prüfen: noreply@ muss InScope = True zeigen, hello@ False
Test-ServicePrincipalAuthorization -Identity $appId -Resource noreply@halbmotiviert.de | Format-Table
Test-ServicePrincipalAuthorization -Identity $appId -Resource hello@halbmotiviert.de | Format-Table
```

Microsoft braucht **30 Minuten bis 2 Stunden**, bis die Berechtigung greift. Vorher kommt beim Test
`ErrorAccessDenied`, das ist dann normal.

### D. Starten und testen

```bash
cd ~/www/halbmotiviert/shop
docker compose up -d                 # übernimmt die neuen Werte aus der .env
./wp.sh halbmotiviert-mail test deine.adresse@gmail.com
```

- **Erfolg:** Die Mail kommt von `halbmotiviert <noreply@halbmotiviert.de>`. Klickst du auf Antworten, geht die Antwort an `hello@`.
  In Gmail **⋮ › Original anzeigen**: SPF, DKIM und DMARC müssen **PASS** zeigen. Gesendete Mails findest du
  im Ordner „Gesendete Elemente“ von `noreply@`.
- **Fehlermeldungen:**
  - `ErrorAccessDenied`: Schritt C fehlt oder greift noch nicht.
  - `invalid_client`: Schlüssel falsch oder abgelaufen.
  - `AADSTS700016`: Anwendungs-ID oder Verzeichnis-ID falsch.
- **Fehler im laufenden Betrieb:** `docker compose logs wordpress | grep halbmotiviert-mail`
- **Schlüssel erneuern:** In Entra einen neuen Schlüssel anlegen, in die `.env` eintragen, `docker compose up -d`
  ausführen, dann den alten Schlüssel löschen.

## 3. DNS für E-Mail (Cloudflare › DNS)

Damit Bestellmails nicht im Spam landen. Alle Einträge bleiben **DNS only** (graue Wolke).

| Typ | Name | Inhalt |
|---|---|---|
| TXT | `@` | `v=spf1 include:spf.protection.outlook.com -all` |
| CNAME | `selector1._domainkey` | Wert aus dem Microsoft Defender Portal |
| CNAME | `selector2._domainkey` | Wert aus dem Microsoft Defender Portal |
| TXT | `_dmarc` | `v=DMARC1; p=none; rua=mailto:hello@halbmotiviert.de` |

- **SPF:** Gibt es schon einen TXT-Eintrag mit `v=spf1`, nicht doppelt anlegen, sondern ergänzen.
  Pro Domain darf es nur einen geben.
- **DKIM:** https://security.microsoft.com › **E-Mail und Zusammenarbeit › Richtlinien und Regeln ›
  Bedrohungsrichtlinien › E-Mail-Authentifizierungseinstellungen › DKIM** › `halbmotiviert.de`.
  Die beiden angezeigten CNAME-Einträge in Cloudflare anlegen, dann dort **Aktivieren**.
- **DMARC:** Nach 2 Wochen ohne Probleme `p=none` auf `p=quarantine` ändern.

## 4. Zahlungen mit Stripe

1. Stripe-Konto als **Einzelunternehmen, Österreich** anlegen, mit deinen echten Daten. Stripe prüft sie.
2. **Zwei-Faktor-Anmeldung** im Stripe-Konto einschalten.
3. **Einstellungen › Öffentliche Details:** Abrechnungstext `HALBMOTIVIERT`, Support-E-Mail `hello@`.
4. Im Shop **WooCommerce › Einstellungen › Zahlungen › Stripe › Verbinden**. Das Plugin richtet den Webhook selbst ein.
   Im Stripe-Dashboard unter **Entwickler › Webhooks** prüfen, dass der Endpunkt `https://halbmotiviert.de/…wc_stripe` aktiv ist.
5. Zahlungsarten: **Karte, Apple Pay, Google Pay, EPS** (in AT verbreitet). Klarna optional, kostet mehr Gebühr.
   SEPA-Lastschrift lieber nicht: Rücklastschriften sind bei kleinen Beträgen teuer.
6. **Radar** (Betrugsschutz) ist automatisch an. Unter **Radar › Regeln** die Regel
   „Blockieren, wenn die CVC-Prüfung fehlschlägt“ aktiv lassen.
7. **Testmodus**: eine Testbestellung mit Karte `4242 4242 4242 4242`, beliebiges Datum in der Zukunft, beliebige CVC.
   Danach eine Testbestellung mit 3-D-Secure-Karte `4000 0027 6000 3184`.

## 5. Rechtstexte (IT-Recht Kanzlei, Paket „Online-Shop Österreich“)

Die Seiten gibt es schon mit festen Adressen: `/impressum/`, `/datenschutz/`, `/agb/`, `/widerrufsbelehrung/`.

1. Paket für Österreich buchen. Darin sind AGB, Widerrufsbelehrung samt Muster-Formular, Datenschutzerklärung,
   Impressum und Update-Service mit Haftung.
2. Im Shop das Plugin **AGB-Schnittstelle der IT-Recht Kanzlei** installieren und mit dem Mandantenportal verbinden.
   Die Texte den vorhandenen Seiten zuweisen. Die Platzhalter werden dabei ersetzt.
3. Im Fragenkatalog des Dienstes angeben:
   - **Verkäufer:** Einzelunternehmen Österreich, **Kleinunternehmer**, Verkauf an Verbraucher in AT und DE
   - **Ware:** bedruckte Textilien und Tassen, Druck auf Bestellung, aber **Standardmotive**.
     Das Widerrufsrecht gilt deshalb normal, es ist keine Sonderanfertigung nach Kundenwunsch.
   - **Zahlungsarten:** Stripe (Karte, Apple Pay, Google Pay, EPS, ggf. Klarna)
   - **Versand:** durch Shirtigo aus Deutschland, nach AT und DE
   - **Dienstleister für die Datenschutzerklärung:**
     | Dienst | Wofür | Datenübermittlung |
     |---|---|---|
     | dein VPS-Anbieter | Hosting von Shop und Datenbank | EU |
     | Cloudflare | Weiterleitung, Schutz, HTTPS | USA, EU-US Data Privacy Framework |
     | Stripe | Zahlungen, Betrugsprävention | EU und USA |
     | Shirtigo | Produktion und Versand (Name, Lieferadresse) | Deutschland |
     | Microsoft 365 | E-Mail | EU-Datengrenze |
     - keine Analyse-Tools, kein Tracking, keine Google Fonts von Google-Servern (die Schriften liegen auf dem eigenen Server)
     - Cookies nur technisch notwendige: Warenkorb, Login, Betrugsprävention von Stripe an der Kasse
     - Instagram nur als Link, keine eingebetteten Inhalte
     - Login-Schutz speichert IP-Adressen fehlgeschlagener Anmeldungen
4. **Auftragsverarbeitungsverträge (AVV)** abschließen und ablegen:
   Shirtigo (im Cockpit oder beim Support anfragen), VPS-Anbieter (Kundenbereich),
   Cloudflare (Dashboard › Konfiguration › DPA), Stripe und Microsoft (Teil der Verträge, nur ablegen).
5. **Impressum** braucht in Österreich (E-Commerce-Gesetz und Mediengesetz) unter anderem:
   Name, Geschäftsanschrift, E-Mail, Telefonnummer, Unternehmensgegenstand, GISA-Zahl, zuständige Gewerbebehörde,
   Mitgliedschaft in der WKO mit Verweis auf die Gewerbeordnung. Eine UID-Nummer nur, wenn du eine hast.
   Der Dienst fragt das alles ab.
6. **Versand und Zahlung** (`/versand-und-zahlung/`) selbst schreiben: Versandkosten nach AT und DE, Lieferzeit
   inklusive Produktionszeit bei Shirtigo, Zahlungsarten.
7. **Germanized**, unter WooCommerce › Einstellungen › Germanized:
   - **E-Mails › Anhänge:** AGB und Widerrufsbelehrung samt Formular an die Bestellbestätigung hängen.
     Pflicht: Der Vertrag muss dem Kunden „auf einem dauerhaften Datenträger“ bestätigt werden.
   - **Steuern › Kleinunternehmerregelung:** Den Hinweistext auf die österreichische Regel umstellen:
     „Umsatzsteuerbefreit – Kleinunternehmer gemäß § 6 Abs. 1 Z 27 UStG“. Standardmäßig steht dort die deutsche (§ 19 UStG).
   - **Lieferzeiten** für alle Produkte, **Herstellerangaben (GPSR)** pro Produkt, Angaben dazu bei Shirtigo erfragen.
   - **Checkout:** Button „Zahlungspflichtig bestellen“ und Checkbox für AGB und Widerruf aktiv lassen.

## 5a. Steuern im Blick behalten

- Als Kleinunternehmer gilt die Befreiung für Umsätze in Österreich.
- **Verkäufe an Privatkunden in Deutschland:** Ab **10.000 € netto im Jahr** (EU-weit zusammengerechnet) muss die deutsche
  Umsatzsteuer abgeführt werden, über das EU-OSS-Verfahren beim österreichischen Finanzamt. Dafür braucht es eine UID-Nummer.
- In WooCommerce unter **Analytics › Bestellungen** nach Land filtern und die Summe im Auge behalten.
- Vor dem Start einmal mit einer Steuerberatung oder der WKO absprechen.

## 6. Konten absichern

- **WordPress:** Profil › **Zwei-Faktor-Optionen** › Authenticator-App (TOTP) und Backup-Codes einrichten.
- **Microsoft 365, Stripe, Cloudflare, GitHub, Shirtigo:** jeweils Zwei-Faktor-Anmeldung an.
- **Cloudflare › Security › WAF › Custom rules › Create rule:** Der Admin-Login bekommt eine Browser-Prüfung,
  der Rest des Shops nicht.
  - Name: `Admin-Login schützen`
  - Expression (Edit expression):
    ```
    (http.request.uri.path eq "/wp-login.php") or (starts_with(http.request.uri.path, "/wp-admin/") and http.request.uri.path ne "/wp-admin/admin-ajax.php")
    ```
  - Action: **Managed Challenge**
  - Stripe-Webhooks, die Shirtigo-Schnittstelle (`/wp-json/`) und der Warenkorb sind davon nicht betroffen.
- **Backups:** Cronjob aus der README einrichten und die Backups regelmäßig herunterladen.

## 7. Abschlusstest vor dem Start

- [ ] Testbestellung im Stripe-Testmodus: Kunde bekommt Bestätigung von `noreply@`, mit AGB und Widerruf im Anhang
- [ ] `hello@` bekommt „Neue Bestellung“
- [ ] Antwort auf die Kundenmail landet bei `hello@`
- [ ] Bestellung kommt im Shirtigo-Cockpit an. Danach dort stornieren, damit nichts gedruckt wird
- [ ] Preise ohne MwSt.-Hinweis, mit Kleinunternehmer-Hinweis; Versandkosten nach AT und DE stimmen
- [ ] Gewährleistungs-Label auf Produktseite und an der Kasse sichtbar
- [ ] Alle Rechtstexte im Footer verlinkt und ohne Platzhalter
- [ ] Am Handy eine Bestellung mit Apple Pay oder Google Pay durchspielen
- [ ] Stripe auf **Live** umschalten
- [ ] `./launch.sh`
- [ ] Eine Woche später in Cloudflare **HSTS** einschalten (SSL/TLS › Edge Certificates)
