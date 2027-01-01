# Privacy policy for Raidboard on iPhone

Raidboard is a free, open source iPhone app for Unraid® servers, published by the GitHub user [phil1998n](https://github.com/phil1998n).

**Raidboard only connects to the servers you add. There is no account, no advertising and no tracking. The developer receives no data.**

## On this iPhone

**Servers and keys.** Names, addresses, certificates and API keys of your servers are kept in the Keychain of this iPhone. They are not synchronized with iCloud.

**Last readings.** For a quick start, the Keychain also keeps a few numbers of each server, such as free space, load and how many containers are running.

**Passwords.** A password you type stays in memory for this one connection and is never saved. Raidboard never receives your face, fingerprint or passcode.

**Terminal, files and waking.** Raidboard remembers the confirmed SSH host key and port of a server and its hardware addresses for waking. Terminal text is not saved. A file or log you open or share is kept in protected storage until you close its page. If you turn on signing in without a password, a secret key is created in the security chip of this iPhone and never leaves it.

**Settings.** Appearance, language, visible sections and pinned containers are saved in the app.

## Who receives something

**Your server.** It receives every request together with the API key, and your password when you sign in. Over unencrypted HTTP, others on the same network can read this.

**Your home network.** When you add a server, Raidboard searches the local network for it. When you wake a server, its hardware address goes to all devices there. Nothing else is in these signals.

**Other websites.** Pages of Unraid and your containers can load content from other servers, for example icons of apps. Those servers see your IP address, but neither your key nor your password.

**Other apps.** An app receives a file only when you share it with that app.

**Notifications, only if you turn them on.** Only enabled servers’ API keys are accessible while this iPhone is locked after the first unlock. Raidboard requests notices from the first verified HTTPS address. It saves an internal profile identifier, check times, error status and up to 300 hashes of message IDs per server. iOS shows only the server name and “New warning”. Turning checks off clears these records and restricts key access to when the iPhone is unlocked. No push service is involved.

## Delete your data

**On this iPhone.** Removing a server in Raidboard deletes its addresses, keys and readings. Do this before you delete the app, because iOS can keep entries in the Keychain.

**On your server.** The API key stays valid until you delete it in Unraid under Settings, Management Access, API Keys. Files you delete are in the folder .Raidboard-Trash of their share until you remove them for good. Turn off signing in without a password before you remove a server, otherwise an unused entry stays in the SSH keys of root.

## Contact

Ask on GitHub. Everything there is public, so please do not post keys or addresses. <https://github.com/phil1998n/Raidboard/issues>

As of January 1, 2027

---

# Datenschutzerklärung für Raidboard auf dem iPhone

Raidboard ist eine kostenlose, quelloffene iPhone-App für Unraid®-Server, veröffentlicht vom GitHub-Nutzer [phil1998n](https://github.com/phil1998n).

**Raidboard verbindet sich nur mit den Servern, die du einträgst. Es gibt kein Konto, keine Werbung und kein Tracking. Der Entwickler bekommt keine Daten.**

## Auf diesem iPhone

**Server und Schlüssel.** Namen, Adressen, Zertifikate und API-Schlüssel deiner Server liegen im Schlüsselbund dieses iPhones. Sie werden nicht mit iCloud abgeglichen.

**Letzte Werte.** Für einen schnellen Start merkt sich der Schlüsselbund auch einige Zahlen jedes Servers, etwa freien Platz, Auslastung und wie viele Container laufen.

**Passwörter.** Ein eingegebenes Passwort bleibt nur für diese eine Verbindung im Arbeitsspeicher und wird nie gespeichert. Gesicht, Fingerabdruck und Code bekommt Raidboard nie.

**Terminal, Dateien und Wecken.** Raidboard merkt sich den bestätigten SSH-Hostschlüssel, den Port und die Hardware-Adressen zum Wecken. Text aus dem Terminal wird nicht gespeichert. Eine Datei oder ein Log, das du öffnest oder teilst, liegt geschützt auf dem iPhone, bis du die Seite schließt. Schaltest du „Anmelden ohne Passwort“ ein, entsteht ein geheimer Schlüssel im Sicherheitschip dieses iPhones. Er verlässt ihn nie.

**Einstellungen.** Darstellung, Sprache, sichtbare Bereiche und angeheftete Container speichert die App.

## Wer etwas bekommt

**Dein Server.** Er bekommt jede Anfrage zusammen mit dem API-Schlüssel und beim Anmelden dein Passwort. Über unverschlüsseltes HTTP können andere im selben Netz mitlesen.

**Dein Heimnetz.** Beim Hinzufügen sucht Raidboard im lokalen Netz nach deinem Server. Beim Wecken geht seine Hardware-Adresse an alle Geräte dort. Mehr steht in diesen Signalen nicht.

**Andere Websites.** Seiten von Unraid und deinen Containern können Inhalte von anderen Servern laden, zum Beispiel Symbole von Apps. Diese Server sehen deine IP-Adresse, aber weder Schlüssel noch Passwort.

**Andere Apps.** Eine App bekommt eine Datei nur, wenn du sie mit ihr teilst.

**Mitteilungen, nur wenn du sie einschaltest.** Nur bei eingeschalteten Servern sind deren API-Schlüssel nach dem ersten Entsperren auch bei gesperrtem iPhone zugänglich. Raidboard fragt die erste geprüfte HTTPS-Adresse nach Meldungen ab. Es speichert pro Server eine interne Kennung, Prüfzeiten, Fehlerstatus und bis zu 300 Prüfsummen von Meldungskennungen. iOS zeigt nur den Servernamen und „Neue Warnung“. Ausschalten entfernt die Prüfdaten und schützt die Schlüssel wieder bis zum Entsperren. Kein Push-Dienst ist beteiligt.

## Daten löschen

**Auf diesem iPhone.** Entfernst du einen Server in Raidboard, werden Adressen, Schlüssel und Werte gelöscht. Mach das, bevor du die App löschst, denn iOS kann Einträge im Schlüsselbund behalten.

**Auf deinem Server.** Der API-Schlüssel gilt weiter, bis du ihn in Unraid unter Settings, Management Access, API Keys löschst. Gelöschte Dateien liegen im Ordner .Raidboard-Trash ihrer Freigabe, bis du sie endgültig entfernst. Schalte „Anmelden ohne Passwort“ aus, bevor du einen Server entfernst. Sonst bleibt ein wertloser Eintrag bei den SSH-Schlüsseln von root stehen.

## Kontakt

Frag auf GitHub. Dort ist alles öffentlich, also poste bitte keine Schlüssel oder Adressen. <https://github.com/phil1998n/Raidboard/issues>

Stand: 1. Januar 2027

---

# Política de privacidad de Raidboard para iPhone

Raidboard es una app gratuita y de código abierto para servidores Unraid®, publicada por el usuario de GitHub [phil1998n](https://github.com/phil1998n).

**Raidboard solo se conecta a los servidores que añades. No hay cuenta, publicidad ni rastreo. El desarrollador no recibe ningún dato.**

## En este iPhone

**Servidores y claves.** Los nombres, las direcciones, los certificados y las claves de API de tus servidores están en el llavero de este iPhone. No se sincronizan con iCloud.

**Últimos valores.** Para arrancar más rápido, el llavero guarda también algunas cifras de cada servidor, como el espacio libre, la carga y cuántos contenedores están en marcha.

**Contraseñas.** Una contraseña que escribes solo queda en memoria para esa conexión y nunca se guarda. Raidboard nunca recibe tu cara, tu huella ni tu código.

**Terminal, archivos y encendido.** Raidboard recuerda la clave de host SSH confirmada, el puerto y las direcciones de hardware para encender el servidor. El texto del terminal no se guarda. Un archivo que abres o compartes queda en un almacenamiento protegido hasta que cierras los archivos. Si activas «Iniciar sesión sin contraseña», se crea una clave secreta en el chip de seguridad de este iPhone y nunca sale de él.

**Ajustes.** La apariencia, el idioma, las secciones visibles y los contenedores fijados se guardan en la app.

## Quién recibe algo

**Tu servidor.** Recibe cada petición junto con la clave de API y tu contraseña cuando inicias sesión. Por HTTP sin cifrar, otras personas de la misma red pueden leerlo.

**Tu red doméstica.** Al añadir un servidor, Raidboard lo busca en la red local. Al encenderlo, su dirección de hardware llega a todos los dispositivos de la red. Estas señales no contienen nada más.

**Otros sitios web.** Las páginas de Unraid y de tus contenedores pueden cargar contenido de otros servidores, por ejemplo iconos de apps. Esos servidores ven tu dirección IP, pero no tu clave ni tu contraseña.

**Otras apps.** Una app solo recibe un archivo si lo compartes con ella.

**Notificaciones, solo si las activas.** Solo las claves de API de los servidores activados están disponibles con el iPhone bloqueado tras el primer desbloqueo. Raidboard consulta los avisos en la primera dirección HTTPS verificada. Guarda un identificador interno, las horas de consulta, el estado de error y hasta 300 huellas de identificadores de avisos por servidor. iOS solo muestra el nombre del servidor y «Nueva advertencia». Desactivar las consultas borra esos datos y vuelve a restringir el acceso a las claves al iPhone desbloqueado. No interviene ningún servicio push.

## Borrar tus datos

**En este iPhone.** Al quitar un servidor en Raidboard se borran sus direcciones, claves y valores. Hazlo antes de eliminar la app, porque iOS puede conservar entradas en el llavero.

**En tu servidor.** La clave de API sigue siendo válida hasta que la borres en Unraid en Settings, Management Access, API Keys. Los archivos que borras quedan en la carpeta .Raidboard-Trash de su recurso compartido hasta que los elimines definitivamente. Desactiva «Iniciar sesión sin contraseña» antes de quitar un servidor; si no, queda una entrada sin uso en las claves SSH de root.

## Contacto

Pregunta en GitHub. Allí todo es público, así que no publiques claves ni direcciones. <https://github.com/phil1998n/Raidboard/issues>

A 1 de enero de 2027
