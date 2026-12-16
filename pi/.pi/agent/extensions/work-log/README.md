# work-log

This extension writes a record of each day of pi work into the Obsidian
daily notes. The record goes in a `## Work Log` section.

## Setup

1. Set `OBSIDIAN_VAULT_ROOT` to the root folder of the vault. When the
   variable is unset, or the folder does not exist, the extension adds no
   command and no hook.
2. Enable the Obsidian daily-notes core plugin. The extension reads
   `.obsidian/daily-notes.json` for the folder, the date format, and the
   template of a new note.
3. Optional: add `<vault>/.pi-work-log/config.json`. The next section
   lists the keys.

## Operation

At the startup of an interactive session, the extension does these steps.
The extension does them at most once each hour, in the background.

1. It reads the pi sessions of this host. Then it writes the activity of
   each day to `<vault>/.pi-work-log/activity/<host>/<date>.json.gz`.
2. It finds each past day that has activity and a missing or stale Work
   Log.
3. For each of these days, it starts an isolated `pi -p` subagent. The
   subagent has no tools, no extensions, and no saved session. The
   extension puts the output of the subagent in the daily note.

The extension does not write a Work Log for the current day.

### More than one host

A sync tool can copy the vault between hosts, for example Mutagen or
Syncthing. Each host exports only its own sessions. Each host then writes
the Work Log from the exports of all hosts.

Two hosts can start at the same time. Each host then writes a claim file
in `<vault>/.pi-work-log/claims/`. After `claimWaitSeconds`, the oldest
claim wins, and the other hosts stop. Each host writes only its own claim
file, so the sync tool sees no conflict.

### Markers

Each Work Log that the extension writes ends with a hidden marker:

```
%% pi-work-log sources=<hash> body=<hash> %%
```

- `sources` is the hash of the exports that made the text. When new
  exports arrive for the day, the hash changes. The next sync then writes
  the Work Log again.
- `body` is the hash of the text. When you edit the text, the hash does
  not match. The extension then keeps your text.
- The extension does not change a Work Log that has no marker.

## Config

All keys of `<vault>/.pi-work-log/config.json` are optional.

| Key | Default | Use |
|---|---|---|
| `timezone` | The zone of the host | IANA zone for the day boundaries. All hosts must use the same value. |
| `model` | The model of the session | `provider/id` for the subagent. |
| `linkFolders` | `[]` | Vault folders. The subagent can use the note names in them as wikilink headings. |
| `lookBackDays` | `14` | The number of days to export and to check. |
| `claimWaitSeconds` | `25` | The time that the sync tool has to copy a claim to the other hosts. |

To change the instructions for the subagent, put them in
`<vault>/.pi-work-log/prompt.md`.

## Commands

| Command | Action |
|---|---|
| `/work-log` | Run a sync now. |
| `/work-log YYYY-MM-DD` | Write the Work Log of one day again. This replaces an edited or a manual Work Log. |
| `/work-log adopt` | Add a marker to each Work Log that has none. After this, a sync can update these logs. |

## Files outside the vault

| File | Use |
|---|---|
| `<agent dir>/work-log.lock` | Stops two syncs on one host at the same time. |
| `<agent dir>/work-log-checked` | The time of the last sync with no errors. |
