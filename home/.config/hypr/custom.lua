
hl.config({ misc = { key_press_enables_dpms = true, mouse_move_enables_dpms = true } })
hl.layer_rule({ name = "blur-notifications", match = { namespace = "quickshell-notifications" }, blur = true, ignore_alpha = 0.1 })
hl.layer_rule({ name = "noanim-notifications", match = { namespace = "quickshell-notifications" }, no_anim = true })
