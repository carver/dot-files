"""The repo .bashrc, reached the ways bash reaches it: a plain script, an interactive shell."""

import os
import shutil

from conftest import DARWIN, NO_HOMEBREW, REPO, Shell, darwin_only, path_without, require


def test_editor_vars_are_the_absolute_nvim_path(home):
    nvim = require("nvim")
    out = Shell(home).out('echo "$SUDO_EDITOR" "$EDITOR" "$VISUAL"')
    assert out.split() == [nvim] * 3
    assert nvim.startswith("/")


def test_editor_vars_stay_unset_without_nvim(home):
    sh = Shell(home, path=path_without("nvim"))
    out = sh.out('echo "${SUDO_EDITOR-unset} ${EDITOR-unset} ${VISUAL-unset}"', env=NO_HOMEBREW)
    assert out == "unset unset unset"


def test_editor_is_found_in_a_directory_bashrc_adds_to_path(home):
    """nvim unpacked under ~/.local, as on a machine with no package manager to ask."""
    local_bin = home / ".local" / "bin"
    local_bin.mkdir(parents=True)
    nvim = local_bin / "nvim"
    nvim.write_text("#!/bin/sh\n")
    nvim.chmod(0o755)
    sh = Shell(home, path=path_without("nvim"))
    assert sh.out('echo "$SUDO_EDITOR" "$EDITOR" "$VISUAL"').split() == [str(nvim)] * 3


def test_helpers_do_not_leak(home):
    out = Shell(home).out('echo "${_nvim-unset}"; declare -F _path_add || echo no-function')
    assert out.split("\n") == ["unset", "no-function"]


def test_local_bin_leads_path(home):
    parts = Shell(home).out('echo "$PATH"').split(":")
    assert parts[0] == f"{home}/.local/bin"
    assert parts[-1] == f"{home}/go/bin"


def test_path_has_no_duplicates_when_sourced_twice(home):
    """A login shell reads .bashrc through .profile and again directly. A fixed starting
    PATH, since the inherited one may already repeat itself (GitHub's runners do)."""
    sh = Shell(home, path="/usr/local/bin:/usr/bin:/bin")
    parts = sh.out(f'source {REPO}/.bashrc\necho "$PATH"').split(":")
    assert len(parts) == len(set(parts)), parts


@darwin_only
def test_login_shell_keeps_local_bin_and_homebrew_ahead_of_the_system(installed_home):
    """/etc/profile runs path_helper in every login shell, which puts /usr/bin and the
    other system directories first. A tmux pane is a login shell inside a login shell, so
    there the inherited entries would otherwise all land behind them."""
    brew = installed_home / "brew"
    (brew / "bin").mkdir(parents=True)
    lead = [f"{installed_home}/.local/bin", f"{brew}/bin", f"{brew}/sbin"]
    sh = Shell(installed_home, path="/usr/bin:/bin")
    inner = sh.out('bash --login -c \'echo "$PATH"\'', mode="login", env={"HOMEBREW_PREFIX": str(brew)})
    assert inner.split(":")[:3] == lead
    assert len(inner.split(":")) == len(set(inner.split(":"))), inner


@darwin_only
def test_login_shell_keeps_local_bin_first_on_a_mac_without_homebrew(installed_home):
    sh = Shell(installed_home, path="/usr/bin:/bin")
    inner = sh.out('bash --login -c \'echo "$PATH"\'', mode="login", env=NO_HOMEBREW)
    assert inner.split(":")[0] == f"{installed_home}/.local/bin"


@darwin_only
def test_sourcing_bashrc_again_in_a_login_shell_keeps_a_venv_first(installed_home):
    sh = Shell(installed_home, path="/usr/bin:/bin")
    out = sh.out('PATH="/some/venv/bin:$PATH"\n. ~/.bashrc\necho "$PATH"', mode="login", env=NO_HOMEBREW)
    assert out.split(":")[0] == "/some/venv/bin"


def test_homebrew_joins_path_behind_local_bin(home):
    brew = home / "brew"
    (brew / "bin").mkdir(parents=True)
    sh = Shell(home, path="/usr/bin:/bin")
    parts = sh.out('echo "$PATH"', env={"HOMEBREW_PREFIX": str(brew)}).split(":")
    assert parts[:4] == [f"{home}/.local/bin", f"{brew}/bin", f"{brew}/sbin", "/usr/bin"]


