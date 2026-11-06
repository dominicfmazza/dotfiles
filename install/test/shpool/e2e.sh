#!/bin/sh
# End-to-end tests for shpool on an emulated remote host, through a
# private, hidden kitty instance.
#
# Usage: install/test/shpool/e2e.sh [--only NAME[,NAME]] [WORKTREE]
#
# Start the host first: install/test/shpool/remote.sh up [WORKTREE]
# Each case prints PASS, FAIL, or SKIP. The exit code is the FAIL count.
# The kitty instance shows no window and takes no focus. The macOS
# clipboard cases save the clipboard first and restore it at the end.

set -u

HERE=$(cd "$(dirname "$0")" && pwd -P)
ONLY=
while [ $# -gt 0 ]; do
  case $1 in
    --only) ONLY=$2; shift 2 ;;
    --only=*) ONLY=${1#--only=}; shift ;;
    *) break ;;
  esac
done
WT=$(cd "${1:-$HERE/../../..}" && pwd -P)
STATE=$HERE/.state
. "$HERE/lib/kitty.sh"

FAILS=0
SSH="ssh -F $STATE/ssh_config shpool-test"

pass() { printf 'PASS  %s\n' "$CASE"; }
# fail MSG: the screen of each window goes to .state/CASE-ID.screen.
fail() {
  printf 'FAIL  %s: %s\n' "$CASE" "$*"
  FAILS=$((FAILS + 1))
  for _f_id in $(k ls | python3 -c 'import json,sys; print(*(w["id"] for o in json.load(sys.stdin) for t in o["tabs"] for w in t["windows"]))'); do
    screen "$_f_id" all >"$STATE/$CASE-$_f_id.screen" 2>/dev/null
  done
}
skip() { printf 'SKIP  %s: %s\n' "$CASE" "$*"; }

# remote CMD: run CMD on the host, outside of kitty, with the mise shims.
remote() { $SSH "PATH=\$HOME/.local/bin:\$HOME/.local/share/mise/shims:\$PATH; $1" 2>/dev/null; }

want() {
  # want NAME: true when the case NAME must run.
  [ -z "$ONLY" ] && return 0
  case ",$ONLY," in *",$1,"*) return 0 ;; esac
  return 1
}

# login ID [VAR=VALUE]: ssh() to the host in window ID, then wait for the
# session prompt. Print the session name.
login() {
  _l_id=$1
  shift
  type_line "$_l_id" "$* ssh -F $STATE/ssh_config shpool-test"
  wait_for "$_l_id" 'tester@shpool-test' 40 || return 1
  sleep 1
  mark "$_l_id" 'echo "SN=[$SHPOOL_SESSION_NAME]"' 'SN=\[[^]]*\]' | sed 's/SN=\[\(.*\)\]/\1/'
}

# mark ID CMD REGEX: run CMD in window ID and print the last match of REGEX.
mark() {
  k send-text --match "id:$1" -- '\x03' # a clean prompt line
  type_line "$1" "$2"
  _m_end=$(($(date +%s) + 10))
  while [ "$(date +%s)" -le "$_m_end" ]; do
    _m=$(screen "$1" all | grep -o -- "$3" | grep -v '\$' | tail -1)
    [ -n "$_m" ] && { printf '%s\n' "$_m"; return 0; }
    sleep 0.2
  done
  return 1
}

# Remove each session, so a case starts from a clean host.
clean_sessions() {
  remote 'for s in $(shpool list 2>/dev/null | awk "NR > 1 { print \$1 }"); do shpool kill "$s"; done; rm -rf ~/.local/state/shpool/env /tmp/kbd-*.log'
}

has_feature() {
  case $1 in
    attach) [ -x "$WT/scripts/.local/bin/shpool-attach" ] ;;
    pi) [ -f "$WT/pi/.pi/agent/extensions/shpool-keyboard.ts" ] && remote 'command -v pi' >/dev/null ;;
    nvim) grep -q 'shpool-kitty-keyboard' "$WT/nvim/.config/nvim/lua/autocommands.lua" 2>/dev/null && remote 'command -v nvim' >/dev/null ;;
    nvimcfg) remote 'test -d ~/.local/share/nvim/site/pack || test -d ~/.local/share/nvim/lazy' ;;
    clip) grep -q 'kitty-osc52' "$WT/nvim/.config/nvim/lua/clipboard.lua" 2>/dev/null && command -v pbpaste >/dev/null ;;
  esac
}

