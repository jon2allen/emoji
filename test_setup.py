import os
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SRC = Path(__file__).resolve().parent
EMOJI = "\U0001F600"

DUPLICATE_LEGACY = """#!/bin/sh
# Portable Git pre-commit hook (test fixture)
SCRIPT_PATH="$HOME/.git_hooks/detect_emoji.py"
COMMON_DIR=$(git rev-parse --git-common-dir 2>/dev/null || echo ".git")
LOCAL_HOOK="$COMMON_DIR/hooks/pre-commit"
if [ -f "$LOCAL_HOOK" ] && [ -x "$LOCAL_HOOK" ]; then
    "$LOCAL_HOOK" "$@"
fi
if [ -n "${PYTHON_BIN:-}" ]; then
    "$PYTHON_BIN" "$SCRIPT_PATH" -q --fix -- "./file.txt"
fi
printf 'run\\n' >> "$LEGACY_CALL_LOG"
"""

DUPLICATE_COMMIT_MSG = """#!/bin/sh
# Portable Git commit-msg hook (test fixture)
SCRIPT_PATH="$HOME/.git_hooks/detect_emoji.py"
if [ -n "${PYTHON_BIN:-}" ]; then
    "$PYTHON_BIN" "$SCRIPT_PATH" -q --fix -- "$1"
fi
exit 0
"""


def run(args, *, cwd, env, check=True):
    return subprocess.run(
        [str(arg) for arg in args],
        cwd=cwd,
        env=env,
        check=check,
        capture_output=True,
        text=True,
    )


def write_executable(path, content):
    path.write_text(content, encoding="utf-8")
    path.chmod(0o755)


def make_install(tmp_path, legacy_text):
    home = tmp_path / "home"
    hooks = home / ".git_hooks"
    hooks.mkdir(parents=True)
    (hooks / "detect_emoji.py").write_text("# old scanner\n", encoding="utf-8")
    write_executable(
        hooks / "pre-commit",
        "#!/bin/sh\n"
        "# Portable Git pre-commit hook (old test fixture)\n"
        "SCRIPT_PATH=\"$HOME/.git_hooks/detect_emoji.py\"\n"
        "if [ -n \"${PYTHON_BIN:-}\" ]; then\n"
        "    \"$PYTHON_BIN\" \"$SCRIPT_PATH\" -q --fix -- \"./file.txt\"\n"
        "fi\n"
        "exit 0\n",
    )
    write_executable(hooks / "pre-commit-legacy", legacy_text)
    env = dict(
        os.environ,
        HOME=str(home),
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=str(home / ".gitconfig"),
    )
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(name, None)
    return home, hooks, env


