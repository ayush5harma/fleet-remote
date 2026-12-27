# Fleet Remote

<p align="center"><img src="docs/app-icon.png" width="112" height="112" alt="A grid of four panes, one lit, with a signal arc"></p>

See every tmux session on your Macs from an iPhone or iPad, see which one is waiting for you, and attach to it.

It is made for coding agents (Claude Code, Codex and others) that run in tmux while you are away from the desk. It connects over plain SSH, on a private network such as Tailscale or NetBird that your phone and your Mac share.

<p align="center"><img src="docs/screenshots/ipad-terminal.png" width="720" alt="iPad: sessions in the sidebar, the terminal beside them"></p>

This is early software. It has been run in the simulator, not yet on a real device. See [what is not proven](#not-proven-yet).

| Sessions | Terminal | Connection lost |
| --- | --- | --- |
| <img src="docs/screenshots/iphone-sessions.png" width="240" alt="A list of sessions; the one that needs you is first"> | <img src="docs/screenshots/iphone-typing.png" width="240" alt="A terminal attached to a tmux pane, with a row of extra keys above the keyboard"> | <img src="docs/screenshots/iphone-reconnecting.png" width="240" alt="The same terminal after the connection dropped, with a notice that says so"> |

## What it does

- Lists the tmux panes on each host, the ones that need you first, then working, then done.
- Attaches to one: a real terminal on the same tmux session, with esc, tab, ctrl, arrows, return and paste above the keyboard.
- Reconnects when the network comes back. tmux never stopped, so you are where you were.
- Tries all of a host's addresses at once and shows which network it used.
- On iPad, keeps the sessions in a sidebar and works with a hardware keyboard.

Nothing is sent anywhere except to your own hosts. There is no account and no analytics.

## What you need

- iPhone or iPad with iOS or iPadOS 26.
- A Mac or Linux host with sshd and tmux. On a Mac, turn on **System Settings > General > Sharing > Remote Login**.
- A network both are on.

A Mac set up by [fleet](https://github.com/ayush5harma/fleet) will add pairing by QR code and the state of each session through its `phone-access` command. That command is not released yet. Without it the app works, but does not know what each session is doing.

## Set up a host

1. In the app, tap the key button and copy **This Device's Key**.
2. On the host, add it as one line to `~/.ssh/authorized_keys`. With fleet, run `phone-access add-key`, paste it and do the step it prints.
3. In the app, tap **+**. Scan the code that `phone-access pair` shows, or type the address, user and port.
4. If you typed it, the app shows the host's key and asks if you trust it. Compare it with the host:

   ```sh
   for key in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$key"; done
   ```

To remove a device's access, delete its line from `~/.ssh/authorized_keys`. With fleet, use `phone-access remove-key`, because fleet writes that file.

## Good to know

- tmux gives a window one size. While the phone is attached, the same window on your Mac may shrink to match; it grows back when you use it there.
- Attaching selects the pane's window for everyone who is attached to that session.
- iOS stops the app a short time after you leave it. The app attaches again when you come back.
- To scroll back with a finger, turn on `set -g mouse on` in tmux.

## Install

There is no App Store version. [Build it](CONTRIBUTING.md) with Xcode, or run `scripts/build-ipa.sh` for an unsigned `.ipa` to sign with your own certificate.

## Not proven yet

- Nothing has run on a real iPhone or iPad. That includes the camera, a hardware keyboard, a change of network, and Tailscale or NetBird on the phone.
- The tests and the app's walkthrough use a stand-in for `phone-access`, `scripts/fake-phone-access`. Both were also run once against a development copy of the real command (package tests, and the walkthrough on iPad). Pairing in the app, by scanning or pasting, was not.

## More

[How the app and the host talk](docs/pairing.md) · [Dependencies](docs/dependencies.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

MIT licence. Not affiliated with Anthropic, OpenAI, Google, Tailscale or NetBird.
