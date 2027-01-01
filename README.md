<img src="docs/icon.png" width="96" alt="">

# Raidboard for iPhone

English · [Deutsch](README.de.md) · [Español](README.es.md)

iPhone app for Unraid® servers: storage, shares, Docker containers, virtual machines, files, terminal and notifications.
Free, open source, no account, no tracking. The app speaks English, German and Spanish.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-support-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/phil1998n)

<a href="https://youtu.be/6ezW9obPMv0"><img src="docs/video.webp" width="97%" alt="Watch the Raidboard video on YouTube"></a>

<p>
<img src="docs/screenshots/en/overview.jpg" width="16%" alt="Overview">
<img src="docs/screenshots/en/storage.jpg" width="16%" alt="Storage">
<img src="docs/screenshots/en/containers.jpg" width="16%" alt="Containers">
<img src="docs/screenshots/en/files.jpg" width="16%" alt="Files">
<img src="docs/screenshots/en/history.jpg" width="16%" alt="History">
<img src="docs/screenshots/en/log.jpg" width="16%" alt="Full container log">
</p>

<sub>The pictures show made-up data. The video shows the Android app.</sub>

> **The App Store version is in preparation.** Until then you can [build the app yourself](#building). Looking for the Android app? It is on the [main page](https://github.com/phil1998n/Raidboard).

## What it does

- **Overview:** server status, free space, CPU, memory, temperatures, network and UPS
- **Storage:** array, pools, shares and every disk with usage, temperature and read errors. Start and stop the array, also an encrypted one,
  check parity and see past checks
- **Containers and VMs:** start, stop, restart and pause, several containers at once, update containers, pin favorites, follow, search and save full logs, console inside a container, open web interfaces
- **Files:** browse your shares over SSH, view, upload, share, rename, move and delete files, with a trash
- **Manage:** restart or shut down the server, turn it on over the home network (Wake-on-LAN), SSH terminal, and shares, settings, plugins and apps through Unraid's own web interface inside the app
- **Notifications:** read and archive Unraid's warnings, optionally also as notifications on your iPhone. iOS decides when the app may check in the background
- **With the optional [Raidboard plugin](https://github.com/phil1998n/Raidboard_plugin) on your server:** history over weeks, a forecast when space runs low, planned actions, values for graphics card, fans and ZFS, finding the server in the home network. Everything else works without it
- **Safety:** confirmations that name the server, view-only mode, app lock with Face ID, Touch ID or passcode
- **Your way:** light, dark or like the system, arrange or hide the sections of the overview
- **Several servers**, and a demo with made-up data for trying it out

**Not in the iPhone app yet:** home screen widget, instant messages, starting the mover and putting disks to sleep with a button.

**Tested:** Raidboard runs on a real iPhone with a real server, including live container values over SSH and full logs.
Most actions that change the server have only been tested with simulated servers so far, and iOS 18 is still to be checked.

Raidboard is an independent project and is not made or endorsed by Lime Technology, Inc. Unraid® is a registered trademark
of Lime Technology, Inc.

## Requirements

- iPhone with iOS 18 or newer
- Unraid 7.2 or newer (the official GraphQL API is built in from there)

## How it connects

Raidboard talks directly to the Unraid API on your server. When adding a server you either approve access on your server's own page,
which creates a separate API key for the app, or paste a key yourself.

- API keys are kept in the Keychain of this iPhone and are not synchronized with iCloud.
- A confirmed action only ever runs on the server named in the question.
- Unknown certificates are never accepted silently. You confirm the server once, a change triggers a warning.
- Plain HTTP needs your explicit consent. Anyone on the same network can then read the key. Prefer HTTPS.
- Terminal and files use SSH with a confirmed host key. The root password is never saved. If you like, a key in the security chip of the iPhone replaces it, unlocked with Face ID, Touch ID or passcode.
- For access away from home use Tailscale or WireGuard. Do not expose your server to the internet.

More in the [privacy policy](PRIVACY.md).

**No values for CPU and RAM of a container?** Then the API service of Unraid is probably stuck. Run `unraid-api restart` in the terminal, or tap **Show values over SSH**.

## Building

Open `Raidboard.xcodeproj` in Xcode 27.3, select the **Raidboard** scheme and an iPhone simulator, then run.
For your own iPhone, set your team and your own bundle identifier.

`Raidboard.xcodeproj/Vendor/RaidSSH.xcframework` contains libssh2 1.11.1 and libcrypto from OpenSSL 3.5.10.
[Scripts/build-ssh.sh](Scripts/build-ssh.sh) builds it from the original sources. Tests use a simulated server and never contact a real one.

This branch is a snapshot with its own history and holds the source of the published app version.

## Built with

- Swift and SwiftUI, without third-party packages for the interface
- [libssh2](https://libssh2.org) and [OpenSSL](https://www.openssl.org) for SSH
- Keychain and Secure Enclave for keys

## Third-party assets

- Font: [Instrument Sans](https://github.com/Instrument/instrument-sans), OFL 1.1
- Program logos: [Simple Icons](https://simpleicons.org), mostly CC0, a few with their own license. The logos are trademarks of their owners.
- 3D images: rendered for this project

License texts are in the app under Settings, Credits, Licenses.

## Help and license

Questions and bugs: [Issues](https://github.com/phil1998n/Raidboard/issues). They are public, so please do not post keys or addresses.

© 2026 Philipp Niebler. [GPL-3.0-only](LICENSE) with [additional terms](ADDITIONAL-TERMS.md): keep the credits, and give modified versions their own name and icon.
