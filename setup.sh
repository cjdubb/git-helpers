#!/bin/bash

# Installs the git-helpers shell functions (newtree, rmtree, cloneBareRepo)
# by writing a managed marker block into your shell config that sources
# worktree-helpers.sh. Re-running replaces the block, so it is idempotent
# and picks up a moved repo path. Remove with ./teardown.sh.
#
# Usage: ./setup.sh [shell-config-file]
#   shell-config-file  Defaults to ~/.zshrc if your login shell is zsh,
#                      otherwise ~/.bashrc.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/logging.sh"

MARKER_START="# BEGIN GIT-HELPERS"
MARKER_END="# END GIT-HELPERS"

CONFIG_FILE="$1"
if [[ -z "$CONFIG_FILE" ]]; then
    case "${SHELL:-}" in
        */zsh) CONFIG_FILE="$HOME/.zshrc" ;;
        *)     CONFIG_FILE="$HOME/.bashrc" ;;
    esac
fi
CONFIG_FILE="${CONFIG_FILE/#\~/$HOME}"

touch "$CONFIG_FILE"

# Build the new config in full before touching the real file, so a failure
# midway can never leave the shell config truncated.
NEW_CONFIG=$(mktemp)
trap 'rm -f "$NEW_CONFIG"' EXIT
{
    # Existing content minus any previous managed block, with trailing blank
    # lines dropped so re-runs do not accumulate them.
    sed "/^$MARKER_START\$/,/^$MARKER_END\$/d" "$CONFIG_FILE" |
        awk 'NF {last = NR} {lines[NR] = $0} END {for (i = 1; i <= last; i++) print lines[i]}'
    echo ""
    echo "$MARKER_START"
    echo "# Managed by git-helpers/setup.sh - do not edit; run teardown.sh to remove."
    echo "source \"$SCRIPT_DIR/worktree-helpers.sh\""
    echo "$MARKER_END"
} > "$NEW_CONFIG"

# cat instead of mv preserves the config file's inode, permissions, and any
# symlink (e.g. dotfiles-managed ~/.zshrc).
cat "$NEW_CONFIG" > "$CONFIG_FILE"

print_success "Installed git-helpers block into $CONFIG_FILE"
print_info "Provides: newtree, rmtree, cloneBareRepo"
print_info "Reload your shell or run: source \"$CONFIG_FILE\""
