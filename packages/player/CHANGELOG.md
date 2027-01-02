# Changelog – Player

## 2.22.2 - 2027-1202
- upgrade dependencies
- use dart_couch 2.4.0

## 2.20.0 - 2026-12-31
- Cover wird im Querformat auch auf Handys angezeigt
- Hörregeln berücksichtigen Ferien und Feiertage
- Benötigt CouchDB ab Version 3.5
- Flüssigere Bedienung während der Synchronisation
- Synchronisationsfehler (z. B. Speicher voll) werden beim ersten Abgleich angezeigt
- „Erneut versuchen“ nach einem Fehler beim Anmelden
- Dialoge der Anmeldung und Synchronisation auf Deutsch
- Gehörte Zeit geht nicht mehr verloren, wenn der Companion währenddessen das Hörprotokoll ändert
- „Max. verschiedene Titel“ zusammen mit anderen Regeln bricht den erlaubten Titel nicht mehr ab
- Alte Hörzeiten gehen beim Archivieren nicht mehr verloren
- Fehlende oder beschädigte Audiodatei schließt den Player, statt endlos zu laden
- Player schließt auch dann, wenn die Admin-Einstellungen darüber geöffnet sind
- „Erneut versuchen“, wenn der Start nach der Profilwahl fehlschlägt
- Eine erlaubte Oder-Regel ohne Zeitlimit bricht die Wiedergabe nicht mehr ab
- Titel, die gar nicht abgespielt wurden, bleiben „neu“

## 2.18.2 - 2026-12-06
- Hörbuch, das bei ausgeschaltetem Display zu Ende läuft, wird als fertig markiert und der Player beim Aufwachen geschlossen

## 2.18.0 - 2026-12-01
- Bluetooth-Lautstärkebegrenzung funktioniert jetzt auch unter Android 8
- Notfall-Overrides der Hörregeln direkt in den Admin-Einstellungen

## 2.16.6 - 2026-11-22
- Performance fixes here and dart_couch

## 2.16.4 - 2026-11-21
- Absturz beim ersten Start auf deutschsprachigen Geräten behoben (Admin-Passwort-Dialog)
- Beim Übernehmen eines Profils wird der Synchronisationsfortschritt angezeigt, Fehler (z. B. Speicher voll) werden gemeldet

## 2.16.2 – 2026-11-19
- Bestehendes Profil auf einem Ersatzgerät weiterverwenden
- Warten auf die Übertragung der Profildaten nach der Übernahme
- Kein ungewolltes Profil mehr beim ersten Start
- Fehler beim Profilstart werden angezeigt statt endlos zu laden
- Android-Build auf Flutter 3.50 aktualisiert (Gradle 9.5, AGP 9.3, eingebautes Kotlin)
- `package_info_plus` 10.2.2, `wakelock_plus` 1.8.0
