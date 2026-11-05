# Drive a private, hidden kitty instance through remote control. The
# instance has no visible window, no Dock icon, and takes no focus.
# Source this file. It needs KITTY_BIN, STATE, and WT.
# shellcheck shell=sh

KITTY_BIN=${KITTY_BIN:-/Applications/kitty.app/Contents/MacOS/kitty}
KITTEN_BIN=${KITTEN_BIN:-$(dirname "$KITTY_BIN")/kitten}
# A unix socket path has a limit of 104 bytes on macOS. STATE can be long.
KSOCK=${TMPDIR:-/tmp}/shpool-harness-$(id -u).sock
KPID=

k() { "$KITTEN_BIN" @ --to "unix:$KSOCK" "$@"; }

# The local rc of a test window. It loads the ssh() function of WT, and it
# points ssh at the host of the harness.
write_local_rc() {
  mkdir -p "$STATE/zdot"
  cat >"$STATE/zdot/.zshrc" <<RC
export PATH="$WT/scripts/.local/bin:$(dirname "$KITTY_BIN"):/usr/bin:/bin:/usr/sbin:/sbin"
export SHPOOL_HOSTS=shpool-test OOB_HOSTS= VAULT_SYNC_HOSTS=
source "$WT/zsh/.aliases"
PROMPT='local%# '
RC
}

kitty_start() {
  write_local_rc
  rm -f "$KSOCK"
  # kitty runs the ssh kitten in a new tab with the cwd only when the tab
  # runs the shell option. Program arguments on the command line would
  # replace the shell in each new tab.
  # A config dir with ssh.conf for the kitten. The kitten reads
  # ssh.conf from the kitty config dir.
  mkdir -p "$STATE/kconf"
  cp "$WT/kitty/kitty.conf" "$WT/kitty/oob_hints.py" "$STATE/kconf/"
  cat >"$STATE/kconf/ssh.conf" <<CONF
hostname shpool-test
share_connections no
CONF
  KITTY_CONFIG_DIRECTORY=$STATE/kconf ZDOTDIR=$STATE/zdot \
    "$KITTY_BIN" --single-instance=no --start-as=hidden \
    -o macos_hide_from_tasks=yes \
    --config "$STATE/kconf/kitty.conf" \
    -o allow_remote_control=socket-only --listen-on "unix:$KSOCK" \
    -o confirm_os_window_close=0 -o macos_quit_when_last_window_closed=yes \
    -o shell_integration=enabled -o "shell=zsh -i" \
    --title shpool-harness --directory "$STATE" \
    >"$STATE/kitty.log" 2>&1 &
  KPID=$!
  i=0
  until k ls >/dev/null 2>&1; do
    i=$((i + 1))
    [ "$i" -gt 100 ] && { echo "kitty did not start. See $STATE/kitty.log" >&2; return 1; }
    sleep 0.1
  done
}

kitty_stop() {
  [ -n "$KPID" ] || return 0
  k close-window --match all >/dev/null 2>&1 || true
  kill "$KPID" 2>/dev/null || true
  wait "$KPID" 2>/dev/null || true
  KPID=
}

# new_window [launch args]: open a tab with a local zsh. Print its id.
new_window() {
  k launch --type=tab --keep-focus --cwd "$STATE" --env "ZDOTDIR=$STATE/zdot" \
    --env "KITTY_CONFIG_DIRECTORY=$STATE/kconf" "$@"
}

screen() { k get-text --match "id:$1" --extent "${2:-screen}"; }

# wait_for ID TEXT [SECONDS]: poll the screen of window ID for TEXT.
wait_for() {
  _wf_end=$(($(date +%s) + ${3:-20}))
  while [ "$(date +%s)" -le "$_wf_end" ]; do
    screen "$1" all 2>/dev/null | grep -qF -- "$2" && return 0
    sleep 0.2
  done
  return 1
}

# type_line ID TEXT: type TEXT and press Enter in window ID.
type_line() { k send-text --match "id:$1" -- "$2\r"; }

# send_key ID KEY...: kitty encodes KEY in the mode of the program.
send_key() {
  _sk_id=$1
  shift
  k send-key --match "id:$_sk_id" "$@"
}

# The detach map of kitty.conf. send-key bypasses the kitty maps, so this
# sends the same bytes as ctrl+space>ctrl+q.
detach() { k send-text --match "id:$1" -- '\x00\x11'; }

close() { k close-window --match "id:$1" >/dev/null 2>&1 || true; }

# ssh_in ID [VAR=VALUE]: run ssh() to the test host in window ID.
ssh_in() {
  _si_id=$1
  shift
  type_line "$_si_id" "$* ssh -F $STATE/ssh_config shpool-test"
}
