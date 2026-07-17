# Git worktree helpers: newtree / rmtree / cloneBareRepo
#
# Source this file from your shell config (~/.bashrc, ~/.zshrc, etc.), or run
# ./setup.sh to install a managed source line for you:
#
#     source ~/github/git-helpers/worktree-helpers.sh
#
# These functions operate on a "worktree root": a directory containing a bare
# clone at .bare/, as produced by setup-git-repo-with-trees.sh (or its wrapper
# cloneBareRepo). newtree and rmtree work from the root itself OR from inside
# any worktree of it; they locate the root via the repo's common git dir.
#
# shellcheck shell=bash

# Small colored logging helpers (kept inline so this file is self-contained).
__wt_log_error() { echo -e "\033[0;31m✗ $1\033[0m"; }
__wt_log_warn()  { echo -e "\033[0;33m⚠ $1\033[0m"; }

# Directory containing this file, resolved at source time (bash and zsh).
# cloneBareRepo uses it to locate the sibling setup-git-repo-with-trees.sh.
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    __WT_HELPERS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
elif [[ -n "${ZSH_VERSION:-}" ]]; then
    # zsh: %x prompt-expands to the file currently being sourced. Wrapped in
    # eval so bash (and shellcheck) never parse the zsh-only syntax.
    eval '__WT_HELPERS_DIR="$(cd "$(dirname "${(%):-%x}")" && pwd)"'
else
    __WT_HELPERS_DIR=""
fi

# Locate the worktree root (the directory containing .bare/) and print it.
# Works from the root itself, from inside any of its worktrees, or even from
# inside .bare/: the repo's common git dir is always <root>/.bare, so the
# root is its parent. Errors (on stderr) if the cwd is neither.
__wt_find_root() {
    local common
    if [[ -d .bare ]]; then
        pwd
        return 0
    fi
    common=$(git rev-parse --git-common-dir 2>/dev/null) &&
        common=$(cd "$common" 2>/dev/null && pwd)
    if [[ -n "$common" && "$(basename "$common")" == ".bare" ]]; then
        dirname "$common"
        return 0
    fi
    __wt_log_error "Not in a worktree root (no .bare/ here, and the current repo is not backed by one)" >&2
    return 1
}

# Resolve origin's default branch as a start-point ref (e.g. "origin/main").
# Pass the worktree root as $1. Resolution order:
#   (a) refs/remotes/origin/HEAD if already cached (offline, no network call);
#   (b) otherwise `git remote set-head origin --auto` (one network call that
#       caches the answer for next time), then re-read;
#   (c) final fallback to origin/master, with a warning on stderr.
# Prints the ref to stdout; keep all other output off stdout so callers can
# capture the result via command substitution.
__wt_default_branch_ref() {
    local git_dir="$1/.bare"
    local ref
    ref=$(git --git-dir="$git_dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
    if [[ -n "$ref" ]]; then
        echo "$ref"
        return 0
    fi
    git --git-dir="$git_dir" remote set-head origin --auto &>/dev/null
    ref=$(git --git-dir="$git_dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
    if [[ -n "$ref" ]]; then
        echo "$ref"
        return 0
    fi
    __wt_log_warn "Could not resolve origin's default branch; falling back to origin/master" >&2
    echo "origin/master"
}

# Create a new worktree with branch, then cd into it. Run from the worktree
# root (the directory containing .bare/) or from inside any of its worktrees;
# the new worktree is always created as a sibling directly under the root.
newtree() {
    local branch_name="$1"
    case "$branch_name" in
        -h|--help)
            echo "Usage: newtree <branch-name>"
            echo "Example: newtree feat/my-feature"
            return 0
            ;;
        '')
            echo "Usage: newtree <branch-name>"
            echo "Example: newtree feat/my-feature"
            return 1
            ;;
        -*)
            __wt_log_error "branch name must not start with '-' (got: $branch_name)"
            return 1
            ;;
    esac
    local root
    root=$(__wt_find_root) || return 1
    local git_dir="$root/.bare"
    local worktree_path=$(echo "$branch_name" | sed 's/\//-/g')
    local worktree_dir="$root/$worktree_path"
    if [[ -d "$worktree_dir" ]]; then
        __wt_log_warn "Worktree '$worktree_path' already exists locally. Navigating to it."
        cd "$worktree_dir" || return 1
        return 0
    fi
    git --git-dir="$git_dir" fetch origin
    if git --git-dir="$git_dir" rev-parse --verify "origin/$branch_name" &>/dev/null; then
        echo "Remote branch found, checking out origin/$branch_name"
        git --git-dir="$git_dir" worktree add -B "$branch_name" "$worktree_dir" "origin/$branch_name"
        git -C "$worktree_dir" branch --set-upstream-to="origin/$branch_name"
    else
        # Input might use dashes where the remote branch uses slashes (e.g. user-feature -> user/feature)
        local match=$(git --git-dir="$git_dir" branch -r --list 'origin/*' | sed 's|^ *origin/||' | while read -r rb; do
            if [[ "$(echo "$rb" | sed 's/\//-/g')" == "$branch_name" ]]; then
                echo "$rb"
                break
            fi
        done)
        if [[ -n "$match" ]]; then
            echo "Remote branch found: $match (matched from $branch_name)"
            branch_name="$match"
            git --git-dir="$git_dir" worktree add -B "$branch_name" "$worktree_dir" "origin/$branch_name"
            git -C "$worktree_dir" branch --set-upstream-to="origin/$branch_name"
        else
            local base_ref
            base_ref=$(__wt_default_branch_ref "$root")
            echo "No remote branch found, creating new branch from $base_ref"
            git --git-dir="$git_dir" worktree add -B "$branch_name" "$worktree_dir" "$base_ref" --no-track
        fi
    fi
    cd "$worktree_dir" || return 1
}

