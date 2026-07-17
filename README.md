# git-helpers

Small, dependency-free git **worktree** helpers: shell functions (`newtree`,
`rmtree`, `cloneBareRepo`) for working with bare-clone worktree roots, plus
setup/teardown scripts that install them into your shell config.

These are plain git tooling — no editor, agent, or framework specifics.

## Contents

| File | What it is |
|---|---|
| `worktree-helpers.sh` | Sourceable shell functions `newtree` / `rmtree` / `cloneBareRepo`. |
| `setup.sh` | Installs a managed block in your shell config that sources the helpers. |
| `teardown.sh` | Removes the managed block again. |
| `setup-git-repo-with-trees.sh` | Standalone script that clones a repo as `<dir>/.bare` and wires up the worktree root (`cloneBareRepo` wraps this). |
| `worktree-helpers.test.sh` | Functional test suite (`bash worktree-helpers.test.sh`). |
| `lib/logging.sh` | Colored `print_*` helpers used by the scripts. |

## Dependencies

- **Requires:** git, bash (zsh also supported for the sourced functions). Nothing else.
- **Provides:** `newtree`, `rmtree`, `cloneBareRepo`, `setup.sh`, `teardown.sh`, `setup-git-repo-with-trees.sh`.
- **Consumes:** nothing. This is a base tool with no upstream dependencies.

## Install

```bash
~/github/git-helpers/setup.sh
```

This writes a managed `# BEGIN GIT-HELPERS ... # END GIT-HELPERS` block into
your shell config (`~/.zshrc` if your login shell is zsh, else `~/.bashrc`;
pass a file path as the first argument to override). The block just sources
`worktree-helpers.sh`, so pulling updates to this repo takes effect in new
shells without re-running setup. Re-running `setup.sh` is idempotent.

To uninstall:

```bash
~/github/git-helpers/teardown.sh
```

Manual install works too, if you prefer:

```bash
echo 'source ~/github/git-helpers/worktree-helpers.sh' >> ~/.bashrc
```

## Usage

### 1. Turn a repo into a worktree root (once per repo)

```bash
cloneBareRepo ~/github/myproject git@github.com:myorg/myproject.git
```

This creates `~/github/myproject/` containing a bare clone at `.bare/` and a
`.git` file pointing at it, then leaves your shell inside it. That directory
is your **worktree root**.

(The same thing without the shell functions installed:
`~/github/git-helpers/setup-git-repo-with-trees.sh <dir> <repo-url>` —
identical behavior, except a script can't `cd` you into the result.)

### 2. Create a worktree

Run from the worktree root **or from inside any of its worktrees**:

```bash
newtree feat/my-feature
```

`newtree`:

- Checks out an existing `origin/<branch>` if it exists (setting upstream).
- Falls back to a slash/dash match (e.g. `user-feature` → `user/feature`).
- Otherwise creates a new branch from the remote's default branch (resolved
  from `origin/HEAD`, falling back to `origin/master`).
- Creates the worktree directly under the root, as a sibling of the other
  worktrees, with slashes replaced by dashes (`feat/my-feature` →
  `feat-my-feature/`), and `cd`s you into it.

### 3. Remove a worktree

From the worktree root (or any sibling worktree), by name:

```bash
rmtree feat-my-feature
```

Or from inside the worktree itself, with no argument — it removes the
worktree you're standing in and leaves your shell at the root:

```bash
cd ~/github/myproject/feat-my-feature
rmtree
```

Extra flags are passed through to `git worktree remove` (e.g. `rmtree
feat-my-feature --force`, or just `rmtree --force` from inside a dirty
worktree). If removal is refused (e.g. dirty worktree), your shell stays
where it was.

## Notes

- **`newtree`/`rmtree` work from the worktree root or from inside any of its
  worktrees.** They locate the root via the repo's common git dir (the
  `.bare/` directory), and error out anywhere else.
- **New branches are created from the remote's default branch.** `newtree`
  resolves it from `refs/remotes/origin/HEAD` (running `git remote set-head
  origin --auto` once to populate it if needed), so `main`, `master`, or any
  other default works automatically. If it cannot be resolved (e.g. offline
  with no cached value), it falls back to `origin/master` with a warning.
