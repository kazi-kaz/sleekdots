
hl.config({ misc = { key_press_enables_dpms = true, mouse_move_enables_dpms = true } })
hl.layer_rule({ name = "blur-notifications", match = { namespace = "quickshell-notifications" }, blur = true, ignore_alpha = 0.1 })
hl.layer_rule({ name = "noanim-notifications", match = { namespace = "quickshell-notifications" }, no_anim = true })
hl.layer_rule({ name = "noanim-sleekshot", match = { namespace = "sleekshot" }, no_anim = true })
hl.layer_rule({ name = "blur-netpanel", match = { namespace = "quickshell-netpanel" }, blur = true, ignore_alpha = 0.1 })
hl.layer_rule({ name = "noanim-netpanel", match = { namespace = "quickshell-netpanel" }, no_anim = true })
