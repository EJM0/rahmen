# rahmen – schneller, zweizeiliger ZSH-Prompt im Rahmen-Look
#
#   ┏[main ↑1 ~2 ?1 ●+1 ⚑1][node 22.1.0][3.2s][x127 NOTFOUND]
#   ┖[~/Projekte/app]>
#
# Reines ZSH ohne Zusatzprogramme. Git, Versionen und Akku laufen im
# Hintergrund, der Prompt wartet nie darauf.
#
# Nach dem Abschicken bleibt nur "29.12. 13:17 > befehl" stehen. Die Details zu den letzten
# Befehlen zeigt:  rahmen-info [ANZAHL]   (Standard: 5)
#
# Einbinden:  source ~/.zsh/rahmen/rahmen.plugin.zsh
#
# Aussehen im Menü ändern:  rahmen-setup   (gespeichert in ~/.zsh/rahmen/config.zsh)
#
# Optionen von Hand (in der .zshrc VOR dem source setzen, das Menü hat Vorrang):
#   RAHMEN_COLOR='#CB4B16'     Rahmenfarbe
#   RAHMEN_NERD_FONT=1         0 = ohne Nerd-Font-Symbole
#   RAHMEN_EXEC_MIN=1          Laufzeit erst ab so vielen Sekunden zeigen
#   RAHMEN_BATTERY_BELOW=15    Akku nur unter diesem Prozentwert zeigen
#   RAHMEN_TRANSIENT=1         0 = alte Prompts nicht schrumpfen
#   RAHMEN_STAMP='%d.%m. %H:%M'   Datum am geschrumpften Prompt, leer = keins
#   RAHMEN_STAMP_SIDE=left     right = Datum an den rechten Rand
#   RAHMEN_USER=auto           Benutzer nur außerhalb von Git-Repos, bei SSH (mit Host)
#                              oder als root, 1 = immer, 0 = nie
#   RAHMEN_BRANCH_MAX=30       längere Branch-Namen in der Mitte kürzen
#   RAHMEN_TOOLS=(node python rust dart lua crystal)   Projektversionen
#
# Wird es eng, fällt zuerst der Benutzer weg, dann die Projektversionen.

[[ -o interactive ]] || return 0

zmodload zsh/zle zsh/datetime zsh/system
autoload -Uz add-zsh-hook
# Terminals ohne 24-Bit-Farbe bekommen die nächste passende der 256 Farben.
[[ $COLORTERM == (truecolor|24bit) ]] || zmodload zsh/nearcolor 2>/dev/null

typeset -g _rahmen_dir=${${(%):-%x}:A:h}
[[ -r ~/.zsh/rahmen/config.zsh ]] && source ~/.zsh/rahmen/config.zsh

typeset -g  RAHMEN_COLOR=${RAHMEN_COLOR:-'#CB4B16'}
typeset -g  RAHMEN_NERD_FONT=${RAHMEN_NERD_FONT:-1}
typeset -g  RAHMEN_EXEC_MIN=${RAHMEN_EXEC_MIN:-1}
typeset -g  RAHMEN_BATTERY_BELOW=${RAHMEN_BATTERY_BELOW:-15}
typeset -g  RAHMEN_TRANSIENT=${RAHMEN_TRANSIENT:-1}
typeset -g  RAHMEN_STAMP=${RAHMEN_STAMP-'%d.%m. %H:%M'}
typeset -g  RAHMEN_STAMP_SIDE=${RAHMEN_STAMP_SIDE:-left}
typeset -g  RAHMEN_USER=${RAHMEN_USER:-auto}
typeset -g  RAHMEN_BRANCH_MAX=${RAHMEN_BRANCH_MAX:-30}
(( ${+RAHMEN_TOOLS} )) || typeset -ga RAHMEN_TOOLS=(node python rust dart lua crystal)

