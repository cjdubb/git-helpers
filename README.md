# git-helpers

Small, dependency-free git **worktree** helpers: a setup script that turns a
repo into a bare-clone worktree root, plus two shell functions (`newtree`,
`rmtree`) for creating and removing worktrees from that root.

These are plain git tooling — no editor, agent, or framework specifics.

## Contents

| File | What it is |
|---|---|
| `setup-git-repo-with-trees.sh` | One-time setup: clones a repo as `<dir>/.bare` and wires up the worktree root. |
| `worktree-helpers.sh` | Sourceable shell functions `newtree` / `rmtree`. |
| `lib/logging.sh` | Colored `print_*` helpers used by the setup script. |

## Dependencies

- **Requires:** git, bash. Nothing else.
- **Provides:** `newtree`, `rmtree`, `setup-git-repo-with-trees.sh`.
- **Consumes:** nothing. This is a base tool with no upstream dependencies.

## Install

Source the helpers from your shell config (`~/.bashrc`, `~/.zshrc`, …):

```bash
echo 'source ~/github/git-helpers/worktree-helpers.sh' >> ~/.bashrc
```

The setup script is run directly, so no install step is needed for it.

## Usage

### 1. Turn a repo into a worktree root (once per repo)

```bash
~/github/git-helpers/setup-git-repo-with-trees.sh ~/github/myproject git@github.com:myorg/myproject.git
```

This creates `~/github/myproject/` containing a bare clone at `.bare/` and a
`.git` file pointing at it. That directory is your **worktree root**.

### 2. Create a worktree

Run from the worktree root (the directory containing `.bare/`):

```bash
cd ~/github/myproject
newtree feat/my-feature
```

`newtree`:

- Checks out an existing `origin/<branch>` if it exists (setting upstream).
- Falls back to a slash/dash match (e.g. `user-feature` → `user/feature`).
- Otherwise creates a new branch from `origin/master`.
- `cd`s you into the new worktree, created as a sibling directory with slashes
  replaced by dashes (`feat/my-feature` → `feat-my-feature/`).

### 3. Remove a worktree

Also run from the worktree root:

```bash
cd ~/github/myproject
rmtree feat-my-feature
```

Extra flags are passed through to `git worktree remove` (e.g. `rmtree feat-my-feature --force`).

## Notes

- **`newtree`/`rmtree` must be run from the worktree root** (the dir containing
  `.bare/`). They error out otherwise.
- **New branches are created from `origin/master`.** If your repo's default
  branch is `main` (or anything else), change the `origin/master` reference near
  the end of `newtree` in `worktree-helpers.sh`.
