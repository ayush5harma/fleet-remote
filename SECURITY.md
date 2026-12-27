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
  it says who it is. A pairing link can never change a pin.
- **What a pairing link can do.** Anyone can make one, and any app or web page
  can open it. It is validated, shown, and kept only if you agree. Accept one
  only if it is on your own Mac's screen.
- **What a host can do.** It is trusted with what you type into it. Programs
  there can put text on this device's clipboard (tmux does, when you copy) but
  cannot read it, and only `http` and `https` links open.
- **Where data goes.** Only to the hosts you add.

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