# ------------------------------------------------------------------ cases ----

case_attach() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  sn=$(login "$w") || { fail "no session prompt"; return; }
  [ "$sn" = s1 ] && pass || fail "session [$sn], want [s1]"
  close "$w"
}

case_keys_raw() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  type_line "$w" 'kbd-probe 7 /tmp/kbd-raw.log'
  wait_for "$w" READY 10 || { fail "the probe did not start"; return; }
  send_key "$w" shift+enter
  sleep 0.5
  type_line "$w" q
  sleep 1
  log=$(remote 'cat /tmp/kbd-raw.log')
  # CSI 13 ; 2 u is Shift+Enter in the kitty protocol.
  printf '%s\n' "$log" | grep -q '^1b5b31333b3275' && pass || fail "probe log: $(printf '%s' "$log" | tr '\n' ' ')"
  close "$w"
}

case_detach_reattach() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  sn=$(login "$w") || { fail "no session prompt"; return; }
  type_line "$w" 'MARKER=kept-$((6*7))'
  detach "$w"
  if ! wait_for "$w" 'local%' 15; then
    # The prompt may scroll. Check that ssh exited.
    fail "the window did not return to the local prompt"
    return
  fi
  close "$w"
  w=$(new_window)
  wait_for "$w" 'local%' 10
  sn2=$(login "$w") || { fail "no session prompt after the reattach"; return; }
  m=$(mark "$w" 'echo "M=[$MARKER]"' 'M=\[[^]]*\]')
  [ "$sn2" = "$sn" ] && [ "$m" = "M=[kept-42]" ] && pass ||
    fail "session [$sn] then [$sn2], marker $m"
  close "$w"
}

case_reattach_flags() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  type_line "$w" 'kbd-probe 7 /tmp/kbd-re.log'
  wait_for "$w" READY 10 || { fail "the probe did not start"; return; }
  detach "$w"
  wait_for "$w" 'local%' 15 || { fail "no detach"; return; }
  close "$w"
  w=$(new_window)
  wait_for "$w" 'local%' 10
  type_line "$w" "ssh -F $STATE/ssh_config shpool-test"
  wait_for "$w" 'READY' 30 || { fail "no reattach to the probe"; return; }
  sleep 1
  send_key "$w" shift+enter
  sleep 0.5
  type_line "$w" q
  sleep 1
  log=$(remote 'cat /tmp/kbd-re.log')
  printf '%s\n' "$log" | grep -q '^1b5b31333b3275' && pass ||
    fail "after the reattach, the probe got: $(printf '%s' "$log" | tr '\n' ' ')"
  close "$w"
}

pi_editor_check() {
  # pi_editor_check ID LABEL: type aaa, Shift+Enter, bbb. Both lines must
  # show, and pi must not submit.
  type_line_raw() { k send-text --match "id:$1" -- "$2"; }
  type_line_raw "$1" "aaa$2"
  send_key "$1" shift+enter
  type_line_raw "$1" "bbb$2"
  sleep 1
  s=$(screen "$1")
  printf '%s\n' "$s" | grep -q "^.*aaa$2 *\$" && printf '%s\n' "$s" | grep -q "bbb$2" &&
    ! printf '%s\n' "$s" | grep -q "aaa$2.*bbb$2"
}

