<img src="docs/icon.png" width="96" alt="">

# Raidboard für iPhone

[English](README.md) · Deutsch · [Español](README.es.md)

iPhone-App für Unraid®-Server: Speicher, Freigaben, Docker-Container, virtuelle Maschinen, Dateien, Terminal und Meldungen.
Kostenlos, Open Source, ohne Konto und ohne Tracking. Die App gibt es auf Deutsch, Englisch und Spanisch.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-unterstützen-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/phil1998n)

<a href="https://youtu.be/wDfocFYr0TM"><img src="docs/video.webp" width="97%" alt="Raidboard-Video auf YouTube ansehen"></a>

<p>
<img src="docs/screenshots/de/overview.jpg" width="16%" alt="Übersicht">
<img src="docs/screenshots/de/storage.jpg" width="16%" alt="Speicher">
<img src="docs/screenshots/de/containers.jpg" width="16%" alt="Container">
<img src="docs/screenshots/de/files.jpg" width="16%" alt="Dateien">
<img src="docs/screenshots/de/history.jpg" width="16%" alt="Verlauf">
<img src="docs/screenshots/de/log.jpg" width="16%" alt="Ganzes Container-Log">
</p>

<sub>Die Bilder zeigen erfundene Daten. Das Video zeigt die Android-App.</sub>

