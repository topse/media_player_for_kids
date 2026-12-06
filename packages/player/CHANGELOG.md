# Changelog – Player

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
