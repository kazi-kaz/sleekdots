// lockfade: a click-through overlay that makes locking/unlocking fade.
// kash-lock shows it (fades in the lock background), runs hyprlock, then hides it
// (fades the lock background out into the desktop).
// Run:  qs -p ~/.config/quickshell/lockfade
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import QtQuick.Effects

ShellRoot {
    id: shell
    property real level: 0          // target opacity: 0 = invisible, 1 = fully covering
    property bool mapped: false     // keeps the overlay on screen while it fades out
    property int fadeMs: 400
    property int stamp: 0

    function fadeIn(ms) { stamp++; fadeMs = ms; unmapTimer.stop(); mapped = true; level = 1; failsafe.restart() }
    function fadeOut(ms) { fadeMs = ms; level = 0; unmapTimer.interval = ms + 50; unmapTimer.restart(); failsafe.stop() }

    Timer { id: unmapTimer; onTriggered: shell.mapped = false }

    // kash-lock writes 1 (fade in) or 0 (fade out) to this file.
    FileView {
        id: stateFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/kash-lockfade"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const v = text().trim()
            if (v === "1") shell.fadeIn(350)
            else if (v === "0" && shell.mapped) shell.fadeOut(500)
        }
    }

    // Failsafe: if the overlay is up but hyprlock isn't running, fade it away.
    Timer {
        id: failsafe
        interval: 3000
        repeat: true
        onTriggered: check.running = true
    }
    Process {
        id: check
        command: ["pidof", "hyprlock"]
        onExited: (code) => { if (code !== 0) shell.fadeOut(500) }
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            visible: shell.mapped
            color: "transparent"
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "kash-lockfade"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}          // never takes clicks

            Item {
                anchors.fill: parent
                opacity: shell.level
                Behavior on opacity { NumberAnimation { duration: shell.fadeMs; easing.type: Easing.InOutQuad } }

                Image {
                    anchors.fill: parent
                    source: "file:///var/lib/kash-greeter/lock.png?" + shell.stamp
                    fillMode: Image.PreserveAspectCrop
                    cache: false
                }
            }
        }
    }
}
