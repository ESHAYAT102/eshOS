-- The cover is there at once, or the browser's jump shows through it. The browser's own window
-- is not named here: Movement.qml stops its animation for the one it moves, while it moves it.
hl.layer_rule({ name = "smooth-fullscreen", match = { namespace = "^smooth-fullscreen$" }, no_anim = true, animation = "none" })
