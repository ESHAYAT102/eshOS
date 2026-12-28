// Between the page and the desktop. A page can say anything here, so only what the desktop
// needs goes on, checked, and a video goes in only for someone who has just pressed something.
(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  const ASK = "smooth-fullscreen-page";
  const TOLD = "smooth-fullscreen-desk";
  const OPS = ["enter", "leave", "away", "cancel", "move", "track", "ready", "clean"];
  let port = null;
  // Only what has happened: the page is not told what else the desktop says, like the size of the
  // screen, which the browser may hide from it.
  const told = ({ op }) =>
    document.dispatchEvent(new CustomEvent(TOLD, { detail: JSON.stringify({ op }) }));
  function connect() {
    if (port) return port;
    port = api.runtime.connect();
    port.onMessage.addListener(told);
    port.onDisconnect.addListener(() => {
      port = null;
      told({ op: "no" });
    });
    return port;
  }
  const number = (value) => typeof value === "number" && Math.abs(value) < 1e5; // nor NaN
  // Where the page begins in the window: Zen has its tabs beside it. Only Firefox and its kin tell;
  // without it the desktop takes the page to be in the middle, at the bottom.
  const place = () => {
    const at = [window.mozInnerScreenX - window.screenX, window.mozInnerScreenY - window.screenY];
    return at.every(number) ? { at } : {};
  };
  // The message as the desktop knows it, or null.
  function read(text) {
    let from;
    try {
      from = JSON.parse(text);
    } catch {
      return null;
    }
    if (!OPS.includes(from?.op)) return null;
    const message = { op: from.op };
    if (from.op !== "enter" && from.op !== "leave") return message;
    if (from.turn) return { ...message, turn: true };
    const { x, y, width, height } = from.box ?? {};
    if (![x, y, width, height].every(number)) return null;
    return {
      ...message,
      box: { x, y, width, height },
      radius: number(from.radius) ? from.radius : 0,
      ...(from.hold === true ? { hold: true } : {}),
      // A video in a frame says where the top page is.
      inner: from.frame?.inner?.every?.(number) ? from.frame.inner.slice(0, 2) : [innerWidth, innerHeight],
      dpr: devicePixelRatio,
      ...(from.frame ? (from.frame.at?.every?.(number) ? { at: from.frame.at.slice(0, 2) } : {}) : place()),
    };
  }
  document.addEventListener(ASK, (event) => {
    const message = read(event.detail);
    if (!message) return told({ op: "no" });
    if (message.op === "enter" && !message.turn) {
      if (!document.hasFocus() || !navigator.userActivation.isActive) return told({ op: "no" });
      navigator.keyboard?.lock?.(["Escape"]).catch(() => {});
    }
    try {
      connect().postMessage(message);
    } catch {
      told({ op: "no" });
    }
  });
  // Ready before it is needed, but only on pages that play something.
  // Not for every small clip on a page.
  let greeted = false;
  addEventListener(
    "playing",
    (event) => {
      const video = event.target;
      if (greeted || !(video?.clientWidth >= 300 && video.clientHeight >= 160)) return;
      greeted = true;
      try {
        connect().postMessage({ op: "hello" });
      } catch {}
    },
    { capture: true },
  );
})();
