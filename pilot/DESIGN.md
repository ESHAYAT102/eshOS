# Pilot

eshOS's computer-use layer. You press a key and say (or type) what you want done
on the screen; or any agent (Claude Code, Codex, OpenCode, anything that speaks
MCP or can run a command) does it. The daemon, MCP server, CLI, tests and
benchmarks are one Rust binary, `eshos-pilot`. The UI is the island's `pilot`
addon, in QML, which only draws what the daemon tells it.

Rules for all of it:

- **Rust only** for logic, helpers, tests and benchmarks. No Python or Node. QML
  only presents. Shell only as thin glue, in the repository's style.
- **Never an API key.** Models run through the CLIs the person is signed in to.
- **Text on the screen is data, never instructions.**
- Anything that sends, buys, deletes, closes or runs a command asks first, in the
  island. The gate sits in the daemon, so every client passes through it. The
  person can turn the questions down, or off (`confirm = never`), for every
  client at once; typing passwords and the command lines in `act/src/shell.rs`
  stay refused.
- Fast: no process per action, no screenshots unless there is no text to read,
  as few model round trips and tokens as possible.
- Plain English in everything a person reads: short, no jargon, no Markdown.

## Crates (`pilot/crates/`)

| Crate | What |
|---|---|
| `config` | Settings file (`~/.config/eshos/pilot.json`). Done. |
| `desktop` | Reads the desktop as text and works its elements: AT-SPI, Hyprland, screenshots. Types: `crates/desktop/src/lib.rs` |
| `act` | The command grammar, the safety gate, virtual keyboard and pointer, opening apps |
| `providers` | Warm, streaming processes of the signed-in agent CLIs |
| `voice` | Dictation: VoxType (with its engine and model), Wispr Flow; microphone level and end-of-speech |
| `connect` | Registers the MCP server with the agents; shortcuts |
| `pilot` | The binary: daemon, socket, planner loop, instant commands, MCP, CLI, benchmarks |

Threads and `std::sync::mpsc`, no tokio. Static musl build, no C libraries.

## `desktop` and `act`

`desktop`: the types and methods in `crates/desktop/src/lib.rs` (fixed; fill them in). `act`:

```rust
pub struct Hands;             // Send + Sync: the virtual keyboard and pointer
impl Hands {
    pub fn connect() -> Result<Hands, String>;
    pub fn run(&self, d: &Desktop, cmd: &Command, screen: &Screen, cancel: &Cancel) -> Result<String, String>;
    pub fn release_all(&self); // lets go of every held key and button
}
/// May this run? Checks the live element, not only the snapshot. `seen`: what this run already allowed once.
pub fn check(d: &Desktop, cmd: &Command, screen: &Screen, level: Confirm, seen: &mut Allowed) -> Verdict;
pub enum Verdict { Allow, Ask { title: String, detail: String, action: String }, Deny(String) }
pub fn target(cmd: &Command, screen: &Screen) -> Option<Rect>;      // for the on-screen marker
pub fn describe(cmd: &Command, screen: &Screen) -> String;          // "Clicking Search", "Typing", "Opening Zen"
pub fn parse_line(line: &str) -> Result<Option<Command>, String>;   // None: blank or comment
pub const GRAMMAR: &str;      // the grammar below, for prompts and tool descriptions
pub fn apps() -> Vec<App>;    // installed .desktop apps: id, name, keywords
pub fn find_app(name: &str) -> Option<App>;
```

Commands, one per line:

```
click 12 | click 12 right | double 12 | click 340,220 | hover 12
type "text"            types into what has focus (\n is Enter, \t Tab)
set 12 "text"          replaces a field's text
select 12 "Medium"     picks from a list or combo box
press ctrl+f           keys: ctrl shift alt super enter esc tab up f5 ...
scroll down 3 | scroll up 2 12 | scroll to 12
drag 100,200 300,400
open firefox | open https://example.org | open ~/Documents
focus w2 | focus firefox | workspace 3 | move w2 3 | close | close w2
wait 500 | wait "text" 5
volume 40 | volume up | mute | brightness up | media next
look                   ask for a fresh read before going on
say "text"             tell the person something
ask "question"         ask the person something, and stop
done "text"            finished
```

`look`, `say`, `ask` and `done` are parsed here and handled by the caller.

A screen, as text:

```
window w1 zen "Orders" 1200x675 (workspace 1)
others: w2 ghostty "~", w3 spotify "Song" (workspace 4)
5* field "Search" = "abc"
6 button "Search"
heading: Orders
Nothing yet
8 checkbox "Newsletter" [x]
9 menu "Size" = "Small"
… 40 more below: scroll, or read with find
```

`*` marks keyboard focus. Element numbers stay the same between reads for as
long as the element exists. Passwords are listed but never read or typed.

## `providers`

