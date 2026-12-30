#!/bin/sh
# setup.sh - Portable POSIX setup script for macOS, Linux, and FreeBSD (sh/bash)
# Supports interactive prompt or --noprompt / -y to install both automatically.

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HOOKS_DIR="$HOME/.git_hooks"
BIN_DIR="$HOME/.local/bin"

if [ ! -f "$SCRIPT_DIR/detect_emoji.py" ] || [ ! -f "$SCRIPT_DIR/pre-commit" ] || [ ! -f "$SCRIPT_DIR/commit-msg" ]; then
    echo "Error: could not find detect_emoji.py, pre-commit, and commit-msg next to setup.sh." >&2
    exit 1
fi

# Recognize this project's cleaners by their header and functional fix path,
# not by an incidental comment mentioning detect_emoji.
is_project_emoji_hook() {
    [ -f "$1" ] || return 1
    grep -Eq '^# Portable Git (pre-commit|commit-msg) hook' "$1" 2>/dev/null &&
        grep -Eq '^[[:space:]]*[^#[:space:]].*detect_emoji\.py' "$1" 2>/dev/null &&
        grep -Eq '^[[:space:]]*[^#[:space:]].*--fix' "$1" 2>/dev/null
}

INSTALL_HOOK=0
INSTALL_BIN=0
INSTALL_LOCAL=0
LOCAL_REPO="."
HAS_FLAG=0

# Parse command line options
while [ $# -gt 0 ]; do
    arg=$1
    shift
    case "$arg" in
        --noprompt|-y|--all)
            INSTALL_HOOK=1
            INSTALL_BIN=1
            HAS_FLAG=1
            ;;
        --hook-only)
            INSTALL_HOOK=1
            INSTALL_BIN=0
            HAS_FLAG=1
            ;;
        --bin-only)
            INSTALL_HOOK=0
            INSTALL_BIN=1
            HAS_FLAG=1
            ;;
        --local)
            INSTALL_HOOK=1
            INSTALL_BIN=0
            INSTALL_LOCAL=1
            HAS_FLAG=1
            # Optional target repository path: consume the next argument
            # unless it is another option.
            if [ $# -ge 1 ]; then
                case "$1" in
                    -*) ;;
                    *) LOCAL_REPO=$1; shift ;;
                esac
            fi
            ;;
        --help|-h)
            echo "Usage: ./setup.sh [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --noprompt, -y, --all   Install both global Git hooks and CLI tool without prompting"
            echo "  --hook-only             Install only global Git hooks (~/.git_hooks)"
            echo "  --bin-only              Install only CLI tool (~/.local/bin)"
            echo "  --local [PATH]          Install hooks into one repository's own hooks directory"
            echo "                          (PATH defaults to the current directory; no global config changes)"
            echo "  -h, --help              Show this help message"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Run ./setup.sh --help for available options." >&2
            exit 1
            ;;
    esac
done

# If no flags passed, check if running in an interactive terminal
if [ "$HAS_FLAG" -eq 0 ]; then
    if [ ! -t 0 ]; then
        echo "Error: Non-interactive shell detected and no installation flag passed." >&2
        echo "Please rerun with --noprompt, --hook-only, or --bin-only." >&2
        exit 1
    fi

    echo "========================================================"
    echo "             Emoji Cleaner Setup"
    echo "========================================================"
    echo ""
    echo "What would you like to install?"
    echo "  1) Both: Global Git Hook (~/.git_hooks) AND CLI Tool (~/.local/bin) [Recommended]"
    echo "  2) Global Git Hook only (~/.git_hooks)"
    echo "  3) CLI Tool only (~/.local/bin)"
    echo "  4) Exit without installing"
    echo ""
    printf "Enter choice [1-4] (default: 1): "
    read -r choice || choice=""

    case "$choice" in
        1|""|"both"|"b")
            INSTALL_HOOK=1
            INSTALL_BIN=1
            ;;
        2|"hook"|"h")
            INSTALL_HOOK=1
            INSTALL_BIN=0
            ;;
        3|"bin")
            INSTALL_HOOK=0
            INSTALL_BIN=1
            ;;
        4|"q"|"quit"|"exit")
            echo "Setup cancelled. No changes made."
            exit 0
            ;;
        *)
            echo "Invalid selection: $choice. Aborting." >&2
            exit 1
            ;;
    esac
