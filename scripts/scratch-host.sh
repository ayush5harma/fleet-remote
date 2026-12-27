#!/bin/bash
# A throwaway SSH host for tests and screenshots: an unprivileged sshd on a
# loopback port with its own keys, and a tmux server on a socket of its own.
# It never reads ~/.ssh, the system sshd or the default tmux socket, because
# the person running this may have live sessions there.
#
#   scratch-host.sh start DIR AUTHORIZED_KEYS_LINE [--phone-access]
#   scratch-host.sh authorize DIR AUTHORIZED_KEYS_LINE
#   scratch-host.sh stop DIR
#
# start prints port=, user=, fingerprint= and socket= lines. With
# --phone-access the host also answers `phone-access`: scripts/fake-phone-access,
# or fleet's real one when FLEET_REMOTE_PHONE_ACCESS is the path of its script.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
action=${1:?start, authorize or stop}
dir=${2:?a scratch directory}
socket=${FLEET_REMOTE_TEST_SOCKET:-fleetremote-test}

tmux_scratch() { env -u TMUX tmux -L "$socket" -f /dev/null "$@"; }

case $action in
start)
  key=${3:?the public key to accept}
  sshd=$(command -v /usr/sbin/sshd || command -v sshd) || { echo "no sshd" >&2; exit 3; }
  command -v tmux >/dev/null || { echo "no tmux" >&2; exit 3; }
  mkdir -p "$dir"
  chmod 700 "$dir"
  dir=$(cd "$dir" && pwd -P)
  [ -f "$dir/host_key" ] || ssh-keygen -q -t ed25519 -N '' -C scratch -f "$dir/host_key"
  printf '%s\n' "$key" >"$dir/authorized_keys"
  chmod 600 "$dir/authorized_keys"

  # Every `tmux` a test runs here lands on the scratch server, whether or not it
  # names the socket: pane ids are small numbers that exist on the live one too.
  mkdir -p "$dir/bin"
  printf '#!/bin/sh\nexec "%s" -L "%s" "$@"\n' "$(command -v tmux)" "$socket" >"$dir/bin/tmux"
  chmod +x "$dir/bin/tmux"
  cat >"$dir/run-command" <<EOF
#!/bin/sh
PATH="$dir/bin:\$PATH"; export PATH
FLEET_REMOTE_TEST_SOCKET=$socket; export FLEET_REMOTE_TEST_SOCKET
exec /bin/sh -c "\$SSH_ORIGINAL_COMMAND"
EOF
  chmod +x "$dir/run-command"

  if [ "${4:-}" = --phone-access ]; then
    if [ -n "${FLEET_REMOTE_PHONE_ACCESS:-}" ]; then
      # The real command would start the login session's server; a test may not.
      cat >"$dir/bin/phone-access" <<EOF
#!/bin/sh
TMUX_BIN="$dir/bin/tmux" TMUX_GUI_SERVER_BIN=/usr/bin/true SC_PATHS_ENV=/dev/null
export TMUX_BIN TMUX_GUI_SERVER_BIN SC_PATHS_ENV
exec bash "$FLEET_REMOTE_PHONE_ACCESS" "\$@"
EOF
    else
      cp "$here/fake-phone-access" "$dir/bin/phone-access"
    fi
    chmod +x "$dir/bin/phone-access"
  fi

  for _ in 1 2 3 4 5; do
    port=${FLEET_REMOTE_TEST_PORT:-$((20000 + RANDOM % 20000))}
    cat >"$dir/sshd_config" <<EOF
ListenAddress 127.0.0.1
Port $port
HostKey $dir/host_key
PidFile $dir/sshd.pid
AuthorizedKeysFile $dir/authorized_keys
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
# The scratch directory is under a group-writable temporary directory.
StrictModes no
ForceCommand $dir/run-command
EOF
    nohup "$sshd" -D -e -f "$dir/sshd_config" >"$dir/sshd.log" 2>&1 </dev/null &
    pid=$!
    for _ in $(seq 20); do
      if grep -q "Server listening" "$dir/sshd.log"; then
        tmux_scratch has-session 2>/dev/null || tmux_scratch new-session -d -s scratch -x 80 -y 24 /bin/sh
        echo "port=$port"
        echo "user=$(id -un)"
        echo "fingerprint=$(ssh-keygen -lf "$dir/host_key.pub" | cut -d' ' -f2)"
        echo "socket=$socket"
        exit 0
      fi
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.1
    done
    kill "$pid" 2>/dev/null || true
  done
  echo "sshd did not start unprivileged:" >&2
  cat "$dir/sshd.log" >&2
  exit 3
  ;;
authorize)
  printf '%s\n' "${3:?the public key to accept}" >"$dir/authorized_keys"
  ;;
stop)
  [ -f "$dir/sshd.pid" ] && kill "$(cat "$dir/sshd.pid")" 2>/dev/null || true
  tmux_scratch kill-server 2>/dev/null || true
  ;;
*)
  echo "unknown action: $action" >&2
  exit 2
  ;;
esac
