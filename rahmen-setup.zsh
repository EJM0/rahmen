#!/bin/zsh -f
# rahmen-setup – richtet ZSH, Prompt und Werkzeuge auf einem Mac ein.
#
#   zsh rahmen-setup.zsh              Oberfläche starten
#   zsh rahmen-setup.zsh --dry-run    nur zeigen, nichts verändern
#   zsh rahmen-setup.zsh --theme      nur das Aussehen des Prompts ändern
#   zsh rahmen-setup.zsh --restore    eine frühere Sicherung zurückholen
#   zsh rahmen-setup.zsh --yes        ohne Fragen, mit den letzten Einstellungen
#
# Vor jeder Änderung landet eine Sicherung in ~/.zsh-backup/.
[ -n "$ZSH_VERSION" ] || exec /bin/zsh -f "$0" "$@"

emulate -R zsh
setopt extended_glob pipe_fail no_nomatch
zmodload zsh/datetime
[[ $COLORTERM == (truecolor|24bit) ]] || zmodload zsh/nearcolor 2>/dev/null
[[ -n $HOME && -d $HOME && $HOME != / ]] || { print -u2 'Fehler: HOME ist nicht gesetzt.'; exit 1 }

readonly NVM_VERSION=v0.42.0
readonly CONF=$HOME/.zsh/setup.conf
readonly SELF=${ZSH_ARGZERO:A} INSTALLED=$HOME/.zsh/rahmen-setup.zsh
readonly BACKUPS=$HOME/.zsh-backup
readonly MARK_A='# >>> rahmen-setup >>>' MARK_B='# <<< rahmen-setup <<<'
readonly OURS='# Von rahmen-setup erzeugt'

typeset -A V O N L H E          # Wert, Auswahl, Anzeigename, Titel, Hilfe, Eingabemuster
typeset -a KEYS FAILED
typeset MODE=setup LOG=/dev/null CHILD= STAGE= BACKUP= OLD_STTY= BREW= NOTE=
typeset -i TUI=0 KEY_COPIED=0

# =================================================================== Optionen

