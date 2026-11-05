#!/bin/sh
# Unit tests for the ssh() argument parser and for shpool-attach.
# A fake shpool on PATH prints canned session lists. No daemon runs.
# Usage: install/test/shpool/unit-attach.sh [REPO]
set -u

repo=${1:-$(cd "$(dirname "$0")/../../.." && pwd -P)}
attach=$repo/scripts/.local/bin/shpool-attach
tmp=$(mktemp -d "${TMPDIR:-/tmp}/shpool-unit.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fails=0

check() {
  # check LABEL EXPECTED ACTUAL
  if [ "$2" = "$3" ]; then
    echo "PASS $1"
  else
    echo "FAIL $1: expected [$2], got [$3]"
    fails=$((fails + 1))
  fi
}

# ---------------------------------------------------------- arg parser ----

has_cmd() {
  # Prints yes when _ssh_has_remote_cmd finds a remote command.
  zsh -fc 'source "$1"; shift; _ssh_has_remote_cmd "$@" && echo yes || echo no' \
    zsh "$repo/zsh/.aliases" "$@" 2>/dev/null
}

check "parser: host" no "$(has_cmd host)"
check "parser: host cmd" yes "$(has_cmd host ls -l)"
check "parser: -p 22 host" no "$(has_cmd -p 22 host)"
check "parser: -p22 host" no "$(has_cmd -p22 host)"
check "parser: -vJ jump host" no "$(has_cmd -vJ jump host)"
check "parser: -vJ jump host cmd" yes "$(has_cmd -vJ jump host cmd)"
check "parser: -A -t host" no "$(has_cmd -A -t host)"
check "parser: --kitten x host" no "$(has_cmd --kitten x host)"
check "parser: --kitten=x host" no "$(has_cmd --kitten=x host)"
check "parser: -o A=b host cmd" yes "$(has_cmd -o A=b host cmd)"
check "parser: host -t" no "$(has_cmd host -t)"
check "parser: -- host cmd" yes "$(has_cmd -- host cmd)"

# -------------------------------------------------------- shpool-attach ----

mkdir -p "$tmp/bin" "$tmp/home"
cat >"$tmp/bin/shpool" <<'FAKE'
#!/bin/sh
case "$1" in
  list)
    if [ "${2:-}" = --json ]; then
      cat "$FAKE_JSON"
    else
      cat "$FAKE_PLAIN"
    fi
    ;;
  attach)
    shift
    echo "attach $*"
    ;;
esac
FAKE
chmod +x "$tmp/bin/shpool"

json() {
  # json NAME:STATUS:START ... writes the fake `shpool list --json` output.
  printf '{"sessions":[' >"$tmp/list.json"
  sep=
  for s in "$@"; do
    IFS=: read -r n st t <<IN
$s
IN
    printf '%s{"name":"%s","started_at_unix_ms":%s,"status":"%s"}' \
      "$sep" "$n" "$t" "$st" >>"$tmp/list.json"
    sep=,
  done
  printf ']}\n' >>"$tmp/list.json"
  {
    printf 'NAME\tSTATUS\n'
    for s in "$@"; do
      IFS=: read -r n st t <<IN
$s
IN
      printf '%s\t%s\n' "$n" "$st"
    done
  } >"$tmp/list.txt"
}

