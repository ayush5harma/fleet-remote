#!/bin/bash
# Runs an approval UI test in one simulator against scratch hosts whose
# `phone-access` and `sudo` are stand-ins (scripts/fake-phone-access). Boots the
# simulator only if needed and shuts it down again.
#
#   scripts/approval-test.sh SIMULATOR_UDID [SCREENSHOT_DIR] [light|dark] [TEXT_SIZE]
#
# TEXT_SIZE is a name such as UICTContentSizeCategoryAccessibilityL.
#
# TESTS in the environment is the class to run: ApprovalTests, or
# StackedApprovalTests for several requests from two Macs and for how listening
# goes on by itself.
#
# With FLEET_CHECKOUT, the path of a checkout of fleet, the approvals are fleet's
# own code on a scratch folder instead (scripts/fleet-mac), and the test is
# FleetApprovalTests.
set -euo pipefail
cd "$(dirname "$0")/.."
device=${1:?a simulator UDID, see: xcrun simctl list devices available}
shots=${2:-build/screenshots}
mkdir -p "$shots"
shots=$(cd "$shots" && pwd)
# Another kind of name would leave the text as it is, and the test green.
case ${4:-UICTContentSizeCategory} in UICTContentSizeCategory*) ;; *) echo "no text size: $4" >&2; exit 2 ;; esac

# Names of this run's own, as in ui-test.sh.
export FLEET_REMOTE_TEST_SOCKET=fleetremote-approvals-$$
scratch=$(mktemp -d "${TMPDIR:-/tmp}/fleetremote-approvals.XXXXXX")
mac=
finish() {
  [ -z "$mac" ] || { kill "$mac" 2>/dev/null && wait "$mac" || true; }
  FLEET_REMOTE_TEST_SOCKET=fleetremote-approvals-$$-2 scripts/scratch-host.sh stop "$scratch/second" || true
  scripts/scratch-host.sh stop "$scratch" || true
  rm -rf "$scratch"
  xcrun simctl shutdown "$device" 2>/dev/null || true
}
trap finish EXIT

started=$(scripts/scratch-host.sh start "$scratch" "ssh-ed25519 none" --phone-access)
value() { sed -n "s/^$1=//p" <<<"$started"; }
tm() { env -u TMUX tmux -u -L "$FLEET_REMOTE_TEST_SOCKET" "$@"; }
tm set-option -g allow-rename off
tm select-pane -t scratch -T "Approve the release plan?"
tm set-option -p -t scratch @fleet_state needs-you

tests=${TESTS:-ApprovalTests}
second=
if [ "$tests" = StackedApprovalTests ]; then
  second=$(FLEET_REMOTE_TEST_SOCKET=fleetremote-approvals-$$-2 \
    scripts/scratch-host.sh start "$scratch/second" "ssh-ed25519 none" --phone-access)
fi
if [ -n "${FLEET_CHECKOUT:-}" ]; then
  tests=FleetApprovalTests
  scripts/fleet-mac "$FLEET_CHECKOUT" "$scratch" >build/fleet-mac.log 2>&1 &
  mac=$!
  while [ ! -e "$scratch/ready" ]; do
    kill -0 "$mac" 2>/dev/null || { cat build/fleet-mac.log; exit 1; }
    sleep 0.2
  done
fi

[ -d FleetRemote.xcodeproj ] || scripts/generate-project.sh
xcrun simctl boot "$device" 2>/dev/null || true
xcrun simctl bootstatus "$device" >/dev/null
xcrun simctl uninstall "$device" io.github.ayush5harma.FleetRemote 2>/dev/null || true
# Keys outlive the app that made them.
xcrun simctl keychain "$device" reset
xcrun simctl ui "$device" appearance "${3:-light}"
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 || true

[ -z "${4:-}" ] || export TEST_RUNNER_TEXT_SIZE=$4
status=0
TEST_RUNNER_APPROVALS=$tests TEST_RUNNER_SCRATCH_DIR=$scratch TEST_RUNNER_SHOTS_DIR=$shots \
  TEST_RUNNER_SCRATCH_PORT=$(value port) TEST_RUNNER_SCRATCH_USER=$(value user) \
  TEST_RUNNER_SCRATCH_FINGERPRINT=$(value fingerprint) \
  TEST_RUNNER_SECOND_PORT=$(sed -n 's/^port=//p' <<<"$second") \
  TEST_RUNNER_SECOND_FINGERPRINT=$(sed -n 's/^fingerprint=//p' <<<"$second") \
  xcodebuild test -project FleetRemote.xcodeproj -scheme FleetRemote -destination "platform=iOS Simulator,id=$device" \
  -only-testing:"FleetRemoteUITests/$tests" \
  -derivedDataPath build/dd -skipPackagePluginValidation ARCHS=arm64 >build/approval-test.log 2>&1 || status=$?
grep -E "error:|Test Case .*(passed|failed|skipped)|\*\* TEST" build/approval-test.log | sort -u || true
# xcodebuild calls a run without tests a success, such as one with a project
# that is older than the test.
grep -q "Test Case .*passed" build/approval-test.log || { echo "no test ran"; status=1; }
exit $status