def test_a_shell_that_is_not_a_macos_login_shell_keeps_the_inherited_order(home):
    """Only a macOS login shell has been through path_helper. Anywhere else, what the
    parent put first stays first: an activated venv, say."""
    inherited = f"/some/venv/bin:{home}/.local/bin:/usr/bin:/bin"
    sh = Shell(home, path=inherited)
    assert sh.out('echo "$PATH"', env=NO_HOMEBREW).split(":")[:2] == ["/some/venv/bin", f"{home}/.local/bin"]


def test_apple_bash_keeps_quiet_about_zsh(home):
    """Apple's bash prints three lines about zsh in every interactive shell without it."""
    expected = "1" if DARWIN else "unset"
    assert Shell(home).out('echo "${BASH_SILENCE_DEPRECATION_WARNING-unset}"') == expected


def test_home_bin_only_when_present(home):
    assert f"{home}/bin" not in Shell(home).out('echo "$PATH"').split(":")
    (home / "bin").mkdir()
    assert Shell(home).out('echo "$PATH"').split(":")[0] == f"{home}/bin"


def test_virtiofs_cache_is_off(home):
    assert Shell(home).out('echo "$DOCKER_SANDBOXES_ENABLE_VIRTIOFS_CACHE"') == "0"


def test_script_shell_stops_at_the_interactive_guard(home):
    out = Shell(home).out(
        'alias | wc -l; echo "${HISTCONTROL-unset}"; shopt -q histappend && echo on || echo off')
    assert out.split("\n") == ["0", "unset", "off"]


def test_noninteractive_local_reaches_scripts(home):
    (home / ".bashrc.noninteractive.local").write_text("export FROM_EVERY_SHELL=1\n")
    assert Shell(home).out('echo "${FROM_EVERY_SHELL-unset}"') == "1"


def test_interactive_local_is_interactive_only(home):
    (home / ".bashrc.local").write_text("export FROM_TERMINAL=1\n")
    sh = Shell(home)
    assert sh.out('echo "${FROM_TERMINAL-unset}"') == "unset"
    assert sh.out('echo "${FROM_TERMINAL-unset}"', mode="interactive") == "1"


def test_interactive_local_has_the_last_word(home):
    (home / ".bashrc.local").write_text("PS1='mine$ '\n")
    assert Shell(home).run('printf %s "$PS1"', mode="interactive").stdout == "mine$ "


def test_noninteractive_local_loses_ps1_to_the_repo(home):
    """The README warns about this ordering; the test pins it down."""
    (home / ".bashrc.noninteractive.local").write_text("PS1='mine$ '\n")
    assert Shell(home).out('printf %s "$PS1"', mode="interactive") != "mine$ "


def test_interactive_history_settings(home):
    out = Shell(home).out(
        'echo "$HISTCONTROL $HISTSIZE $HISTFILESIZE"; shopt -q histappend && echo on', mode="interactive")
    assert out.split("\n") == ["ignoreboth 10000 20000", "on"]


def test_prompt_is_colored_on_a_color_terminal(home):
    ps1 = Shell(home).out('printf %s "$PS1"', mode="interactive")
    assert r"\u@\h" in ps1 and r"\w" in ps1
    assert r"\033[01;32m" in ps1
    assert ps1.startswith(r"\[\e]0;"), "xterm title escape comes first"


def test_prompt_is_plain_on_a_dumb_terminal(home):
    ps1 = Shell(home).run('printf %s "$PS1"', mode="interactive", env={"TERM": "vt100"}).stdout
    assert ps1 == r"${debian_chroot:+($debian_chroot)}\u@\h:\w\$ "


def test_interactive_shell_loads_aliases(installed_home):
    assert Shell(installed_home).out("alias ll", mode="interactive") == "alias ll='ls -alF'"


def test_rustflags_stay_unset_with_rustc(home, tmp_path):
    # A RUSTFLAGS here would make local builds differ from CI's, and every tool that
    # sets its own (cargo-mutants' cap_lints) would rebuild each dependency.
    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    rustc = fake_bin / "rustc"
    rustc.write_text("#!/bin/sh\n")
    rustc.chmod(0o755)
    with_rustc = Shell(home, path=f"{fake_bin}:{path_without('rustc')}")
    assert with_rustc.out('echo "${RUSTFLAGS-unset}"', mode="interactive") == "unset"
