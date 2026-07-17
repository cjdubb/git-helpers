#!/bin/bash

# Removes the managed git-helpers block that setup.sh installed into your
# shell config. The rest of the file is left untouched.
#
# Usage: ./teardown.sh [shell-config-file]
#   With no argument, cleans ~/.bashrc and ~/.zshrc (whichever contain the block).

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/logging.sh"

MARKER_START="# BEGIN GIT-HELPERS"
MARKER_END="# END GIT-HELPERS"

REMOVED=0

remove_block() {
    local cfg="$1"
    [[ -f "$cfg" ]] || return 0
    grep -qxF "$MARKER_START" "$cfg" || return 0
    local tmp
    tmp=$(mktemp)
    sed "/^$MARKER_START\$/,/^$MARKER_END\$/d" "$cfg" > "$tmp"
    # cat instead of mv preserves the config file's inode, permissions, and
    # any symlink (e.g. dotfiles-managed ~/.zshrc).
    cat "$tmp" > "$cfg"
    rm -f "$tmp"
    print_success "Removed git-helpers block from $cfg"
    REMOVED=1
}

if [[ -n "$1" ]]; then
    remove_block "${1/#\~/$HOME}"
else
    remove_block "$HOME/.bashrc"
    remove_block "$HOME/.zshrc"
fi

if [[ "$REMOVED" == "0" ]]; then
    print_info "No git-helpers block found; nothing to remove."
fi
print_info "Open shells keep the functions until restarted."
