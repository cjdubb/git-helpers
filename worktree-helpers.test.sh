#!/bin/bash
# Functional tests for worktree-helpers.sh, setup.sh, and teardown.sh.
# Run: bash worktree-helpers.test.sh   (exits non-zero on failure)
#
# Everything runs against fixtures under a temp dir: a local bare "origin"
# repo (path-based remote, so no network) and a worktree root created by
# setup-git-repo-with-trees.sh. newtree/rmtree/cloneBareRepo cd around, so
# each scenario runs in a subshell and asserts via numbered exit codes.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMPROOT=$(mktemp -d)
trap 'rm -rf "$TMPROOT"' EXIT

FAILED=0
check_rc() { # label rc (0 = pass; anything else is the failing assertion number)
    if [[ "$2" == "0" ]]; then
        echo "PASS  $1"
    else
        echo "FAIL  $1 -> assertion $2"; FAILED=1
    fi
}

# --- Fixture: local origin with default branch main and one extra branch ----
ORIGIN="$TMPROOT/origin.git"
git init --bare -b main "$ORIGIN" >/dev/null
SEED="$TMPROOT/seed"
git init -q -b main "$SEED"
git -C "$SEED" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$SEED" branch feat/existing
git -C "$SEED" remote add origin "$ORIGIN"
git -C "$SEED" push -q origin main feat/existing

ROOT="$TMPROOT/trees"
"$REPO_DIR/setup-git-repo-with-trees.sh" "$ROOT" "$ORIGIN" >/dev/null 2>&1

# --- newtree -----------------------------------------------------------------

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    newtree feat/one >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT/feat-one" ]] || exit 2
    [[ "$(git branch --show-current)" == "feat/one" ]] || exit 3
)
check_rc "newtree from root creates worktree, branch, and cds into it" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-one" || exit 9
    newtree feat/two >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT/feat-two" ]] || exit 2
    [[ "$(git branch --show-current)" == "feat/two" ]] || exit 3
)
check_rc "newtree from inside another worktree creates a sibling under the root" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    newtree feat/existing >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT/feat-existing" ]] || exit 2
    [[ "$(git rev-parse --abbrev-ref '@{upstream}' 2>/dev/null)" == "origin/feat/existing" ]] || exit 3
)
check_rc "newtree checks out an existing remote branch with upstream set" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-one" || exit 9
    newtree feat/two >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT/feat-two" ]] || exit 2
)
check_rc "newtree navigates to an already-existing worktree (from a sibling)" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    mkdir -p "$TMPROOT/elsewhere"
    cd "$TMPROOT/elsewhere" || exit 9
    newtree feat/nope >/dev/null 2>&1 && exit 1
    [[ "$PWD" == "$TMPROOT/elsewhere" ]] || exit 2
)
check_rc "newtree errors outside a worktree root" $?

# --- newtree default-branch resolution ---------------------------------------
# Dedicated fixture: origin2's default branch is main, plus a master branch
# left at an older commit, so assertions can tell exactly which start point a
# new branch came from. Each root below gets refs/remotes/origin/HEAD cleared
# and its remote URL broken (simulating offline with no cached remote HEAD),
# so resolution has to go past the cached-symref and set-head steps.

ORIGIN2="$TMPROOT/origin2.git"
git init --bare -b main "$ORIGIN2" >/dev/null
SEED2="$TMPROOT/seed2"
git init -q -b main "$SEED2"
git -C "$SEED2" -c user.email=t@t -c user.name=t commit -q --allow-empty -m first
git -C "$SEED2" branch master
git -C "$SEED2" -c user.email=t@t -c user.name=t commit -q --allow-empty -m second
git -C "$SEED2" remote add origin "$ORIGIN2"
git -C "$SEED2" push -q origin main master
MAIN_TIP=$(git --git-dir="$ORIGIN2" rev-parse main)
MASTER_TIP=$(git --git-dir="$ORIGIN2" rev-parse master)

