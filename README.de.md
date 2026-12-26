<img src="docs/icon.png" width="96" alt="">

# Raidboard

[English](README.md) · Deutsch · [Español](README.es.md)

Android-App für Unraid®-Server: Speicher, Freigaben, Docker-Container, virtuelle Maschinen, Einstellungen, Terminal und
Meldungen.
Kostenlos, Open Source, ohne Konto und ohne Tracking. Die App gibt es auf Deutsch, Englisch und Spanisch.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-unterstützen-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/phil1998n)

<a href="https://youtu.be/dcNV1ej21vc"><img src="docs/screenshots/de/video.webp" width="97%" alt="Raidboard-Video auf YouTube ansehen"></a>

<p>
<img src="docs/screenshots/de/overview.webp" width="19%" alt="Übersicht">
<img src="docs/screenshots/de/storage.webp" width="19%" alt="Speicher">
<img src="docs/screenshots/de/containers.webp" width="19%" alt="Container">
<img src="docs/screenshots/de/manage.webp" width="19%" alt="Verwaltung">
<img src="docs/screenshots/de/widget.webp" width="19%" alt="Widget für den Startbildschirm">
</p>

## Was die App kann

- **Übersicht:** Zustand des Servers, freier Platz, CPU, Arbeitsspeicher, Temperaturen, Netzwerk und USV (apcupsd oder NUT-Plugin). Das Wichtigste auch als Widget für den Startbildschirm und als Kachel in den Schnelleinstellungen
- **Speicher:** Array, Pools, Freigaben und jede Platte mit Belegung, Temperatur und Lesefehlern. Array starten und
  stoppen, auch verschlüsselt, Parität prüfen und frühere Prüfungen ansehen, Mover starten, Platten schlafen legen, SMART-Werte lesen
- **Container und VMs:** starten, stoppen und neu starten, auch mehrere Container auf einmal, Container aktualisieren, Lieblinge anheften, Speicherbedarf samt Log ansehen, ganze Logs durchsuchen und speichern, Konsole im Container, Weboberflächen öffnen
- **Verwaltung:** Freigaben bearbeiten, Server neu starten, herunterfahren oder im Heimnetz einschalten (Wake-on-LAN), SSH-Terminal, dazu Einstellungen, Plugins
  und Apps über Unraids eigene Weboberfläche in der App
