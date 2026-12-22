<img src="docs/icon.png" width="96" alt="">

# Raidboard

[English](README.md) · Deutsch · [Español](README.es.md)

Android-App für Unraid®-Server: Speicher, Freigaben, Docker-Container, virtuelle Maschinen, Einstellungen, Terminal und
Meldungen.
Kostenlos, Open Source, ohne Konto und ohne Tracking. Die App gibt es auf Deutsch, Englisch und Spanisch.

> Frühe Entwicklung, bisher mit Unraid 7.4.1 getestet. Raidboard ist ein unabhängiges Projekt und stammt nicht von
> Lime Technology, Inc. Unraid® ist eine eingetragene Marke von Lime Technology, Inc.

## Voraussetzungen

- Android 8 oder neuer
- Unraid 7.2 oder neuer (ab da ist die offizielle GraphQL-API eingebaut)

## So verbindet sich die App

Raidboard spricht direkt mit der Unraid-API auf deinem Server. Beim Hinzufügen gibst du den Zugriff entweder in der
WebGUI frei, dann entsteht ein eigener API-Schlüssel für die App, oder du fügst selbst einen Schlüssel ein.

- API-Schlüssel werden mit einem Schlüssel aus dem Android Keystore verschlüsselt und nicht in Sicherungen übernommen.
- Eine bestätigte Aktion läuft immer nur auf dem Server, der in der Rückfrage steht.
- Unbekannte Zertifikate werden nie stillschweigend angenommen. Du bestätigst den Fingerabdruck einmal, bei einer
  Änderung warnt die App.
- Weiterleitungen folgt die App nie mit dem API-Schlüssel.
- Unverschlüsseltes HTTP braucht deine ausdrückliche Zustimmung und geht nur mit privaten Adressen (Heimnetz oder VPN).
  Wer im selben Netz ist, kann den Schlüssel dann mitlesen. Nach jedem Netzwechsel prüft die App erst ohne Schlüssel,
  ob eine Unraid-API antwortet. Ein Gerät, das eine nachahmt, kann den Schlüssel trotzdem bekommen. Nimm lieber HTTPS.
- Freigaben bearbeiten, Einstellungen ändern und neu starten kann die API nicht. Dafür meldest du dich mit dem
  Root-Passwort an. Gemerkt wird es nur über HTTPS und nur, wenn du willst. Das Terminal nutzt SSH mit bestätigtem Serverschlüssel.
- Für unterwegs eignen sich Tailscale oder WireGuard. Stell deinen Server nicht offen ins Internet.
- Schlafende Platten schlafen weiter: Die App nutzt nur Abfragen, die sie nicht aufwecken.

Mehr dazu in der [Datenschutzerklärung](PRIVACY.md#datenschutzerklärung-für-raidboard) und in [SECURITY.md](SECURITY.md)
(Englisch).

## Selbst bauen

Du brauchst JDK 21 und das Android SDK.

```
./gradlew assembleDebug        # APK in app/build/outputs/apk/debug
./gradlew testDebugUnitTest    # Tests, auch mit nachgestelltem Unraid-Server
```

Wie der Code aufgebaut ist, steht in der [englischen Fassung](README.md#structure).

## Fremde Inhalte

- Schrift: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Symbole: [Phosphor](https://phosphoricons.com), MIT
- Programm-Logos: [Simple Icons](https://simpleicons.org), meist CC0, einige mit eigener Lizenz. Die Logos sind Marken
  ihrer Inhaber.
- 3D-Bilder: für dieses Projekt gerendert

Die Lizenztexte liegen in `licenses/` und stehen in der App unter Einstellungen, Lizenzen.

## Credits

Idee und Entwicklung: **Philipp Niebler** ([phil1998n](https://github.com/phil1998n))

Wenn dir Raidboard gefällt, kannst du die Entwicklung auf [Ko-fi](https://ko-fi.com/phil1998n) unterstützen. Das ist
freiwillig und schaltet nichts frei: Alle Funktionen sind kostenlos.

## Lizenz

Copyright (C) 2026 Philipp Niebler. Raidboard steht unter der [GNU GPL 3.0](LICENSE) mit
[Zusatzregeln](ADDITIONAL-TERMS.md). Kurz gesagt:

- Du darfst Raidboard nutzen, untersuchen, ändern und weitergeben, auch kommerziell.
- Gibst du es weiter, verändert oder nicht, musst du den vollständigen Quellcode unter derselben Lizenz bereitstellen.
- Die Credits bleiben erhalten, im Quellcode und in der App.
- Veränderte Fassungen müssen als geändert erkennbar sein und brauchen einen eigenen Namen, ein eigenes Symbol und eine
  eigene App-ID.

Verbindlich sind die englischen Lizenztexte, nicht diese Zusammenfassung.