run_attach() {
  # Run shpool-attach in $HOME with a clean environment. Extra VAR=VALUE
  # words before -- go to env, the words after it go to the script. A
  # VALUE must not hold a space.
  _ra_env=
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    _ra_env="$_ra_env $1"
    shift
  done
  [ $# -gt 0 ] && shift
  # shellcheck disable=SC2086
  (cd "${RUN_CWD:-$tmp/home}" && env -i HOME="$tmp/home" PATH="${RUN_PATH:-$tmp/bin:/usr/bin:/bin}" \
    FAKE_JSON="$tmp/list.json" FAKE_PLAIN="$tmp/list.txt" $_ra_env \
    sh "$attach" "$@" 2>&1)
}

json s1:Attached:300 s2:Disconnected:200 s3:Disconnected:100
check "auto: oldest detached" "attach -f -d . s3" "$(run_attach)"
check "auto: SHPOOL_ATTACH=auto" "attach -f -d . s3" "$(run_attach SHPOOL_ATTACH=auto --)"
check "name: argument" "attach -f -d . work" "$(run_attach -- work)"
check "name: SHPOOL_ATTACH" "attach -f -d . dev" "$(run_attach SHPOOL_ATTACH=dev --)"
check "auto: clone gets a new session" "attach -f -d . s4" \
  "$(run_attach KITTY_IS_CLONE_LAUNCH=1 --)"
mkdir -p "$tmp/home/sub"
check "auto: login in a subdir gets a new session" "attach -f -d . s4" \
  "$(RUN_CWD=$tmp/home/sub run_attach)"
check "name: login in a subdir ignores the name" "attach -f -d . s4" \
  "$(RUN_CWD=$tmp/home/sub run_attach SHPOOL_ATTACH=s2 --)"

json s1:Attached:1 s3:Attached:2
check "auto: fill the gap" "attach -f -d . s2" "$(run_attach)"
json
check "auto: no sessions" "attach -f -d . s1" "$(run_attach)"

# Without jq the script reads the plain list. A PATH without jq needs
# links to the few tools that the script uses.
mkdir -p "$tmp/nojq"
for t in sh awk sed cat mkdir chmod mv pwd env; do
  p=$(command -v "$t") && ln -sf "$p" "$tmp/nojq/$t"
done
ln -sf "$tmp/bin/shpool" "$tmp/nojq/shpool"
json s1:Attached:3 s2:Disconnected:2
check "auto: no jq" "attach -f -d . s2" "$(RUN_PATH=$tmp/nojq run_attach)"

out=$(RUN_PATH=/usr/bin:/bin run_attach)
check "no shpool: exit 1" 1 "$(RUN_PATH=/usr/bin:/bin run_attach >/dev/null; echo $?)"
case $out in *"not on PATH"*) r=yes ;; *) r=no ;; esac
check "no shpool: message" yes "$r"
check "--help: exit 0" 0 "$(run_attach -- --help >/dev/null; echo $?)"
check "bad name: exit 1" 1 "$(run_attach -- ../x >/dev/null; echo $?)"

# ------------------------------------------------------------- env file ----

(cd "$tmp/home" && env -i HOME="$tmp/home" PATH="$tmp/bin:/usr/bin:/bin" \
  FAKE_JSON="$tmp/list.json" FAKE_PLAIN="$tmp/list.txt" \
  SSH_CONNECTION='1.2.3.4 5 6.7.8.9 22' KITTY_WINDOW_ID=7 \
  SSH_AUTH_SOCK=/tmp/agent OBSIDIAN_VAULT_ROOT="it's" \
  sh "$attach" envtest >/dev/null)
f=$tmp/home/.local/state/shpool/env/envtest
check "env: file exists" yes "$([ -f "$f" ] && echo yes || echo no)"
check "env: file mode" "-rw-------" "$(ls -l "$f" | cut -c1-10)"
check "env: dir mode" "drwx------" "$(ls -ld "$(dirname "$f")" | cut -c1-10)"
check "env: no SSH_AUTH_SOCK" 0 "$(grep -c SSH_AUTH_SOCK "$f")"
check "env: unset line" yes "$(grep -qx 'unset DISPLAY' "$f" && echo yes || echo no)"
vals=$(env -i sh -c '. "$1"; printf "%s|%s|%s" "$KITTY_WINDOW_ID" "$SSH_CONNECTION" "$OBSIDIAN_VAULT_ROOT"' sh "$f")
check "env: round trip" "7|1.2.3.4 5 6.7.8.9 22|it's" "$vals"

echo "$fails failure(s)"
exit "$fails"
