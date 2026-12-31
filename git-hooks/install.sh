#!/usr/bin/env bash
# Installs the global git hooks on macOS / Linux.
# Configures git to use ~/.config/git/hooks as the global hooks directory.
#
# The AI-trailer filter is installed as both prepare-commit-msg and commit-msg:
#   - prepare-commit-msg runs even with `git commit --no-verify`
#   - commit-msg runs after the editor closes, so it sees the final message
#
# Because a global core.hooksPath stops git from running each repository's
# own .git/hooks, run-local-hook is also installed under every other
# client-side hook name so those repository hooks keep running. Existing hooks
# that were not installed by this script (e.g. Git LFS hooks) are left alone.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOKS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/git/hooks"
MARKER='Installed by BenjaminMichaelis/Config git-hooks'

FILTER_HOOKS="prepare-commit-msg commit-msg"

# reference-transaction and post-index-change are deliberately excluded: they
# fire on nearly every git command, so a pass-through would only add overhead.
PASSTHROUGH_HOOKS="applypatch-msg pre-applypatch post-applypatch
pre-commit pre-merge-commit post-commit
pre-rebase post-checkout post-merge pre-push post-rewrite
pre-auto-gc sendemail-validate"

mkdir -p "$HOOKS_DIR"
cp "$SCRIPT_DIR/run-local-hook" "$HOOKS_DIR/run-local-hook"
chmod +x "$HOOKS_DIR/run-local-hook"

for name in $FILTER_HOOKS; do
    cp "$SCRIPT_DIR/commit-msg" "$HOOKS_DIR/$name"
    chmod +x "$HOOKS_DIR/$name"
done

skipped=""
for name in $PASSTHROUGH_HOOKS; do
    target="$HOOKS_DIR/$name"
    if [ -e "$target" ] && ! grep -qF "$MARKER" "$target"; then
        skipped="$skipped $name"
        continue
    fi
    cp "$SCRIPT_DIR/run-local-hook" "$target"
    chmod +x "$target"
done

git config --global core.hooksPath "$HOOKS_DIR"

echo "Installed AI-trailer filter ($FILTER_HOOKS) → $HOOKS_DIR"
echo "Installed repo-local pass-through hooks → $HOOKS_DIR"
if [ -n "$skipped" ]; then
    echo "warning: left existing hooks in place (repository hooks of these names will not run):$skipped" >&2
fi
echo "Global git hooks path set to: $HOOKS_DIR"