> **Die Fassung für den App Store ist in Vorbereitung.** Bis dahin kannst du die App [selbst bauen](#bauen). Du suchst die Android-App? Sie ist auf der [Hauptseite](https://github.com/phil1998n/Raidboard/blob/main/README.de.md).

## Was die App kann

- **Übersicht:** Zustand des Servers, freier Platz, CPU, Arbeitsspeicher, Temperaturen, Netzwerk und USV
- **Speicher:** Array, Pools, Freigaben und jede Platte mit Belegung, Temperatur und Lesefehlern. Array starten und stoppen, auch verschlüsselt,
  Parität prüfen und frühere Prüfungen ansehen
- **Container und VMs:** starten, stoppen, neu starten und pausieren, auch mehrere Container auf einmal, Container aktualisieren, Lieblinge anheften, ganze Logs live ansehen, durchsuchen und speichern, Konsole im Container, Weboberflächen öffnen
- **Dateien:** Freigaben über SSH durchsuchen, Dateien ansehen, hochladen, teilen, umbenennen, verschieben und löschen, mit Papierkorb
- **Verwaltung:** Server neu starten, herunterfahren oder im Heimnetz einschalten (Wake-on-LAN), SSH-Terminal, dazu Freigaben, Einstellungen, Plugins und Apps über Unraids eigene Weboberfläche in der App
- **Meldungen:** Warnungen von Unraid lesen und archivieren, auf Wunsch auch als Mitteilung auf dem iPhone. Wann im Hintergrund geprüft wird, entscheidet iOS
- **Mit dem freiwilligen [Raidboard-Plugin](https://github.com/phil1998n/Raidboard_plugin) auf deinem Server:** Verlauf über Wochen, Prognose, wenn der Platz knapp wird, geplante Aktionen, Werte für Grafikkarte, Lüfter und ZFS, Server im Heimnetz finden. Alles andere geht auch ohne
- **Sicherheit:** Rückfragen, die den Server nennen, „Nur ansehen“ und App-Sperre mit Face ID, Touch ID oder Code
- **Nach deinem Geschmack:** hell, dunkel oder wie im System, Bereiche der Übersicht umsortieren oder ausblenden
- **Mehrere Server** und eine Demo mit erfundenen Daten zum Ausprobieren

**Noch nicht in der iPhone-App:** Widget für den Startbildschirm, Sofortmeldungen sowie eigene Knöpfe für Mover und Plattenschlaf.

**Getestet:** Raidboard läuft auf einem echten iPhone mit einem echten Server, auch Live-Werte der Container über SSH und ganze Logs.
Die meisten Aktionen, die den Server verändern, sind bisher nur an nachgestellten Servern getestet. Die Prüfung unter iOS 18 steht noch aus.

Raidboard ist ein unabhängiges Projekt und stammt nicht von Lime Technology, Inc. Unraid® ist eine eingetragene Marke von
Lime Technology, Inc.

## Voraussetzungen

- iPhone mit iOS 18 oder neuer
- Unraid 7.2 oder neuer (ab da ist die offizielle GraphQL-API eingebaut)

## So verbindet sich die App

Raidboard spricht direkt mit der Unraid-API auf deinem Server. Beim Hinzufügen gibst du den Zugriff entweder auf der Seite deines
Servers frei, dann entsteht ein eigener API-Schlüssel für die App, oder du fügst selbst einen Schlüssel ein.

- API-Schlüssel liegen im Schlüsselbund dieses iPhones und werden nicht mit iCloud abgeglichen.
- Eine bestätigte Aktion läuft immer nur auf dem Server, der in der Rückfrage steht.
- Unbekannte Zertifikate werden nie stillschweigend akzeptiert. Du bestätigst den Server einmal, bei einer Änderung warnt die App.
- Unverschlüsseltes HTTP geht nur mit deiner ausdrücklichen Zustimmung. Andere im selben Netz können den Schlüssel dann mitlesen. Nimm besser HTTPS.
- Terminal und Dateien nutzen SSH mit bestätigtem Schlüssel des Servers. Das Root-Passwort wird nie gespeichert. Auf Wunsch ersetzt es ein Schlüssel im Sicherheitschip des iPhones, den du mit Face ID, Touch ID oder Code freigibst.
- Für den Zugriff von unterwegs nimm Tailscale oder WireGuard. Stelle deinen Server nicht offen ins Internet.

Mehr dazu in der [Datenschutzerklärung](PRIVACY.md#datenschutzerklärung-für-raidboard-auf-dem-iphone).

**CPU und RAM eines Containers bleiben leer?** Dann hängt vermutlich der API-Dienst von Unraid. Gib im Terminal `unraid-api restart` ein oder tippe auf **Werte über SSH anzeigen**.

## Bauen

Öffne `Raidboard.xcodeproj` in Xcode 27.3, wähle das Schema **Raidboard** und einen iPhone-Simulator und starte die App.
Für dein eigenes iPhone trägst du dein Team und eine eigene App-Kennung ein.

`Raidboard.xcodeproj/Vendor/RaidSSH.xcframework` enthält libssh2 1.11.1 und libcrypto aus OpenSSL 3.5.10.
[Scripts/build-ssh.sh](Scripts/build-ssh.sh) baut es aus den Originalquellen. Die Tests nutzen einen nachgestellten Server und verbinden sich nie mit einem echten.

Dieser Branch ist ein Auszug mit eigenem Verlauf und enthält den Quellcode der veröffentlichten App-Version.

## Gebaut mit

- Swift und SwiftUI, ohne fremde Pakete für die Oberfläche
- [libssh2](https://libssh2.org) und [OpenSSL](https://www.openssl.org) für SSH
- Schlüsselbund und Secure Enclave für Schlüssel

## Fremdes Material

- Schrift: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Programmlogos: [Simple Icons](https://simpleicons.org), meist CC0, einige mit eigener Lizenz. Die Logos sind Marken ihrer Inhaber.
- 3D-Bilder: für dieses Projekt gerendert

Die Lizenztexte stehen in der App in den Einstellungen unter Credits, Lizenzen.

## Hilfe und Lizenz

Fragen und Fehler: [Issues](https://github.com/phil1998n/Raidboard/issues). Sie sind öffentlich, schreib also keine Schlüssel oder Adressen hinein.

© 2026 Philipp Niebler. [GPL-3.0-only](LICENSE) mit [Zusatzbedingungen](ADDITIONAL-TERMS.md): Credits behalten, und geänderte Fassungen brauchen einen eigenen Namen und ein eigenes Symbol.
