# SoftEther VPN for Omarchy

![SoftEther VPN bar widget: the panel with the connection switch, the connection list and the active session](preview.png)

An [Omarchy](https://omarchy.org/) bar widget for **sevpn**, the SoftEther VPN client manager (`sevpnd` service,
`sevpnctl` CLI and `sevpn-gui`).

- **Bar icon**: a locked shield while a VPN is connected, a shield with arrows while one connects, an urgent
  warning when a connection failed or `sevpnctl` is missing or too old, and a dimmed crossed-out shield when
  everything is disconnected. The tooltip lists the connections and their states.
- **Panel**: a switch for the main connection (the connected one, otherwise the last one used, otherwise the
  only one), every connection with its state and server (click or the button at its end to connect or
  disconnect), and the session of the active connection: server, addresses, interface, protocol, time
  connected, data sent and received, and whether IPv6 outside the VPN is blocked and the kill switch is on.
  *Open sevpn* starts `sevpn-gui` for settings, logs and diagnostics.
- **Mouse**: left click opens the panel, right click connects or disconnects the main connection, middle click
  opens `sevpn-gui`.
- **Keyboard** (panel open): arrows and Enter, Space for the main connection, `O` to open `sevpn-gui`.
- **Language**: follows Omarchy's language (English and Croatian; others fall back to English), including the
  messages that come from `sevpnctl`.

The widget does not poll: it keeps one `sevpnctl monitor` running, which prints a line when the sevpn service
reports a change (and every 30 s as a safety net). While the panel is open it also reads `sevpnctl status --json` for the session
details (every 2 s by default). Connecting and disconnecting run `sevpnctl -c <name> up --no-wait` and
`sevpnctl -c <name> down`. It sends no notifications of its own, since `sevpn-gui` already does.

It needs sevpn 0.2.0 or newer (`sevpnctl monitor`).

## Install

```sh
omarchy plugin add https://github.com/mfabijanic/sevpn-omarchy.git --enable
```

The widget lands in the right section of the bar; move it with
`omarchy bar move io.github.mfabijanic.sevpn --section left`.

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
omarchy plugin validate .
omarchy agent look plugin "$PWD"
```

## License

GPL-3.0-or-later