opt() {  # SCHLÜSSEL STANDARD AUSWAHL TITEL HILFE [MUSTER]
  KEYS+=($1); V[$1]=$2 O[$1]=$3 L[$1]=$4 H[$1]=$5 E[$1]=$6
}
names() { local k=$1 p; shift; for p in "$@"; do N[$k=${p%%=*}]=${p#*=}; done }

opt p_tab     1 '1|0' 'fzf-tab'                  'Tab öffnet ein Auswahlmenü mit Suche. Braucht fzf.'
opt p_suggest 1 '1|0' 'zsh-autosuggestions'      'Grauer Vorschlag beim Tippen, Pfeil rechts übernimmt ihn.'
opt p_syntax  1 '1|0' 'fast-syntax-highlighting' 'Färbt Befehle beim Tippen: grün = gültig, rot = unbekannt.'
opt p_history 1 '1|0' 'history-substring-search' 'Pfeil hoch findet frühere Befehle, die deinen Text enthalten.'
opt t_fzf     1 '1|0' 'fzf'                      'Strg+R durchsucht die History, Strg+T Dateien.'
opt t_zoxide  1 '1|0' 'zoxide'                   '"z projekt" springt in oft genutzte Ordner.'
opt t_uv      1 '1|0' 'uv'                       'Python-Versionen, Umgebungen und Pakete. Ersetzt Conda.'
opt t_nvm     1 '1|0' 'nvm (Lazy Load)'          'Node-Versionen. node ist sofort da, nvm lädt erst bei Bedarf.'
opt t_lazyssh 0 '1|0' 'lazyssh'                  'SSH-Server und Keys verwalten. Drittanbieter: lord-helicon/tap.'
opt t_font    1 '1|0' 'JetBrainsMono Nerd Font'  'Schrift mit den Symbolen für den Prompt.'

opt c_color   '#CB4B16' '#CB4B16|#7AA2F7|#7DCFFF|#9ECE6A|#E0AF68|#F7768E|#BB9AF7|#9AA5B1' \
              'Rahmenfarbe' 'e = eigene Farbe eingeben, zum Beispiel #FF8800.' '[#][0-9a-fA-F](#c6)'
names c_color '#CB4B16=Orange' '#7AA2F7=Blau' '#7DCFFF=Türkis' '#9ECE6A=Grün' '#E0AF68=Gelb' \
              '#F7768E=Rot' '#BB9AF7=Lila' '#9AA5B1=Grau'
opt c_nerd    1 '1|0' 'Symbole' 'Nerd Font braucht eine passende Schrift im Terminal.'
names c_nerd  '1=Nerd Font' '0=einfache Zeichen'
opt c_trans   1 '1|0' 'Alte Prompts' 'Nach Enter bleibt nur der Befehl stehen. Details zeigt rahmen-info.'
names c_trans '1=schrumpfen' '0=voll stehen lassen'
opt c_side    left 'left|right|off' 'Datum am alten Prompt' 'Rechts blendet ZSH es bei sehr langen Befehlen aus.'
names c_side  left=links right=rechts off=aus
opt c_stamp   '%d.%m. %H:%M' '%d.%m. %H:%M|%d.%m.%Y %H:%M|%H:%M|%H:%M:%S|%Y-%m-%d %H:%M' \
              'Datumsformat' 'e = eigenes Format eingeben (Platzhalter wie bei date).' '[^[:cntrl:]](#c1,40)'
opt c_exec    1 '0|1|2|5|10' 'Laufzeit zeigen ab' 'Kürzere Befehle zeigen keine Laufzeit. e = eigener Wert.' '[0-9](#c1,4)'
names c_exec  '0=immer' '1=1 s' '2=2 s' '5=5 s' '10=10 s'
opt c_batt    15 '10|15|20|30|0' 'Akku zeigen unter' 'e = eigener Wert in Prozent.' '<0-100>'
names c_batt  '10=10 %' '15=15 %' '20=20 %' '30=30 %' '0=nie'

opt s_node    lts 'lts|node|24|22|none' 'Node-Version' 'e = eigene Version, zum Beispiel 20.' '<1-99>(|.<0-99>(|.<0-99>))'
names s_node  'lts=LTS (empfohlen)' 'node=neueste' 'none=keine installieren'
opt s_python  1 '1|0' 'Python über uv installieren' 'Lädt die aktuelle Python-Version nach ~/.local.'
opt s_alias   1 '1|0' 'Aliase ll, gs und gl anlegen' 'Nur wenn es ~/.zsh/aliases.zsh noch nicht gibt.'
opt s_take    1 '1|0' 'Aliase aus alter .zshrc übernehmen' 'Einzeilige Aliase wandern nach ~/.zsh/local.zsh.'
opt s_autocd  1 '1|0' 'Ordnername reicht zum Wechseln' '"Projekte" statt "cd Projekte".'
opt s_chain   1 '1|0' 'SSH-Passwort im Schlüsselbund merken' 'Ergänzt ~/.ssh/config, vorhandene Einträge bleiben.'
opt s_github  0 '1|0' 'SSH-Key für GitHub erzeugen' 'Legt ~/.ssh/github an und kopiert den öffentlichen Teil.'

valid() {  # SCHLÜSSEL WERT
  local -a o=( ${(s:|:)O[$1]} )
  [[ -n $2 ]] || return 1
  (( ${o[(Ie)$2]} )) || { [[ -n $E[$1] && $2 == ${~E[$1]} ]] }
}
load_conf() {
  [[ -r $CONF ]] || return 0
  local l k
  while IFS= read -r l; do
    k=${l%%=*}
    (( ${KEYS[(Ie)$k]} )) && valid $k "${l#*=}" && V[$k]=${l#*=}
  done < $CONF
}
gen_conf() { local k; for k in $KEYS; do print -r -- "$k=$V[$k]"; done }
on() { [[ $V[$1] == 1 ]] }

# ================================================================= Oberfläche

fg() { local c="%F{$1}"; REPLY=${(%)c} }   # Farbcode passend zum Terminal
readonly R=$'\e[0m' BOLD=$'\e[1m' DIM=$'\e[2m'

tui_start() {
  (( TUI )) && return
  OLD_STTY=$(stty -g </dev/tty) || die 'Kein Terminal gefunden.'
  stty -echo -icanon min 1 time 0 </dev/tty
  print -n '\e[?1049h\e[?25l'; TUI=1
}
tui_stop() {
  (( TUI )) || return 0
  print -n '\e[?25h\e[?1049l'
  stty $OLD_STTY </dev/tty; TUI=0
}
die() { tui_stop; print -u2 -r -- "Fehler: $1"; exit 1 }
kill_tree() {  # beendet einen laufenden Schritt samt Unterprozessen
  local p
  for p in $(pgrep -P $1 2>/dev/null); do kill_tree $p; done
  kill -TERM $1 2>/dev/null
}
cleanup() {
  tui_stop
  [[ -n $CHILD ]] && kill_tree $CHILD
  [[ -t 1 ]] && print -n '\e[?25h'
  # Nur den eigenen Zwischenordner aus mktemp aufräumen.
  [[ $MODE != dry && $STAGE == /*/rahmen-setup.?????? && -d $STAGE ]] && rm -rf -- "${STAGE:?}"
}
trap 'cleanup' EXIT
trap 'tui_stop; print; print "Abgebrochen."; exit 130' INT TERM HUP

key() {  # -> REPLY
  local a b
  read -sk1 a </dev/tty || exit 1
  case $a in
    $'\e')
      if read -t 0.05 -sk1 b </dev/tty; then
        read -t 0.05 -sk1 b </dev/tty
        case $b in A) REPLY=up;; B) REPLY=down;; C) REPLY=right;; D) REPLY=left;; *) REPLY=;; esac
      else REPLY=back
      fi ;;
    $'\n'|$'\r') REPLY=enter ;;
    ' ') REPLY=space ;;
    k) REPLY=up ;; j) REPLY=down ;; l) REPLY=right ;; h) REPLY=left ;;
    b|$'\x7f') REPLY=back ;;
    *) REPLY=$a ;;
  esac
}

shown() {  # SCHLÜSSEL -> REPLY = angezeigter Wert
  if [[ $O[$1] == '1|0' && -z ${N[$1=1]} ]]; then on $1 && REPLY='[✓]' || REPLY='[ ]'
  elif [[ $1 == c_stamp ]]; then strftime -s REPLY $V[$1] $EPOCHSECONDS
  else REPLY=${N[$1=$V[$1]]:-$V[$1]}
  fi
}
cycle() {  # SCHLÜSSEL RICHTUNG
  local -a o=( ${(s:|:)O[$1]} )
  local -i i=${o[(Ie)$V[$1]]}
  if (( i )); then (( i = (i + $2 - 1 + $#o) % $#o + 1 )); else i=1; fi
  V[$1]=$o[i]
  # fzf-tab geht nicht ohne fzf
  [[ $1 == p_tab ]] && on p_tab && V[t_fzf]=1
  [[ $1 == t_fzf ]] && ! on t_fzf && V[p_tab]=0
  return 0
}

preview() {  # -> reply = Zeilen
  local REPLY c g t x y icon='⎇' s= run=
  local -i n
  fg $V[c_color]; c=$REPLY; fg '#FFD740'; g=$REPLY; fg '#9CFF57'; t=$REPLY
  fg '#C6FF00'; x=$REPLY; fg 244; y=$REPLY
  on c_nerd && icon=$'\ue0a0'
  strftime -s s $V[c_stamp] $(( EPOCHSECONDS - 60 ))
  reply=()
  if on c_trans; then
    case $V[c_side] in
      left)  reply+=("$y$s$R $c>$R git pull") ;;
      right) n=$(( $#s < 40 ? 44 - $#s : 4 )); reply+=("$c>$R git pull${(l:n:: :)}$y$s$R") ;;
      off)   reply+=("$c>$R git pull") ;;
    esac
  else
    reply+=("$c┏[$g$icon main ≡$c]$R" "$c┖[$R~/Projekte/app$c]>$R git pull")
  fi
  (( V[c_exec] <= 3 )) && run="[${x}3.2s$c]"
  reply+=("$c┏[$g$icon main ≡ ~2$c][${t}node 24.1.0$c]$run$R" "$c┖[$R~/Projekte/app$c]>$R npm run build")
}

edit() {  # SCHLÜSSEL
  local val
  print -n "\e[${LINES:-24};1H\e[K\e[?25h"
  stty $OLD_STTY </dev/tty
  print -nr -- "Neuer Wert für $L[$1]: "
  IFS= read -r val </dev/tty
  stty -echo -icanon min 1 time 0 </dev/tty; print -n '\e[?25l'
  [[ -z $val ]] && return
  if valid $1 $val; then V[$1]=$val; NOTE=
  else NOTE="\"${(V)val}\" passt hier nicht."
  fi
}

form() {  # TITEL FUSS ZEILEN...   "-Text" = Überschrift, "!name" = Funktion; 0 = weiter, 1 = zurück
  local title=$1 foot=$2 REPLY k acc line mark; shift 2
  local -a rows=("$@") sel=("${(@)argv:#[-!]*}") out reply
  local -i cur=1
  NOTE=
  while true; do
    fg $V[c_color]; acc=$REPLY
    out=("" "  $acc┏[$R$BOLD$title$R$acc]$R" "")
    for k in $rows; do
      case $k in
        -*) out+=("  $DIM${k#-}$R") ;;
        !*) reply=(); ${k#!}; for line in "${(@)reply}"; do out+=("    $line"); done ;;
        *)
          shown $k
          [[ $k == $sel[cur] ]] && mark="$acc>$R" || mark=' '
          if [[ $REPLY == '['* ]]; then line="$REPLY $L[$k]"
          else line="${(r:23:)L[$k]}"; [[ $k == $sel[cur] ]] && line+="$acc◂$R $REPLY $acc▸$R" || line+="  $REPLY"
          fi
          [[ $k == $sel[cur] ]] && line="$BOLD$line$R"
          out+=("  $mark $line") ;;
      esac
    done
    out+=("")
    if [[ -n $NOTE ]]; then fg '#FF8A80'; out+=("  $REPLY$NOTE$R")
    elif (( $#sel )); then out+=("  $DIM${H[$sel[cur]]}$R")
    fi
    out+=("  $acc┖$R $DIM$foot$R")
    print -n '\e[H'
    for line in "${(@)out[1,-2]}"; do print -rn -- $line; print '\e[K'; done
    print -rn -- $out[-1]; print -n '\e[K\e[J'
    (( LINES && $#out > LINES )) && print -n "\e[${LINES};1H\e[7m Fenster bitte höher ziehen \e[0m"

    key; NOTE=
    case $REPLY in
      up)    (( cur = cur > 1 ? cur - 1 : $#sel )) ;;
      down)  (( cur = cur < $#sel ? cur + 1 : 1 )) ;;
      right|space) (( $#sel )) && cycle $sel[cur] 1 ;;
      left)  (( $#sel )) && cycle $sel[cur] -1 ;;
      e)     (( $#sel )) && [[ -n $E[$sel[cur]] ]] && edit $sel[cur] ;;
      enter) return 0 ;;
      back)  return 1 ;;
      q)     tui_stop; print 'Beendet, nichts verändert.'; exit 0 ;;
    esac
  done
}
readonly FOOT='↑↓ wählen · Leertaste ändern · Enter weiter · b zurück · q Ende'
readonly FOOT2='↑↓ wählen · ←→ ändern · e eingeben · Enter weiter · b zurück'

summary() {
  local -a p t
  local k x=
  for k in p_tab p_suggest p_syntax p_history; do on $k && p+=($L[$k]); done
  for k in t_fzf t_zoxide t_uv t_nvm t_lazyssh t_font; do on $k && t+=($L[$k]); done
  if [[ -x $BREW ]]; then reply=("Homebrew    vorhanden")
  else reply=("Homebrew    wird installiert (fragt nach deinem Mac-Passwort)")
  fi
  reply+=("Plugins     ${(j:, :)p[1,2]:-keine}")
  (( $#p > 2 )) && reply+=("            ${(j:, :)p[3,-1]}")
  reply+=("Programme   ${(j:, :)t[1,3]:-keine}")
  (( $#t > 3 )) && reply+=("            ${(j:, :)t[4,-1]}")
  on t_nvm && { shown s_node; reply+=("Node        $REPLY") }
  shown c_color; reply+=("Prompt      rahmen, $REPLY")
  on s_github && reply+=("SSH         neuer Key für GitHub")
  (( V[s_chain] || V[s_github] )) && x=', ~/.ssh/config'
  reply+=("" "Ersetzt     ~/.zshrc, ~/.zsh_plugins.txt" "Ergänzt     ~/.zprofile$x" "Sicherung   ~/.zsh-backup/")
}

wizard() {
  local -i page=1
  local -a extra
  tui_start
  while (( page <= 4 )); do
    case $page in
      1) form 'Setup 1/4 · Programme' $FOOT \
           '-ZSH-Plugins' p_tab p_suggest p_syntax p_history \
           '-Programme' t_fzf t_zoxide t_uv t_nvm t_lazyssh t_font ;;
      2) form 'Setup 2/4 · Aussehen' $FOOT2 c_color c_nerd c_trans c_side c_stamp c_exec c_batt '-' !preview ;;
      3) extra=()
         on t_nvm && extra+=(s_node)
         on t_uv && extra+=(s_python)
         extra+=(s_alias)
         [[ -r ~/.zshrc ]] && ! grep -qF -- $OURS ~/.zshrc && extra+=(s_take)
         form 'Setup 3/4 · Einstellungen' $FOOT2 $extra s_autocd s_chain s_github ;;
      4) form 'Setup 4/4 · Zusammenfassung' 'Enter jetzt einrichten · b zurück · q Ende' !summary ;;
    esac
    if (( $? )); then (( page > 1 )) && (( page-- )); else (( page++ )); fi
  done
  tui_stop
}

# ======================================================= Erzeugte Dateien

gen_plugins() {
  print -r -- "$OURS"
  print -r -- 'mattmc3/ez-compinit'
  print -r -- 'zsh-users/zsh-completions kind:fpath path:src'
  on p_tab     && print -r -- 'Aloxaf/fzf-tab kind:defer'
  on p_syntax  && print -r -- 'zdharma-continuum/fast-syntax-highlighting kind:defer'
  on p_history && print -r -- 'zsh-users/zsh-history-substring-search kind:defer'
  on p_suggest && print -r -- 'zsh-users/zsh-autosuggestions kind:defer'
  # Selbst ergänzte Plugins aus einer früheren Liste behalten.
  [[ -r ~/.zsh_plugins.txt ]] && grep -qF -- $OURS ~/.zsh_plugins.txt || return 0
  local l
  local -a own=(mattmc3/ez-compinit zsh-users/zsh-completions Aloxaf/fzf-tab
                zdharma-continuum/fast-syntax-highlighting
                zsh-users/zsh-history-substring-search zsh-users/zsh-autosuggestions)
  while IFS= read -r l || [[ -n $l ]]; do
    [[ $l == [[:space:]]#(|\#*) ]] && continue
    (( ${own[(Ie)${l%%[[:space:]]*}]} )) || print -r -- $l
  done < ~/.zsh_plugins.txt
  return 0
}

gen_zshrc() {
  print -r -- "$OURS. Eigenes gehört nach ~/.zsh/local.zsh"
  cat <<'EOF'

# 1. Grundeinstellungen
typeset -U path fpath   # keine doppelten Einträge, auch nach "reload"
[[ -r ~/.zsh/options.zsh ]] && source ~/.zsh/options.zsh

# 2. Plugins laden (Liste: ~/.zsh_plugins.txt)
fpath=(~/.zsh/completions $fpath)
zp=~/.zsh_plugins
antidote_file=${HOMEBREW_PREFIX:-/opt/homebrew}/opt/antidote/share/antidote/antidote.zsh
if [[ ! $zp.zsh -nt $zp.txt && -r $antidote_file ]]; then
  (source $antidote_file && antidote bundle <$zp.txt >$zp.zsh)
fi
[[ -r $zp.zsh ]] && source $zp.zsh

# 3. Eigenes, nach den Plugins
for f in tools functions aliases local; do
  [[ -r ~/.zsh/$f.zsh ]] && source ~/.zsh/$f.zsh
done
unset f zp antidote_file

# 4. Prompt
[[ -r ~/.zsh/rahmen/config.zsh ]] && source ~/.zsh/rahmen/config.zsh
source ~/.zsh/rahmen/rahmen.plugin.zsh
EOF
}

gen_options() {
  print -r -- "$OURS, wird beim nächsten Setup überschrieben."
  cat <<'EOF'
HISTFILE=~/.zsh_history
HISTSIZE=100000
SAVEHIST=100000
setopt share_history          # History in allen Fenstern gleich
setopt hist_ignore_all_dups   # keine Duplikate
setopt hist_ignore_space      # Leerzeichen davor = nicht speichern
setopt hist_reduce_blanks     # überflüssige Leerzeichen entfernen
setopt extended_history       # Zeitpunkt und Dauer mitspeichern

# Tab: Groß- und Kleinschreibung egal, exakte Treffer zuerst
zstyle ':completion:*' matcher-list '' 'm:{[:lower:][:upper:]}={[:upper:][:lower:]}'
EOF
  on s_autocd && print -r -- 'setopt auto_cd                # Ordnername reicht zum Wechseln'
  on p_tab && cat <<'EOF'

# fzf-tab: eigene Auswahl statt ZSH-Menü, Ordnerinhalt als Vorschau
zstyle ':completion:*' menu no
zstyle ':fzf-tab:complete:(cd|z|__zoxide_z):*' fzf-preview 'CLICOLOR_FORCE=1 ls -1AG -- $realpath'
EOF
  on p_suggest && cat <<'EOF'

# Vorschläge beim Tippen (zsh-autosuggestions)
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=100
ZSH_AUTOSUGGEST_MANUAL_REBIND=1
EOF
  return 0
}

gen_tools() {
  print -r -- "$OURS, wird beim nächsten Setup überschrieben."
  cat <<'EOF'

# Pos1/Ende sowie Strg/Alt + Pfeile: Zeilenanfang, Zeilenende, wortweise
bindkey '^[[H' beginning-of-line
bindkey '^[OH' beginning-of-line
bindkey '^[[F' end-of-line
bindkey '^[OF' end-of-line
bindkey '^[[1;5C' forward-word
bindkey '^[[1;3C' forward-word
bindkey '^[[1;5D' backward-word
bindkey '^[[1;3D' backward-word
EOF
  on t_fzf && cat <<'EOF'

# fzf: Strg+R durchsucht die History, Strg+T Dateien
(( $+commands[fzf] )) && source <(fzf --zsh)
EOF
  on t_zoxide && cat <<'EOF'

# zoxide: "z projekt" springt in oft genutzte Ordner
(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"
EOF
  on p_history && cat <<'EOF'

# Pfeiltasten suchen in der History nach dem getippten Text
bindkey '^[[A' history-substring-search-up
bindkey '^[OA' history-substring-search-up
bindkey '^[[B' history-substring-search-down
bindkey '^[OB' history-substring-search-down
EOF
  on t_nvm && cat <<'EOF'

# nvm mit Lazy Load: node, npm und npx sind sofort da,
# nvm selbst lädt erst beim ersten Aufruf.
export NVM_DIR=~/.nvm
() {
  local v=default
  local -a dirs
  repeat 5; do
    [[ -r $NVM_DIR/alias/$v ]] || break
    v=$(<$NVM_DIR/alias/$v)
  done
  case $v in
    node|stable) dirs=($NVM_DIR/versions/node/v*(N/nOn)) ;;
    *)           dirs=($NVM_DIR/versions/node/v${v#v}(|.*)(N/nOn)) ;;
  esac
  (( $#dirs )) && path=($dirs[1]/bin $path)
}
if [[ -s $NVM_DIR/nvm.sh ]]; then
  nvm() {
    unfunction nvm
    source $NVM_DIR/nvm.sh --no-use
    [[ -r $NVM_DIR/bash_completion ]] && source $NVM_DIR/bash_completion
    nvm "$@"
  }
fi
EOF
  return 0
}

gen_aliases() {
  cat <<'EOF'
# Deine Aliase. Diese Datei wird vom Setup nicht überschrieben.
alias ll='ls -lah'
alias gs='git status -s'
alias gl='git log --oneline --graph -20'
EOF
}

gen_theme() {
  local stamp=$V[c_stamp] side=$V[c_side]
  [[ $side == off ]] && { stamp= side=left }
  print -r -- "$OURS. Ändern mit: zsh ~/.zsh/rahmen-setup.zsh --theme"
  print -r -- "RAHMEN_COLOR=${(qq)V[c_color]}"
  print -r -- "RAHMEN_NERD_FONT=$V[c_nerd]"
  print -r -- "RAHMEN_TRANSIENT=$V[c_trans]"
  print -r -- "RAHMEN_STAMP=${(qq)stamp}"
  print -r -- "RAHMEN_STAMP_SIDE=$side"
  print -r -- "RAHMEN_EXEC_MIN=$V[c_exec]"
  print -r -- "RAHMEN_BATTERY_BELOW=$V[c_batt]"
}

gen_zprofile() {  # vorhandene Datei behalten, nur unseren Block erneuern
  local rest=
  [[ -r ~/.zprofile ]] && rest=$(sed "/^$MARK_A\$/,/^$MARK_B\$/d" ~/.zprofile)
  [[ -n $rest ]] && print -r -- $rest
  print -r -- $MARK_A
  # Der Homebrew-Installer trägt die Zeile oft schon selbst ein.
  print -r -- $rest | grep -qE '^[^#]*brew shellenv' ||
    print -r -- "[[ -x $BREW ]] && eval \"\$($BREW shellenv)\""
  print -r -- 'typeset -U path'
  print -r -- 'path=(~/.local/bin $path)'
  print -r -- $MARK_B
}

old_aliases() {
  [[ -r ~/.zshrc ]] || return 0
  grep -qF -- $OURS ~/.zshrc && return 0
  local l
  while IFS= read -r l; do
    [[ $l == [[:space:]]#alias[[:space:]]##[^=[:space:]]##=* ]] || continue
    zsh -nfc $l 2>/dev/null && print -r -- $l
  done < ~/.zshrc
  return 0
}

gen_rahmen() {
cat <<'RAHMEN_PLUGIN_EOF'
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
# Optionen (in der .zshrc VOR dem source setzen):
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
RAHMEN_PLUGIN_EOF
}

# =================================================================== Schritte

stage() {  # alles erst in einen Zwischenordner schreiben und prüfen
  STAGE=$(mktemp -d "${${TMPDIR:-/tmp}%/}/rahmen-setup.XXXXXX") || return 1
  local f a
  mkdir -p $STAGE/.zsh/rahmen
  gen_plugins  > $STAGE/.zsh_plugins.txt
  gen_zshrc    > $STAGE/.zshrc
  gen_zprofile > $STAGE/.zprofile
  gen_options  > $STAGE/.zsh/options.zsh
  gen_tools    > $STAGE/.zsh/tools.zsh
  gen_conf     > $STAGE/.zsh/setup.conf
  gen_theme    > $STAGE/.zsh/rahmen/config.zsh
  gen_rahmen   > $STAGE/.zsh/rahmen/rahmen.plugin.zsh
  on s_alias && [[ ! -e ~/.zsh/aliases.zsh ]] && gen_aliases > $STAGE/.zsh/aliases.zsh
  if on s_take; then
    a=$(old_aliases)
    if [[ -n $a ]]; then
      { [[ -r ~/.zsh/local.zsh ]] && cat ~/.zsh/local.zsh && print
        print -r -- '# Aus der alten .zshrc übernommen'; print -r -- $a } > $STAGE/.zsh/local.zsh
    fi
  fi
  for f in $STAGE/.zshrc $STAGE/.zprofile $STAGE/.zsh/**/*.zsh; do
    zsh -nf $f || { print -r -- "Syntaxfehler in $f"; return 1 }
  done
}

readonly -a MANAGED=(.zshrc .zprofile .zsh_plugins.txt .zsh_plugins.zsh .zsh)

backup() {  # GRUND
  local f
  BACKUP=$BACKUPS/$(date +%Y-%m-%d_%H-%M-%S)_$1
  mkdir -p $BACKUP && chmod 700 $BACKUPS $BACKUP || return 1
  for f in $MANAGED; do
    if [[ -d ~/$f ]]; then mkdir $BACKUP/$f && cp -Rp ~/$f/. $BACKUP/$f/ || return 1
    elif [[ -e ~/$f ]]; then cp -Lp ~/$f $BACKUP/$f || return 1
    fi
  done
  [[ -e ~/.ssh/config ]] && { cp -Lp ~/.ssh/config $BACKUP/ssh-config || return 1 }
  return 0
}

put() { mkdir -p ~/$1:h && cat $STAGE/$1 > ~/$1 }   # cat: Symlinks (Dotfiles-Repo) bleiben erhalten

do_write() {
  backup setup || { print 'Sicherung fehlgeschlagen, nichts verändert.'; return 1 }
  local f
  # .zshrc kommt zuletzt, damit sie nie auf fehlende Dateien zeigt.
  for f in .zprofile .zsh_plugins.txt .zsh/options.zsh .zsh/tools.zsh .zsh/setup.conf \
           .zsh/rahmen/config.zsh .zsh/rahmen/rahmen.plugin.zsh .zsh/aliases.zsh .zsh/local.zsh .zshrc; do
    [[ -e $STAGE/$f ]] || continue
    put $f || return 1
  done
  mkdir -p ~/.zsh/completions
  # Eine Kopie behalten, damit --theme und --restore später noch gehen.
  [[ $SELF == ${INSTALLED:A} ]] || cp $SELF $INSTALLED || return 1
  # Leer oder fehlend: die Shell lädt die Plugins dann beim ersten Start.
  if [[ -s $STAGE/.zsh_plugins.zsh ]]; then put .zsh_plugins.zsh
  else rm -f ~/.zsh_plugins.zsh
  fi
  on t_uv && (( $+commands[uv] )) && uv generate-shell-completion zsh > ~/.zsh/completions/_uv
  return 0
}

formula() { $BREW list --formula ${1:t} >/dev/null 2>&1 || $BREW install $1 }
cask()    { $BREW list --cask $1 >/dev/null 2>&1 || $BREW install --cask $1 }

do_bundle() {
  local a=${BREW:h:h}/opt/antidote/share/antidote/antidote.zsh
  [[ -r $a ]] || { print 'Antidote fehlt.'; return 1 }
  zsh -fc 'source $1 && antidote bundle <$2 >$3' - $a $STAGE/.zsh_plugins.txt $STAGE/.zsh_plugins.zsh ||
    { : > $STAGE/.zsh_plugins.zsh; return 1 }
}
do_nvm() {
  local s=$STAGE/nvm-install.sh
  mkdir -p ~/.nvm
  curl -fsSL -o $s https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh &&
    NVM_DIR=$HOME/.nvm PROFILE=/dev/null NODE_VERSION= bash $s
}
do_node() {
  local v=$V[s_node]
  [[ $v == lts ]] && v='lts/*'
  NVM_DIR=$HOME/.nvm bash -c '. "$NVM_DIR/nvm.sh" --no-use && nvm install "$1" && nvm alias default "$1"' - $v
}
do_python() { uv python install }

do_ssh() {
  local c=~/.ssh/config add=
  mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch $c && chmod 600 $c || return 1
  if on s_github && ! grep -qiE '^[[:space:]]*Host[[:space:]]+(.*[[:space:]])?github\.com' $c; then
    add+=$'Host github.com\n  IdentityFile ~/.ssh/github\n\n'
  fi
  if on s_chain && ! grep -qi 'UseKeychain' $c; then
    add+=$'Host *\n  IgnoreUnknown UseKeychain\n  AddKeysToAgent yes\n  UseKeychain yes\n\n'
  fi
  [[ -n $add ]] || return 0
  print -rn -- $'\n'"$MARK_A"$'\n'"$add$MARK_B"$'\n' >> $c
}

github_key() {  # im Vordergrund, weil ssh-keygen nach dem Passwort fragt
  local k=~/.ssh/github
  print
  if [[ -e $k ]]; then print "  ~/.ssh/github gibt es schon und bleibt unverändert."
  else
    print '  Neuer SSH-Key für GitHub. Bitte ein Passwort vergeben:\n'
    ssh-keygen -t ed25519 -f $k -C "${USER}@$(hostname -s 2>/dev/null)" </dev/tty ||
      { FAILED+=('SSH-Key für GitHub'); return }
  fi
  (( $+commands[pbcopy] )) && [[ -r $k.pub ]] && pbcopy < $k.pub && KEY_COPIED=1
}

step() {  # TITEL BEFEHL...
  local title=$1 REPLY acc ok bad; shift
  local -a spin=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  local -i i=0 rc
  fg $V[c_color]; acc=$REPLY; fg '#66FFA6'; ok=$REPLY; fg '#FF8A80'; bad=$REPLY
  if [[ $MODE == dry ]]; then print -r -- "  $acc·$R $title"; return 0; fi
  print -r -- $'\n'"=== $title: $*" >> $LOG
  "$@" </dev/null >>$LOG 2>&1 &
  CHILD=$!
  [[ -t 1 ]] && print -n '\e[?25l'
  while kill -0 $CHILD 2>/dev/null; do
    [[ -t 1 ]] && print -nr -- $'\r'"  $acc$spin[$(( i++ % 10 + 1 ))]$R $title"
    sleep 0.1
  done
  wait $CHILD; rc=$?
  CHILD=
  [[ -t 1 ]] && print -n '\r\e[K\e[?25h'
  if (( rc )); then print -r -- "  $bad✗$R $title"; FAILED+=($title)
  else print -r -- "  $ok✓$R $title"
  fi
  return rc
}

preflight() {
  [[ $(uname -s) == Darwin ]] || die 'Dieses Setup ist für macOS gedacht.'
  (( EUID )) || die 'Bitte ohne sudo starten.'
  # Unter Rosetta meldet uname x86_64, obwohl der Mac einen M-Chip hat.
  if [[ $(uname -m) == arm64 || $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]]; then
    BREW=/opt/homebrew/bin/brew
  else
    BREW=/usr/local/bin/brew
  fi
}

install_brew() {
  [[ -x $BREW ]] && return 0
  local s
  print '\n  Homebrew wird installiert. Der Installer fragt nach deinem Mac-Passwort.\n'
  s=$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh) && [[ -n $s ]] &&
    /bin/bash -c $s </dev/tty
  [[ -x $BREW ]] || die 'Homebrew ließ sich nicht installieren. Deine Konfiguration ist unverändert.'
}

run_setup() {
  if [[ $MODE != dry ]]; then
    mkdir -p ~/Library/Logs
    LOG=~/Library/Logs/rahmen-setup.log; : > $LOG
  fi
  print
  [[ $MODE == dry ]] || install_brew
  [[ -x $BREW ]] && eval "$($BREW shellenv)"
  export HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_ASK=1 NONINTERACTIVE=1 GIT_TERMINAL_PROMPT=0
  typeset -gU path; path=(~/.local/bin $path)
  stage || die 'Die Konfiguration ließ sich nicht erzeugen. Es wurde nichts verändert.'

  step 'Antidote (Plugin-Manager)' formula antidote
  on t_fzf     && step 'fzf' formula fzf
  on t_zoxide  && step 'zoxide' formula zoxide
  on t_uv      && step 'uv' formula uv
  on t_lazyssh && step 'lazyssh' formula lord-helicon/tap/lazyssh
  on t_font    && step 'JetBrainsMono Nerd Font' cask font-jetbrains-mono-nerd-font
  rehash
  on t_uv && on s_python && step 'Python' do_python
  if on t_nvm; then
    step "nvm $NVM_VERSION" do_nvm && [[ $V[s_node] != none ]] && step 'Node' do_node
  fi
  step 'Plugins herunterladen' do_bundle
  if step 'Sicherung und Konfiguration schreiben' do_write; then
    (( V[s_chain] || V[s_github] )) && step 'SSH-Konfiguration' do_ssh
    [[ $MODE != dry ]] && on s_github && github_key
  fi
  finish
}

finish() {
  local REPLY acc; fg $V[c_color]; acc=$REPLY
  print
  if [[ $MODE == dry ]]; then
    print -r -- "  Probelauf: nichts installiert oder verändert."
    print -r -- "  Die erzeugten Dateien liegen zum Ansehen in:"
    print -r -- "  $STAGE"; return
  fi
  if (( $#FAILED )); then
    print -r -- "  Nicht geklappt: ${(j:, :)FAILED}"
    print -r -- "  Details: ~/Library/Logs/rahmen-setup.log"
    print -r -- "  Du kannst das Setup einfach noch einmal starten."
  else
    print -r -- "  $acc┏[$R${BOLD}Fertig$R$acc]$R"
  fi
  print '\n  Als Nächstes:'
  on t_font && on c_nerd && print -r -- '  - Im Terminal die Schrift "JetBrainsMono Nerd Font" einstellen'
  print -r -- "  - Ein neues Terminalfenster öffnen"
  if (( KEY_COPIED )); then
    print -r -- "  - Der öffentliche SSH-Key ist kopiert. Einfügen unter:"
    print -r -- "    https://github.com/settings/ssh/new"
  fi
  [[ ${SHELL:t} == zsh ]] || print -r -- "  - ZSH als Standard setzen: chsh -s /bin/zsh"
  print -r -- $'\n'"  Zurück zum alten Stand: zsh ~/.zsh/rahmen-setup.zsh --restore"
}

run_theme() {
  [[ -r ~/.zsh/rahmen/rahmen.plugin.zsh ]] && grep -qsF -- $OURS ~/.zshrc ||
    die 'Der Prompt ist noch nicht über dieses Setup eingerichtet.'
  tui_start
  form 'Aussehen ändern' '↑↓ wählen · ←→ ändern · e eingeben · Enter speichern · b Ende' \
    c_color c_nerd c_trans c_side c_stamp c_exec c_batt '-' !preview ||
    { tui_stop; print 'Nichts verändert.'; exit 0 }
  tui_stop
  backup theme || die 'Sicherung fehlgeschlagen, nichts verändert.'
  gen_theme > ~/.zsh/rahmen/config.zsh && gen_rahmen > ~/.zsh/rahmen/rahmen.plugin.zsh &&
    gen_conf > ~/.zsh/setup.conf || die 'Speichern fehlgeschlagen.'
  print 'Gespeichert. Mit "exec zsh" ist es sofort aktiv.'
}

restore_info() {
  local -a f=( $BACKUPS/$V[restore]/*(ND:t) )
  reply=("Enthält: ${(j:, :)f:-keine Dateien, der Mac war noch leer}" ""
         "Der jetzige Stand wird vorher ebenfalls gesichert."
         "Programme bleiben installiert, ~/.ssh/config bleibt unverändert.")
}
run_restore() {
  local -a b=( $BACKUPS/*_*(N/On:t) )
  local src f
  (( $#b )) || die 'Es gibt noch keine Sicherung.'
  opt restore $b[1] ${(j:|:)b} 'Sicherung' 'Mit ←→ durch die Sicherungen blättern, neueste zuerst.'
  tui_start
  form 'Sicherung zurückholen' '←→ blättern · Enter zurückholen · b Ende' restore '-' !restore_info ||
    { tui_stop; print 'Nichts verändert.'; exit 0 }
  tui_stop
  src=$BACKUPS/$V[restore]
  # Hier wird nichts gelöscht: der jetzige Stand wandert in eine neue Sicherung.
  BACKUP=$BACKUPS/$(date +%Y-%m-%d_%H-%M-%S)_restore
  mkdir -p $BACKUP && chmod 700 $BACKUP || die 'Sicherung fehlgeschlagen, nichts verändert.'
  for f in $MANAGED; do
    [[ -e ~/$f || -L ~/$f ]] && { mv ~/$f $BACKUP/$f || die "~/$f ließ sich nicht sichern." }
    if [[ -d $src/$f ]]; then mkdir ~/$f && cp -Rp $src/$f/. ~/$f/
    elif [[ -e $src/$f ]]; then cp -p $src/$f ~/$f
    fi || die "~/$f ließ sich nicht zurückholen. Der Stand davor liegt in $BACKUP"
  done
  print -r -- "Zurückgeholt: $V[restore]"
  print 'Bitte ein neues Terminalfenster öffnen.'
}

# ====================================================================== Start

typeset -i yes=0
for a in "$@"; do
  case $a in
    --dry-run) MODE=dry ;;
    --theme)   MODE=theme ;;
    --restore) MODE=restore ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,10p' $ZSH_ARGZERO | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) print -u2 -r -- "Unbekannte Option: $a (Hilfe: --help)"; exit 2 ;;
  esac
done
load_conf
preflight
case $MODE in
  theme)   run_theme ;;
  restore) run_restore ;;
  *)       (( yes )) || wizard; run_setup ;;
esac
exit $(( $#FAILED > 0 ))
