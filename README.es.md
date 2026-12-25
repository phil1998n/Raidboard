<img src="docs/icon.png" width="96" alt="">

# Raidboard

[English](README.md) · [Deutsch](README.de.md) · Español

App de Android para servidores Unraid®: almacenamiento, recursos compartidos, contenedores Docker, máquinas virtuales,
ajustes, terminal y avisos.
Gratuita, de código abierto, sin cuenta y sin rastreo. La app está disponible en español, inglés y alemán.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-apoyar-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/phil1998n)

<a href="https://youtu.be/EGHh8terwXg"><img src="docs/screenshots/es/video.webp" width="97%" alt="Ver el vídeo de Raidboard en YouTube"></a>

<p>
<img src="docs/screenshots/es/overview.webp" width="19%" alt="Resumen">
<img src="docs/screenshots/es/storage.webp" width="19%" alt="Discos">
<img src="docs/screenshots/es/containers.webp" width="19%" alt="Contenedores">
<img src="docs/screenshots/es/manage.webp" width="19%" alt="Gestión">
<img src="docs/screenshots/es/widget.webp" width="19%" alt="Widget en la pantalla de inicio">
</p>

## Qué puede hacer

- **Resumen:** estado del servidor, espacio libre, CPU, memoria, temperaturas, red y SAI (apcupsd o el plugin NUT). Lo más importante también como widget en la pantalla de inicio y como mosaico en los ajustes rápidos
- **Discos:** array, pools, recursos compartidos y cada disco con su uso, temperatura y errores de lectura. Iniciar y
  detener el array, también si está cifrado, comprobar la paridad y ver las comprobaciones anteriores, iniciar el mover, suspender discos, leer valores SMART
- **Contenedores y VM:** iniciar, detener y reiniciar, también varios contenedores a la vez, actualizar contenedores, fijar tus favoritos, ver cuánto espacio ocupan un contenedor y su registro, buscar en los registros completos y guardarlos, consola dentro del contenedor, abrir interfaces web
- **Gestión:** editar recursos compartidos, reiniciar, apagar o encender el servidor por la red de casa (Wake-on-LAN), terminal SSH, y ajustes, plugins y
  aplicaciones a través de la propia interfaz web de Unraid dentro de la app
