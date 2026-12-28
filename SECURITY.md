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
- **The app switcher.** iOS keeps a picture of the app when it leaves the screen.
  The terminal is covered first, unless you turn that off in Terminal Options.
  Lists of Macs and sessions, with their names and titles, are not covered.
- **Where data goes.** Only to the hosts you add.
- **What is logged.** A release build logs only whether this device's key is in
  the Secure Enclave or the keychain. A development build (the Debug
  configuration) also logs the public key, that a pairing question was shown,
  and connection results with their errors, for a computer on the cable. No
  build logs the private key, what you type or what a terminal shows.

## What it does not protect against

- Someone who holds your unlocked device. The app has no lock of its own, so
  they can use your sessions. Remove the device's line from
  `~/.ssh/authorized_keys` if you lose it (with fleet, `phone-access remove-key`).
- A host key you confirm without comparing it.
- Someone who records the traffic today and has a quantum computer later: the SSH
  library has no post-quantum key exchange yet. The private network encrypts the
  same traffic once more.
- An attached terminal can do whatever your account can. The key is not
  restricted to tmux.

The list of hosts (names, users, addresses, fingerprints) is a file in the app's
container. It is encrypted while the device is locked, and it is included in
device backups.
