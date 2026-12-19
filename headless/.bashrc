[[ $- != *i* ]] && return

# Shell-level config

export HISTCONTROL="erasedups:ignorespace"

shopt -s autocd
shopt -s checkwinsize
shopt -s extglob
complete -f -X '*.@(jpg|jpeg|mjpg|mjpeg|gif|bmp|pbm|pgm|ppm|tga|xbm|xpm|tif|tiff|png|svg|svgz|mng|pcx|mov|mpg|mpeg|m2v|mkv|webm|ogm|mp4|m4v|mp4v|vob|qt|nuv|wmv|asf|rm|rmvb|flc|avi|fli|flv|gl|dl|ogv|ogx|aac|au|flac|m4a|mid|midi|mka|mp3|mpc|ogg|ra|wav|oga|opus|spx|xspf|pdf)' nvim grep

clear-screen-keep-sb() {
    printf '\e[%dS' $((LINES - 1))
    tput -x clear
}
bind -x '"\C-l":"clear-screen-keep-sb"'

osc7_cwd() {
    local strlen=${#PWD}
    local encoded=""
    local pos c o
    for ((pos = 0; pos < strlen; pos++)); do
        c=${PWD:$pos:1}
        case "$c" in
        [-/:_.!\'\(\)~[:alnum:]]) o="${c}" ;;
        *) printf -v o '%%%02X' "'${c}" ;;
        esac
        encoded+="${o}"
    done
    printf '\e]7;file://%s%s\e\\' "${HOSTNAME}" "${encoded}"
}
PROMPT_COMMAND=${PROMPT_COMMAND:+${PROMPT_COMMAND%;}; }osc7_cwd

# Commands and UI

alias ls='ls --color=auto'
alias la='ls -a'
alias ll='ls -l'
alias lla='ls -la'
alias grep='grep --color=auto'

command -v fzf >/dev/null 2>&1 && eval "$(fzf --bash)"
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"
[[ -f /etc/profile.d/lfcd.sh ]] && . /etc/profile.d/lfcd.sh
[[ -f /usr/share/doc/pkgfile/command-not-found.bash ]] && . /usr/share/doc/pkgfile/command-not-found.bash

# Only when is Arch Linux

if grep -q '^ID=arch' /etc/os-release; then
    . /usr/share/git/completion/git-prompt.sh
    GIT_PS1_SHOWDIRTYSTATE=1
    GIT_PS1_SHOWSTASHSTATE=1
    GIT_PS1_SHOWUNTRACKEDFILES=1
    GIT_PS1_SHOWUPSTREAM=1
    GIT_PS1_STATESEPARATOR=" "
    GIT_PS1_DESCRIBE_STYLE=1
    GIT_PS1_SHOWCOLORHINTS=1
    PS1="\[\033[32;1m\]\u@\h\[\033[0m\]:\[\033[34;1m\]\w\[\033[00m\]\$(__git_ps1) \$ "
else
    PS1="\[\033[32;1m\]\u@\h\[\033[0m\]:\[\033[34;1m\]\w\[\033[00m\] \$ "
fi

# GUI utils

if [ -n "${WAYLAND_DISPLAY}" ] && [ "${WSL2_GUI_APPS_ENABLED}" != "1" ]; then
    update-colors-term
fi

# Halow mune fariaund

greeting() {
    local hour period face="( ._.)/"
    printf -v hour '%(%H)T' -1
    hour=$((10#$hour))

    if (( hour >= 5 && hour < 12 )); then
        period="morning"
    elif (( hour >= 12 && hour < 18 )); then
        period="afternoon"
    elif (( hour >= 18 && hour < 22 )); then
        period="evening"
    else
        period="night"
        face="(-_-)zZ"
    fi

    printf '%s  good %s, %s\n' "$face" "$period" "$USER"
}

_clear_and_greet() {
    printf '\e[2J\e[H'
    greeting
}
bind -x '"\C-l": _clear_and_greet'
greeting
