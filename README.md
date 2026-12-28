# Fleet Remote

<p align="center"><img src="docs/app-icon.png" width="112" height="112" alt="A green terminal card at its prompt, with a second card turned behind it"></p>

See every tmux session on your Macs from an iPhone or iPad, see which one is waiting for you, and attach to it.

It is made for coding agents (Claude Code, Codex and others) that run in tmux while you are away from the desk. It connects over plain SSH, on a private network such as Tailscale or NetBird that your phone and your Mac share.

<p align="center"><img src="docs/screenshots/ipad-terminal.png" width="720" alt="iPad: sessions in the sidebar, the terminal beside them"></p>

This is early software: one real iPhone, one real Mac, over Tailscale. See [what was tested](#what-was-tested).

| Sessions | Terminal | Connection lost |
| --- | --- | --- |
| <img src="docs/screenshots/iphone-sessions.png" width="240" alt="A list of sessions; the one that needs you is first"> | <img src="docs/screenshots/iphone-typing.png" width="240" alt="A terminal attached to a tmux pane, with a row of extra keys above the keyboard"> | <img src="docs/screenshots/iphone-reconnecting.png" width="240" alt="The same terminal after the connection dropped, with a notice that says so"> |

## What it does

- Lists the tmux panes on each host, the ones that need you first, then working, then done.
- Attaches to one: a real terminal on the same tmux session, with esc, tab, ctrl, arrows, return and paste above the keyboard.
- Reconnects when the network comes back. tmux never stopped, so you are where you were.
- Tries all of a host's networks at once and shows which one it used.
- On iPad, keeps the sessions in a sidebar and works with a hardware keyboard.

Nothing is sent anywhere except to your own hosts. There is no account and no analytics.

## What you need

- iPhone or iPad with iOS or iPadOS 26.
- A Mac or Linux host with sshd and tmux. On a Mac, turn on **System Settings > General > Sharing > Remote Login**.
- A network both are on.

A Mac set up by [fleet](https://github.com/ayush5harma/fleet) adds pairing by QR code and the state of each session, through its [`phone-access`](https://github.com/ayush5harma/fleet/blob/main/docs/phone-access.md) command. Without it the app works, but does not know what each session is doing.

## Set up a host

1. In the app, tap the key button and copy **This Device's Key**.
2. On the host, add it as one line to `~/.ssh/authorized_keys`. With fleet, run `phone-access add-key`, paste it and do the step it prints.
3. In the app, tap **+**. Scan the code that `phone-access pair` shows, or type the address, user and port.
4. If you typed it, the app shows the host's key and asks if you trust it. Compare it with the host:

   ```sh
   for key in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$key"; done
   ```

To remove a device's access, delete its line from `~/.ssh/authorized_keys`. With fleet, use `phone-access remove-key`, because fleet writes that file.

### NetBird

Being signed in on both devices is not enough. Each must list the other under **Peers** in its NetBird app. The server's access rules decide that, so if one is missing, ask whoever runs the server. The app cannot change it.

If you add a network after pairing, pair again: the link carries only the networks that gave the Mac an address when it was made.

## Good to know

- tmux gives a window one size. While the phone is attached, the same window on your Mac may shrink to match; it grows back when you use it there.
- Attaching selects the pane's window for everyone who is attached to that session.
- iOS stops the app a short time after you leave it. The app attaches again when you come back.
- To scroll back with a finger, turn on `set -g mouse on` in tmux.

## Install on your own device

There is no App Store version. There are two ways, and both sign the app with your own Apple account.

**Build it with your team.** You need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

1. Add your Apple account in Xcode's settings, under Accounts. A free one works.
2. Run `scripts/generate-project.sh`, then `open FleetRemote.xcodeproj`.
3. In the FleetRemote target, under Signing & Capabilities, choose your team. If Xcode says the bundle identifier is taken, change it to one of your own.
4. Connect the device, choose it as the destination and run.

**Sideload the unsigned app.** Download the `.ipa` from the [latest release](https://github.com/ayush5harma/fleet-remote/releases/latest), or make it with `scripts/build-ipa.sh`. Open it in a sideloading tool such as AltStore or Sideloadly, which signs and installs it.

The first time, iOS may ask you to turn on **Settings > Privacy & Security > Developer Mode**, and to trust your certificate under **Settings > General > VPN & Device Management**. An app signed with a free account stops opening after seven days; install it again to renew it.

## What was tested

**On a real iPhone**, on 28 December 2026, against a Mac with fleet's `phone-access`, over Tailscale:

- pairing by scanning the code
- the screen for a key the Mac does not accept yet, then adding the key on the Mac
- logging in with the key in the Secure Enclave
- attaching to a session

**Only in the simulator:** the iPad layout, and attaching again after the network drops.

**Only in automated tests:** a changed host key, and a host without `phone-access`.

**Not at all:** a real iPad, NetBird from device to device, a hardware keyboard, and a Linux host.

## More

[How the app and the host talk](docs/pairing.md) · [Dependencies](docs/dependencies.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

MIT licence. Not affiliated with Anthropic, OpenAI, Google, Tailscale or NetBird.
