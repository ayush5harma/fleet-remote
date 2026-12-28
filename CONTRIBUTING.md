# Contributing

Open an issue before a large change. Never put real host names, addresses, user
names or keys in code, tests, screenshots or issues: use `192.0.2.0/24` and names
like `example-mac`. Report vulnerabilities as [SECURITY.md](SECURITY.md) says.

## Build

You need Xcode 27.1 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen), from
your package manager or through nix.

```sh
scripts/generate-project.sh     # writes FleetRemote.xcodeproj from project.yml
open FleetRemote.xcodeproj
```

Xcode asks once to trust SwiftTerm's build plugin. To run on your own device,
choose your team in the target's signing settings; do not commit it. The project
is generated, so change `project.yml`, not the project.

## Layout

| Path | What it is |
| --- | --- |
| `FleetRemoteKit/` | Everything that is not a screen: pairing, the session list, host key pins, racing addresses, SSH. Builds and tests on macOS. |
| `App/` | The SwiftUI app and its UI test. |
| `scripts/` | Project generation, the unsigned IPA, the source for updates, the icon, and a throwaway SSH host for tests. |

What the app expects of a host is in `HostContract.swift`, and for approving `sudo`
in `ApprovalRequest.swift` and `Approvals.swift`.

## Test

```sh
cd FleetRemoteKit && swift test
scripts/ui-test.sh SIMULATOR_UDID build/screenshots
scripts/ui-test.sh SIMULATOR_UDID build/screenshots turns   # every orientation, a session open
scripts/ui-test.sh SIMULATOR_UDID build/screenshots sizes   # every text size
scripts/approval-test.sh SIMULATOR_UDID build/screenshots
```

`swift test` includes tests against a real sshd. It runs as you, on a loopback
port, with its own keys and its own tmux socket. It does not touch the system's
sshd, `~/.ssh` or your tmux sessions. If sshd cannot start, those tests print
`SKIPPED` and pass.

The UI test adds that host in the app by hand, attaches, types, loses the
connection and gets it back, then checks in tmux that the typing arrived.

The approval test enrolls the app's second key with that host and answers
requests that the test makes up. No real `sudo`, PAM or `/var/db` is involved. The
simulator cannot make a key bound to a face, so there the app asks Face ID itself
before it signs with an ordinary key; that code is not in a device build.

Its Mac is a stand-in. With `FLEET_CHECKOUT=/path/to/fleet` in front, the same
script puts fleet's last commit there in its place: the real `phone-access
approvals` and `approver`, and the code of its PAM module, which writes the
requests and judges the answers. All of it works on a scratch folder and as you.
What it cannot show is a real `sudo`, so sudo's own options are only in the unit
tests.

## Release

1. Set the version and a higher build number in `project.yml`, date the entry in
   `CHANGELOG.md`, and merge.
2. Run `scripts/build-ipa.sh` on that commit, and publish the `.ipa` with
   `gh release create vX.Y.Z --target COMMIT build/Fleet-Remote-X.Y.Z.ipa`.
3. Run `scripts/source.py record --notes "What changed."` and commit `apps.json`.
   It reads the published file, and refuses one that is signed. Until then the
   Source workflow fails, and so does its weekly run.

## Style

- Comments say why, or what was measured. No emoji in code, documents or commits.
- Commits are `type: why`, in small steps.
- A new dependency needs a reason in [docs/dependencies.md](docs/dependencies.md)
  and an exact version.
