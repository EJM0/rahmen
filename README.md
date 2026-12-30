# rahmen

A fast, framed two-line prompt for ZSH. *Rahmen* is German for "frame".

![Preview of the rahmen prompt](assets/preview.svg)

- **Never waits.** Git, tool versions and battery load in the background.
- **Keeps scrollback short.** Once you press Enter (or Ctrl-C), an old prompt shrinks to a timestamp and your command.
- **Shows only what matters.** Username outside git repos and over SSH, run time for slower commands, battery when it is low.
- **Pure ZSH.** No extra programs for the prompt itself.

## Install

### Just the prompt

With [antidote](https://github.com/mattmc3/antidote), add this to `~/.zsh_plugins.txt`:

```
EJM0/rahmen
```

Or by hand:

```sh
git clone https://github.com/EJM0/rahmen ~/.zsh/rahmen
echo 'source ~/.zsh/rahmen/rahmen.plugin.zsh' >> ~/.zshrc
```

Get new versions with `antidote update` (or `git pull`). Turn off any other prompt theme. The symbols need a [Nerd Font](https://www.nerdfonts.com). Without one, set `RAHMEN_NERD_FONT=0`.

### Complete setup for a new Mac

The setup script adds plugins, tools and sensible defaults around the prompt. Its interface is in German.

```sh
curl -fsSLO https://raw.githubusercontent.com/EJM0/rahmen/main/rahmen-setup.zsh
zsh rahmen-setup.zsh --dry-run   # only generates the files so you can look at them
zsh rahmen-setup.zsh
```

> [!IMPORTANT]
> The setup **replaces `~/.zshrc`**. Simple aliases are carried over, anything else in it is not. The old file is saved in `~/.zsh-backup/` first, and your own settings belong in `~/.zsh/local.zsh`.

<details>
<summary>What it can install and change</summary>

Everything except Homebrew and antidote can be switched off in the menu.

| | |
|---|---|
| Plugins | fzf-tab, zsh-autosuggestions, fast-syntax-highlighting, history-substring-search, zsh-completions |
| Tools | fzf, zoxide, uv with Python, nvm with Node, JetBrainsMono Nerd Font; lazyssh (third-party tap, off by default) |
| Replaced | `~/.zshrc`, `~/.zsh_plugins.txt` (plugins you added stay), `~/.zsh/options.zsh`, `~/.zsh/tools.zsh` |
| Extended | `~/.zprofile`, and `~/.ssh/config` to keep key passphrases in the macOS keychain |

Homebrew and nvm are installed with their official install scripts.

</details>

## Change it later

Type `rahmen-setup` in any terminal. If you use only the prompt, it opens a menu for colors, symbols and timestamps with a live preview. If you used the complete setup, it opens that again with your last choices.

| Command | |
|---|---|
| `rahmen-setup --theme` | change only the look |
| `rahmen-setup --restore` | go back to an earlier backup |

## Reading the prompt

| Symbol | Meaning |
|---|---|
| `≡` `↑1` `↓2` `≢` | in sync, ahead, behind, remote branch is gone |
| `+1` `~2` `-1` `?1` | added, changed, deleted, untracked |
| `●+1` `●~1` `●-1` | the same, already staged |
| `✖1` `⚑1` | conflicts, stashes |
| `✦1` | programs paused with Ctrl-Z or running in the background (`fg` brings one back) |
| `x127 NOTFOUND` | exit code and what it means |

`rahmen-info` shows folder, git state, run time and result of your last 5 commands, `rahmen-info 20` of the last 20. This is kept in memory only.

## Options

`rahmen-setup` covers most of these and saves them in `~/.zsh/rahmen/config.zsh`. To set them by hand, put them in `~/.zshrc` **before** the prompt is loaded. Choices saved by the menu win.

| Option | Default | |
|---|---|---|
| `RAHMEN_COLOR` | `'#CB4B16'` | frame color |
| `RAHMEN_NERD_FONT` | `1` | `0` uses plain symbols |
| `RAHMEN_USER` | `auto` | username outside git repos, over SSH (with hostname) or as root; `1` always, `0` never |
| `RAHMEN_BRANCH_MAX` | `30` | shorten longer branch names |
| `RAHMEN_EXEC_MIN` | `1` | show run time from this many seconds |
| `RAHMEN_BATTERY_BELOW` | `15` | show battery below this percentage (macOS) |
| `RAHMEN_TRANSIENT` | `1` | `0` keeps old prompts in full |
| `RAHMEN_STAMP` | `'%d.%m. %H:%M'` | timestamp format, empty for none |
| `RAHMEN_STAMP_SIDE` | `left` | or `right` |
| `RAHMEN_TOOLS` | `(node python rust dart lua crystal)` | versions to show inside matching projects |

## Development

The setup loads the prompt from this repository through antidote, so `rahmen.plugin.zsh` is the only copy. Run the tests with:

```sh
python3 tests/test_rahmen.py
```

## License

[MIT](LICENSE)