typeset -g _rahmen_top= _rahmen_user= _rahmen_head= _rahmen_tail= _rahmen_jobs=
typeset -g _rahmen_git= _rahmen_root= _rahmen_proj= _rahmen_bat=
typeset -g _rahmen_start= _rahmen_fd= _rahmen_pid= _rahmen_pwd=
typeset -g _rahmen_bat_at=0
typeset -g _rahmen_cmd= _rahmen_snap=
typeset -ga _rahmen_log=()
typeset -gA _rahmen_ver _rahmen_ver_at

# ---------------------------------------------------------------- Bausteine

# _rahmen_box FARBE TEXT -> REPLY   (leere Farbe = normale Textfarbe)
_rahmen_box() {
  local c=
  [[ -n $1 ]] && c="%F{$1}"
  REPLY="%F{$RAHMEN_COLOR}[%f$c$2%f%F{$RAHMEN_COLOR}]%f"
}

# Fremden Text (Branch, venv) für den Prompt entschärfen -> REPLY
_rahmen_escape() { REPLY=${${(V)1}//\%/%%} }

_rahmen_short() {  # TEXT -> REPLY, in der Mitte gekürzt
  local -i max=$(( RAHMEN_BRANCH_MAX < 5 ? 5 : RAHMEN_BRANCH_MAX )) half
  REPLY=$1
  (( $#1 > max )) || return 0
  half=$(( (max - 1) / 2 ))
  REPLY="${1[1,max-1-half]}…${1[-half,-1]}"
}

_rahmen_width() {  # Prompt-Text -> REPLY = sichtbare Breite
  local s=${(%)1}
  s=${(S)s//$'\e['*m/}
  REPLY=${(m)#s}
}

_rahmen_duration() {  # Sekunden (float) -> REPLY
  local -F s=$1
  local -i t=$(( s ))
  if   (( s < 1 ));    then local -i ms=$(( s * 1000 )); REPLY="${ms}ms"
  elif (( s < 60 ));   then local -F 1 r=$s; REPLY="${r}s"
  elif (( s < 3600 )); then REPLY="$(( t / 60 ))m $(( t % 60 ))s"
  else                      REPLY="$(( t / 3600 ))h $(( t % 3600 / 60 ))m"
  fi
}

_rahmen_reason() {  # Exit-Code -> REPLY
  case $1 in
    1)   REPLY=ERROR ;;
    2)   REPLY=USAGE ;;
    126) REPLY=NOPERM ;;
    127) REPLY=NOTFOUND ;;
    *)   REPLY=
         (( $1 > 128 && $1 - 127 <= $#signals - 2 )) && REPLY=$signals[$(( $1 - 127 ))] ;;
  esac
  REPLY="x$1${REPLY:+ $REPLY}"
}

_rahmen_render() {
  local REPLY end=$_rahmen_jobs$_rahmen_bat$_rahmen_tail
  for _rahmen_top in "$_rahmen_user$_rahmen_head$_rahmen_git$_rahmen_proj$end" \
                     "$_rahmen_head$_rahmen_git$_rahmen_proj$end" \
                     "$_rahmen_head$_rahmen_git$end"; do
    _rahmen_width $_rahmen_top
    (( REPLY < COLUMNS - 1 )) && break
  done
  return 0
}

# ------------------------------------------------------------- Hintergrund

# Programmpfad -> REPLY. Meidet die macOS-Platzhalter in /usr/bin, die ohne
# Command Line Tools ein Installationsfenster öffnen würden.
_rahmen_bin() {
  REPLY=$(whence -p -- $1) || return 1
  if [[ $OSTYPE == darwin* && $REPLY == /usr/bin/(git|python3) ]]; then
    [[ -d /Library/Developer/CommandLineTools || -d /Applications/Xcode.app ||
       -e /var/db/xcode_select_link ]] || return 1
  fi
}

_rahmen_count() {  # MUSTER ZEILEN... -> REPLY
  local pat=$1; shift
  local -a hit=( ${(M)@:#${~pat}} )
  REPLY=$#hit
}

_rahmen_job_git() {
  local REPLY git out l head= oid= up= color text op= dir icon
  local -i ahead=0 behind=0 stash=0 ab=0 n work=0 staged=0 conflict=0
  local -a lines ref
  _rahmen_bin git || return
  git=$REPLY
  ref=( ${(f)"$($git rev-parse --show-toplevel --absolute-git-dir 2>/dev/null)"} )
  (( $#ref == 2 )) || return
  dir=$ref[2]
  out=$(GIT_OPTIONAL_LOCKS=0 $git status --porcelain=v2 --branch --show-stash 2>/dev/null) || return
  lines=( ${(f)out} )

  for l in $lines; do
    [[ $l == '#'* ]] || break
    case $l in
      '# branch.oid '*)      oid=${l#\# branch.oid } ;;
      '# branch.head '*)     head=${l#\# branch.head } ;;
      '# branch.upstream '*) up=1 ;;
      '# branch.ab '*)       ab=1; l=${l#\# branch.ab +}; ahead=${l%% *}; behind=${l##*-} ;;
      '# stash '*)           stash=${l#\# stash } ;;
    esac
  done
  if [[ $head == '(detached)' ]]; then
    head=$($git describe --tags --exact-match 2>/dev/null) || head=${oid[1,7]}
    head="@$head"
  fi

  if   [[ -d $dir/rebase-merge || -d $dir/rebase-apply ]]; then op=REBASE
  elif [[ -e $dir/MERGE_HEAD ]];       then op=MERGE
  elif [[ -e $dir/CHERRY_PICK_HEAD ]]; then op=PICK
  elif [[ -e $dir/REVERT_HEAD ]];      then op=REVERT
  fi

  _rahmen_short $head; _rahmen_escape $REPLY; text=${op:+$op }$REPLY
  # Nur verknüpfte Worktrees haben eine Datei "commondir" im Git-Ordner.
  if [[ -e $dir/commondir ]]; then
    (( RAHMEN_NERD_FONT )) && icon=$'\uf1bb' || icon='⧉'
    # Ordnername nur zeigen, wenn er nicht ohnehin dem Branch entspricht.
    if [[ ${ref[1]:t} == $head ]]; then text="$icon $text"
    else _rahmen_short ${ref[1]:t}; _rahmen_escape $REPLY; text="$icon $REPLY: $text"
    fi
  elif (( RAHMEN_NERD_FONT )); then
    text=$'\ue0a0 '$text
  else
    text="⎇ $text"
  fi
  if [[ -n $up ]]; then
    if   (( ! ab ));              then text+=' ≢'
    elif (( ahead + behind == 0 )); then text+=' ≡'
    fi
    (( ahead ))  && text+=" ↑$ahead"
    (( behind )) && text+=" ↓$behind"
  fi

  local w= s=
  _rahmen_count '[12] ?A*'    $lines; n=$REPLY; (( work += n, n )) && w+=" +$n"
  _rahmen_count '[12] ?[MTRC]*' $lines; n=$REPLY; (( work += n, n )) && w+=" ~$n"
  _rahmen_count '[12] ?D*'    $lines; n=$REPLY; (( work += n, n )) && w+=" -$n"
  _rahmen_count '[?] *'       $lines; n=$REPLY; (( work += n, n )) && w+=" ?$n"
  _rahmen_count 'u *'         $lines; conflict=$REPLY; (( conflict )) && w+=" ✖$conflict"
  _rahmen_count '[12] A*'     $lines; n=$REPLY; (( staged += n, n )) && s+=" ●+$n"
  _rahmen_count '[12] [MTRC]*' $lines; n=$REPLY; (( staged += n, n )) && s+=" ●~$n"
  _rahmen_count '[12] D*'     $lines; n=$REPLY; (( staged += n, n )) && s+=" ●-$n"
  text+=$w$s
  (( stash )) && text+=" ⚑$stash"

  # Vier Farben: Konflikt, geändert, nicht synchron, sauber. Details zeigen die Zeichen.
  if   (( conflict )) || [[ -n $op ]];                        then color='#FF8A80'
  elif (( work || staged ));                                  then color='#FFD740'
  elif (( ahead || behind )) || [[ -n $up && $ab == 0 ]];     then color='#84FFFF'
  else                                                             color='#66FFA6'
  fi
  _rahmen_box $color $text
  print -rn -- $'git\x1f'$ref[1]$'\x1f'$REPLY$'\0'
}

_rahmen_find_up() {  # sucht Dateien vom aktuellen Ordner aufwärts -> REPLY = Ordner
  local d=$PWD f
  while true; do
    for f in "$@"; do [[ -e $d/$f ]] && { REPLY=$d; return 0 } done
    [[ $d == / || $d == $HOME ]] && return 1
    d=${d:h}
  done
}

_rahmen_job_project() {
  local REPLY tool cmd cfg arg color key val bin where env out result=
  local -a marks here match mbegin mend
  local MATCH; local -i MBEGIN MEND
  export RUSTUP_AUTO_INSTALL=0   # nie nebenbei eine Rust-Toolchain laden
  for tool in $RAHMEN_TOOLS; do
    here=() env= cmd=$tool arg=--version
    case $tool in
      node)    color='#9CFF57'; marks=(package.json .nvmrc .node-version) ;;
      python)  color='#FFE873'; marks=(pyproject.toml requirements.txt setup.py Pipfile .python-version)
               here=( *.py(N[1]) ); cmd=python3
               env=${VIRTUAL_ENV:+${VIRTUAL_ENV:t}}
               [[ $env == (.venv|venv|env) ]] && env=${VIRTUAL_ENV:h:t}
               [[ -z $env ]] && env=$CONDA_DEFAULT_ENV
               # Projekt-Umgebung (uv legt .venv an), auch wenn sie nicht aktiv ist.
               cfg=
               if [[ -n $VIRTUAL_ENV ]]; then cfg=$VIRTUAL_ENV/pyvenv.cfg
               elif _rahmen_find_up .venv/pyvenv.cfg; then cfg=$REPLY/.venv/pyvenv.cfg
               fi ;;
      rust)    color='#FFAB40'; marks=(Cargo.toml rust-toolchain.toml); cmd=rustc ;;
      dart)    color='#6DC2FF'; marks=(pubspec.yaml) ;;
      lua)     color='#BBC2FF'; marks=(.luarc.json .lua-version stylua.toml)
               here=( *.lua(N[1]) ); arg=-v ;;
      crystal) color=;          marks=(shard.yml) ;;
      *)       continue ;;
    esac
    if   _rahmen_find_up $marks;          then where=$REPLY
    elif (( $#here )) || [[ -n $env ]];   then where=$PWD
    else continue
    fi

    val=
    if [[ $tool == python && -r $cfg ]]; then
      # Version steht in der Datei, Python muss dafür nicht starten.
      [[ "$(<$cfg)" =~ 'version(_info)? *= *([0-9]+[.][0-9]+([.][0-9]+)?)' ]] && val=$match[2]
    fi
    if [[ -z $val ]] && _rahmen_bin $cmd; then
      bin=${REPLY:A}
      key="$tool:$where:$REPLY:$bin"
      if (( ${+_rahmen_ver[$key]} && EPOCHSECONDS - ${_rahmen_ver_at[$key]:-0} < 600 )); then
        val=$_rahmen_ver[$key]
      else
        out=$($cmd $arg 2>&1 </dev/null)
        [[ $out =~ '[0-9]+([.][0-9]+)+' ]] && val=$MATCH
        [[ -n $val ]] && print -rn -- $'ver\x1f'$key$'\x1f'$val$'\0'
      fi
    fi
    [[ -n $val ]] || { val='✗'; color='#FF867F' }
    if [[ -n $env ]]; then _rahmen_escape $env; val+=" ($REPLY)"; fi
    _rahmen_box "$color" "$tool $val"
    result+=$REPLY
  done
  print -rn -- $'proj\x1f'$result$'\0'
}

_rahmen_job_battery() {
  (( EPOCHSECONDS - _rahmen_bat_at < 60 )) && return
  (( $+commands[pmset] )) || return
  local REPLY out=$(pmset -g batt 2>/dev/null) box= icon=
  local -a match mbegin mend
  local MATCH; local -i MBEGIN MEND
  if [[ $out =~ '([0-9]+)%; *([a-zA-Z ]+)' ]] && (( match[1] < RAHMEN_BATTERY_BELOW )); then
    (( RAHMEN_NERD_FONT )) && icon=$'\U000f007a ' || icon='Akku '
    [[ $match[2] == (charging|finishing)* ]] && icon+='↑'
    _rahmen_box '#FF8A80' "$icon$match[1]%%"
    box=$REPLY
  fi
  print -rn -- $'bat\x1f'$box$'\0'
}

_rahmen_stop() {
  [[ -n $_rahmen_fd ]] || return
  zle -F $_rahmen_fd 2>/dev/null
  exec {_rahmen_fd}<&-
  _rahmen_fd=
  if [[ -n $_rahmen_pid ]]; then
    # Mit Job-Kontrolle hat der Hintergrundjob eine eigene Prozessgruppe.
    kill -TERM -- -$_rahmen_pid 2>/dev/null || kill -TERM $_rahmen_pid 2>/dev/null
  fi
  _rahmen_pid=
}

_rahmen_async() {
  _rahmen_stop
  exec {_rahmen_fd}< <(
    exec 2>/dev/null
    print -r -- $sysparams[pid]
    _rahmen_job_git || true
    print -rn -- $'gitend\0'
    _rahmen_job_project
    _rahmen_job_battery
  )
  IFS= read -r -u $_rahmen_fd _rahmen_pid
  zle -F $_rahmen_fd _rahmen_receive
}

_rahmen_receive() {
  emulate -L zsh
  local rec old=$_rahmen_top
  local -a f
  if ! IFS= read -r -d '' -u $1 rec; then
    zle -F $1
    if [[ $1 == $_rahmen_fd ]]; then
      exec {_rahmen_fd}<&-
      _rahmen_fd= _rahmen_pid=
    fi
    return
  fi
  f=( "${(@ps:\x1f:)rec}" )
  case $f[1] in
    git)    _rahmen_root=$f[2] _rahmen_git=$f[3] _rahmen_seen=1 ;;
    gitend) (( _rahmen_seen )) || _rahmen_git= _rahmen_root= ;;
    ver)    _rahmen_ver[$f[2]]=$f[3]; _rahmen_ver_at[$f[2]]=$EPOCHSECONDS; return ;;
    proj)   _rahmen_proj=$f[2] ;;
    bat)    _rahmen_bat=$f[2]; _rahmen_bat_at=$EPOCHSECONDS ;;
  esac
  _rahmen_render
  [[ $_rahmen_top == $old ]] || { zle .reset-prompt && zle -R }
}

