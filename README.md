# Fleet Remote

<p align="center"><img src="docs/app-icon.png" width="112" height="112" alt="A green terminal card at its prompt, with a second card turned behind it"></p>

See every tmux session on your Macs from an iPhone or iPad, see which one is waiting for you, and attach to it.

It is made for coding agents (Claude Code, Codex and others) that run in tmux while you are away from the desk. It connects over plain SSH, on a private network such as Tailscale or NetBird that your phone and your Mac share.

<p align="center"><img src="docs/screenshots/ipad-terminal.png" width="720" alt="iPad: what needs you and the other sessions in the sidebar, the terminal beside them"></p>

This is early software: one real iPhone, one real iPad and one real Mac, over Tailscale. See [what was tested](#what-was-tested).

| Sessions | One pane | All panes | A message |
| --- | --- | --- | --- |
| <img src="docs/screenshots/iphone-sessions.png" width="190" alt="A list of sessions; the one that needs you is first, in its own section"> | <img src="docs/screenshots/iphone-pane.png" width="190" alt="One pane filling the screen, with the pane bar, one-tap answers, keys and message field below it"> | <img src="docs/screenshots/iphone-all-panes.png" width="190" alt="The same window zoomed out to its four panes"> | <img src="docs/screenshots/iphone-message.png" width="190" alt="A message being written in a text field above the keyboard"> |

## What it does

- Lists the tmux panes on each Mac, the ones that need you first, then working, then done, each with how long ago it last printed. The first screen shows what needs you on any host.
- Opens one full screen, even when its window is split. One tap shows all panes and one tap goes back; others move to the next pane or to the one that is waiting.
- Takes a message in a normal text field, with autocorrection, dictation and several lines, and types it into the pane. Or switch to raw keys, where every key goes straight to the terminal.
- Has the keys a phone lacks: esc, tab, shift-tab, ctrl, ctrl-C, arrows and return. When a pane needs you, 1, 2, 3, y, n and esc are one tap away, and the other keys wait behind one button.
- Has a dark terminal with colours of its own that keeps text readable, or one that follows the system (Terminal Options). **Hide Controls** puts everything below it away while you read.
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

1. In the app, tap **+** and **Copy This Device's Key** (the **More** menu on the first screen has it too).
2. On the host, add it as one line to `~/.ssh/authorized_keys`. With fleet, run `phone-access add-key`, paste it and do the step it prints.
3. Back in **+**, scan the code that `phone-access pair` shows, paste its link, or open **Type It In** for the address, user and port.
4. If you typed it, the app shows the host's key and asks if you trust it. Compare it with the host:

   ```sh
   for key in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$key"; done
   ```

To remove a device's access, delete its line from `~/.ssh/authorized_keys`. With fleet, use `phone-access remove-key`, because fleet writes that file.

### NetBird

Being signed in on both devices is not enough. Each must list the other under **Peers** in its NetBird app. The server's access rules decide that, so if one is missing, ask whoever runs the server. The app cannot change it.

If you add a network after pairing, pair again: the link carries only the networks that gave the Mac an address when it was made.

## Good to know

- tmux gives a window one size and one zoom, shared by everyone attached. While the phone is attached, the same window on your Mac shrinks and shows the same single pane. It goes back when you leave the terminal, or about 15 seconds after you leave the app. To keep the split view, turn off **Open Panes Full Screen** in Terminal Options. If the phone loses its network, the host has to notice first; `ClientAliveInterval 15` in its `sshd_config` makes that quick.
- Attaching selects the pane's window for everyone who is attached to that session.
- The app attaches again when you come back to it.
- The message field is the first choice for agents and raw keys for everything else. Tap the button in the bottom left corner to change; the app remembers your choice for each host, for agents and for everything else separately.
- To scroll back with a finger, turn on `set -g mouse on` in tmux.

## Install on your own device

There is no App Store version. There are two ways, and both sign the app with your own Apple account.

**Build it with your team.** You need Xcode 27.1 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

1. Add your Apple account in Xcode's settings, under Accounts. A free one works.
2. Run `scripts/generate-project.sh`, then `open FleetRemote.xcodeproj`.
3. In the FleetRemote target, under Signing & Capabilities, choose your team. If Xcode says the bundle identifier is taken, change it to one of your own.
4. Connect the device, choose it as the destination and run.

**Sideload the unsigned app.** Download the `.ipa` from the [latest release](https://github.com/ayush5harma/fleet-remote/releases/latest), or make it with `scripts/build-ipa.sh`. Open it in a sideloading tool such as AltStore or Sideloadly, which signs and installs it.

To get updates as well, add this source to [Eider](https://github.com/ayush5harma/eider) or another tool that reads AltStore sources: `https://raw.githubusercontent.com/ayush5harma/fleet-remote/main/apps.json`

The first time, iOS may ask you to turn on **Settings > Privacy & Security > Developer Mode**, and to trust your certificate under **Settings > General > VPN & Device Management**. An app signed with a free account stops opening after seven days; install it again to renew it.

## What was tested

Version 0.3.0, on 28 December 2026, against one Mac with fleet's `phone-access`, over Tailscale and with shells in the panes.

**On a real iPhone and a real iPad:**

- updating from 0.2.0: the paired Mac and the device's key stay
- the lists with what needs you first, zooming out and in, the next and previous pane, a message, the quick replies and the keys
- every orientation the device turns to, with the keyboard down and up, and light and dark
- the Mac's layout coming back: after going back on the iPhone, after another app and after closing the app on the iPad
- on the iPad, a narrow window made wide again with a session open

**With 0.1.0 or 0.2.0, not again since:** pairing, by the code on the iPhone and by a link on the iPad, and on the iPhone the screen for a key the Mac does not accept yet.

**Only in the simulator:** attaching again after the network drops, and the terminal at every text size with the keyboard up, which must not end tmux.

**Only in automated tests:** a changed host key, and a host without `phone-access`.

**Not at all:** NetBird from device to device, dictation, a hardware keyboard, and a Linux host. Messages were sent to shells, not yet to a running Claude Code.

**The layout for every orientation and iPhone Duo, on a device:** nothing yet. It has run in simulators only, and iPhone Duo's half-open layout has not run anywhere: the simulator refuses to move the hinge from a test.

## More

[How the app and the host talk](docs/pairing.md) · [Dependencies](docs/dependencies.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

MIT licence. Not affiliated with Anthropic, OpenAI, Google, Tailscale or NetBird.
