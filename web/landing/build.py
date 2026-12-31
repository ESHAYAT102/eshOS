"""Insert the landing page into a Worker export: build.py <worker.js>.

The result serves eshos.eshayat.com/. Its screenshots come from
docs/screenshots and its version from the published repository.
"""
import json
from pathlib import Path
import re
import sys

here = Path(__file__).resolve().parent
BEGIN, END = "// BEGIN eshOS landing", "// END eshOS landing"
ROUTE = '    if (Object.hasOwn(SITES, url.hostname)) {'
CALL = '    const landed = await landing(url, source, named("eshos"));\n    if (landed) return landed;\n'
CHANGELOG = "// BEGIN eshOS changelog"

files = {
    "/" + ("" if name == "index.html" else name): [(here / name).read_text(), kind]
    for name, kind in (("index.html", "text/html"), ("style.css", "text/css"), ("dots.js", "text/javascript"))
}
module = BEGIN + """
var LANDING = %s;
async function landing(url, source, name) {
  if (url.hostname !== "eshos.eshayat.com") return;
  const shot = url.pathname.match(/^\\/shots\\/([a-z-]+\\.webp)$/);
  if (shot) {
    const file = await fetch(source.raw(name, "docs/screenshots/" + shot[1]), { cf: { cacheTtl: 3600, cacheEverything: true } });
    if (!file.ok) return new Response("Not found\\n", { status: 404 });
    return new Response(file.body, { headers: { "Content-Type": "image/webp", "Cache-Control": "public, max-age=3600" } });
  }
  if (!Object.hasOwn(LANDING, url.pathname)) return;
  let [body, type] = LANDING[url.pathname];
  if (url.pathname === "/") {
    try {
      const feed = await fetch(source.raw(name, "image/overlay/var/lib/eshos/version"), { cf: { cacheTtl: 120, cacheEverything: true } });
      const version = (await feed.text()).trim();
      if (feed.ok && /^\\d+\\.\\d$/.test(version)) body = body.replace(/(Version |Download eshOS )\\d+\\.\\d/g, (_, label) => label + version);
    } catch (error) { console.warn("Version fallback:", error.message); }
  }
  return new Response(body, { headers: {
    "Content-Type": type + "; charset=utf-8", "Cache-Control": "public, max-age=120",
    "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer"
  } });
}
""" % json.dumps(files) + END + "\n"

worker = Path(sys.argv[1]).read_text()
worker = re.sub(re.escape(BEGIN) + ".*?" + re.escape(END) + "\n", "", worker, flags=re.S).replace(CALL, "")
if worker.count(ROUTE) != 1 or worker.count(CHANGELOG) != 1:
    raise ValueError("Check the Worker's routing before rebuilding")
# Before the changelog block, whose own rebuild replaces everything after its marker.
worker = worker.replace(ROUTE, CALL + ROUTE).replace(CHANGELOG, module + CHANGELOG)
sys.stdout.write(worker)
