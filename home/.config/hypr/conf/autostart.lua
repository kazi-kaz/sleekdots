hl.on("hyprland.start", function () 
    -- Load cursor
    hl.exec_cmd("hyprctl setcursor Bibata-Modern-Ice 24")
    -- Start listeners
    hl.exec_cmd("~/.config/kash/listeners.sh --startall")
    -- Start polkit daemon
    hl.exec_cmd("/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1")
    -- Restore wallpaper
    hl.exec_cmd("~/.config/kash/scripts/wallpaper-app --restore")
    -- Environment for xdg-desktop-portal-hyprland
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")
    -- Autostart scripts
    hl.exec_cmd("~/.config/kash/scripts/autostart")
    -- Load GTK settings
    hl.exec_cmd("~/.config/hypr/scripts/gtk.sh")
    -- Start swaync
    hl.exec_cmd("swaync")
    -- Start hypridle
    hl.exec_cmd("hypridle")
    -- Load cliphist history
    hl.exec_cmd("wl-paste --watch cliphist store")
    -- Start autostart cleanup
    hl.exec_cmd("~/.config/hypr/scripts/cleanup.sh")
    hl.exec_cmd("blueman-applet")
    hl.exec_cmd("quickshell -p /home/kash/.config/quickshell/bar/shellbounce5.qml -n")
    hl.exec_cmd("playerctld daemon")
    hl.exec_cmd("env PODS_SPEAKERS=alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink ~/.local/bin/pods-autoswitch")
    hl.exec_cmd("/home/kash/.local/bin/sleekcopy daemon")
    hl.exec_cmd("qs -p /home/kash/.config/quickshell/lockfade")
    hl.exec_cmd("qs -p /home/kash/.config/quickshell/power")

end)
