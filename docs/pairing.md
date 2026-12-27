# Between the app and the host

This is the contract with [fleet](https://github.com/ayush5harma/fleet)'s
`phone-access` command. At the time of writing that command is planned, not
released, so this page is the app's side of the agreement. In the code it lives
in two files: `PairingLink.swift` and `HostContract.swift`.

## The pairing link

`phone-access pair` prints this link and shows it as a QR code:

```
fleet-remote://pair?v=1&name=example-mac&user=dev&port=22&addr=tailscale,192.0.2.10&addr=netbird,198.51.100.7&dns=tailscale,example-mac.example&key=SHA256:AAAA...&key=SHA256:BBBB...
```

| Field | Times | Meaning |
| --- | --- | --- |
| `v` | 0 or 1 | Format version. Missing means `1`. The app refuses any other value and asks for an update. |
| `user` | 1 | The account to log in as. |
| `addr` | 1 to 16, with `dns` | `network,address`. `network` is `tailscale`, `netbird` or another short word of ASCII letters, digits, `-` and `_`. IPv4 or IPv6, without brackets. |
| `dns` | any | `network,name`, the same for a DNS name. |
| `key` | 1 to 8 | The fingerprint of one host key, as `ssh-keygen -lf` prints it: `SHA256:` and 43 base64 characters. |
| `port` | 0 or 1 | Missing means `22`. |
| `name` | 0 or 1 | What to call the host. Missing means the first address. |

Rules:

- Values are percent-encoded UTF-8. `+` means itself, not a space; encoding it
  as `%2B` is the safest.
- The app ignores fields it does not know. A field it knows but cannot accept
  makes the whole link invalid, and so does a second `user`, `port`, `name` or
  `v`.
- The link is at most 4096 bytes.
- List the fingerprint of every host key the app can use: Ed25519 and ECDSA. An
  RSA fingerprint does no harm, but the app cannot use an RSA host key.
- The link holds no secret. It does decide which machine the app trusts, so the
  app shows it and asks before it keeps anything.
- Pairing a host again (same user, one key in common) refreshes its name, port
  and addresses. It never adds or changes a trusted key. A link for a known
  address with different keys is refused.

## Listing sessions

The app runs `phone-access sessions --json` and reads:

```json
{"version":1,"host":"example-mac","networks":[{"name":"tailscale","state":"up","address":"192.0.2.10","dnsName":"example-mac.example"}],"sessions":[{"id":"$0","name":"main","attached":true,"windows":[{"index":1,"name":"claude","panes":[{"id":"%1","title":"device-fleet","command":"claude","state":"working","activity":1766860000,"width":156,"height":36}]}]}]}
```

- `state` is `working`, `needs-you`, `done` or empty. A word the app does not
  know counts as empty.
- `activity` is in seconds since 1970.
- Only `sessions` and each pane's `id` are required.
- `networks` is not used yet: the app knows which address it connected to.
- Titles must be the real text. tmux doubles every backslash in names and
  titles (seen in 3.8), and without a UTF-8 locale it replaces other characters
  with `_`. An SSH command usually has no locale, so call `tmux -u`.

## Attaching

The app opens a terminal (`xterm-256color`) and runs
`phone-access attach '%1'`. The target is the **pane id**, because it is the only
name that stays the same while the pane lives. Exit status 0 means detached or
finished; anything else is shown as "tmux could not open this pane".

## Hosts without phone-access

Exit status 127 means there is no such command. The app then uses tmux itself,
`tmux -u list-panes -a -F ...` and `tmux -u attach-session -t '%1'`, and does not
show states. A `phone-access` that fails in another way is also covered by tmux,
and is asked again next time.

## How commands are run

sshd starts commands with a short `PATH`, and the login shell can be one that
does not read POSIX syntax. So each command is wrapped in `/bin/sh -c '...'`
that adds the usual places after the existing `PATH`: `~/.local/bin`,
`~/.nix-profile/bin`, `/etc/profiles/per-user/<user>/bin`,
`/run/current-system/sw/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and
Linuxbrew. `phone-access` has to be in one of them.
