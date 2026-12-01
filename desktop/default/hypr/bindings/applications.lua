local keyboard = require("default.hypr.keyboard")

-- Essential application bindings.
o.bind("SUPER + RETURN", "Terminal", o.launch_terminal())
o.bind("SUPER + SHIFT + RETURN", "Browser", { eshos = "browser" })
o.bind("SUPER + SHIFT + F", "File manager", { eshos = "files" })
o.bind("SUPER + ALT + SHIFT + F", "File manager (cwd)", { eshos = "files-cwd" })
o.bind("SUPER + SHIFT + B", "Browser", { eshos = "browser" })
o.bind("SUPER + SHIFT + ALT + B", "Browser (private)", { eshos = "browser --private" })
o.bind("SUPER + SHIFT + N", "Editor", { eshos = "editor" })
o.bind("SUPER + ALT + RETURN", "Tmux", { eshos = "terminal-tmux" })
o.bind("SUPER + CTRL + RETURN", "Herdr", { eshos = "terminal-herdr" })

if o.cmd_present("lazydocker") then
  o.bind("SUPER + SHIFT + D", "Docker", { tui = "eshos-launch-docker-tui" })
end
o.bind("SUPER + SHIFT + O", "Obsidian", [[eshos-app-or-choose obsidian eshos-launch-or-focus obsidian "uwsm app -- obsidian"]])
