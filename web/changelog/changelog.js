// Static history is always available. Read only release headers added since
// the last build; never run update scripts or render their contents as HTML.
async function changelog(source, name) {
  const history = /*history*/[];
  const page = /*page*/"";
  const escape = text => text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
  async function read(path) {
    const res = await fetch(source.raw(name, "updates/" + path), {
      signal: AbortSignal.timeout(3500), cf: {cacheTtl: 120}
    });
    if (!res.ok) throw Error(`Release feed: ${res.status}`);
    return res;
  }
  async function notes(version) {
    const res = await read(version + ".sh");
    const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
    let header = "";
    try {
      while (header.length < 32768 && !/\n[^#\n]/.test(header)) {
        const {value, done} = await reader.read();
        if (done) break;
        header += value;
      }
    } finally { reader.cancel().catch(() => {}); }
    const lines = header.split(/\n[^#\n]/, 1)[0].split("\n").filter(l => l.startsWith("# - "));
    if (!lines.length) throw Error("Missing release notes");
    let day = "";
    try {
      const commits = await fetch(`https://api.github.com/repos/ESHAYAT102/eshOS/commits?path=updates/${version}.sh&per_page=1`, {
        headers: {"User-Agent":"eshOS-changelog"}, signal: AbortSignal.timeout(2000), cf: {cacheTtl:86400}
      });
      if (commits.ok) {
        const timestamp = (await commits.json())[0].commit.author.date;
        day = new Intl.DateTimeFormat("sv-SE", {timeZone:"Asia/Dhaka"}).format(new Date(timestamp));
      }
    } catch { /* Keep the notes available if the date lookup fails. */ }
    return [version, day, lines.map(l => l.slice(4))];
  }
  let entries = history;
  try {
    const feed = await (await read("releases")).text();
    const known = new Map(history.map(row => [row[0], row]));
    const cache = caches.default;
    const key = "https://eshos.eshayat.com/changelog/_history";
    const previous = await cache.match(key);
    if (previous) for (const row of await previous.json()) if (!known.has(row[0])) known.set(row[0], row);
    const versions = [...new Set(feed.split(/\s+/).filter(v => /^\d+\.\d$/.test(v)))].reverse();
    const missing = versions.filter(v => !known.has(v)).slice(0, 20);
    const added = await Promise.allSettled(missing.map(notes));
    for (const item of added) if (item.status === "fulfilled") known.set(item.value[0], item.value);
    if (versions.includes(history[0][0])) {
      entries = [...versions.filter(v => v !== "1.0" && known.has(v)).map(v => known.get(v)), history.at(-1)];
      if (missing.length) await cache.put(key, Response.json(entries, {headers: {"Cache-Control":"public, max-age=2592000"}}));
    }
  } catch (error) { console.warn("Changelog fallback:", error.message); }
  const date = new Intl.DateTimeFormat("en-US", {month:"short",day:"numeric",year:"numeric",timeZone:"UTC"});
  const articles = entries.map(([v, day, changes]) => `
    <article id="v${v}">
      <h2><a href="#v${v}">${v}</a>${day ? `<time datetime="${day}">${date.format(new Date(day))}</time>` : ""}</h2>
      <ul>${changes.map(note => `<li>${escape(note)}</li>`).join("")}</ul>
    </article>`).join("");
  return new Response(page.replace("<!--releases-->", () => articles), {headers: {
      "Content-Type": "text/html; charset=utf-8", "Cache-Control":"public, max-age=120",
      "X-Content-Type-Options":"nosniff", "Referrer-Policy":"no-referrer"
    }});
}
