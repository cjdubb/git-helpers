# Git worktree helpers: newtree / rmtree / copyenv / cloneBareRepo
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
#   (c) otherwise the bare repo's own HEAD, recorded at clone time — emitted
#       as origin/<branch> when that remote-tracking ref exists, else as the
#       local branch; skipped when HEAD is detached or unborn;
#   (d) final fallback to origin/master, with a warning on stderr.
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
    # Neither cached nor fetchable; fall back to the bare repo's own HEAD,
    # which clone pointed at the remote's default branch. Emit whichever form
    # of that branch resolves (remote-tracking ref first, then the local
    # branch); a detached or unborn HEAD matches neither and drops through to
    # the final fallback.
    local head_branch
    head_branch=$(git --git-dir="$git_dir" symbolic-ref --short HEAD 2>/dev/null)
    if [[ -n "$head_branch" ]]; then
        if git --git-dir="$git_dir" rev-parse --verify "refs/remotes/origin/$head_branch" &>/dev/null; then
            echo "origin/$head_branch"
            return 0
        fi
        if git --git-dir="$git_dir" rev-parse --verify "refs/heads/$head_branch" &>/dev/null; then
            echo "$head_branch"
            return 0
        fi
    fi
    __wt_log_warn "Could not resolve origin's default branch; falling back to origin/master" >&2
    echo "origin/master"
}

# Print the tilde-expanded copyenv.source dir from the shared repo config.
# Pass the worktree root as $1. Returns 0 if the key is set (value on stdout),
# 1 if unset (no output). This is the single "is copyenv configured?" check.
__wt_copyenv_source_dir() {
    local root="$1"
    local src
    src=$(git --git-dir="$root/.bare" config --get copyenv.source 2>/dev/null) || return 1
    [[ -n "$src" ]] || return 1
    echo "${src/#\~/$HOME}"
}

# Copy the configured env files into a worktree (shared by copyenv and the
# newtree hook). Usage: __wt_copyenv_run <root> <worktree_dir> <force:0|1>
# <list:0|1>. Reads copyenv.file entries from <root>/.bare config; each value
# is a path relative to BOTH the source dir and the worktree. list=1 prints
# the mappings with exists/missing markers and copies nothing. Existing dest
# files are skipped with a warning unless force=1. Returns 1 on invalid
# config (missing source dir, no file entries, absolute or '..' rel paths),
# missing source files, or copy failures — but keeps going so one bad entry
# does not hide the rest. Never prints file contents.
__wt_copyenv_run() {
    local root="$1"
    local worktree_dir="$2"
    local force="$3"
    local list="$4"
    local src_dir
    if ! src_dir=$(__wt_copyenv_source_dir "$root"); then
        __wt_log_error "copyenv is not configured (copyenv.source is unset)"
        return 1
    fi
    if [[ ! -d "$src_dir" ]]; then
        __wt_log_error "copyenv source directory does not exist: $src_dir"
        return 1
    fi
    local files
    files=$(git --git-dir="$root/.bare" config --get-all copyenv.file 2>/dev/null)
    if [[ -z "$files" ]]; then
        __wt_log_error "copyenv.source is set but no files are listed; re-run: copyenv --configure <source-dir> [rel-file ...]"
        return 1
    fi
    [[ "$list" == "1" ]] && echo "copyenv source: $src_dir"
    local rel fail=0
    while IFS= read -r rel; do
        case "$rel" in
            '')
                __wt_log_error "copyenv: empty copyenv.file entry"
                fail=1
                continue
                ;;
            /*)
                __wt_log_error "copyenv: absolute paths are not allowed in copyenv.file: $rel"
                fail=1
                continue
                ;;
            ..|../*|*/../*|*/..)
                __wt_log_error "copyenv: '..' segments are not allowed in copyenv.file: $rel"
                fail=1
                continue
                ;;
        esac
        local src="$src_dir/$rel"
        local dest="$worktree_dir/$rel"
        if [[ "$list" == "1" ]]; then
            if [[ -f "$src" ]]; then
                echo "  [exists]  $rel -> $dest"
            else
                echo "  [missing] $rel -> $dest"
            fi
            continue
        fi
        if [[ ! -f "$src" ]]; then
            __wt_log_error "copyenv: source file missing: $src"
            fail=1
            continue
        fi
        if [[ -e "$dest" && "$force" != "1" ]]; then
            __wt_log_warn "copyenv: $dest already exists, skipping (use --force to overwrite)"
            continue
        fi
        if ! mkdir -p "$(dirname "$dest")"; then
            __wt_log_error "copyenv: could not create parent directory for: $dest"
            fail=1
            continue
        fi
        if cp -p "$src" "$dest"; then
            echo "copyenv: $rel -> $dest"
        else
            __wt_log_error "copyenv: failed to copy: $src -> $dest"
            fail=1
        fi
    done <<< "$files"
    return "$fail"
}

