# ~/.zshrc: framework-free Zsh configuration

autoload -Uz add-zsh-hook

# ------------------------------------------------------------------------------
# Environment
# ------------------------------------------------------------------------------
export PAGER="${PAGER:-less}"
export LESS="${LESS:--R}"
export LSCOLORS="${LSCOLORS:-Gxfxcxdxbxegedabagacad}"  # BSD ls (macOS)
if [[ -z "${LS_COLORS}" ]]; then
  if (( $+commands[dircolors] )); then
    source <(dircolors -b)
  else
    export LS_COLORS='di=1;36:ln=35:so=32:pi=33:ex=31:bd=34;46:cd=34;43:su=30;41:sg=30;46:tw=30;42:ow=30;43'
  fi
fi

# ------------------------------------------------------------------------------
# History
# ------------------------------------------------------------------------------
HISTFILE="${HOME}/.zsh_history"
HISTSIZE=50000
SAVEHIST=10000
setopt extended_history        # record timestamps
setopt hist_expire_dups_first  # drop duplicates first when trimming
setopt hist_ignore_dups        # skip consecutive duplicates
setopt hist_ignore_space       # skip commands starting with a space
setopt hist_verify             # show expanded history before running it
setopt share_history           # share history between sessions

# ------------------------------------------------------------------------------
# Directories and shell behavior
# ------------------------------------------------------------------------------
setopt auto_cd                 # change directory without cd
setopt auto_pushd              # record visited directories
setopt pushd_ignore_dups pushd_minus
setopt interactive_comments    # allow comments at the prompt
setopt long_list_jobs
unsetopt flow_control          # free Ctrl-S and Ctrl-Q

# ------------------------------------------------------------------------------
# Completion
# ------------------------------------------------------------------------------
() {
  local dir
  for dir in {/opt/homebrew,/usr/local}/share/zsh/site-functions(N/); do
    (( ${fpath[(Ie)${dir}]} )) || fpath=("${dir}" "${fpath[@]}")
  done
}
zmodload -i zsh/complist
autoload -Uz compinit bashcompinit
compinit -i
bashcompinit

setopt auto_menu complete_in_word always_to_end
unsetopt menu_complete
WORDCHARS=''                   # treat symbols as word separators

zstyle ':completion:*' menu select
# Ignore case, then complete partial words and substrings
zstyle ':completion:*' matcher-list \
  'm:{[:lower:][:upper:]}={[:upper:][:lower:]}' 'r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' special-dirs true
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' use-cache yes
zstyle ':completion:*' cache-path "${XDG_CACHE_HOME:-${HOME}/.cache}/zsh"
zstyle ':completion:*:cd:*' tag-order local-directories directory-stack path-directories
zstyle ':completion:*:*:*:*:processes' command "ps -u ${USERNAME} -o pid,user,comm -w -w"
zstyle ':completion:*:*:kill:*:processes' list-colors \
  '=(#b) #([0-9]#) ([0-9a-z-]#)*=01;34=0=01'
