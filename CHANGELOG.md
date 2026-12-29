# Changelog

## 0.6.0 (2026-12-29)

- A session shows whose agent runs in it, by its maker's logo: Claude Code, Codex and
  ChatGPT, Antigravity, Gemini, GitHub Copilot, Cursor, OpenCode, Amp, Droid, Goose,
  Kiro, Mistral Vibe, Qwen Code, Cline, Crush and Aider. Grok, Kimi, Auggie, Junie and
  OpenHands get a badge with letters. The state's shape moves to the line beside it.
  Everything else keeps the shape it had.
- Agents that are Node or Python scripts are recognised too.
- The star that Claude Code starts its title with, a green square on iOS, is gone
  from the names.

## 0.5.0 (2026-12-29)

- The first screen is one list of the sessions on every Mac: the ones that need
  you, then working, then the rest, and the Macs last.
- A session that needs you shows the end of its screen there, with 1, 2, 3, y, n
  and esc. The key is sent only if the pane still waits and its screen is
  unchanged.
- A session's panes are a strip that shows each one's state. A button and a count
  on Back lead to the next one that waits, on any Mac.
- The keys are behind one button, and come in two rows where there is room.
- A new look for the approval sheet, with a bar for the time left, and for the
  list of waiting ones, which now says when a request has a warning. What is
  signed and how it is approved are unchanged.
- The first run is one screen with both steps of pairing.
- An agent's plan, read from its pane title, shows as a bar and "4 of 6" on the
  first screen.
- On iPad the Mac's page, with the shield for approvals, opens from its entry
  under Macs, and a Mac is removed by touching and holding it.

## 0.4.0 (2026-12-29)

If you approved `sudo` with a test build of this version, put this one on the
phone before you update fleet on the Mac. The older builds refuse what the newer
fleet sends.

- Approve a waiting `sudo` on a Mac with Face ID, one command at a time, where
  fleet's phone approval is on. It shows the whole request and warns about what
  can mislead. A page for each Mac turns it off, enrolls this device's key, has
  you compare it in a root shell and lists who else can approve. It covers `sudo`
  only.
- Several requests wait in a list, the soonest to expire first, and each needs its
  own Face ID. The one you read stays where it is.
- A request says which session asks and, in that session's words, what for, apart
  from what you approve.
- A request that was stopped at the Mac says so and loses its buttons.
- Fixed: a Mac added by a link while another Mac's page was open stayed at
  Connecting until you went back.
- Fixed: after a lost connection the list beside the terminal on iPad could say
  "refused" for up to a minute more, while the terminal was back.

Layout in every orientation, and on iPhone Duo:

- A window as low as a phone on its side gives its height to the terminal: two
  rows of controls, and one over the keyboard, with the title bar put away
  until the keyboard is down. The answers to a waiting program stay in that row,
  and the controls use the width. At the largest text the terminal keeps rows.
- The same holds where the keyboard leaves a wide window that low, as on an
  iPad mini on its side, where the terminal had 62 points while typing.
- With iPhone Duo half open and the fold across the screen, the terminal stays
  above the fold and the controls begin under it. This has not run on a
  folding device yet.
- The session, what was written, hidden controls, the keyboard and an open
  Terminal Options stay through a turn or a resize, also one that changes the
  screen to two columns.
- Fixed: a large iPhone on its side showed a white strip beside the terminal,
  at the camera area.
- On iPhone Duo's outer screen, Cancel and Add stay while a Mac is typed in.
- More has Previous Pane and Next Pane, for where the pane bar is away.
- Fixed: the key row kept its "more" mark over tab after a turn had made room
  for every key, and shift-tab touched the row's end.
- Fixed: "Always Dark" was hard to read in Terminal Options, the sheet sat over
  the message field on iPad, and Done now looks the same in both sheets.
- In two columns in light mode the title bar is light, so that the status bar
  over the sidebar stays readable.
- Building needs Xcode 27.1 or later.

## 0.3.0 (2026-12-28)

A redesign of every screen. Pairing, keys, pinned host keys and the question
before a paste work as before.

- Fixed: the app could end the tmux server, and every session in it. Asked by
  tmux how big it was, the terminal answered one row when the keyboard and large
  text left it that, and tmux 3.8 exits on it. 0.2.0 does this too. The app no
  longer answers; tmux has the size from the connection, and that is never under
  two columns by three rows.

- One theme from the icon, with light, dark and increased-contrast colours. A
  state has its own word and symbol as well as its colour. Green is for what can
  be tapped, amber for what waits.
- The app says Mac, not host.
- What needs you comes first, on the home screen too, across all hosts. Rows say
  how long ago the pane last printed, and a host says how it is connected.
- The terminal has its own 16 colours, and keeps every text readable against
  its background. It is dark by default; Terminal Options can make it follow the
  system.
- The pane bar moved to the bottom, with the quick replies, keys and message
  field. It steps aside while the phone's keyboard is up, and Hide Controls puts
  everything away to read.
- A phone on its side shows one row over its keyboard, the message field or the
  keys, so that Send stays in reach.
- The pane's title is whole: Keyboard moved into More, and a button to put the
  keyboard down is in the bar while it is up.
- This Device's Key moved into a More menu.
- Adding a Mac is two steps on one screen, and starts with copying this
  device's key.
- A new pane that needs you is felt, not only seen.
- Keyboard shortcuts for panes, refresh, adding and options; hover on iPad.
- Keys of 44 points, the most used first. While quick replies show they fold
  behind one button, and your choice is kept.
- Taller pane bar and send button, and lists that hold at accessibility text
  sizes. A long press shows a bottom control large.
- The pane switcher speaks what it shows, who is waiting too.
- iPad: the terminal is no longer empty after a narrow window was made wide
  while a session was open, and the Keyboard button still closes the keyboard
  there.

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
