#!/bin/bash
# Runs the walkthrough UI test in one simulator against the scratch host, then
# checks in tmux that the typing arrived. Boots the simulator only if needed and
# shuts it down again.
#
#   scripts/ui-test.sh SIMULATOR_UDID [SCREENSHOT_DIR] [walk|sizes|turns]
#
# `sizes` opens a terminal at every text size with the keyboard up, held both
# ways, and in the smallest iPad window, and checks that tmux outlives it.
# TEXT_SIZES="L,AccessibilityXXXL" makes it a shorter list.
# `turns` turns the device with a session open and a message half written.
set -euo pipefail
cd "$(dirname "$0")/.."
device=${1:?a simulator UDID, see: xcrun simctl list devices available}
shots=${2:-build/screenshots}
case ${3:-walk} in
walk) test=testPairAttachTypeAndReconnect ;;
sizes) test=testNoTextSizeEndsTheServer ;;
turns) test=testTurningKeepsTheSession ;;
*) echo "walk, sizes or turns?" >&2; exit 2 ;;
esac
mkdir -p "$shots"
shots=$(cd "$shots" && pwd)

# A tmux server of this run's own: with one name for all runs, a second run
# failed on the first one's sessions and its cleanup killed them.
export FLEET_REMOTE_TEST_SOCKET=fleetremote-ui-$$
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
printf "$SCREEN"
EOF
cp "$scratch/bin/claude" "$scratch/bin/codex"
shell="$scratch/bin/claude --noprofile --rcfile $scratch/demo -i"
agent() { # title, state, what the screen says: a pane beside the others
  if [ -z "${window:-}" ]; then
    window=$(tm new-window -d -t work -n agents -P -F '#{window_id}' -e "SCREEN=$3" -e BASH_SILENCE_DEPRECATION_WARNING=1 "$shell")
    pane=$(tm display-message -p -t "$window" '#{pane_id}')
  else
    pane=$(tm split-window -d -t "$window" -P -F '#{pane_id}' -e "SCREEN=$3" -e BASH_SILENCE_DEPRECATION_WARNING=1 "$shell")
    tm select-layout -t "$window" tiled >/dev/null
  fi
  tm select-pane -t "$pane" -T "$1"
  tm set-option -p -t "$pane" @fleet_state "$2"
}
tm set-option -g status-right "" \; set-option -g default-shell /bin/sh \; set-option -g allow-rename off
tm new-session -d -s work -n shell /bin/sh
tm select-pane -t work:shell -T "Shell"
tm kill-session -t scratch
agent "Docs pass" done '\033[1mDocs pass\033[0m\n\n  12 pages checked\n  2 links fixed\n\n'
agent "▓▓▓▓░░ 4/6 Run the checks" working '\033[1mRun the checks\033[0m\n\n  \033[32mok\033[0m  lint\n  \033[32mok\033[0m  unit tests\n  \033[33m..\033[0m  build\n\n'
agent "Approve the release plan?" needs-you '\033[1mRelease 2.4\033[0m\n\n  \033[32m[x]\033[0m Update the changelog\n  \033[32m[x]\033[0m Run the test suite: 214 passed\n  \033[33m[ ]\033[0m Tag and publish\n\n\033[33mApprove the plan before I tag the release?\033[0m\n\n  1. Yes\n  2. Yes, and publish\n  3. No, tell me what to change\n\n'
release=$pane
shell=${shell/bin\/claude/bin/codex}
agent "Translate the strings" working '\033[1mTranslate the strings\033[0m\n\n  de  148 of 148\n  fr   61 of 148\n\n'
# One more that waits, in a window of its own, for "Next".
window=
agent "Fix the flaky test" needs-you '\033[1mFlaky test\033[0m\n\n  Failed 2 of 50 runs\n\n\033[33mRetry it, or fix the race?\033[0m\n\n  1. Retry\n  2. Fix\n\n'
flaky=$pane
tm select-window -t work:shell
server=$(tm display-message -p '#{pid} with #{session_windows} windows')

