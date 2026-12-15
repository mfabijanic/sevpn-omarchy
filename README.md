# SoftEther VPN for Omarchy

![SoftEther VPN bar widget: the panel with the connection switch, the internet bypass switch, the connection list and the active session](preview.png)

An [Omarchy](https://omarchy.org/) bar widget for [sevpn](https://github.com/mfabijanic/sevpn), the SoftEther VPN
client manager (`sevpnd` service, `sevpnctl` CLI and `sevpn-gui`).

This is an independent project. It is not affiliated with or endorsed by the SoftEther VPN Project.

- **Bar icon**: a locked shield while a VPN is connected, a shield with arrows while one connects, an urgent
  warning when a connection failed or `sevpnctl` is missing or too old, and a dimmed crossed-out shield when
  everything is disconnected. The tooltip lists the connections and their states.
- **Panel**: a switch for the main connection (the connected one, otherwise the last one used, otherwise the
  only one), every connection with its state and server (click or the button at its end to connect or
  disconnect), and the session of the active connection: server, addresses, interface, protocol, time
  connected, data sent and received, and whether IPv6 outside the VPN is blocked and the kill switch is on.
  *Open sevpn* starts `sevpn-gui` for settings, logs and diagnostics.
- **Internet bypass**: a switch below the main one, shown while the main connection is connected and allows
  the [internet bypass](https://github.com/mfabijanic/sevpn#internet-bypass) (sevpn 0.5.0 or newer). With the bypass on,
  internet traffic and DNS go through the local network and the company networks stay reachable through the
  VPN. The switch is greyed out while the kill switch is on. The connection list, the session details
  and the tooltip show when the bypass is on.
- **Mouse**: left click opens the panel, right click connects or disconnects the main connection, middle click
  opens `sevpn-gui`.
- **Keyboard** (panel open): arrows and Enter, Space for the main connection, `B` for the internet bypass, `O`
  to open `sevpn-gui`.
- **Language**: follows Omarchy's language (English and Croatian; others fall back to English), including the
  messages that come from `sevpnctl`.

The widget does not poll: it keeps one `sevpnctl monitor` running, which prints a line when the sevpn service
reports a change (and every 30 s as a safety net). While the panel is open it also reads `sevpnctl status --json` for the session
details (every 2 s by default). Connecting and disconnecting run `sevpnctl -c <name> up --no-wait` and
`sevpnctl -c <name> down`, and the bypass switch runs `sevpnctl -c <name> bypass on|off`. It sends no
notifications of its own, since `sevpn-gui` already does.

The widget reads the output of `sevpnctl` in chunks and keeps only a bounded amount: a monitor line over
64 KiB is dropped, a status over 256 KiB is stopped and dropped, and an action keeps the first 8 KiB of its
messages. A status call that takes longer than 10 s is stopped, and so is an action that takes longer
than 30 s, which then shows an error. A stalled `sevpnctl` therefore cannot keep the controls busy.

## Requirements

The widget is a front end for sevpn, which is installed separately:

- [sevpn](https://github.com/mfabijanic/sevpn) 0.2.0 or newer (for `sevpnctl monitor`), and 0.5.0 or newer
  for the internet bypass switch. The panel's setup installs it on Arch Linux / Omarchy (see below);
  elsewhere see [Build and install](https://github.com/mfabijanic/sevpn#build-and-install).
  The bypass switch also needs a connection that allows it (`allow_bypass`, "Allow internet bypass" in
  sevpn's connection editor).
- SoftEther VPN Client, which sevpn controls.
- At least one connection set up in sevpn.

Without sevpn the bar icon shows a warning and the panel offers the setup. This is sevpn's own window,
which *Open sevpn* starts:

<a href="https://github.com/mfabijanic/sevpn"><img src="https://raw.githubusercontent.com/mfabijanic/sevpn/main/docs/screenshot.png" alt="The sevpn window, a separate program: the connection list and an active VPN session" width="600"></a>

## Install

Everything in one line: the plugin, then sevpn, the SoftEther VPN Client and the sevpn service (Arch Linux /
Omarchy, x86_64), asking before every change:

```sh
omarchy plugin add https://github.com/mfabijanic/sevpn-omarchy.git --enable && ~/.config/omarchy/plugins/io.github.mfabijanic.sevpn/bin/sevpn-setup
```

Or add only the plugin and let its panel guide you:

```sh
omarchy plugin add https://github.com/mfabijanic/sevpn-omarchy.git --enable
```

When the plugin is already installed, `omarchy plugin add` stops the line; run
`omarchy plugin update io.github.mfabijanic.sevpn` and then `bin/sevpn-setup` instead.

The widget lands in the right section of the bar; move it with
`omarchy bar move io.github.mfabijanic.sevpn --section left`.

Open the panel. Until everything is in place it shows a **Setup** checklist (sevpn installed, its
service running, a VPN connection added) and one button for the next step. Install, update and start
run `bin/sevpn-setup` in Omarchy's floating terminal, which asks before every change (default no) and
lets sudo ask for the password there:

1. **sevpn**: downloads the package pinned in [`setup/sevpn.pin`](setup/sevpn.pin) from the
   [sevpn releases](https://github.com/mfabijanic/sevpn/releases) over https, checks its SHA-256 against the
   pin and installs it with `sudo pacman -U`. Before asking, it says that the package brings `sevpnd`, a
   system service that runs as root and starts on demand over D-Bus, and that the bar widget starts it as
   soon as sevpn is installed (step 3 only decides about starting it at boot). A sevpn that is already
   installed, at least as new as the pin,
   is left alone, and so is one installed without pacman. A newer pin comes with `omarchy plugin update`.
2. **SoftEther VPN Client**: the AUR package `softethervpn` (`omarchy-pkg-aur-add`, built from source). Its
   `softethervpn-client.service` stays disabled, since sevpnd starts vpnclient itself. A client unpacked by
   hand that root does not own (sevpnd ignores it) can be renamed out of the way; nothing is read from it,
   so the connections' passwords are set again.
3. **Service**: `sudo systemctl enable --now sevpnd`, or only a start, each when confirmed, and a
   restart (also confirmed) after an update of sevpn.
4. **Connection**: *Add a VPN connection* opens `sevpn-gui`, to add a connection or import a `.vpn` file.

The setup can also run by hand, all steps or one:

```sh
~/.config/omarchy/plugins/io.github.mfabijanic.sevpn/bin/sevpn-setup [--step install|client|service|connection]
```

On other systems, or for a sevpn built from source, follow the [sevpn README](https://github.com/mfabijanic/sevpn#build-and-install).

Settings (Setup > Plugins):

| Setting | Default | |
|---|---|---|
| sevpnctl command | `sevpnctl` | Name or full path of `sevpnctl` |
| Session details refresh | 2 s | How often the open panel refreshes the session details |

## Remove

```sh
omarchy plugin remove io.github.mfabijanic.sevpn
```

## Development

```sh
node --test tests/
shellcheck bin/sevpn-setup scripts/pin-sevpn.sh
omarchy plugin validate .
omarchy agent look plugin "$PWD"
```

After a sevpn release, pin its package: `scripts/pin-sevpn.sh vX.Y.Z` (needs `gh`; checks the download
against the release's `SHA256SUMS`).

## License

GPL-3.0-or-later
