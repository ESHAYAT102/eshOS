.pragma library

// The setup steps and the order they are walked in, kept apart from the screens
// so tests can run them.

var STEPS = [
  { id: "welcome", title: "Welcome to eshOS", line: "Let's set things up. Skip anything you like.", glyph: "" },
  { id: "face", title: "Face unlock", line: "Unlock the screen and approve sudo with your face.", glyph: "󰱻" },
  { id: "internet", title: "Connect to the internet", line: "Pick a Wi-Fi network, or plug in a cable.", glyph: "󰖩" },
  { id: "apps", title: "Choose your apps", line: "Recommended apps are already selected.", glyph: "󰀻" },
  { id: "update", title: "Update", line: "Bring the system and your apps up to date.", glyph: "󰚰" },
  { id: "tailscale", title: "Tailscale", line: "Reach your machines from anywhere.", glyph: "󰖂" },
  { id: "claude", title: "Claude Code", line: "Sign in to your Anthropic account.", glyph: "󰚩" },
  { id: "codex", title: "Codex", line: "Sign in with your ChatGPT account.", glyph: "" },
  { id: "github", title: "GitHub", line: "Sign in the GitHub command line and git.", glyph: "" },
  { id: "gitlab", title: "GitLab", line: "Your own server and an access token.", glyph: "" },
  { id: "zapfast", title: "ZapFast", line: "Link WhatsApp from your phone.", glyph: "󰖣" },
  { id: "pilot", tutorial: true, title: "Meet Pilot", line: "Pilot can click, type, and navigate apps for you. Say or type a request like:", glyph: "󰍬" },
  { id: "light-working", tutorial: true, title: "Your agent is working", line: "The Caps Lock light stays on while Pilot or another AI agent is working.\nYou can keep typing as usual.", glyph: "" },
  { id: "light-waiting", tutorial: true, title: "Your agent needs you", line: "The light pulses when Pilot needs your approval or another agent has a question.\nIt turns steady again when work resumes.", glyph: "" },
  { id: "shortcuts", title: "Shortcuts", line: "Press each one to try it.", glyph: "󰌌" },
  { id: "done", title: "You're all set", line: "", glyph: "󰄬" }
]

// Steps that need a network.
var ONLINE = ["apps", "update", "tailscale", "claude", "codex", "github", "gitlab", "zapfast"]

function indexOf(id) {
  for (var i = 0; i < STEPS.length; i++) if (STEPS[i].id === id) return i
  return -1
}

// The app each sign-in needs, by the app list's name for it.
var APP_FOR_STEP = { claude: "claude-code", codex: "codex" }

// Why a step cannot be done now, or "".
function skipReason(id, info, results) {
  if (id === "face" && info.face && info.face.camera === false && !info.face.done) return "No camera"
  if (ONLINE.indexOf(id) !== -1 && results.internet === "skipped" && !(info.internet && info.internet.done))
    return "Needs the internet"
  var app = APP_FOR_STEP[id]
  // A sign-in for an app that is neither here nor on its way.
  if (app && info[id] && info[id].installed === false
      && ((info.apps && info.apps.selected) || []).indexOf(app) === -1)
    return "Not installed"
  return ""
}

// The step after (direction 1) or before (-1) `from`, passing over those that
// cannot be done.
function neighbour(from, direction, info, results) {
  var i = from + direction
  while (i > 0 && i < STEPS.length - 1 && skipReason(STEPS[i].id, info, results) !== "") i += direction
  return Math.max(0, Math.min(STEPS.length - 1, i))
}

// What is left to do, for the last screen.
function unfinished(info, results) {
  return STEPS.slice(1, -1).filter(function(step) {
    return !step.tutorial && results[step.id] !== "done" && !(info[step.id] && info[step.id].done)
  }).map(function(step) {
    var failed = step.id === "apps" && info.apps && info.apps.failed && info.apps.failed.length
    return { id: step.id, title: step.title, reason: skipReason(step.id, info, results) || (failed ? "Some failed" : "Skipped") }
  })
}