# Plays the network failing: every connection dies and nothing listens for a
# few seconds, then the same host is back.
(
  while [ ! -f "$scratch/drop" ]; do
    # The size the app asked for, and the one tmux draws for.
    if [ -f "$scratch/measure" ]; then
      asked=$(stty -f "$(tm list-clients -F '#{client_tty}' | head -1)" size)
      echo "$asked, tmux $(tm list-clients -F '#{client_height} #{client_width}' | head -1)" >>"$scratch/$(cat "$scratch/measure")"
      rm "$scratch/measure"
    fi
    sleep 0.3
  done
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
# Typing counts as a hardware keyboard, and iOS then puts its own away. XCUITest
# still says that one exists.
xcrun simctl spawn "$device" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool false
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 || true

# The walkthrough pastes this once and refuses, then pastes it and agrees.
printf 'echo pasted-$((3*3))\necho second-$((5*5))\n' | xcrun simctl pbcopy "$device"

[ -z "${TEXT_SIZES:-}" ] || export TEST_RUNNER_TEXT_SIZES=$TEXT_SIZES
status=0
TEST_RUNNER_SCRATCH_DIR=$scratch TEST_RUNNER_SHOTS_DIR=$shots TEST_RUNNER_SCRATCH_PORT=$port \
  TEST_RUNNER_SCRATCH_USER=$(value user) TEST_RUNNER_SCRATCH_FINGERPRINT=$(value fingerprint) \
  xcodebuild test -only-testing:FleetRemoteUITests/WalkthroughTests/$test -project FleetRemote.xcodeproj -scheme FleetRemote -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath build/dd -skipPackagePluginValidation ARCHS=arm64 >build/ui-test.log 2>&1 || status=$?

if [ "$test" = testNoTextSizeEndsTheServer ]; then
  now=$(tm display-message -p '#{pid} with #{session_windows} windows' 2>&1) || true
  echo "the tmux server was $server and is $now"
  [ "$now" = "$server" ] || status=1
  grep -oE "crowded-.*: [0-9].*" build/ui-test.log || true
  grep -E "error:|Test Case .*(passed|failed)|\*\* TEST" build/ui-test.log | sort -u || true
  exit $status
fi

if [ "$test" = testTurningKeepsTheSession ]; then
  now=$(tm display-message -p '#{pid} with #{session_windows} windows' 2>&1) || true
  echo "the tmux server was $server and is $now"
  [ "$now" = "$server" ] || status=1
  echo "sizes: $(sort "$scratch/turns" | uniq -c | tr -s ' ' | tr '\n' ';')"
  awk -F', tmux ' '$1 != $2 { bad = 1 } END { exit bad }' "$scratch/turns" || { echo "tmux drew for another size than the app's"; status=1; }
  grep -E "^[a-z]+-[a-z-]+: window|error:|Test Case .*(passed|failed)|\*\* TEST" build/ui-test.log | sort -u || true
  exit $status
fi

screen=$(tm capture-pane -p -S - -t "$release")
for expected in composed-12 typed-42 after-49 again-64 cancelled-81 pasted-9 second-25; do
  if grep -qx "$expected" <<<"$screen"; then echo "arrived in tmux: $expected"; else echo "MISSING in tmux: $expected"; status=1; fi
done
[ "$(grep -cx pasted-9 <<<"$screen")" -le 1 ] || { echo "the refused paste ran"; status=1; }
# A phone answers from the list: one key, to that pane and no other.
if [ -f "$scratch/answered" ]; then
  keys=$(tm capture-pane -p -J -t "$flaky" | grep -c '^\$ 1$' || true)
  if [ "$keys" = 1 ]; then echo "answered from the list: one 1 arrived"; else echo "the answer from the list: $keys lines"; status=1; fi
  ! grep -qx '$ 1' <<<"$screen" || { echo "the answer reached another pane"; status=1; }
fi
echo "sizes: $(sort "$scratch/sizes" | uniq -c | tr -s ' ' | tr '\n' ';')"
[ "$(wc -l <"$scratch/sizes")" -eq 8 ] && awk -F', tmux ' '$1 != $2 { bad = 1 } END { exit bad }' "$scratch/sizes" ||
  { echo "tmux drew for another size than the app's"; status=1; }
[ ! -f "$scratch/widths" ] || echo "iPad wide, narrow, wide: $(tr '\n' ';' <"$scratch/widths")"
# The app is gone by now, and nothing told the host to zoom out.
layout=$(tm display-message -p -t "$release" '#{window_zoomed_flag} of #{window_panes} panes')
echo "zoomed after the app ended: $layout"
[ "$layout" = "0 of 4 panes" ] || status=1
grep -E "error:|Test Case .*(passed|failed)|\*\* TEST" build/ui-test.log | sort -u || true
[ $status = 0 ] || { echo "--- the pane:"; echo "$screen"; echo "--- sshd:"; tail -15 "$scratch/sshd.log"; }
exit $status
