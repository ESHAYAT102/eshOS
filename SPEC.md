# eshOS spec

An Arch-based system that looks and behaves like my current setup, with only
what I use. Published at <https://github.com/ESHAYAT102/eshOS>.

Status: draft, 2026-11-30. Items marked *(assumed)* still need a yes.

## Rules

1. No `mise`, anywhere. Tools are real packages.
2. No Omarchy package repository. Packages come from Arch's repositories or the
   AUR. AUR software that is preinstalled is built into an eshOS repository.
3. Notch/pill only. No menu bar, no dock, no widgets, no plugin system.
4. Lists and prompts open in the notch, never in a separate menu window.
5. Lightweight: as little disk use as possible.
6. No release channels.
7. Forked MIT code keeps its copyright notices.
8. No personal data or secrets are hardcoded into the OS.

## Desktop

- Hyprland: current look and keybindings; Omarchy commands replaced by ours.
- Window layouts: tiling (default *(assumed)*) and scrolling only. No floating
  layout. Single windows and dialogs can still float *(assumed)*.
- No title bars on any window (no `hyprbars`).
- `sudo` always asks in the notch: from any terminal, script or tool, not only
  interactive shells. Face unlock tries first. The terminal prompt is used only
  when the notch cannot be reached or is not installed.
- Notch/pill (fork of the island) with my changes built in, including fuzzy search.
- Menu commands (installing, removing, updating, setup questions, About) run in
  the notch as real screens, never as a terminal inside it. They are minimal: a
  ring, one plain sentence, a progress bar and Stop. Raw output is never shown,
  except behind Details after a failure; the terminal appears only when a
  command asks something no screen handles.
- The notch shows Claude Code and Codex at work, and every live activity keeps
  the same gap at its end as above and below.
- Lock screen: the Pill design. Boot and login screens: ESH.
- Wallpapers and themes: switched only from the notch. No desktop double-click.
- Theme: Catppuccin Mocha by default. Omarchy themes must work unchanged.
- Keep: notifications, volume/brightness popups, password prompts, idle lock and
  suspend, app theming, Wi-Fi, Bluetooth, audio, power, clipboard, screenshots,
  firewall, disk encryption, snapshots, updates.
- Keep: Glance face unlock, Voxtype dictation, confetti, ZapFast pill, storage
  card, weather, calendar, AI agent usage, Vicinae, stay awake during media.
- XCompose: every shortcut of the current setup, with Caps Lock as the compose
  key. The four personal ones (phone, email, name, website) are not part of the
  OS: setup asks for name, email and phone number, and Enter skips. `e` `3` types the red
  heart (`e` `h` stays the hug). Keep a bare `fcitx5` so shortcuts work in all
  apps *(assumed)*.
- zsh: current setup, without the `s`, `w` and `ss` aliases.
- Fonts: every font of the current setup, including the hand-added ones.
- Emoji: the iOS emoji font everywhere a system font can apply it.
- Icons: the current `MacOS Icons` theme, with the MacTahoe cursor.
- Drop: Ollama at login, `fcitx5` Chinese/Japanese/Korean add-ons, and the other plugins (Proton VPN, Cobalt,
  Omanote, OmaIce, keyboard cleaner, Mission Control, Audio Plus, clock with
  seconds).

A new home folder holds only `code`, `Documents`, `Downloads`, `Music`,
`Pictures` and `Videos`.

## Preinstalled

| Group | Apps |
|---|---|
| Defaults | Zen (browser), Ghostty (terminal), Neovim with the current LazyVim config, Zed with the current settings |
| Files and media | Nautilus, mpv, Loupe, Papers, Shotwell, dcraw, Ente Photos, Sonora, kew, cava, Tensaku |
| Terminal | zsh with the current prompt, git, btop, fzf, ripgrep, eza, bat, zoxide, Yazi, tmux, Lazygit, lsd, tree, 7zip, wget, tty-clock, stormy, disktree |
| Chat and media | Discord, Telegram, Spotify, ZapFast, Pop |
| Notes and sharing | Obsidian, LocalSend |
| AI | Claude Desktop, Claude Code, Codex CLI, OpenCode CLI, Herdr CLI, Crush, T3 Code (nightly) |
| Development | Docker, Lazydocker, GitHub CLI, GitLab CLI, Go, Bun, pnpm, git-open, port-whisperer, localterm, moonify, milo, yoinks |
| Own tools | Argus, skate, skater |
| Remote | Moonlight, Sunshine, mosh |
| System | nwg-look |
| Games | Better Horizon (`gitlab.com/eshayat/better-horizon`) |
| Desktop | Voxtype, Tailscale, Vicinae, Glance (needs packaging) |

