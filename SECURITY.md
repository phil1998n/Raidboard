# Security

## Reporting a problem

Please do not report security problems in a public issue. Use
[private vulnerability reporting](https://github.com/phil1998n/Raidboard/security/advisories/new) instead.
Never include a working API key. Only the latest version receives fixes.

## If your phone or key is lost

Delete the API key on your server under *Settings → Management Access → API Keys*. It stops working for the app.
Removing the server in the app only deletes the key from the phone.

If you managed the server with the app, also do this on the server:

- Change the root password if the app remembered it. You find it under *Users → root*.
- Delete the line ending in `raidboard` from `/root/.ssh/authorized_keys` if you set up an SSH key.

## Known limits

- `http` only works with private addresses and after you agree. The API key still travels unencrypted: anyone on the same network can read it, and a device that
  imitates an Unraid server at the same address can obtain it. Use HTTPS, or Tailscale or WireGuard when away from home.
- Managing shares, settings, power, mover, disk standby and SMART values needs the root password, because the API does not offer these functions. Root can
  do everything on the server. "View only" in the settings turns these areas off.
- Over `http`, the root password and the sign-in cookie can be read on the network. The app asks before each such
  sign-in and never remembers the password in that case. Such a sign-in ends when the phone changes to another network.
  SSH is always encrypted.
- Signing out ends the session at every address of the server that can be reached at that moment. A session at another
  address expires by itself.
- The file manager works as root over SSH, so share permissions do not limit it. It only changes files inside shares, does not follow links out of a
  share and leaves the share `system` alone. Deleted files go to a trash that only root can open. "View only" turns the file manager off.
- Raidboard only accepts files from other apps, never instructions. They are uploaded after you choose the folder, behind the app lock.
- The first SSH connection shows the host key fingerprint. Compare it, otherwise a device in between could obtain the
  password. A changed host key is never accepted silently.
- The SSH key of the phone cannot be copied from it, but the app can use it without asking again. Turn on the app lock.
- Pages of the web interface run the JavaScript of your server and its plugins. The app gives them no access to the
  phone, only opens your own server and sends other links to the browser. Images from other servers are loaded as in a
  browser.
- Instant messages of the optional plugin go through Google, encrypted for your phone. A message is only shown and never
  starts an action. Planned actions run on the server, even if the phone is off or lost. Delete them in the app or in Unraid.
- App lock protects against someone picking up your unlocked phone. It does not protect against a rooted phone or
  someone who knows its PIN.
- Debug builds can be read over USB debugging. For your own server use the `preview` or `release` build type.