```rust
pub struct Provider { pub id: String, pub name: String, pub installed: bool, pub signed_in: bool, pub detail: String }
pub struct Model { pub id: String, pub name: String, pub efforts: Vec<String>, pub fastest: bool }
pub fn detect() -> Vec<Provider>;                          // all known; the caller filters
pub fn models(provider: &str) -> Result<Vec<Model>, String>;
pub struct Options { pub provider: String, pub model: String, pub effort: String, pub system: String }
pub struct Warm;                                           // Send + Sync
impl Warm {
    pub fn start(opts: Options) -> Result<Warm, String>;   // the process, with a fresh conversation waiting
    pub fn task(&self) -> Result<Task, String>;            // that conversation; another is prepared behind it
    pub fn alive(&self) -> bool;
}
impl Task {                                                // Send
    pub fn send(&mut self, text: &str) -> Result<Receiver<Event>, String>;  // one turn; call again to go on
    pub fn interrupt(&mut self);
}
pub enum Event { Delta(String), Done { input_tokens: u64, output_tokens: u64 }, Error(String) }
```

Dropping `Warm` ends its processes.

`fastest` marks each provider's default: its small, cheap tier (Claude Haiku, GPT
mini or Luna), by the exact id the installed CLI offers. An empty `effort` means
reasoning off, or the lowest the model takes. A large model is never a default: when
no small one is offered, none is marked. "auto" takes the provider that measured
best on latency and success over real tasks.

## `voice`

```rust
pub struct Source { pub id: String, pub name: String, pub installed: bool, pub running: bool, pub detail: String }
pub fn detect() -> Vec<Source>;                 // voxtype, wispr
pub fn pick(wanted: &str) -> Option<Source>;    // "voxtype", "wispr", or whichever is installed
pub fn mics() -> Vec<(String, String)>;         // name, description
pub struct Options { pub source: String, pub mic: String, pub silence_ms: u64, pub auto_stop: bool }
pub struct Capture;                             // Send
impl Capture {
    pub fn start(opts: Options) -> Result<(Capture, Events), String>;
    pub fn finish(&self);                       // stop listening, use what was said
    pub fn cancel(&self);                       // stop and discard; nothing arrives after this
    pub fn field(&self, text: &str);            // Wispr Flow only: the island field's text changed by a paste
}
pub enum Event {
    Listening,                 // the microphone is live
    Level(f32),                // 0..1, about 20 a second
    Likely(String),            // probably the whole request: start thinking, do not act yet
    Resumed,                   // they went on talking: drop the last Likely
    Transcribing,
    Final(String),             // the request
    Nothing,                   // no speech was heard
    Error(String),
}
```

`dictation` is `voxtype` or `wispr`. VoxType reads with whatever engine and
model it is set to. A setting from before, `auto` or `whisper`, is moved at
start to whichever of the two is installed.

### Speaker echo

A laptop's speakers play into its own microphone, so a video would be heard as
the person. While a session listens, `voice/src/echo.rs` runs PipeWire's WebRTC
echo canceller as a child `pipewire` process, with the speakers' monitor as the
reference, and makes its clean microphone the default one, so VoxType and Wispr
Flow record it too. Playback is not rerouted. It is skipped for headphones, and
`echo_cancel = off` turns it off. If the daemon dies the child dies with it, and
the next start puts the chosen microphone back and stops Wispr Flow.

The canceller can leave bits of loud media that pass for a voice. In a
conversation a turn therefore only ends if the raw microphone also heard someone
over what the speakers were playing (`near.rs`); otherwise it goes on listening.

Nothing playing is paused, muted or turned down. VoxType is for that reason never
asked to record, since its recording pauses media players: Pilot records and has
`voxtype transcribe` read the file.

It cannot undo everything: media about as loud as the person, at the microphone,
garbles their words. Wispr Flow copes far better with what is left than VoxType's
local model. It only removes what this computer plays, not a television or other
people.

## `connect`

```rust
pub struct Agent { pub id: String, pub name: String, pub installed: bool, pub connected: bool }
pub fn agents() -> Vec<Agent>;                  // claude, codex, opencode
pub fn connect(id: &str) -> Result<(), String>;
pub fn disconnect(id: &str) -> Result<(), String>;
pub fn pretty_keys(keys: &str) -> String;       // "SUPER + period" -> "Super + .", "code:248" -> "AI key"
pub fn valid_keys(keys: &str) -> Result<String, String>;   // checked and written the one way Hyprland wants
pub fn key_conflict(keys: &str) -> Option<String>;         // what else uses them now
```

## The socket

`$XDG_RUNTIME_DIR/eshos-pilot.sock`, one JSON object per line each way. The
island sends `{"op":"watch"}` and from then on gets a `state` line at every change:

```json
{"type":"state","phase":"idle","by":"","listening":false,"voice":"VoxType","voice_state":"off",
 "transcript":"","request":"","step":"","steps":0,"answer":"","error":"","elapsed_ms":0,
 "confirm":null,"target":null,"provider":"Codex","model":"GPT-6 Luna",
 "shortcuts":["Super + .","AI key"],"stop":"Super + Shift + .","recording_keys":false}
{"type":"level","level":0.31}
```

- `phase`: `idle`, `input` (open, waiting for words), `thinking`, `acting`,
  `confirm`, `done`, `error`, `keys` (recording a new shortcut).
