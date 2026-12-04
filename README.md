<div align="center">

# eshOS

**An Arch Linux system with a Hyprland desktop that lives in the island.**

<a href="https://huggingface.co/datasets/esh-ayat/eshos/resolve/main/eshos.iso?download=true"><img src="docs/download.svg" alt="Download eshOS" width="240" height="54"></a>

Version 3.3 · 4.1 GiB · x86_64 · [SHA-256](https://huggingface.co/datasets/esh-ayat/eshos/resolve/main/eshos.iso.sha256)<br>
Installing erases the disk you select. [Read this first](#before-you-install).

<img src="docs/screenshots/welcome.webp" alt="The eshOS welcome card on the desktop" width="900">

</div>

## Highlights

- **Everything in the island.** The menu, app search, control center,
  notifications, themes, wallpapers and password prompts all open there. No bar,
  no dock, no widgets.
- **Ready on first start.** A guided setup walks through face unlock, Wi-Fi,
  your choice of apps, updates, sign-ins and shortcuts.
- **Built for AI tools.** Claude Code and Codex show their activity and usage in
  the island.
- **Face, voice and privacy.** Face unlock, optional voice dictation and an
  encrypted disk.
- **Safe to update.** One button updates the system and apps, after taking a
  snapshot you can return to.
- **A look of its own.** Catppuccin Mocha, the Forest wallpaper, the ESH boot
  screen and tiling or scrolling windows.

## Screenshots

| | |
|---|---|
| <img src="docs/screenshots/menu.webp" alt="The menu in the island"><br>Menu | <img src="docs/screenshots/control-center.webp" alt="The control center"><br>Control center |
| <img src="docs/screenshots/themes.webp" alt="Choosing a theme"><br>Themes | <img src="docs/screenshots/packages.webp" alt="Removing packages from the island"><br>Packages |
| <img src="docs/screenshots/lock-screen.webp" alt="The lock screen with a large clock"><br>Lock screen | <img src="docs/screenshots/terminal.webp" alt="fastfetch in the terminal"><br>Terminal |
| <img src="docs/screenshots/boot.webp" alt="The boot screen, the ESH underline filling as progress"><br>Boot screen | |

## Included apps

Ready on the first start, without a network:

| | |
|---|---|
| **Web and code** | Zen Browser, Neovim, Ghostty, tmux, Yazi, Lazygit |
| **Chat** | ZapFast, Pop |
| **Media and files** | mpv, Loupe, Papers, Shotwell, Sonora, kew, cava |
| **Development** | GitHub CLI, GitLab CLI, Bun, pnpm |
| **Desktop and remote** | Vicinae, Tailscale |

Picked during setup, once there is a network (the recommended ones are ticked):

| | |
|---|---|
| **AI** | Claude Code, Codex, Claude Desktop, OpenCode, Crush, Herdr, T3 Code |
| **Chat and media** | Discord, Telegram, Spotify, Ente Photos |
| **Productivity** | Zed, Obsidian, LocalSend |
| **Development** | Docker, Go |
| **Extras** | Voice dictation (Voxtype), Moonlight, Sunshine |

## Before you install

- x86_64 (Intel or AMD) computers with UEFI. Turn Secure Boot off.
- **The installer erases the disk you select.** Back up your files first.
- The installer is in English with a US keyboard layout.
- There is no dedicated NVIDIA driver.
- eshOS is young: it has been tested mostly in virtual machines.

To make the installer ISO from this repository, run `tools/build.sh`.

## Credits

Built on [Arch Linux](https://archlinux.org), [Hyprland](https://hypr.land) and
[Quickshell](https://quickshell.org). The desktop began as a fork of
[Omarchy](https://omarchy.org) and the Island plugin, both MIT licensed; their
license files are included.
