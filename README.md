# git-helpers

Small, dependency-free git **worktree** helpers: shell functions (`newtree`,
`rmtree`, `copyenv`, `cloneBareRepo`) for working with bare-clone worktree
roots, plus setup/teardown scripts that install them into your shell config.

These are plain git tooling — no editor, agent, or framework specifics.

## Contents

| File | What it is |
|---|---|
| `worktree-helpers.sh` | Sourceable shell functions `newtree` / `rmtree` / `copyenv` / `cloneBareRepo`. |
| `setup.sh` | Installs a managed block in your shell config that sources the helpers. |
| `teardown.sh` | Removes the managed block again. |
| `setup-git-repo-with-trees.sh` | Standalone script that clones a repo as `<dir>/.bare` and wires up the worktree root (`cloneBareRepo` wraps this). |
| `worktree-helpers.test.sh` | Functional test suite (`bash worktree-helpers.test.sh`). |
| `lib/logging.sh` | Colored `print_*` helpers used by the scripts. |

## Dependencies

- **Requires:** git, bash (zsh also supported for the sourced functions). Nothing else.
- **Provides:** `newtree`, `rmtree`, `copyenv`, `cloneBareRepo`, `setup.sh`, `teardown.sh`, `setup-git-repo-with-trees.sh`.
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
  from `origin/HEAD`, then the bare clone's own `HEAD`, falling back to
  `origin/master`).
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

### 4. Copy env files into worktrees (optional)

New worktrees start without untracked files like `.env`. `copyenv` copies a
per-repository set of env files into a worktree. Configure it once per repo,
from inside any of its worktrees — the config lives in the shared `.bare`
repo, so every worktree sees it:

```bash
copyenv --configure ~/env-files/myproject .env apps/api/.env  # these files
copyenv --configure ~/env-files/myproject                     # every file under the dir
```

The first argument is the directory holding the source files; each file is a
path relative to **both** the source dir and the worktree: `<source>/<rel>`
is copied to `<worktree>/<rel>`. With no files named, every file found under
the source dir is used. Named files must exist under the source dir, and
nothing is written unless everything validates — a fresh config is never born
broken. Re-running `--configure` replaces the previous configuration. There
are no renames; parent directories are created as needed and file permissions
are preserved (`cp -p`).

(Under the hood, `--configure` stores a `copyenv.source` key and multi-valued
`copyenv.file` keys in the shared repo config — scriptable with plain
`git config` if you need it.)

```bash
copyenv                    # provision the worktree you are standing in
copyenv feat-my-feature    # provision a sibling worktree by name
copyenv --list             # show the mappings and whether each source exists
copyenv --force            # overwrite files that already exist in the worktree
```

Files that already exist in the worktree are skipped with a warning, so
re-runs are idempotent and never clobber local edits; pass `--force` to
overwrite them.

**`newtree` runs `copyenv` automatically** after creating a worktree. With no
`copyenv.source` configured, nothing changes — `newtree` behaves exactly as
before. When it is configured, a failed copy (missing source dir or file, bad
config) makes `newtree` return non-zero; the worktree is kept and your shell
stays inside it, so you can fix the config or source files and re-run
`copyenv`.

> **Note:** env files are secrets. Make sure the destination paths are
> ignored by the target project's `.gitignore` — `copyenv` puts the files in
> the worktree but cannot stop git from tracking them there.

## Notes

- **`newtree`/`rmtree` work from the worktree root or from inside any of its
  worktrees.** They locate the root via the repo's common git dir (the
  `.bare/` directory), and error out anywhere else.
- **New branches are created from the remote's default branch.** `newtree`
  resolves it from `refs/remotes/origin/HEAD` (running `git remote set-head
  origin --auto` once to populate it if needed), so `main`, `master`, or any
  other default works automatically. If it cannot be resolved (e.g. offline
  with no cached value), it uses the bare repo's own `HEAD` (recorded at
  clone time), and only if that is detached or unborn falls back to
  `origin/master` with a warning.
