# dotfiles

Personal configuration files, managed with [GNU Stow](https://www.gnu.org/software/stow/).
Cloning this repo onto a new machine and stowing the packages recreates my
shell, editor, multiplexer, and Git setup with minimal fuss.

## How this repo is laid out

Each top-level directory is a **stow package**. Its internal structure mirrors
your home directory, and Stow creates symlinks from `$HOME` into this repo.

```
dotfiles/
├── bash/                 -> package "bash"
│   └── .bashrc               ~/.bashrc
├── copilot/              -> package "copilot"
│   └── .copilot/
│       ├── skills/...        ~/.copilot/skills/...
│       ├── hooks/...         ~/.copilot/hooks/... (pane autosave)
│       ├── settings.json     ~/.copilot/settings.json
│       └── mcp-config.json   ~/.copilot/mcp-config.json
├── git/                  -> package "git"
│   └── .gitconfig            ~/.gitconfig
├── nvim/                 -> package "nvim"
│   └── .config/nvim/...      ~/.config/nvim/...
├── powershell/           -> Windows only (stow ignores it)
│   └── profile.ps1           loaded by both PowerShell profiles
├── tmux/                 -> package "tmux"
│   └── .tmux.conf            ~/.tmux.conf
├── wezterm/              -> package "wezterm"
│   └── .config/wezterm/
│       ├── wezterm.lua       ~/.config/wezterm/wezterm.lua
│       └── workspaces.json   ~/.config/wezterm/workspaces.json
└── setup-windows.ps1     -> Windows native linker + startup task installer
```

So `stow nvim` symlinks `~/.config/nvim` → `dotfiles/nvim/.config/nvim`.

## How Stow decides what to symlink (tree folding)

You may notice Stow links a single **file** for the `git` package but a whole
**directory** for `nvim`. It's due to an algorithm
called **tree folding**: Stow creates a symlink at the *shallowest point where
the target path doesn't already exist*. The question is not "file or
directory?", it's "how deep do I have to descend before I hit something that's
already there?"

**`git` package** - `dotfiles/git/.gitconfig` → `~/.gitconfig`

To link the top-level `git/` folder, Stow would have to create the link at `~`
itself, but `~` already exists. So it descends into `~` and links the next
level: the file `.gitconfig`. It stopped at a file only because everything
above it already existed.

**`nvim` package** - `dotfiles/nvim/.config/nvim/...` → `~/.config/nvim`

- `~` exists → descend
- `~/.config` exists (many apps use it) → descend
- `~/.config/nvim` does **not** exist yet → **stop and link the whole directory**

Stow "folds" the entire subtree into a single symlink. If `~/.config/nvim` had
already existed as a real directory, Stow would descend further and link each
file individually instead.

```
~ (exists)          ~/.config (exists)          ~/.config/nvim (missing) → link whole dir
~ (exists)          .gitconfig (missing) → link the file
```

## Prerequisites

- `git`
- `stow` - GNU Stow is a Linux/macOS/WSL tool. On Windows, run these steps
  from **WSL**

## Applying the dotfiles on a new machine

```bash
# 1. Clone the repo into your **home directory**
git clone <repo-url> ~/dotfiles
cd ~/dotfiles

# 2. Stow the packages you want (creates symlinks in $HOME)
stow bash
stow nvim
stow tmux
stow git

# ...or stow everything at once
stow */
```

By default Stow targets the parent of the current directory. Since the repo is
cloned at `~/dotfiles`, the target is `~`, which is what we want. To be explicit:

```bash
stow --target="$HOME" nvim
```

### Handling conflicts with existing files

Stow refuses to overwrite a real file that isn't already its symlink. If you
already have, say, a `~/.bashrc`, either back it up first:

```bash
mv ~/.bashrc ~/.bashrc.backup
stow bash
```

...or let Stow **adopt** the existing file into the repo (moves the file into
the package, then symlinks it back). Review the diff afterwards:

```bash
stow --adopt bash
git diff          # inspect what adopt pulled in; reset if unwanted
```

## The `git` package (important)

`git/.gitconfig` holds only **portable** settings (line-endings, filemode,
aliases). Machine-specific settings - your identity and credential helpers -
live in `~/.gitconfig.local`, which is **not** tracked here. The base config
includes it automatically.

After `stow git`, create the local override on each machine:

```bash
cat > ~/.gitconfig.local <<'EOF'
[user]
	name = Utkarsh Saxena
	email = utsaxena@microsoft.com   # or your personal email on a personal box

[credential]
	helper = manager-core            # Windows/WSL: git-credential-manager
EOF
```

> Tip: to use different emails for work vs personal repos automatically, use
> conditional includes in `~/.gitconfig.local`:
> ```ini
> [includeIf "gitdir:~/personal/"]
>     path = ~/.gitconfig-personal
> ```

## Everyday commands

```bash
# Re-apply after editing files or adding new ones in a package
stow -R nvim          # restow (unstow + stow)

# Remove a package's symlinks (does not delete the repo files)
stow -D tmux          # delete/unstow

# Preview changes without touching the filesystem
stow -nv nvim         # dry-run, verbose
```

## Windows Setup (No Cross-OS Symlinks)

To keep file I/O fast and avoid cross-OS symlink issues between Windows and WSL, maintain separate git clones of `dotfiles` on each OS (`~/dotfiles` in WSL and `C:\Users\<user>\dotfiles` on Windows) synced via GitHub.

From PowerShell 7 (`pwsh`) with Developer Mode on, or from an elevated shell:

```powershell
cd ~\dotfiles
.\setup-windows.ps1
```

Windows PowerShell 5.1 can't create file symlinks without admin, even with Developer Mode on. The script fails instead of falling back to hard links, because a hard link silently stops tracking the repo once git or an app replaces the file.

`setup-windows.ps1` creates native Windows directory junctions and file symlinks (backing up any existing files first) for:
- `~/.config/wezterm` → `dotfiles/wezterm/.config/wezterm`
- `$env:LOCALAPPDATA\nvim` → `dotfiles/nvim/.config/nvim`
- `~/.copilot/skills`, `~/.copilot/settings.json` and `~/.copilot/mcp-config.json`
- `~/.tmux.conf` and `~/.gitconfig`
- Appends a loader line to the Windows PowerShell 5.1 and PowerShell 7 profiles (under Documents) that dot-sources `dotfiles/powershell/profile.ps1`. Documents may be synced by OneDrive, so the script appends a line there instead of creating a symlink.
- Registers the `Dotfiles-WezTerm-Workspace` Windows logon scheduled task (pass `-SkipStartupTask` to skip or `-UnregisterStartupTask` to remove).

Run `.\setup-windows.ps1 -Check` to verify every link without changing anything. It exits non-zero and names any path that has turned back into a regular file, or any profile that is missing its loader line.

## Copilot CLI config sync

The `copilot` package shares three things across WSL and Windows: `settings.json` (preferences, plugins, marketplaces), `mcp-config.json` (MCP servers), `skills/` and `hooks/`. Both CLIs write through the symlinks, so `copilot config …`, `/model --global`, `/config` and `copilot mcp add` edit the file in this repo. Commit the change on one machine and pull it on the other.

Everything else in `~/.copilot` stays machine-local and must not be added here. `config.json` holds login tokens and CLI-managed state, and `permissions-config.json` holds tool approvals keyed by OS-specific paths.

If a config file stops being a symlink, `.bashrc` prints a warning at shell start on WSL. On Windows, `setup-windows.ps1 -Check` reports it. To repair either one, merge the drifted file into the dotfiles copy, delete it, and relink (`stow copilot` or `.\setup-windows.ps1`).

### Why `copilot` is a shell function

An organization-managed model default replaces the `model` from `settings.json` when a session starts and clears `contextTier`. Picking the model again in `/model` then gives it the default tier. Launch flags take precedence over the managed default. So `.bashrc` and `powershell/profile.ps1` define a `copilot` function that reads `model` and `contextTier` from `settings.json` and passes them as `--model` and `--context` to new sessions. Subcommands (`copilot mcp …`), `--resume`, `--continue` and explicit `--model` or `--context` pass through unchanged. Use `command copilot` in bash to bypass it.

### Pane session autosave

When you switch, fork, resume or start a session inside a startup Copilot pane, `workspaces.json` follows it. Nothing is needed on your side beyond sending a prompt.

How the parts connect:

1. When `wezterm.lua` spawns a `copilot` pane from a tab in `workspaces.json`, it gives that pane three environment variables: `DOTFILES_TAB` (tab title), `DOTFILES_PANE` (1-based pane index) and `DOTFILES_WS_JSON` (the `workspaces.json` path WezTerm read). WSL panes get them through an `export` in the launch command, and Windows panes through `set_environment_variables`. Panes opened by hand or from the `Ctrl-x s` picker don't get them, so the hook ignores those panes.
2. Copilot CLI loads every `~/.copilot/hooks/*.json`. `hooks/pane-autosave.json` registers an `agentStop` hook, which runs after every reply and receives the current `sessionId` on stdin. Hooks inherit the pane's environment, so the hook knows which tab and pane it is running in.
3. `hooks/pane-autosave.mjs` looks up the session in `~/.copilot/session-state/<id>/workspace.yaml`. It uses the name when you set one with `/rename` (`user_named: true`) and the session ID otherwise, since auto-generated titles are neither stable nor unique. If that pane's `session` already matches, it exits immediately. Otherwise it takes a lock, writes the new value, adds a `copilot_sessions` entry for named sessions that are missing one, and commits.
4. The commit happens in the clone that owns the file WezTerm reads. That is the **Windows clone**, even when the hook runs in WSL. All changes go into a single rolling commit, `wezterm: autosave pane sessions`, whose body lists the latest `<tab> pane <n>: <session>` lines. While that commit isn't on any remote-tracking branch it gets amended. Once pushed, the next save starts a new one. If `workspaces.json` already had uncommitted edits, the hook writes the file but skips the commit, so it never sweeps your manual edits into an autosave.

The hook never pushes or fetches, and errors never block Copilot. Each action is logged to `~/.copilot/logs/pane-autosave.log`. After pulling into the WSL clone you may need `git pull --rebase` if you also edited `workspaces.json` there.

## Declarative Multi-OS Workspace (`wezterm/.config/wezterm/workspaces.json`)

WezTerm acts as the unified terminal multiplexer across both Windows PowerShell and WSL Ubuntu, using the same `Ctrl-x` prefix and keybindings as `.tmux.conf`:

- **`Ctrl-x |`** / **`Ctrl-x -`**: Split pane right / down (inherits current pane OS & directory)
- **`Ctrl-Left/Right/Up/Down`**: Navigate panes directly
- **`Ctrl-x z`**: Toggle pane zoom
- **`Ctrl-x m`** / **`Ctrl-x ;`**: Mark a pane / toggle zoomed between the marked pane and the current one (route between them doesn't matter)
- **`Ctrl-x c`** / **`Ctrl-x u`**: New tab in current OS / new WSL Ubuntu tab
- **`Ctrl-x 1..9`** / **`Ctrl-x n`** / **`Ctrl-x p`**: Switch tabs
- **`Ctrl-x s`** / **`Ctrl-x S`**: Fuzzy picker for named Copilot sessions in `workspaces.json` (opens in split pane or new tab)

To add or change startup tabs, panes, or named Copilot sessions, edit `wezterm/.config/wezterm/workspaces.json`:
- **`settings.layout_mode`**: Set to `"single_window"` (all tabs in one WezTerm window) or `"by_window_group"` (separate OS windows grouped by each tab's `"window"` property).
- **`copilot_sessions`**: Central registry of named Copilot CLI sessions (`os`, `cwd`, `name`, `description`), used by both startup panes and the `Ctrl-x s` interactive picker.
- **`tabs`**: Ordered list of tabs and their split panes (`nvim`, `copilot`, `shell`, or `command`).