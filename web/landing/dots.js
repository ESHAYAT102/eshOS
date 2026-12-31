"use strict"
const TAU = Math.PI * 2
const still = matchMedia("(prefers-reduced-motion: reduce)").matches
const clamp = (v, a, b) => Math.min(Math.max(v, a), b)

// Sizes a canvas to its box at device resolution, and returns CSS-pixel drawing.
function fit(canvas) {
  const w = canvas.clientWidth, h = canvas.clientHeight
  const r = Math.min(devicePixelRatio || 1, 2)
  if (canvas.width !== Math.round(w * r) || canvas.height !== Math.round(h * r)) {
    canvas.width = Math.round(w * r)
    canvas.height = Math.round(h * r)
  }
  const ctx = canvas.getContext("2d")
  ctx.setTransform(r, 0, 0, r, 0, 0)
  ctx.clearRect(0, 0, w, h)
  return [ctx, w, h]
}
function dot(ctx, x, y, r, a) {
  ctx.globalAlpha = a
  ctx.beginPath()
  ctx.arc(x, y, r, 0, TAU)
  ctx.fill()
}

// The orb: a flat grid bent onto a sphere, lit by two crossing waves. Each
// light remembers its brightness and fades, like a phosphor.
const orb = document.getElementById("orb")
const N = 42
const memory = new Float32Array(N * N)
const look = { x: -0.45, y: -0.55, tx: -0.45, ty: -0.55 }
let ripple = -10

orb.addEventListener("pointermove", (e) => {
  const b = orb.getBoundingClientRect()
  look.tx = ((e.clientX - b.left) / b.width - 0.5) * 1.7
  look.ty = ((e.clientY - b.top) / b.height - 0.5) * 1.7
})
orb.addEventListener("pointerleave", () => { look.tx = -0.45; look.ty = -0.55 })
orb.addEventListener("pointerdown", () => { ripple = performance.now() / 1000 })

function drawOrb(t, dt) {
  const [ctx, w] = fit(orb)
  const R = w * 0.4, mid = w / 2, pitch = (R * 2) / N
  look.x += (look.tx - look.x) * Math.min(dt * 6, 1)
  look.y += (look.ty - look.y) * Math.min(dt * 6, 1)
  const len = Math.hypot(look.x, look.y, 0.62)
  const lx = look.x / len, ly = look.y / len, lz = 0.62 / len

  const glass = ctx.createRadialGradient(mid + look.x * R * 0.5, mid + look.y * R * 0.5, 0, mid, mid, R * 1.07)
  glass.addColorStop(0, "#1c1c20")
  glass.addColorStop(1, "#000")
  ctx.save()
  ctx.shadowColor = "#000"
  ctx.shadowBlur = 28
  ctx.shadowOffsetY = 9
  ctx.fillStyle = glass
  ctx.beginPath()
  ctx.arc(mid, mid, R * 1.07, 0, TAU)
  ctx.fill()
  ctx.restore()

  // A slow "voice": syllables in short phrases.
  const speech = Math.max(0, Math.sin(t * 0.9)) * (0.55 + 0.45 * Math.sin(t * 7.3))
  const since = t - ripple
  const fade = Math.exp(-dt / 0.32)
  ctx.fillStyle = "#fff"
  for (let j = 0; j < N; j++) {
    for (let i = 0; i < N; i++) {
      const u = (i - (N - 1) / 2) / (N / 2), v = (j - (N - 1) / 2) / (N / 2)
      const l = Math.hypot(u, v)
      if (l >= 0.99) continue
      const angle = (l * Math.PI) / 2
      const warp = Math.sin(angle) / l
      const x = u * warp, y = v * warp, z = Math.cos(angle)

      const a = Math.sin(4.6 * (x + 0.5 * y + z * Math.sin(t * 0.31)) + t * 1.3) * Math.cos(4.6 * (y - 0.3 * x) - t * 0.8)
      const b = Math.sin(3.8 * (y - x * 0.6 + z * Math.cos(t * 0.23)) - t) * Math.cos(3.8 * (x + 0.4 * y) + t * 0.7)
      let e = Math.pow(0.5 + 0.5 * a, 2.6) * (0.55 + 0.6 * speech) + Math.pow(0.5 + 0.5 * b, 3) * 0.38
      if (since < 1.4) {
        const d = (Math.acos(z) - since * 2.1) / 0.22
        e += Math.exp(-d * d) * (1 - since / 1.4)
      }
      const k = j * N + i
      memory[k] = Math.max(e, memory[k] * fade)
      const p = clamp(memory[k], 0, 1)

      const facing = Math.max(x * lx + y * ly + z * lz, 0)
      const light = (0.28 + 0.95 * Math.pow(facing, 1.4)) * clamp((1 - l) * 7, 0, 1)
      const size = pitch * (0.17 + 0.22 * Math.pow(p, 0.6)) * Math.sqrt(Math.max(z * warp, 0.04))
      const px = mid + x * R, py = mid + y * R
      if (p > 0.3) dot(ctx, px, py, size * 2.2, 0.13 * p * p * light)
      dot(ctx, px, py, size, clamp((0.09 + 0.91 * p) * light, 0, 1))
    }
  }
  ctx.globalAlpha = 1
  const rim = ctx.createLinearGradient(mid - R, mid - R, mid + R, mid + R)
  rim.addColorStop(0, "#ffffff70")
  rim.addColorStop(0.5, "#ffffff0d")
  rim.addColorStop(1, "#ffffff30")
  ctx.strokeStyle = rim
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.arc(mid, mid, R * 1.07, 0, TAU)
  ctx.stroke()
}

