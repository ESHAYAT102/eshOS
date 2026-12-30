// Run: node tests/onboarding.test.cjs
const assert = require("assert")
const fs = require("fs")
const path = require("path")
const source = fs.readFileSync(path.join(__dirname,
  "../desktop/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingLogic.js"), "utf8")
  .replace(/^\.pragma library$/m, "")
const logic = new Function(source + "; return { STEPS, indexOf, skipReason, neighbour, unfinished }")()
const at = logic.indexOf
assert.deepStrictEqual(logic.STEPS.map((s) => s.id), ["welcome", "face", "internet", "apps", "update", "tailscale", "claude",
  "codex", "github", "gitlab", "zapfast", "pilot", "light-working", "light-waiting", "shortcuts", "done"])
assert.strictEqual(logic.neighbour(at("light-waiting"), 1, {}, {}), at("shortcuts"))
assert.strictEqual(logic.neighbour(at("done"), -1, {}, {}), at("shortcuts"))
// Without a camera the face step is passed over, both ways.
const noCamera = { face: { camera: false, done: false } }
assert.strictEqual(logic.neighbour(at("welcome"), 1, noCamera, {}), at("internet"))
assert.strictEqual(logic.neighbour(at("internet"), -1, noCamera, {}), at("welcome"))
// Skipping the internet passes over everything that needs it.
const offline = { internet: "skipped" }
assert.strictEqual(logic.neighbour(at("internet"), 1, {}, offline), at("pilot"))
// ... unless a cable turned up since.
assert.strictEqual(logic.neighbour(at("internet"), 1, { internet: { done: true } }, offline), at("apps"))
assert.strictEqual(logic.neighbour(at("done"), 1, {}, {}), at("done"))
assert.strictEqual(logic.neighbour(at("welcome"), -1, {}, {}), at("welcome"))
const left = logic.unfinished({ codex: { done: true } }, { face: "done", internet: "skipped", shortcuts: "done" })
assert.deepStrictEqual(left.map((s) => s.id), ["internet", "apps", "update", "tailscale", "claude", "github", "gitlab", "zapfast"])
assert.strictEqual(left[1].reason, "Needs the internet")
// A sign-in is passed over when its app is neither installed nor chosen.
const missing = { claude: { done: false, installed: false }, codex: { done: false, installed: false } }
assert.strictEqual(logic.neighbour(at("tailscale"), 1, missing, {}), at("github"))
assert.strictEqual(logic.neighbour(at("tailscale"), 1, { ...missing, apps: { selected: ["codex"] } }, {}), at("codex"))
assert.strictEqual(logic.unfinished({ apps: { failed: ["zed"] } }, {}).find((s) => s.id === "apps").reason, "Some failed")
console.log("onboarding: all passed")
