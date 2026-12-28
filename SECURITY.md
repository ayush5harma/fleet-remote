# Security

Please report a suspected vulnerability privately, through the repository's
**Security > Report a vulnerability** page on GitHub, not in a public issue. Give
the version or commit and the steps, with made-up hosts and keys. There is no
guaranteed response time.

## What the app protects, and how

- **This device's key.** Made on the device at first run. With a Secure Enclave
  it is a P-256 key that exists only inside it, and the app stores a handle no
  other device can use. Without one (the app checks) it is an Ed25519 key. Either
  is in the keychain, readable only while the device is unlocked, and never
  synced or backed up. The app shows only the public half.
- **Who the host is.** A host's key is pinned from the pairing code, or from the
  key you confirm on the first connection. The app refuses any other key before
  it says who it is. A pairing link can never change a pin. If the saved list
  cannot be read, nothing is written over it, and the app says so.
- **What a pairing link can do.** Anyone can make one, and any app or web page
  can open it. It is validated, shown, and kept only if you agree. The app asks
  a second time when the link uses the name of a Mac you already have, or an
  address outside the private network it names. A link for a Mac you have can
  change its port and addresses, never its name or keys. Accept one only if it is
  on your own Mac's screen.
- **What a host can do.** It is trusted with what you type into it. Programs
  there cannot read this device's clipboard. They can write to it only if you
  allow that in Terminal Options (off by default, at most 100 kB each time, and
  the app says when it happens). Only `http` and `https` links open, after the
  app has shown where they lead.
- **Pasting.** Text with a line break is sent only after a question that shows
  the number of lines and the first one, because the lines can run as they
  arrive.
- **Messages.** What you write in the message field goes to the pane it was
  written for. Control characters are removed, so it can type but not press
  keys. On the host it passes through a tmux buffer that is deleted at once, and
  it is never part of a command line, where other users could see it. A message
  you have not sent is kept in memory only.
- **Lines and answers on the first screen.** For a pane that needs you, the app
  reads what its screen shows, over the same connection, and draws the end of it
  as plain text. It is kept in memory only, never logged, and left out of the
  picture in the app switcher. An answer there is one key to that one pane, and
  the host sends it only if the pane still waits and its screen still reads as it
  did; otherwise nothing is sent. It is never retried. Those lines are written by
  whatever runs in the pane, so they can claim anything. Where the question may
  not be whole on them, there are no answers.
- **Approving `sudo`.** Only on a Mac whose owner turned it on and enrolled this
  device by hand. The key for it is separate from the one the app logs in with.
  It exists only in the Secure Enclave, and iOS lets it sign only after Face ID
  or Touch ID, asked anew for every request; the passcode is no way around it.
  It stops working when the faces or fingers on the device change. The signature
  covers the request byte for byte as it arrived, and the Mac accepts it for that
  one `sudo` only, unless its owner set `sudo` to remember an approval.
- **What a request can do.** Its command, folder, variables and program name are
  chosen by whoever ran `sudo`, which may be a program that wants to be mistaken
  for you. The app reads it strictly and refuses what it does not fully know. It
  shows all of it as plain text, names characters that hide or reorder others,
  warns about what is missing and about shells, whose input it cannot show, and
  enables Approve only after a second and after you have reached the end. A
  request with more than 200 characters that would not show is refused. Which Mac
  asks is decided by its pinned host key; a request that names another one, as one
  passed on from there would, cannot be approved. `sudo -e` is shown as editing files: you see which, not what the
  caller's editor changes in them. Under another name than its own, such as
  through a link called `sudoedit`, `sudo` can edit files without its command
  line saying so, and fleet asks no phone then.
- **Who asks.** The names of the session, and its words about what the command is
  for, are outside the signature. The Mac looks them up as your user, so any
  program of yours can choose them. The app frames them apart from the request,
  names their hidden characters too, and never shows them in place of the
  command. The line with which the Mac says that a request is gone can only take
  one away.
- **What it cannot show.** You see the command, not the file that will run. Read
  fleet's
  [phone approval](https://github.com/ayush5harma/fleet/blob/main/docs/phone-approval.md)
  before you rely on it.
- **What the Mac says about keys.** The app hears from your account on the Mac
  which keys can approve and why it may not listen, so a program that runs there
  as you can make either up. The app therefore asks you to compare the enrolled
  key in a root shell and shows it as in place only after you said that you did.
  When a Mac that had the key says that it does not, or stops answering, the app
  says so and has you look there first, before anything is enrolled again.
- **The app switcher.** iOS keeps a picture of the app when it leaves the screen.
  The terminal is covered first, unless you turn that off in Terminal Options.
  Lists of Macs and sessions, with their names and titles, are not covered; the
  terminal lines on the first screen are hidden.
- **Where data goes.** Only to the hosts you add.
- **What is logged.** A release build logs only whether this device's key is in
  the Secure Enclave or the keychain. A development build (the Debug
  configuration) also logs the public key, that a pairing question was shown, that
  a `sudo` request came (not what it said),
  and connection results with their errors, for a computer on the cable. No
  build logs the private key, what you type or what a terminal shows.

## What it does not protect against

- Someone who holds your unlocked device. The app has no lock of its own, so
  they can use your sessions. Remove the device's line from
  `~/.ssh/authorized_keys` if you lose it (with fleet, `phone-access remove-key`).
- Approving a command you did not read, or one that does something else than its
  name says.
- A host key you confirm without comparing it.
- Someone who records the traffic today and has a quantum computer later: the SSH
  library has no post-quantum key exchange yet. The private network encrypts the
  same traffic once more.
- An attached terminal can do whatever your account can. The key is not
  restricted to tmux.

The list of hosts (names, users, addresses, fingerprints) is a file in the app's
container. It is encrypted while the device is locked, and it is included in
device backups.
