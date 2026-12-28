# Smooth Fullscreen

Videos grow to fullscreen and back in one movement, on any website.
Based on https://github.com/beyondDREADFUL/omarchy-smooth-fullscreen 1.3.1
(commit 53e22f9) by beyondDREADFUL, MIT. The desktop part is unchanged.

The add-on in `browser/` is changed for eshOS (1.4.0): every website, players in
frames and web components, and plain fullscreen when the page is not showing one
video (a call, a game).

Chromium-based browsers: load `browser/extension` unpacked.

Zen and Firefox: `smooth-fullscreen-firefox.xpi` is still the author's signed
1.3.1, for YouTube and Twitch only. To ship 1.4.0, have Mozilla sign a zip of
`browser/extension/*.js` with `browser/manifest-firefox.json` as its
`manifest.json`, replace the xpi, and change the add-on ID in `setup` and in the
two `policies.json` files to `smooth-fullscreen@eshos`.
