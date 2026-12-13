#!/bin/bash
# Idempotent: safe to re-run after pulling changes. Also run inside sbx sandboxes
# by sandbox-setup/setup.py, so it must cope with a home directory it didn't set up.

set -o errexit
set -o pipefail
set -o nounset

DOTFILE_REPO="$( readlink -f "$( dirname "$0")")"

# link SRC DEST: create/refresh a symlink. A real file already at DEST is moved
# to DEST.bak first (never overwriting an earlier backup).
link() {
  local src="$1" dest="$2"
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    if [ -e "$dest.bak" ]; then
      echo "error: $dest is not a symlink and $dest.bak already exists; sort them out by hand" >&2
      return 1
    fi
    mv "$dest" "$dest.bak"
    echo "moved existing $dest to $dest.bak"
  fi
  ln -sfn "$src" "$dest"
}

# unlink_stale DEST: remove a symlink left behind by an older version of this
# script, i.e. one that is dangling or that points into this repo.
unlink_stale() {
  local dest="$1"
  [ -L "$dest" ] || return 0
  local target
  target="$(readlink -f "$dest" || true)"
  if [ ! -e "$dest" ] || [[ "$target" == "$DOTFILE_REPO"/* ]]; then
    rm "$dest"
    echo "removed stale link $dest"
  fi
}

# install_nvim_release: upstream's release tarball into /opt/nvim, linked from
# /usr/local/bin. Re-runs skip the download when that is already the latest release.
install_nvim_release() {
  local arch tag current tmp
  case "$(uname -m)" in
    x86_64) arch=x86_64;;
    aarch64) arch=arm64;;
    *) echo "error: neovim publishes no release build for $(uname -m)" >&2; return 1;;
  esac
  tag="$(curl -fsSIL -o /dev/null -w '%{url_effective}' https://github.com/neovim/neovim/releases/latest)"
  tag="${tag##*/}"
  if [ -x /opt/nvim/bin/nvim ]; then
    current="$(/opt/nvim/bin/nvim --version | awk 'NR == 1 {print $2}')"
    if [ "$current" = "$tag" ]; then return 0; fi
  fi
  tmp="$(mktemp -d)"
  curl -fsSL "https://github.com/neovim/neovim/releases/download/$tag/nvim-linux-$arch.tar.gz" | tar -xz -C "$tmp"
  sudo rm -rf /opt/nvim
  sudo mv "$tmp/nvim-linux-$arch" /opt/nvim
  sudo chown -R root:root /opt/nvim
  rmdir "$tmp"
  sudo ln -sfn /opt/nvim/bin/nvim /usr/local/bin/nvim
  echo "installed neovim $tag to /opt/nvim"
}

# uses_wayland: a compositor is reachable, judged the way a Wayland client finds one: a
# socket under XDG_RUNTIME_DIR. WAYLAND_DISPLAY alone is wrong both ways. A docker sandbox
# inherits it from the host with nothing behind it, and an ssh session into a desktop has
# no WAYLAND_DISPLAY at all but does have the socket.
uses_wayland() {
  local dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" name="${WAYLAND_DISPLAY:-}" sock
  case "$name" in
    /*) [ -S "$name" ]; return;;
    ?*) [ -S "$dir/$name" ]; return;;
  esac
  for sock in "$dir"/wayland-[0-9]*; do
    [ -S "$sock" ] && return 0
  done
  return 1
}

# ---- bash ------------------------------------------------------------------
# A machine's existing .bashrc is kept as ~/.bashrc.noninteractive.local rather
# than backed up into oblivion. The repo .bashrc sources that before its
# interactive-only guard, so every line in it keeps running for every shell,
# exactly as it did when it was ~/.bashrc -- the safe default if nobody acts on
# the notice below. An untouched Ubuntu default has nothing worth keeping.
if [ -f ~/.bashrc ] && [ ! -L ~/.bashrc ]; then
  if [ -f /etc/skel/.bashrc ] && cmp -s ~/.bashrc /etc/skel/.bashrc; then
    rm ~/.bashrc
  elif [ -e ~/.bashrc.noninteractive.local ]; then
    echo "error: ~/.bashrc is not managed yet and ~/.bashrc.noninteractive.local already exists;" >&2
    echo "  merge them by hand" >&2
    exit 1
  else
    mv ~/.bashrc ~/.bashrc.noninteractive.local
    echo "moved existing ~/.bashrc to ~/.bashrc.noninteractive.local, which the repo .bashrc"
    echo "  sources for every shell, interactive or not -- nothing stops running. To make"
    echo "  non-interactive shells cheaper, delete from it whatever the repo .bashrc now"
    echo "  covers (often: all of it) and move the interactive-only rest -- prompt, aliases,"
    echo "  completions, slow toolchain init -- to ~/.bashrc.local, which is sourced last."
  fi
fi
link "$DOTFILE_REPO/.bashrc" ~/.bashrc
link "$DOTFILE_REPO/.bash_aliases" ~/.bash_aliases
link "$DOTFILE_REPO/.inputrc" ~/.inputrc

# ~/.profile is what makes a *login* shell read ~/.bashrc at all -- without it an
# `ssh host`, a console login or a desktop session gets none of the above. Same
# migration rule as .bashrc: whatever was there keeps loading, from a .local file.
if [ -f ~/.profile ] && [ ! -L ~/.profile ]; then
  if [ -f /etc/skel/.profile ] && cmp -s ~/.profile /etc/skel/.profile; then
    rm ~/.profile
  elif [ -e ~/.profile.local ]; then
    echo "error: ~/.profile is not managed yet and ~/.profile.local already exists; merge them by hand" >&2
    exit 1
  else
    mv ~/.profile ~/.profile.local
    echo "moved existing ~/.profile to ~/.profile.local (sourced at the end of the repo .profile)"
  fi
fi
link "$DOTFILE_REPO/.profile" ~/.profile

# bash reads either of these *instead of* ~/.profile, so one lying around silently
# shadows the link just made.
for shadowing in ~/.bash_profile ~/.bash_login; do
  if [ -e "$shadowing" ]; then
    echo "warning: $shadowing exists; bash reads it instead of ~/.profile, so the repo" >&2
    echo "  .profile will not run. Merge it into ~/.profile.local and delete it." >&2
  fi
done

# ---- neovim ----------------------------------------------------------------
mkdir -p ~/.config
link "$DOTFILE_REPO/nvim" ~/.config/nvim

# Leftovers from when this repo managed vim and screen (commit 7e9e29d and earlier).
unlink_stale ~/.vimrc
unlink_stale ~/.vim/ftplugin
unlink_stale ~/.screenrc
if [ -e ~/.vim ] || [ -e ~/.viminfo ]; then
  echo "note: vim is no longer managed here; its old plugins and state can go:  rm -rf ~/.vim ~/.viminfo"
fi

# ---- tmux ------------------------------------------------------------------
link "$DOTFILE_REPO/.tmux.conf" ~/.tmux.conf

# ---- ssh -------------------------------------------------------------------
# Append only the keys that aren't already present. Not on macOS: nothing there has
# asked for inbound ssh, and the Mac may be an employer's.
case "$OSTYPE" in
  darwin*) ;;
  *)
    mkdir -p ~/.ssh
    touch ~/.ssh/authorized_keys
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      grep -qxF -- "$key" ~/.ssh/authorized_keys || echo "$key" >>~/.ssh/authorized_keys
    done <"$DOTFILE_REPO/authorized_keys"
    ;;
esac

# ---- packages --------------------------------------------------------------
# Everything above only touches $HOME. From here on it is apt, snap, sudoers and desktop
# settings.
# The test suite sets DOTFILES_SKIP_PACKAGES=1 to run the link and migration
# logic against throwaway homes without changing the machine.
if [ "${DOTFILES_SKIP_PACKAGES:-}" = 1 ]; then
  echo "skipping packages (DOTFILES_SKIP_PACKAGES=1)"
  exit 0
fi
# The rest is apt, snap and GNOME. On macOS the tools come from Homebrew, which needs no
# sudo, or from release tarballs under ~/.local; the README's macOS section has both.
case "$OSTYPE" in darwin*)
  echo "macOS: dotfiles linked. For the tools: brew bundle --file=\"$DOTFILE_REPO/Brewfile\""
  exit 0;;
esac
# flake8: linter run by nvim-lint.  xclip: clipboard provider for neovim's 'clipboard'
# option on X11.  ripgrep: the file lister and grepprg behind ctrlp in init.vim.
# tmux: reads the .tmux.conf linked above.  fontconfig and xz-utils: fc-cache/fc-list
# and the .tar.xz unpack for the Hack Nerd Font install below.
packages=(python3-pip-whl curl openssh-server flake8 xclip ripgrep tmux fontconfig xz-utils)
# wl-clipboard, the Wayland clipboard provider, only where a compositor answers. neovim
# picks wl-copy whenever WAYLAND_DISPLAY is set, and in a docker sandbox that variable
# leaks in from the host with no socket behind it, so every yank ended in a clipboard
# error. Without wl-copy neovim moves on to xclip, or to no provider at all.
if uses_wayland; then
  packages+=(wl-clipboard)
fi
sudo apt-get update
sudo apt-get install -y "${packages[@]}"
if ! uses_wayland && dpkg -s wl-clipboard >/dev/null 2>&1; then
  sudo apt-get remove -y wl-clipboard
  echo "removed wl-clipboard: no Wayland socket on this machine"
fi
# neovim: the apt package is old enough to break render-markdown, so use upstream's
# release build. The snap is that build plus auto-updates. Where there is no snapd, as
# in docker sandboxes with no systemd or squashfs, unpack the same tarball instead.
# Either way the apt package goes first. /snap/bin comes after /usr/bin in PATH, so a
# leftover would shadow the snap and become the EDITOR .bashrc picks up.
sudo apt-get remove -y neovim
if command -v snap >/dev/null 2>&1; then
  sudo snap install nvim --classic
  NVIM=/snap/bin/nvim
else
  install_nvim_release
  NVIM=/usr/local/bin/nvim
fi
# sudo's env_reset hides EDITOR from visudo and `sudo crontab -e`, so tell sudo about
# the editor directly. sudoedit_follow lets `sudo -e` edit through symlinks. The file is
# checked with visudo before it lands: a sudoers.d file with a syntax error locks sudo out.
sudoers_editor="$(mktemp)"
printf 'Defaults sudoedit_follow\nDefaults editor=%s\n' "$NVIM" >"$sudoers_editor"
# sudo-rs, the default sudo since Ubuntu 25.10, knows editor= but not sudoedit_follow.
if ! sudo visudo -cqf "$sudoers_editor" 2>/dev/null; then
  printf 'Defaults editor=%s\n' "$NVIM" >"$sudoers_editor"
  sudo visudo -cqf "$sudoers_editor"
fi
if ! sudo cmp -s "$sudoers_editor" /etc/sudoers.d/10-editor; then
  sudo install -m 0440 -o root -g root "$sudoers_editor" /etc/sudoers.d/10-editor
  echo "installed /etc/sudoers.d/10-editor"
fi
rm -f "$sudoers_editor"
# Root's own shells (sudo -i, sudo -s) read /root/.inputrc, so give root the same
# case-insensitive completion. A copy rather than a link: root should not depend
# on a user's home directory staying where it is.
if ! sudo cmp -s "$DOTFILE_REPO/.inputrc" /root/.inputrc; then
  sudo install -m 0644 "$DOTFILE_REPO/.inputrc" /root/.inputrc
  echo "installed /root/.inputrc"
fi
# Install/refresh vim-plug plugins non-interactively
nvim --headless +'PlugInstall --sync' +qall
# Hack Nerd Font: Hack plus the glyph icons tmux status lines and neovim plugins draw.
# fontconfig knows no versions, so presence is the skip test; to force a re-download,
# delete /usr/local/share/fonts/hack-nerd-font and re-run.
if ! fc-list : family | grep -q "Hack Nerd Font"; then
  font_tmp="$(mktemp -d)"
  curl -fsSL https://github.com/ryanoasis/nerd-fonts/releases/download/v3.4.0/Hack.tar.xz \
    | tar -xJ -C "$font_tmp"
  sudo mkdir -p /usr/local/share/fonts/hack-nerd-font
  sudo install -m 0644 "$font_tmp"/*.ttf /usr/local/share/fonts/hack-nerd-font/
  rm -rf "$font_tmp"
  sudo fc-cache -f >/dev/null
  echo "installed Hack Nerd Font to /usr/local/share/fonts/hack-nerd-font"
fi
# GNOME Terminal takes Alt-1..9 for its own tabs before tmux can see them, and .tmux.conf
# wants them for its tabs. Only where GNOME Terminal is installed, as its schema shows.
# gsettings writes through the session bus; outside a desktop session (ssh, a test run)
# there is none, so start one for each call. dbus prints its activation log to stderr.
gsettings_cmd=(gsettings)
if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-run-session >/dev/null 2>&1; then
  gsettings_cmd=(dbus-run-session -- gsettings)
fi
terminal_keys="org.gnome.Terminal.Legacy.Keybindings:/org/gnome/terminal/legacy/keybindings/"
if command -v gsettings >/dev/null 2>&1 \
   && "${gsettings_cmd[@]}" list-relocatable-schemas 2>/dev/null | grep -qx org.gnome.Terminal.Legacy.Keybindings; then
  for n in 1 2 3 4 5 6 7 8 9; do
    if [ "$("${gsettings_cmd[@]}" get "$terminal_keys" "switch-to-tab-$n" 2>/dev/null)" != "'disabled'" ]; then
      "${gsettings_cmd[@]}" set "$terminal_keys" "switch-to-tab-$n" disabled 2>/dev/null
      echo "gnome-terminal: Alt-$n handed to tmux"
    fi
  done
fi
# Point GNOME Terminal's default profile at the font installed above. tmux and neovim
# render in whatever the terminal uses, so this is the only place the font is set. The
# size already in the profile is kept; 'Monospace 12', the schema default, is what the
# font key holds when the profile still follows the system font.
if command -v gsettings >/dev/null 2>&1 \
   && "${gsettings_cmd[@]}" list-relocatable-schemas 2>/dev/null | grep -qx org.gnome.Terminal.Legacy.Profile; then
  profile_uuid="$("${gsettings_cmd[@]}" get org.gnome.Terminal.ProfilesList default 2>/dev/null | tr -d "'")"
  if [ -n "$profile_uuid" ]; then
    profile="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$profile_uuid/"
    font="$("${gsettings_cmd[@]}" get "$profile" font | tr -d "'")"
    # The standard variant, not Mono: its icons keep their full width. The pattern pins
    # the family exactly, so a profile left on Mono or Propo is moved off it.
    if [[ "$font" != "Hack Nerd Font "[0-9]* ]]; then
      size="${font##* }"
      [[ "$size" =~ ^[0-9.]+$ ]] || size=12
      "${gsettings_cmd[@]}" set "$profile" font "Hack Nerd Font $size"
      "${gsettings_cmd[@]}" set "$profile" use-system-font false
      echo "gnome-terminal: font set to Hack Nerd Font $size"
    fi
  fi
fi
# rust-analyzer for neovim's rust LSP. rustup is per-user, so there's no apt package;
# skip quietly on machines without rust.
if command -v rustup >/dev/null 2>&1; then
  rustup component add rust-analyzer rust-src || echo "warning: could not install rust-analyzer" >&2
fi