No calculator app: the notch and Vicinae have one.

No Node. The JavaScript tools run on Bun; localterm,
port-whisperer and yoinks expect Node, so test each one *(assumed to work)*.
Argus and skater are built from `get.eshayat.com` when the ISO is built.
Better Horizon's package is about 70 MB, needs Python, and its installer accepts
a local archive for offline installs. Minecraft files are not included.

## Installer and ISO

- Everything preinstalled is inside the ISO. Installing needs no network.
  Further apps (desktop/default/apps/catalog.json) are chosen during setup and
  downloaded then.
- The ISO carries a prebuilt system image that is written to disk, rather than
  installing package by package. Hardware setup and the pacman keyring are done
  on first boot.
- Goal: as fast as the disk allows, under 30 seconds on this laptop. Measure it.
- Setup screens: the unlock screen's Catppuccin colours (mauve `#cba6f7`) and
  the ESH ASCII art.
- While installing, the screen holds only the ESH art in the middle: its
  underline is the progress bar, with the percentage below as plain text.
- Nothing Omarchy appears on any screen, name or path. Required copyright
  notices stay in licence files.

## Onboarding

Agreed 2026-11-30. On the first login the notch opens one large card, in
Raycast's style: one step at a time with progress dots, a large icon, a title,
one line of text and one main button. `Enter` continues and every step has
Skip. Finished steps are detected and ticked. Closed early, the pill shows how
far it got and reopens it; the menu reopens it too.

| # | Step | In the notch |
|---|---|---|
| 0 | Welcome | ESH art |
| 1 | Face unlock | Glance's own enrolment view, drawn in the island: the large mirrored camera disc cropped on the face, inside 80 ticks that sweep blue for left, up, right and down and pulse for centre, ending in a ring and check mark. Turns on face unlock for the lock screen and `sudo`. Skipped without a camera |
| 2 | Internet | Wi-Fi list and password; passes by itself on a cable |
| 3 | Choose your apps | The apps not on the ISO, the recommended ones ticked, `A` ticks all. They install while the next steps go on; the same list is under Install in the menu |
| 3a | Update | Brings the system and apps up to date, as the packages on the ISO age. Takes a snapshot first, runs in the background while the next steps go on, and offers a restart at the end if one is needed |
| 4 | Tailscale | QR code and a button to open the sign-in page, then the machines |
| 5 | Claude Code | Sign in, ticked once signed in |
| 6 | Codex | The same |
| 7 | GitHub | The one-time code in large type, already copied |
| 8 | GitLab | Address and token of a server the user types |
| 9 | ZapFast | Link WhatsApp by QR code |
| 10 | Shortcuts | Press each shortcut to move on |
| 11 | Done | Confetti, a list of what was skipped, and a restart if the update needs it |

- Skipping the internet step skips the update and every sign-in, listed at the
  end to finish later. Face unlock and shortcuts need no network.
- Face data is encrypted with the login password. The password is never saved:
  Glance is armed when it is typed (unlock screen, lock screen, `sudo` prompt,
  onboarding). A password change enrols the face again.
- At startup the password is typed once, on the ESH unlock screen. It reaches
  the desktop in memory (kernel keyring, removed as soon as it is read), where
  it readies face unlock. No login or lock screen follows.
- No app is ever locked: the keyring where apps keep their sign-ins has no
  password, as on the current setup. The encrypted disk protects it.
- No browser sign-in step.

## Menu

### Apps

### Appearance
Theme, Background, Font, Icons, window gaps, corners, opacity, single-window
ratio, branding (screensaver and About art), workspace layout, animations.

### Trigger
Toggles (stay awake, silence notifications, night light, screensaver, crash
capture), emoji, clipboard history, reminders, capture (screenshot, recording,
OCR, QR, color), transcode, share and receive, hardware (laptop display,
mirroring, hybrid GPU, touchpad, haptics, touchscreen), speed tests, Tailscale.

### Setup
- Default browser (Zen), terminal (Ghostty), editor (Neovim, Zed)
- Security: fingerprint, Glance face unlock, FIDO2, SSH server, SSH agent,
  Docker without sudo, passwordless sudo, passwordless login
- Git, edit configs (Hyprland, Hyprsunset, XCompose)
- Keybindings (edit)
- Language, formats, timezone
- DNS, hostname, Wi-Fi QR

