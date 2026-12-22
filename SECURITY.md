# Security

## Reporting a problem

Please do not report security problems in a public issue. Use
[private vulnerability reporting](https://github.com/phil1998n/Raidboard/security/advisories/new) instead.
Never include a working API key. Only the latest version receives fixes.

## If your phone or key is lost

Delete the API key on your server under *Settings → Management Access → API Keys*. It stops working for the app.
Removing the server in the app only deletes the key from the phone.

## Known limits

- `http` only works with private addresses and after you agree. The API key still travels unencrypted: anyone on the same network can read it, and a device that
  imitates an Unraid server at the same address can obtain it. Use HTTPS, or Tailscale or WireGuard when away from home.
- App lock protects against someone picking up your unlocked phone. It does not protect against a rooted phone or
  someone who knows its PIN.
- Debug builds can be read over USB debugging. For your own server use the `preview` or `release` build type.
