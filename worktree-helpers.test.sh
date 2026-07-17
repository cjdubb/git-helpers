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
