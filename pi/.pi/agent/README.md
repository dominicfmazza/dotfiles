# pi configuration

Configuration for the [pi coding agent](https://pi.dev). `bootstrap.sh` links
this tree into `~/.pi/agent/`.

## What is here

| Path | What it does |
|---|---|
| `AGENTS.md` | Commit and merge request conventions. Every session reads it. |
| `keybindings.json` | TUI key bindings, with vi-style motions. |
| `package.json` | Registers the `subagent` extension and the prompt directory. |
| `extensions/subagent/` | Dispatch isolated pi subagents in single, parallel, or chain mode. |
| `extensions/single-line-footer.ts` | A one-line footer. `/footer` toggles it. |
| `extensions/comment-hygiene.ts` | Blocks a comment that narrates an edit. `PI_COMMENT_HYGIENE` sets the mode. |
| `extensions/only-providers.ts` | Hides each model provider not in `PI_ONLY_PROVIDERS`. Unset keeps all. |
| `extensions/no-offload-code.ts` | Blocks the `edit` and `write` tools. `/self-code [on\|off]` toggles it. |
| `extensions/shpool-keyboard.ts` | Sets the kitty keyboard flags again after a shpool reattach. |
| `extensions/work-log/` | Writes a daily Work Log of pi sessions into the vault at `$OBSIDIAN_VAULT_ROOT`. With no vault, it does nothing. `/work-log` runs it. |
| `agents/` | Three review agents: implementer, spec reviewer, quality reviewer. |
| `prompts/` | Four prompt templates: `/commit`, `/mr`, `/implement`, `/implement-and-review`. |

`settings.json` installs these packages:

| Package | What it does |
|---|---|
| `npm:pi-lens` | LSP diagnostics, lint runners, and code navigation tools. |
| `git:github.com/dominicfmazza/pi-ste` | The Simplified Technical English writing mode. |
| `npm:@tintinweb/pi-tasks` | A task list tool for multi-step work. |
| `npm:pi-vim-editor` | Vim modal editing in the prompt. The cursor shape follows the mode. Yanks and deletes go to the system clipboard. |

The agents declare no `model`. Each one inherits the model of the parent
session, so they work on any host and any provider.

## What is NOT here

These files hold a credential, a host endpoint, or machine state. The repo is
public, so it carries none of them. `bootstrap.sh` seeds a template instead,
and never overwrites an existing file.

| File | How it gets there |
|---|---|
| `auth.json` | Run `pi` and use `/login`. |
| `models.json` | Seeded from `install/templates/pi/models.json`. |
| `settings.json` | Seeded. pi rewrites it at runtime, so it is a copy, not a link. |
| `mcp.json` | Seeded from `install/templates/pi/mcp.json`. |
| `trust.json`, `models-store.json`, `mcp-auth.json`, `mcp.log` | pi writes them as needed. |
| `sessions/`, `npm/`, `git/`, `bin/`, `install/` | pi downloads and caches. |

`install/scan-secrets.sh` fails a commit that adds any of them. The bootstrap
installs that script as a `pre-commit` hook.

## Secrets

Keep every token in `~/.env.json`. mise loads that file into the environment,
so `models.json` can refer to `$PI_PROXY_API_KEY` and hold no literal value.
