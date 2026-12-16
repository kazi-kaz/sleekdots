hl.window_rule({
    name = "kcalc-floating",
    match = { class = "^(org.kde.kcalc)$" },
    float = true,
    size = { 300, 400 },
    move = { "cursor_x-(window_w*0.075)", "cursor_y-(window_h*0.18)" },
    opacity = "0.85 0.75",

})

hl.window_rule({
    name = "waypaper-float",
    match = { class = "waypaper" },
    float = true,
    center = true,
    size = "900 750",
})

hl.window_rule({
    name = "blur-waypaper",
    match = { class = "waypaper" },
    opacity = "0.85 0.75",
})

hl.window_rule({
    name = "blur-libre",
    match = { class = "libreoffice-writer" },
    opacity = "0.85 0.75",
})

hl.window_rule({
    name = "blur-spotify",
    match = { class = "spotify" },
    opacity = "0.85 0.75",
})

hl.layer_rule({
    name = "blur-bar",
    match = { namespace = "quickshell-bar" },
    blur = true,
    ignore_alpha = 0.1,
})

hl.layer_rule({
    match = { namespace = "quickshell-osd" },
    blur = true,
    ignore_alpha = 0.3,
})

hl.window_rule({
    name = "float-wifimenu",
    match = { class = "wifimenu" },
    float = true,
    center = true,
    size = "800 650",
})

hl.window_rule({
    name = "float-btmenu",
    match = { class = "btmenu" },
    float = true,
    center = true,
    size = "800 650",
})

hl.layer_rule({
    name = "blur-calendar",
    match = { namespace = "quickshell-calendar" },
    blur = true,
    ignore_alpha = 0.1,
})

hl.window_rule({
    name = "float-btopmenu",
    match = { class = "btopmenu" },
    float = true,
    center = true,
    size = "1100 800",
})

hl.window_rule({
    name = "blur-nautilus",
    match = { class = "org.gnome.Nautilus" },
})

hl.window_rule({
    name = "blur-steam",
    match = { class = "steam" },
    opacity = "0.85 0.75",
})

hl.window_rule({
    name = "float-volmenu",
    match = { class = "volmenu" },
    float = true,
    center = true,
    size = "900 600",
})

hl.window_rule({
    name = "float-satty",
    match = { class = "com.gabm.satty" },
    float = true,
    center = true,
    size = "1200 800",
})

hl.layer_rule({
    name = "blur-sleekcopy",
    match = { namespace = "sleekcopy" },
    blur = true,
    ignore_alpha = 0.2,
})
hl.layer_rule({ name = "blur-power", match = { namespace = "kash-power" }, blur = true, ignore_alpha = 0.1 })