OFFLINE_ROOT="$TMPROOT/trees-offline"
FALLBACK_ROOT="$TMPROOT/trees-fallback"
for r in "$OFFLINE_ROOT" "$FALLBACK_ROOT"; do
    "$REPO_DIR/setup-git-repo-with-trees.sh" "$r" "$ORIGIN2" >/dev/null 2>&1
    git --git-dir="$r/.bare" symbolic-ref --delete refs/remotes/origin/HEAD 2>/dev/null # tolerates it not existing
    git --git-dir="$r/.bare" remote set-url origin "$TMPROOT/no-such-origin.git"
done

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$OFFLINE_ROOT" || exit 9
    newtree feat/offline >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$OFFLINE_ROOT/feat-offline" ]] || exit 2
    [[ "$(git branch --show-current)" == "feat/offline" ]] || exit 3
    [[ "$(git rev-parse HEAD)" == "$MAIN_TIP" ]] || exit 4
)
check_rc "newtree offline with no origin/HEAD branches from the repo's own default branch" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    git --git-dir="$OFFLINE_ROOT/.bare" update-ref -d refs/remotes/origin/main || exit 9
    git --git-dir="$OFFLINE_ROOT/.bare" update-ref -d refs/remotes/origin/master || exit 9
    cd "$OFFLINE_ROOT" || exit 9
    newtree feat/offline-local >/dev/null 2>&1 || exit 1
    [[ "$(git branch --show-current)" == "feat/offline-local" ]] || exit 2
    [[ "$(git rev-parse HEAD)" == "$MAIN_TIP" ]] || exit 3
)
check_rc "newtree offline without remote-tracking refs branches from the local default branch" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    git --git-dir="$FALLBACK_ROOT/.bare" update-ref --no-deref HEAD "$MAIN_TIP" || exit 9
    cd "$FALLBACK_ROOT" || exit 9
    newtree feat/fallback >/dev/null 2>&1 || exit 1
    [[ "$(git rev-parse HEAD)" == "$MASTER_TIP" ]] || exit 2
)
check_rc "newtree offline with a detached bare HEAD still falls back to origin/master" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    git --git-dir="$FALLBACK_ROOT/.bare" symbolic-ref HEAD refs/heads/unborn || exit 9
    cd "$FALLBACK_ROOT" || exit 9
    newtree feat/fallback-unborn >/dev/null 2>&1 || exit 1
    [[ "$(git rev-parse HEAD)" == "$MASTER_TIP" ]] || exit 2
)
check_rc "newtree offline with an unborn bare HEAD still falls back to origin/master" $?

# --- rmtree ------------------------------------------------------------------

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    rmtree feat-two >/dev/null 2>&1 || exit 1
    [[ ! -d "$ROOT/feat-two" ]] || exit 2
)
check_rc "rmtree by name from root removes the worktree" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-one" || exit 9
    rmtree >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT" ]] || exit 2
    [[ ! -d "$ROOT/feat-one" ]] || exit 3
)
check_rc "rmtree with no args from inside a worktree removes it, shell ends at root" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    newtree feat/three >/dev/null 2>&1 || exit 9
    rmtree feat-three >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT" ]] || exit 2
    [[ ! -d "$ROOT/feat-three" ]] || exit 3
)
check_rc "rmtree with own name from inside the worktree removes it, shell ends at root" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    newtree feat/dirty >/dev/null 2>&1 || exit 9
    touch junk
    rmtree >/dev/null 2>&1 && exit 1
    [[ "$PWD" == "$ROOT/feat-dirty" ]] || exit 2
    rmtree --force >/dev/null 2>&1 || exit 3
    [[ "$PWD" == "$ROOT" ]] || exit 4
    [[ ! -d "$ROOT/feat-dirty" ]] || exit 5
)
check_rc "rmtree refuses a dirty worktree (shell stays put), then flags-only --force removes it" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    rmtree >/dev/null 2>&1 && exit 1
    exit 0
)
check_rc "rmtree with no args at the root is a usage error" $?

# --- cloneBareRepo -----------------------------------------------------------

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$TMPROOT" || exit 9
    cloneBareRepo "$TMPROOT/trees2" "$ORIGIN" >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$TMPROOT/trees2" ]] || exit 2
    [[ -d .bare && -f .git ]] || exit 3
)
check_rc "cloneBareRepo creates a worktree root and cds into it" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$TMPROOT/trees2" || exit 9
    newtree feat/in-clone >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$TMPROOT/trees2/feat-in-clone" ]] || exit 2
)
check_rc "newtree works in a cloneBareRepo-created root" $?

