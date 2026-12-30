#!/bin/zsh -f
# Copies rahmen.plugin.zsh into the setup script, which carries its own copy
# so that it works as a single download.
#   zsh tools/embed.zsh           update the copy
#   zsh tools/embed.zsh --check   only compare, exit 1 if they differ
emulate -R zsh
cd -- ${0:A:h:h} || exit 1
tmp=$(mktemp) || exit 1
trap 'rm -f -- $tmp' EXIT
awk '
  /^RAHMEN_PLUGIN_EOF$/ { skip = 0 }
  !skip { print }
  /^cat <<.RAHMEN_PLUGIN_EOF.$/ { while ((getline l < "rahmen.plugin.zsh") > 0) print l; skip = 1 }
' rahmen-setup.zsh > $tmp || exit 1
zsh -nf $tmp || exit 1
if cmp -s $tmp rahmen-setup.zsh; then print 'in sync'; exit 0; fi
[[ $1 == --check ]] && { print -u2 'rahmen-setup.zsh is outdated, run: zsh tools/embed.zsh'; exit 1 }
cat $tmp > rahmen-setup.zsh && print 'updated'
