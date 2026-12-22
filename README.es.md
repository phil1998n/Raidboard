<img src="docs/icon.png" width="96" alt="">

# Raidboard

[English](README.md) · [Deutsch](README.de.md) · Español

App de Android para servidores Unraid®: almacenamiento, recursos compartidos, contenedores Docker, máquinas virtuales,
ajustes, terminal y avisos.
Gratuita, de código abierto, sin cuenta y sin rastreo. La app está disponible en español, inglés y alemán.

> En fase inicial de desarrollo, probada hasta ahora con Unraid 7.4.1. Raidboard es un proyecto independiente. No lo
> desarrolla ni lo respalda Lime Technology, Inc. Unraid® es una marca registrada de Lime Technology, Inc.

## Requisitos

- Android 8 o posterior
- Unraid 7.2 o posterior (a partir de esa versión incluye la API GraphQL oficial)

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
  con la contraseña de root, que solo se recuerda con HTTPS y si tú quieres. El terminal usa SSH con una clave de servidor confirmada.
- Para acceder fuera de casa, usa Tailscale o WireGuard. No expongas tu servidor a internet.
- Los discos en reposo siguen en reposo: la app solo usa consultas que no los activan.

Más información en la [política de privacidad](PRIVACY.md#política-de-privacidad-de-raidboard) y en
[SECURITY.md](SECURITY.md) (en inglés).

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

## Créditos

Idea y desarrollo: **Philipp Niebler** ([phil1998n](https://github.com/phil1998n))

Si te gusta Raidboard, puedes apoyar su desarrollo en [Ko-fi](https://ko-fi.com/phil1998n). Es voluntario y no
desbloquea nada: todas las funciones son gratuitas.

## Licencia

Copyright (C) 2026 Philipp Niebler. Raidboard se distribuye bajo la [GNU GPL 3.0](LICENSE) con
[condiciones adicionales](ADDITIONAL-TERMS.md). En resumen:

- Puedes usar, estudiar, modificar y compartir Raidboard, también con fines comerciales.
- Si lo distribuyes, modificado o no, debes facilitar el código fuente completo bajo la misma licencia.
- Los créditos deben conservarse, en el código y en la app.
- Las versiones modificadas deben indicarse como tales y necesitan un nombre, un icono y un ID de aplicación propios.

Son vinculantes los textos de las licencias en inglés, no este resumen.
