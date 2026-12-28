# Smooth Fullscreen

Videos grow to fullscreen and back in one movement, on any website.
Based on https://github.com/beyondDREADFUL/omarchy-smooth-fullscreen 1.3.1
(commit 53e22f9) by beyondDREADFUL, MIT. The desktop part is unchanged.

The add-on in `browser/` is changed for eshOS (1.4.0): every website, players in
frames and web components, and plain fullscreen when the page is not showing one
video (a call, a game).

Chromium-based browsers: load `browser/extension` unpacked.

Zen and Firefox get `smooth-fullscreen-firefox.xpi`, which is `browser/` signed
by Mozilla, from a browser policy. After a change to `browser/`, raise the
version in both manifests, have Mozilla sign a zip of `browser/extension/*.js`
with `browser/manifest-firefox.json` as its `manifest.json`, and replace the xpi.
