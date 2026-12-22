# Privacy policy for Raidboard

[Deutsch](#datenschutzerklärung-für-raidboard) · [Español](#política-de-privacidad-de-raidboard) · Last updated: 22 December 2026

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

---

# Política de privacidad de Raidboard

Última actualización: 22 de diciembre de 2026

Raidboard es una app de Android gratuita y de código abierto para servidores Unraid®, publicada por el usuario de GitHub
[phil1998n](https://github.com/phil1998n). Esta política se aplica a la app `io.github.phil1998n.raidboard`.

**En resumen: la app solo se comunica con los servidores que tú añades. El desarrollador no recibe ningún dato de ella.**

## Qué procesa la app

| Datos | Finalidad | Dónde se guardan |
| --- | --- | --- |
| Direcciones y nombres de los servidores, huellas de los certificados confirmados | Conectar con tu servidor | En el almacenamiento privado de la app en tu teléfono |
| Clave de API de cada servidor | Iniciar sesión en la API de Unraid | En tu teléfono, cifrada con una clave de Android Keystore |
| Ajustes como el bloqueo de la app y «Solo ver» | Funcionamiento de la app | En el almacenamiento privado de la app en tu teléfono |
| Estado, discos, recursos compartidos, contenedores, registros de contenedores, máquinas virtuales y avisos de tu servidor | Mostrártelos | Solo en la memoria, no se guardan |

El bloqueo de la app usa el diálogo del sistema Android. La app nunca recibe tu huella, tus datos faciales ni tu PIN.

## Quién recibe datos

- Tu propio servidor recibe las solicitudes de la app junto con la clave de API. Si usas una dirección `http` sin cifrar,
  otras personas en la misma red pueden leer estos datos.
- Cuando autorizas el acceso o abres la interfaz web de un contenedor, la página se abre en tu navegador. Allí se aplica
  la política de privacidad del navegador.
- Nadie más. La app no contiene publicidad, análisis, informes de fallos ni rastreo, y el desarrollador no gestiona
  ningún servidor para ella.

Si instalas la app desde una tienda de aplicaciones, esa tienda procesa datos según sus propias normas, por ejemplo
Google Play.

## Permisos

- **Internet** y **estado de la red**: conectar con tu servidor y detectar cambios de red.
- **Biometría**: bloqueo opcional de la app.
- **Ocultar ventanas superpuestas**: impide que otras apps tapen las preguntas de confirmación.

## Conservación y eliminación

Los datos permanecen en tu teléfono hasta que elimines el servidor en los ajustes, borres los datos de la app o la
desinstales. No se incluyen en las copias de seguridad en la nube ni en la transferencia a otro dispositivo. Si el
archivo de ajustes está dañado, la app conserva una copia (con las claves cifradas) hasta que elimines un servidor,
borres los datos de la app o la desinstales. Eliminar un servidor en la app no revoca su clave de API: elimínala en tu
servidor, en *Settings → Management Access → API Keys*.

## Contacto

Preguntas sobre privacidad: abre un [issue](https://github.com/phil1998n/Raidboard/issues). Los issues son públicos, así
que no publiques allí claves de API, direcciones ni registros. Los problemas de seguridad se comunican como se describe
en [SECURITY.md](SECURITY.md).