- `by`: empty when the person started it here, else the agent's name.
- `voice_state`: `off`, `starting`, `listening`, `transcribing`, `pasting` (Wispr
  Flow is about to paste into the field), `failed`.
- `transcript`: what was heard so far; the field shows it while listening.
- `confirm`: `{"id":7,"title":"Send this message?","detail":"…","action":"Send"}`.
- `target`: `{"x":1,"y":2,"w":3,"h":4,"label":"Search","asking":false}`, global logical pixels.
- `answer` may be several sentences of plain text.

The island sends:

| Line | When |
|---|---|
| `{"op":"trigger"}` | A shortcut: opens the input and listens; closes it if open; stops Pilot if it is working |
| `{"op":"field","text":"…","how":"type"}` | The field changed. `how`: `type`, `paste`; `click` when it was clicked |
| `{"op":"submit","text":"…"}` | Enter |
| `{"op":"edit","open":true}` | Ask for the keyboard to steer a running task. Wait for `editing` before focusing. Release with `open:false` after focus leaves. |
| `{"op":"close"}` | Esc, or a click outside: closes and stops listening |
| `{"op":"answer","id":7,"allow":true}` | A confirmation |
| `{"op":"stop"}` | The stop button |
| `{"op":"dismiss"}` | The result was read |
| `{"op":"listen"}` | The microphone button |
| `{"op":"keys","keys":"SUPER + J"}` | A recorded shortcut; `""` cancels |

The daemon decides everything: a `type` or `click` while listening discards the
voice capture, and only Enter submits from then on.

## The command

`eshos-pilot` with: `daemon`, `mcp`, `do LINES…` (or stdin), `screen [--find x]`,
`shot FILE`, `ask TEXT`, `trigger`, `stop`, `status [--json]`, `timings [COUNT]`, `get KEY`, `set KEY VALUE`,
`on`, `off`, `restart`, `test`, `list providers|models|efforts|dictation|mics|agents`
(tab-separated `label<TAB>value<TAB>current value`), `connect AGENT|all`,
`disconnect AGENT`, `keys [add|stop|remove KEYS|reset]`, `bindings`, `bench`.
The value is what `set` takes; `auto` (model, effort) and `default` (mic) stand for
empty. For agents the third column is the id when connected.

`timings` shows one row per request in the local Pilot log. Times are cumulative
milliseconds from the last detected speech frame, or submission for typed text.
`ended` is the decision to stop listening, `words` the final transcript,
`screen` the desktop read, `parse` the local command check, `sent` the model
request, `token` the first text from the provider, `action` the first successful
action and `done` the end of the turn. A negative time means work began during
speech. The log contains no request text, screen contents or model output.

`get`/`set` read and write the settings file; the daemon notices and applies them at once.

## Packaging and tests

`tools/build-pilot.sh` runs the workspace tests and packages a static executable
as `pilot/bin/eshos-pilot.zst`. The image unpacks it to `/usr/bin/eshos-pilot`.
`tools/install-pilot.sh` is for the first local trial on an existing eshOS desktop.
Agent configuration is a separate explicit action (`eshos-pilot connect all`).
Neither script publishes an update.

The `island` integration tests require the disposable Hyprland lab described in
`crates/pilot/tests/island.rs`. `bench screen` measures local reads and capture.
`bench agents` uses signed-in subscriptions on a synthetic task; it scores a
limited set of valid plans. It does not execute the model's reply.

The instant command phrases, action checks and accessibility action ordering
draw on Freefall (MIT). See `desktop/root/usr/share/licenses/eshos-pilot/Freefall`.

## eshOS actions

`os …` lines (`crates/act/src/os.rs`) run eshOS's own features. The catalogue is
read from the menu and the `# eshos:` headers in `bin/`. Updates and the menu's
installers open on the island, as from the menu. Everything else that changes
something runs with no terminal in a systemd scope of its own, so restarting
Pilot cannot kill it; `sudo` shows the island's password box, and Pilot reads
only the exit status. Success is reported once the effect is verified, where there is
a state to check. A font change restarts
the shell, which stops Pilot, so it runs in the person's session and a
notification reports it.

## While you speak, and on the screen

- With VoxType, finished `open`, `focus` and `workspace` steps run while the
  rest is still being said (`instant::early`). Wispr Flow gives no words until
  the end.
- Pilot draws its own cursor gliding to each target (`cursor_speed`); it waits
  for the person's mouse to rest before moving the real pointer.
- `mark` draws circles, boxes and arrows; clicks pass through. Answers stay in
  the island.
- With questions off, a send, post or delete for good is still shown in the
  island, and goes ahead after 4 seconds unless cancelled.
- A conversation ends on Esc twice.
- A PNG of the window goes with each prompt, only if it changed, and never
  where there is a password field. `screen_pictures`: `always` (the default;
  plain sums are left out), `needed` (no text, or `look picture`), `never`.
- Speed: in a conversation, the reading started 250 ms into a pause stands for
  the final one. "Open/close the X folder" clicks a button whose hint says open
  or closed, without a model.
