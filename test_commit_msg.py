import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

SRC = Path(__file__).resolve().parent
EMOJI = "\U0001F600"   # grinning face
CHECK = "\u2705"       # white heavy check mark


def run(repo, env, *args, check=True, extra_env=None):
    command_env = env if extra_env is None else dict(env, **extra_env)
    return subprocess.run(
        ["git", *args],
        cwd=repo,
        env=command_env,
        check=check,
        capture_output=True,
        text=True,
    )


def write_executable(path, content):
    path.write_text(content, encoding="utf-8")
    path.chmod(0o755)


@pytest.fixture
def repo(tmp_path):
    home = tmp_path / "home"
    hooks = home / ".git_hooks"
    hooks.mkdir(parents=True)
    for name in ("commit-msg", "detect_emoji.py"):
        shutil.copy(SRC / name, hooks / name)
    env = dict(
        os.environ,
        HOME=str(home),
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=str(home / ".gitconfig"),
    )
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(name, None)
    repo = tmp_path / "repo"
    repo.mkdir()
    run(repo, env, "init", "-q")
    run(repo, env, "config", "user.name", "test")
    run(repo, env, "config", "user.email", "test@example.test")
    run(repo, env, "config", "core.hooksPath", str(hooks))
    return repo, hooks, env


def stage_clean_file(repo, env):
    (repo / "file.txt").write_text("clean\n", encoding="utf-8")
    run(repo, env, "add", "file.txt")


def commit_message(repo, env):
    return run(repo, env, "log", "-1", "--format=%B").stdout.strip()


