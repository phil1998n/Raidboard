<img src="docs/icon.png" width="96" alt="">

# Raidboard

English · [Deutsch](README.de.md) · [Español](README.es.md)

Android app for Unraid® servers: storage, shares, Docker containers, virtual machines, settings, terminal and notifications.
Free, open source, no account, no tracking. The app speaks English, German and Spanish.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-support-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/phil1998n)

<a href="https://youtu.be/C2-ncF3Cl1E"><img src="docs/screenshots/en/video.webp" width="97%" alt="Watch the Raidboard video on YouTube"></a>

<p>
<img src="docs/screenshots/en/overview.webp" width="19%" alt="Overview">
<img src="docs/screenshots/en/storage.webp" width="19%" alt="Storage">
<img src="docs/screenshots/en/containers.webp" width="19%" alt="Containers">
<img src="docs/screenshots/en/manage.webp" width="19%" alt="Manage">
<img src="docs/screenshots/en/widget.webp" width="19%" alt="Home screen widget">
</p>

## What it does

- **Overview:** server status, free space, CPU, memory, temperatures, network and UPS (apcupsd or the NUT plugin). The most important values also as a home screen widget and a Quick Settings tile
- **Storage:** array, pools, shares and every disk with usage, temperature and read errors. Start and stop the array, also an encrypted one,
  check parity and see past checks, start the mover, put disks to sleep, read SMART values
- **Containers and VMs:** start, stop and restart, several containers at once, update containers, pin favorites, see how much space a container and its log need, search and save full logs, console inside a container, open web interfaces
- **Manage:** edit shares, restart or shut down the server, turn it on over the home network (Wake-on-LAN), SSH terminal, and settings, plugins and apps through Unraid's
  own web interface inside the app
