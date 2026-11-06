# shpool test harness

These tests check the shpool setup before a deploy to a real host. A
container emulates the remote host. A hidden kitty instance is the local
terminal.

## Requirements

- macOS with kitty in `/Applications/kitty.app`.
- Docker (OrbStack or Docker Desktop).

## Use

```sh
install/test/shpool/remote.sh up            # build and start the host
install/test/shpool/e2e.sh                  # run all cases
install/test/shpool/e2e.sh --only clone-tab # run one case
install/test/shpool/remote.sh down          # stop the host
```

`remote.sh up` copies the worktree into the container and runs the
bootstrap. Run it again after a change. `remote.sh ssh` opens a shell on
the host. `remote.sh reset` removes the container and the mise volume.

`e2e.sh` prints PASS, FAIL, or SKIP for each case. The exit code is the
number of failures. A failed case writes the screen of each window to
`.state/CASE-ID.screen`.

The kitty instance has no visible window and takes no focus. The
clipboard cases change the macOS clipboard. The script saves the
clipboard first and restores it at the end.

## Cases

| Case             | Check                                                 |
|------------------|-------------------------------------------------------|
| attach           | `ssh` makes session `s1`.                             |
| keys-raw         | Shift+Enter reaches the host as `CSI 13 ; 2 u`.       |
| detach-reattach  | A detach keeps the session and its shell state.       |
| reattach-flags   | A program keeps its keyboard flags after a reattach.  |
| pi-shift-enter   | Shift+Enter adds a line in pi, also after a reattach. |
| nvim-shift-enter | Nvim gets `<S-CR>`, also after a reattach.            |
| env-refresh      | The shell gets the new `KITTY_WINDOW_ID` on reattach. |
| clone-tab        | A tab with the cwd gets a new session in that cwd.    |
| reattach-cwd     | After a reattach with no key, a new tab gets the cwd. |
| osc52-shell      | OSC 52 from the host sets the macOS clipboard.        |
| clipboard-nvim   | `"+y` and `"+p` in Nvim use the macOS clipboard.      |
| osc8-link        | Skipped. kitty cannot report the link of a cell.      |

## Files

- `Dockerfile`: the host image (UBI 9 with systemd and sshd).
- `remote.sh`: the host lifecycle.
- `lib/kitty.sh`: the hidden kitty driver.
- `kbd-probe`: logs raw key input as hex, with the kitty protocol on.
- `unit-attach.sh`: unit tests for `shpool-attach` and the `ssh()` parser.
- `.state/`: keys, ssh config, and logs. Git ignores it.
