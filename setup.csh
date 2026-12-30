#!/bin/csh -f
# setup.csh - Native FreeBSD / csh / tcsh setup script
# Supports interactive prompt or --noprompt / -y to install both automatically.

set SCRIPT_DIR = `dirname "$0"`
set SCRIPT_DIR = `cd "$SCRIPT_DIR" && pwd`
if ( ! -f "$SCRIPT_DIR/detect_emoji.py" || ! -f "$SCRIPT_DIR/pre-commit" || ! -f "$SCRIPT_DIR/commit-msg" ) then
    echo "Error: could not find detect_emoji.py, pre-commit, and commit-msg next to setup.csh."
    exit 1
endif
set HOOKS_DIR = "$HOME/.git_hooks"
set BIN_DIR = "$HOME/.local/bin"

set INSTALL_HOOK = 0
set INSTALL_BIN = 0
set INSTALL_LOCAL = 0
set LOCAL_REPO = "."
set PROMPT_USER = 1

# Parse arguments
while ( $#argv > 0 )
    set arg = "$1"
    shift argv
    switch ( "$arg" )
        case "--noprompt":
        case "-y":
        case "--all":
            set INSTALL_HOOK = 1
            set INSTALL_BIN = 1
            set PROMPT_USER = 0
            breaksw
        case "--hook-only":
            set INSTALL_HOOK = 1
            set INSTALL_BIN = 0
            set PROMPT_USER = 0
            breaksw
        case "--bin-only":
            set INSTALL_HOOK = 0
            set INSTALL_BIN = 1
            set PROMPT_USER = 0
            breaksw
        case "--local":
            set INSTALL_HOOK = 1
            set INSTALL_BIN = 0
            set INSTALL_LOCAL = 1
            set PROMPT_USER = 0
            # Optional target repository path: consume the next argument
            # unless it is another option.
            if ( $#argv > 0 ) then
                if ( "$1" !~ "-*" ) then
                    set LOCAL_REPO = "$1"
                    shift argv
                endif
            endif
            breaksw
        case "--help":
        case "-h":
            echo "Usage: ./setup.csh [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --noprompt, -y, --all   Install both global Git hooks and CLI tool without prompting"
            echo "  --hook-only             Install only global Git hooks (~/.git_hooks)"
            echo "  --bin-only              Install only CLI tool (~/.local/bin)"
            echo "  --local [PATH]          Install hooks into one repository's own hooks directory"
            echo "                          (PATH defaults to the current directory; no global config changes)"
            echo "  -h, --help              Show this help message"
            exit 0
        default:
            echo "Unknown option: $arg"
            echo "Run ./setup.csh --help for available options."
            exit 1
    endsw
end

# Check non-interactive TTY
if ( $PROMPT_USER == 1 ) then
    # In csh, if stdin is not a terminal, do not proceed blindly
    if ( ! -t 0 ) then
        echo "Error: Non-interactive shell detected and no flag passed."
        echo "Please rerun with --noprompt, --hook-only, or --bin-only."
        exit 1
    endif

    echo "========================================================"
    echo "             Emoji Cleaner Setup (csh)"
    echo "========================================================"
    echo ""
    echo "What would you like to install?"
    echo "  1) Both: Global Git Hook (~/.git_hooks) AND CLI Tool (~/.local/bin) [Recommended]"
    echo "  2) Global Git Hook only (~/.git_hooks)"
    echo "  3) CLI Tool only (~/.local/bin)"
    echo "  4) Exit without installing"
    echo ""
    echo -n "Enter choice [1-4] (default: 1): "
    set choice = "$<"

    switch ( "$choice" )
        case "1":
        case "":
        case "both":
            set INSTALL_HOOK = 1
            set INSTALL_BIN = 1
            breaksw
        case "2":
        case "hook":
            set INSTALL_HOOK = 1
            set INSTALL_BIN = 0
            breaksw
        case "3":
        case "bin":
            set INSTALL_HOOK = 0
            set INSTALL_BIN = 1
            breaksw
        case "4":
        case "q":
        case "quit":
        case "exit":
            echo "Setup cancelled. No changes made."
            exit 0
        default:
            echo "Invalid selection: $choice. Aborting."
            exit 1
    endsw
endif

echo ""
echo "--------------------------------------------------------"

# 1. Install CLI Tool to ~/.local/bin
if ( $INSTALL_BIN == 1 ) then
    echo "[1/2] Installing CLI Tool to $BIN_DIR..."
    if ( ! -d "$BIN_DIR" ) then
        mkdir -p "$BIN_DIR"
    endif
    cp "$SCRIPT_DIR/detect_emoji.py" "$BIN_DIR/detect_emoji.py"
    chmod +x "$BIN_DIR/detect_emoji.py"
    echo "      -> Installed: $BIN_DIR/detect_emoji.py"
endif

# 2. Install Git hooks (global ~/.git_hooks, or one repository's own hooks dir)
if ( $INSTALL_HOOK == 1 ) then
    if ( $INSTALL_LOCAL == 1 ) then
        # Local mode: LOCAL_REPO may be any path inside the target repository.
        git -C "$LOCAL_REPO" rev-parse --git-dir >& /dev/null
        if ( $status != 0 ) then
            echo "Error: '$LOCAL_REPO' is not inside a git repository."
            echo "Pass the repository path: ./setup.csh --local /path/to/repo"
            exit 1
        endif
        set REPO_DIR = `cd "$LOCAL_REPO" && pwd`
        set COMMON_DIR = `git -C "$REPO_DIR" rev-parse --git-common-dir`
        if ( "$COMMON_DIR" !~ "/*" ) then
            set COMMON_DIR = "$REPO_DIR/$COMMON_DIR"
        endif
        set HOOKS_DIR = "$COMMON_DIR/hooks"
        echo "[2/2] Installing Git Hooks into repository $REPO_DIR ..."
    else
        echo "[2/2] Installing Global Git Hooks to $HOOKS_DIR..."

        # Check if a previous custom global core.hooksPath was configured
        set PREV_HOOKS = "`git config --global core.hooksPath`"
        if ( "$PREV_HOOKS" != "" && "$PREV_HOOKS" != "$HOOKS_DIR" ) then
            echo "      WARNING: Previous global core.hooksPath was set to: $PREV_HOOKS"
            echo "      Backing up previous setting in git config as 'core.hooksPathBackup'"
            git config --global core.hooksPathBackup "$PREV_HOOKS"
        endif
    endif

    if ( ! -d "$HOOKS_DIR" ) then
        mkdir -p "$HOOKS_DIR"
    endif

    # Never copy into a directory or replace a dangling symlink in an active slot.
    foreach ACTIVE_HOOK ( pre-commit commit-msg )
        set ACTIVE_PATH = "$HOOKS_DIR/$ACTIVE_HOOK"
        if ( -e "$ACTIVE_PATH" || -l "$ACTIVE_PATH" ) then
            if ( ! -f "$ACTIVE_PATH" ) then
                echo "Error: $ACTIVE_PATH exists but is not a regular file; refusing to replace it."
                exit 1
            endif
        endif
    end

    set BOTH_INSTALLED = 0
    if ( -f "$HOOKS_DIR/detect_emdash.py" ) then
        set BOTH_INSTALLED = 1
    endif

    if ( -f "$HOOKS_DIR/detect_emoji.py" ) then
        cmp -s "$SCRIPT_DIR/detect_emoji.py" "$HOOKS_DIR/detect_emoji.py"
        if ( $status == 0 ) then
            echo "      NOTE: detect_emoji.py in $HOOKS_DIR is already up to date (identical file)."
        else
            set OLD_SIZE = `wc -c < "$HOOKS_DIR/detect_emoji.py" | tr -d ' '`
            set NEW_SIZE = `wc -c < "$SCRIPT_DIR/detect_emoji.py" | tr -d ' '`
            echo "      NOTE: Updating existing detect_emoji.py in $HOOKS_DIR ($OLD_SIZE bytes -> $NEW_SIZE bytes)."
        endif
    endif

    # Disable preserved duplicate emoji cleaners, but leave unrelated legacy hooks alone.
    # Active hooks perform the emoji scan/fix; project-local hooks still run once.
    foreach DUPLICATE ( pre-commit-emoji pre-commit-legacy commit-msg-emoji commit-msg-legacy )
        set DUPLICATE_PATH = "$HOOKS_DIR/$DUPLICATE"
        if ( -f "$DUPLICATE_PATH" ) then
            grep -Eq '^# Portable Git (pre-commit|commit-msg) hook' "$DUPLICATE_PATH" && grep -Eq '^[[:space:]]*[^#[:space:]].*detect_emoji\.py' "$DUPLICATE_PATH" && grep -Eq '^[[:space:]]*[^#[:space:]].*--fix' "$DUPLICATE_PATH"
            if ( $status == 0 ) then
                set DISABLED_PATH = "$DUPLICATE_PATH.disabled"
                if ( -e "$DISABLED_PATH" || -l "$DISABLED_PATH" ) then
                    @ N = 1
                    while ( -e "$DISABLED_PATH.$N" || -l "$DISABLED_PATH.$N" )
                        @ N = $N + 1
                    end
                    set DISABLED_PATH = "$DISABLED_PATH.$N"
                endif
                mv "$DUPLICATE_PATH" "$DISABLED_PATH"
                echo "      NOTE: Disabled duplicate emoji hook $DUPLICATE_PATH; preserved as $DISABLED_PATH."
            endif
        endif
    end

    # Preserve a different hook already occupying the pre-commit slot (for
    # example the em-dash cleaner). The new hook chains to pre-commit-emdash /
    # pre-commit-legacy siblings, so preserved hooks keep running.
    if ( -f "$HOOKS_DIR/pre-commit" ) then
        cmp -s "$HOOKS_DIR/pre-commit" "$SCRIPT_DIR/pre-commit"
        if ( $status != 0 ) then
            grep -Eq '^# Portable Git (pre-commit|commit-msg) hook' "$HOOKS_DIR/pre-commit" && grep -Eq '^[[:space:]]*[^#[:space:]].*detect_emoji\.py' "$HOOKS_DIR/pre-commit" && grep -Eq '^[[:space:]]*[^#[:space:]].*--fix' "$HOOKS_DIR/pre-commit"
            if ( $status == 0 ) then
                echo "      NOTE: Updating existing emoji pre-commit hook in place."
            else
                grep -q "detect_emdash" "$HOOKS_DIR/pre-commit"
                if ( $status == 0 ) then
                    set BOTH_INSTALLED = 1
                    set PRESERVE_AS = "$HOOKS_DIR/pre-commit-emdash"
                    if ( -e "$PRESERVE_AS" || -l "$PRESERVE_AS" ) then
                        @ N = 1
                        while ( -e "$PRESERVE_AS.$N" || -l "$PRESERVE_AS.$N" )
                            @ N = $N + 1
                        end
                        set PRESERVE_AS = "$PRESERVE_AS.$N"
                    endif
                    mv "$HOOKS_DIR/pre-commit" "$PRESERVE_AS"
                    echo "      NOTE: Existing emdash pre-commit hook preserved as $PRESERVE_AS (chained automatically)."
                else
                    set PRESERVE_AS = "$HOOKS_DIR/pre-commit-legacy"
                    # Never overwrite a previously preserved unknown hook: bump the numeric suffix
                    if ( -e "$PRESERVE_AS" || -l "$PRESERVE_AS" ) then
                        @ N = 1
                        while ( -e "$PRESERVE_AS.$N" || -l "$PRESERVE_AS.$N" )
                            @ N = $N + 1
                        end
                        set PRESERVE_AS = "$PRESERVE_AS.$N"
                    endif
                    mv "$HOOKS_DIR/pre-commit" "$PRESERVE_AS"
                    echo "      NOTE: Existing pre-commit hook preserved as `basename $PRESERVE_AS` (chained automatically)."
                endif
            endif
        endif
    endif

    # Preserve a different global commit-msg hook as a chained sibling (for
    # example the em-dash cleaner). Numbered backups are chained too; duplicate
    # emoji legacies are skipped.
    if ( -f "$HOOKS_DIR/commit-msg" ) then
        cmp -s "$HOOKS_DIR/commit-msg" "$SCRIPT_DIR/commit-msg"
        if ( $status != 0 ) then
            grep -Eq '^# Portable Git (pre-commit|commit-msg) hook' "$HOOKS_DIR/commit-msg" && grep -Eq '^[[:space:]]*[^#[:space:]].*detect_emoji\.py' "$HOOKS_DIR/commit-msg" && grep -Eq '^[[:space:]]*[^#[:space:]].*--fix' "$HOOKS_DIR/commit-msg"
            if ( $status == 0 ) then
                echo "      NOTE: Updating existing emoji commit-msg hook in place."
            else
                grep -q "detect_emdash" "$HOOKS_DIR/commit-msg"
                if ( $status == 0 ) then
                    set BOTH_INSTALLED = 1
                    set PRESERVE_AS = "$HOOKS_DIR/commit-msg-emdash"
                    if ( -e "$PRESERVE_AS" || -l "$PRESERVE_AS" ) then
                        @ N = 1
                        while ( -e "$PRESERVE_AS.$N" || -l "$PRESERVE_AS.$N" )
                            @ N = $N + 1
                        end
                        set PRESERVE_AS = "$PRESERVE_AS.$N"
                    endif
                    mv "$HOOKS_DIR/commit-msg" "$PRESERVE_AS"
                    echo "      NOTE: Existing emdash commit-msg hook preserved as $PRESERVE_AS (chained automatically)."
                else
                    set PRESERVE_AS = "$HOOKS_DIR/commit-msg-legacy"
                    if ( -e "$PRESERVE_AS" || -l "$PRESERVE_AS" ) then
                        @ N = 1
                        while ( -e "$PRESERVE_AS.$N" || -l "$PRESERVE_AS.$N" )
                            @ N = $N + 1
                        end
                        set PRESERVE_AS = "$PRESERVE_AS.$N"
                    endif
                    mv "$HOOKS_DIR/commit-msg" "$PRESERVE_AS"
                    echo "      NOTE: Existing commit-msg hook preserved as $PRESERVE_AS (chained automatically)."
                endif
            endif
        endif
    endif

    cp "$SCRIPT_DIR/detect_emoji.py" "$HOOKS_DIR/detect_emoji.py"
    cp "$SCRIPT_DIR/pre-commit" "$HOOKS_DIR/pre-commit"
    cp "$SCRIPT_DIR/commit-msg" "$HOOKS_DIR/commit-msg"
    chmod +x "$HOOKS_DIR/detect_emoji.py"
    chmod +x "$HOOKS_DIR/pre-commit"
    chmod +x "$HOOKS_DIR/commit-msg"

    echo "      -> Installed: $HOOKS_DIR/pre-commit"
    echo "      -> Installed: $HOOKS_DIR/commit-msg"

    if ( $INSTALL_LOCAL == 1 ) then
        # Point this repository at its own hooks dir, saving any previous
        # effective value (local or global) so it can be restored later.
        set PREV_HOOKS = "`git -C "$REPO_DIR" config core.hooksPath`"
        if ( "$PREV_HOOKS" != "" && "$PREV_HOOKS" != "$HOOKS_DIR" ) then
            echo "      NOTE: Previous effective core.hooksPath was: $PREV_HOOKS"
            echo "            Saved in this repo as 'core.hooksPathBackup'"
            git -C "$REPO_DIR" config core.hooksPathBackup "$PREV_HOOKS"
        endif
        git -C "$REPO_DIR" config core.hooksPath "$HOOKS_DIR"
        echo "      -> Configured repo-local core.hooksPath = $HOOKS_DIR"
    else
        git config --global core.hooksPath "$HOOKS_DIR"
        set CURRENT_PATH = `git config --global core.hooksPath`
        echo "      -> Configured git core.hooksPath = $CURRENT_PATH"
    endif

    if ( $BOTH_INSTALLED == 1 ) then
        echo ""
        echo "      WARNING: Both detect_emoji.py and detect_emdash.py are installed in $HOOKS_DIR."
        echo "               They are chained to run together. If you ever encounter hook issues,"
        echo "               delete $HOOKS_DIR and re-run setup.csh to start fresh:"
        echo "                   rm -rf $HOOKS_DIR && ./setup.csh"
    endif
endif

echo "--------------------------------------------------------"
echo "Setup completed successfully!"
if ( $INSTALL_HOOK == 1 ) then
    if ( $INSTALL_LOCAL == 1 ) then
        echo "* 'git commit' in this repo will clean emoji in staged files and final commit messages."
        echo "* Note: Existing repo-local pre-commit/commit-msg hooks were preserved and still run."
        echo "* Global git config was not modified. Uninstall with:"
        echo "    git -C $REPO_DIR config --unset core.hooksPath"
    else
        echo "* 'git commit' in any repo will clean emoji in staged files and final commit messages."
        echo "* Note: Repo-local .git/hooks/pre-commit and commit-msg hooks will continue to run automatically."
    endif
endif
if ( $INSTALL_BIN == 1 ) then
    echo "* Run 'detect_emoji.py --help' to use the CLI tool manually anytime."
endif
echo "========================================================"
