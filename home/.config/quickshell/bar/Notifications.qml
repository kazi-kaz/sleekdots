// Notifications: replaces swaync. Owns the notification server for the session,
// shows popups top-right in the bar's style, and keeps a history that the
// control center lists. Lives in the bar (shellbounce5.qml).
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Notifications

Item {
    id: root

    // ---- set by the bar ----
    property var theme: ({})
    property color tint: "#1a1112"
    property real tintOpacity: 0.75
    property real uiScale: 1.0
    property real topY: 56
    property var screen: null
    property real rightGap: 20      // line the popups up with the bar's right edge
    property real shift: 0          // move the popups left by this much (e.g. while a side panel is open)
    property real shiftRoom: 420    // the most they can move (the window is this much wider)
    property real liveShift: shift
    Behavior on liveShift { NumberAnimation { duration: 380; easing.type: Easing.OutQuint } }

    // ---- shared with the control center ----
    property bool dnd: false

    // ---- sound: a soft piano note for each new notification (not while Silent) ----
    property bool soundEnabled: true
    property string soundFile: Quickshell.env("HOME") + "/.local/share/sounds/kash/notify-pop.wav"
    property real lastSound: 0
    function chime(n) {
        if (!soundEnabled || Date.now() - lastSound < 300) return     // a burst plays once, not a pile-up
        lastSound = Date.now()
        Quickshell.execDetached(["pw-play", soundFile])
    }
    readonly property var history: Array.from(server.trackedNotifications.values).reverse()   // newest first
    property var times: ({})                    // notification id -> arrival time (ms)
    property int clock: 0                       // ticks so "2m ago" labels refresh
    function clearAll() { Array.from(server.trackedNotifications.values).forEach(n => n.dismiss()) }
    function actionsOf(n) { return n ? Array.from(n.actions || []) : [] }
    function activate(n) {
        const def = actionsOf(n).find(a => a.identifier === "default")
        if (def) def.invoke()
        focusApp(n)
        n.dismiss()
    }

    // Jump to the app's window (and its workspace). Apps often can't raise their own
    // window on Wayland, so find it by class: the notification's desktop entry or app
    // name ("discord", "vesktop", "app.zen_browser.zen" -> "zen", ...).
    function focusApp(n) {
        const names = []
        const add = v => {
            if (!v) return
            v = String(v).toLowerCase().replace(/\.desktop$/, "")
            names.push(v, v.split(".").pop(), v.replace(/[\s_]+/g, "-"))
        }
        add(n.desktopEntry); add(n.appName)
        if (!names.length) return
        focusProc.names = names
        focusProc.running = true
    }
    Process {
        id: focusProc
        property var names: []
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let clients = []
                try { clients = JSON.parse(text) } catch (e) { return }
                const names = focusProc.names
                const score = c => {
                    const cls = String(c["class"] || c.initialClass || "").toLowerCase()
                    if (!cls) return 0
                    if (names.includes(cls)) return 3
                    if (names.some(nm => nm.length > 2 && (cls.includes(nm) || nm.includes(cls)))) return 2
                    return 0
                }
                // best match; among equals, the most recently focused window
                const hits = clients.filter(c => score(c) > 0 && c.mapped !== false)
                    .sort((a, b) => score(b) - score(a) || a.focusHistoryID - b.focusHistoryID)
                if (hits.length)
                    Hyprland.dispatch(`hl.dsp.focus({ window = 'address:${hits[0].address}' })`)
            }
        }
    }
    function ago(n) {
        clock   // dependency
        const t = times[n.id]; if (!t) return ""
        const s = Math.floor((Date.now() - t) / 1000)
        return s < 60 ? "now" : s < 3600 ? Math.floor(s / 60) + "m" : s < 86400 ? Math.floor(s / 3600) + "h" : Math.floor(s / 86400) + "d"
    }
    function iconFor(n) {
        if (n.image) return n.image
        const name = n.appIcon || n.desktopEntry || ""
        if (name.startsWith("/") || name.startsWith("file:")) return name
        return name ? Quickshell.iconPath(name, true) : ""
    }
    Timer { interval: 30000; repeat: true; running: true; onTriggered: root.clock++ }

    readonly property real s: uiScale
    function col(name, fallback) { return (theme && theme[name]) ? theme[name] : fallback }
    readonly property color fg: col("on_background", "#f0dedf")
    readonly property color accent: col("primary", "#ffb3b5")
    readonly property color accentInk: col("on_primary", col("background", "#1a1112"))

    // ---- the server ----
    NotificationServer {
        id: server
        keepOnReload: false
        actionsSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        imageSupported: true
        persistenceSupported: true
        onNotification: (n) => {
            n.tracked = true
            const t = Object.assign({}, root.times); t[n.id] = Date.now(); root.times = t
            const critical = n.urgency === NotificationUrgency.Critical
            if (!root.dnd || critical) {
                root.popups = [n].concat(root.popups).slice(0, 5)
                root.chime(n)
            }
        }
    }

    // Apps like Discord often *update* a notification they already sent (new message in
    // the same chat) instead of sending a new one. Treat an update like a new notification:
    // play the sound and bring the popup back to the top.
    function updated(n) {
        const t = Object.assign({}, times); t[n.id] = Date.now(); times = t
        if (dnd && n.urgency !== NotificationUrgency.Critical) return
        popups = [n].concat(popups.filter(p => p !== n)).slice(0, 5)
        chime(n)
    }
    Instantiator {
        model: server.trackedNotifications
        delegate: QtObject {
            required property var modelData
            property var watch: Connections {
                target: modelData
                function onSummaryChanged() { updTimer.restart() }
                function onBodyChanged() { updTimer.restart() }
            }
            // summary and body usually change together: count them as one update
            property var updTimer: Timer { interval: 60; onTriggered: root.updated(modelData) }
        }
    }

    // ---- popups ----
    property var popups: []
    function unpop(n) { popups = popups.filter(p => p !== n) }

    // ---------- icon: the notification's image, else the app icon, else a bell ----------
    component NotifIcon: Item {
        id: ni
        property var n
        property real size: 42
        readonly property string src: n ? root.iconFor(n) : ""
        Layout.preferredWidth: size * root.s
        Layout.preferredHeight: size * root.s
        implicitWidth: size * root.s
        implicitHeight: size * root.s
        Rectangle {
            anchors.fill: parent; radius: 10 * root.s; color: Qt.rgba(1, 1, 1, 0.08)
            visible: icon.status !== Image.Ready
            Text { anchors.centerIn: parent; text: "󰂚"; font.family: "JetBrainsMono Nerd Font"
                   font.pixelSize: ni.size * 0.45 * root.s; color: root.fg; opacity: 0.7 }
        }
        Image {
            id: icon
            anchors.fill: parent
            source: ni.src
            sourceSize.width: width * 2; sourceSize.height: height * 2
            fillMode: ni.n && ni.n.image ? Image.PreserveAspectCrop : Image.PreserveAspectFit
            asynchronous: true
            visible: status === Image.Ready
            layer.enabled: ni.n && !!ni.n.image   // round off photos (album art, avatars); leave app icons as they are
            layer.effect: MultiEffect { maskEnabled: true; maskSource: iconMask }
        }
        Rectangle { id: iconMask; anchors.fill: parent; radius: 10 * root.s; visible: false; layer.enabled: true }
    }

    // ---------- one popup ----------
    component Toast: Rectangle {
        id: toast
        property var n
        readonly property bool critical: n && n.urgency === NotificationUrgency.Critical
        height: body.implicitHeight + 24 * root.s
        radius: 16 * root.s
        color: Qt.alpha(root.tint, Math.max(root.tintOpacity, 0.82))
        border.width: 1
        border.color: critical ? Qt.alpha(root.accent, 0.7) : Qt.rgba(1, 1, 1, 0.08)

        // disappears on its own unless hovered or critical
        Timer {
            id: life
            interval: toast.n && toast.n.expireTimeout > 0 ? toast.n.expireTimeout * 1000 : 6000
            running: !toast.critical && !hover.hovered
            onTriggered: root.unpop(toast.n)
        }
        HoverHandler { id: hover }
        Connections { target: toast.n; function onClosed() { root.unpop(toast.n) } }

        MouseArea {   // click: run the default action (usually "open the app")
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: { root.unpop(toast.n); root.activate(toast.n) }
        }

        RowLayout {
            id: body
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: 12 * root.s
            spacing: 12 * root.s

            NotifIcon { n: toast.n; size: 42; Layout.alignment: Qt.AlignTop }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2 * root.s
                RowLayout {
                    Layout.fillWidth: true
                    Text { text: toast.n ? (toast.n.appName || "") : ""; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * root.s
                           color: root.fg; opacity: 0.6; Layout.fillWidth: true; elide: Text.ElideRight }
                    Text {   // close
                        text: "󰅖"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 13 * root.s
                        color: root.fg; opacity: closeArea.containsMouse ? 1 : (hover.hovered ? 0.6 : 0)
                        Behavior on opacity { NumberAnimation { duration: 120 } }
                        MouseArea { id: closeArea; anchors.fill: parent; anchors.margins: -6; hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor; onClicked: { root.unpop(toast.n); toast.n.dismiss() } }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: toast.n ? toast.n.summary : ""
                    font.family: "JetBrainsMono Nerd Font"; font.bold: true; font.pixelSize: 13 * root.s
                    color: root.fg; elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: toast.n ? toast.n.body : ""
                    textFormat: Text.StyledText
                    wrapMode: Text.Wrap; maximumLineCount: 3; elide: Text.ElideRight
                    font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 * root.s
                    color: root.fg; opacity: 0.85
                    onLinkActivated: (url) => Qt.openUrlExternally(url)
                }
                Flow {   // action buttons
                    Layout.fillWidth: true
                    Layout.topMargin: 4 * root.s
                    spacing: 6 * root.s
                    visible: actRep.count > 0
                    Repeater {
                        id: actRep
                        model: root.actionsOf(toast.n).filter(a => a.identifier !== "default")
                        delegate: Rectangle {
                            required property var modelData
                            height: 26 * root.s
                            width: actText.implicitWidth + 22 * root.s
                            radius: height / 2
                            color: actArea.containsMouse ? root.accent : Qt.rgba(1, 1, 1, 0.08)
                            Behavior on color { ColorAnimation { duration: 100 } }
                            Text { id: actText; anchors.centerIn: parent; text: modelData.text
                                   font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 * root.s
                                   color: actArea.containsMouse ? root.accentInk : root.fg }
                            MouseArea { id: actArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: { modelData.invoke(); root.unpop(toast.n) } }
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: popupWin
        screen: root.screen
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-notifications"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; right: true }
        margins.top: root.topY
        margins.right: root.rightGap
        // Fixed size, never resizes; only the toasts inside take clicks (and get blurred:
        // the Hyprland layer rule blurs just the non-transparent pixels).
        implicitWidth: 380 * root.s + root.shiftRoom * root.s
        implicitHeight: 720 * root.s
        color: "transparent"
        visible: true
        mask: Region { item: hitArea }

        // Only the stacked toasts take clicks. The list itself keeps the full height:
        // if it shrank to its content, a toast leaving from lower down would fall outside
        // the list's view and vanish instead of sliding out.
        Item {
            id: hitArea
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.rightMargin: Math.min(root.liveShift, root.shiftRoom * root.s)
            width: 380 * root.s
            height: Math.min(list.contentHeight, parent.height)
        }

        ListView {
            id: list
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.rightMargin: Math.min(root.liveShift, root.shiftRoom * root.s)
            width: 380 * root.s
            height: parent.height
            spacing: 8 * root.s
            interactive: false
            model: ScriptModel { values: root.popups }

            add: Transition {
                ParallelAnimation {
                    NumberAnimation { property: "x"; from: 60 * root.s; to: 0; duration: 380; easing.type: Easing.OutQuint }
                    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 220; easing.type: Easing.OutCubic }
                }
            }
            remove: Transition {
                ParallelAnimation {
                    NumberAnimation { property: "x"; to: 60 * root.s; duration: 220; easing.type: Easing.InCubic }
                    NumberAnimation { property: "opacity"; to: 0; duration: 200; easing.type: Easing.InCubic }
                }
            }
            displaced: Transition { NumberAnimation { property: "y"; duration: 260; easing.type: Easing.OutQuint } }

            delegate: Toast {
                required property var modelData
                n: modelData
                width: list.width
            }
        }
    }

}