case_pi_shift_enter() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  has_feature pi || { skip "no pi extension or no pi on the host"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  type_line "$w" 'pi --no-session'
  sleep 8
  pi_editor_check "$w" 1 || { fail "before the reattach: $(screen "$w" | grep -v '^ *$' | tail -6 | tr '\n' '|')"; return; }
  detach "$w"
  wait_for "$w" 'local%' 15 || { fail "no detach"; return; }
  close "$w"
  w=$(new_window)
  wait_for "$w" 'local%' 10
  type_line "$w" "ssh -F $STATE/ssh_config shpool-test"
  sleep 6
  pi_editor_check "$w" 2 && pass ||
    fail "after the reattach: $(screen "$w" | grep -v '^ *$' | tail -6 | tr '\n' '|')"
  k send-text --match "id:$w" -- '\x03\x03'
  sleep 1
  close "$w"
}

case_nvim_shift_enter() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  has_feature nvim || { skip "no nvim autocmd or no nvim on the host"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  # -u NONE, plus the autocmd file of the worktree. A legacy terminal sends
  # CR for Shift+Enter, so the map fires only with the kitty protocol.
  type_line "$w" "nvim -u NONE --cmd 'set nocp' -c 'luafile ~/dotfiles/nvim/.config/nvim/lua/autocommands.lua' -c 'inoremap <S-CR> SHIFTENTER' -c startinsert"
  sleep 3
  send_key "$w" shift+enter
  sleep 0.5
  screen "$w" | grep -q SHIFTENTER || { fail "before the reattach"; return; }
  k send-text --match "id:$w" -- '\x1b'
  detach "$w"
  wait_for "$w" 'local%' 15 || { fail "no detach"; return; }
  close "$w"
  w=$(new_window)
  wait_for "$w" 'local%' 10
  type_line "$w" "ssh -F $STATE/ssh_config shpool-test"
  wait_for "$w" SHIFTENTER 30 || { fail "no reattach"; return; }
  sleep 1
  k send-text --match "id:$w" -- 'o'
  send_key "$w" shift+enter
  sleep 0.5
  n=$(screen "$w" | grep -c SHIFTENTER)
  [ "$n" -ge 2 ] && pass || fail "after the reattach, SHIFTENTER shows $n time(s)"
  k send-text --match "id:$w" -- '\x1b:qa!\r'
  sleep 1
  close "$w"
}

case_env_refresh() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  detach "$w"
  wait_for "$w" 'local%' 15 || { fail "no detach"; return; }
  close "$w"
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt after the reattach"; return; }
  got=$(mark "$w" 'echo "KW=[$KITTY_WINDOW_ID]"' 'KW=\[[0-9]*\]')
  sc=$(mark "$w" 'echo "SC=[${SSH_CONNECTION:+yes}]"' 'SC=\[[a-z]*\]')
  [ "$got" = "KW=[$w]" ] && [ "$sc" = "SC=[yes]" ] && pass ||
    fail "want KW=[$w] SC=[yes], got $got $sc"
  close "$w"
}

case_clone_tab() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  sn=$(login "$w") || { fail "no session prompt"; return; }
  type_line "$w" 'cd /tmp'
  sleep 1
  # new_tab_with_cwd uses the active window. The harness keeps window 1
  # active, so the case names the source window. launch --cwd=current
  # takes the same path in kitty.
  n=$(k launch --source-window "id:$w" --type=tab --keep-focus --cwd=current)
  [ -n "$n" ] || { fail "no new tab"; return; }
  wait_for "$n" 'tester@shpool-test' 40 || { fail "the new tab has no session prompt"; return; }
  sleep 1
  sn2=$(mark "$n" 'echo "SN=[$SHPOOL_SESSION_NAME]"' 'SN=\[[^]]*\]' | sed 's/SN=\[\(.*\)\]/\1/')
  pwd2=$(mark "$n" 'echo "PW=[$PWD]"' 'PW=\[[^]]*\]')
  [ "$pwd2" = "PW=[/tmp]" ] && [ -n "$sn2" ] && [ "$sn2" != "$sn" ] && pass ||
    fail "first [$sn], new tab [$sn2] in $pwd2"
  close "$n"
  close "$w"
}