# Validate and write the repo's copyenv config (used by copyenv --configure).
# Usage: __wt_copyenv_configure <root> <source-dir> <rel-files>. <rel-files>
# is a newline-separated list; empty means "discover every file under the
# source dir" (find -type f, paths made relative, sorted for determinism).
# Named files must pass the same rules as the copy path (no absolute paths,
# no '..' segments, non-empty) AND exist under the source dir, so a fresh
# config is never born broken. Everything is validated BEFORE anything is
# written: a failing run leaves any existing config completely untouched.
# On success the previous copyenv config is fully replaced (no stale
# copyenv.file entries) and the resulting config is printed — paths only,
# never file contents.
__wt_copyenv_configure() {
    local root="$1"
    local src_dir="${2/#\~/$HOME}"
    local files="$3"
    if [[ ! -d "$src_dir" ]]; then
        __wt_log_error "copyenv: source directory does not exist: $src_dir"
        return 1
    fi
    # Store an absolute path so the config works from any worktree and cwd.
    local abs_dir
    if ! abs_dir=$(cd "$src_dir" 2>/dev/null && pwd); then
        __wt_log_error "copyenv: cannot resolve source directory: $src_dir"
        return 1
    fi
    src_dir="$abs_dir"
    local rel
    if [[ -n "$files" ]]; then
        while IFS= read -r rel; do
            case "$rel" in
                '')
                    __wt_log_error "copyenv: empty file path"
                    return 1
                    ;;
                /*)
                    __wt_log_error "copyenv: absolute paths are not allowed: $rel"
                    return 1
                    ;;
                ..|../*|*/../*|*/..)
                    __wt_log_error "copyenv: '..' segments are not allowed: $rel"
                    return 1
                    ;;
            esac
            if [[ ! -f "$src_dir/$rel" ]]; then
                __wt_log_error "copyenv: not a file under the source dir: $src_dir/$rel"
                return 1
            fi
        done <<< "$files"
    else
        files=$(cd "$src_dir" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
        if [[ -z "$files" ]]; then
            __wt_log_error "copyenv: no files found under: $src_dir"
            return 1
        fi
    fi
    # All inputs validated; now (re)write the config as a unit.
    if ! git --git-dir="$root/.bare" config --replace-all copyenv.source "$src_dir"; then
        __wt_log_error "copyenv: failed to write copyenv.source"
        return 1
    fi
    git --git-dir="$root/.bare" config --unset-all copyenv.file 2>/dev/null # tolerates the key not existing
    local file_list=""
    while IFS= read -r rel; do
        if ! git --git-dir="$root/.bare" config --add copyenv.file "$rel"; then
            __wt_log_error "copyenv: failed to write copyenv.file entry: $rel"
            return 1
        fi
        if [[ -z "$file_list" ]]; then
            file_list="$rel"
        else
            file_list="$file_list, $rel"
        fi
    done <<< "$files"
    echo "Configured:"
    echo "  source: $src_dir"
    echo "  files:  $file_list"
    echo "newtree now provisions new worktrees automatically; run copyenv to fill existing ones."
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
    # Provision configured env files into the new worktree (creation only;
    # the navigate-to-existing path above returns before reaching this).
    # Repos without copyenv configuration are untouched.
    if __wt_copyenv_source_dir "$root" >/dev/null; then
        if ! __wt_copyenv_run "$root" "$worktree_dir" 0 0; then
            __wt_log_error "copyenv failed; the worktree was kept. Fix the copyenv config or source files, then re-run: copyenv"
            return 1
        fi
    fi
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

# Copy the repo's configured env files into a worktree. Run from inside a
# worktree with no name (it provisions the one you are standing in), or name
# a sibling worktree. Configure once per repo, from any of its worktrees (the
# config lives in the shared .bare repo, so every worktree sees it):
#
#     copyenv --configure ~/env-files/myproject .env apps/api/.env
#     copyenv --configure ~/env-files/myproject    # every file under the dir
#
# Re-running --configure replaces the previous configuration. (Under the hood
# it stores a copyenv.source key plus multi-valued copyenv.file keys in
# <root>/.bare/config, scriptable with plain `git config` if you prefer.)
# newtree runs the copy automatically after creating a worktree when
# configured.
copyenv() {
    local force=0
    local list=0
    local configure=0
    local worktree_name=""
    local cfg_source=""
    local cfg_files=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                echo "Usage: copyenv [--force] [--list] [worktree-name]"
                echo "       copyenv --configure <source-dir> [rel-file ...]"
                echo "Copies the repo's configured env files into a worktree (the current one by default)."
                echo "  --force      overwrite files that already exist in the worktree"
                echo "  --list       show the configured mappings without copying"
                echo "  --configure  set (replace) the repo's copyenv config: the source dir plus"
                echo "               the named files, or every file under the dir if none are named"
                echo "Examples: copyenv feat-my-feature"
                echo "          copyenv --configure ~/env-files/myproject .env apps/api/.env"
                return 0
                ;;
            --force)
                force=1
                ;;
            --list)
                list=1
                ;;
            --configure)
                configure=1
                ;;
            -*)
                __wt_log_error "unknown option: $1"
                echo "Usage: copyenv [--force] [--list] [worktree-name]"
                echo "       copyenv --configure <source-dir> [rel-file ...]"
                return 1
                ;;
            *)
                if [[ "$configure" == "1" ]]; then
                    if [[ -z "$1" ]]; then
                        __wt_log_error "copyenv: empty path argument"
                        return 1
                    fi
                    if [[ -z "$cfg_source" ]]; then
                        cfg_source="$1"
                    else
                        cfg_files="$cfg_files$1"$'\n'
                    fi
                elif [[ -n "$worktree_name" ]]; then
                    echo "Usage: copyenv [--force] [--list] [worktree-name]"
                    return 1
                else
                    worktree_name="${1%/}"
                fi
                ;;
        esac
        shift
    done
    local root
    if [[ "$configure" == "1" ]]; then
        if [[ "$force" == "1" || "$list" == "1" || -n "$worktree_name" ]]; then
            __wt_log_error "--configure cannot be combined with --force, --list, or a worktree name"
            echo "Usage: copyenv --configure <source-dir> [rel-file ...]"
            return 1
        fi
        if [[ -z "$cfg_source" ]]; then
            echo "Usage: copyenv --configure <source-dir> [rel-file ...]"
            return 1
        fi
        root=$(__wt_find_root) || return 1
        __wt_copyenv_configure "$root" "$cfg_source" "${cfg_files%$'\n'}" || return 1
        return 0
    fi
    root=$(__wt_find_root) || return 1
    if [[ -z "$worktree_name" ]]; then
        # Top-level dir of the worktree the cwd is in; empty at the root
        # itself (the root's git dir is the bare repo, no working tree).
        local toplevel
        toplevel=$(git rev-parse --show-toplevel 2>/dev/null)
        if [[ -z "$toplevel" ]]; then
            echo "Usage: copyenv [--force] [--list] <worktree-directory-name>"
            echo "(from inside a worktree the name can be omitted to target that worktree)"
            return 1
        fi
        worktree_name=$(basename "$toplevel")
    fi
    local worktree_dir="$root/$worktree_name"
    if [[ ! -d "$worktree_dir" ]]; then
        __wt_log_error "worktree directory does not exist: $worktree_dir"
        return 1
    fi
    if ! __wt_copyenv_source_dir "$root" >/dev/null; then
        __wt_log_error "copyenv is not configured for this repo. Configure it with:"
        echo "  copyenv --configure <source-dir> [rel-file ...]"
        return 1
    fi
    __wt_copyenv_run "$root" "$worktree_dir" "$force" "$list"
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
