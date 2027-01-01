<img src="docs/icon.png" width="96" alt="">

# Raidboard para iPhone

[English](README.md) · [Deutsch](README.de.md) · Español

App de iPhone para servidores Unraid®: almacenamiento, recursos compartidos, contenedores Docker, máquinas virtuales, archivos, terminal y avisos.
Gratuita, de código abierto, sin cuenta y sin rastreo. La app está disponible en español, inglés y alemán.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-apoyar-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/phil1998n)

<a href="https://youtu.be/R5N_OryQdEs"><img src="docs/video.webp" width="97%" alt="Ver el vídeo de Raidboard en YouTube"></a>

<p>
<img src="docs/screenshots/es/overview.jpg" width="16%" alt="Resumen">
<img src="docs/screenshots/es/storage.jpg" width="16%" alt="Discos">
<img src="docs/screenshots/es/containers.jpg" width="16%" alt="Contenedores">
<img src="docs/screenshots/es/files.jpg" width="16%" alt="Archivos">
<img src="docs/screenshots/es/history.jpg" width="16%" alt="Historial">
<img src="docs/screenshots/es/log.jpg" width="16%" alt="Registro completo de un contenedor">
</p>

<sub>Las imágenes muestran datos inventados. El vídeo muestra la app de Android.</sub>

> **La versión para el App Store está en preparación.** Hasta entonces puedes [compilar la app](#compilar) tú mismo. ¿Buscas la app de Android? Está en la [página principal](https://github.com/phil1998n/Raidboard/blob/main/README.es.md).

## Qué puede hacer

- **Resumen:** estado del servidor, espacio libre, CPU, memoria, temperaturas, red y SAI
- **Discos:** array, pools, recursos compartidos y cada disco con su uso, temperatura y errores de lectura. Iniciar y detener el array, también si está cifrado,
  comprobar la paridad y ver las comprobaciones anteriores
- **Contenedores y VM:** iniciar, detener, reiniciar y pausar, también varios contenedores a la vez, actualizar contenedores, fijar tus favoritos, seguir, buscar y guardar registros completos, consola dentro del contenedor, abrir interfaces web
- **Archivos:** explorar tus recursos compartidos por SSH, ver, subir, compartir, cambiar de nombre, mover y eliminar archivos, con papelera
- **Gestión:** reiniciar, apagar o encender el servidor por la red de casa (Wake-on-LAN), terminal SSH, y recursos compartidos, ajustes, plugins y aplicaciones a través de la propia interfaz web de Unraid dentro de la app
- **Avisos:** leer y archivar las advertencias de Unraid, y si quieres, también como notificaciones en el iPhone. iOS decide cuándo se comprueba en segundo plano
- **Con el [plugin de Raidboard](https://github.com/phil1998n/Raidboard_plugin), opcional, en tu servidor:** historial de semanas, previsión cuando queda poco espacio, acciones programadas, valores de tarjeta gráfica, ventiladores y ZFS, búsqueda del servidor en la red de casa. Todo lo demás funciona sin él
- **Seguridad:** confirmaciones que indican el servidor, modo «Solo ver» y bloqueo de la app con Face ID, Touch ID o código
- **A tu gusto:** claro, oscuro o como el sistema, ordenar u ocultar las secciones del resumen
- **Varios servidores** y una demo con datos inventados para probar

**Aún no está en la app de iPhone:** widget en la pantalla de inicio, mensajes instantáneos y botones propios para el mover y el reposo de los discos.

**Probado:** Raidboard funciona en un iPhone real con un servidor real, también los valores en vivo de los contenedores por SSH y los registros completos.
La mayoría de las acciones que modifican el servidor solo se han probado hasta ahora con servidores simulados, y falta la comprobación en iOS 18.

Raidboard es un proyecto independiente. No lo desarrolla ni lo respalda Lime Technology, Inc. Unraid® es una marca
registrada de Lime Technology, Inc.

## Requisitos

- iPhone con iOS 18 o posterior
- Unraid 7.2 o posterior (a partir de esa versión incluye la API GraphQL oficial)

## Cómo se conecta

Raidboard se comunica directamente con la API de Unraid de tu servidor. Al añadir un servidor puedes autorizar el acceso en la página de tu propio
servidor, que crea una clave de API propia para la app, o pegar tú mismo una clave.

- Las claves de API se guardan en el llavero de este iPhone y no se sincronizan con iCloud.
- Una acción confirmada solo se ejecuta en el servidor que aparece en la pregunta.
- Los certificados desconocidos nunca se aceptan en silencio. Confirmas el servidor una vez y, si cambia, la app avisa.
- HTTP sin cifrar requiere tu consentimiento expreso. Otras personas de la misma red pueden leer entonces la clave. Es mejor usar HTTPS.
- El terminal y los archivos usan SSH con la clave del servidor confirmada. La contraseña de root nunca se guarda. Si quieres, la sustituye una clave en el chip de seguridad del iPhone, que desbloqueas con Face ID, Touch ID o código.
- Para el acceso desde fuera de casa usa Tailscale o WireGuard. No expongas tu servidor a internet.

Más información en la [política de privacidad](PRIVACY.md).

**¿No aparecen la CPU y la RAM de un contenedor?** Probablemente el servicio de la API de Unraid está bloqueado. Ejecuta `unraid-api restart` en el terminal o toca **Ver valores por SSH**.

## Compilar

Abre `Raidboard.xcodeproj` en Xcode 27.3, elige el esquema **Raidboard** y un simulador de iPhone, y ejecuta la app.
Para tu propio iPhone, indica tu equipo y un identificador de app propio.

`Raidboard.xcodeproj/Vendor/RaidSSH.xcframework` contiene libssh2 1.11.1 y libcrypto de OpenSSL 3.5.10.
[Scripts/build-ssh.sh](Scripts/build-ssh.sh) lo compila a partir de las fuentes originales. Las pruebas usan un servidor simulado y nunca se conectan a uno real.

Esta rama es una copia con su propio historial y contiene el código fuente de la versión publicada de la app.

## Hecho con

- Swift y SwiftUI, sin paquetes de terceros para la interfaz
- [libssh2](https://libssh2.org) y [OpenSSL](https://www.openssl.org) para SSH
- Llavero y Secure Enclave para las claves

## Material de terceros

- Tipografía: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Logotipos de programas: [Simple Icons](https://simpleicons.org), en su mayoría CC0, algunos con licencia propia. Los logotipos son marcas de sus propietarios.
- Imágenes 3D: creadas para este proyecto

Los textos de las licencias están en la app, en los ajustes, en Créditos, Licencias.

## Ayuda y licencia

Preguntas y errores: [Issues](https://github.com/phil1998n/Raidboard/issues). Son públicos, así que no publiques claves ni direcciones.

© 2026 Philipp Niebler. [GPL-3.0-only](LICENSE) con [condiciones adicionales](ADDITIONAL-TERMS.md): conserva los créditos y da a las versiones modificadas un nombre y un icono propios.
