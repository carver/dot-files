"""The test harness itself: what clean_env hands the shells a test starts."""

import pytest

from conftest import Shell

# agent-commit-gate keeps a variable out of a check when one of its name's `_`-separated
# parts, in any case, is one of these.
SECRET_PARTS = {"KEY", "TOKEN", "SECRET", "PASSWORD", "PASS"}


def secret_named(names):
    return [n for n in names if SECRET_PARTS & set(n.upper().split("_"))]


@pytest.mark.parametrize("mode", ["login", "interactive"])
def test_a_shell_started_under_a_check_gets_no_secret(installed_home, monkeypatch, mode):
    # As in a commit check. Only names are listed, never values.
    monkeypatch.setenv("AGENT_SECRETS_FILE", "")
    names = Shell(installed_home).out("compgen -e", mode=mode).split()
    assert secret_named(names) == []


@pytest.mark.parametrize("value, seen", [
    (None, "unset"),
    ("", ""),
    ("/tmp/a-test-secrets-file.sh", "/tmp/a-test-secrets-file.sh"),
])
def test_a_shell_sees_agent_secrets_file_as_the_test_had_it(home, monkeypatch, value, seen):
    if value is None:
        monkeypatch.delenv("AGENT_SECRETS_FILE", raising=False)
    else:
        monkeypatch.setenv("AGENT_SECRETS_FILE", value)
    assert Shell(home).run('printf %s "${AGENT_SECRETS_FILE-unset}"').stdout == seen
