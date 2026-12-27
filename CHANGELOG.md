# Changelog

## 0.1.0 (unreleased)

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
