-------------------------------------------------------
-- Gestures
-------------------------------------------------------

-- Workspaces
hl.gesture({
    fingers = 3,
    direction = "vertical",
    action = "workspace"
})

-- ScrollingGestures
hl.gesture({
 fingers = 4,
 direction = "horizontal",
 action = "move",
})

-- CloseFocused
hl.gesture({
    fingers = 4,
    direction = "up",
    action = "close",
})

-- OpenTerminal
hl.gesture({
    fingers = 4,
    direction = "down",
    action = function()
        hl.exec_cmd("kitty")
    end
})


-- Fullscreen on  
hl.gesture({ fingers = 4, direction = "pinchout", action = function ()
    hl.dispatch(hl.dsp.window.fullscreen({ action="unset" })) 
end})

-- Fullscreen off  
hl.gesture({ fingers = 4, direction = "pinchin", action = function ()
    hl.dispatch(hl.dsp.window.fullscreen({ action="set" })) 
end})
