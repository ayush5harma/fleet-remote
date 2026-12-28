# Changelog

## Unreleased

- iPad: the terminal is no longer empty after a narrow window was made wide
  while a session was open.

## 0.2.0 (2026-12-28)

- A pane opens full screen, even when its window is split. A bar above the
  terminal zooms out to all panes and in again, moves to the next and previous
  pane, and lists the panes with their states, the waiting ones first. The host's
  layout comes back when you leave, also when the app is killed.
- A message field with autocorrection, dictation and several lines. It is the
  first choice for agents; raw keys are for everything else. A message goes to
  the pane it was written for, even if another one comes to the front.
- One-tap answers (1, 2, 3, y, n, esc) while a pane needs you.
- Shift-tab and ctrl-C keys.
- The app lets go of the terminal about 15 seconds after you leave it, so that
  the window on the host gets its size back.
- The unsigned IPA no longer names the computer account that built it.

## 0.1.0 (2026-12-28)

The first version.

- Lists tmux panes on a Mac or Linux host over SSH, and attaches to one.
- Pairing by QR code, link or by hand, with the host's key pinned.
- A key made on the device, in the Secure Enclave where there is one.
- Tries all of a host's networks at once and reconnects after a drop.
- iPhone and iPad layouts.
- Asks before a paste that could run, before opening a link, and a second time
  before trusting a pairing link that poses as a saved Mac or leaves the private
  network.
- Stops asking a host that refused this device's key, so that sshd does not lock
  the device out.
