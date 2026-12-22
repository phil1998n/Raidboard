# Privacy policy for Raidboard

[Deutsch](#datenschutzerklärung-für-raidboard) · Last updated: 22 December 2026

Raidboard is a free, open source Android app for Unraid® servers, published by the GitHub user
[phil1998n](https://github.com/phil1998n). This policy covers the app `io.github.phil1998n.raidboard`.

**In short: the app only talks to the servers you add. The developer receives no data from it.**

## What the app processes

| Data | Purpose | Where it is stored |
| --- | --- | --- |
| Server addresses, server names and confirmed certificate fingerprints | Connecting to your server | In the app's private storage on your phone |
| API key of each server | Signing in to the Unraid API | On your phone, encrypted with a key from the Android Keystore |
| Settings such as app lock and view-only mode | Running the app | In the app's private storage on your phone |
| Status, disks, shares, containers, container logs, virtual machines and notifications of your server | Showing them to you | In memory only, not saved |

App lock uses the Android system dialog. The app never receives your fingerprint, face data or PIN.

## Who receives data

- Your own server receives the requests of the app together with the API key. If you use an unencrypted `http`
  address, others on the same network can read this traffic.
- When you approve access or open a container's web interface, your browser opens the page. The browser's own
  privacy policy applies there.
- Nobody else. The app contains no ads, analytics, crash reporting or tracking, and the developer runs no server for it.

If you install the app from an app store, that store processes data under its own policy, for example Google Play.

## Permissions

- **Internet** and **network state**: connect to your server and notice when the network changes.
- **Biometrics**: optional app lock.
- **Hide overlay windows**: keeps other apps from covering confirmation prompts.

## Retention and deletion

Data stays on your phone until you remove the server in the settings, clear the app's data or uninstall the app.
It is excluded from cloud backups and device transfers.
If the settings file is damaged, the app keeps a copy of it (keys still encrypted) until you remove a server,
clear the app's data or uninstall the app. Removing a server in the app does not revoke its API key: delete the key on your
server under *Settings → Management Access → API Keys*.

## Contact

Questions about privacy: open an [issue](https://github.com/phil1998n/Raidboard/issues). Issues are public, so please
do not post API keys, addresses or logs there. Report security problems as described in [SECURITY.md](SECURITY.md).

---

# Datenschutzerklärung für Raidboard

Stand: 22. Dezember 2026

Raidboard ist eine kostenlose, quelloffene Android-App für Unraid®-Server, veröffentlicht vom GitHub-Nutzer
[phil1998n](https://github.com/phil1998n). Diese Erklärung gilt für die App `io.github.phil1998n.raidboard`.

**Kurz gesagt: Die App spricht nur mit den Servern, die du einträgst. Der Entwickler bekommt daraus keine Daten.**

## Was die App verarbeitet

| Daten | Zweck | Speicherort |
| --- | --- | --- |
| Adressen und Namen der Server, Fingerabdrücke bestätigter Zertifikate | Verbindung zu deinem Server | Im geschützten Speicher der App auf deinem Handy |
| API-Schlüssel je Server | Anmeldung an der Unraid-API | Auf deinem Handy, verschlüsselt mit einem Schlüssel aus dem Android Keystore |
| Einstellungen wie App-Sperre und „Nur ansehen“ | Betrieb der App | Im geschützten Speicher der App auf deinem Handy |
| Zustand, Platten, Freigaben, Container, Container-Protokolle, virtuelle Maschinen und Meldungen deines Servers | Anzeige für dich | Nur im Arbeitsspeicher, wird nicht gespeichert |

Die App-Sperre nutzt den Systemdialog von Android. Fingerabdruck, Gesichtsdaten und PIN erhält die App nie.

## Wer Daten erhält

- Dein eigener Server erhält die Anfragen der App zusammen mit dem API-Schlüssel. Nutzt du eine unverschlüsselte
  `http`-Adresse, können andere im selben Netz diese Daten mitlesen.
- Wenn du den Zugriff freigibst oder die Weboberfläche eines Containers öffnest, zeigt dein Browser die Seite an.
  Dort gilt die Datenschutzerklärung des Browsers.
- Sonst niemand. Die App enthält keine Werbung, keine Analyse, keine Absturzberichte und kein Tracking, und der
  Entwickler betreibt keinen Server dafür.

Installierst du die App über einen App-Store, verarbeitet dieser Daten nach seinen eigenen Regeln, etwa Google Play.

## Berechtigungen

- **Internet** und **Netzwerkstatus**: Verbindung zu deinem Server und Erkennen eines Netzwechsels.
- **Biometrie**: freiwillige App-Sperre.
- **Überlagerungen ausblenden**: Andere Apps können Rückfragen nicht verdecken.

## Speicherdauer und Löschung

Die Daten bleiben auf deinem Handy, bis du den Server in den Einstellungen entfernst, die App-Daten löschst oder die
App deinstallierst. Von Cloud-Sicherungen und der Übertragung auf ein neues Gerät sind sie
ausgenommen. Ist die Einstellungsdatei beschädigt, behält die App eine Kopie davon (Schlüssel weiter verschlüsselt),
bis du einen Server entfernst, die App-Daten löschst oder die App deinstallierst. Das Entfernen eines Servers in der App widerruft den
API-Schlüssel nicht: Lösche ihn auf deinem Server unter *Settings → Management Access → API Keys*.

## Kontakt

Fragen zum Datenschutz: Erstelle ein [Issue](https://github.com/phil1998n/Raidboard/issues). Issues sind öffentlich,
bitte veröffentliche dort keine API-Schlüssel, Adressen oder Protokolle. Sicherheitsprobleme meldest du wie in
[SECURITY.md](SECURITY.md) beschrieben.
