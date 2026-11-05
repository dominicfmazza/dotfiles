"""Hints processor that opens a URL through oob for an SSH window.

kitty loads this file with `kitten hints --customize-processing
oob_hints.py`. The hints kitten finds the URLs with its default matcher,
because this file has no mark() function. handle_result() runs in the
kitty process. For a window that runs `kitten ssh ALIAS` or `ssh ALIAS`,
it runs `oob open --host ALIAS URL`, so a localhost URL gets a port
forward to ALIAS. For any other window, kitty opens the URL.
"""

import importlib
import os
import re
import subprocess

# The kitty GUI starts with the launchd PATH, which has no ~/.local/bin.
OOB = os.path.expanduser("~/.local/bin/oob")
ALIAS_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")


def ssh_alias(window):
    """Return the ssh host of WINDOW with no user part, or None."""
    # The kittens package exists only inside the kitty process.
    get_connection_data = importlib.import_module(
        "kittens.ssh.utils"
    ).get_connection_data

    for cmdline in (window.ssh_kitten_cmdline(), window.child.foreground_cmdline):
        if not cmdline:
            continue
        conn = get_connection_data(list(cmdline), extra_args=("--kitten",))
        if conn is None:
            continue
        alias = conn.hostname.rpartition("@")[2]
        if ALIAS_RE.match(alias):
            return alias
    return None


def open_remote(alias, url):
    subprocess.Popen(
        [OOB, "open", "--host", alias, url],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def handle_result(args, data, target_window_id, boss, extra_cli_args, *a):
    urls = [m for m in data.get("match", ()) if m]
    if not urls:
        return
    alias = None
    try:
        window = boss.window_id_map.get(target_window_id)
        if window is not None:
            alias = ssh_alias(window)
    except Exception as e:  # noqa: BLE001 - an error must not reach kitty
        print(f"oob_hints: no ssh alias for window {target_window_id}: {e!r}")
    for url in urls:
        try:
            if alias and os.access(OOB, os.X_OK):
                open_remote(alias, url)
            else:
                boss.open_url(url)
        except Exception as e:  # noqa: BLE001 - an error must not reach kitty
            print(f"oob_hints: cannot open {url}: {e!r}")
