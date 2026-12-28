# Between the app and the host

This is the contract with [fleet](https://github.com/ayush5harma/fleet)'s
[`phone-access`](https://github.com/ayush5harma/fleet/blob/main/docs/phone-access.md)
command, in its version of 2026-12-28. In the code the contract lives in
`PairingLink.swift`, `HostContract.swift` and, for approving `sudo`,
`ApprovalRequest.swift`, `Approvals.swift` and `ApprovalQueue.swift`.

To run the package's tests against the real command instead of the stand-in,
give the path of its script. It is pointed at a throwaway tmux server:

```
FLEET_REMOTE_PHONE_ACCESS=/path/to/fleet/scripts/phone-access.sh swift test --package-path FleetRemoteKit
```

## The pairing link

`phone-access pair` prints this link and shows it as a QR code:

```
fleet-remote://pair?v=1&host=example-mac&user=dev&port=22&tailscale.address=192.0.2.10&tailscale.dnsName=example-mac.example&netbird.address=198.51.100.7&hostkey=SHA256%3AAAAA...&hostkey=SHA256%3ABBBB...
```

| Field | Times | Meaning |
| --- | --- | --- |
| `v` | 0 or 1 | Format version. Missing means `1`. The app refuses any other value and asks for an update. |
| `user` | 1 | The account to log in as. |
| `<network>.address` | 1 to 16, with `dnsName` | An IPv4 or IPv6 address, without brackets. `<network>` is `tailscale`, `netbird` or another short word of ASCII letters, digits, `-` and `_`. |
| `<network>.dnsName` | any | The host's DNS name on that network. |
| `hostkey` | 1 to 8 | The fingerprint of one host key, as `ssh-keygen -lf` prints it: `SHA256:` and 43 base64 characters. |
| `port` | 0 or 1 | Missing means `22`. |
| `host` | 0 or 1 | What to call the host. Missing means the first address. |

Rules:

- Values are percent-encoded UTF-8. `+` means itself, not a space; encoding it
  as `%2B` is the safest.
- The app ignores fields it does not know. A field it knows but cannot accept
  makes the whole link invalid, and so does a second `user`, `port`, `host` or
  `v`.
- The link is at most 4096 bytes.
- List the fingerprint of every host key the app can use: Ed25519 and ECDSA. An
  RSA fingerprint does no harm, but the app cannot use an RSA host key.
- The link holds no secret. It does decide which machine the app trusts, so the
  app shows it and asks before it keeps anything.
- Pairing a host again (same user, one key in common) refreshes its port and
  addresses. It never changes its name, and never adds or changes a trusted key.
  A link for a known address with different keys is refused.
- The app asks a second time when an address is not in the network it is listed
  under: `100.64.0.0/10`, `fd7a:115c:a1e0::/48` and `*.ts.net` for `tailscale`;
  `100.64.0.0/10`, `*.netbird.cloud` and `*.netbird.selfhosted` for `netbird`;
  any private address, `*.local`, `*.home.arpa` and `*.internal` for others.

## Listing sessions

The app runs `phone-access sessions --json` and reads:

```json
{"version":1,"host":"example-mac","networks":[{"name":"tailscale","state":"up","address":"192.0.2.10","dnsName":"example-mac.example"}],"sessions":[{"id":"$0","name":"main","attached":true,"windows":[{"index":1,"name":"claude","panes":[{"id":"%1","title":"device-fleet","command":"claude","state":"working","activity":1766860000,"width":156,"height":36}]}]}]}
```

- `state` is `working`, `needs-you`, `done`, empty or `null`. A word the app
  does not know counts as empty.
- `activity` is in seconds since 1970.
- Only `sessions` and each pane's `id` are required.
- `networks` is not used yet: the app knows which address it connected to.
- Titles must be the real text. tmux doubles every backslash in names and
  titles (seen in 3.8), and without a UTF-8 locale it replaces other characters
  with `_`. An SSH command usually has no locale, so call `tmux -u`.
- A title that starts with a plan's step, such as `4/6 Run tests`, is shown as
  the step's name with a bar and "4 of 6". The numbers also count after a
  progress bar or a separator, and nowhere else.
- tmux titles a pane nobody named after the machine. The app treats a title equal
  to `host`, with or without `.local`, as no title.

## Attaching

The app opens a terminal (`xterm-256color`) and runs
`phone-access attach '%1'`. The target is always the **pane id** from the
listing, never a session name: it stays the same while the pane lives, and tmux
would accept the beginning of a name and could open another session. The command
matches a target exactly: a session, window or pane id, or a session's whole
name. Exit status 0 means detached or
finished; anything else is shown as "tmux could not open this pane".

## Panes

These are plain `tmux` commands, because `phone-access` has none for them. They
run beside the terminal on the same SSH connection, never as keys typed into it,
and the pane id is the only part that varies: `%` and digits, checked before a
command is built.

| Control | What is true afterwards |
| --- | --- |
| This Pane | The pane is zoomed, unless its window has only one. |
| All Panes | The window is not zoomed. |
| Next, previous, switch | Another pane is in front, zoomed if the last one was (`select-pane -Z`). |

The app then reads which window of the session is on the screen, because someone
at the host can change it, and shows that one's panes.

A pane opens zoomed unless the user turned that off. The zoom is made just before
attaching: `phone-access attach` then selects a pane that is already in front,
which leaves the zoom alone (measured on tmux 3.8).

A zoom belongs to the window, so everyone attached sees it. The command that
attaches therefore also puts it back when it ends, on the host: an app that was
killed can no longer send anything. When a phone loses its network, sshd has to
notice first. By default that can take many minutes; `ClientAliveInterval 15` in
the host's `sshd_config` makes it less than one. An app that comes back before
that simply attaches again. Two options on the window keep this right, and are
removed with it:

- `@fleet_remote_zoomed` says that the app made the zoom. One made at the host is
  left alone.
- `@fleet_remote_attached` names the latest attachment by its process number, so
  that an old one that ends late does not undo the zoom of its successor.

tmux 3.1 or later is needed for this; with an older one a pane opens unzoomed.

## The first screen

For a pane that needs you, the app shows the end of its screen, read with
`capture-pane -p -J`. An answer is one command on the host that reads, on its
input, the screen the app showed, and sends the key only if the pane's
`@fleet_state` is still `needs-you` and `capture-pane` still prints the same.
Otherwise it exits with 3 and nothing is typed. It is never tried again.

## Messages

A message is not typed into the terminal, where it would go to whatever is in
front when it arrives. The app runs a command that reads the text from its input
(it is never part of the command) and has tmux do the rest by pane id:

1. end copy mode, which scrolling starts and which would read text as commands;
2. `load-buffer` and `paste-buffer -d` into the pane, with `-p` if the message
   has several lines or a tab, so that a program that asked for it sees one paste;
3. 0.15 seconds later, `send-keys Enter`.

The quick replies are single `send-keys`, without Return. Neither is ever tried
again after a lost connection, because the host may have acted on it.

## Approving sudo

The protocol, version 1, is in fleet's
[`docs/phone-approval.md`](https://github.com/ayush5harma/fleet/blob/main/docs/phone-approval.md).
This is how the app uses it. All of it runs on the SSH connection that is already
there, and only while the app is on the screen.

1. `phone-access approver list --json` says who can approve.
2. `phone-access approvals watch --json --key=SHA256:...`, with the fingerprint of
   this device's key for approving, runs until the app leaves the screen, the user
   turns it off or the connection ends. After 40 seconds without a line the app
   takes it for dead and starts it again. A device that has no such key yet leaves
   `--key` out and ends the input at once, only to learn whether the Mac asks
   phones at all. Beside heartbeats and requests it prints two lines that only
   inform, and that no signature covers:
   - `{"gone":"<id>"}` when nothing waits for that answer any more. The app takes
     the request away, or says so if it is the one on the screen. While an answer
     is on its way the line says nothing new, since that answer can be what ended
     the request: then only the answer's own result counts.
   - `{"about":"<id>","tool":"","session":"","pane":"","title":"","why":""}` with
     the names of who asks and that session's own words about the command. Any of
     them can be empty, and the line can come before the request, after it or
     never.
3. The answer goes to `phone-access approvals respond` on its input. It is sent
   once and never again by itself. Status 0 means that the answer is in place, not
   that `sudo` took it, and the app says no more than that. Where the Mac says
   that no request with that id waits, or that it has expired, the app shows the
   same as after `gone`. If the answer was an approval, it does not say that nothing
   was approved, only that the Mac says it did not take it.

A watch that ends by itself is told by its status, never by its words:

| Status | What the app does |
| --- | --- |
| 2, 127 | There is no such command: shows nothing about approving. On a Mac that had this device's key it says so, and tries again each minute |
| 3 | Turned off at the Mac: says how to turn it on, and tries again each minute. Shows nothing if that Mac never asked this device |
| 4 | Another device, or a program on the Mac, listens: says so and tries again every 5 seconds for a minute, then every 20. At first it can be this device's own last watch, which sshd has not given up yet |
| 5 | The key is not enrolled: shows the steps to enroll it. On a Mac that had it, it first has the user look at `/var/db/fleet-approve/approvers` in a root shell |
| other | Shows what the Mac said, and tries again more and more slowly. After a lost connection to a Mac that has this device's key, every 10 seconds at most |

Rules where the protocol leaves room:

- **Which Mac.** The pinned host key tells Macs apart, never a name. But a
  signature counts on the Mac that made the request, and a hostile one could pass
  on a request of another. So the name in it must also be, byte for byte, the one
  in the pairing link, or for a Mac typed in by hand the name the user gave it.
  Where two saved Macs go by one name and do not have exactly the same host keys,
  neither can be approved for. Pair a Mac by its code rather than by hand: a Mac
  typed in under another name than its own does not keep others from using that
  name.
- **Time.** `expires` is compared with the Mac's clock, as its heartbeats tell it.
  Each request says itself how long it waits.
- **Form.** The app accepts exactly the fields of version 1 in their order, each
  once, with or without `pid`, and none longer than three times what the module takes in, which is what
  bytes that are no text can grow to. Anything else is refused, and can only be
  denied.
- **Hidden characters.** A request with more than 200 of them, counted over all
  of its text, is refused. Each is drawn as its name, and among thousands of names
  nobody finds the words between them.
- **The enrolled key.** `approver list` names it, but runs as the user, whose
  other programs could answer in its place. The app calls the key enrolled only
  once the user says that they compared it.
- **Cut requests.** Where `truncated` is set, an empty value is shown as "empty or
  cut", because the module sends what it has no room for as empty.
- **Lines of another kind** are ignored, so that a newer Mac can add some. What is
  no JSON object, or a request in another form, ends the watch, because an app
  that says it listens and understands nothing would be worse.
- **Several requests.** They are listed with the soonest to expire first. The one
  on the screen stays there until it is answered or closed, whatever comes. Each
  needs its own Face ID.
- **More than eight** waiting requests of one Mac are not shown; its module allows
  no more. Nor are more than twenty new ones within a minute, which a program could
  send by letting each go at once.

To have the Mac's own code judge the app's answers, compile its test harness and
give its path:

```
cc test/phone-approval/harness.m -o harness -framework Security -framework CoreFoundation -lpam   # in fleet
FLEET_APPROVE_HARNESS=/path/to/harness swift test --package-path FleetRemoteKit
```

To run the whole of it in the simulator against that code and fleet's real
`phone-access approvals`, see [CONTRIBUTING.md](../CONTRIBUTING.md).

## Hosts without phone-access

Exit status 127 means there is no such command. The app then uses tmux itself,
`tmux -u list-panes -a -F ...` and `tmux -u attach-session -t '%1'`, and does not
show states. A `phone-access` that fails in another way is also covered by tmux,
and is asked again next time.

## When logging in is refused

fleet can limit logins to the private networks the owner chose. That limit is
off until the owner sets it. With it on, an address outside those networks can
answer and still refuse this device's key. So the app gives the other addresses
two more seconds after such a refusal, and reports it only if none of them
works. It then stops, and tries again only when the user asks: OpenSSH locks out
an address after too many refused logins. For the same reason the addresses of
one network are tried in turn, and only different networks at the same time.

## How commands are run

sshd starts commands with a short `PATH`, and the login shell can be one that
does not read POSIX syntax. So each command is wrapped in `/bin/sh -c '...'`
that adds the usual places after the existing `PATH`: `~/.local/bin`,
`~/.nix-profile/bin`, `/etc/profiles/per-user/<user>/bin`,
`/run/current-system/sw/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and
Linuxbrew. `phone-access` has to be in one of them.
