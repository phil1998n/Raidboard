# Raidboard

Android app for Unraid® servers: storage, Docker containers, virtual machines and notifications.
Free, open source, no account, no tracking. English and German.

> Early development. Not yet tested against a real server. Raidboard is an independent project and is not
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

`app/src/main/graphql/schema.graphqls` contains only the part of the Unraid API that the app uses.

## Third-party assets

- Font: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Icons: [Phosphor](https://phosphoricons.com), MIT
- Program logos: [Simple Icons](https://simpleicons.org), CC0. The logos are trademarks of their owners.
- 3D images: rendered for this project

License texts are in `licenses/` and in the app under Settings, Licenses.

## License

[GPL-3.0](LICENSE)
