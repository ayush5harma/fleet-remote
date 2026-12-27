#!/bin/bash
# Runs the walkthrough UI test in one simulator against the scratch host, then
# checks in tmux that the typing arrived. Boots the simulator only if needed and
# shuts it down again.
#
#   scripts/ui-test.sh SIMULATOR_UDID [SCREENSHOT_DIR]
set -euo pipefail
cd "$(dirname "$0")/.."
device=${1:?a simulator UDID, see: xcrun simctl list devices available}
shots=${2:-build/screenshots}
mkdir -p "$shots"
shots=$(cd "$shots" && pwd)

export FLEET_REMOTE_TEST_SOCKET=fleetremote-ui
scratch=$(mktemp -d "${TMPDIR:-/tmp}/fleetremote-ui.XXXXXX")
tm() { env -u TMUX tmux -u -L "$FLEET_REMOTE_TEST_SOCKET" "$@"; }
finish() {
  [ -z "${watcher:-}" ] || kill "$watcher" 2>/dev/null || true
  scripts/scratch-host.sh stop "$scratch" || true
  rm -rf "$scratch"
  xcrun simctl shutdown "$device" 2>/dev/null || true
}
trap finish EXIT

# The app's own key replaces this one during the test.
started=$(scripts/scratch-host.sh start "$scratch" "ssh-ed25519 none" --phone-access)
value() { sed -n "s/^$1=//p" <<<"$started"; }
port=$(value port)

# Sessions that look like a day's work, with nothing of this machine in them.
cp /bin/bash "$scratch/bin/claude"
# macOS kills a copied system binary that still has Apple's signature.
codesign --force --sign - "$scratch/bin/claude" 2>/dev/null || true
cat >"$scratch/demo" <<'EOF'
PS1='$ '
clear
printf '\033[1m%s\033[0m\n\n' "Release 2.4"
printf '  \033[32m[x]\033[0m Update the changelog\n  \033[32m[x]\033[0m Run the test suite: 214 passed\n  \033[33m[ ]\033[0m Tag and publish\n\n'
printf '\033[33mApprove the plan before I tag the release?\033[0m\n\n'
EOF
pane() { # window name, title, state
  tm new-window -t work -n "$1" -e BASH_SILENCE_DEPRECATION_WARNING=1 "$scratch/bin/claude --noprofile --rcfile $scratch/demo -i"
  tm select-pane -t "work:$1" -T "$2"
  tm set-option -p -t "work:$1" @fleet_state "$3"
}
tm set-option -g status-right "" \; set-option -g default-shell /bin/sh \; set-option -g allow-rename off
tm new-session -d -s work -n shell /bin/sh
tm select-pane -t work:shell -T "Shell"
tm kill-session -t scratch
pane docs "Docs pass" done
pane build "▓▓▓▓░░ 4/6 Run the checks" working
pane release "Approve the release plan?" needs-you
tm select-window -t work:shell

# Plays the network failing: every connection dies and nothing listens for a
# few seconds, then the same host is back.
(
  while [ ! -f "$scratch/drop" ]; do sleep 0.3; done
  pid=$(cat "$scratch/sshd.pid")
  children=$(pgrep -P "$pid" || true)
  kill "$pid" $children 2>/dev/null || true
  sleep 4
  FLEET_REMOTE_TEST_PORT=$port scripts/scratch-host.sh start "$scratch" "$(cat "$scratch/authorized_keys")" --phone-access
) >"$scratch/watcher.log" 2>&1 &
watcher=$!
disown

[ -d FleetRemote.xcodeproj ] || scripts/generate-project.sh
xcrun simctl boot "$device" 2>/dev/null || true
xcrun simctl bootstatus "$device" >/dev/null
xcrun simctl uninstall "$device" io.github.ayush5harma.FleetRemote 2>/dev/null || true
# The app's cursor blinks otherwise, and XCUITest waits a minute at every step
# for an animation that never ends.
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 || true

# The walkthrough pastes this once and refuses, then pastes it and agrees.
printf 'echo pasted-$((3*3))\necho second-$((5*5))\n' | xcrun simctl pbcopy "$device"

status=0
TEST_RUNNER_SCRATCH_DIR=$scratch TEST_RUNNER_SHOTS_DIR=$shots TEST_RUNNER_SCRATCH_PORT=$port \
  TEST_RUNNER_SCRATCH_USER=$(value user) TEST_RUNNER_SCRATCH_FINGERPRINT=$(value fingerprint) \
  xcodebuild test -project FleetRemote.xcodeproj -scheme FleetRemote -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath build/dd -skipPackagePluginValidation ARCHS=arm64 >build/ui-test.log 2>&1 || status=$?

screen=$(tm capture-pane -p -t work:release)
for expected in typed-42 after-49 again-64 cancelled-81 pasted-9 second-25; do
  if grep -qx "$expected" <<<"$screen"; then echo "arrived in tmux: $expected"; else echo "MISSING in tmux: $expected"; status=1; fi
done
[ "$(grep -cx pasted-9 <<<"$screen")" -le 1 ] || { echo "the refused paste ran"; status=1; }
grep -E "error:|Test Case .*(passed|failed)|\*\* TEST" build/ui-test.log | sort -u || true
[ $status = 0 ] || { echo "--- the pane:"; echo "$screen"; echo "--- sshd:"; tail -15 "$scratch/sshd.log"; }
exit $status