fi

echo ""
echo "--------------------------------------------------------"

# 1. Install CLI Tool to ~/.local/bin
if [ "$INSTALL_BIN" -eq 1 ]; then
    echo "[1/2] Installing CLI Tool to $BIN_DIR..."
    mkdir -p "$BIN_DIR"
    cp "$SCRIPT_DIR/detect_emoji.py" "$BIN_DIR/detect_emoji.py"
    chmod +x "$BIN_DIR/detect_emoji.py"
    echo "      -> Installed: $BIN_DIR/detect_emoji.py"

    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *)
            echo "      NOTE: $BIN_DIR is not currently in your PATH."
            echo "            Add it with: export PATH=\"\$HOME/.local/bin:\$PATH\""
            ;;
    esac
fi

# Install the hook trio into a hooks directory, preserving any foreign hooks
# already occupying the active slots as chained siblings.
install_hooks_into() {
    _dir=$1

    mkdir -p "$_dir"

    # Never copy into a directory or replace a dangling symlink in an active slot.
    for ACTIVE_HOOK in pre-commit commit-msg; do
        ACTIVE_PATH="$_dir/$ACTIVE_HOOK"
        if [ -e "$ACTIVE_PATH" ] || [ -L "$ACTIVE_PATH" ]; then
            if [ ! -f "$ACTIVE_PATH" ]; then
                echo "Error: $ACTIVE_PATH exists but is not a regular file; refusing to replace it." >&2
                exit 1
            fi
        fi
    done

    # Check if both emoji and emdash are already present in the target directory
    BOTH_INSTALLED=0
    if [ -f "$_dir/detect_emdash.py" ]; then
        BOTH_INSTALLED=1
    fi

    # Check if this exact version of detect_emoji.py is already installed
    if [ -f "$_dir/detect_emoji.py" ]; then
        if cmp -s "$SCRIPT_DIR/detect_emoji.py" "$_dir/detect_emoji.py"; then
            echo "      NOTE: detect_emoji.py in $_dir is already up to date (identical file)."
        else
            OLD_SIZE=$(wc -c < "$_dir/detect_emoji.py" | tr -d ' ')
            NEW_SIZE=$(wc -c < "$SCRIPT_DIR/detect_emoji.py" | tr -d ' ')
            echo "      NOTE: Updating existing detect_emoji.py in $_dir ($OLD_SIZE bytes -> $NEW_SIZE bytes)."
        fi
    fi

    # Disable preserved duplicate emoji cleaners, but leave unrelated legacy hooks alone.
    # Active hooks perform the emoji scan/fix; project-local hooks still run once.
    for DUPLICATE in pre-commit-emoji pre-commit-legacy commit-msg-emoji commit-msg-legacy; do
        DUPLICATE_PATH="$_dir/$DUPLICATE"
        if is_project_emoji_hook "$DUPLICATE_PATH"; then
            DISABLED_PATH="$DUPLICATE_PATH.disabled"
            if [ -e "$DISABLED_PATH" ] || [ -L "$DISABLED_PATH" ]; then
                N=1
                while [ -e "$DISABLED_PATH.$N" ] || [ -L "$DISABLED_PATH.$N" ]; do
                    N=$((N + 1))
                done
                DISABLED_PATH="$DISABLED_PATH.$N"
            fi
            mv "$DUPLICATE_PATH" "$DISABLED_PATH"
            echo "      NOTE: Disabled duplicate emoji hook $DUPLICATE_PATH; preserved as $DISABLED_PATH."
        fi
    done

    # Preserve a different hook already occupying the pre-commit slot (for
    # example the em-dash cleaner). The new hook chains to pre-commit-emdash /
    # pre-commit-legacy siblings, so preserved hooks keep running.
    if [ -f "$_dir/pre-commit" ] && ! cmp -s "$_dir/pre-commit" "$SCRIPT_DIR/pre-commit"; then
        if is_project_emoji_hook "$_dir/pre-commit"; then
            echo "      NOTE: Updating existing emoji pre-commit hook in place."
        elif grep -q "detect_emdash" "$_dir/pre-commit" 2>/dev/null; then
            BOTH_INSTALLED=1
            PRESERVE_AS="$_dir/pre-commit-emdash"
            if [ -e "$PRESERVE_AS" ] || [ -L "$PRESERVE_AS" ]; then
                N=1
                while [ -e "$PRESERVE_AS.$N" ] || [ -L "$PRESERVE_AS.$N" ]; do
                    N=$((N + 1))
                done
                PRESERVE_AS="$PRESERVE_AS.$N"
            fi
            mv "$_dir/pre-commit" "$PRESERVE_AS"
            echo "      NOTE: Existing emdash pre-commit hook preserved as $(basename "$PRESERVE_AS") (chained automatically)."
        else
            PRESERVE_AS="$_dir/pre-commit-legacy"
            # Never overwrite a previously preserved unknown hook: bump the numeric suffix
            if [ -e "$PRESERVE_AS" ] || [ -L "$PRESERVE_AS" ]; then
                N=1
                while [ -e "$PRESERVE_AS.$N" ] || [ -L "$PRESERVE_AS.$N" ]; do
                    N=$((N + 1))
                done
                PRESERVE_AS="$PRESERVE_AS.$N"
            fi
            mv "$_dir/pre-commit" "$PRESERVE_AS"
            echo "      NOTE: Existing pre-commit hook preserved as $(basename "$PRESERVE_AS") (chained automatically)."
        fi
    fi

    # Preserve a different commit-msg hook as a chained sibling (for example
    # the em-dash cleaner). Numbered backups are chained too; duplicate emoji
    # legacies are skipped.
    if [ -f "$_dir/commit-msg" ] && ! cmp -s "$_dir/commit-msg" "$SCRIPT_DIR/commit-msg"; then
        if is_project_emoji_hook "$_dir/commit-msg"; then
            echo "      NOTE: Updating existing emoji commit-msg hook in place."
        elif grep -q "detect_emdash" "$_dir/commit-msg" 2>/dev/null; then
            BOTH_INSTALLED=1
            PRESERVE_AS="$_dir/commit-msg-emdash"
            if [ -e "$PRESERVE_AS" ] || [ -L "$PRESERVE_AS" ]; then
                N=1
                while [ -e "$PRESERVE_AS.$N" ] || [ -L "$PRESERVE_AS.$N" ]; do
                    N=$((N + 1))
                done
                PRESERVE_AS="$PRESERVE_AS.$N"
            fi
            mv "$_dir/commit-msg" "$PRESERVE_AS"
            echo "      NOTE: Existing emdash commit-msg hook preserved as $(basename "$PRESERVE_AS") (chained automatically)."
        else
            PRESERVE_AS="$_dir/commit-msg-legacy"
            if [ -e "$PRESERVE_AS" ] || [ -L "$PRESERVE_AS" ]; then
                N=1
                while [ -e "$PRESERVE_AS.$N" ] || [ -L "$PRESERVE_AS.$N" ]; do
                    N=$((N + 1))
                done
                PRESERVE_AS="$PRESERVE_AS.$N"
            fi
            mv "$_dir/commit-msg" "$PRESERVE_AS"
            echo "      NOTE: Existing commit-msg hook preserved as $(basename "$PRESERVE_AS") (chained automatically)."
        fi
    fi

    cp "$SCRIPT_DIR/detect_emoji.py" "$_dir/detect_emoji.py"
    cp "$SCRIPT_DIR/pre-commit" "$_dir/pre-commit"
    cp "$SCRIPT_DIR/commit-msg" "$_dir/commit-msg"
    chmod +x "$_dir/detect_emoji.py"
    chmod +x "$_dir/pre-commit"
    chmod +x "$_dir/commit-msg"

    echo "      -> Installed: $_dir/pre-commit"
    echo "      -> Installed: $_dir/commit-msg"

    if [ "$BOTH_INSTALLED" -eq 1 ]; then
        echo ""
        echo "      WARNING: Both detect_emoji.py and detect_emdash.py are installed in $_dir."
        echo "               They are chained to run together. If you ever encounter hook issues,"
        echo "               delete $_dir and re-run setup.sh to start fresh:"
        echo "                   rm -rf $_dir && ./setup.sh"
    fi
}

