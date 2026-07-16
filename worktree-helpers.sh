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

# Resolve origin's default branch as a start-point ref (e.g. "origin/main").
# Run from a worktree root (the dir containing .bare/). Resolution order:
#   (a) refs/remotes/origin/HEAD if already cached (offline, no network call);
#   (b) otherwise `git remote set-head origin --auto` (one network call that
#       caches the answer for next time), then re-read;
#   (c) final fallback to origin/master, with a warning on stderr.
# Prints the ref to stdout; keep all other output off stdout so callers can
# capture the result via command substitution.
__wt_default_branch_ref() {
    local ref
    ref=$(git --git-dir=.bare symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
    if [[ -n "$ref" ]]; then
        echo "$ref"
        return 0
    fi
    git --git-dir=.bare remote set-head origin --auto &>/dev/null
    ref=$(git --git-dir=.bare symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
    if [[ -n "$ref" ]]; then
        echo "$ref"
        return 0
    fi
    __wt_log_warn "Could not resolve origin's default branch; falling back to origin/master" >&2
    echo "origin/master"
}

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
            local base_ref
            base_ref=$(__wt_default_branch_ref)
            echo "No remote branch found, creating new branch from $base_ref"
            git --git-dir=.bare worktree add -B "$branch_name" "$worktree_path" "$base_ref" --no-track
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