# Remove a worktree. Run from the worktree root with the worktree's directory
# name, or from inside the worktree itself with no name (it removes the one
# you are standing in, leaving your shell at the root). Extra flags are passed
# through to `git worktree remove` (e.g. rmtree feat-my-feature --force).
rmtree() {
    local worktree_name=""
    case "$1" in
        -h|--help)
            echo "Usage: rmtree [worktree-directory-name] [extra git worktree remove flags]"
            echo "From inside a worktree the name can be omitted: the current worktree is removed."
            echo "Example: rmtree feat-my-feature"
            return 0
            ;;
        ''|-*)
            # No name given (bare call, or flags only like `rmtree --force`):
            # the target is the worktree we are standing in.
            ;;
        *)
            worktree_name="${1%/}"
            shift
            ;;
    esac
    local root
    root=$(__wt_find_root) || return 1
    # Top-level dir of the worktree the cwd is in; empty at the root itself
    # (the root's git dir is the bare repo, which has no working tree).
    local toplevel
    toplevel=$(git rev-parse --show-toplevel 2>/dev/null)
    if [[ -z "$worktree_name" ]]; then
        if [[ -z "$toplevel" ]]; then
            echo "Usage: rmtree <worktree-directory-name>"
            echo "(from inside a worktree the name can be omitted to remove that worktree)"
            return 1
        fi
        worktree_name=$(basename "$toplevel")
    fi
    # If we are standing inside the worktree being removed, step out to the
    # root first so the shell is not left in a deleted directory.
    local prev_dir="$PWD"
    local stepped_out=""
    if [[ -n "$toplevel" && "$(basename "$toplevel")" == "$worktree_name" ]]; then
        cd "$root" || return 1
        stepped_out=1
    fi
    if ! git --git-dir="$root/.bare" worktree remove "$@" "$root/$worktree_name"; then
        # Removal refused (e.g. dirty worktree): put the shell back.
        if [[ -n "$stepped_out" ]]; then
            cd "$prev_dir" || return 1
        fi
        return 1
    fi
}

# Clone a repo as a bare-clone worktree root, then cd into it. Thin wrapper
# around setup-git-repo-with-trees.sh (which does the actual work); the
# function exists so your shell ends up inside the new root, which a script
# cannot do.
cloneBareRepo() {
    local trees_path="$1"
    case "$trees_path" in
        -h|--help|'')
            echo "Usage: cloneBareRepo <directory-path> <repo-url>"
            echo "Example: cloneBareRepo ~/github/myproject git@github.com:myorg/myproject.git"
            [[ "$trees_path" == '' ]] && return 1
            return 0
            ;;
    esac
    if [[ -z "$2" ]]; then
        echo "Usage: cloneBareRepo <directory-path> <repo-url>"
        return 1
    fi
    if [[ -z "$__WT_HELPERS_DIR" || ! -x "$__WT_HELPERS_DIR/setup-git-repo-with-trees.sh" ]]; then
        __wt_log_error "Cannot locate setup-git-repo-with-trees.sh (looked in: ${__WT_HELPERS_DIR:-<unresolved>})"
        return 1
    fi
    "$__WT_HELPERS_DIR/setup-git-repo-with-trees.sh" "$trees_path" "$2" || return 1
    cd "${trees_path/#\~/$HOME}" || return 1
}