### Install
- Package, AUR
- AI desktop apps, AI command-line tools (table below)
- Command-line tools: GitHub, Hunk, Cloudflare
- Development, editors, browsers, terminals
- Style: themes, backgrounds, icons, fonts

### Remove
Matching entries for Install, plus security.

### Update
System, kernel, reset configs, extra themes, extra icons, restart shell or night
light, restart audio/Wi-Fi/Bluetooth/trackpad, firmware,
password, time.

### Learn
Keybindings only, shown in the notch.

### System
About, screensaver, lock, suspend, hibernate (swap set up on request, because it
costs disk space), logout, snapshots, reboot, reboot to BIOS, shutdown.

### URL shortcuts
Add, remove, edit.

### Removed
Floating layout, title bars, menu bar, dock, plugins, dictation chooser, keyboard layouts and input methods,
web apps, terminal apps, services, gaming, Windows VM, preinstalled apps,
factory reset, release channel, games, other Learn links.

## Package sources

Checked by name on 2026-11-30. AUR recipes have not been reviewed.
`extra` = Arch repository.

| AI desktop app | Package | Source |
|---|---|---|
| Amp | `amp-desktop-bin` | AUR |
| Antigravity | `antigravity` | AUR |
| ChatGPT | `chatgpt-desktop` | AUR |
| Claude | `claude-desktop` | AUR |
| Grok Bot | `grok-bot-bin` | AUR |
| Herdr | `herdr-app-bin` | AUR |
| Hermes | `hermes-agent-desktop-bin` | AUR |
| LM Studio | `lmstudio-bin` | AUR |
| OpenClaw | `openclaw` | AUR, flagged out of date |
| OpenCode | `opencode-desktop` | extra |
| Perplexity | `perplexity` | AUR |
| T3 Code | `t3code-bin` | AUR |

| AI command-line tool | Package | Source |
|---|---|---|
| Claude Code | `claude-code` | AUR |
| Codex | `openai-codex` | extra |
| OpenCode | `opencode` | extra |
| Amp | `ampcode` | AUR |
| Antigravity | `antigravity-cli` | AUR, flagged out of date |
| Copilot | `github-copilot-cli` | AUR |
| Crush | `crush-bin` | AUR |
| Cursor | `cursor-cli` | AUR |
| DeepSeek | `deepseek-harness-bin` | AUR |
| Devin | `devin-cli-bin` | AUR, no votes |
| Freebuff | `freebuff-bin` | AUR |
| Grok | `grok-build-bin` | AUR |
| Kilo | `kilo-bin` | AUR |
| Kimi | `kimi-code` | AUR |
| MiniMax | `minimax-code` | AUR, no votes |
| Muse | `muse-code-bin` | AUR |
| Oh My Pi | `oh-my-pi` | AUR |
| Ori | none found | dropped unless a source turns up |
| Qwen | `qwen-code` | extra |
| Ollama | `ollama` | extra |

| Command-line tool | Package | Source |
|---|---|---|
| Cloudflare | `wrangler` (Omarchy ships `cf`, a different tool) | extra |
| GitHub | `github-cli` | extra |
| Hunk | `hunk` | AUR |

| Development | Packages | Source |
|---|---|---|
| Rails | `ruby`, then `gem install rails` | extra |
| Docker databases | `docker` | extra |
| Node, Bun, Deno (menu installs; only Bun is preinstalled) | `nodejs` `npm`, `bun`, `deno` | extra |
| Go, Python, Zig | `go`, `python`, `zig` `zls` | core, extra |
| PHP, Laravel, Symfony | `php` `composer`, Composer installer, `symfony-cli` | extra, AUR |
| Elixir, Phoenix | `elixir`, `mix` archive | extra |
| Rust | `rustup` | extra |
| Java, .NET | `jdk-openjdk`, `dotnet-sdk` | extra |
| OCaml | `ocaml` `opam` | extra |
| Clojure | `clojure` `rlwrap` | extra |
| Scala | `scala-cli` | AUR |

Browsers, editors and terminals: all available from `extra` or the AUR.

To replace, because only Omarchy packages them: `omazed` (Zed theme sync),
`omarchy-nvim` (use my config), `hyprland-preview-share-picker`
(AUR has a `-git` package).

## Plan

1. Finish this spec.
2. Repository: own the code, with no `omarchy-*` commands left.
3. Bootable ISO, tested in a virtual machine.
4. Installer (disk encryption, snapshots) and updates.
5. Move my laptop over.