# Hide accounts without a login shell unless nothing else matches
zstyle ':completion:*:*:*:users' ignored-patterns '_*' \
  ${${(M)${(f)"$(</etc/passwd)"}:#*/(nologin|false|sync|shutdown|halt)}%%:*}
zstyle '*' single-ignored show

# ------------------------------------------------------------------------------
# Key bindings
# ------------------------------------------------------------------------------
bindkey -e
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search edit-command-line
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
zle -N edit-command-line

() {
  local key
  for key in '^[[A' '^[OA'; do bindkey "${key}" up-line-or-beginning-search; done
  for key in '^[[B' '^[OB'; do bindkey "${key}" down-line-or-beginning-search; done
  for key in '^[[H' '^[OH' '^[[1~'; do bindkey "${key}" beginning-of-line; done
  for key in '^[[F' '^[OF' '^[[4~'; do bindkey "${key}" end-of-line; done
}
bindkey '^[[5~' up-line-or-history            # PageUp
bindkey '^[[6~' down-line-or-history          # PageDown
bindkey '^[[3~' delete-char                   # Delete
bindkey '^[[3;5~' kill-word                   # Ctrl-Delete
bindkey '^[[1;5C' forward-word                # Ctrl-Right
bindkey '^[[1;5D' backward-word               # Ctrl-Left
bindkey '^[[Z' reverse-menu-complete          # Shift-Tab
bindkey '^X^E' edit-command-line              # Edit the line in $EDITOR
bindkey '^[w' kill-region                     # Esc-W
bindkey '^[m' copy-prev-shell-word            # Esc-M
bindkey -s '^[l' '^q ls\n'                    # Esc-L: run ls
bindkey ' ' magic-space                       # Expand !history on space
bindkey -M menuselect '^o' accept-and-infer-next-history

# Escape URLs when typed or pasted
autoload -Uz url-quote-magic bracketed-paste-magic
zle -N self-insert url-quote-magic
zle -N bracketed-paste bracketed-paste-magic

# ------------------------------------------------------------------------------
# Aliases
# ------------------------------------------------------------------------------
if command ls --color=auto -d / &>/dev/null; then
  alias ls='ls --color=auto'
else
  alias ls='ls -G'
fi
alias l='ls -lah'
alias la='ls -lAh'
alias ll='ls -lh'
alias lsa='ls -lah'

alias grep='grep --color=auto --exclude-dir={.bzr,CVS,.git,.hg,.jj,.sl,.svn,.idea,.tox,.venv,venv}'
alias egrep='grep -E'
alias fgrep='grep -F'
if command diff --color=auto /dev/null /dev/null &>/dev/null; then
  alias diff='diff --color=auto'
fi

alias md='mkdir -p'
alias rd='rmdir'
alias _='sudo '

alias -- -='cd -'
alias -g ...='../..'
alias -g ....='../../..'
alias -g .....='../../../..'
alias -g ......='../../../../..'
# 1-9: jump to a recent directory listed by `dirs -v`
() {
  local i
  for i in {1..9}; do alias "${i}=cd -${i}"; done
}

# ------------------------------------------------------------------------------
# Terminal title and working directory
# ------------------------------------------------------------------------------
# _set_title <tab title> <window title>
_set_title() {
  case "${TERM}" in
    screen* | tmux*) print -rn -- $'\e]2;'"$2"$'\e\\\ek'"$1"$'\e\\' ;;
    *) print -rn -- $'\e]2;'"$2"$'\a\e]1;'"$1"$'\a' ;;
  esac
}

# At the prompt: directory
_title_precmd() {
  _set_title "${(%):-%15<..<%~%<<}" "${(%):-%n@%m:%~}"
}

# While running: command name and full command line
_title_preexec() {
  emulate -L zsh
  setopt extended_glob
  local line="$2" job
  local -a words=(${(z)line})
  if [[ "${words[1]}" == fg ]]; then
    job="${${words[2]:-+}#%}"
    [[ "${job}" == '+' ]] && job="${(k)jobstates[(r)*:+:*]}"
    line="${jobtexts[${job}]:-${line}}"
  fi
  line="${(V)line}"
  _set_title "${line[(wr)^(*=*|sudo|ssh|mosh|-*)]}" "${line[1,100]}"
}

# Tell the terminal the current directory (OSC 7) so new tabs can open there
_report_cwd() {
  emulate -L zsh
  setopt no_multibyte
  local char hex url="file://${HOST}"
  for char in ${(s::)PWD}; do
    if [[ "${char}" == [A-Za-z0-9/._~-] ]]; then
      url+="${char}"
    else
      printf -v hex '%%%02X' $(( #char ))
      url+="${hex}"
    fi
  done
  print -rn -- $'\e]7;'"${url}"$'\e\\'
}

if [[ "${TERM}" != (dumb|linux|vt*) && -z "${INSIDE_EMACS}" ]]; then
  add-zsh-hook precmd _title_precmd
  add-zsh-hook preexec _title_preexec
  [[ -n "${SSH_CONNECTION}" ]] || add-zsh-hook precmd _report_cwd
fi