# 2. Install Git hooks
if [ "$INSTALL_HOOK" -eq 1 ]; then
    if [ "$INSTALL_LOCAL" -eq 1 ]; then
        # Local mode: install into one repository's own hooks directory.
        # LOCAL_REPO defaults to the current directory and may be any path
        # inside the target repository (subdirectories are fine).
        if ! git -C "$LOCAL_REPO" rev-parse --git-dir >/dev/null 2>&1; then
            echo "Error: '$LOCAL_REPO' is not inside a git repository." >&2
            echo "Pass the repository path: ./setup.sh --local /path/to/repo" >&2
            exit 1
        fi
        REPO_DIR=$(cd "$LOCAL_REPO" && pwd)
        COMMON_DIR=$(git -C "$REPO_DIR" rev-parse --git-common-dir)
        case "$COMMON_DIR" in
            /*) ;;
            *) COMMON_DIR="$REPO_DIR/$COMMON_DIR" ;;
        esac
        HOOKS_DIR="$COMMON_DIR/hooks"

        echo "[2/2] Installing Git Hooks into repository $REPO_DIR ..."
        install_hooks_into "$HOOKS_DIR"

        # Point this repository at its own hooks dir, saving any previous
        # effective value (local or global) so it can be restored later.
        PREV_HOOKS=$(git -C "$REPO_DIR" config core.hooksPath 2>/dev/null || echo "")
        if [ -n "$PREV_HOOKS" ] && [ "$PREV_HOOKS" != "$HOOKS_DIR" ]; then
            echo "      NOTE: Previous effective core.hooksPath was: $PREV_HOOKS"
            echo "            Saved in this repo as 'core.hooksPathBackup'"
            git -C "$REPO_DIR" config core.hooksPathBackup "$PREV_HOOKS"
        fi
        git -C "$REPO_DIR" config core.hooksPath "$HOOKS_DIR"
        echo "      -> Configured repo-local core.hooksPath = $HOOKS_DIR"
    else
        echo "[2/2] Installing Global Git Hooks to $HOOKS_DIR..."

        # Check if a previous custom core.hooksPath was configured
        PREV_HOOKS=$(git config --global core.hooksPath 2>/dev/null || echo "")
        if [ -n "$PREV_HOOKS" ] && [ "$PREV_HOOKS" != "$HOOKS_DIR" ]; then
            echo "      WARNING: Previous global core.hooksPath was set to: $PREV_HOOKS"
            echo "      Backing up previous setting in git config as 'core.hooksPathBackup'"
            git config --global core.hooksPathBackup "$PREV_HOOKS"
        fi

        install_hooks_into "$HOOKS_DIR"

        git config --global core.hooksPath "$HOOKS_DIR"
        echo "      -> Configured git core.hooksPath = $(git config --global core.hooksPath)"
    fi
fi

echo "--------------------------------------------------------"
echo "Setup completed successfully!"
if [ "$INSTALL_HOOK" -eq 1 ]; then
    if [ "$INSTALL_LOCAL" -eq 1 ]; then
        echo "* 'git commit' in this repo will clean emoji in staged files and final commit messages."
        echo "* Note: Existing repo-local pre-commit/commit-msg hooks were preserved and still run."
        echo "* Global git config was not modified. Uninstall with:"
        echo "    git -C \"$REPO_DIR\" config --unset core.hooksPath"
    else
        echo "* 'git commit' in any repo will clean emoji in staged files and final commit messages."
        echo "* Note: Repo-local .git/hooks/pre-commit and commit-msg hooks will continue to run automatically."
    fi
fi
if [ "$INSTALL_BIN" -eq 1 ]; then
    echo "* Run 'detect_emoji.py --help' to use the CLI tool manually anytime."
fi
echo "========================================================"
