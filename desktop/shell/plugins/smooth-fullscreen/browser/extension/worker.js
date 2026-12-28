// Between the pages and the desktop's plugin. One video moves at a time, and only the page it
// is in is heard and answered: the one that asked, while its tab is the one in front.
const api = globalThis.browser ?? globalThis.chrome;
let native = null;
let mover = null;
let moving = false;
const pages = new Set();
const answer = (page, message) => {
  if (pages.has(page)) page.postMessage(message);
};
function desk() {
  if (native) return native;
  native = api.runtime.connectNative("smooth_fullscreen");
  native.onMessage.addListener((message) => {
    if (message.op === "no" || message.op === "done") moving = false;
    answer(mover, message);
  });
  native.onDisconnect.addListener(() => {
    console.log(api.runtime.lastError?.message);
    native = null;
    moving = false;
    answer(mover, { op: "no" });
  });
  return native;
}
// The last video is gone: so is the desktop's part, until there is one again.
function leave() {
  native?.disconnect();
  native = null;
}

async function inFront(page) {
  try {
    const tab = await api.tabs.get(page.sender.tab.id);
    return tab.active && (await api.windows.get(tab.windowId)).focused;
  } catch {
    return false;
  } // closed meanwhile
}
async function hear(page, message) {
  const starts = (message.op === "enter" || message.op === "leave") && !message.turn;
  if (starts) {
    const may = page === mover || (message.op === "enter" && !moving);
    if (!may || !(await inFront(page)) || !pages.has(page)) return answer(page, { op: "no" });
    mover = page;
    moving = true;
  } else if (message.op !== "hello" && page !== mover) return;
  if (message.op === "clean" || message.op === "cancel") moving = false;
  desk().postMessage(message);
}
// One after the other: looking whether a tab is in front takes a moment, and nothing may overtake it.
let last = Promise.resolve();
api.runtime.onConnect.addListener((page) => {
  pages.add(page);
  page.onMessage.addListener((message) => {
    last = last.then(() => hear(page, message)).catch((error) => console.log(error.message));
  });
  page.onDisconnect.addListener(() => {
    pages.delete(page);
    if (page === mover) {
      if (moving) native?.postMessage({ op: "cancel" });
      mover = null;
      moving = false;
    }
    if (!pages.size) leave();
  });
});