case_reattach_cwd() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  w=$(new_window)
  wait_for "$w" 'local%' 10
  sn=$(login "$w") || { fail "no session prompt"; return; }
  type_line "$w" 'cd /tmp'
  sleep 1
  detach "$w"
  wait_for "$w" 'local%' 15 || { fail "no detach"; return; }
  close "$w"
  # A reattach draws no prompt. The clone runs with no key after the attach.
  w=$(new_window)
  wait_for "$w" 'local%' 10
  type_line "$w" "ssh -F $STATE/ssh_config shpool-test"
  wait_for "$w" 'tester@shpool-test' 40 || { fail "no reattach"; return; }
  sleep 5
  n=$(k launch --source-window "id:$w" --type=tab --keep-focus --cwd=current)
  [ -n "$n" ] || { fail "no new tab"; return; }
  wait_for "$n" 'tester@shpool-test' 40 || { fail "the new tab has no session prompt"; return; }
  sleep 1
  pwd2=$(mark "$n" 'echo "PW=[$PWD]"' 'PW=\[[^]]*\]')
  [ "$pwd2" = "PW=[/tmp]" ] && pass || fail "session [$sn], new tab in $pwd2"
  close "$n"
  close "$w"
}

CLIP_SAVED=
save_clip() { [ -n "$CLIP_SAVED" ] || { CLIP_SAVED=$STATE/clip.saved; pbpaste >"$CLIP_SAVED" 2>/dev/null; }; }
restore_clip() { [ -n "$CLIP_SAVED" ] && pbcopy <"$CLIP_SAVED" && CLIP_SAVED=; }

case_osc52_shell() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  save_clip
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  tok=osc52-$$-$(date +%s)
  # send-text reads backslash escapes, so the command spells them with
  # printf octal codes that the remote printf expands.
  type_line "$w" "printf '\\\\033]52;c;%s\\\\007' \$(printf $tok | base64)"
  sleep 1
  [ "$(pbpaste)" = "$tok" ] && pass || fail "pbpaste: [$(pbpaste | head -c 60)]"
  close "$w"
}

case_clipboard_nvim() {
  has_feature attach || { skip "no shpool-attach in the worktree"; return; }
  has_feature clip || { skip "no kitty-osc52 provider in the worktree"; return; }
  save_clip
  w=$(new_window)
  wait_for "$w" 'local%' 10
  login "$w" >/dev/null || { fail "no session prompt"; return; }
  # Only the clipboard modules of the worktree, so no plugin is needed.
  cfg=/home/tester/dotfiles/nvim/.config/nvim
  type_line "$w" "nvim -u NONE --cmd 'set rtp^=$cfg' -c 'lua require\"clipboard\"' /tmp/clip.txt"
  sleep 3
  tok=yank-$$-$(date +%s)
  k send-text --match "id:$w" -- "i$tok\x1b\"+yy"
  sleep 1
  got=$(pbpaste)
  ptok=paste-$$-$(date +%s)
  printf '%s' "$ptok" | pbcopy
  k send-text --match "id:$w" -- 'G"+p'
  sleep 2
  s=$(screen "$w")
  k send-text --match "id:$w" -- '\x1b:qa!\r'
  sleep 1
  close "$w"
  [ "$got" = "$tok" ] || { fail "copy: pbpaste [$got], want [$tok]"; return; }
  printf '%s\n' "$s" | grep -q "$ptok" && pass || fail "paste: no [$ptok] in the buffer"
}

case_osc8_link() {
  skip "kitty remote control has no read of the hyperlink of a cell"
}

# ------------------------------------------------------------------- main ----

if ! remote true; then
  echo "The host is down. Run: $HERE/remote.sh up $WT" >&2
  exit 1
fi
trap 'restore_clip; kitty_stop' EXIT INT TERM
kitty_start || exit 1

for c in attach keys_raw detach_reattach reattach_flags pi_shift_enter nvim_shift_enter \
  env_refresh clone_tab reattach_cwd osc52_shell clipboard_nvim osc8_link; do
  CASE=$(printf '%s' "$c" | tr _ -)
  want "$CASE" || continue
  clean_sessions
  "case_$c"
done
restore_clip

echo "$FAILS failure(s)"
exit "$FAILS"
