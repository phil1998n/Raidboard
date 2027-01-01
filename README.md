# Raidboard for iPhone

Native iPhone app for Unraid® servers: storage, containers, VMs, files, terminal and notifications.
Free, open source, no account, no ads, no tracking. English, German and Spanish.

[Privacy policy](PRIVACY.md) · [Questions and bug reports](https://github.com/phil1998n/Raidboard/issues) · [Raidboard project](https://github.com/phil1998n/Raidboard)

## What it does

- **Storage:** array, pools, shares and every disk. Start and stop the array, check parity
- **Containers and VMs:** start, stop, restart, pause and update, full searchable logs, console
- **Files and terminal** over SSH, if you like without a password, protected by Face ID or Touch ID
- **Server:** CPU, memory, temperature, network and UPS, restart, shutdown, Wake-on-LAN, and Unraid's own web interface
- **Optional [Raidboard plugin](https://github.com/phil1998n/Raidboard_plugin):** history, forecast and planned actions
- **Safety:** confirmations, view-only mode, app lock

Requires iOS 18 and Unraid 7.2 or newer. **Open demo** on the first screen shows the app with made-up data, without a server.

## Build

Open `Raidboard.xcodeproj` in Xcode 27.3, select the **Raidboard** scheme and an iPhone simulator, then run.
For a device, set your own team and bundle identifier.

`Raidboard.xcodeproj/Vendor/RaidSSH.xcframework` contains libssh2 1.11.1 and libcrypto from OpenSSL 3.5.10.
[Scripts/build-ssh.sh](Scripts/build-ssh.sh) builds it from the original sources.

Tests use a simulated server and never contact a real one. This branch is a snapshot with its own history and holds the source
of the published app version.

## Deutsch

Native iPhone-App für Unraid®-Server. Kostenlos, quelloffen, ohne Konto, Werbung und Tracking.
[Datenschutzerklärung](PRIVACY.md#datenschutzerklärung-für-raidboard-auf-dem-iphone) · [Fragen und Fehler melden](https://github.com/phil1998n/Raidboard/issues)

## License

Copyright © 2026 Philipp Niebler. [GPL-3.0-only](LICENSE) with [additional terms](ADDITIONAL-TERMS.md): keep the credits, and give modified
versions their own name and icon. Font, icons and libraries keep their own licenses, listed in the app under Credits.

Unraid® is a registered trademark of Lime Technology, Inc. Raidboard is an independent project, not made or endorsed by Lime Technology, Inc.
