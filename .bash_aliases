# Aliases and small functions, sourced by .bashrc (linked from the dot-files repo).

# `.. 3` goes up three directories in a single cd, so `cd -` comes straight back.
function .. {
  local path=. i
  for ((i = 0; i < ${1:-1}; i++)); do
    path+=/..
  done
  cd "$path" || return
}

function mcd() {
  mkdir -p "$1" && cd "$1";
}

if command -v nvim >/dev/null 2>&1; then
  alias n='nvim'
  alias vi='nvim'
  alias vim='nvim'
fi

# Print this machine's addresses, then serve the current directory over HTTP
case "$OSTYPE" in
    darwin*) alias serve='ifconfig | grep inet; python3 -m http.server';;
    *) alias serve='ip addr | grep inet; python3 -m http.server';;
esac

# 30 most-used commands from history
alias freq='cut -f1 -d" " ~/.bash_history | sort | uniq -c | sort -nr | head -n 30'

# color support of ls and grep
# BSD ls on macOS: -G colors when stdout is a terminal
case "$OSTYPE" in
    darwin*) alias ls='ls -G';;
    *) [ -x /usr/bin/dircolors ] && alias ls='ls --color=auto';;
esac
if alias ls >/dev/null 2>&1; then
    alias grep='grep --color=auto'
    alias fgrep='fgrep --color=auto'
    alias egrep='egrep --color=auto'
fi

alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'

# Add an "alert" alias for long running commands.  Use like so:
#   sleep 10; alert
# Normal urgency: GNOME shows a banner for it, where low urgency can land straight in the tray.
# macOS has no notify-send; osascript shows the banner, titled done or failed. The command
# reaches AppleScript as an argument, so its quotes need no escaping.
case "$OSTYPE" in darwin*)
alias alert='osascript -e "on run a" -e "display notification (item 2 of a) with title (item 1 of a)" -e "end run" "$([ $? = 0 ] && echo done || echo failed)" "$(history|tail -n1|sed -E -e '\''s/^[[:space:]]*[0-9]+[[:space:]]*//;s/[[:space:]]*[;&|]+[[:space:]]*alert$//'\'')"';;
*)
alias alert='notify-send --urgency=normal -i "$([ $? = 0 ] && echo terminal || echo error)" "$(history|tail -n1|sed -E -e '\''s/^[[:space:]]*[0-9]+[[:space:]]*//;s/[[:space:]]*[;&|]+[[:space:]]*alert$//'\'')"';;
esac

alias gl='git log --oneline --decorate --graph --all'
alias gsh='git show'
