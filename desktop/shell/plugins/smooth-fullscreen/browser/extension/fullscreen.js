// A video goes in and out of fullscreen in one even movement, and plays on all the way.
//
// Three things would stop it: the website, which lays itself out again for the new size
// (YouTube needs about 0.1 s for that), the browser's window, which changes in one jump, and
// the video's place in the page, which changes with both. So:
//  - the video is lifted out of the page, into the browser's top layer, where only the
//    stylesheet below decides its place: home in the window, or all of the screen;
//  - the website hears of the switch a moment later (`holding`);
//  - the desktop (the smooth-fullscreen plugin of the shell) films the window, finds the
//    video in it by a small marker, and draws the movement above everything.
// Without the desktop's part, fullscreen works as it always did.
(() => {
  "use strict";
  const FADE = 50; // ms in which the player's buttons go
  const BACK = 140; // and come back
  const LAG = 45; // ms the desktop's film is behind
  const REST = 300; // ms from the start in which the website is left alone, so that it does its work under a video that has nearly landed
  const ASK = "smooth-fullscreen-page";
  const TOLD = "smooth-fullscreen-desk";
  const request = Element.prototype.requestFullscreen;
  const exit = Document.prototype.exitFullscreen;
  const measure = Element.prototype.getBoundingClientRect;
  const rectOf = (node) => measure.call(node);
  const nextFrame = window.requestAnimationFrame.bind(window);
  const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
  // The next one, or a moment later if the browser draws none of a page that is covered.
  const frame = () =>
    new Promise((done) => {
      nextFrame(done);
      setTimeout(done, 100);
    });
  const frames = async (n) => {
    while (n--) await frame();
  };
  const tell = (message) => document.dispatchEvent(new CustomEvent(ASK, { detail: JSON.stringify(message) }));
  const note = (what) => window.__log?.push([Date.now(), what]); // only a test has it
  const lessMotion = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

  const waits = new Map(); // what the desktop is to say next
  let desktop = false; // the desktop is with us
  let astray = false; // the window came back in another place: no use in waiting
  // Ask for the answer before the question: a "no" may come at once.
  // Only time in which the page is awake counts: a busy one hears late what was said in time.
  const answer = (op, ms) =>
    new Promise((done) => {
      const stop = performance.now() + 3 * ms;
      let left = ms;
      const tick = setInterval(() => {
        left -= 50;
        if (left <= 0 || performance.now() > stop) end(false);
      }, 50);
      const end = (yes) => {
        clearInterval(tick);
        done(yes);
      };
      waits.set(op, end);
    });
  document.addEventListener(TOLD, (event) => {
    const { op } = JSON.parse(event.detail);
    if (op === "no") {
      desktop = false;
      for (const done of waits.values()) done(false);
    } else if (op === "moved") astray = true;
    else waits.get(op)?.(true);
  });

  // ---- What the website may not hear yet.
  const element = Object.getOwnPropertyDescriptor(Document.prototype, "fullscreenElement").get;
  const full = () => element.call(document);
  let holding = false;
  let believed; // the fullscreen element it still believes in meanwhile
  const toTell = new Map(); // what it is told afterwards
  const toMeasure = new Map(); // and what it has to measure again
  for (const name of [
    "fullscreenElement",
    "webkitFullscreenElement",
    "webkitCurrentFullScreenElement",
    "mozFullScreenElement",
  ])
    if (name in Document.prototype)
      Object.defineProperty(Document.prototype, name, {
        configurable: true,
        enumerable: true,
        get() {
          return this === document && holding ? believed : element.call(this);
        },
      });
  for (const name of ["webkitIsFullScreen", "mozFullScreen"])
    if (name in Document.prototype)
      Object.defineProperty(Document.prototype, name, {
        configurable: true,
        enumerable: true,
        get() {
          return !!this.fullscreenElement;
        },
      });
  const keepBack = (key, target, make) => (event) => {
    if (!holding || !event.isTrusted) return;
    event.stopImmediatePropagation();
    toTell.set(key, () => target.dispatchEvent(make(event)));
  };
  addEventListener(
    "resize",
    keepBack("window", window, () => new Event("resize")),
    true,
  );
  if (window.visualViewport)
    visualViewport.addEventListener(
      "resize",
      keepBack("viewport", visualViewport, () => new Event("resize")),
      true,
    );
  for (const type of ["fullscreenchange", "webkitfullscreenchange", "mozfullscreenchange"])
    addEventListener(
      type,
      (event) => {
        if (event.isTrusted && type === "fullscreenchange") {
          note("FS" + !!full());
          if (lifted) raise(); // what goes to fullscreen comes above it
          if (running && askedFor !== null && !!full() !== askedFor) {
            // not our doing: a new window took its place
            want = askedFor = !!full();
            tell({ op: "cancel" });
          } else if (!full() && !running) home = null; // out by the browser itself
        }
        if (!holding || !event.isTrusted) return;
        event.stopImmediatePropagation();
        const at = event.target;
        toTell.set(type, () => at.dispatchEvent(new Event(type, { bubbles: true, composed: true })));
      },
      true,
    );
  const Watcher = window.ResizeObserver;
  window.ResizeObserver = class ResizeObserver extends Watcher {
    #how = new WeakMap();
    constructor(call) {
      super((entries, me) => {
        if (!holding) return call.call(me, entries, me);
        if (!toMeasure.has(me)) toMeasure.set(me, new Set());
        for (const one of entries) toMeasure.get(me).add(one.target);
      });
    }
    observe(node, how) {
      this.#how.set(node, how);
      return super.observe(node, how);
    }
    unobserve(node) {
      toMeasure.get(this)?.delete(node);
      return super.unobserve(node);
    }
    disconnect() {
      toMeasure.delete(this);
      return super.disconnect();
    }
    static again(me, node) {
      if (!node.isConnected) return;
      Watcher.prototype.unobserve.call(me, node);
      Watcher.prototype.observe.call(me, node, me.#how.get(node));
    }
  };
  const again = window.ResizeObserver.again;
  delete window.ResizeObserver.again;
  // Only while the website listens: a list with a listener is kept by the browser for good.
  const List = MediaQueryList.prototype;
  const heard = new WeakMap();
  const add = EventTarget.prototype.addEventListener;
  const remove = EventTarget.prototype.removeEventListener;
  const wrapped = (list, call) => {
    if (!heard.has(list)) heard.set(list, new Map());
    const mine = heard.get(list);
    if (!mine.has(call))
      mine.set(call, function (event) {
        const pass = (one) => (typeof call === "function" ? call.call(list, one) : call.handleEvent(one));
        if (!holding || !event.isTrusted) return pass(event);
        toTell.set(mine.get(call), () => {
          if (mine.has(call))
            pass(new MediaQueryListEvent("change", { matches: list.matches, media: list.media }));
        });
      });
    return mine.get(call);
  };
  List.addEventListener = function addEventListener(type, call, how) {
    return add.call(this, type, type === "change" && call ? wrapped(this, call) : call, how);
  };
  List.removeEventListener = function removeEventListener(type, call, how) {
    const mine = type === "change" && heard.get(this);
    const one = mine && mine.get(call);
    if (one) mine.delete(call);
    return remove.call(this, type, one || call, how);
  };
  List.addListener = function addListener(call) {
    if (call) this.addEventListener("change", call);
  };
  List.removeListener = function removeListener(call) {
    if (call) this.removeEventListener("change", call);
  };
  const hold = () => {
    believed = full();
    holding = true;
  };
  // One after the other, as the browser itself does it, with room for the website's promises between.
  async function letGo() {
    if (!holding) return;
    holding = false;
    believed = undefined;
    const all = [
      ...toTell.values(),
      ...[...toMeasure].map(([me, nodes]) => () => {
        for (const node of nodes) again(me, node);
      }),
    ];
    toTell.clear();
    toMeasure.clear();
    for (const one of all) {
      try {
        one();
      } catch (error) {
        console.error(error);
      }
      await null;
    }
    note("told " + all.length);
  }

  // ---- The video, above its page.
  const liftSheet = new CSSStyleSheet();
  const mark = document.createElement("div");
  mark.setAttribute("popover", "manual");
  let lifted = null; // the video, while it is lifted
  let liftRoot = document; // and the document or component it is in
  function lift(video, to, marked) {
    const r = home.rect;
    const b = home.box;
    // Fullscreen, as large as fits.
    const w = `min(100vw, 100vh * ${b.width / b.height})`;
    const h = `min(100vh, 100vw * ${b.height / b.width})`;
    liftSheet.replaceSync(`
      [data-sf-up] { position: fixed !important; inset: auto !important; left: ${r.x}px !important; top: ${r.y}px !important; width: ${r.width}px !important; height: ${r.height}px !important;
        margin: 0 !important; border: 0 !important; padding: 0 !important; max-width: none !important; max-height: none !important; min-width: 0 !important; min-height: 0 !important;
        transform: none !important; translate: none !important; scale: none !important; object-fit: contain !important; display: block !important; opacity: 1 !important; visibility: visible !important;
        background: #000 !important; overflow: clip !important; transition: none !important; border-radius: 0 !important; pointer-events: none !important }
      [data-sf-mark] { position: fixed !important; inset: auto !important; margin: 0 !important; border: 0 !important; padding: 0 !important; width: 12px !important; height: 4px !important;
        left: ${b.x}px !important; top: ${b.y}px !important; overflow: clip; display: block; background: linear-gradient(90deg, #0f0 4px, #00f 4px, #00f 8px, #f00 8px) !important; pointer-events: none !important }
      @media (min-width: ${screen.width - 2}px) and (min-height: ${screen.height - 2}px) {
        :root, body { scrollbar-width: none !important }
        ${up ? `[data-sf-up=home] { left: ${r.x + up.x}px !important; top: ${r.y + up.y}px !important } [data-sf-mark=home] { left: ${b.x + up.x}px !important; top: ${b.y + up.y}px !important }` : ""}
        [data-sf-up=full] { left: 0 !important; top: 0 !important; width: 100vw !important; height: 100vh !important }
        [data-sf-mark=full] { left: calc((100vw - ${w}) / 2) !important; top: calc((100vh - ${h}) / 2) !important } }`);
    liftRoot = video.getRootNode();
    sheetIn(document, liftSheet);
    sheetIn(liftRoot, liftSheet);
    lifted = video;
    video.setAttribute("popover", "manual");
    if (marked) document.body.append(mark);
    moveTo(to);
  }
  function moveTo(to, marked) {
    if (marked && !mark.isConnected) document.body.append(mark);
    lifted.setAttribute("data-sf-up", to);
    mark.setAttribute("data-sf-mark", to);
    raise();
  }
  function raise() {
    for (const one of [lifted, mark])
      if (one.isConnected)
        try {
          if (one.matches(":popover-open")) one.hidePopover();
          one.showPopover();
        } catch (error) {
          note("raise " + error.message);
        }
  }
  function drop() {
    if (!lifted) return;
    const video = lifted;
    lifted = null;
    // The marker stays until the cover goes: by it the desktop knows which picture is next.
    try {
      video.hidePopover();
    } catch {}
    video.removeAttribute("popover");
    video.removeAttribute("data-sf-up");
    note("dropped");
  }
  function wipe() {
    try {
      mark.hidePopover();
    } catch {}
    mark.remove();
    sheetOut(document, liftSheet);
    sheetOut(liftRoot, liftSheet);
  }

  // Twitch makes its player as large as the window at the press, before there is a fullscreen
  // and before the desktop has covered it. It stays where it is until the video is lifted.
  const pinSheet = new CSSStyleSheet();
  function pinTwitch(video) {
    const box = video.closest(".persistent-player");
    if (!box) return;
    const r = rectOf(box);
    const z = getComputedStyle(box).zIndex;
    pinSheet.replaceSync(
      `.persistent-player { position: fixed !important; inset: auto !important; left: ${r.x}px !important; top: ${r.y}px !important; width: ${r.width}px !important; height: ${r.height}px !important; max-height: none !important; z-index: ${z} !important; transform: none !important; transition: none !important }`,
    );
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, pinSheet];
  }
  const unpinTwitch = () => {
    if (document.adoptedStyleSheets.includes(pinSheet))
      document.adoptedStyleSheets = document.adoptedStyleSheets.filter((one) => one !== pinSheet);
  };

  // ---- A video in a frame. The pages around it keep the frame's place, lift it over
  // everything of theirs, move it with the video and hold back their own events.
  const FRAME = "smooth-fullscreen-frame";
  const framed = window !== window.parent;
  const frameSheet = new CSSStyleSheet();
  let child = null; // the lifted frame: its element, window, place and root
  let up = null; // what this frame knows of its place in the top page
  // Every element of one kind, also inside open web components.
  function deep(root, selector, found = [], depth = 0) {
    if (root.matches?.(selector)) found.push(root);
    if (root.shadowRoot && depth < 8) deep(root.shadowRoot, selector, found, depth + 1);
    for (const node of root.querySelectorAll("*")) {
      if (node.matches(selector)) found.push(node);
      if (node.shadowRoot && depth < 8) deep(node.shadowRoot, selector, found, depth + 1);
    }
    return found;
  }
  const calls = new Map();
  let called = 0;
  // Asks the page around this one; null if it does not answer.
  function outer(op, ms = 600) {
    return new Promise((done) => {
      const id = `${Date.now()}.${++called}`;
      const end = (value) => {
        clearTimeout(timer);
        calls.delete(id);
        done(value);
      };
      const timer = setTimeout(end, ms, null);
      calls.set(id, end);
      window.parent.postMessage({ [FRAME]: op, id }, "*");
    });
  }
  const sheetIn = (root, sheet) => {
    if (!root.adoptedStyleSheets.includes(sheet)) root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
  };
  const sheetOut = (root, sheet) => {
    if (root.adoptedStyleSheets.includes(sheet))
      root.adoptedStyleSheets = root.adoptedStyleSheets.filter((one) => one !== sheet);
  };
  // Puts the frame where it is wanted, over everything. Not as a popover, as the video is:
  // making a frame one, or ending that, while it is fullscreen freezes Chromium. So it is
  // laid there by style, and what is around it may not clip it, move it or cover it.
  function placeFrame(to) {
    const r = child.rect;
    const place =
      to === "full"
        ? "left: 0 !important; top: 0 !important; width: 100vw !important; height: 100vh !important"
        : `left: ${r.x}px !important; top: ${r.y}px !important; width: ${r.width}px !important; height: ${r.height}px !important`;
    frameSheet.replaceSync(
      `[data-sf-frame] { position: fixed !important; inset: auto !important; ${place}; z-index: 2147483647 !important; margin: 0 !important; max-width: none !important; max-height: none !important; min-width: 0 !important; min-height: 0 !important; transform: none !important; translate: none !important; scale: none !important; transition: none !important; opacity: 1 !important; visibility: visible !important }
      [data-sf-around] { z-index: 2147483647 !important; transform: none !important; translate: none !important; scale: none !important; filter: none !important; backdrop-filter: none !important; perspective: none !important; contain: none !important; container-type: normal !important; will-change: auto !important; clip-path: none !important; mask: none !important; opacity: 1 !important; transition: none !important; animation: none !important }`,
    );
    child.node.setAttribute("data-sf-frame", "");
    sheetIn(child.node.getRootNode(), frameSheet);
    for (let at = child.node.parentNode; at && at !== document; at = at.parentNode || at.host)
      if (at instanceof Element && at !== document.body && at !== document.documentElement) {
        at.setAttribute("data-sf-around", "");
        sheetIn(at.getRootNode(), frameSheet);
        child.around.add(at);
      }
  }
  function dropFrame() {
    if (!child) return;
    const { node, around, timer } = child;
    clearTimeout(timer);
    child = null;
    node.removeAttribute("data-sf-frame");
    sheetOut(node.getRootNode(), frameSheet);
    for (const one of around) {
      one.removeAttribute("data-sf-around");
      sheetOut(one.getRootNode(), frameSheet);
    }
  }
  // What a frame inside this page asks for.
  async function serve(op, source) {
    if (op === "where") {
      const node = child?.source === source ? child.node : deep(document, "iframe").find((one) => one.contentWindow === source);
      if (!node || node.hasAttribute("popover")) return null;
      // Only a frame the page lets go fullscreen, and only just after a press: else any
      // advertisement could have itself laid over the page.
      if (!(node.allowFullscreen || /fullscreen/.test(node.allow)) || !navigator.userActivation.isActive)
        return null;
      const r = child?.node === node ? child.rect : rectOf(node);
      if (!inSight(r)) return null;
      const s = getComputedStyle(node);
      // Borders and padding would have to shrink with it: leave such a frame alone.
      for (const side of ["Left", "Top", "Right", "Bottom"])
        if (parseFloat(s[`border${side}Width`]) || parseFloat(s[`padding${side}`])) return null;
      const around = framed ? await outer("where") : null;
      if (framed && !around) return null;
      const top = around || {
        x: 0,
        y: 0,
        inner: [innerWidth, innerHeight],
        ...(window.mozInnerScreenX === undefined
          ? {}
          : { at: [window.mozInnerScreenX - window.screenX, window.mozInnerScreenY - window.screenY] }),
      };
      if (child && child.node !== node) dropFrame();
      child = { node, source, rect: r, around: child?.around ?? new Set() };
      return { x: top.x + r.x, y: top.y + r.y, inner: top.inner, at: top.at };
    }
    if (child?.source !== source) return null;
    if (op === "home" || op === "full") {
      placeFrame(op);
    } else if (op === "hold") {
      hold();
      // Should the frame go away meanwhile, the page gets its own back.
      clearTimeout(child.timer);
      child.timer = setTimeout(() => {
        letGo();
        dropFrame();
      }, 5000);
    } else if (op === "release") {
      clearTimeout(child.timer);
      await letGo();
    }
    else if (op === "drop") dropFrame();
    if (framed) await outer(op);
    return true;
  }
  addEventListener("message", (event) => {
    const data = event.data;
    if (!data || typeof data !== "object" || !data[FRAME]) return;
    event.stopImmediatePropagation(); // not for the website
    if (data[FRAME] === "reply") {
      if (event.source === window.parent) calls.get(data.id)?.(data.value);
      return;
    }
    const source = event.source;
    if (!source || source === window) return;
    serve(data[FRAME], source).then(
      (value) => source.postMessage({ [FRAME]: "reply", id: data.id, value }, "*"),
      (error) => note("frame " + error.message),
    );
  });
  const around = (op) => (up ? outer(op) : Promise.resolve());

  // ---- Where things are.
  // The picture itself, without the bars beside it.
  function picture(video) {
    const r = rectOf(video);
    const shape = video.videoWidth / video.videoHeight || r.width / r.height;
    const width = Math.min(r.width, r.height * shape);
    const height = width / shape;
    return { x: r.x + (r.width - width) / 2, y: r.y + (r.height - height) / 2, width, height };
  }
  function videoIn(root) {
    let best = null;
    let most = 100 * 100;
    for (const one of deep(root, "video")) {
      const r = rectOf(one);
      const size = r.width * r.height;
      if (size > most) {
        most = size;
        best = one;
      }
    }
    return best;
  }
  // The part of the page that is the player: a website may take the whole page into fullscreen.
  function partOf(player, video) {
    const most = rectOf(video).height * 1.15;
    let part = video;
    for (let at = video; at; at = at.parentElement) {
      if (rectOf(at).height > most) break;
      part = at;
      if (at === player) break;
    }
    return part;
  }
  function corner(video) {
    // the radius, wherever the site has put it
    for (let at = video, n = 0; at && n < 6; at = at.parentElement, n++) {
      const r = parseFloat(getComputedStyle(at).borderTopLeftRadius);
      if (r) return Math.min(r, 40);
    }
    return 0;
  }
  const shape = (video) => video.videoWidth / video.videoHeight || 0; // 0: not known yet
  const siteOf = (video) => video.closest(".html5-video-player") || video.parentElement;
  const boxOf = (video) => (shape(video) ? picture(video) : rectOf(siteOf(video))); // not loaded yet: YouTube keeps it outside the player
  // The desktop films the window: it can't show what is scrolled out of it.
  const inSight = (r) =>
    r.x > -2 && r.y > -2 && r.x + r.width < innerWidth + 2 && r.y + r.height < innerHeight + 2;
  // Can it be lifted? Not one that is a popover already, nor inside a web component, where the stylesheet does not reach.
  // And on Twitch not while the channel is off: a banner is shown over an empty video.
  const fits = (player, video) =>
    video &&
    (shape(video) || !video.closest(".persistent-player")) &&
    video !== player &&
    !video.hasAttribute("popover") &&
    "showPopover" in video;

  // Something of the page, not of the player, lies over the video: Twitch's chat and messages do.
  function hidden(video) {
    const b = home.box;
    const over = (x, y) => {
      const top = document.elementFromPoint(b.x + b.width * x, b.y + b.height * y);
      if (!top || home.part.contains(top)) return false;
      for (let at = video; at; at = at.parentNode || at.host) if (at === top) return false;
      return true;
    };
    return [0.05, 0.3, 0.5, 0.7, 0.95].some((x) => [0.1, 0.5, 0.9].some((y) => over(x, y)));
  }

  // ---- The player's buttons are out of sight while the video moves.
  const veiled = [];
  let veiling = 0;
  function veil(video) {
    const mine = ++veiling;
    const hide = (node) => {
      const now = getComputedStyle(node).opacity;
      for (const own of node.getAnimations())
        if (own instanceof CSSTransition && own.transitionProperty === "opacity") own.finish();
      veiled.push(node.animate([{ opacity: now }, { opacity: 0 }], { duration: FADE, fill: "both" }));
    };
    // Only in what was the player at home: in fullscreen YouTube has it in another part of the page, beside the one it returns to.
    for (let at = video; home.chain.has(at.parentElement); at = at.parentElement)
      for (const other of at.parentElement.children) if (other !== at) hide(other);
    // The label of the button just pressed is often in another part of the page.
    for (const other of document.querySelectorAll('[role="tooltip"]'))
      if (!home.part.contains(other)) hide(other);
    setTimeout(() => {
      if (mine === veiling) unveil();
    }, 8000); // never for good
  }
  function unveil() {
    veiling++;
    for (const one of veiled.splice(0)) {
      const node = one.effect.target;
      one.cancel();
      node?.animate([{ opacity: 0, offset: 0 }], { duration: BACK, easing: "ease-out" });
    }
  }
  // The website's own movements around the player (YouTube slides its top bar away) end now, out of sight.
  const atOnce = () => {
    for (const one of document.getAnimations())
      if (
        one instanceof CSSTransition &&
        one.playState === "running" &&
        !home.part.contains(one.effect.target)
      )
        one.finish();
  };

  // The browser has drawn the page at its new size.
  async function arrived(inside) {
    const stop = performance.now() + 1500;
    while (performance.now() < stop && !astray) {
      await frame();
      if (
        !!full() === inside &&
        (inside ? innerHeight >= screen.height - 2 : innerWidth === home.inner[0] && innerHeight === home.inner[1])
      )
        break;
    }
    if (!astray) await frames(2);
    note("arrived");
  }
  // The website is done when its own place for the video is where it was at home, or fills the
  // screen, and stays there. Some end up elsewhere: then when nothing has changed for a while.
  async function settled(video, inside) {
    const stop = performance.now() + 2500;
    const near = (a, b) => Math.abs(a - b) < 1.5;
    let last = "";
    let same = 0;
    while (performance.now() < stop && want === inside && !astray) {
      await frame();
      atOnce();
      const r = rectOf(home.site);
      const s = video.style;
      const now = [r.x, r.y, r.width, r.height, s.width, s.height, s.left, s.top].join();
      same = now === last ? same + 1 : 0;
      last = now;
      if (!!full() !== inside) continue;
      const there = inside
        ? r.width > innerWidth - 3 || r.height > innerHeight - 3
        : near(r.x, home.at.x) &&
          near(r.y, home.at.y) &&
          near(r.width, home.at.width) &&
          near(r.height, home.at.height) &&
          s.width === home.style[0] &&
          s.height === home.style[1];
      if (same >= (there ? 2 : 20)) break;
    }
    note("settled");
  }

  // ---- In and out.
  let home = null; // where the video was before it went in
  let running = null;
  let want = false;
  let pressed = 0;
  let turnable = false; // a turn midway is still possible
  let ending = false;
  let afterwards = null; // it is only being cleared away; what was asked for since
  let unaware = false; // the website has not heard yet
  let askedFor = null; // what the browser was last asked for
  // The keyboard went elsewhere: to a menu, or to another window. The desktop knows which.
  addEventListener(
    "blur",
    (event) => {
      if (event.target === window && running && desktop) {
        note("blur");
        tell({ op: "away" });
      }
    },
    true,
  );
  const gone = () => {
    if (running && desktop) {
      note("hidden");
      tell({ op: "cancel" });
    }
  };
  addEventListener("pagehide", gone, true);
  document.addEventListener(
    "visibilitychange",
    () => {
      if (document.hidden) gone();
    },
    true,
  );
  let firstKey = null; // the key that began it
  function turn(inside) {
    want = inside;
    if (turnable && desktop) say({ turn: true });
  }
  const keyNow = () =>
    window.event?.type === "keydown" && window.event.key !== "Escape" ? window.event.code : null;
  function go(inside, player, how, code = keyNow()) {
    const now = performance.now();
    const since = now - pressed;
    pressed = now;
    if (running && ending) {
      // too late to turn: straight after
      if (want === inside) return running;
      return (afterwards ||= running
        .catch(() => {})
        .then(() => {
          afterwards = null;
          return !!full() === inside ? undefined : go(inside, player, how, code);
        }));
    }
    if (running) {
      // It asks for the same thing again, as it does not know yet: a press to turn back. Not when it asks twice for one press.
      if (unaware && want === inside && since > 120) inside = !inside;
      if (want !== inside) turn(inside);
      return running;
    }
    want = inside;
    firstKey = code;
    return (running = work(player, how).finally(() => {
      running = null;
      turnable = unaware = ending = false;
      askedFor = null;
    }));
  }
  // Firefox and Zen have no navigator.keyboard.lock: there Escape comes to the page by an option of
  // the request itself. A website that uses that option for its own ends keeps the key.
  const settle = (how) => {
    if (lock) return how;
    ownLock = (how?.keyboardLock ?? "none") !== "none";
    return ownLock ? how : { ...how, keyboardLock: "browser" };
  };
  const plainly = (player, how) =>
    (askedFor = want) ? request.call(player, settle(how)) : exit.call(document);
  const say = (extra) => tell({ op: want ? "enter" : "leave", ...extra });

  // All that is needed to bring it back to where it is now.
  function remember(player, video) {
    const site = siteOf(video);
    home = {
      player,
      video,
      site,
      at: rectOf(site),
      style: [video.style.width, video.style.height],
      part: partOf(player, video),
      rect: rectOf(shape(video) ? video : site),
      box: boxOf(video),
      inner: [innerWidth, innerHeight],
      dpr: devicePixelRatio,
      shape: shape(video),
      chain: new Set(),
    };
    for (let at = video.parentElement; at && home.part.contains(at); at = at.parentElement)
      home.chain.add(at);
  }
  // It is on another screen since, or it is another video of another shape.
  const changed = (video) =>
    home.dpr !== devicePixelRatio ||
    (home.shape && shape(video) && Math.abs(shape(video) / home.shape - 1) > 0.01);
  // A call, a game or a page of many videos is not one video going to fullscreen.
  function alone(player, video) {
    if (player === video) return true;
    const big = deep(player, "video").filter((one) => {
      const r = rectOf(one);
      return r.width * r.height > 100 * 100 && getComputedStyle(one).visibility !== "hidden";
    });
    // The video is most of its player; of a whole page, a good part of what is in the window.
    const page = player === document.documentElement || player === document.body;
    const r = rectOf(player);
    const v = rectOf(video);
    const area = page ? Math.min(r.width * r.height, innerWidth * innerHeight) : r.width * r.height;
    return big.length === 1 && v.width * v.height > (page ? 0.2 : 0.4) * area;
  }
  function canMove(player, video) {
    if (lessMotion()) return false;
    if (want) return fits(player, video) && inSight(boxOf(video)) && alone(player, video);
    return video?.isConnected && !changed(video);
  }

  // Everything up to the first `await` happens in the press itself: the browser gives fullscreen
  // only to that, and Twitch changes its page right after.
  async function work(player, how) {
    const video = want ? videoIn(player) : home?.video;
    if (!canMove(player, video)) {
      home = null;
      askedFor = want;
      return want ? request.call(player, how) : exit.call(document);
    }
    if (want) {
      up = null;
      if (framed) {
        up = await outer("where");
        if (!up) return ((askedFor = want), request.call(player, settle(how)));
      }
      remember(player, video);
    }
    const began = performance.now();
    const first = want;
    note("ask");
    desktop = unaware = true;
    astray = false;
    // Above all that before it moves, still in its place. On Twitch always: its page changes already at the press.
    // The desktop covers the page at once, and holds the movement until this is drawn.
    const liftFirst = !!(want && (up || video.closest(".persistent-player") || hidden(video)));
    const covered = answer("covered", 1500);
    const b = home.box;
    say({
      box: up ? { x: b.x + up.x, y: b.y + up.y, width: b.width, height: b.height } : b,
      radius: corner(video),
      hold: liftFirst,
      ...(up ? { frame: { inner: up.inner, at: up.at } } : {}),
    });
    veil(video);
    if (want) pinTwitch(video);
    let drawn = null;
    if (liftFirst) {
      lift(video, "full", false);
      drawn = around("full").then(shown).then(() => {
        if (desktop) tell({ op: "move" });
      });
    }
    if (!(await covered)) {
      // the desktop itself gives up sooner
      giveUp();
      return plainly(player, how);
    }
    let refused = null;
    try {
      await drawn;
      if (want !== first) say({ turn: true });
      turnable = true;
      await sleep(Math.max(0, FADE - (performance.now() - began)));
      await setOff(video);
      refused = await change(player, how, video, began);
      await land();
    } finally {
      await putBack(); // whatever has happened, the page is its own again
    }
    if (refused) throw refused;
  }
  const placeNow = () => (want ? "full" : "home");
  // What was just changed is on the screen, and in the desktop's film.
  async function shown() {
    await frames(2);
    await sleep(LAG);
  }
  function giveUp() {
    around("drop");
    drop();
    wipe();
    unveil();
    unpinTwitch();
    if (desktop) tell({ op: "cancel" });
    unaware = false;
    if (!want) home = null;
  }
  // The video leaves its page, and the desktop finds it by its marker from now on.
  async function setOff(video) {
    if (lifted) moveTo(placeNow(), true);
    else lift(video, placeNow(), true);
    unpinTwitch();
    note("lifted");
    await around(placeNow());
    await shown();
    hold();
    await around("hold");
    tell({ op: "track" });
    await sleep(8);
  }
  // Browser and website change under the cover, as often as it is turned back. Says why, if the browser refused.
  async function change(player, how, video, began) {
    let refused = null;
    for (;;) {
      while (!!full() !== want) {
        const to = want;
        if (lifted.getAttribute("data-sf-up") !== placeNow()) {
          moveTo(placeNow());
          await around(placeNow());
          await shown();
          if (want !== to) continue;
        }
        note("request " + to);
        try {
          await plainly(player, how);
        } catch (error) {
          refused = error;
          want = !!full();
          if (desktop) say({ turn: true });
          break;
        }
        await arrived(to);
      }
      if (!astray) await sleep(Math.max(0, REST - (performance.now() - began)));
      if (!!full() !== want) continue;
      const to = want;
      await around("release");
      await letGo();
      unaware = false;
      await settled(video, to);
      if (want === to) return refused;
      hold();
      await around("hold");
      unaware = true;
    }
  }
  // The desktop keeps its last picture while the video goes back into its page.
  async function land() {
    turnable = false;
    ending = true;
    if (!desktop || astray) return;
    const locked = answer("locked", 1500);
    tell({ op: "ready" });
    await locked;
  }
  async function putBack() {
    turnable = false;
    ending = true;
    await around("release");
    await letGo();
    atOnce();
    drop();
    await around("drop");
    unpinTwitch();
    await frames(2);
    wipe();
    await frames(1);
    unveil();
    if (desktop) tell({ op: "clean" });
    if (!full()) home = null;
    note("end");
  }

  const define = (on, names, value) => {
    for (const name of names)
      if (name in on)
        Object.defineProperty(on, name, { value, configurable: true, writable: true, enumerable: true });
  };
  function enter(player, how) {
    return !running && full()
      ? request.call(player, settle(how))
      : go(true, running ? home?.player || player : player, how);
  }
  function leave(doc) {
    return doc === document && (running || (home && full())) ? go(false, home?.player) : exit.call(doc);
  }
  define(Element.prototype, ["requestFullscreen"], function requestFullscreen(options) {
    return enter(this, options);
  });
  define(
    Element.prototype,
    ["webkitRequestFullscreen", "webkitRequestFullScreen", "mozRequestFullScreen"],
    function webkitRequestFullscreen() {
      enter(this).catch(() => {});
    },
  );
  define(Document.prototype, ["exitFullscreen"], function exitFullscreen() {
    return leave(this);
  });
  define(
    Document.prototype,
    ["webkitExitFullscreen", "webkitCancelFullScreen", "mozCancelFullScreen"],
    function webkitExitFullscreen() {
      leave(this).catch(() => {});
    },
  );

  // Escape comes to the page (see bridge.js and `settle` above), or the browser would be out
  // before the desktop knows. A website that asked for the key itself, such as a game, keeps it.
  const keyboard = window.Keyboard?.prototype;
  const lock = keyboard?.lock;
  let ownLock = false;
  if (lock)
    keyboard.lock = function (...keys) {
      ownLock = true;
      return lock.apply(this, keys);
    };
  addEventListener(
    "keydown",
    (event) => {
      // The same key again, before it is over: the website may well ignore it, not knowing of the
      // switch yet or having only just heard, so it is not asked.
      if (
        running &&
        home &&
        event.isTrusted &&
        event.code === firstKey &&
        !event.ctrlKey &&
        !event.altKey &&
        !event.metaKey
      ) {
        event.stopImmediatePropagation();
        event.preventDefault();
        if (event.repeat) return;
        if (ending) go(!want, home.player, undefined, event.code).catch(() => {});
        else turn(!want);
        return;
      }
      if (event.key !== "Escape" || !event.isTrusted || ownLock || !(full() || running)) return;
      event.stopImmediatePropagation();
      event.preventDefault();
      if (event.repeat || (running && !want)) return; // held, or on its way out already: it never turns back in
      leave(document).catch(() => {});
    },
    true,
  );
})();
