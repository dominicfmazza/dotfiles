#!/bin/sh

# Run the Neovim specs with plenary. With no argument, every spec here runs.
# Usage: nvim/.config/nvim/spec/run.sh [spec-file ...]
set -eu

SPEC_DIR=$(cd "$(dirname "$0")" && pwd -P)
INIT="$SPEC_DIR/minimal_init.lua"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site"

for plugin in plenary.nvim nui.nvim obsidian.nvim; do
  [ -d "$DATA/pack/core/opt/$plugin" ] && continue
  echo "missing plugin: $plugin. Run 'mise run install'." >&2
  exit 1
done

# The markdown parser drives every task parse.
[ -f "$DATA/parser/markdown.so" ] || {
  echo "missing parser: $DATA/parser/markdown.so" >&2
  exit 1
}

TARGET=$SPEC_DIR
[ "$#" -gt 0 ] && TARGET="$1"

exec nvim --headless -u "$INIT" \
  -c "PlenaryBustedDirectory $TARGET { minimal_init = '$INIT', sequential = true }"