# ------------------------------------------------------------------- Hooks

_rahmen_preexec() {
  _rahmen_cmd=$1
  # Wie in der History: Befehle mit führendem Leerzeichen nicht merken.
  [[ -o hist_ignore_space && $1 == ' '* ]] && _rahmen_cmd=
  [[ $1 == rahmen-info* ]] && _rahmen_cmd=
  if [[ -n $_rahmen_cmd ]]; then
    local REPLY dir=$PWD
    [[ $dir == $HOME || $dir == $HOME/* ]] && dir="~${dir#$HOME}"
    _rahmen_escape $dir
    _rahmen_box '' $REPLY
    _rahmen_snap=$REPLY$_rahmen_git$_rahmen_proj
  fi
  _rahmen_start=$EPOCHREALTIME
}

# Beim Abschicken bleiben nur Datum, ">" und der Befehl stehen.
_rahmen_line_finish() {
  [[ $CONTEXT == start ]] && _rahmen_shrink
  return 0
}

_rahmen_shrink() {
  (( RAHMEN_TRANSIENT )) || return 0
  typeset -g _rahmen_stamp=
  [[ -n $RAHMEN_STAMP ]] && strftime -s _rahmen_stamp $RAHMEN_STAMP $EPOCHSECONDS
  _rahmen_stamp=${_rahmen_stamp//\%/%%}
  PROMPT='%F{$RAHMEN_COLOR}>%f '
  if [[ -n $_rahmen_stamp ]]; then
    if [[ $RAHMEN_STAMP_SIDE == right ]]; then RPROMPT='%F{244}${_rahmen_stamp}%f'
    else PROMPT='%F{244}${_rahmen_stamp}%f '$PROMPT
    fi
  fi
  zle .reset-prompt
}

# Strg+C beendet die Eingabe ohne line-finish, deshalb hier ebenfalls schrumpfen.
# Ein eigenes TRAPINT bleibt unangetastet.
# Nach dem Abbruch überspringt ZSH den ersten precmd-Hook. Der leere Hook steht
# deshalb vorn, sonst würde der nächste Prompt nicht neu aufgebaut.
_rahmen_noop() { : }
if (( ! $+functions[TRAPINT] )); then
  TRAPINT() {
    if zle; then
      precmd_functions=(_rahmen_noop ${precmd_functions:#_rahmen_noop})
      _rahmen_shrink; zle -R
    fi
    return $(( 128 + $1 ))
  }
fi

# Letzten Befehl nur im Speicher dieser Sitzung merken (höchstens 200).
_rahmen_remember() {  # CODE SEKUNDEN
  local REPLY entry=$_rahmen_snap
  _rahmen_duration $2;  _rahmen_box '#C6FF00' $REPLY; entry+=$REPLY
  if (( $1 )); then _rahmen_reason $1; _rahmen_box '#FF8A80' $REPLY
  else _rahmen_box '#B2FF59' OK
  fi
  entry+=$REPLY
  _rahmen_log+=( "$_rahmen_start"$'\x1f'"$entry"$'\x1f'"$_rahmen_cmd" )
  (( $#_rahmen_log > 200 )) && shift _rahmen_log
  _rahmen_cmd=
}

rahmen-info() {
  emulate -L zsh
  if [[ -n $1 && $1 != <1-> ]]; then
    print -u2 'Aufruf: rahmen-info [ANZAHL]'; return 2
  fi
  (( $#_rahmen_log )) || { print 'Noch keine Befehle in dieser Sitzung.'; return 0 }
  local -i n=${1:-5} first
  local item when l pre
  local -a f
  first=$(( $#_rahmen_log - n + 1 )); (( first < 1 )) && first=1
  for item in "${(@)_rahmen_log[first,-1]}"; do
    f=( "${(@ps:\x1f:)item}" )
    strftime -s when '%d.%m. %H:%M:%S' ${f[1]%.*}
    # (%) löst nur %-Codes auf. print -P würde $(…) in Branch-Namen ausführen.
    pre="%F{$RAHMEN_COLOR}┏%f$when $f[2]"; print -r -- "${(%)pre}"
    pre="%F{$RAHMEN_COLOR}┖>%f "; pre=${(%)pre}
    for l in "${(@f)f[3]}"; do
      print -r -- "$pre${(V)l}"
      pre='   '
    done
  done
}

# Öffnet das Setup erneut. Wer nur den Prompt nutzt, bekommt nur das Menü für das
# Aussehen, denn das volle Setup ersetzt die .zshrc.
rahmen-setup() {
  local script=$_rahmen_dir/rahmen-setup.zsh
  [[ -r $script ]] || script=~/.zsh/rahmen-setup.zsh
  [[ -r $script ]] || { print -u2 'rahmen-setup.zsh nicht gefunden.'; return 1 }
  (( $# )) || grep -qsF '# Von rahmen-setup erzeugt' ~/.zshrc || set -- --theme
  command zsh -f $script "$@" || return
  # Neues Aussehen sofort in diesem Fenster zeigen.
  [[ -r ~/.zsh/rahmen/config.zsh ]] && source ~/.zsh/rahmen/config.zsh
  return 0
}

_rahmen_precmd() {
  local -i code=$?
  emulate -L zsh
  local REPLY color icon
  local -F took=0

  # Beim Ordnerwechsel alte Angaben verwerfen, innerhalb des Repos behalten.
  if [[ $PWD != $_rahmen_pwd ]]; then
    [[ -n $_rahmen_root && $PWD/ == $_rahmen_root/* ]] || _rahmen_git= _rahmen_root= _rahmen_proj=
    _rahmen_pwd=$PWD
  fi

  _rahmen_user= _rahmen_head= _rahmen_jobs=
  # Die Suche nach .git läuft sofort mit, sonst würde der Name in Repos kurz aufblitzen.
  if [[ $RAHMEN_USER == 1 ]] ||
     { [[ $RAHMEN_USER == auto ]] &&
       { [[ -n $SSH_CONNECTION || $EUID == 0 ]] || ! _rahmen_find_up .git } }; then
    _rahmen_box '' "%n${SSH_CONNECTION:+@%m}"; _rahmen_user=$REPLY
  fi
  if (( EUID == 0 )); then
    (( RAHMEN_NERD_FONT )) && icon=$'\uf0e7' || icon='#'
    _rahmen_box '#FFD740' $icon; _rahmen_head+=$REPLY
  fi

  # Mit Strg+Z angehaltene und im Hintergrund laufende Programme
  local -a active=( ${(M)jobstates:#(running|suspended)*} )
  if (( $#active )); then
    _rahmen_box '#FFD740' "✦$#active"; _rahmen_jobs=$REPLY
  fi

  _rahmen_tail=
  if [[ -n $_rahmen_start ]]; then
    took=$(( EPOCHREALTIME - _rahmen_start ))
    [[ -n $_rahmen_cmd ]] && _rahmen_remember $code $took
    _rahmen_start=
    if (( took >= RAHMEN_EXEC_MIN )); then
      if   (( took < 60 ));    then color='#C6FF00'
      elif (( took < 3600 ));  then color='#FFFF00'
      elif (( took < 10800 )); then color='#FFD180'
      else                          color='#FF867F'
      fi
      _rahmen_duration $took
      _rahmen_box $color $REPLY; _rahmen_tail+=$REPLY
    fi
  fi
  if (( code )); then
    _rahmen_reason $code
    _rahmen_box '#FF8A80' $REPLY; _rahmen_tail+=$REPLY
  fi

  PROMPT=$_rahmen_prompt RPROMPT=
  _rahmen_render
  typeset -g _rahmen_seen=0
  _rahmen_async
}

# ------------------------------------------------------------------- Start

export VIRTUAL_ENV_DISABLE_PROMPT=1   # venv zeigt der Prompt selbst an
setopt prompt_subst prompt_percent

# Die Werte stehen in Variablen und werden nur einmal ersetzt. Ein Branch
# namens "$(befehl)" wird dadurch angezeigt, nie ausgeführt.
typeset -g _rahmen_prompt=$'%F{$RAHMEN_COLOR}┏%f${_rahmen_top}\n%F{$RAHMEN_COLOR}┖[%f%40<…<%(5~|%-1~/…/%2~|%~)%<<%F{$RAHMEN_COLOR}]>%f '
PROMPT=$_rahmen_prompt
PROMPT2='%F{$RAHMEN_COLOR} ... %f'
RPROMPT=

add-zsh-hook preexec _rahmen_preexec
add-zsh-hook precmd  _rahmen_precmd

autoload -Uz add-zle-hook-widget
add-zle-hook-widget line-finish _rahmen_line_finish
