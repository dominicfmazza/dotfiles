# .zshrc runs for an INTERACTIVE shell only.
#
# Every zsh file lives in $HOME. ZDOTDIR is not set on purpose: a ZDOTDIR
# moves where zsh looks for .zprofile and .zshrc, and setting it correctly
# requires a $HOME/.zshenv anyway. Keeping the files in $HOME removes that
# whole ordering trap.

# ssh() sets SHPOOL_ATTACH for a host in SHPOOL_HOSTS. A failed exec ends
# an interactive zsh, so check both commands first. .zprofile sets PATH.
if [[ -o interactive && -n $SHPOOL_ATTACH && -z $SHPOOL_SESSION_NAME ]]; then
  if (( $+commands[shpool-attach] && $+commands[shpool] )); then
    exec shpool-attach
  fi
  print -u2 "zsh: shpool or shpool-attach is missing, so no shpool session."
  unset SHPOOL_ATTACH
fi

# nvim-open edits in the parent Neovim from a terminal, or starts nvim.
if (( $+commands[nvim] )); then
  export EDITOR=nvim-open
  export MANPAGER='nvim-open --man'
fi

# On an SSH host, oob-open sends a link to the local browser.
export BROWSER=oob-open
export NPM_PACKAGES="${HOME}/.npm-packages"
export PATH="$NPM_PACKAGES/bin:$PATH"

# The zfunctions plugin defaults ZFUNCDIR to $XDG_CONFIG_HOME/zsh/functions.
# Every other zsh file sits in $HOME, so name the directory here instead of
# leaving a lone zsh folder under ~/.config.
export ZFUNCDIR=$HOME/.zfunctions

# Activate mise BEFORE antidote loads a plugin. A plugin such as the oh-my-zsh
# zoxide one probes for its binary at load time, and every tool lives behind
# the mise shims. Activating later makes that plugin print a false warning
# and skip its setup.
[[ -x ~/.local/bin/mise ]] && eval "$(~/.local/bin/mise activate zsh)"

for brew_prefix in /home/linuxbrew/.linuxbrew /opt/homebrew "$HOME/.linuxbrew"; do
  if [[ -x "$brew_prefix/bin/brew" ]]; then
    eval "$("$brew_prefix/bin/brew" shellenv zsh)"
    break
  fi
done
unset brew_prefix

[ -f ~/.antidote/antidote.zsh ] && . ~/.antidote/antidote.zsh
(( $+functions[antidote] )) && antidote load ~/.zsh_plugins.txt

(( $+commands[sk] )) && source =(sk --shell zsh --shell-bindings)

DISABLE_AUTO_TITLE=true
export ZSH_AUTOSUGGEST_USE_ASYNC="true"
export ZSH_AUTOSUGGEST_MANUAL_REBIND=on
(( $+functions[_zsh_autosuggest_bind_widgets] )) && _zsh_autosuggest_bind_widgets

# compinit writes a dump file. On a network home that write is slow, so
# .zshenv points ZSH_COMPDUMP at local disk when the home is remote.
autoload -Uz compinit && compinit -d "${ZSH_COMPDUMP:-$HOME/.zcompdump}"

# The wt function lets `wt switch` change the directory of this shell.
(( $+commands[wt] )) && eval "$(wt config shell init zsh)"

bindkey '^f' autosuggest-accept
VI_MODE_SET_CURSOR=true
VI_MODE_RESET_PROMPT_ON_MODE_CHANGE=true
[[ -f ~/.aliases ]] && source ~/.aliases

# oh-my-posh draws the prompt. Report a miss rather than falling back to the
# bare zsh default with no explanation, which looks like a broken shell.
if (( $+commands[oh-my-posh] )); then
  eval "$(oh-my-posh init zsh --config ~/.omp.yaml)"
else
  print -u2 "zsh: oh-my-posh is missing, so the prompt is a fallback."
  print -u2 "     Fix it with: mise install -y github:JanDeDobbeleer/oh-my-posh"
  # A readable prompt in the meantime: user, host, directory, and git branch.
  autoload -Uz vcs_info
  zstyle ':vcs_info:git:*' formats ' %b'
  precmd_functions+=(vcs_info)
  setopt prompt_subst
  PROMPT='%F{blue}%n@%m%f %F{cyan}%~%f%F{green}${vcs_info_msg_0_}%f %# '
fi

# shpool keeps the environment from the creation of a session. shpool-attach
# writes the variables of each login to a file. Each prompt reads that file.
if [[ -n $SHPOOL_SESSION_NAME ]]; then
  _shpool_env_refresh() {
    local f=${XDG_STATE_HOME:-$HOME/.local/state}/shpool/env/$SHPOOL_SESSION_NAME
    [[ -r $f ]] && source "$f"
    return 0
  }
  precmd_functions+=(_shpool_env_refresh)
  _shpool_env_refresh
fi

# The ssh kitten loads the kitty integration in the login shell only, and
# that shell unsets KITTY_SHELL_INTEGRATION. In a shpool session from
# kitty, load it here. Its OSC 7 gives a new kitty tab the remote cwd. The
# path is the default remote_dir of the ssh kitten.
if [[ -n $SHPOOL_SESSION_NAME && -n $KITTY_WINDOW_ID ]] && (( ! $+_ksi_state )); then
  _ksi_file=$HOME/.local/share/kitty-ssh-kitten/shell-integration/zsh/kitty-integration
  if [[ -r $_ksi_file ]]; then
    export KITTY_SHELL_INTEGRATION=${KITTY_SHELL_INTEGRATION:-enabled}
    autoload -Uz -- "$_ksi_file"
    kitty-integration
    unfunction kitty-integration
    # The shell sends OSC 7 at each prompt. A reattach draws no new prompt,
    # so shpool-attach sends SIGWINCH, and the trap sends OSC 7 again. The
    # trap writes only at a prompt, so it cannot break the output of a
    # program in the foreground.
    _shpool_at_prompt=0
    _shpool_prompt_on() { _shpool_at_prompt=1; }
    _shpool_prompt_off() { _shpool_at_prompt=0; }
    precmd_functions+=(_shpool_prompt_on)
    preexec_functions+=(_shpool_prompt_off)
    TRAPWINCH() {
      (( _shpool_at_prompt && $+functions[_ksi_report_pwd] )) && _ksi_report_pwd
    }
  fi
  unset _ksi_file
fi
