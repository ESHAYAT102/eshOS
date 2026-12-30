hl.on("hyprland.start", function()
  -- Slow app launch fix -- set systemd and D-Bus activation vars before
  -- starting session services.
  hl.exec_cmd("systemctl --user import-environment $(env | cut -d'=' -f 1)")
  hl.exec_cmd("dbus-update-activation-environment --systemd --all")

  hl.exec_cmd("eshos-omarchy-compat")
  hl.exec_cmd("eshos-launch-shell")
  hl.exec_cmd("eshos-first-session")
  hl.exec_cmd("eshos-desktop-recall session")
  hl.exec_cmd("eshos-powerprofiles-init")
  hl.exec_cmd("eshos-hyprland-software-rendering")
  hl.exec_cmd(o.launch("eshos-hyprland-monitor-watch"))
  hl.exec_cmd(o.launch("udiskie --automount --no-notify --no-tray"))

  -- Run post-boot hooks after startup config has loaded.
  hl.exec_cmd("sleep 2 && eshos-hook post-boot")
end)
