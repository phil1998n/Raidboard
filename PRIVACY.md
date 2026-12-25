# Privacy policy for Raidboard

[Deutsch](#datenschutzerklärung-für-raidboard) · [Español](#política-de-privacidad-de-raidboard) · Last updated: 25 December 2026

Raidboard is a free, open source Android app for Unraid® servers, published by the GitHub user
[phil1998n](https://github.com/phil1998n). This policy covers the app `io.github.phil1998n.raidboard`.

**In short: the app only connects to the servers you add. Pages of your server's own web interface can also load images
from other servers. Instant messages, which you can turn on with the optional plugin on your server, are delivered
encrypted through Google. The developer receives no data.**

## What the app processes

| Data | Purpose | Where it is stored |
| --- | --- | --- |
| Server addresses, server names and confirmed certificate fingerprints | Connecting to your server | In the app's private storage on your phone |
| API key of each server | Signing in to the Unraid API | On your phone, encrypted with a key from the Android Keystore |
| Root password, only if you turn on "Remember password" (offered over HTTPS only) | Signing in to Unraid again for shares, settings, power actions, mover, disk standby and SMART values and, if the API cannot do it, container usage and the search for container updates, and the values of a UPS connected through the NUT plugin | On your phone, encrypted with a key from the Android Keystore |
| Root password you type for signing in or for SSH | Signing in once | In memory only, not saved |
| Sign-in cookie of Unraid | Staying signed in while the app runs | In memory. While a page of the web interface is open, also in Android's web component. Deleted on closing, or at the next start if Android ended the app in between |
| SSH port, public host key of the server and whether a key is set up | Terminal and file manager over SSH | In the app's private storage on your phone |
| SSH key of this phone, only if you set it up | Signing in to the terminal and the file manager without a password | Private part in the Android Keystore, which never releases it. Public part on your server |
| Terminal input and output, files you upload or download in the web interface | Carrying out what you do there | Not saved by the app. A download goes where you choose |
| Names, sizes and dates of the files in your shares, files you view, upload or download in the file manager | Browsing your shares and carrying out what you do there | In memory only. A download goes where you choose. If you open or share a file in another app, a copy stays in the app's private cache until Raidboard starts again. What you delete goes to the folder `.Raidboard-Trash` of its share on your server until you delete it for good |
| Settings such as app lock, view-only mode and pinned containers, and for each server the time of the last search for container updates | Running the app | In the app's private storage on your phone |
| Container logs, SMART values and notifications of your server | Showing them to you | In memory only. A log you save goes where you choose |
| Hardware (MAC) addresses of the server's network cards, reported by the server or typed by you | Turning the server on over your home network (Wake-on-LAN) | In the app's private storage on your phone |
| Last values of each server: status, disks including serial numbers, shares, containers, virtual machines, network, UPS and what the API key may do, with the time | Showing something right after opening the app, until your server has answered | Encrypted in the app's private storage on your phone, with a key from the Android Keystore. Replaced by newer values, deleted when you remove the server |
| Last values for the home screen widget, only if you add one: array state, free space, parity check progress, sensor and disk temperatures, disk errors, sensor and disk names such as "disk1", time | Showing the widget between two refreshes | In the app's private storage on your phone, without addresses, keys, serial numbers or models |
| Salted hash of your home network's addresses (router, address range, DNS), only with a widget | Recognizing the network before the widget uses unencrypted `http` in the background | In the app's private storage on your phone |
| Encryption password of the array, only if you type it to start an encrypted array | Sent to your server once | In memory only, not saved |
| For phone notifications, only if you turn them on for a server: internal IDs of known Unraid messages and the time of the newest, time and result of the last check, salted hashes of the networks in which the server answered | Reporting each message once and only reporting outages at home | In the app's private storage on your phone, without the text of the messages |
| For instant messages, only if you connect the phone with the optional Raidboard plugin on your server: a random ID and a key pair for each server, the phone's delivery address at Google, the public key of the server, the chosen level, IDs, hashes and times of the last 200 messages. While Android blocks notifications, also up to 20 messages that are still waiting | Receiving and decrypting messages, showing each one only once | In the app's private storage on your phone, without the text of the messages. Waiting messages stay encrypted as they arrived. The ID and the private key are encrypted with a key from the Android Keystore |
| Values of the optional Raidboard plugin: history, planned actions, graphics card, fans, ZFS, SMART values, plugin updates | Showing them to you | In memory only. The plugin stores them on your server |

App lock uses the Android system dialog. The app never receives your fingerprint, face data or PIN.

## Who receives data

- Your own server receives the requests of the app together with the API key and, for managing it,
  your sign-in or SSH key. If you use an unencrypted `http`
  address, others on the same network can read this traffic.
- When you turn on a server over the network, the app sends its hardware (MAC) address to all devices in the Wi-Fi or wired
  network your phone is in. Wake-on-LAN works only that way. Nothing else is in that signal, and it is sent only when you tap the button.
- When you approve access, open a container's web interface or follow a link to another website, your browser opens the
  page. The browser's own privacy policy applies there.
- Under "Manage", the app shows pages of your Unraid server's web interface. Some of them, especially the app store and
  plugins, load images or other content from other servers such as GitHub, just as in a browser. Those servers see your
  IP address, browser details such as the model of your phone and possibly the address of your server, but neither your
  password nor your sign-in. If you do not want this, do not open these pages.
- If you add a widget, your phone's home screen app and Android receive the server name and the values it shows. They
  can read them, just like anyone looking at your unlocked phone. With app lock on, the widget stays empty unless you
  allow its values. It is never offered for the lock screen on Android 16 or later.
- The widget asks your server for new values about every 30 minutes. Over unencrypted `http` it does this only if you
  allow it for that widget, and only in the network where it last reached the server when you
  asked it to or left the app.
- If you turn on phone notifications for a server, the app asks it for new warnings and alerts about every 15 minutes and when
  you leave the app. In the background it uses unencrypted `http` only if you allow it for that server, and only in the
  network where the server last answered over `http` when you asked it to or left the app. Android receives the text of
  the notifications and can show it to apps you gave access to notifications. With app lock on,
  and on a lock screen that hides sensitive content, they only say that there is news. Google or other push services are not involved in this check.
- If you share files from another app with Raidboard, it reads exactly these files and sends them only to the server and folder you choose.
  If you open or share a file from your server in another app, that app receives a copy of this file.
- While files are transferred or containers updated, Android shows a notification with the name of the file, container and server.
  With app lock on, and on a lock screen that hides sensitive content, it contains no names.
- If you add the Quick Settings tile, Android receives the name of the chosen server and its state, and Raidboard asks the server
  each time you open the Quick Settings. It does not do so while the phone is locked or app lock is on. Over unencrypted `http` it asks only where you
  already allowed that for the widget or the notifications.
- If you connect the phone for instant messages, the app registers it through the Google Play services on your phone and gets a
  delivery address. Your server receives this address, a public key, the model name of your phone and the level you chose. It encrypts
  each message for your phone and hands it to Google (`fcm.googleapis.com`). Google sees the delivery address, the time, the approximate size,
  the urgency and the IP address of your server, but not the text. Only this phone can decrypt it. Android then shows the message under
  the same rules as above. [Google's privacy policy](https://policies.google.com/privacy) applies to the delivery. Without this
  connection the app does not contact Google.
- While the app asks for the address of a new server, it searches the local network for servers that announce themselves through the
  Raidboard plugin (mDNS). Other devices in the network can see this search. It contains no data about you or your servers.
- Nobody else. The app contains no ads, analytics, crash reporting or tracking, and the developer runs no server for it.

If you install the app from an app store, that store processes data under its own policy, for example Google Play.

## Permissions

- **Internet** and **network state**: connect to your server and notice when the network changes.
- **Biometrics**: optional app lock.
- **Foreground service** and **user-initiated jobs**: finishing a transfer you started after you leave the app.
- **Notifications** and **run at startup**: optional phone notifications, and continuing the checks after a restart.
- **Hide overlay windows**: keeps other apps from covering confirmation prompts.

## Retention and deletion

Data stays on your phone until you remove the server in the settings, clear the app's data or uninstall the app.
The values of a widget are also deleted when you remove the widget or turn on app lock, the data for notifications when
you turn them off for the server, the data for instant messages when you disconnect the phone. The app then also deletes the registration
at Google and, if you are signed in to the server, the entry of the phone there. You can delete that entry in Unraid too, under *Settings → Raidboard*.
It is excluded from cloud backups and device transfers.
If the settings file is damaged, the app keeps a copy of it (keys still encrypted) until you remove a server,
clear the app's data or uninstall the app. Removing a server in the app does not revoke its API key: delete the key on your
server under *Settings → Management Access → API Keys*. If you set up an SSH key, first choose *Manage → Remove this
phone's SSH key*. Otherwise its public part stays on the server, in the line ending in "raidboard" in
`/root/.ssh/authorized_keys`. It is useless without the deleted private key. "Sign out" deletes a remembered password.

## Contact

Questions about privacy: open an [issue](https://github.com/phil1998n/Raidboard/issues). Issues are public, so please
do not post API keys, addresses or logs there. Report security problems as described in [SECURITY.md](SECURITY.md).

---

# Datenschutzerklärung für Raidboard

Stand: 25. Dezember 2026

Raidboard ist eine kostenlose, quelloffene Android-App für Unraid®-Server, veröffentlicht vom GitHub-Nutzer
[phil1998n](https://github.com/phil1998n). Diese Erklärung gilt für die App `io.github.phil1998n.raidboard`.

**Kurz gesagt: Die App verbindet sich nur mit den Servern, die du einträgst. Seiten der Weboberfläche deines Servers
können zusätzlich Bilder von anderen Servern laden. Sofortmeldungen, die du mit dem freiwilligen Plugin auf deinem Server
einschalten kannst, werden verschlüsselt über Google zugestellt. Der Entwickler bekommt keine Daten.**

## Was die App verarbeitet

| Daten | Zweck | Speicherort |
| --- | --- | --- |
| Adressen und Namen der Server, Fingerabdrücke bestätigter Zertifikate | Verbindung zu deinem Server | Im geschützten Speicher der App auf deinem Handy |
| API-Schlüssel je Server | Anmeldung an der Unraid-API | Auf deinem Handy, verschlüsselt mit einem Schlüssel aus dem Android Keystore |
| Root-Passwort, nur wenn du „Passwort merken“ einschaltest (nur über HTTPS möglich) | Erneute Anmeldung an Unraid für Freigaben, Einstellungen, Neustart, Herunterfahren, Mover, Plattenschlaf und SMART-Werte und, falls die API es nicht kann, die Auslastung der Container und die Suche nach Container-Updates, dazu die Werte einer USV am NUT-Plugin | Auf deinem Handy, verschlüsselt mit einem Schlüssel aus dem Android Keystore |
| Root-Passwort, das du zum Anmelden oder für SSH eintippst | Einmalige Anmeldung | Nur im Arbeitsspeicher, wird nicht gespeichert |
| Anmelde-Cookie von Unraid | Angemeldet bleiben, solange die App läuft | Im Arbeitsspeicher. Solange eine Seite der Weboberfläche offen ist, auch in der Webansicht von Android. Gelöscht beim Schließen, oder beim nächsten Start, falls Android die App vorher beendet hat |
| SSH-Port, öffentlicher Schlüssel des Servers und ob ein Schlüssel eingerichtet ist | Terminal und Dateimanager über SSH | Im geschützten Speicher der App auf deinem Handy |
| SSH-Schlüssel dieses Handys, nur wenn du ihn einrichtest | Anmeldung an Terminal und Dateimanager ohne Passwort | Privater Teil im Android Keystore, der ihn nie herausgibt. Öffentlicher Teil auf deinem Server |
| Ein- und Ausgaben im Terminal, Dateien, die du in der Weboberfläche hoch- oder herunterlädst | Ausführen, was du dort tust | Die App speichert sie nicht. Ein Download landet dort, wo du es auswählst |
| Namen, Größen und Daten der Dateien in deinen Freigaben, Dateien, die du im Dateimanager ansiehst, hoch- oder herunterlädst | Freigaben durchsuchen und ausführen, was du dort tust | Nur im Arbeitsspeicher. Ein Download landet dort, wo du es auswählst. Öffnest oder teilst du eine Datei in einer anderen App, bleibt eine Kopie im geschützten Zwischenspeicher, bis Raidboard neu startet. Was du löschst, liegt auf deinem Server im Ordner `.Raidboard-Trash` der Freigabe, bis du es endgültig löschst |
| Einstellungen wie App-Sperre, „Nur ansehen“ und angeheftete Container, dazu je Server der Zeitpunkt der letzten Suche nach Container-Updates | Betrieb der App | Im geschützten Speicher der App auf deinem Handy |
| Container-Protokolle, SMART-Werte und Meldungen deines Servers | Anzeige für dich | Nur im Arbeitsspeicher. Ein Protokoll, das du speicherst, landet dort, wo du es auswählst |
| Hardware-Adressen (MAC) der Netzwerkkarten des Servers, vom Server gemeldet oder von dir eingetragen | Einschalten des Servers über dein Heimnetz (Wake-on-LAN) | Im geschützten Speicher der App auf deinem Handy |
| Letzte Werte jedes Servers: Zustand, Platten samt Seriennummern, Freigaben, Container, virtuelle Maschinen, Netzwerk, USV und was der API-Schlüssel darf, mit Uhrzeit | Anzeige direkt nach dem Öffnen der App, bis dein Server geantwortet hat | Verschlüsselt im geschützten Speicher der App auf deinem Handy, mit einem Schlüssel aus dem Android Keystore. Neuere Werte ersetzen sie, mit dem Entfernen des Servers werden sie gelöscht |
| Letzte Werte für das Widget auf dem Startbildschirm, nur wenn du eins anlegst: Zustand des Arrays, freier Platz, Fortschritt der Paritätsprüfung, Temperaturen von Sensoren und Platten, Plattenfehler, Namen von Sensoren und Platten wie „disk1“, Uhrzeit | Anzeige des Widgets zwischen zwei Abfragen | Im geschützten Speicher der App auf deinem Handy, ohne Adressen, Schlüssel, Seriennummern und Modelle |
| Gesalzener Hash der Adressen deines Heimnetzes (Router, Adressbereich, DNS), nur mit Widget | Erkennen des Netzes, bevor das Widget im Hintergrund unverschlüsseltes `http` nutzt | Im geschützten Speicher der App auf deinem Handy |
| Passwort der Array-Verschlüsselung, nur wenn du es zum Starten eines verschlüsselten Arrays eintippst | Einmal an deinen Server senden | Nur im Arbeitsspeicher, wird nicht gespeichert |
| Für Benachrichtigungen aufs Handy, nur wenn du sie für einen Server einschaltest: interne Kennungen bekannter Unraid-Meldungen und Zeitpunkt der neuesten, Zeit und Ergebnis der letzten Prüfung, gesalzene Hashes der Netze, in denen der Server geantwortet hat | Jede Meldung nur einmal zeigen und Ausfälle nur zu Hause melden | Im geschützten Speicher der App auf deinem Handy, ohne den Text der Meldungen |
| Für Sofortmeldungen, nur wenn du das Handy über das freiwillige Raidboard-Plugin mit deinem Server verbindest: je Server eine zufällige Kennung und ein Schlüsselpaar, die Zustelladresse des Handys bei Google, der öffentliche Schlüssel des Servers, die gewählte Stufe, Kennungen, Hashes und Zeiten der letzten 200 Meldungen. Solange Android Benachrichtigungen blockiert, auch bis zu 20 wartende Meldungen | Meldungen empfangen und entschlüsseln, jede nur einmal zeigen | Im geschützten Speicher der App auf deinem Handy, ohne den Text der Meldungen. Wartende Meldungen bleiben verschlüsselt, wie sie ankamen. Kennung und privater Schlüssel sind mit einem Schlüssel aus dem Android Keystore verschlüsselt |
| Werte des freiwilligen Raidboard-Plugins: Verlauf, geplante Aktionen, Grafikkarte, Lüfter, ZFS, SMART-Werte, Plugin-Updates | Anzeige für dich | Nur im Arbeitsspeicher. Gespeichert werden sie vom Plugin auf deinem Server |

Die App-Sperre nutzt den Systemdialog von Android. Fingerabdruck, Gesichtsdaten und PIN erhält die App nie.

## Wer Daten erhält

- Dein eigener Server erhält die Anfragen der App zusammen mit dem API-Schlüssel und, zum Verwalten,
  mit deiner Anmeldung oder dem SSH-Schlüssel. Nutzt du eine unverschlüsselte
  `http`-Adresse, können andere im selben Netz diese Daten mitlesen.
- Schaltest du einen Server übers Netz ein, schickt die App seine Hardware-Adresse (MAC) an alle Geräte in dem WLAN oder
  LAN, in dem dein Handy gerade ist. Anders funktioniert Wake-on-LAN nicht. Mehr steht in dem Signal nicht, und es geht nur auf deinen Tipp hin raus.
- Wenn du den Zugriff freigibst, die Weboberfläche eines Containers öffnest oder einem Link zu einer anderen Website
  folgst, zeigt dein Browser die Seite an. Dort gilt die Datenschutzerklärung des Browsers.
- Unter „Verwaltung“ zeigt die App Seiten der Weboberfläche deines Unraid-Servers. Manche davon, vor allem App Store und
  Plugins, laden wie im Browser Bilder oder andere Inhalte von fremden Servern wie GitHub. Diese Server sehen deine
  IP-Adresse, Browserdaten wie das Modell deines Handys und eventuell die Adresse deines Servers, aber weder dein
  Passwort noch deine Anmeldung. Wenn du das nicht möchtest, öffne diese Seiten nicht.
- Legst du ein Widget an, erhalten der Startbildschirm deines Handys und Android den Namen des Servers und die
  angezeigten Werte. Sie können sie lesen, so wie jeder, der auf dein entsperrtes Handy schaut. Bei aktiver App-Sperre
  bleibt das Widget leer, außer du gibst seine Werte frei. Für den Sperrbildschirm ab Android 16 wird es nie angeboten.
- Das Widget fragt deinen Server etwa alle 30 Minuten nach neuen Werten. Über unverschlüsseltes `http` nur, wenn du es
  für dieses Widget erlaubst, und nur in dem Netz, in dem es den Server zuletzt auf deinen Wunsch oder
  beim Verlassen der App erreicht hat.
- Schaltest du Benachrichtigungen für einen Server ein, fragt die App ihn etwa alle 15 Minuten und beim Verlassen der App
  nach neuen Warnungen und Alarmen. Im Hintergrund nutzt sie unverschlüsseltes `http` nur, wenn du es für diesen Server
  erlaubst, und nur in dem Netz, in dem er zuletzt auf deinen Wunsch oder beim Verlassen der App über `http` geantwortet
  hat. Android erhält den Text der Benachrichtigungen und kann ihn Apps zeigen, denen du Zugriff auf Benachrichtigungen
  gegeben hast. Bei eingeschalteter App-Sperre und auf einem Sperrbildschirm, der vertrauliche Inhalte
  ausblendet, steht dort nur, dass es Neues gibt. Google oder
  andere Push-Dienste sind an dieser Prüfung nicht beteiligt.
- Teilst du Dateien aus einer anderen App mit Raidboard, liest es genau diese Dateien und schickt sie nur an den Server und in den Ordner, den du auswählst.
  Öffnest oder teilst du eine Datei von deinem Server in einer anderen App, erhält diese App eine Kopie der Datei.
- Solange Dateien übertragen oder Container aktualisiert werden, zeigt Android eine Benachrichtigung mit dem Namen der Datei, des Containers und des Servers.
  Bei eingeschalteter App-Sperre und auf einem Sperrbildschirm, der vertrauliche Inhalte ausblendet, stehen darin keine Namen.
- Fügst du die Kachel in den Schnelleinstellungen hinzu, erhält Android den Namen des gewählten Servers und seinen Zustand, und Raidboard fragt den
  Server jedes Mal, wenn du die Schnelleinstellungen öffnest. Bei gesperrtem Handy und bei eingeschalteter App-Sperre nicht. Über unverschlüsseltes `http`
  fragt sie nur, wo du das schon für das Widget oder die Benachrichtigungen erlaubt hast.
- Verbindest du das Handy für Sofortmeldungen, meldet die App es über die Google-Play-Dienste auf deinem Handy an und bekommt
  eine Zustelladresse. Dein Server erhält diese Adresse, einen öffentlichen Schlüssel, den Modellnamen deines Handys und die gewählte
  Stufe. Er verschlüsselt jede Meldung für dein Handy und übergibt sie Google (`fcm.googleapis.com`). Google sieht die Zustelladresse,
  den Zeitpunkt, die ungefähre Größe, die Dringlichkeit und die IP-Adresse deines Servers, aber nicht den Text. Entschlüsseln kann ihn nur dieses
  Handy. Für die Anzeige durch Android gilt dasselbe wie oben. Für die Zustellung gilt die
  [Datenschutzerklärung von Google](https://policies.google.com/privacy?hl=de). Ohne diese Verbindung spricht die App nicht mit Google.
- Solange die App nach der Adresse eines neuen Servers fragt, sucht sie im lokalen Netz nach Servern, die sich über das
  Raidboard-Plugin melden (mDNS). Andere Geräte im Netz können diese Suche sehen. Sie enthält nichts über dich oder deine Server.
- Sonst niemand. Die App enthält keine Werbung, keine Analyse, keine Absturzberichte und kein Tracking, und der
  Entwickler betreibt keinen Server dafür.

Installierst du die App über einen App-Store, verarbeitet dieser Daten nach seinen eigenen Regeln, etwa Google Play.

## Berechtigungen

- **Internet** und **Netzwerkstatus**: Verbindung zu deinem Server und Erkennen eines Netzwechsels.
- **Biometrie**: freiwillige App-Sperre.
- **Vordergrunddienst** und **vom Nutzer gestartete Aufträge**: eine begonnene Übertragung zu Ende bringen, wenn du die App verlässt.
- **Benachrichtigungen** und **Start beim Hochfahren**: freiwillige Benachrichtigungen, und dass die Prüfungen nach einem Neustart weiterlaufen.
- **Überlagerungen ausblenden**: Andere Apps können Rückfragen nicht verdecken.

## Speicherdauer und Löschung

Die Daten bleiben auf deinem Handy, bis du den Server in den Einstellungen entfernst, die App-Daten löschst oder die
App deinstallierst. Die Werte eines Widgets werden auch gelöscht, wenn du das Widget entfernst oder die App-Sperre
einschaltest, die Daten für Benachrichtigungen, wenn du sie für den Server ausschaltest, die Daten für Sofortmeldungen,
wenn du das Handy trennst. Die App löscht dann auch die Anmeldung bei Google und, wenn du am Server angemeldet bist, den Eintrag des Handys
dort. Diesen Eintrag kannst du auch in Unraid unter *Einstellungen → Raidboard* löschen. Von Cloud-Sicherungen und der Übertragung auf ein neues Gerät sind sie
ausgenommen. Ist die Einstellungsdatei beschädigt, behält die App eine Kopie davon (Schlüssel weiter verschlüsselt),
bis du einen Server entfernst, die App-Daten löschst oder die App deinstallierst. Das Entfernen eines Servers in der App widerruft den
API-Schlüssel nicht: Lösche ihn auf deinem Server unter *Settings → Management Access → API Keys*. Hast du einen
SSH-Schlüssel eingerichtet, wähle vorher *Verwaltung → SSH-Schlüssel dieses Handys entfernen*. Sonst bleibt sein öffentlicher Teil auf dem Server, in
der Zeile mit der Endung „raidboard“ in `/root/.ssh/authorized_keys`. Ohne den gelöschten privaten Schlüssel ist er
nutzlos. „Abmelden“ löscht ein gemerktes Passwort.

## Kontakt

Fragen zum Datenschutz: Erstelle ein [Issue](https://github.com/phil1998n/Raidboard/issues). Issues sind öffentlich,
bitte veröffentliche dort keine API-Schlüssel, Adressen oder Protokolle. Sicherheitsprobleme meldest du wie in
[SECURITY.md](SECURITY.md) beschrieben.

---

# Política de privacidad de Raidboard

Última actualización: 25 de diciembre de 2026

Raidboard es una app de Android gratuita y de código abierto para servidores Unraid®, publicada por el usuario de GitHub
[phil1998n](https://github.com/phil1998n). Esta política se aplica a la app `io.github.phil1998n.raidboard`.

**En resumen: la app solo se conecta a los servidores que tú añades. Las páginas de la interfaz web de tu servidor pueden
cargar además imágenes de otros servidores. Los avisos al instante, que puedes activar con el plugin opcional en tu servidor,
se entregan cifrados a través de Google. El desarrollador no recibe ningún dato.**

## Qué procesa la app

| Datos | Finalidad | Dónde se guardan |
| --- | --- | --- |
| Direcciones y nombres de los servidores, huellas de los certificados confirmados | Conectar con tu servidor | En el almacenamiento privado de la app en tu teléfono |
| Clave de API de cada servidor | Iniciar sesión en la API de Unraid | En tu teléfono, cifrada con una clave de Android Keystore |
| Contraseña de root, solo si activas «Recordar contraseña» (solo posible con HTTPS) | Volver a iniciar sesión en Unraid para recursos compartidos, ajustes, reinicio, apagado, mover, reposo de los discos y valores SMART y, si la API no puede hacerlo, el uso de los contenedores y la búsqueda de sus actualizaciones, además de los valores de un SAI conectado mediante el plugin NUT | En tu teléfono, cifrada con una clave de Android Keystore |
| Contraseña de root que escribes para iniciar sesión o para SSH | Iniciar sesión una vez | Solo en la memoria, no se guarda |
| Cookie de sesión de Unraid | Mantener la sesión mientras la app está en marcha | En la memoria. Mientras hay una página de la interfaz web abierta, también en el componente web de Android. Se borra al cerrarla, o en el siguiente inicio si Android cerró antes la app |
| Puerto SSH, clave pública del servidor y si hay una clave configurada | Terminal y gestor de archivos por SSH | En el almacenamiento privado de la app en tu teléfono |
| Clave SSH de este teléfono, solo si la configuras | Entrar en el terminal y el gestor de archivos sin contraseña | La parte privada en Android Keystore, que nunca la entrega. La parte pública en tu servidor |
| Entrada y salida del terminal, archivos que subes o descargas en la interfaz web | Ejecutar lo que haces allí | La app no los guarda. Una descarga se guarda donde tú elijas |
| Nombres, tamaños y fechas de los archivos de tus recursos compartidos, archivos que ves, subes o descargas en el gestor de archivos | Explorar tus recursos compartidos y ejecutar lo que haces allí | Solo en la memoria. Una descarga se guarda donde tú elijas. Si abres o compartes un archivo en otra app, queda una copia en la caché privada de la app hasta que Raidboard vuelva a iniciarse. Lo que eliminas queda en la carpeta `.Raidboard-Trash` del recurso compartido, en tu servidor, hasta que lo elimines definitivamente |
| Ajustes como el bloqueo de la app, «Solo ver» y los contenedores fijados, y por servidor la hora de la última búsqueda de actualizaciones de contenedores | Funcionamiento de la app | En el almacenamiento privado de la app en tu teléfono |
| Registros de contenedores, valores SMART y avisos de tu servidor | Mostrártelos | Solo en la memoria. Un registro que guardes va a donde tú elijas |
| Direcciones de hardware (MAC) de las tarjetas de red del servidor, indicadas por el servidor o por ti | Encender el servidor por tu red de casa (Wake-on-LAN) | En el almacenamiento privado de la app en tu teléfono |
| Últimos valores de cada servidor: estado, discos con números de serie, recursos compartidos, contenedores, máquinas virtuales, red, SAI y lo que permite la clave de API, con la hora | Mostrarte algo nada más abrir la app, hasta que responda tu servidor | Cifrados en el almacenamiento privado de la app en tu teléfono, con una clave de Android Keystore. Los valores nuevos los sustituyen y se borran al quitar el servidor |
| Últimos valores para el widget de la pantalla de inicio, solo si añades uno: estado del array, espacio libre, progreso de la comprobación de paridad, temperaturas de sensores y discos, errores de disco, nombres de sensores y discos como «disk1», hora | Mostrar el widget entre dos consultas | En el almacenamiento privado de la app en tu teléfono, sin direcciones, claves, números de serie ni modelos |
| Hash con sal de las direcciones de tu red doméstica (router, rango de direcciones, DNS), solo con un widget | Reconocer la red antes de que el widget use `http` sin cifrar en segundo plano | En el almacenamiento privado de la app en tu teléfono |
| Contraseña de cifrado del array, solo si la escribes para iniciar un array cifrado | Enviarla una vez a tu servidor | Solo en la memoria, no se guarda |
| Para las notificaciones en el teléfono, solo si las activas para un servidor: identificadores internos de los avisos de Unraid ya conocidos y hora del más reciente, hora y resultado de la última comprobación, hashes con sal de las redes en las que respondió el servidor | Mostrar cada aviso una sola vez e informar de caídas solo en casa | En el almacenamiento privado de la app en tu teléfono, sin el texto de los avisos |
| Para los avisos al instante, solo si conectas el teléfono con el plugin opcional Raidboard de tu servidor: por servidor un identificador aleatorio y un par de claves, la dirección de entrega del teléfono en Google, la clave pública del servidor, el nivel elegido, identificadores, hashes y horas de los últimos 200 avisos. Mientras Android bloquee las notificaciones, también hasta 20 avisos en espera | Recibir y descifrar avisos y mostrar cada uno una sola vez | En el almacenamiento privado de la app en tu teléfono, sin el texto de los avisos. Los avisos en espera siguen cifrados tal como llegaron. El identificador y la clave privada están cifrados con una clave de Android Keystore |
| Valores del plugin opcional Raidboard: historial, acciones programadas, tarjeta gráfica, ventiladores, ZFS, valores SMART, actualizaciones de plugins | Mostrártelos | Solo en la memoria. El plugin los guarda en tu servidor |

El bloqueo de la app usa el diálogo del sistema Android. La app nunca recibe tu huella, tus datos faciales ni tu PIN.

## Quién recibe datos

- Tu propio servidor recibe las solicitudes de la app junto con la clave de API y, para administrarlo, tu
  sesión o la clave SSH. Si usas una dirección `http` sin cifrar,
  otras personas en la misma red pueden leer estos datos.
- Cuando enciendes un servidor por la red, la app envía su dirección de hardware (MAC) a todos los dispositivos de la red
  wifi o por cable en la que está tu teléfono. Wake-on-LAN solo funciona así. La señal no contiene nada más y solo se envía cuando tocas el botón.
- Cuando autorizas el acceso, abres la interfaz web de un contenedor o sigues un enlace a otro sitio web, la página se
  abre en tu navegador. Allí se aplica la política de privacidad del navegador.
- En «Gestión», la app muestra páginas de la interfaz web de tu servidor Unraid. Algunas, sobre todo la tienda de
  aplicaciones y los plugins, cargan imágenes u otros contenidos de otros servidores como GitHub, igual que en un
  navegador. Esos servidores ven tu dirección IP, datos del navegador como el modelo de tu teléfono y
  posiblemente la dirección de tu servidor, pero no tu contraseña ni tu sesión. Si no lo quieres, no abras esas
  páginas.
- Si añades un widget, la pantalla de inicio de tu teléfono y Android reciben el nombre del servidor y los valores que
  muestra. Pueden leerlos, igual que cualquiera que mire tu teléfono desbloqueado. Con el bloqueo de la app activo, el
  widget queda vacío salvo que permitas sus valores. Nunca se ofrece para la pantalla de bloqueo desde Android 16.
- El widget pide valores nuevos a tu servidor cada 30 minutos aproximadamente. Con `http` sin cifrar, solo si lo permites
  para ese widget y solo en la red en la que alcanzó el servidor por última vez a petición tuya o al
  salir de la app.
- Si activas las notificaciones para un servidor, la app le pregunta cada 15 minutos aproximadamente, y al salir de la app,
  si hay avisos o alertas nuevos. En segundo plano usa `http` sin cifrar solo si lo permites para ese servidor y solo en
  la red en la que respondió por `http` por última vez a petición tuya o al salir de la app. Android recibe el texto de
  las notificaciones y puede mostrarlo a apps a las que diste acceso a las notificaciones. Con el bloqueo de la app activado, y en una
  pantalla de bloqueo que oculta el contenido sensible, solo dicen que hay novedades. En esta comprobación no intervienen Google ni otros servicios push.
- Si compartes archivos de otra app con Raidboard, lee exactamente esos archivos y los envía solo al servidor y a la carpeta que elijas.
  Si abres o compartes un archivo de tu servidor en otra app, esa app recibe una copia del archivo.
- Mientras se transfieren archivos o se actualizan contenedores, Android muestra una notificación con el nombre del archivo, del contenedor y del servidor.
  Con el bloqueo de la app activado, y en una pantalla de bloqueo que oculta el contenido sensible, no contiene nombres.
- Si añades el mosaico de los ajustes rápidos, Android recibe el nombre del servidor elegido y su estado, y Raidboard pregunta al servidor cada vez que
  abres los ajustes rápidos. No lo hace con el teléfono bloqueado ni con el bloqueo de la app activado. Con `http` sin cifrar solo pregunta donde
  ya lo permitiste para el widget o las notificaciones.
- Si conectas el teléfono para los avisos al instante, la app lo registra mediante los servicios de Google Play de tu teléfono y recibe una
  dirección de entrega. Tu servidor recibe esa dirección, una clave pública, el nombre del modelo de tu teléfono y el nivel elegido. Cifra cada
  aviso para tu teléfono y se lo entrega a Google (`fcm.googleapis.com`). Google ve la dirección de entrega, la hora, el tamaño aproximado, la
  urgencia y la dirección IP de tu servidor, pero no el texto. Solo este teléfono puede descifrarlo. Android muestra el aviso con las mismas
  reglas de arriba. Para la entrega se aplica la [política de privacidad de Google](https://policies.google.com/privacy?hl=es). Sin esta
  conexión la app no contacta con Google.
- Mientras la app pregunta por la dirección de un servidor nuevo, busca en la red local servidores que se anuncian mediante el plugin
  Raidboard (mDNS). Otros dispositivos de la red pueden ver esta búsqueda. No contiene nada sobre ti ni sobre tus servidores.
- Nadie más. La app no contiene publicidad, análisis, informes de fallos ni rastreo, y el desarrollador no gestiona
  ningún servidor para ella.

Si instalas la app desde una tienda de aplicaciones, esa tienda procesa datos según sus propias normas, por ejemplo
Google Play.

## Permisos

- **Internet** y **estado de la red**: conectar con tu servidor y detectar cambios de red.
- **Biometría**: bloqueo opcional de la app.
- **Servicio en primer plano** y **trabajos iniciados por el usuario**: terminar una transferencia que iniciaste aunque salgas de la app.
- **Notificaciones** y **ejecutarse al inicio**: notificaciones opcionales, y que las comprobaciones sigan tras reiniciar el teléfono.
- **Ocultar ventanas superpuestas**: impide que otras apps tapen las preguntas de confirmación.

## Conservación y eliminación

Los datos permanecen en tu teléfono hasta que elimines el servidor en los ajustes, borres los datos de la app o la
desinstales. Los valores de un widget también se borran al quitar el widget o activar el bloqueo de la app, y los datos de las notificaciones, al desactivarlas para el servidor. Los datos de los avisos al instante se borran al desconectar el teléfono. La app borra entonces también el registro en Google y, si tienes la sesión iniciada en el servidor, la entrada del teléfono allí. También puedes borrar esa entrada en Unraid, en *Ajustes → Raidboard*. No se incluyen en las copias de seguridad en la nube ni en la transferencia a otro dispositivo. Si el
archivo de ajustes está dañado, la app conserva una copia (con las claves cifradas) hasta que elimines un servidor,
borres los datos de la app o la desinstales. Eliminar un servidor en la app no revoca su clave de API: elimínala en tu
servidor, en *Settings → Management Access → API Keys*. Si configuraste una clave SSH, elige antes
*Gestión → Eliminar la clave SSH de este teléfono*. Si no, su parte pública permanece en el servidor, en la línea que termina en «raidboard» de
`/root/.ssh/authorized_keys`. Sin la clave privada eliminada no sirve para nada. «Cerrar sesión» borra una contraseña recordada.

## Contacto

Preguntas sobre privacidad: abre un [issue](https://github.com/phil1998n/Raidboard/issues). Los issues son públicos, así
que no publiques allí claves de API, direcciones ni registros. Los problemas de seguridad se comunican como se describe
en [SECURITY.md](SECURITY.md).