# --- copyenv -------------------------------------------------------------------
# Config lives in the fixture's .bare; set it here and remove the section
# between scenarios so each one starts from a known state.

cfg() { git --git-dir="$ROOT/.bare" config "$@"; }
ENVSRC="$TMPROOT/env files" # space in the dir name on purpose
mkdir -p "$ENVSRC/apps/api"
echo "SECRET=one" > "$ENVSRC/.env"
echo "SECRET=two" > "$ENVSRC/apps/api/.env"
echo "SECRET=three" > "$ENVSRC/local settings.env"

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --help >/dev/null 2>&1 || exit 1
    copyenv --help 2>&1 | grep -qF -- "--configure" || exit 2
    copyenv --bogus >/dev/null 2>&1 && exit 3
    exit 0
)
check_rc "copyenv --help returns 0 and documents --configure; unknown option is a usage error" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    out=$(copyenv 2>&1) && exit 1
    echo "$out" | grep -qF "copyenv --configure" || exit 2
)
check_rc "copyenv on an unconfigured repo errors with a --configure hint" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    out=$(newtree feat/env-off 2>&1) || exit 1
    echo "$out" | grep -qi "copyenv" && exit 2
    [[ -d "$ROOT/feat-env-off" ]] || exit 3
    [[ ! -e "$ROOT/feat-env-off/.env" ]] || exit 4
    exit 0
)
check_rc "newtree on an unconfigured repo is unchanged (no copyenv output or files)" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    copyenv >/dev/null 2>&1 && exit 1
    copyenv no-such-tree >/dev/null 2>&1 && exit 2
    exit 0
)
check_rc "copyenv at the root with no name, or naming a missing worktree, errors" $?

cfg copyenv.source "$ENVSRC"
(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv >/dev/null 2>&1 && exit 1
    exit 0
)
check_rc "copyenv with a source dir but zero copyenv.file entries errors" $?

cfg --add copyenv.file ".env"
cfg --add copyenv.file "apps/api/.env"
cfg --add copyenv.file "local settings.env"

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    newtree feat/env-auto >/dev/null 2>&1 || exit 1
    [[ "$PWD" == "$ROOT/feat-env-auto" ]] || exit 2
    [[ "$(cat "$ROOT/feat-env-auto/.env")" == "SECRET=one" ]] || exit 3
    [[ "$(cat "$ROOT/feat-env-auto/apps/api/.env")" == "SECRET=two" ]] || exit 4
    [[ "$(cat "$ROOT/feat-env-auto/local settings.env")" == "SECRET=three" ]] || exit 5
)
check_rc "newtree with copyenv configured provisions env files (nested path, spaces)" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-env-auto" || exit 9
    echo "LOCAL=edit" > .env
    copyenv >/dev/null 2>&1 || exit 1
    [[ "$(cat .env)" == "LOCAL=edit" ]] || exit 2
)
check_rc "copyenv skips existing dest files (rc 0, local edits intact)" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-env-auto" || exit 9
    copyenv --force >/dev/null 2>&1 || exit 1
    [[ "$(cat .env)" == "SECRET=one" ]] || exit 2
)
check_rc "copyenv --force overwrites existing dest files" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-env-off" || exit 9
    out=$(copyenv --list 2>&1) || exit 1
    echo "$out" | grep -qF "$ENVSRC" || exit 2
    echo "$out" | grep -qF "[exists]" || exit 3
    echo "$out" | grep -q "SECRET" && exit 4 # never print file contents
    [[ ! -e "$ROOT/feat-env-off/.env" ]] || exit 5 # copies nothing
    exit 0
)
check_rc "copyenv --list shows source and mappings without copying or leaking contents" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv feat-env-off >/dev/null 2>&1 || exit 1
    [[ "$(cat "$ROOT/feat-env-off/.env")" == "SECRET=one" ]] || exit 2
    [[ -f "$ROOT/feat-env-off/apps/api/.env" ]] || exit 3
)
check_rc "copyenv <name> provisions a sibling worktree from another worktree" $?

