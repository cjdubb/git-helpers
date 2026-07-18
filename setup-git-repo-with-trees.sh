#!/bin/bash

# Creates a bare git repository structure for worktrees
# This script only sets up the git structure - no shell aliases
#
# Usage: ./setup-git-repo-with-trees.sh <directory-path> <repo-url>
# Example: ./setup-git-repo-with-trees.sh ~/my-repos/myproject-trees git@github.com:myorg/myproject.git

set -e

# ============================================================================
# Arguments
# ============================================================================

TREES_PATH="$1"
REPO_URL="$2"

if [[ -z "$TREES_PATH" ]] || [[ -z "$REPO_URL" ]]; then
    echo "Usage: ./setup-git-repo-with-trees.sh <directory-path> <repo-url>"
    echo ""
    echo "Arguments:"
    echo "  directory-path  Full path for the worktree directory (e.g., ~/my-repos/myproject-trees)"
    echo "  repo-url        Git repository URL"
    echo ""
    echo "Example:"
    echo "  ./setup-git-repo-with-trees.sh ~/my-repos/myproject-trees git@github.com:myorg/myproject.git"
    exit 1
fi

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/logging.sh"

# Expand tilde if present
TREES_DIR="${TREES_PATH/#\~/$HOME}"

# ============================================================================
# Validate Arguments
# ============================================================================

print_info "Validating arguments..."

if ! command -v git &> /dev/null; then
    print_error "git is not installed. Please install git first."
    exit 1
fi

# Create parent directory if it doesn't exist
PARENT_DIR=$(dirname "$TREES_DIR")
if [[ ! -d "$PARENT_DIR" ]]; then
    print_info "Creating parent directory $PARENT_DIR..."
    mkdir -p "$PARENT_DIR"
fi

print_info "Worktree directory: $TREES_DIR"
print_info "Repository URL: $REPO_URL"

# ============================================================================
# Create Worktree Structure
# ============================================================================

echo ""
print_info "Setting up worktree repository..."

if [[ -d "$TREES_DIR/.bare" ]]; then
    print_info ".bare already exists, skipping clone"
else
    print_info "Cloning bare repository..."
    mkdir -p "$TREES_DIR"
    git clone --bare "$REPO_URL" "$TREES_DIR/.bare"
fi

# Create .git file
if [[ -f "$TREES_DIR/.git" ]]; then
    print_info ".git file already exists"
else
    print_info "Creating .git file..."
    echo "gitdir: ./.bare" > "$TREES_DIR/.git"
fi

# ============================================================================
# Configure Bare Repo
# ============================================================================

print_info "Configuring bare repository..."

cd "$TREES_DIR"
git --git-dir=.bare config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"

# Unshallow if needed: a shallow bare repo causes git blame to attribute every
# line to the boundary commit and breaks git bisect. The initial clone is
# full-depth, but external tools (manual `git fetch --depth=N`, misconfigured
# scripts) can convert the repo back to shallow. Re-running setup recovers by
# fetching with --unshallow; a healthy repo just does a normal fetch.
if [[ -f .bare/shallow ]]; then
    print_warning "Bare repo is shallow; unshallowing so git blame/bisect work..."
    git --git-dir=.bare fetch --unshallow origin
    print_success "Bare repo unshallowed"
else
    git --git-dir=.bare fetch origin
fi

print_info "Bare repository configured at: $TREES_DIR"
