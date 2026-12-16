// Power menu styled like the bar (shellbounce5): same tint colour/opacity
// (bar-color / bar-opacity files, so barcolor and barblur affect it too),
// blur behind, hairline border, Nerd Font icons, primary fill on hover.
// Run:    qs -p ~/.config/quickshell/power
// Toggle: qs -p ~/.config/quickshell/power ipc call power toggle
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

ShellRoot {
    id: shell

    // ---------- Shared with the bar ----------
    FileView {
        id: colorFile
        path: "/home/kash/.config/kash/colors/colors.json"
        watchChanges: true
        onFileChanged: this.reload()
    }
    property var colors: {
        try { return JSON.parse(colorFile.text()) }
        catch (e) { return { background: "#1e1e2e", surface: "#313244", primary: "#89b4fa", on_primary: "#1e1e2e", on_background: "#cdd6f4" } }
    }

    FileView {
        id: opacityFile
        path: "/home/kash/.config/quickshell/bar/bar-opacity"
        watchChanges: true
        printErrors: false
        onFileChanged: this.reload()
    }
    readonly property real barOpacity: {
        var v = parseFloat(opacityFile.text())
        return (v >= 0 && v <= 1) ? v : 0.75
    }

    FileView {
        id: barColorFile
        path: "/home/kash/.config/quickshell/bar/bar-color"
        watchChanges: true
        printErrors: false
        onFileChanged: this.reload()
    }
    readonly property color barColor: {
        var parts = (barColorFile.text() || "").trim().split(/\s+/)
        var spec = parts[0] || "background"
        var c = spec.charAt(0) === "#" ? spec : (colors[spec] || colors.background)
        var f = parseFloat(parts[1])
        if (f > 0 && f !== 1) c = f > 1 ? Qt.lighter(c, f) : Qt.darker(c, 1 / f)
        return c
    }

    // ---------- Menu ----------
    PanelWindow {
        id: root

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "kash-power"
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        anchors.right: true

        implicitWidth: pill.width + 20
        implicitHeight: pill.height + 20
        mask: Region { item: pill }
        BackgroundEffect.blurRegion: Region { item: pill }

        property bool isOpen: false
        property int selectedIndex: -1

        readonly property var items: [
            { icon: "\u{F033E}", arg: "-l" },  // lock
            { icon: "\u{F0904}", arg: "-s" },  // suspend
            { icon: "\u{F0343}", arg: "-e" },  // logout
            { icon: "\u{F0709}", arg: "-r" },  // reboot
            { icon: "\u{F0425}", arg: "-p" }   // power off
        ]

        function run(i) {
            Quickshell.execDetached(["bash", "-c",
                Quickshell.env("HOME") + "/.config/kash/scripts/power " + items[i].arg])
            isOpen = false
        }

        HyprlandFocusGrab {
            windows: [root]
            active: root.isOpen
            onCleared: root.isOpen = false
        }

        onIsOpenChanged: if (isOpen) { selectedIndex = -1; pill.forceActiveFocus() }

        visible: isOpen || slideAnim.running
        margins.right: currentMargin
        property real currentMargin: isOpen ? 0 : -(pill.width + 30)
        Behavior on currentMargin {
            NumberAnimation { id: slideAnim; duration: 350; easing.type: Easing.OutQuint }
        }

        IpcHandler {
            target: "power"
            function toggle(): void { root.isOpen = !root.isOpen }
            function open(): void { root.isOpen = true }
            function close(): void { root.isOpen = false }
        }

        Item {
            id: pill
            width: 44
            height: col.implicitHeight + 12
            anchors.centerIn: parent
            focus: true

            Keys.onEscapePressed: root.isOpen = false
            Keys.onUpPressed: root.selectedIndex = root.selectedIndex <= 0 ? root.items.length - 1 : root.selectedIndex - 1
            Keys.onDownPressed: root.selectedIndex = root.selectedIndex >= root.items.length - 1 ? 0 : root.selectedIndex + 1
            Keys.onReturnPressed: if (root.selectedIndex >= 0) root.run(root.selectedIndex)
            Keys.onEnterPressed: if (root.selectedIndex >= 0) root.run(root.selectedIndex)

            // Tint (same colour and opacity as the bar)
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: shell.barColor
                opacity: shell.barOpacity
            }
            // Hairline border, same as the bar
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.08)
            }

            ColumnLayout {
                id: col
                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: root.items.length
                    delegate: Rectangle {
                        id: btn
                        required property int index
                        readonly property bool lit: hover.containsMouse || root.selectedIndex === index

                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: 16
                        color: lit ? shell.colors.primary : "transparent"
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: root.items[btn.index].icon
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 16
                            color: btn.lit ? (shell.colors.on_primary || shell.colors.background) : shell.colors.on_background
                        }

                        MouseArea {
                            id: hover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.run(btn.index)
                        }
                    }
                }
            }
        }
    }
}