cfg --remove-section copyenv

cfg copyenv.source "$ENVSRC"
cfg --add copyenv.file "does-not-exist.env"
cfg --add copyenv.file ".env"
(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT" || exit 9
    newtree feat/env-broken >/dev/null 2>&1 && exit 1
    [[ -d "$ROOT/feat-env-broken" ]] || exit 2
    [[ "$PWD" == "$ROOT/feat-env-broken" ]] || exit 3
    [[ "$(cat "$ROOT/feat-env-broken/.env")" == "SECRET=one" ]] || exit 4 # later entries still copied
)
check_rc "newtree with a missing source file fails but keeps the worktree (and copies the rest)" $?
cfg --remove-section copyenv

cfg copyenv.source "$ENVSRC"
cfg --add copyenv.file "../escape.env"
cfg --add copyenv.file "$TMPROOT/abs.env"
echo "SECRET=escape" > "$TMPROOT/escape.env" # source exists; validation must reject anyway
(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-env-off" || exit 9
    copyenv --force >/dev/null 2>&1 && exit 1
    [[ ! -e "$ROOT/escape.env" ]] || exit 2 # nothing written outside the tree
    [[ ! -e "$TMPROOT/abs.env" ]] || exit 3
    exit 0
)
check_rc "copyenv rejects '..' and absolute rel paths (rc 1, nothing escapes the tree)" $?
cfg --remove-section copyenv

# --- copyenv --configure -------------------------------------------------------

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    out=$(copyenv --configure "$ENVSRC" .env apps/api/.env 2>&1) || exit 1
    echo "$out" | grep -qF "Configured:" || exit 2
    echo "$out" | grep -q "SECRET" && exit 3 # never print file contents
    [[ "$(cfg --get copyenv.source)" == "$ENVSRC" ]] || exit 4
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 5
    cd "$ROOT" || exit 9
    newtree feat/env-cfg >/dev/null 2>&1 || exit 6
    [[ "$(cat "$ROOT/feat-env-cfg/.env")" == "SECRET=one" ]] || exit 7
    [[ "$(cat "$ROOT/feat-env-cfg/apps/api/.env")" == "SECRET=two" ]] || exit 8
)
check_rc "copyenv --configure with named files writes config; newtree then provisions" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" >/dev/null 2>&1 || exit 1
    [[ "$(cfg --get copyenv.source)" == "$ENVSRC" ]] || exit 2
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env 'local settings.env')" ]] || exit 3
)
check_rc "copyenv --configure with no files discovers all files (nested, spaces), sorted" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" >/dev/null 2>&1 || exit 1
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 2
    [[ "$(cfg --get-all copyenv.source)" == "$ENVSRC" ]] || exit 3 # single value, not duplicated
    [[ "$(cfg --get-all copyenv.file)" == ".env" ]] || exit 4      # old entries gone, no duplicates
)
check_rc "re-running copyenv --configure fully replaces the previous config" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$TMPROOT/no-such-dir" >/dev/null 2>&1 && exit 1
    mkdir -p "$TMPROOT/empty-src"
    copyenv --configure "$TMPROOT/empty-src" >/dev/null 2>&1 && exit 2 # zero files discovered
    cfg --get copyenv.source >/dev/null 2>&1 && exit 3 # nothing was written
    exit 0
)
check_rc "copyenv --configure errors on a missing or empty source dir, writes nothing" $?

cfg copyenv.source "$TMPROOT/previous-src"
cfg --add copyenv.file "previous.env"
(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env no-such.env >/dev/null 2>&1 && exit 1
    [[ "$(cfg --get copyenv.source)" == "$TMPROOT/previous-src" ]] || exit 2
    [[ "$(cfg --get-all copyenv.file)" == "previous.env" ]] || exit 3
    exit 0
)
check_rc "copyenv --configure with a missing named file errors, existing config untouched" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" "../escape.env" >/dev/null 2>&1 && exit 1 # source exists; reject anyway
    copyenv --configure "$ENVSRC" "$TMPROOT/abs.env" >/dev/null 2>&1 && exit 2
    cfg --get copyenv.source >/dev/null 2>&1 && exit 3 # nothing was written
    exit 0
)
check_rc "copyenv --configure rejects '..' and absolute file paths, writes nothing" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure --force "$ENVSRC" >/dev/null 2>&1 && exit 1
    copyenv --force --configure "$ENVSRC" >/dev/null 2>&1 && exit 2
    copyenv --configure --list "$ENVSRC" >/dev/null 2>&1 && exit 3
    copyenv feat-env-off --configure "$ENVSRC" >/dev/null 2>&1 && exit 4
    copyenv --configure >/dev/null 2>&1 && exit 5 # source dir is required
    cfg --get copyenv.source >/dev/null 2>&1 && exit 6
    exit 0
)
check_rc "copyenv --configure excludes --force/--list/worktree name; missing source dir is a usage error" $?

