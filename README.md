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

- Lists the tmux sessions of all your Macs on one screen, the ones that need you first, then working, then done, each with how long ago it last printed.
- Shows what a waiting session asks right there, and answers it with one tap: 1, 2, 3, y, n or esc. Nothing is sent if its screen changed in the meantime.
- Opens one full screen, even when its window is split. A strip shows every pane's state; one tap moves to another or shows them all, and one more leads to the next session that waits, on any Mac.
- Takes a message in a normal text field, with autocorrection, dictation and several lines, and types it into the pane. Or switch to raw keys, where every key goes straight to the terminal.
- Has the keys a phone lacks: esc, tab, shift-tab, ctrl, ctrl-C, arrows and return. When a pane needs you, 1, 2, 3, y, n and esc are one tap away; the other keys wait behind one button.
- Has a dark terminal with colours of its own that keeps text readable, or one that follows the system (Terminal Options). **Hide Controls** puts everything below it away while you read.
- Shows you a waiting `sudo` on a Mac that is set up for it, and approves that one command with Face ID. See [Approve sudo](#approve-sudo).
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

## Approve sudo

A `sudo` in a session you cannot reach waits for a password that nobody types. On a Mac where the owner turned on fleet's [phone approval](https://github.com/ayush5harma/fleet/blob/main/docs/phone-approval.md), the app shows that `sudo` while it is open: the exact command, who it runs as, the folder, the program that started it and the variables that can change it. **Approve** asks for Face ID and signs that one request. **Deny**, or no answer, lets `sudo` go on to ask at the Mac as before. No password is stored on the phone or sent.

<p align="center"><img src="docs/screenshots/iphone-approve.png" width="190" alt="A waiting sudo: the command, who it runs as, the folder, the program that started it, and Deny and Approve"> <img src="docs/screenshots/iphone-approve-warnings.png" width="190" alt="A request with warnings: it was cut, passes on hidden variables, and holds characters that hide or imitate others"></p>

**It covers `sudo` and nothing else.** Not the password windows of macOS, not `su`, not SSH passphrases or the keychain.

1. Open the Mac in the app and tap the shield. It is there only if the Mac asks phones, or did before.
2. Tap **Make a Key for Approving**. This is a second key, only for this.
3. Copy the public key. At the Mac, open a second Terminal window, run `sudo -i` in it and leave it for step 5.
4. In a new Terminal window outside tmux, run `/usr/bin/sudo /run/current-system/sw/bin/fleet-approver add my-phone --clipboard`. It asks for the last 12 characters of the key's fingerprint: type them as the phone shows them.
5. In the window from step 3, run `ssh-keygen -lf /var/db/fleet-approve/approvers/my-phone.pub`, compare all of the fingerprint with the phone's, and tap **I Compared It**. Until then the app only says that the Mac claims to have the key, because a program there could have put its own in place.

The same command lists the keys with `list` and removes one with `remove my-phone`.

Good to know:

- The app listens only while it is on the screen. A Mac asks one device at a time. If it does not let this one listen, the screen behind the shield says why and what to do: approval is turned off there, something else is listening, or this key is not enrolled. If a Mac that had the key says that it is gone, look there in a root shell (`sudo -i`, then `ls /var/db/fleet-approve/approvers`) before you enroll it again.
- Several can wait, from several Macs. The app shows one at a time and says which it is, such as 2 of 3; the list button shows them all, the soonest to expire first. Each needs its own Face ID, and a new one never takes the place of the one you are reading.
- Above the command stands who asks, such as "Claude Code, session hub", and what that session says the command is for. Both are its own words, in a dashed frame. They help you find the session and prove nothing: decide by the command.
- If you stop a `sudo` at the Mac, the phone says that it is no longer waiting and takes the buttons away.
- `sudo -e` is shown as editing files, not as running a command. Under any other name than `sudo`, such as `sudoedit`, the Mac does not ask a phone at all.
- Read before you approve. The app warns when the Mac cut the command, when variables are passed on that you cannot see, when the command line sets some itself, when the command is a shell or `su`, and when the text holds characters that hide or imitate others. With more than 200 that hide, it refuses the request. **Approve** works only after you have scrolled to the end.
- One approval is for one `sudo`. Only a Mac with fleet's `sudoRemembers` turned on also lets the next ones in that terminal through, for five minutes.
- Adding or changing a face or finger on the device ends the key. The app says so; make a new one and enroll it again.
- The screen behind the shield also turns listening off for that Mac and lists every key that can approve there. Remove any you do not know.
- Added the Mac by hand? If the app says that a request comes from another Mac, pair once with the code that `phone-access pair` shows.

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

Version 0.4.0, on 28 and 29 December 2026, against one Mac with fleet's `phone-access`, over Tailscale and with shells in the panes.

**On a real iPad:**

- updating from 0.3.0: the paired Mac and the device's key stay
- the list with what needs you first, zooming out and in, the next and previous pane, a message, the quick replies, the keys and typing straight into the terminal
- all four orientations, with the keyboard down and up
- the page for approving `sudo`, up to making a key
- the Mac's layout coming back after going to another app

**On a real iPhone:** approving real `sudo` commands with Face ID, also two that waited at the same time. That was a build from just before the new layout, which is installed there and has not been tried.

**On both with 0.3.0, not again since:** light and dark, every orientation of the iPhone, a narrow iPad window made wide again with a session open, and the Mac's layout coming back after going back or closing the app.

**With 0.1.0 or 0.2.0, not again since:** pairing, by the code on the iPhone and by a link on the iPad, and on the iPhone the screen for a key the Mac does not accept yet.

**Only in the simulator:** attaching again after the network drops, the terminal at every text size with the keyboard up, which must not end tmux, and iPhone Duo. Of approving `sudo`, with Face ID simulated: requests from two Macs, one that is stopped at the Mac, how listening goes on, and answers checked by the code of fleet's own module.

**Only in automated tests:** a changed host key, and a host without `phone-access`.

**Not at all:** iPhone Duo folded half open, since the simulator refuses to move the hinge from a test and no such device was at hand. What iOS says after a change of Face ID, NetBird from device to device, dictation, a hardware keyboard, and a Linux host. Messages were sent to shells, not yet to a running Claude Code.

## More

[How the app and the host talk](docs/pairing.md) · [Dependencies](docs/dependencies.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

MIT licence. Not affiliated with Anthropic, OpenAI, Google, Tailscale or NetBird.