- **Files:** browse your shares over SSH, view, upload, download, rename, move and delete files, with a trash. Share files from other apps straight into a share
- **Notifications:** read and archive Unraid's warnings, optionally also as notifications on your phone
- **With the optional [Raidboard plugin](https://github.com/phil1998n/Raidboard_plugin) on your server:** encrypted instant messages, history over weeks, a forecast when space runs low,
  planned actions, values for graphics card, fans and ZFS, SMART values without waking disks, available plugin updates, finding the server in the home network.
  Everything else works without it
- **Safety:** confirmations that name the server, view-only mode, app lock with fingerprint, face or screen lock
- **Your way:** light, dark or like the system, arrange or hide the sections of the overview, hide those of the bottom bar
- **Several servers**, and a demo server with made-up data for trying it out

**Tested:** Raidboard runs on a real phone with a real server (Unraid 7.4.1), including saving shares, stopping the array,
restart, shutdown, the mover, disk standby, SMART values, Wake-on-LAN, and the plugin with instant messages and a planned
action. The file manager, starting an encrypted array, planned restarts and shutdowns, and ZFS values have only been tested with simulated
servers so far.

Raidboard is an independent project and is not made or endorsed by Lime Technology, Inc. Unraid® is a registered trademark
of Lime Technology, Inc.

## Requirements

- Android 8 or newer
- Unraid 7.2 or newer (the official GraphQL API is built in from there)

## Installation

1. Download the APK from the [latest release](https://github.com/phil1998n/Raidboard/releases/latest) on your phone.
2. Open it. If Android asks, allow your browser or file manager to install apps.

A Google Play version is in preparation. It has the same signature, so you can switch between the two without reinstalling
the app or setting up your servers again.

To check the download, compare the SHA-256 fingerprint of the signing certificate, for example with
`apksigner verify --print-certs`:

```
d37f0f03bfb00aeff3e8e3577e534b91245441d2f485873086ea0e1193b64520
```

## How it connects

Raidboard talks directly to the Unraid API on your server. When adding a server you either approve access in
the WebGUI, which creates a separate API key for the app, or paste a key yourself.

- API keys are encrypted with a key from the Android Keystore and excluded from backups.
- A confirmed action only ever runs on the server named in the question.
- Unknown certificates are never accepted silently. You confirm the fingerprint once, a change triggers a warning.
- Redirects are never followed with the API key.
- Plain HTTP needs your explicit consent and only works with private addresses (home network or VPN). Anyone on the
  same network can then read the key. After every network change the app first checks without the key that an Unraid
  API answers, but a device that imitates one can still obtain the key. Prefer HTTPS.
- The API cannot edit shares, change settings, restart the server, start the mover, switch disk standby or read SMART values. For that you can sign in with the root password, which
  is only remembered over HTTPS and if you want it. A UPS on the NUT plugin needs this sign-in too. The terminal and the file manager use SSH with a confirmed host key.
- For access away from home use Tailscale or WireGuard. Do not expose your server to the internet.
- Instant messages are off until you connect the phone. Your server encrypts them for this phone, Google only delivers them.
- Sleeping disks stay asleep: the app only uses queries that do not spin them up. You wake a disk yourself.

## Built with

- [Kotlin](https://kotlinlang.org), [Jetpack Compose](https://developer.android.com/compose) and Material 3 for the interface
- [Apollo Kotlin](https://github.com/apollographql/apollo-kotlin) for the official Unraid GraphQL API,
  [OkHttp](https://square.github.io/okhttp/) for the connections
- [JSch](https://github.com/mwiede/jsch) for SSH, [ConnectBot termlib](https://github.com/connectbot/termlib) for the terminal
- Android Keystore for API keys, passwords and the SSH key
- Tests with JUnit, Robolectric, MockWebServer and Apache MINA SSHD, on every pull request also on emulators with Android 8 and 16

## Building

JDK 21 and the Android SDK are required.

```
./gradlew assembleDebug        # APK in app/build/outputs/apk/debug
./gradlew testDebugUnitTest    # tests, including a simulated Unraid server
```

## Structure

| Package | Content |
| --- | --- |
| `domain` | Models, actions, permissions, error types, `UnraidApi` |
| `data` | API access, web interface sign-in, SSH, certificates, WebGUI approval, storage, polling, demo server |
| `ui.state` | ViewModels and screen states |
| `ui.screens` | Stateless screens |
| `ui.components`, `ui.theme` | Shared building blocks and theme |
| `background` | Queries without the open app, shared by widget and notifications |
| `watch` | Phone notifications |
| `push` | Instant messages of the optional plugin: registration, decryption |
| `transfer` | File transfers, sharing from other apps |
| `work` | Transfers and updates in the notification shade |
| `tile` | Quick Settings tile |
| `widget` | Home screen widget: values, background refresh, setup |

`app/src/main/graphql/schema.graphqls` contains only the part of the Unraid API that the app uses.

## Third-party assets

- Font: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Icons: [Phosphor](https://phosphoricons.com), MIT
- Program logos: [Simple Icons](https://simpleicons.org), mostly CC0, a few with their own license. The logos are trademarks of their owners.
- 3D images: rendered for this project

License texts are in `licenses/` and in the app under Settings, Licenses.

## Support

Raidboard is free and has no ads. If you like it, you can buy me a coffee on **[Ko-fi](https://ko-fi.com/phil1998n)**.
It is voluntary and unlocks nothing: every feature is free.

## Credits

Idea and development: **Philipp Niebler** ([phil1998n](https://github.com/phil1998n))

## License

Copyright (C) 2026 Philipp Niebler. Raidboard is licensed under the [GNU GPL 3.0](LICENSE) with
[additional terms](ADDITIONAL-TERMS.md). In short:

- You may use, study, change and share Raidboard, also commercially.
- If you distribute it, changed or not, you must provide the complete source code under the same license.
- The credits must stay, in the source and in the app.
- Modified versions must be marked as changed and need their own name, icon and application ID.

The license texts are binding, not this summary.