# --- copyenv --add-file / --remove-file / --set-source -------------------------
# The granular mutators amend an existing config in place instead of restating
# it. Shared invariant with --configure: validate everything first, so a
# rejected call leaves the previous config byte-for-byte intact.

cfg --remove-section copyenv 2>/dev/null
(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 1
    out=$(copyenv --add-file "apps/api/.env" 2>&1) || exit 2
    echo "$out" | grep -q "SECRET" && exit 3 # never print file contents
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 4
    [[ "$(cfg --get copyenv.source)" == "$ENVSRC" ]] || exit 5 # source untouched
)
check_rc "copyenv --add-file appends to the existing config, leaving source and prior entries intact" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 1
    copyenv --add-file "apps/api/.env" "local settings.env" >/dev/null 2>&1 || exit 2
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env 'local settings.env')" ]] || exit 3
)
check_rc "copyenv --add-file takes several paths at once (including one with spaces)" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 1
    copyenv --add-file .env >/dev/null 2>&1 || exit 2          # already configured: no-op, rc 0
    [[ "$(cfg --get-all copyenv.file)" == ".env" ]] || exit 3  # not duplicated
    copyenv --add-file "apps/api/.env" "apps/api/.env" >/dev/null 2>&1 || exit 4 # dupe within one call
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 5
)
check_rc "copyenv --add-file is idempotent — re-adding never duplicates an entry" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 1
    copyenv --add-file "no-such.env" >/dev/null 2>&1 && exit 2   # not under the source dir
    copyenv --add-file "../escape.env" >/dev/null 2>&1 && exit 3
    copyenv --add-file "$TMPROOT/abs.env" >/dev/null 2>&1 && exit 4
    copyenv --add-file .env no-such.env >/dev/null 2>&1 && exit 5 # one bad path fails the batch
    [[ "$(cfg --get-all copyenv.file)" == ".env" ]] || exit 6     # config untouched throughout
    exit 0
)
check_rc "copyenv --add-file rejects missing, '..' and absolute paths; a bad batch writes nothing" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    out=$(copyenv --add-file .env 2>&1) && exit 1 # no config to grow
    echo "$out" | grep -qF "copyenv --configure" || exit 2
    cfg --get copyenv.source >/dev/null 2>&1 && exit 3 # nothing written
    out=$(copyenv --set-source "$ENVSRC" 2>&1) && exit 4
    echo "$out" | grep -qF "copyenv --configure" || exit 5
    cfg --get copyenv.source >/dev/null 2>&1 && exit 6
    exit 0
)
check_rc "copyenv --add-file/--set-source on an unconfigured repo error with a --configure hint" $?

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env "apps/api/.env" >/dev/null 2>&1 || exit 1
    copyenv --remove-file "apps/api/.env" >/dev/null 2>&1 || exit 2
    [[ "$(cfg --get-all copyenv.file)" == ".env" ]] || exit 3
    [[ "$(cfg --get copyenv.source)" == "$ENVSRC" ]] || exit 4 # source survives
)
check_rc "copyenv --remove-file drops just the named entry" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env "apps/api/.env" >/dev/null 2>&1 || exit 1
    copyenv --remove-file "never-configured.env" >/dev/null 2>&1 && exit 2 # typo must not no-op
    copyenv --remove-file .env "never-configured.env" >/dev/null 2>&1 && exit 3
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 4
    exit 0
)
check_rc "copyenv --remove-file rejects an entry that was never configured, writes nothing" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env "apps/api/.env" >/dev/null 2>&1 || exit 1
    out=$(copyenv --remove-file .env "apps/api/.env" 2>&1) && exit 2 # would empty the list
    echo "$out" | grep -qF -- "--configure" || exit 3               # points at the way out
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 4
    copyenv --remove-file .env >/dev/null 2>&1 || exit 5
    copyenv --remove-file "apps/api/.env" >/dev/null 2>&1 && exit 6 # last one standing
    [[ "$(cfg --get-all copyenv.file)" == "apps/api/.env" ]] || exit 7
    exit 0
)
check_rc "copyenv --remove-file refuses to remove the last entry (no source-with-no-files state)" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    ALT="$TMPROOT/env-alt"
    mkdir -p "$ALT/apps/api"
    echo "SECRET=alt-one" > "$ALT/.env"
    echo "SECRET=alt-two" > "$ALT/apps/api/.env"
    copyenv --configure "$ENVSRC" .env "apps/api/.env" >/dev/null 2>&1 || exit 1
    copyenv --set-source "$ALT" >/dev/null 2>&1 || exit 2
    [[ "$(cfg --get copyenv.source)" == "$ALT" ]] || exit 3
    [[ "$(cfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 4 # list kept
    cd "$ROOT" || exit 9
    newtree feat/env-alt >/dev/null 2>&1 || exit 5
    [[ "$(cat "$ROOT/feat-env-alt/.env")" == "SECRET=alt-one" ]] || exit 6 # copies from the new dir
)
check_rc "copyenv --set-source repoints the config, keeps the file list, and newtree follows it" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    PARTIAL="$TMPROOT/env-partial"
    mkdir -p "$PARTIAL"
    echo "SECRET=only-one" > "$PARTIAL/.env" # lacks apps/api/.env
    copyenv --configure "$ENVSRC" .env "apps/api/.env" >/dev/null 2>&1 || exit 1
    copyenv --set-source "$PARTIAL" >/dev/null 2>&1 && exit 2 # would strand a configured file
    copyenv --set-source "$TMPROOT/no-such-dir" >/dev/null 2>&1 && exit 3
    [[ "$(cfg --get copyenv.source)" == "$ENVSRC" ]] || exit 4 # untouched
    exit 0
)
check_rc "copyenv --set-source refuses a dir missing a configured file, or a missing dir" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 1
    copyenv --add-file --remove-file .env >/dev/null 2>&1 && exit 2 # two modes at once
    copyenv --configure --set-source "$ENVSRC" >/dev/null 2>&1 && exit 3
    copyenv --add-file --force .env >/dev/null 2>&1 && exit 4
    copyenv --add-file --list .env >/dev/null 2>&1 && exit 5
    copyenv --add-file >/dev/null 2>&1 && exit 6            # no paths given
    copyenv --remove-file >/dev/null 2>&1 && exit 7
    copyenv --set-source >/dev/null 2>&1 && exit 8          # no dir given
    copyenv --set-source "$ENVSRC" "$TMPROOT" >/dev/null 2>&1 && exit 9  # two dirs
    [[ "$(cfg --get-all copyenv.file)" == ".env" ]] || exit 10
    exit 0
)
check_rc "copyenv config modes are mutually exclusive and reject --force/--list and bad arity" $?
cfg --remove-section copyenv