- **Archivos:** explorar tus recursos compartidos por SSH, ver, subir, descargar, cambiar de nombre, mover y eliminar archivos, con papelera. Compartir archivos de otras apps directamente en un recurso
- **Avisos:** leer y archivar las advertencias de Unraid, y si quieres, también como notificaciones en el móvil
- **Con el [plugin de Raidboard](https://github.com/phil1998n/Raidboard_plugin), opcional, en tu servidor:** mensajes instantáneos cifrados, historial de semanas, previsión cuando queda poco espacio,
  acciones programadas, valores de tarjeta gráfica, ventiladores y ZFS, valores SMART sin despertar discos, actualizaciones de plugins y búsqueda del servidor en la red de casa.
  Todo lo demás funciona sin él
- **Seguridad:** confirmaciones que indican el servidor, modo «Solo ver» y bloqueo de la app con huella, rostro o bloqueo de
  pantalla
- **A tu gusto:** claro, oscuro o como el sistema, ordenar u ocultar las secciones del resumen y ocultar las de la barra inferior
- **Varios servidores** y un servidor de demostración con datos inventados para probar

**Probado:** Raidboard funciona en un teléfono real con un servidor real (Unraid 7.4.1), también al guardar recursos
compartidos, detener el array, reiniciar, apagar, el mover, el reposo de los discos, los valores SMART, Wake-on-LAN y el
plugin con mensajes instantáneos y una acción programada. El gestor de archivos, iniciar un array cifrado, los reinicios y apagados programados y
los valores de ZFS solo se han probado hasta ahora con servidores simulados.

Raidboard es un proyecto independiente. No lo desarrolla ni lo respalda Lime Technology, Inc. Unraid® es una marca
registrada de Lime Technology, Inc.

## Requisitos

- Android 8 o posterior
- Unraid 7.2 o posterior (a partir de esa versión incluye la API GraphQL oficial)

## Instalación

1. Descarga en tu teléfono el APK de la [última versión](https://github.com/phil1998n/Raidboard/releases/latest).
2. Ábrelo. Si Android lo pregunta, permite que tu navegador o gestor de archivos instale aplicaciones.

Se está preparando una versión para Google Play. Tiene la misma firma, así que puedes cambiar de una a otra sin reinstalar
la app ni volver a configurar tus servidores.

Para comprobar la descarga, compara la huella SHA-256 del certificado de firma, por ejemplo con
`apksigner verify --print-certs`:

```
d37f0f03bfb00aeff3e8e3577e534b91245441d2f485873086ea0e1193b64520
```

## Cómo se conecta

Raidboard se comunica directamente con la API de Unraid de tu servidor. Al añadir un servidor puedes autorizar el acceso
en la WebGUI, que crea una clave de API propia para la app, o pegar tú mismo una clave.

- Las claves de API se cifran con una clave de Android Keystore y no se incluyen en las copias de seguridad.
- Una acción confirmada solo se ejecuta en el servidor que aparece en la pregunta.
- Los certificados desconocidos nunca se aceptan sin avisar. Confirmas la huella una vez y, si cambia, la app te avisa.
- La app nunca sigue redirecciones con la clave de API.
- HTTP sin cifrar requiere tu consentimiento expreso y solo funciona con direcciones privadas (red doméstica o VPN).
  Cualquiera que esté en la misma red puede leer entonces la clave. Tras cada cambio de red, la app comprueba primero sin
  la clave que responde una API de Unraid, pero un dispositivo que la imite puede obtener la clave. Es preferible HTTPS.
- La API no permite editar recursos compartidos, cambiar ajustes ni reiniciar el servidor. Para eso puedes iniciar sesión
  con la contraseña de root, que solo se recuerda con HTTPS y si tú quieres. Un SAI conectado al plugin NUT también necesita este inicio de sesión. El terminal y el gestor de archivos usan SSH con una clave de servidor confirmada.
- Para acceder fuera de casa, usa Tailscale o WireGuard. No expongas tu servidor a internet.
- Los mensajes instantáneos están desactivados hasta que conectes el móvil. Tu servidor los cifra para ese móvil y Google solo los entrega.
- Los discos en reposo siguen en reposo: la app solo usa consultas que no los activan. Tú decides cuándo despertar un disco.

Más información en la [política de privacidad](PRIVACY.md#política-de-privacidad-de-raidboard) y en
[SECURITY.md](SECURITY.md) (en inglés).

## Tecnología utilizada

- [Kotlin](https://kotlinlang.org), [Jetpack Compose](https://developer.android.com/compose) y Material 3 para la interfaz
- [Apollo Kotlin](https://github.com/apollographql/apollo-kotlin) para la API GraphQL oficial de Unraid,
  [OkHttp](https://square.github.io/okhttp/) para las conexiones
- [JSch](https://github.com/mwiede/jsch) para SSH, [ConnectBot termlib](https://github.com/connectbot/termlib) para el terminal
- Android Keystore para las claves de API, las contraseñas y la clave SSH
- Pruebas con JUnit, Robolectric, MockWebServer y Apache MINA SSHD, en cada pull request también en
  emuladores con Android 8 y 16

## Compilar

Necesitas JDK 21 y el SDK de Android.

```
./gradlew assembleDebug        # APK en app/build/outputs/apk/debug
./gradlew testDebugUnitTest    # pruebas, también con un servidor Unraid simulado
```

La estructura del código se explica en la [versión en inglés](README.md#structure).

## Recursos de terceros

- Fuente: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Iconos: [Phosphor](https://phosphoricons.com), MIT
- Logotipos de programas: [Simple Icons](https://simpleicons.org), en su mayoría CC0, algunos con licencia propia. Los
  logotipos son marcas de sus propietarios.
- Imágenes 3D: creadas para este proyecto

Los textos de las licencias están en `licenses/` y en la app, en Ajustes, Licencias.

## Apoyar el proyecto

Raidboard es gratuito y no tiene publicidad. Si te gusta, puedes invitarme a un café en
**[Ko-fi](https://ko-fi.com/phil1998n)**. Es voluntario y no desbloquea nada: todas las funciones son gratuitas.

## Créditos

Idea y desarrollo: **Philipp Niebler** ([phil1998n](https://github.com/phil1998n))

## Licencia

Copyright (C) 2026 Philipp Niebler. Raidboard se distribuye bajo la [GNU GPL 3.0](LICENSE) con
[condiciones adicionales](ADDITIONAL-TERMS.md). En resumen:

- Puedes usar, estudiar, modificar y compartir Raidboard, también con fines comerciales.
- Si lo distribuyes, modificado o no, debes facilitar el código fuente completo bajo la misma licencia.
- Los créditos deben conservarse, en el código y en la app.
- Las versiones modificadas deben indicarse como tales y necesitan un nombre, un icono y un ID de aplicación propios.

Son vinculantes los textos de las licencias en inglés, no este resumen.
