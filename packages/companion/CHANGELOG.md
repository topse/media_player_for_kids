# Changelog – Companion

## 2.20.0 - 2026-12-31

- „Versteckt“ wird beim Import einer einzelnen Datei übernommen
- Cover eines Eintrags per Knopf als Ordner-Cover übernehmen
- Import kann abgebrochen werden
- Import schneller: Umwandlung und Lautstärkeanalyse laufen parallel
- Ferien- und Feiertagskalender mit ICS-Import, in Hörregeln als „Ferien & Feiertage“ wählbar
- Benötigt CouchDB ab Version 3.5
- Verständliche Meldung bei der Anmeldung an einem zu alten CouchDB-Server
- Frage nach der Komprimierung nur noch einmal je Import
- Nicht importierte Dateien werden gesammelt gemeldet, mit passendem Grund
- Import bricht einen Eintrag ab, wenn seine Titel zwischenzeitlich gelöscht wurden
- Anmeldefehler auf Deutsch
- Ein defekter Termin bricht den ICS-Import nicht mehr ab
- Mono-Erkennung beim Komprimieren unabhängig vom Dateinamen
- „Sichtbar bis“ wird nicht mehr automatisch gelöscht, abgelaufene Titel bleiben verborgen

## 2.16.8 - 2026-11-21

- Material-Lokalisierung für Deutsch korrekt eingebunden (Dialoge, Datumsauswahl)
- Neuer „Über“-Dialog mit Version und Lizenzen

## 2.16.2 – 2026-11-19

- Cover aus der Zwischenablage einfügen über `pasteboard` statt `super_clipboard`
- Cover werden vor dem Speichern geprüft, nur echte Bilder werden gespeichert
- Fehler beim Speichern eines Covers werden angezeigt
