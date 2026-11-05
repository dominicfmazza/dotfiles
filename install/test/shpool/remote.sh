#!/bin/sh
# Run an emulated remote dev host in a container, for the shpool tests.
#
# Usage: install/test/shpool/remote.sh up|down|reset|shell|ssh|status [WORKTREE]
#
#   up      build the image, start the host, copy WORKTREE into ~/dotfiles
#           there, and run the bootstrap. A second up refreshes the copy.
#   down    stop and remove the host. The mise cache volume stays.
#   reset   down, remove the mise cache volume, then up.
#   shell   open a root shell in the host.
#   ssh     ssh to the host as tester, with no kitty.
#   status  print the state of the host.
#
# WORKTREE defaults to the repo that holds this script. The host listens on
# 127.0.0.1:2222. The ssh alias is shpool-test in .state/ssh_config.

set -eu

HERE=$(cd "$(dirname "$0")" && pwd -P)
CMD=${1:-up}
WT=$(cd "${2:-$HERE/../../..}" && pwd -P)
STATE=$HERE/.state
NAME=dotfiles-shpool-host
IMAGE=dotfiles-shpool-host
VOLUME=dotfiles-shpool-mise
PORT=${SHPOOL_TEST_PORT:-2222}

say() { printf '==> %s\n' "$*"; }

make_state() {
  mkdir -p "$STATE"
  chmod 700 "$STATE"
  [ -f "$STATE/id_ed25519" ] || ssh-keygen -q -t ed25519 -N '' -C shpool-test -f "$STATE/id_ed25519"
  cat >"$STATE/ssh_config" <<CONF
Host shpool-test
  HostName 127.0.0.1
  Port $PORT
  User tester
  IdentityFile $STATE/id_ed25519
  IdentitiesOnly yes
  StrictHostKeyChecking no
  UserKnownHostsFile $STATE/known_hosts
  ControlMaster no
  ControlPath none
  LogLevel ERROR
CONF
}

build() {
  # The image build context is the worktree. The CA copy follows run.sh.
  ca=$WT/install/test/ca
  mkdir -p "$ca"
  [ -f "$ca/.gitkeep" ] || : >"$ca/.gitkeep"
  for store in /usr/local/share/ca-certificates /etc/pki/ca-trust/source/anchors; do
    [ -d "$store" ] || continue
    for c in "$store"/*.crt "$store"/*.pem; do
      [ -f "$c" ] && cp "$c" "$ca/$(basename "${c%.*}").crt"
    done
  done
  # On macOS, the System keychain holds only the CAs that an admin added.
  # A TLS proxy on the host network needs them in the image too.
  if [ "$(uname -s)" = Darwin ]; then
    security find-certificate -a -p /Library/Keychains/System.keychain >"$ca/macos-system.crt" 2>/dev/null ||
      rm -f "$ca/macos-system.crt"
  fi
  say "Building $IMAGE"
  docker build --quiet -f "$WT/install/test/shpool/Dockerfile" -t "$IMAGE" "$WT" >/dev/null
}

running() { [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ]; }

as_tester() {
  # as_tester CMD: run CMD in a login shell of tester, with the user bus.
  # docker exec starts with umask 0000. An sshd login uses 022.
  # .zprofile adds the mise shims to PATH, but bash -l does not read it.
  docker exec -u tester -e XDG_RUNTIME_DIR=/run/user/1000 \
    -e PATH=/home/tester/.local/bin:/home/tester/.local/share/mise/shims:/usr/local/bin:/usr/bin:/bin \
    ${GITHUB_TOKEN:+-e GITHUB_TOKEN="$GITHUB_TOKEN"} \
    -w /home/tester "$NAME" bash -lc "umask 022; $1"
}

wait_user_manager() {
  i=0
  until as_tester 'systemctl --user is-system-running' 2>/dev/null | grep -Eq 'running|degraded'; do
    i=$((i + 1))
    [ "$i" -gt 60 ] && { echo "the user manager did not start" >&2; return 1; }
    sleep 1
  done
}

start() {
  make_state
  if ! running; then
    build
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    say "Starting $NAME on 127.0.0.1:$PORT"
    docker run -d --name "$NAME" --hostname shpool-test --privileged \
      --tmpfs /run --tmpfs /run/lock \
      -p "127.0.0.1:$PORT:22" \
      -v "$VOLUME:/home/tester/.local/share/mise" \
      -v "$WT:/src:ro" \
      "$IMAGE" >/dev/null
    docker exec "$NAME" sh -c 'chown tester:tester /home/tester/.local /home/tester/.local/share /home/tester/.local/share/mise'
  fi
  docker cp "$STATE/id_ed25519.pub" "$NAME:/home/tester/.ssh/authorized_keys"
  docker exec "$NAME" sh -c 'chown tester:tester /home/tester/.ssh/authorized_keys; chmod 600 /home/tester/.ssh/authorized_keys'
  wait_user_manager

  # A copy, not a mount, so the host never writes to the worktree. The copy
  # drops the git data and the local state of the harness.
  say "Copying $WT into ~/dotfiles"
  as_tester 'mkdir -p ~/dotfiles && cd /src && tar --exclude=./.git --exclude=./install/test/shpool/.state -cf - . | tar -C ~/dotfiles -xf -'
  as_tester 'cd ~/dotfiles && git init -q 2>/dev/null; git add -A >/dev/null 2>&1; git -c user.name=t -c user.email=t@t commit -qm snapshot >/dev/null 2>&1 || true'

  say "Running the bootstrap (lang profile)"
  as_tester 'cd ~/dotfiles && ./bootstrap.sh install --profile lang' >"$STATE/bootstrap.log" 2>&1 ||
    { tail -30 "$STATE/bootstrap.log"; echo "the bootstrap failed. See $STATE/bootstrap.log" >&2; return 1; }
  # mise.lock has no checksum for the nightly Neovim on every platform, so
  # this install does not use --locked. pi is in the editor profile, and
  # the tests need only pi, not each editor tool.
  say "Installing Neovim and pi"
  as_tester 'mise install --yes neovim && mise use -g npm:@earendil-works/pi-coding-agent@0.80.10' \
    >>"$STATE/bootstrap.log" 2>&1 ||
    say "the Neovim or pi install failed. Those cases skip. See $STATE/bootstrap.log"
  say "Ready. Try: ssh -F $STATE/ssh_config shpool-test"
}

case $CMD in
  up) start ;;
  down)
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    say "Removed $NAME"
    ;;
  reset)
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker volume rm "$VOLUME" >/dev/null 2>&1 || true
    start
    ;;
  shell) docker exec -it "$NAME" bash ;;
  ssh)
    make_state
    exec ssh -F "$STATE/ssh_config" shpool-test
    ;;
  status)
    if running; then
      as_tester 'systemctl --user is-active shpool.socket; command -v shpool; shpool list 2>&1 | head'
    else
      echo "not running"
    fi
    ;;
  *)
    sed -n '2,15p' "$0"
    exit 2
    ;;
esac