def test_cleans_final_m_message(repo):
    repo, hooks, env = repo
    stage_clean_file(repo, env)
    result = run(
        repo,
        env,
        "commit",
        "-qm",
        f"subject{EMOJI}one",
        "-m",
        f"body{CHECK}two",
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert commit_message(repo, env) == "subjectone\n\nbodytwo"


def test_cleans_message_after_editor(repo):
    repo, hooks, env = repo
    editor = repo.parent / "editor.sh"
    write_executable(
        editor,
        f"#!/bin/sh\nprintf '%s\\n' 'editor{EMOJI}message' > \"$1\"\n",
    )
    stage_clean_file(repo, env)
    result = run(
        repo,
        env,
        "commit",
        "-q",
        check=False,
        extra_env={"GIT_EDITOR": str(editor)},
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert commit_message(repo, env) == "editormessage"


def test_format_cleanup_repairs_stranded_space(repo):
    repo, hooks, env = repo
    stage_clean_file(repo, env)
    result = run(
        repo,
        env,
        "commit",
        "-qm",
        f"fix bug {EMOJI}, then ship",
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert commit_message(repo, env) == "fix bug, then ship"


def test_local_hook_runs_once_before_cleaning(repo):
    repo, hooks, env = repo
    local_log = repo.parent / "local-hook-calls"
    write_executable(
        repo / ".git" / "hooks" / "commit-msg",
        f"#!/bin/sh\nprintf 'run\\n' >> {shlex.quote(str(local_log))}\n"
        f"printf '%s\\n' 'local{EMOJI}message' > \"$1\"\n",
    )
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", "initial", check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert local_log.read_text(encoding="utf-8").splitlines() == ["run"]
    assert commit_message(repo, env) == "localmessage"


def test_local_hook_failure_blocks_commit(repo):
    repo, hooks, env = repo
    stage_clean_file(repo, env)
    run(repo, env, "commit", "-qm", "initial")
    write_executable(repo / ".git" / "hooks" / "commit-msg", "#!/bin/sh\nexit 3\n")
    (repo / "second.txt").write_text("second\n", encoding="utf-8")
    run(repo, env, "add", "second.txt")
    before = run(repo, env, "rev-parse", "HEAD").stdout.strip()

    result = run(repo, env, "commit", "-qm", "second", check=False)
    assert result.returncode != 0
    assert run(repo, env, "rev-parse", "HEAD").stdout.strip() == before


def test_no_verify_bypasses_message_cleaning(repo):
    repo, hooks, env = repo
    stage_clean_file(repo, env)
    result = run(
        repo,
        env,
        "commit",
        "-q",
        "--no-verify",
        "-m",
        f"keep{EMOJI}message",
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert commit_message(repo, env) == f"keep{EMOJI}message"


def test_duplicate_emoji_legacy_is_skipped(repo):
    repo, hooks, env = repo
    legacy_log = repo.parent / "duplicate-legacy-calls"
    write_executable(
        hooks / "commit-msg-legacy",
        f"#!/bin/sh\n# Portable Git commit-msg hook (test fixture)\n"
        f"SCRIPT_PATH=\"$HOME/.git_hooks/detect_emoji.py\"\n"
        f"if [ -n \"${{PYTHON_BIN:-}}\" ]; then\n"
        f"    \"$PYTHON_BIN\" \"$SCRIPT_PATH\" -q --fix -- \"$1\"\n"
        f"fi\n"
        f"printf 'run\\n' >> {shlex.quote(str(legacy_log))}\n"
        f"printf '%s\\n' 'legacy{EMOJI}message' > \"$1\"\n",
    )
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", f"clean{EMOJI}message", check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert not legacy_log.exists()
    assert commit_message(repo, env) == "cleanmessage"


def test_numbered_legacy_runs_before_cleaning(repo):
    repo, hooks, env = repo
    legacy_log = repo.parent / "numbered-legacy-calls"
    write_executable(
        hooks / "commit-msg-legacy.1",
        f"#!/bin/sh\n# Portable Git commit-msg hook (comment only)\n"
        f"# detect_emoji.py --fix appears only in comments.\n"
        f"printf 'run\\n' >> {shlex.quote(str(legacy_log))}\n"
        f"printf '%s\\n' 'numbered{EMOJI}message' > \"$1\"\n",
    )
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", "initial", check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert legacy_log.read_text(encoding="utf-8").splitlines() == ["run"]
    assert commit_message(repo, env) == "numberedmessage"


def test_emdash_sibling_runs_before_cleaning(repo):
    repo, hooks, env = repo
    emdash_log = repo.parent / "emdash-sibling-calls"
    write_executable(
        hooks / "commit-msg-emdash",
        f"#!/bin/sh\nprintf 'run\\n' >> {shlex.quote(str(emdash_log))}\n"
        f"printf '%s\\n' 'sibling{EMOJI}message' > \"$1\"\n",
    )
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", "initial", check=False)
    assert result.returncode == 0, result.stdout + result.stderr
    assert emdash_log.read_text(encoding="utf-8").splitlines() == ["run"]
    assert commit_message(repo, env) == "siblingmessage"


def test_verification_failure_blocks_commit(repo):
    repo, hooks, env = repo
    (hooks / "detect_emoji.py").write_text(
        "import sys\n"
        "if '--help' in sys.argv:\n"
        "    sys.exit(0)\n"
        "if '--fix' in sys.argv:\n"
        "    sys.exit(0)\n"
        "sys.exit(1)\n",
        encoding="utf-8",
    )
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", "message", check=False)
    assert result.returncode != 0
    assert run(repo, env, "rev-parse", "--verify", "HEAD", check=False).returncode != 0


def test_non_utf8_message_blocks_commit(repo):
    repo, hooks, env = repo
    message_file = repo.parent / "invalid-message.txt"
    message_file.write_bytes(b"invalid\xff" + EMOJI.encode("utf-8") + b"\n")
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-q", "-F", str(message_file), check=False)
    assert result.returncode != 0
    assert "UTF-8" in result.stderr
    assert run(repo, env, "rev-parse", "--verify", "HEAD", check=False).returncode != 0


def test_missing_scanner_blocks_commit(repo):
    repo, hooks, env = repo
    (hooks / "detect_emoji.py").unlink()
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", f"dirty{EMOJI}message", check=False)
    assert result.returncode != 0
    assert "detect_emoji.py not found" in result.stderr
    assert run(repo, env, "rev-parse", "--verify", "HEAD", check=False).returncode != 0


def test_broken_scanner_blocks_commit(repo):
    repo, hooks, env = repo
    (hooks / "detect_emoji.py").write_text("import sys\nsys.exit(2)\n", encoding="utf-8")
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", f"dirty{EMOJI}message", check=False)
    assert result.returncode != 0
    assert "cannot run" in result.stderr
    assert run(repo, env, "rev-parse", "--verify", "HEAD", check=False).returncode != 0


def test_fix_failure_blocks_commit(repo):
    repo, hooks, env = repo
    (hooks / "detect_emoji.py").write_text(
        "import sys\n"
        "if '--help' in sys.argv:\n"
        "    sys.exit(0)\n"
        "if '--fix' in sys.argv:\n"
        "    sys.exit(2)\n"
        "sys.exit(1)\n",
        encoding="utf-8",
    )
    stage_clean_file(repo, env)
    result = run(repo, env, "commit", "-qm", f"dirty{EMOJI}message", check=False)
    assert result.returncode != 0
    assert "could not clean" in result.stderr
    assert run(repo, env, "rev-parse", "--verify", "HEAD", check=False).returncode != 0


def test_symlinked_message_file_blocks_commit(repo):
    repo, hooks, env = repo
    target = repo.parent / "dirty-message-target.txt"
    target.write_text(f"target{EMOJI}message\n", encoding="utf-8")
    write_executable(
        repo / ".git" / "hooks" / "commit-msg",
        "#!/bin/sh\nrm -f \"$1\"\nln -s \"$MESSAGE_TARGET\" \"$1\"\n",
    )
    stage_clean_file(repo, env)
    result = run(
        repo,
        env,
        "commit",
        "-qm",
        "initial",
        check=False,
        extra_env={"MESSAGE_TARGET": str(target)},
    )
    assert result.returncode != 0
    assert "regular file" in result.stderr
    assert run(repo, env, "rev-parse", "--verify", "HEAD", check=False).returncode != 0
