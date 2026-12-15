# Notbetreuung Kita

Web-App zur Koordination der Notbetreuung einer eingruppigen Kita.

## Ablauf

- Die Kinder sind in **Team A** und **Team B** eingeteilt. An jedem Notbetreuungstag ist ein Team dran.
- Eltern des Tagesteams melden **„Kommt“** oder **„Kein Bedarf“**. Ohne Antwort bleibt der Platz reserviert.
- Jedes „Kein Bedarf“ macht einen Platz frei. Kinder des anderen Teams können ihn **anfragen**.
- Gibt es mehr Anfragen als freie Plätze, wird **gelost** (nach der Rückmeldefrist). Die ausgeloste Reihenfolge ist zugleich die **Nachrückliste**.
- In der **Tauschbörse** gibt ein Kind seinen Tag ab und bekommt dafür den Tag eines Kindes aus dem anderen Team.
- Pro Tag lässt sich eine Übersicht als Text kopieren, z. B. für den Eltern-Chat.

## Rollen

| Rolle    | Darf |
|----------|------|
| Admin    | alles |
| Vorstand | Kinder, Teams und Notbetreuungstage verwalten, Losergebnis zurücksetzen |
| Eltern   | Rückmelden, freie Plätze anfragen, tauschen, losen (nach Frist) |

## Technik

Eine einzelne Datei: `index.html` (HTML, CSS, JavaScript, keine Build-Schritte).

Die Daten (Kinder, Tage, Rückmeldungen, Lose, Tausche) liegen aktuell in der
gemeinsamen Datenbank eines Claude-Artifacts (`claude.use("db")`), die Rollen kommen
aus dessen Teilen-Menü (`claude.use("user")`). Außerhalb von claude.ai zeigt die Seite
deshalb nur „Datenbank nicht erreichbar“. Für eigenes Hosting (z. B. GitHub Pages)
muss die Datenschicht durch ein eigenes Backend ersetzt werden (z. B. Supabase oder Firebase).

### Datenmodell

| Pfad                    | Inhalt |
|-------------------------|--------|
| `config/main`           | `{ name, kids: [{ id, name, team }] }` |
| `days/<YYYY-MM-DD>`     | `{ date, team, places, deadline, note }` |
| `entries/<tag>_<kind>`  | `{ day, kid, s: "need" \| "none" \| "want", t }` |
| `draws/<tag>`           | `{ order: [kindIds], at, free }` |
| `swaps/<id>`            | `{ k1, d1, d2, k2, st: "open" \| "ok" \| "x", t }` |
