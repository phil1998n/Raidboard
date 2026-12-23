<img src="docs/icon.png" width="96" alt="">

# Raidboard

English · [Deutsch](README.de.md) · [Español](README.es.md)

Android app for Unraid® servers: storage, shares, Docker containers, virtual machines, settings, terminal and notifications.
Free, open source, no account, no tracking. The app speaks English, German and Spanish.

> Early development, tested so far with Unraid 7.4.1. Raidboard is an independent project and is not
> made or endorsed by Lime Technology, Inc. Unraid® is a registered trademark of Lime Technology, Inc.

## Requirements

- Android 8 or newer
- Unraid 7.2 or newer (the official GraphQL API is built in from there)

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
- The API cannot edit shares, change settings or restart the server. For that you can sign in with the root password, which
  is only remembered over HTTPS and if you want it. The terminal uses SSH with a confirmed host key.
- For access away from home use Tailscale or WireGuard. Do not expose your server to the internet.
- Sleeping disks stay asleep: the app only uses queries that do not spin them up.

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
| `data` | API access, certificates, WebGUI approval, storage, polling, demo server |
| `ui.state` | ViewModels and screen states |
| `ui.screens` | Stateless screens |
| `ui.components`, `ui.theme` | Shared building blocks and theme |
| `widget` | Home screen widget: values, background refresh, setup |

`app/src/main/graphql/schema.graphqls` contains only the part of the Unraid API that the app uses.

## Third-party assets

- Font: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Icons: [Phosphor](https://phosphoricons.com), MIT
- Program logos: [Simple Icons](https://simpleicons.org), mostly CC0, a few with their own license. The logos are trademarks of their owners.
- 3D images: rendered for this project

License texts are in `licenses/` and in the app under Settings, Licenses.

## Credits

Idea and development: **Philipp Niebler** ([phil1998n](https://github.com/phil1998n))

If you like Raidboard, you can support its development on [Ko-fi](https://ko-fi.com/phil1998n). It is voluntary
and unlocks nothing: every feature is free.

## License

Copyright (C) 2026 Philipp Niebler. Raidboard is licensed under the [GNU GPL 3.0](LICENSE) with
[additional terms](ADDITIONAL-TERMS.md). In short:

- You may use, study, change and share Raidboard, also commercially.
- If you distribute it, changed or not, you must provide the complete source code under the same license.
- The credits must stay, in the source and in the app.
- Modified versions must be marked as changed and need their own name, icon and application ID.

The license texts are binding, not this summary.