(
    source "$REPO_DIR/worktree-helpers.sh"
    cd "$ROOT/feat-existing" || exit 9
    copyenv --help 2>&1 | grep -qF -- "--add-file" || exit 1
    copyenv --help 2>&1 | grep -qF -- "--remove-file" || exit 2
    copyenv --help 2>&1 | grep -qF -- "--set-source" || exit 3
    exit 0
)
check_rc "copyenv --help documents the granular config flags" $?

# The config subcommands touch the shared .bare config, not a working tree, so
# they work at the root — including before any worktree exists, which is the
# only place you can stand right after cloneBareRepo. The copy path still needs
# a worktree (covered above), so these two differ on purpose.
(
    source "$REPO_DIR/worktree-helpers.sh"
    FRESH="$TMPROOT/trees-fresh"
    "$REPO_DIR/setup-git-repo-with-trees.sh" "$FRESH" "$ORIGIN" >/dev/null 2>&1 || exit 1
    fcfg() { git --git-dir="$FRESH/.bare" config "$@"; }
    cd "$FRESH" || exit 9
    copyenv --configure "$ENVSRC" .env >/dev/null 2>&1 || exit 2   # no worktree exists yet
    copyenv --add-file "apps/api/.env" >/dev/null 2>&1 || exit 3
    copyenv --list >/dev/null 2>&1 && exit 4  # the copy path still needs a worktree
    [[ "$(fcfg --get-all copyenv.file)" == "$(printf '%s\n' .env apps/api/.env)" ]] || exit 5
    newtree feat/from-root >/dev/null 2>&1 || exit 6               # first worktree is already provisioned
    [[ "$(cat "$FRESH/feat-from-root/.env")" == "SECRET=one" ]] || exit 7
    [[ "$(cat "$FRESH/feat-from-root/apps/api/.env")" == "SECRET=two" ]] || exit 8
    exit 0
)
check_rc "copyenv config subcommands work at the root, before any worktree exists" $?

