# Git worktree helpers: newtree / rmtree
#
# Source this file from your shell config (~/.bashrc, ~/.zshrc, etc.):
#
#     source ~/github/git-helpers/worktree-helpers.sh
#
# These functions operate on a "worktree root" — a directory containing a
# bare clone at .bare/ — as produced by setup-git-repo-with-trees.sh. Run
# newtree/rmtree from that root; they key off the .bare/ in the current dir,
# so they work for any repo set up that way.
#
# shellcheck shell=bash

# Small colored logging helpers (kept inline so this file is self-contained).
__wt_log_error() { echo -e "\033[0;31m✗ $1\033[0m"; }
__wt_log_warn()  { echo -e "\033[0;33m⚠ $1\033[0m"; }

# Create a new worktree with branch. Run from a repo's worktree-root (the
# directory containing .bare/) — newtree keys off the .bare/ in cwd, so it
# works for any repo set up with setup-git-repo-with-trees.sh.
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
    if [[ ! -d ".bare" ]]; then
        echo "Error: Must be in a bare repo directory (containing .bare/) to create worktrees"
        return 1
    fi
    local worktree_path=$(echo "$branch_name" | sed 's/\//-/g')
    if [[ -d "$worktree_path" ]]; then
        __wt_log_warn "Worktree '$worktree_path' already exists locally. Navigating to it."
        cd "$worktree_path" || return 1
        return 0
    fi
    git --git-dir=.bare fetch origin
    if git --git-dir=.bare rev-parse --verify "origin/$branch_name" &>/dev/null; then
        echo "Remote branch found, checking out origin/$branch_name"
        git --git-dir=.bare worktree add -B "$branch_name" "$worktree_path" "origin/$branch_name"
        git -C "$worktree_path" branch --set-upstream-to="origin/$branch_name"
    else
        # Input might use dashes where the remote branch uses slashes (e.g. user-feature -> user/feature)
        local match=$(git --git-dir=.bare branch -r --list 'origin/*' | sed 's|^ *origin/||' | while read -r rb; do
            if [[ "$(echo "$rb" | sed 's/\//-/g')" == "$branch_name" ]]; then
                echo "$rb"
                break
            fi
        done)
        if [[ -n "$match" ]]; then
            echo "Remote branch found: $match (matched from $branch_name)"
            branch_name="$match"
            git --git-dir=.bare worktree add -B "$branch_name" "$worktree_path" "origin/$branch_name"
            git -C "$worktree_path" branch --set-upstream-to="origin/$branch_name"
        else
            echo "No remote branch found, creating new branch from origin/master"
            git --git-dir=.bare worktree add -B "$branch_name" "$worktree_path" origin/master --no-track
        fi
    fi
    cd "$worktree_path" || return 1
}

# Remove a worktree
rmtree() {
    local worktree_name="$1"
    case "$worktree_name" in
        -h|--help)
            echo "Usage: rmtree <worktree-directory-name> [extra git worktree remove flags]"
            echo "Example: rmtree feat-my-feature"
            return 0
            ;;
    esac
    if [[ -z "$worktree_name" ]]; then
        echo "Usage: rmtree <worktree-directory-name>"
        echo "Example: rmtree feat-my-feature"
        return 1
    fi
    if [[ ! -d ".bare" ]]; then
        echo "Error: Must be in a bare repo directory (containing .bare/) to remove worktrees"
        return 1
    fi
    shift
    git --git-dir=.bare worktree remove "$@" "$worktree_name"
}
