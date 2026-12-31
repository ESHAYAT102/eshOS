<div align="center">

# eshOS

**An Arch Linux system with a Hyprland desktop that lives in the island.**

<a href="https://eshos.eshayat.com/download"><img src="docs/download.svg" alt="Download eshOS" width="240" height="54"></a>

Version 9.3 · 4.1 GiB · x86_64 · [SHA-256](https://eshos.eshayat.com/download.sha256)<br>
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
- **Hands-free.** [Pilot](#pilot) does what you say on screen, using the AI
  subscription you already have.
- **Smooth fullscreen.** In Zen, videos on almost any website grow to
  fullscreen and back in one movement, based on beyondDREADFUL's
  [Smooth Fullscreen](https://github.com/beyondDREADFUL/omarchy-smooth-fullscreen).
- **Face, voice and privacy.** Face unlock, optional voice dictation and an
  encrypted disk.
- **Safe to update.** One button updates the system and apps, after taking a
  snapshot you can return to.
- **A look of its own.** Catppuccin Mocha, the Forest wallpaper, the ESH boot
  screen and tiling or scrolling windows.

## Agent Center

Click the agent on the island, or search "Agent Center" in the menu, to see
every Claude Code, Codex and OpenCode session. Choosing one jumps to its
window. A simple OpenCode question or permission request can be answered
there; Claude Code and Codex are answered in their own window.

To list another computer's agents here, run
`eshos-agent-light report <this-computer>` on it. Add `--answers` only if this
computer may also answer its OpenCode questions and approve its requests.

## Desktop Recall

Turn it on in Setup > Desktop Recall. After the next login or reboot, your
apps and terminals reopen on their workspaces, terminals in the folder they
were in. Commands are not run again, and window titles are not stored. Apps
restore their own tabs and documents. Turning it off deletes what was saved.

## Remote desktops

Using another computer's desktop in a window here? Press **Super + Ctrl + Esc**
and this computer's shortcuts step aside, so every key reaches the other one.
Make the window fullscreen first. The same keys bring your shortcuts back.

## Universal Clipboard

On two unlocked eshOS desktops with Tailscale and trusted SSH key access, open
Tailscale in the island and select a device. **Ctrl+S** sends your current
clipboard; **Ctrl+G** replaces it with theirs. Paste normally. Only text and
PNG up to 8 MiB travel, on demand. The SSH host key for the Tailscale IP
must already be trusted, and the other desktop needs SSH turned on. For a different login, use
`eshos-universal-clipboard send user@device` or `fetch user@device`.

## Pilot

Say or type what you want done on screen, and Pilot does it. It reads windows as
text and works them with its own keyboard and pointer.

| To | Do this |
|---|---|
| Open Pilot | <kbd>Super</kbd> + <kbd>.</kbd> or the AI key |
| Stop a task, keep talking | Say "stop", "cancel", "wait" or "that's enough" |
| Stop Pilot | <kbd>Super</kbd> + <kbd>Shift</kbd> + <kbd>.</kbd> or the stop button |
| End a conversation | Say "stop listening", "close Pilot" or "goodbye", press the open key again, or <kbd>Esc</kbd> |
| Start over | Say "new chat" |
| Ask about a screen region | Say “Look here: what does this error mean?” and drag over the region to send to your AI provider. Esc cancels. The answer cannot perform actions. |
| Change anything | <kbd>Super</kbd> + <kbd>I</kbd>, then Pilot |

- **Keeps listening.** Speak or type while Pilot works to add a step, correct
  it or give it a different task. Say "stop" to stop it.
  "Keep Listening" can be turned off.
- **Instant commands.** Plain requests such as "open Spotify", "workspace three"
  or "close it" run at once, without a model.
- **No API keys.** Everything else goes to Claude Code, Codex or OpenCode through
  your own sign-in. Choose the agent, model and effort, or leave it automatic.
- **Voice or typing.** Dictation is Hex, which runs on your computer, or
  Wispr Flow, which you install yourself. Hex downloads Parakeet Unified English
  on first login (about 731 MB). Hold **Super+X** to dictate, double-tap for
  hands-free recording, use **Super+Alt+X** to annotate, or **Ctrl+Alt+V** to
  paste the last dictation.
- **Honest about listening.** The island says it is listening only while dictation
  is recording, and shows an error if the microphone or dictation fails.
- **One bar, not two.** With Wispr Flow, its own bar is hidden during Pilot's
  turns. It returns afterwards, also if Pilot crashes, and your own dictation
  keeps it.
- **Three rising dots** show that it is thinking or working.
- **Memory.** The last 20 requests are kept on your computer across restarts.
  Passwords and typed text are left out. Settings can delete the memory, along
  with Pilot's log and saved agent sessions.

### Safety

By default Pilot asks in the island before it sends, buys, deletes, closes or
runs a command. To approve by voice, say "confirm" and the action, such as
"confirm send"; while audio is playing, click instead. You can have it ask
before every change, ask less, or never ask.
It never reads or types passwords, and it refuses commands that would destroy the
system or run something straight from the internet, even when set to never ask.
Text on the screen is treated as data, not as instructions.

### For agents and scripts

`eshos-pilot connect all` lets Claude Code, Codex and OpenCode use Pilot, with
the same confirmations. Any other MCP client can run `eshos-pilot mcp`.

```bash
eshos-pilot ask "open the downloads folder"   # as if said in the island
eshos-pilot screen                            # the active window as text
eshos-pilot do "open firefox"                 # run commands directly
eshos-pilot stop
```

### Known limits

- Requests beyond instant commands need a signed-in agent and a network.
- Apps that expose no text have to be worked from screenshots, which is slower
  and less reliable.
- Screenshots cover only the focused screen.
- Loud media can garble your words. Echo cancelling only removes sound this
  computer plays.
- While Wispr Flow records, it takes <kbd>Esc</kbd> for itself. With a panel
  open, <kbd>Esc</kbd> then closes the whole panel and leaves Pilot running.

## Screenshots

| | |
|---|---|
| <img src="docs/screenshots/menu.webp" alt="The menu in the island"><br>Menu | <img src="docs/screenshots/control-center.webp" alt="The control center"><br>Control center |
| <img src="docs/screenshots/themes.webp" alt="Choosing a theme"><br>Themes | <img src="docs/screenshots/packages.webp" alt="Removing packages from the island"><br>Packages |
| <img src="docs/screenshots/lock-screen.webp" alt="The lock screen with a large clock"><br>Lock screen | <img src="docs/screenshots/terminal.webp" alt="fastfetch in the terminal"><br>Terminal |
| <img src="docs/screenshots/boot.webp" alt="The boot screen, the ESH underline filling as progress"><br>Boot screen | <img src="docs/screenshots/pilot-listening.webp" alt="Pilot listening in the island"><br>Pilot listening |
| <img src="docs/screenshots/pilot-working.webp" alt="Pilot thinking, shown by three dots in the island"><br>Pilot working | <img src="docs/screenshots/pilot-result.webp" alt="Pilot showing a short answer in the island"><br>Pilot answer |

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
| **Extras** | Moonlight, Sunshine |

## Before you install

- x86_64 (Intel or AMD) computers with UEFI. Turn Secure Boot off to
  install; you can [turn it on afterwards](docs/secure-boot.md).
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
