# Notbetreuung Kita

Web-App zur Koordination der Notbetreuung einer eingruppigen Kita – mit Supabase als Datenbank und Login.

## Ablauf

- Die Kinder sind in **Team A** und **Team B** eingeteilt. An jedem Notbetreuungstag ist ein Team dran.
- Eltern des Tagesteams melden **„Kommt“** oder **„Kein Bedarf“**. Ohne Antwort bleibt der Platz reserviert.
- Jedes „Kein Bedarf“ macht einen Platz frei. Kinder des anderen Teams können ihn **anfragen**.
- Gibt es mehr Anfragen als freie Plätze, wird **gelost** (bei gesetzter Frist erst danach). Das Los zieht der Server,
  einmalig und für alle sichtbar. Die Reihenfolge ist zugleich die **Nachrückliste**.
- In der **Tauschbörse** gibt ein Kind seinen Tag ab und bekommt dafür den Tag eines Kindes aus dem anderen Team.
- Pro Tag lässt sich eine Übersicht als Text kopieren, z. B. für den Eltern-Chat.

## Rollen

| Rolle    | Wie man sie bekommt | Darf |
|----------|---------------------|------|
| Admin    | Die **erste Person, die sich anmeldet**, wird automatisch Admin. Weitere Admins vergibt ein Admin. | alles, auch Rollen vergeben |
| Vorstand | Person meldet sich einmal an, Admin stellt sie unter *Verwaltung → Konten und Rollen* auf „Vorstand“ | Kinder, Eltern-Adressen und Tage verwalten, Losergebnis zurücksetzen, vor Fristende losen, für jedes Kind antworten |
| Eltern   | Vorstand trägt die E-Mail-Adresse beim Kind ein | nur für das **eigene Kind** antworten, Plätze anfragen, tauschen, losen (nach Frist) |

Wer sich mit einer Adresse anmeldet, die keinem Kind zugeordnet ist, sieht nichts außer dem Hinweis, sich beim Vorstand zu melden.
Alle Regeln werden in der Datenbank durchgesetzt (Row Level Security), nicht nur in der Oberfläche.

## Einrichtung (ca. 15 Minuten)

### 1. Supabase-Projekt anlegen
1. Auf [supabase.com](https://supabase.com) kostenlos registrieren und ein neues Projekt anlegen
   (Region am besten **Frankfurt (eu-central-1)**).
2. Im Projekt links **SQL Editor** öffnen, den kompletten Inhalt von [`supabase/schema.sql`](supabase/schema.sql)
   einfügen und **Run** klicken. Das Skript kann gefahrlos mehrfach ausgeführt werden (z. B. nach Updates).

### 2. Login einstellen
Unter **Authentication**:
1. **URL Configuration** → *Site URL* auf die Adresse setzen, unter der die App später läuft
   (z. B. `https://<name>.github.io/kita-notbetreuung/`), und dieselbe Adresse bei *Redirect URLs* eintragen.
2. **Emails → Templates → Magic Link**: Damit Eltern sich auch mit einem Code anmelden können
   (praktisch, wenn der Link im falschen Browser aufgeht), im Text zusätzlich `Dein Code: {{ .Token }}` einfügen.
3. **Wichtig:** Der eingebaute E-Mail-Versand von Supabase schafft nur sehr wenige Mails pro Stunde.
   Für eine ganze Elternschaft unter **Emails → SMTP Settings** einen eigenen Mail-Server eintragen
   (z. B. das Postfach des Vereins oder einen Dienst wie Brevo oder Resend).

### 3. Zugangsdaten eintragen
Unter **Project Settings → API** (bzw. *API Keys*) die **Project URL** und den **anon / publishable key**
in [`config.js`](config.js) eintragen. Dieser Schlüssel ist öffentlich gedacht – geschützt werden die Daten
durch die Regeln in `schema.sql`. Den *service_role / secret key* **niemals** eintragen.

### 4. Veröffentlichen
Die App besteht nur aus statischen Dateien (`index.html`, `config.js`) und kann überall gehostet werden:
- **GitHub Pages**: *Settings → Pages → Branch `main`, Ordner `/`*. Bei kostenlosem GitHub-Konto nur für öffentliche Repositories.
  Das ist unbedenklich: Im Code stehen keine Kinderdaten, die liegen geschützt in Supabase.
- **Netlify** oder **Cloudflare Pages**: kostenlos, auch mit privatem Repository (Repository verbinden, kein Build-Befehl, Ausgabeordner `/`).

### 5. Loslegen
1. Selbst als Erste*r anmelden → du bist Admin.
2. Unter *Verwaltung* Kita-Namen, Kinder (mit Team) und bei jedem Kind die E-Mail-Adressen der Eltern eintragen.
3. Vorstandsmitglieder bitten, sich einmal anzumelden, und ihnen dann die Rolle „Vorstand“ geben.
4. Notbetreuungstage anlegen und den Link an die Eltern schicken.

## Technik

- `index.html` – komplette App (HTML, CSS, JavaScript, kein Build-Schritt), lädt
  [supabase-js](https://github.com/supabase/supabase-js) 2.119.2 von jsDelivr.
- `config.js` – Supabase-Adresse und öffentlicher Schlüssel.
- `supabase/schema.sql` – Tabellen, Zugriffsregeln, Server-Funktionen und Live-Aktualisierung.

### Datenmodell

| Tabelle       | Inhalt |
|---------------|--------|
| `settings`    | Name der Kita |
| `profiles`    | ein Eintrag pro Konto: E-Mail, Rolle (`admin`, `vorstand`, `eltern`) |
| `kids`        | Name, Team (`A`/`B`) |
| `kid_parents` | welche E-Mail-Adressen zu welchem Kind gehören |
| `days`        | Datum, Team, Plätze (leer = Teamgröße), Rückmeldefrist, Hinweis |
| `entries`     | Rückmeldung pro Tag und Kind: `need` (kommt), `none` (kein Bedarf), `want` (fragt freien Platz an) |
| `draws`       | Losergebnis pro Tag (Reihenfolge = Nachrückliste) |
| `swaps`       | Tauschangebote: Kind 1 gibt Tag 1 ab und bekommt Tag 2 von Kind 2 |

Server-Funktionen (`do_draw`, `accept_swap`, `cancel_swap`) laufen atomar in der Datenbank,
damit z. B. nicht zweimal gelost oder ein Tausch doppelt angenommen werden kann.