- **Dateien:** Freigaben über SSH durchsuchen, Dateien ansehen, hoch- und herunterladen, umbenennen, verschieben und löschen, mit Papierkorb. Dateien aus anderen Apps direkt in eine Freigabe teilen
- **Meldungen:** Warnungen von Unraid lesen und archivieren, auf Wunsch auch als Benachrichtigung aufs Handy
- **Mit dem freiwilligen [Raidboard-Plugin](https://github.com/phil1998n/Raidboard_plugin) auf deinem Server:** verschlüsselte Sofortmeldungen, Verlauf über Wochen, Prognose, wenn der Platz knapp wird,
  geplante Aktionen, Werte für Grafikkarte, Lüfter und ZFS, SMART-Werte ohne Platten zu wecken, verfügbare Plugin-Updates, Server im Heimnetz finden.
  Alles andere geht auch ohne
- **Sicherheit:** Rückfragen, die den Server nennen, „Nur ansehen“ und App-Sperre mit Fingerabdruck, Gesicht oder Displaysperre
- **Nach deinem Geschmack:** hell, dunkel oder wie im System, Bereiche der Übersicht umsortieren oder ausblenden,
  untere Leiste anpassen
- **Mehrere Server** und ein Demo-Server mit erfundenen Daten zum Ausprobieren

**Getestet:** Raidboard läuft auf einem echten Handy mit einem echten Server (Unraid 7.4.1), auch Freigaben speichern,
Array-Stopp, Neustart, Herunterfahren, Mover, Plattenschlaf, SMART-Werte, Wake-on-LAN und das Plugin mit Sofortmeldungen
und einer geplanten Aktion. Der Dateimanager, das Starten eines verschlüsselten Arrays, geplantes Neustarten und Herunterfahren sowie
ZFS-Werte sind bisher nur an nachgestellten Servern getestet.

Raidboard ist ein unabhängiges Projekt und stammt nicht von Lime Technology, Inc. Unraid® ist eine eingetragene Marke von
Lime Technology, Inc.

## Voraussetzungen

- Android 8 oder neuer
- Unraid 7.2 oder neuer (ab da ist die offizielle GraphQL-API eingebaut)

## Installation

1. Lade die APK aus dem [neuesten Release](https://github.com/phil1998n/Raidboard/releases/latest) auf dein Handy.
2. Öffne sie. Falls Android nachfragt, erlaube deinem Browser oder Dateimanager, Apps zu installieren.

Eine Fassung für Google Play ist in Vorbereitung. Sie hat dieselbe Signatur, du kannst also wechseln, ohne die App neu zu
installieren oder deine Server neu einzurichten.

Um den Download zu prüfen, vergleiche den SHA-256-Fingerabdruck des Signaturzertifikats, zum Beispiel mit
`apksigner verify --print-certs`:

```
d37f0f03bfb00aeff3e8e3577e534b91245441d2f485873086ea0e1193b64520
```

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
  Root-Passwort an. Gemerkt wird es nur über HTTPS und nur, wenn du willst. Auch eine USV am NUT-Plugin braucht diese Anmeldung. Terminal und Dateimanager nutzen SSH mit bestätigtem Serverschlüssel.
- Für unterwegs eignen sich Tailscale oder WireGuard. Stell deinen Server nicht offen ins Internet.
- Sofortmeldungen sind aus, bis du das Handy verbindest. Dein Server verschlüsselt sie für dieses Handy, Google stellt sie nur zu.
- Schlafende Platten schlafen weiter: Die App nutzt nur Abfragen, die sie nicht aufwecken. Wecken kannst du eine Platte selbst.

Mehr dazu in der [Datenschutzerklärung](PRIVACY.md#datenschutzerklärung-für-raidboard) und in [SECURITY.md](SECURITY.md)
(Englisch).

## Verwendete Technik

- [Kotlin](https://kotlinlang.org), [Jetpack Compose](https://developer.android.com/compose) und Material 3 für die Oberfläche
- [Apollo Kotlin](https://github.com/apollographql/apollo-kotlin) für die offizielle GraphQL-API von Unraid,
  [OkHttp](https://square.github.io/okhttp/) für die Verbindungen
- [JSch](https://github.com/mwiede/jsch) für SSH, [ConnectBot termlib](https://github.com/connectbot/termlib) für das Terminal
- Android Keystore für API-Schlüssel, Passwörter und den SSH-Schlüssel
- Tests mit JUnit, Robolectric, MockWebServer und Apache MINA SSHD, bei jedem Pull Request auch auf
  Emulatoren mit Android 8 und 16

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

## Unterstützen

Raidboard ist kostenlos und werbefrei. Wenn dir die App gefällt, kannst du mir auf
**[Ko-fi](https://ko-fi.com/phil1998n)** einen Kaffee spendieren. Das ist freiwillig und schaltet nichts frei: Alle
Funktionen sind kostenlos.

## Credits

Idee und Entwicklung: **Philipp Niebler** ([phil1998n](https://github.com/phil1998n))

## Lizenz

Copyright (C) 2026 Philipp Niebler. Raidboard steht unter der [GNU GPL 3.0](LICENSE) mit
[Zusatzregeln](ADDITIONAL-TERMS.md). Kurz gesagt:

- Du darfst Raidboard nutzen, untersuchen, ändern und weitergeben, auch kommerziell.
- Gibst du es weiter, verändert oder nicht, musst du den vollständigen Quellcode unter derselben Lizenz bereitstellen.
- Die Credits bleiben erhalten, im Quellcode und in der App.
- Veränderte Fassungen müssen als geändert erkennbar sein und brauchen einen eigenen Namen, ein eigenes Symbol und eine
  eigene App-ID.

Verbindlich sind die englischen Lizenztexte, nicht diese Zusammenfassung.