def run_installer(installer, *, cwd, env):
    result = run(installer, cwd=cwd, env=env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr


def init_repo(tmp_path, hooks, env):
    repo = tmp_path / "repo"
    repo.mkdir()
    run(["git", "init", "-q"], cwd=repo, env=env)
    run(["git", "config", "user.name", "test"], cwd=repo, env=env)
    run(["git", "config", "user.email", "test@example.test"], cwd=repo, env=env)
    run(["git", "config", "core.hooksPath", str(hooks)], cwd=repo, env=env)
    return repo


def exercise_single_cleaner(tmp_path, installer):
    home, hooks, env = make_install(tmp_path, DUPLICATE_LEGACY)
    write_executable(hooks / "pre-commit-emoji", DUPLICATE_LEGACY)
    write_executable(hooks / "commit-msg-legacy", DUPLICATE_COMMIT_MSG)
    existing_backup = hooks / "pre-commit-legacy.disabled"
    existing_backup.write_text("existing backup\n", encoding="utf-8")

    run_installer(installer, cwd=SRC, env=env)

    assert not (hooks / "pre-commit-emoji").exists()
    assert not (hooks / "pre-commit-legacy").exists()
    assert not (hooks / "commit-msg-legacy").exists()
    assert (hooks / "pre-commit-emoji.disabled").read_text(encoding="utf-8") == DUPLICATE_LEGACY
    assert (hooks / "commit-msg-legacy.disabled").read_text(encoding="utf-8") == DUPLICATE_COMMIT_MSG
    assert existing_backup.read_text(encoding="utf-8") == "existing backup\n"
    assert (hooks / "pre-commit-legacy.disabled.1").read_text(encoding="utf-8") == DUPLICATE_LEGACY
    assert (hooks / "pre-commit").read_bytes() == (SRC / "pre-commit").read_bytes()
    assert (hooks / "commit-msg").read_bytes() == (SRC / "commit-msg").read_bytes()
    assert (hooks / "detect_emoji.py").read_bytes() == (SRC / "detect_emoji.py").read_bytes()
    configured = run(
        ["git", "config", "--global", "core.hooksPath"], cwd=SRC, env=env
    ).stdout.strip()
    assert configured == str(hooks)

    repo = init_repo(tmp_path, hooks, env)
    local_log = tmp_path / "local-hook-calls"
    write_executable(
        repo / ".git" / "hooks" / "pre-commit",
        f"#!/bin/sh\nprintf 'run\\n' >> {shlex.quote(str(local_log))}\n",
    )
    message_local_log = tmp_path / "local-commit-msg-calls"
    write_executable(
        repo / ".git" / "hooks" / "commit-msg",
        f"#!/bin/sh\nprintf 'run\\n' >> {shlex.quote(str(message_local_log))}\n",
    )
    legacy_log = tmp_path / "legacy-hook-calls"
    python_log = tmp_path / "python-calls"
    wrapper_bin = tmp_path / "bin"
    wrapper_bin.mkdir()
    write_executable(
        wrapper_bin / "python3",
        f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> {shlex.quote(str(python_log))}\n"
        f"exec {shlex.quote(sys.executable)} \"$@\"\n",
    )
    commit_env = dict(
        env,
        PATH=str(wrapper_bin) + os.pathsep + env["PATH"],
        LEGACY_CALL_LOG=str(legacy_log),
    )
    (repo / "file.txt").write_text(f"a{EMOJI}b\n", encoding="utf-8")
    run(["git", "add", "file.txt"], cwd=repo, env=commit_env)
    result = run(["git", "commit", "-qm", f"test{EMOJI}message"], cwd=repo, env=commit_env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr

    assert local_log.read_text(encoding="utf-8").splitlines() == ["run"]
    assert message_local_log.read_text(encoding="utf-8").splitlines() == ["run"]
    assert not legacy_log.exists()
    calls = python_log.read_text(encoding="utf-8").splitlines()
    assert sum("--scan-staged" in call for call in calls) == 1, calls
    file_fixes = [call for call in calls if "--fix" in call and "./file.txt" in call]
    message_fixes = [call for call in calls if "--fix" in call and "COMMIT_EDITMSG" in call]
    assert len(file_fixes) == 1, calls
    assert len(message_fixes) == 1, calls
    committed = run(["git", "show", "HEAD:file.txt"], cwd=repo, env=commit_env).stdout
    assert committed == "ab\n"
    message = run(["git", "log", "-1", "--format=%B"], cwd=repo, env=commit_env).stdout
    assert message.strip() == "testmessage"


def test_setup_sh_disables_duplicates_and_cleans_once(tmp_path):
    exercise_single_cleaner(tmp_path, [SRC / "setup.sh", "--hook-only"])


@pytest.mark.skipif(shutil.which("csh") is None, reason="csh is not installed")
def test_setup_csh_disables_duplicates_and_cleans_once(tmp_path):
    exercise_single_cleaner(
        tmp_path, [shutil.which("csh"), SRC / "setup.csh", "--hook-only"]
    )


def test_setup_sh_preserves_unrelated_legacy_hook(tmp_path):
    legacy = (
        "#!/bin/sh\n"
        "# Portable Git pre-commit hook (comment only)\n"
        "# detect_emoji.py --fix appears only in comments.\n"
        "printf 'run\\n' >> \"$LEGACY_CALL_LOG\"\n"
    )
    home, hooks, env = make_install(tmp_path, legacy)
    run_installer([SRC / "setup.sh", "--hook-only"], cwd=SRC, env=env)

    assert (hooks / "pre-commit-legacy").read_text(encoding="utf-8") == legacy
    assert not (hooks / "pre-commit-legacy.disabled").exists()

    repo = init_repo(tmp_path, hooks, env)
    legacy_log = tmp_path / "legacy-hook-calls"
    commit_env = dict(env, LEGACY_CALL_LOG=str(legacy_log))
    (repo / "file.txt").write_text("clean\n", encoding="utf-8")
    run(["git", "add", "file.txt"], cwd=repo, env=commit_env)
    result = run(["git", "commit", "-qm", "test"], cwd=repo, env=commit_env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert legacy_log.read_text(encoding="utf-8").splitlines() == ["run"]


def test_setup_sh_preserves_emdash_commit_msg_hook(tmp_path):
    home, hooks, env = make_install(tmp_path, "#!/bin/sh\nexit 0\n")
    emdash_msg = (
        "#!/bin/sh\n"
        "# Portable Git commit-msg hook (emdash fixture)\n"
        "grep -q detect_emdash /dev/null\n"
        "printf 'run\\n' >> \"$COMMIT_MSG_EMDASH_LOG\"\n"
        f"printf '%s\\n' 'emdash{EMOJI}message' > \"$1\"\n"
    )
    write_executable(hooks / "commit-msg", emdash_msg)
    run_installer([SRC / "setup.sh", "--hook-only"], cwd=SRC, env=env)

    assert (hooks / "commit-msg").read_bytes() == (SRC / "commit-msg").read_bytes()
    assert (hooks / "commit-msg-emdash").read_text(encoding="utf-8") == emdash_msg

    repo = init_repo(tmp_path, hooks, env)
    emdash_log = tmp_path / "commit-msg-emdash-calls"
    commit_env = dict(env, COMMIT_MSG_EMDASH_LOG=str(emdash_log))
    (repo / "file.txt").write_text("clean\n", encoding="utf-8")
    run(["git", "add", "file.txt"], cwd=repo, env=commit_env)
    result = run(["git", "commit", "-qm", "initial"], cwd=repo, env=commit_env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert emdash_log.read_text(encoding="utf-8").splitlines() == ["run"]
    message = run(["git", "log", "-1", "--format=%B"], cwd=repo, env=commit_env).stdout
    assert message.strip() == "emdashmessage"


def test_setup_sh_preserves_existing_commit_msg_hook(tmp_path):
    home, hooks, env = make_install(tmp_path, "#!/bin/sh\nexit 0\n")
    message_legacy = (
        "#!/bin/sh\n"
        "printf 'run\\n' >> \"$COMMIT_MSG_LEGACY_LOG\"\n"
        f"printf '%s\\n' 'legacy{EMOJI}message' > \"$1\"\n"
    )
    write_executable(hooks / "commit-msg", message_legacy)
    run_installer([SRC / "setup.sh", "--hook-only"], cwd=SRC, env=env)

    assert (hooks / "commit-msg").read_bytes() == (SRC / "commit-msg").read_bytes()
    assert (hooks / "commit-msg-legacy").read_text(encoding="utf-8") == message_legacy

    repo = init_repo(tmp_path, hooks, env)
    legacy_log = tmp_path / "commit-msg-legacy-calls"
    commit_env = dict(env, COMMIT_MSG_LEGACY_LOG=str(legacy_log))
    (repo / "file.txt").write_text("clean\n", encoding="utf-8")
    run(["git", "add", "file.txt"], cwd=repo, env=commit_env)
    result = run(["git", "commit", "-qm", "initial"], cwd=repo, env=commit_env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert legacy_log.read_text(encoding="utf-8").splitlines() == ["run"]
    message = run(["git", "log", "-1", "--format=%B"], cwd=repo, env=commit_env).stdout
    assert message.strip() == "legacymessage"


def make_local_env(tmp_path):
    home = tmp_path / "home"
    home.mkdir()
    env = dict(
        os.environ,
        HOME=str(home),
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=str(home / ".gitconfig"),
    )
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(name, None)
    return home, env


def exercise_local_install(tmp_path, installer):
    home, env = make_local_env(tmp_path)
    # A pre-existing global hooksPath that local mode must override per-repo.
    run(["git", "config", "--global", "core.hooksPath", str(home / "other_hooks")], cwd=SRC, env=env)
    repo = tmp_path / "repo"
    repo.mkdir()
    run(["git", "init", "-q"], cwd=repo, env=env)
    run(["git", "config", "user.name", "test"], cwd=repo, env=env)
    run(["git", "config", "user.email", "test@example.test"], cwd=repo, env=env)
    repo_hooks = repo / ".git" / "hooks"
    assert not (repo_hooks / "pre-commit").exists()

    result = run([*installer, "--local", str(repo)], cwd=SRC, env=env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr

    assert (repo_hooks / "pre-commit").read_bytes() == (SRC / "pre-commit").read_bytes()
    assert (repo_hooks / "commit-msg").read_bytes() == (SRC / "commit-msg").read_bytes()
    assert (repo_hooks / "detect_emoji.py").read_bytes() == (SRC / "detect_emoji.py").read_bytes()
    configured = run(["git", "config", "core.hooksPath"], cwd=repo, env=env).stdout.strip()
    assert configured == str(repo_hooks)
    backup = run(["git", "config", "core.hooksPathBackup"], cwd=repo, env=env).stdout.strip()
    assert backup == str(home / "other_hooks")
    # Global config untouched by local mode
    assert run(["git", "config", "--global", "core.hooksPath"], cwd=SRC, env=env).stdout.strip() == str(home / "other_hooks")

    (repo / "file.txt").write_text(f"a{EMOJI}b\n", encoding="utf-8")
    run(["git", "add", "file.txt"], cwd=repo, env=env)
    result = run(["git", "commit", "-qm", f"test{EMOJI}message"], cwd=repo, env=env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    committed = run(["git", "show", "HEAD:file.txt"], cwd=repo, env=env).stdout
    assert committed == "ab\n"
    message = run(["git", "log", "-1", "--format=%B"], cwd=repo, env=env).stdout
    assert message.strip() == "testmessage"


def test_setup_sh_local_installs_into_target_repo(tmp_path):
    exercise_local_install(tmp_path, [SRC / "setup.sh"])


@pytest.mark.skipif(shutil.which("csh") is None, reason="csh is not installed")
def test_setup_csh_local_installs_into_target_repo(tmp_path):
    exercise_local_install(tmp_path, [shutil.which("csh"), SRC / "setup.csh"])


def test_setup_sh_local_defaults_to_cwd(tmp_path):
    home, env = make_local_env(tmp_path)
    repo = tmp_path / "repo"
    repo.mkdir()
    run(["git", "init", "-q"], cwd=repo, env=env)
    result = run([SRC / "setup.sh", "--local"], cwd=repo, env=env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert (repo / ".git" / "hooks" / "commit-msg").exists()


def test_setup_sh_local_rejects_non_repo(tmp_path):
    home, env = make_local_env(tmp_path)
    plain = tmp_path / "plain"
    plain.mkdir()
    result = run([SRC / "setup.sh", "--local", str(plain)], cwd=SRC, env=env, check=False)
    assert result.returncode != 0
    assert "not inside a git repository" in result.stderr


def test_setup_sh_local_preserves_existing_local_hooks(tmp_path):
    home, env = make_local_env(tmp_path)
    repo = tmp_path / "repo"
    repo.mkdir()
    run(["git", "init", "-q"], cwd=repo, env=env)
    run(["git", "config", "user.name", "test"], cwd=repo, env=env)
    run(["git", "config", "user.email", "test@example.test"], cwd=repo, env=env)
    repo_hooks = repo / ".git" / "hooks"
    legacy_log = tmp_path / "local-legacy-calls"
    write_executable(
        repo_hooks / "pre-commit",
        f"#!/bin/sh\nprintf 'run\\n' >> {shlex.quote(str(legacy_log))}\n",
    )
    result = run([SRC / "setup.sh", "--local", str(repo)], cwd=SRC, env=env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert (repo_hooks / "pre-commit").read_bytes() == (SRC / "pre-commit").read_bytes()
    assert (repo_hooks / "pre-commit-legacy").read_text(encoding="utf-8").startswith("#!/bin/sh")

    (repo / "file.txt").write_text("clean\n", encoding="utf-8")
    run(["git", "add", "file.txt"], cwd=repo, env=env)
    result = run(["git", "commit", "-qm", "test"], cwd=repo, env=env, check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert legacy_log.read_text(encoding="utf-8").splitlines() == ["run"]


@pytest.mark.parametrize("hook_name", ["pre-commit", "commit-msg"])
@pytest.mark.parametrize("kind", ["directory", "dangling_symlink"])
def test_setup_sh_rejects_non_regular_active_hook(tmp_path, hook_name, kind):
    home, hooks, env = make_install(tmp_path, "#!/bin/sh\nexit 0\n")
    active_path = hooks / hook_name
    if active_path.exists() or active_path.is_symlink():
        active_path.unlink()
    if kind == "directory":
        active_path.mkdir()
    else:
        os.symlink("missing-active-target", active_path)

    result = run([SRC / "setup.sh", "--hook-only"], cwd=SRC, env=env, check=False)

    assert result.returncode != 0
    assert "not a regular file" in result.stderr
    if kind == "directory":
        assert active_path.is_dir()
        assert list(active_path.iterdir()) == []
    else:
        assert active_path.is_symlink()
        assert not active_path.exists()