// Columns of dots, for the island's little meter and Pilot's waveform.
function columns(canvas, t, pitch, level) {
  const [ctx, w, h] = fit(canvas)
  const cols = Math.floor(w / pitch), rows = Math.floor(h / pitch)
  ctx.fillStyle = "#fff"
  for (let i = 0; i < cols; i++) {
    const half = (level(i / (cols - 1), t) * rows) / 2
    for (let j = 0; j < rows; j++) {
      const away = Math.abs(j - (rows - 1) / 2)
      dot(ctx, (i + 0.5) * pitch, (j + 0.5) * pitch, pitch * 0.32, away <= half ? 0.95 - (away / rows) * 0.7 : 0.08)
    }
  }
}
const mini = document.getElementById("mini")
const wave = document.getElementById("wave")
const voice = (x, t) =>
  Math.sin(Math.PI * x) * Math.abs(Math.sin(x * 17 - t * 5) * Math.sin(x * 7 + t * 2.3)) * (0.4 + 0.6 * Math.abs(Math.sin(t * 1.7)))

// Screenshots arrive through a wave of dots that clears from left to right.
const veil = document.getElementById("veil")
const shot = document.getElementById("shot")
let wipe = -1
function drawVeil(t) {
  const [ctx, w, h] = fit(veil)
  if (wipe < 0) return
  const p = (t - wipe) / 0.7, pitch = 14
  if (p >= 1) { wipe = -1; return }
  ctx.fillStyle = "#000"
  for (let x = pitch / 2; x < w + pitch; x += pitch)
    for (let y = pitch / 2; y < h + pitch; y += pitch) {
      const r = clamp(1.6 * (x / w) + 1 - p * 2.6, 0, 1) * pitch * 0.75
      if (r > 0.2) dot(ctx, x, y, r, 1)
    }
}
for (const button of document.querySelectorAll(".tabs button")) {
  button.addEventListener("click", async () => {
    for (const other of document.querySelectorAll(".tabs button"))
      other.setAttribute("aria-pressed", String(other === button))
    const src = `shots/${button.dataset.shot}.webp`
    const next = new Image()
    next.src = src
    await next.decode().catch(() => {})
    if (button.getAttribute("aria-pressed") !== "true") return
    shot.src = src
    shot.alt = `eshOS: ${button.textContent}`
    if (!still) wipe = performance.now() / 1000
  })
}

const phrases = ["open the downloads folder", "workspace three", "open Spotify", "close it", "what does this error mean?"]
let phrase = 0
if (!still) setInterval(() => {
  document.getElementById("said").textContent = `“${phrases[++phrase % phrases.length]}”`
}, 3200)

// Only what is on screen is drawn.
const visible = new Set()
const watch = new IntersectionObserver((entries) => {
  for (const e of entries) e.isIntersecting ? visible.add(e.target) : visible.delete(e.target)
})
for (const c of [orb, mini, wave, veil]) watch.observe(c)

let last = performance.now() / 1000
function frame(ms) {
  const t = ms / 1000, dt = clamp(t - last, 0, 0.05)
  last = t
  if (visible.has(orb)) drawOrb(t, dt)
  if (visible.has(mini)) columns(mini, t, 4, voice)
  if (visible.has(wave)) columns(wave, t, 9, voice)
  if (visible.has(veil)) drawVeil(t)
  requestAnimationFrame(frame)
}
if (still) {
  const once = () => { drawOrb(2, 1); columns(mini, 2, 4, voice); columns(wave, 2, 9, voice) }
  once()
  addEventListener("resize", once)
} else requestAnimationFrame(frame)

document.documentElement.classList.add("js")
const reveal = new IntersectionObserver((entries) => {
  for (const e of entries) if (e.isIntersecting) { e.target.classList.add("seen"); reveal.unobserve(e.target) }
}, { rootMargin: "0px 0px -10% 0px" })
for (const s of document.querySelectorAll(".reveal")) reveal.observe(s)

const island = document.getElementById("island")
const onScroll = () => island.classList.toggle("open", scrollY > 320)
addEventListener("scroll", onScroll, { passive: true })
onScroll()