# --- setup-git-repo-with-trees.sh shallow recovery -----------------------------
# A shallow bare repo breaks git blame/bisect. The initial clone is full-depth,
# but external tools can convert it back to shallow; re-running setup recovers.

(
    SHALLOW_ROOT="$TMPROOT/trees-shallow"
    "$REPO_DIR/setup-git-repo-with-trees.sh" "$SHALLOW_ROOT" "$ORIGIN" >/dev/null 2>&1 || exit 1
    [[ ! -f "$SHALLOW_ROOT/.bare/shallow" ]] || exit 2 # full-depth clone to start
    git --git-dir="$SHALLOW_ROOT/.bare" fetch --depth=1 origin >/dev/null 2>&1 || exit 3
    [[ -f "$SHALLOW_ROOT/.bare/shallow" ]] || exit 4 # now shallow
    "$REPO_DIR/setup-git-repo-with-trees.sh" "$SHALLOW_ROOT" "$ORIGIN" >/dev/null 2>&1 || exit 5
    [[ ! -f "$SHALLOW_ROOT/.bare/shallow" ]] || exit 6 # re-run unshallowed it
)
check_rc "setup re-run unshallows a shallow bare repo" $?

# --- setup.sh / teardown.sh ----------------------------------------------------

RC="$TMPROOT/rc"
echo "# user content stays" > "$RC"

(
    "$REPO_DIR/setup.sh" "$RC" >/dev/null 2>&1 || exit 1
    grep -qxF "# BEGIN GIT-HELPERS" "$RC" || exit 2
    grep -qF "worktree-helpers.sh" "$RC" || exit 3
    grep -qxF "# user content stays" "$RC" || exit 4
)
check_rc "setup.sh installs the managed block, preserving existing content" $?

(
    source "$RC" 2>/dev/null
    declare -F newtree >/dev/null || exit 1
    declare -F rmtree >/dev/null || exit 2
    declare -F cloneBareRepo >/dev/null || exit 3
)
check_rc "sourcing the installed config defines newtree, rmtree, cloneBareRepo" $?

(
    "$REPO_DIR/setup.sh" "$RC" >/dev/null 2>&1 || exit 1
    [[ "$(grep -cxF '# BEGIN GIT-HELPERS' "$RC")" == "1" ]] || exit 2
)
check_rc "re-running setup.sh is idempotent (one block)" $?

(
    "$REPO_DIR/teardown.sh" "$RC" >/dev/null 2>&1 || exit 1
    grep -qxF "# BEGIN GIT-HELPERS" "$RC" && exit 2
    grep -qxF "# user content stays" "$RC" || exit 3
)
check_rc "teardown.sh removes the block, preserving other content" $?

(
    "$REPO_DIR/teardown.sh" "$RC" >/dev/null 2>&1 || exit 1
    exit 0
)
check_rc "teardown.sh with no block present exits cleanly" $?

# ------------------------------------------------------------------------------

if [[ "$FAILED" == "1" ]]; then
    echo "FAILURES"
    exit 1
fi
echo "ALL TESTS PASSED"
