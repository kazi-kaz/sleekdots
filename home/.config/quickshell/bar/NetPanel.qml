// NetPanel: Wi-Fi, Bluetooth and sound settings in a panel that slides in on the right,
// in the bar's style. Opened from the bar's Wi-Fi, Bluetooth and volume icons.
// Used from shellbounce5.qml:  NetPanel { id: netPanel ... }  then  netPanel.toggle("wifi" | "bluetooth" | "sound")
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire

PanelWindow {
    id: np

    // ---- set by the bar ----
    property var theme: ({})
    property color tint: "#1a1112"
    property real tintOpacity: 0.75
    property real uiScale: 1.0
    property real topY: 56          // just under the bar
    property real rightGap: 12      // line the panel up with the bar's right end

    readonly property real s: uiScale
    readonly property real slideDist: 60 * s
    function col(name, fallback) { return (theme && theme[name]) ? theme[name] : fallback }
    readonly property color fg: col("on_background", "#f0dedf")
    readonly property color accent: col("primary", "#ffb3b5")
    readonly property color accentInk: col("on_primary", col("background", "#1a1112"))
    readonly property color errorCol: col("error", "#ffb4ab")
    readonly property color track: Qt.rgba(1, 1, 1, 0.10)
    readonly property string font: "JetBrainsMono Nerd Font"

    // ---- open / close ----
    property bool shown: false
    property string tab: "wifi"         // "wifi", "bluetooth" or "sound"
    // open on whichever tab was used last, or close
    function toggleLast() { shown = !shown }
    function toggle(which) {
        if (shown && tab === which) { shown = false; return }
        tab = which
        shown = true
    }
    onShownChanged: {
        if (shown) { wifiRefresh(); wifiRescan() }
        else { passwordFor = ""; pickerFor = ""; scanStop() }
    }
    onTabChanged: if (shown && tab === "bluetooth") scanStart()

    // click anywhere else to close
    HyprlandFocusGrab {
        windows: [np]
        active: np.shown
        onCleared: np.shown = false
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-netpanel"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors.top: true
    anchors.right: true
    margins.top: topY
    margins.right: rightGap
    implicitWidth: 380 * s + slideDist
    implicitHeight: 760 * s
    color: "transparent"
    visible: true

    mask: Region { item: np.shown ? restArea : noClicks }
    Item { id: noClicks; width: 0; height: 0 }
    Item {   // where the panel rests; blur and input use this, so they never lag the slide
        id: restArea
        anchors.top: parent.top
        anchors.right: parent.right
        width: panel.width
        height: panel.height
    }
    BackgroundEffect.blurRegion: Region { item: np.shown ? restArea : noClicks; radius: panel.radius }

    // =====================================================================
    // Wi-Fi (NetworkManager, through nmcli)
    // =====================================================================
    property bool wifiOn: true
    property var networks: []          // [{ ssid, signal, secure, active, saved }]
    property var saved: []             // saved Wi-Fi connection names
    property bool wifiScanning: false
    property string busySsid: ""       // being connected to
    property string errorSsid: ""
    property string errorText: ""
    property string passwordFor: ""    // which row has its password box open

    // nmcli -t escapes ":" inside values as "\:"
    function fields(line) {
        const out = []; let cur = ""
        for (let i = 0; i < line.length; i++) {
            const c = line[i]
            if (c === "\\" && i + 1 < line.length) { cur += line[++i]; continue }
            if (c === ":") { out.push(cur); cur = ""; continue }
            cur += c
        }
        out.push(cur)
        return out
    }

    function wifiRefresh() { wifiRead.running = true }
    function wifiRescan() {
        if (!wifiOn) return
        wifiScanning = true
        rescanProc.running = true
    }
    Process {
        id: rescanProc
        command: ["nmcli", "dev", "wifi", "rescan"]
        onExited: { np.wifiScanning = false; np.wifiRefresh() }
    }
    Process {
        id: wifiRead
        command: ["sh", "-c",
            "printf 'R:%s\\n' \"$(nmcli radio wifi)\"; " +
            "nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list 2>/dev/null | sed 's/^/N:/'; " +
            "nmcli -t -f NAME,TYPE con show 2>/dev/null | sed 's/^/S:/'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const nets = {}, saved = []
                let on = np.wifiOn
                for (const line of this.text.split("\n")) {
                    const kind = line.slice(0, 2), rest = line.slice(2)
                    if (kind === "R:") on = rest.trim() === "enabled"
                    else if (kind === "S:") {
                        const f = np.fields(rest)
                        if (f[1] === "802-11-wireless") saved.push(f[0])
                    } else if (kind === "N:") {
                        const f = np.fields(rest)
                        const ssid = f[1]
                        if (!ssid) continue
                        const n = { ssid: ssid, signal: parseInt(f[2]) || 0,
                                    secure: !!f[3] && f[3] !== "--", active: f[0] === "*" }
                        const old = nets[ssid]   // one row per name, keep the strongest
                        if (!old || n.active || (!old.active && n.signal > old.signal)) nets[ssid] = n
                    }
                }
                const list = Object.values(nets)
                for (const n of list) n.saved = saved.indexOf(n.ssid) !== -1
                list.sort((a, b) => (b.active - a.active) || (b.saved - a.saved) || (b.signal - a.signal))
                np.wifiOn = on
                np.saved = saved
                np.networks = list
            }
        }
    }
    Timer { running: np.shown && np.tab === "wifi"; interval: 4000; repeat: true; onTriggered: np.wifiRefresh() }
    // keep the bar icon up to date while the panel is closed too
    Timer { running: !np.shown; interval: 10000; repeat: true; triggeredOnStart: true; onTriggered: np.wifiRefresh() }

    // ---- for the bar icon ----
    readonly property var wifiActive: { for (const n of networks) if (n.active) return n; return null }
    readonly property string wifiGlyph: !wifiOn ? "󰤮" : wifiActive ? signalGlyph(wifiActive.signal) : "󰤯"

    // one nmcli action at a time; errors show under the network they belong to
    property bool actNew: false        // the attempt made a new saved connection
    Process {
        id: act
        property string ssid: ""
        stderr: StdioCollector { id: actErr }
        onExited: (code) => {
            if (code !== 0 && ssid !== "") {
                np.errorSsid = ssid
                const msg = actErr.text.trim().replace(/^Error:\s*/, "")
                np.errorText = /secrets|password|802-1x|psk/i.test(msg) ? "Wrong password" : (msg.split("\n")[0] || "Couldn't connect")
                // a failed first try still leaves a saved profile behind: remove it
                if (np.actNew) Quickshell.execDetached(["nmcli", "con", "delete", "id", ssid])
            }
            np.busySsid = ""
            np.wifiRefresh()
        }
    }
    function run(cmd, ssid, isNew) {
        if (act.running) return
        errorSsid = ""; errorText = ""
        act.ssid = ssid || ""
        actNew = !!isNew
        busySsid = ssid || ""
        act.command = cmd
        act.running = true
    }
    function wifiConnect(n, password) {
        passwordFor = ""
        if (n.saved) run(["nmcli", "con", "up", "id", n.ssid], n.ssid, false)
        else if (!n.secure) run(["nmcli", "dev", "wifi", "connect", n.ssid], n.ssid, true)
        else if (password !== undefined) run(["nmcli", "dev", "wifi", "connect", n.ssid, "password", password], n.ssid, true)
        else passwordFor = n.ssid
    }
    function wifiDisconnect(n) {
        run(["sh", "-c", "nmcli dev disconnect \"$(nmcli -t -f DEVICE,TYPE dev | awk -F: '$2==\"wifi\"{print $1; exit}')\""], "", false)
    }
    function wifiForget(n) { run(["nmcli", "con", "delete", "id", n.ssid], "", false) }
    function wifiPower(on) {
        wifiOn = on
        run(["nmcli", "radio", "wifi", on ? "on" : "off"], "", false)
        if (on) rescanLater.restart()
    }
    Timer { id: rescanLater; interval: 2500; onTriggered: np.wifiRescan() }

    function signalGlyph(sig) {
        return sig >= 80 ? "󰤨" : sig >= 60 ? "󰤥" : sig >= 40 ? "󰤢" : sig >= 20 ? "󰤟" : "󰤯"
    }

    // =====================================================================
    // Bluetooth (BlueZ, through Quickshell.Bluetooth)
    // =====================================================================
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool btOn: adapter !== null && adapter.enabled
    readonly property var btAll: adapter ? adapter.devices.values : []
    readonly property var btMine: btAll.filter(d => d.paired || d.bonded)
        .sort((a, b) => (b.connected - a.connected) || a.name.localeCompare(b.name))
    // nearby devices; skip the ones that only show an address
    readonly property var btNearby: btAll.filter(d => !d.paired && !d.bonded && d.name !== ""
        && !/^([0-9A-F]{2}[-:]){5}[0-9A-F]{2}$/i.test(d.name))

    readonly property bool btConnected: btMine.some(d => d.connected)
    readonly property string btGlyph2: !btOn ? "󰂲" : btConnected ? "󰂱" : "󰂯"

    function scanStart() { if (adapter && adapter.enabled) { adapter.discovering = true; scanStopper.restart() } }
    function scanStop() { if (adapter && adapter.discovering) adapter.discovering = false }
    Timer { id: scanStopper; interval: 30000; onTriggered: np.scanStop() }

    function btGlyph(icon) {
        const i = icon || ""
        if (/headset|headphone/.test(i)) return "󰋋"
        if (/audio|speaker/.test(i)) return "󰓃"
        if (/keyboard/.test(i)) return "󰌌"
        if (/mouse/.test(i)) return "󰍽"
        if (/phone/.test(i)) return "󰏲"
        if (/gaming|joystick/.test(i)) return "󰊴"
        if (/computer/.test(i)) return "󰌢"
        return "󰂯"
    }
    function btStatus(d) {
        if (d.pairing) return "Pairing…"
        if (d.state === BluetoothDeviceState.Connecting) return "Connecting…"
        if (d.state === BluetoothDeviceState.Disconnecting) return "Disconnecting…"
        if (d.connected) return "Connected" + (d.batteryAvailable ? "  ·  " + Math.round(d.battery * 100) + "%" : "")
        return d.paired ? "Not connected" : "Tap to pair"
    }

    // =====================================================================
    // Sound (PipeWire)
    // =====================================================================
    readonly property var pwNodes: Pipewire.nodes.values
    readonly property var sinks: pwNodes.filter(n => n.audio && n.isSink && !n.isStream)
    readonly property var sources: pwNodes.filter(n => n.audio && !n.isSink && !n.isStream && !/\.monitor$/.test(n.name))
    // apps playing sound: streams whose media class says "output" (not recorders like cava)
    readonly property var streams: pwNodes.filter(n => n.isStream)
    readonly property var apps: streams.filter(n => n.audio && prop(n, "media.class") === "Stream/Output/Audio")
    PwObjectTracker { objects: np.sinks.concat(np.sources, np.streams) }
    // one entry per app: a browser plays each tab as its own stream
    readonly property var appGroups: {
        const map = {}, out = []
        for (const n of apps) {
            const k = appName(n)
            if (!map[k]) { map[k] = { key: k, nodes: [] }; out.push(map[k]) }
            map[k].nodes.push(n)
        }
        return out
    }

    readonly property var outDev: Pipewire.defaultAudioSink
    readonly property var inDev: Pipewire.defaultAudioSource
    property string pickerFor: ""       // the app whose output list is open

    // "Raptor Lake-P/U/H cAVS Speaker" -> "Speaker"
    function devName(n) {
        if (!n) return "—"
        const d = n.description || n.nickname || n.name || ""
        return d.replace(/^.*?(cAVS|HD Audio Controller|Audio Controller)\s+/, "")
    }
    function devGlyph(n, input) {
        const nm = (n && n.name) || ""
        if (/bluez/.test(nm)) return input ? "󰋎" : "󰋋"
        if (/hdmi/i.test(nm)) return "󰡁"
        if (/usb/i.test(nm)) return input ? "󰍬" : "󰓃"
        return input ? "󰍬" : "󰓃"
    }
    function prop(n, key) { return (n && n.properties && n.properties[key]) || "" }
    function appName(n) { return prop(n, "application.name") || n.description || n.name || "App" }
    // the output an app is playing to, from its links
    function streamTarget(st) {
        const gs = Pipewire.linkGroups.values
        for (let i = 0; i < gs.length; i++) {
            const g = gs[i]
            if (g.source === st && g.target && g.target.isSink && !g.target.isStream) return g.target
        }
        return null
    }
    // set the default through WirePlumber; it also remembers the choice
    function setDefault(n) {
        Quickshell.execDetached(["wpctl", "set-default", String(n.id)])
    }
    function moveStream(st, sink) {
        pickerFor = ""
        Quickshell.execDetached(["sh", "-c",
            "pactl move-sink-input \"$1\" \"$2\" 2>/dev/null || pw-metadata \"$3\" target.object \"$2\"",
            "sh", String(prop(st, "object.serial")), sink.name, String(st.id)])
    }
    function volGlyph(a) {
        if (!a || a.muted || a.volume <= 0) return "󰖁"
        return a.volume < 0.34 ? "󰕿" : a.volume < 0.67 ? "󰖀" : "󰕾"
    }

    // =====================================================================
    // pieces
    // =====================================================================
    component Switch: Rectangle {
        id: sw
        property bool on: false
        signal toggled()
        implicitWidth: 42 * np.s; implicitHeight: 24 * np.s
        radius: height / 2
        color: on ? np.accent : np.track
        Behavior on color { ColorAnimation { duration: 150 } }
        Rectangle {
            width: parent.height - 6 * np.s; height: width; radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            x: sw.on ? parent.width - width - 3 * np.s : 3 * np.s
            Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            color: sw.on ? np.accentInk : np.fg
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sw.toggled() }
    }

    component Slider: RowLayout {
        id: sl
        property string glyph: ""
        property real value: 0
        property bool muted: false
        signal moved(real v)
        signal glyphClicked()
        Layout.fillWidth: true
        spacing: 8 * np.s
        Rectangle {
            implicitWidth: 28 * np.s; implicitHeight: implicitWidth; radius: width / 2
            color: glArea.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent"
            Text { anchors.centerIn: parent; text: sl.glyph; font.family: np.font; font.pixelSize: 15 * np.s
                   color: sl.muted ? np.errorCol : np.fg }
            MouseArea { id: glArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sl.glyphClicked() }
        }
        Item {
            Layout.fillWidth: true
            implicitHeight: 22 * np.s
            Rectangle { id: tr; anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 8 * np.s; radius: height / 2; color: np.track }
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: Math.max(tr.height, parent.width * Math.min(1, sl.value)); height: tr.height; radius: height / 2
                        color: sl.muted ? Qt.alpha(np.fg, 0.35) : np.accent }
            Rectangle {
                x: Math.max(0, Math.min(parent.width - width, parent.width * Math.min(1, sl.value) - width / 2))
                anchors.verticalCenter: parent.verticalCenter
                width: 16 * np.s; height: width; radius: width / 2
                color: np.fg
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                function set(x) { sl.moved(Math.max(0, Math.min(1, x / width))) }
                onPressed: (m) => set(m.x)
                onPositionChanged: (m) => { if (pressed) set(m.x) }
            }
        }
        Text {
            text: Math.round(sl.value * 100) + "%"; font.family: np.font; font.pixelSize: 11 * np.s
            color: np.fg; opacity: 0.7; Layout.preferredWidth: 36 * np.s; horizontalAlignment: Text.AlignRight
        }
    }

    // a small selectable line for an output or input device
    component DeviceRow: Rectangle {
        id: dr
        property string glyph: ""
        property string title: ""
        property bool active: false
        signal clicked()
        Layout.fillWidth: true
        implicitHeight: 34 * np.s
        radius: 10 * np.s
        color: active ? Qt.alpha(np.accent, 0.16) : (drArea.containsMouse ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
        Behavior on color { ColorAnimation { duration: 120 } }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12 * np.s; anchors.rightMargin: 12 * np.s
            spacing: 10 * np.s
            Text { text: dr.glyph; font.family: np.font; font.pixelSize: 14 * np.s; color: dr.active ? np.accent : np.fg }
            Text { Layout.fillWidth: true; text: dr.title; elide: Text.ElideRight; font.family: np.font
                   font.pixelSize: 12 * np.s; font.bold: dr.active; color: np.fg }
            Text { visible: dr.active; text: "󰄬"; font.family: np.font; font.pixelSize: 13 * np.s; color: np.accent }
        }
        MouseArea { id: drArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dr.clicked() }
    }

    component IconButton: Rectangle {
        id: ib
        property string glyph: ""
        property bool spin: false
        property bool danger: false
        signal clicked()
        implicitWidth: 28 * np.s; implicitHeight: implicitWidth
        radius: width / 2
        color: ibArea.containsMouse ? (ib.danger ? Qt.alpha(np.errorCol, 0.22) : Qt.rgba(1, 1, 1, 0.10)) : "transparent"
        Behavior on color { ColorAnimation { duration: 100 } }
        Text {
            visible: ib.glyph !== "refresh"
            anchors.centerIn: parent
            text: ib.glyph; font.family: np.font; font.pixelSize: 14 * np.s
            color: ib.danger && ibArea.containsMouse ? np.errorCol : np.fg
        }
        // The refresh arrow is drawn rather than taken from the font, so it spins
        // around its true centre (font glyphs sit off-centre in their box).
        Canvas {
            id: refreshIcon
            visible: ib.glyph === "refresh"
            anchors.centerIn: parent
            width: 15 * np.s; height: width
            property color ink: np.fg
            onInkChanged: requestPaint()
            onPaint: {
                const c = getContext("2d")
                c.reset()
                const cx = width / 2, cy = height / 2, r = width / 2 - 2 * np.s
                c.strokeStyle = ink; c.fillStyle = ink
                c.lineWidth = 1.7 * np.s; c.lineCap = "round"
                const a0 = -Math.PI / 3, a1 = a0 + Math.PI * 5 / 3      // a 300° arc
                c.beginPath(); c.arc(cx, cy, r, a0, a1, false); c.stroke()
                // arrowhead at the end of the arc, pointing the way it turns
                const ex = cx + r * Math.cos(a1), ey = cy + r * Math.sin(a1)
                const tx = -Math.sin(a1), ty = Math.cos(a1), nx = Math.cos(a1), ny = Math.sin(a1)
                const L = 3.4 * np.s
                c.beginPath()
                c.moveTo(ex + tx * L, ey + ty * L)
                c.lineTo(ex + nx * L * 0.85 - tx * L * 0.3, ey + ny * L * 0.85 - ty * L * 0.3)
                c.lineTo(ex - nx * L * 0.85 - tx * L * 0.3, ey - ny * L * 0.85 - ty * L * 0.3)
                c.closePath(); c.fill()
            }
            RotationAnimation on rotation {
                running: ib.spin; from: 0; to: 360; duration: 900; loops: Animation.Infinite
                onRunningChanged: if (!running) refreshIcon.rotation = 0
            }
        }
        MouseArea { id: ibArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ib.clicked() }
    }

    component SectionLabel: Text {
        font.family: np.font; font.pixelSize: 11 * np.s; font.bold: true
        color: np.fg; opacity: 0.55
        Layout.topMargin: 4 * np.s
    }

    // a network or device row
    component ListRow: Rectangle {
        id: row
        property string glyph: ""
        property string title: ""
        property string sub: ""
        property bool active: false
        property bool busy: false
        property bool hasLock: false
        property bool canForget: false
        property string extraGlyph: ""   // e.g. disconnect
        property string error: ""
        property real extraHeight: 0     // height of whatever opens under the row
        default property alias extra: slot.data
        signal clicked()
        signal forget()
        signal extraClicked()

        Layout.fillWidth: true
        implicitHeight: 48 * np.s + extraHeight + (error !== "" ? 18 * np.s : 0)
        Behavior on implicitHeight { NumberAnimation { duration: 220; easing.type: Easing.OutQuint } }
        radius: 12 * np.s
        clip: true
        color: active ? Qt.alpha(np.accent, 0.16) : (rowArea.containsMouse ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
        Behavior on color { ColorAnimation { duration: 120 } }

        MouseArea {
            id: rowArea
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            height: 48 * np.s
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: row.clicked()
        }

        RowLayout {
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            height: 48 * np.s
            anchors.leftMargin: 10 * np.s; anchors.rightMargin: 6 * np.s
            spacing: 10 * np.s

            Rectangle {
                implicitWidth: 32 * np.s; implicitHeight: implicitWidth; radius: width / 2
                color: row.active ? np.accent : Qt.rgba(1, 1, 1, 0.07)
                Behavior on color { ColorAnimation { duration: 150 } }
                Text { anchors.centerIn: parent; text: row.glyph; font.family: np.font; font.pixelSize: 15 * np.s
                       color: row.active ? np.accentInk : np.fg }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1 * np.s
                Text {
                    Layout.fillWidth: true
                    text: row.title; elide: Text.ElideRight
                    font.family: np.font; font.pixelSize: 12.5 * np.s; font.bold: row.active
                    color: np.fg
                }
                Text {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: row.busy ? "Connecting…" : row.sub; elide: Text.ElideRight
                    font.family: np.font; font.pixelSize: 10.5 * np.s
                    color: row.active ? np.accent : np.fg; opacity: row.active ? 0.95 : 0.55
                }
            }
            Text {
                visible: row.hasLock
                text: "󰌾"; font.family: np.font; font.pixelSize: 12 * np.s
                color: np.fg; opacity: 0.45
            }
            IconButton {
                visible: row.canForget && rowArea.containsMouse || row.canForget && forgetBtnHover.hovered
                glyph: "󰆴"; danger: true
                onClicked: row.forget()
                HoverHandler { id: forgetBtnHover }
            }
            IconButton {
                visible: row.extraGlyph !== ""
                glyph: row.extraGlyph
                onClicked: row.extraClicked()
            }
        }
        Text {
            visible: row.error !== ""
            anchors.left: parent.left; anchors.leftMargin: 52 * np.s
            y: 44 * np.s
            text: row.error
            font.family: np.font; font.pixelSize: 10.5 * np.s
            color: np.errorCol
        }
        Item {
            id: slot
            anchors.left: parent.left; anchors.right: parent.right
            y: 48 * np.s + (row.error !== "" ? 18 * np.s : 0)
            height: row.extraHeight
        }
    }

    // link to the full settings app at the bottom of each tab
    component Footer: Rectangle {
        id: ft
        property string label: ""
        property var cmd: []
        Layout.fillWidth: true
        Layout.topMargin: 4 * np.s
        implicitHeight: 34 * np.s
        radius: 10 * np.s
        color: ftArea.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
        Behavior on color { ColorAnimation { duration: 100 } }
        Text {
            anchors.centerIn: parent
            text: ft.label + "  󰁔"
            font.family: np.font; font.pixelSize: 11.5 * np.s
            color: np.fg; opacity: 0.7
        }
        MouseArea {
            id: ftArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onClicked: { Quickshell.execDetached(ft.cmd); np.shown = false }
        }
    }

    // =====================================================================
    // the panel
    // =====================================================================
    Rectangle {
        id: panel
        anchors.top: parent.top
        anchors.right: parent.right
        width: 380 * np.s
        height: Math.min(np.height, content.implicitHeight + 28 * np.s)
        Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutQuint } }
        radius: 20 * np.s
        color: Qt.alpha(np.tint, np.tintOpacity)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.08)
        clip: true

        // slides in from the right, like the notifications
        opacity: np.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: np.shown ? 220 : 200; easing.type: np.shown ? Easing.OutCubic : Easing.InCubic } }
        transform: Translate {
            x: np.shown ? 0 : np.slideDist
            Behavior on x { NumberAnimation { duration: np.shown ? 380 : 220; easing.type: np.shown ? Easing.OutQuint : Easing.InCubic } }
        }

        focus: np.shown
        Keys.onEscapePressed: np.shown = false

        ColumnLayout {
            id: content
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: 14 * np.s
            spacing: 10 * np.s

            // ---- tabs ----
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 38 * np.s
                radius: 12 * np.s
                color: Qt.rgba(1, 1, 1, 0.05)
                Rectangle {   // sliding highlight
                    y: 3 * np.s; height: parent.height - 6 * np.s
                    width: parent.width / 3 - 4 * np.s
                    x: (np.tab === "wifi" ? 0 : np.tab === "bluetooth" ? 1 : 2) * parent.width / 3 + 2 * np.s
                    Behavior on x { NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }
                    radius: 9 * np.s
                    color: np.accent
                }
                Repeater {
                    model: [ { id: "wifi", glyph: "󰤨", label: "Wi-Fi" }, { id: "bluetooth", glyph: "󰂯", label: "Bluetooth" },
                             { id: "sound", glyph: "󰕾", label: "Sound" } ]
                    delegate: Item {
                        required property var modelData
                        required property int index
                        x: index * parent.width / 3; width: parent.width / 3; height: parent.height
                        readonly property bool sel: np.tab === modelData.id
                        Row {
                            anchors.centerIn: parent
                            spacing: 7 * np.s
                            Text { text: modelData.glyph; font.family: np.font; font.pixelSize: 14 * np.s
                                   color: sel ? np.accentInk : np.fg; anchors.verticalCenter: parent.verticalCenter
                                   Behavior on color { ColorAnimation { duration: 150 } } }
                            Text { text: modelData.label; font.family: np.font; font.pixelSize: 12 * np.s; font.bold: sel
                                   color: sel ? np.accentInk : np.fg; anchors.verticalCenter: parent.verticalCenter
                                   Behavior on color { ColorAnimation { duration: 150 } } }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: np.tab = modelData.id }
                    }
                }
            }

            // ================= Wi-Fi =================
            ColumnLayout {
                visible: np.tab === "wifi"
                Layout.fillWidth: true
                spacing: 6 * np.s

                RowLayout {   // power
                    Layout.fillWidth: true
                    Layout.leftMargin: 4 * np.s; Layout.rightMargin: 4 * np.s
                    Text { text: "Wi-Fi"; font.family: np.font; font.pixelSize: 15 * np.s; font.bold: true; color: np.fg; Layout.fillWidth: true }
                    Switch { on: np.wifiOn; onToggled: np.wifiPower(!np.wifiOn) }
                }

                RowLayout {
                    visible: np.wifiOn
                    Layout.fillWidth: true
                    Layout.leftMargin: 4 * np.s
                    SectionLabel { text: "NETWORKS"; Layout.fillWidth: true }
                    IconButton { glyph: "refresh"; spin: np.wifiScanning; onClicked: np.wifiRescan() }
                }

                Text {
                    visible: !np.wifiOn
                    Layout.fillWidth: true
                    Layout.topMargin: 10 * np.s; Layout.bottomMargin: 10 * np.s
                    horizontalAlignment: Text.AlignHCenter
                    text: "Wi-Fi is off"
                    font.family: np.font; font.pixelSize: 12 * np.s; color: np.fg; opacity: 0.5
                }
                Text {
                    visible: np.wifiOn && np.networks.length === 0
                    Layout.fillWidth: true
                    Layout.topMargin: 10 * np.s; Layout.bottomMargin: 10 * np.s
                    horizontalAlignment: Text.AlignHCenter
                    text: np.wifiScanning ? "Looking for networks…" : "No networks found"
                    font.family: np.font; font.pixelSize: 12 * np.s; color: np.fg; opacity: 0.5
                }

                Flickable {
                    visible: np.wifiOn && np.networks.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(netCol.implicitHeight, 470 * np.s)
                    contentHeight: netCol.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout {
                        id: netCol
                        width: parent.width
                        spacing: 2 * np.s
                        Repeater {
                            model: np.networks
                            delegate: ListRow {
                                id: netRow
                                required property var modelData
                                readonly property var n: modelData
                                glyph: np.signalGlyph(n.signal)
                                title: n.ssid
                                sub: n.active ? "Connected" : (n.saved ? "Saved" : (n.secure ? "" : "Open"))
                                active: n.active
                                busy: np.busySsid === n.ssid
                                hasLock: n.secure && !n.active
                                canForget: n.saved
                                extraGlyph: n.active ? "󰅖" : ""
                                error: np.errorSsid === n.ssid ? np.errorText : ""
                                extraHeight: np.passwordFor === n.ssid ? 44 * np.s : 0
                                onClicked: if (!n.active) np.wifiConnect(n)
                                onExtraClicked: np.wifiDisconnect(n)
                                onForget: np.wifiForget(n)

                                // password box, under the row
                                RowLayout {
                                    visible: np.passwordFor === netRow.n.ssid
                                    width: parent.width - 20 * np.s
                                    x: 10 * np.s
                                    spacing: 6 * np.s
                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34 * np.s
                                        Layout.bottomMargin: 10 * np.s
                                        radius: 10 * np.s
                                        color: Qt.rgba(1, 1, 1, 0.07)
                                        border.width: pw.activeFocus ? 1 : 0
                                        border.color: np.accent
                                        TextInput {
                                            id: pw
                                            anchors.fill: parent
                                            anchors.leftMargin: 12 * np.s; anchors.rightMargin: 34 * np.s
                                            verticalAlignment: TextInput.AlignVCenter
                                            echoMode: showPw.on ? TextInput.Normal : TextInput.Password
                                            font.family: np.font; font.pixelSize: 12 * np.s
                                            color: np.fg
                                            selectionColor: np.accent; selectedTextColor: np.accentInk
                                            clip: true
                                            onVisibleChanged: if (visible) { text = ""; forceActiveFocus() }
                                            onAccepted: if (text !== "") np.wifiConnect(netRow.n, text)
                                            Keys.onEscapePressed: np.passwordFor = ""
                                            Text {
                                                visible: pw.text === ""
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "Password"
                                                font: pw.font; color: np.fg; opacity: 0.35
                                            }
                                        }
                                        IconButton {
                                            id: showPw
                                            property bool on: false
                                            anchors.right: parent.right; anchors.rightMargin: 3 * np.s
                                            anchors.verticalCenter: parent.verticalCenter
                                            glyph: on ? "󰈉" : "󰈈"
                                            onClicked: on = !on
                                        }
                                    }
                                    Rectangle {
                                        implicitWidth: 74 * np.s; implicitHeight: 34 * np.s
                                        Layout.bottomMargin: 10 * np.s
                                        radius: 10 * np.s
                                        color: joinArea.containsMouse ? Qt.lighter(np.accent, 1.08) : np.accent
                                        opacity: pw.text === "" ? 0.5 : 1
                                        Text { anchors.centerIn: parent; text: "Join"; font.family: np.font
                                               font.pixelSize: 12 * np.s; font.bold: true; color: np.accentInk }
                                        MouseArea { id: joinArea; anchors.fill: parent; hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: if (pw.text !== "") np.wifiConnect(netRow.n, pw.text) }
                                    }
                                }
                            }
                        }
                    }
                }

                Footer { label: "Network settings"; cmd: ["nm-connection-editor"] }
            }

            // ================= Bluetooth =================
            ColumnLayout {
                visible: np.tab === "bluetooth"
                Layout.fillWidth: true
                spacing: 6 * np.s

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 4 * np.s; Layout.rightMargin: 4 * np.s
                    Text { text: "Bluetooth"; font.family: np.font; font.pixelSize: 15 * np.s; font.bold: true; color: np.fg; Layout.fillWidth: true }
                    Switch {
                        on: np.btOn
                        onToggled: if (np.adapter) { np.adapter.enabled = !np.adapter.enabled; if (np.adapter.enabled) np.scanStart() }
                    }
                }

                Text {
                    visible: !np.btOn
                    Layout.fillWidth: true
                    Layout.topMargin: 10 * np.s; Layout.bottomMargin: 10 * np.s
                    horizontalAlignment: Text.AlignHCenter
                    text: np.adapter ? "Bluetooth is off" : "No Bluetooth adapter"
                    font.family: np.font; font.pixelSize: 12 * np.s; color: np.fg; opacity: 0.5
                }

                Flickable {
                    visible: np.btOn
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(btCol.implicitHeight, 500 * np.s)
                    contentHeight: btCol.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout {
                        id: btCol
                        width: parent.width
                        spacing: 2 * np.s

                        SectionLabel { visible: np.btMine.length > 0; text: "MY DEVICES"; Layout.leftMargin: 4 * np.s }
                        Repeater {
                            model: np.btMine
                            delegate: ListRow {
                                required property var modelData
                                readonly property var d: modelData
                                glyph: np.btGlyph(d.icon)
                                title: d.name || d.deviceName
                                sub: np.btStatus(d)
                                active: d.connected
                                canForget: true
                                onClicked: d.connected ? d.disconnect() : d.connect()
                                onForget: d.forget()
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4 * np.s
                            SectionLabel { text: "NEARBY"; Layout.fillWidth: true }
                            IconButton {
                                glyph: "refresh"
                                spin: np.adapter !== null && np.adapter.discovering
                                onClicked: np.scanStart()
                            }
                        }
                        Text {
                            visible: np.btNearby.length === 0
                            Layout.fillWidth: true
                            Layout.topMargin: 6 * np.s; Layout.bottomMargin: 6 * np.s
                            horizontalAlignment: Text.AlignHCenter
                            text: np.adapter && np.adapter.discovering ? "Looking for devices…" : "Nothing nearby"
                            font.family: np.font; font.pixelSize: 12 * np.s; color: np.fg; opacity: 0.5
                        }
                        Repeater {
                            model: np.btNearby
                            delegate: ListRow {
                                id: nearRow
                                required property var modelData
                                readonly property var d: modelData
                                property bool wantConnect: false
                                glyph: np.btGlyph(d.icon)
                                title: d.name
                                sub: np.btStatus(d)
                                onClicked: { wantConnect = true; d.pair() }
                                // once it's paired, trust it (so it reconnects by itself) and connect
                                Connections {
                                    target: nearRow.d
                                    function onPairedChanged() {
                                        if (nearRow.wantConnect && nearRow.d.paired) {
                                            nearRow.d.trusted = true
                                            nearRow.d.connect()
                                            nearRow.wantConnect = false
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Footer { label: "Bluetooth settings"; cmd: ["blueman-manager"] }
            }

            // ================= Sound =================
            ColumnLayout {
                visible: np.tab === "sound"
                Layout.fillWidth: true
                spacing: 6 * np.s

                Flickable {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(sndCol.implicitHeight, 560 * np.s)
                    contentHeight: sndCol.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout {
                        id: sndCol
                        width: parent.width
                        spacing: 4 * np.s

                        // ---- output ----
                        SectionLabel { text: "OUTPUT"; Layout.leftMargin: 4 * np.s }
                        Slider {
                            Layout.leftMargin: 2 * np.s; Layout.rightMargin: 6 * np.s
                            glyph: np.volGlyph(np.outDev ? np.outDev.audio : null)
                            muted: !!(np.outDev && np.outDev.audio && np.outDev.audio.muted)
                            value: np.outDev && np.outDev.audio ? np.outDev.audio.volume : 0
                            onMoved: (v) => { if (np.outDev && np.outDev.audio) { np.outDev.audio.muted = false; np.outDev.audio.volume = v } }
                            onGlyphClicked: if (np.outDev && np.outDev.audio) np.outDev.audio.muted = !np.outDev.audio.muted
                        }
                        Repeater {
                            model: np.sinks
                            delegate: DeviceRow {
                                required property var modelData
                                glyph: np.devGlyph(modelData, false)
                                title: np.devName(modelData)
                                active: np.outDev === modelData
                                onClicked: np.setDefault(modelData)
                            }
                        }

                        // ---- apps ----
                        SectionLabel { visible: np.appGroups.length > 0; text: "APPS"; Layout.leftMargin: 4 * np.s; Layout.topMargin: 10 * np.s }
                        Repeater {
                            model: np.appGroups
                            delegate: Rectangle {
                                id: appRow
                                required property var modelData
                                readonly property var nodes: modelData.nodes
                                readonly property var st: nodes[0]
                                readonly property var target: np.streamTarget(st)
                                readonly property bool picking: np.pickerFor === modelData.key
                                // the whole app at once: loudest stream sets the slider, changes apply to all
                                readonly property real vol: nodes.reduce((m, n) => Math.max(m, n.audio ? n.audio.volume : 0), 0)
                                readonly property bool allMuted: nodes.every(n => n.audio && n.audio.muted)
                                function setVol(v) { for (const n of nodes) if (n.audio) { n.audio.muted = false; n.audio.volume = v } }
                                function setMuted(m) { for (const n of nodes) if (n.audio) n.audio.muted = m }
                                Layout.fillWidth: true
                                implicitHeight: appCol.implicitHeight + 16 * np.s
                                Behavior on implicitHeight { NumberAnimation { duration: 220; easing.type: Easing.OutQuint } }
                                radius: 12 * np.s
                                color: Qt.rgba(1, 1, 1, 0.04)
                                clip: true

                                ColumnLayout {
                                    id: appCol
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                                    anchors.margins: 8 * np.s
                                    spacing: 4 * np.s

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10 * np.s
                                        Item {
                                            implicitWidth: 28 * np.s; implicitHeight: implicitWidth
                                            Image {
                                                id: appIcon
                                                anchors.fill: parent
                                                source: Quickshell.iconPath(np.prop(appRow.st, "application.icon-name") || np.appName(appRow.st).toLowerCase(), true)
                                                sourceSize.width: 64; sourceSize.height: 64
                                                visible: status === Image.Ready
                                            }
                                            Rectangle {
                                                visible: !appIcon.visible
                                                anchors.fill: parent; radius: width / 2
                                                color: Qt.rgba(1, 1, 1, 0.07)
                                                Text { anchors.centerIn: parent; text: "󰝚"; font.family: np.font; font.pixelSize: 14 * np.s; color: np.fg }
                                            }
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0
                                            Text { Layout.fillWidth: true; text: np.appName(appRow.st); elide: Text.ElideRight
                                                   font.family: np.font; font.pixelSize: 12.5 * np.s; font.bold: true; color: np.fg }
                                            Text { Layout.fillWidth: true; visible: text !== ""; text: np.prop(appRow.st, "media.name") + (appRow.nodes.length > 1 ? "  +" + (appRow.nodes.length - 1) : ""); elide: Text.ElideRight
                                                   font.family: np.font; font.pixelSize: 10.5 * np.s; color: np.fg; opacity: 0.55 }
                                        }
                                        // which output it plays to; click to change
                                        Rectangle {
                                            visible: np.sinks.length > 1
                                            Layout.maximumWidth: 140 * np.s
                                            implicitWidth: chipRow.implicitWidth + 18 * np.s
                                            implicitHeight: 26 * np.s
                                            radius: height / 2
                                            color: appRow.picking ? np.accent : (chipArea.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.07))
                                            Behavior on color { ColorAnimation { duration: 120 } }
                                            RowLayout {
                                                id: chipRow
                                                anchors.centerIn: parent
                                                width: Math.min(implicitWidth, parent.width - 18 * np.s)
                                                spacing: 4 * np.s
                                                Text { Layout.fillWidth: true; text: np.devName(appRow.target || np.outDev); elide: Text.ElideRight
                                                       font.family: np.font; font.pixelSize: 10.5 * np.s
                                                       color: appRow.picking ? np.accentInk : np.fg }
                                                Text { text: appRow.picking ? "󰅃" : "󰅀"; font.family: np.font; font.pixelSize: 11 * np.s
                                                       color: appRow.picking ? np.accentInk : np.fg }
                                            }
                                            MouseArea { id: chipArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                        onClicked: np.pickerFor = appRow.picking ? "" : appRow.modelData.key }
                                        }
                                    }
                                    Slider {
                                        glyph: appRow.allMuted ? "󰖁" : np.volGlyph({ volume: appRow.vol, muted: false })
                                        muted: appRow.allMuted
                                        value: appRow.vol
                                        onMoved: (v) => appRow.setVol(v)
                                        onGlyphClicked: appRow.setMuted(!appRow.allMuted)
                                    }
                                    // output picker
                                    Repeater {
                                        model: appRow.picking ? np.sinks : []
                                        delegate: DeviceRow {
                                            required property var modelData
                                            glyph: np.devGlyph(modelData, false)
                                            title: np.devName(modelData)
                                            active: (appRow.target || np.outDev) === modelData
                                            onClicked: { for (const n of appRow.nodes) np.moveStream(n, modelData) }
                                        }
                                    }
                                }
                            }
                        }

                        // ---- input ----
                        SectionLabel { visible: np.sources.length > 0; text: "INPUT"; Layout.leftMargin: 4 * np.s; Layout.topMargin: 10 * np.s }
                        Slider {
                            visible: np.inDev !== null
                            Layout.leftMargin: 2 * np.s; Layout.rightMargin: 6 * np.s
                            glyph: np.inDev && np.inDev.audio && np.inDev.audio.muted ? "󰍭" : "󰍬"
                            muted: !!(np.inDev && np.inDev.audio && np.inDev.audio.muted)
                            value: np.inDev && np.inDev.audio ? np.inDev.audio.volume : 0
                            onMoved: (v) => { if (np.inDev && np.inDev.audio) { np.inDev.audio.muted = false; np.inDev.audio.volume = v } }
                            onGlyphClicked: if (np.inDev && np.inDev.audio) np.inDev.audio.muted = !np.inDev.audio.muted
                        }
                        Repeater {
                            model: np.sources
                            delegate: DeviceRow {
                                required property var modelData
                                glyph: np.devGlyph(modelData, true)
                                title: np.devName(modelData)
                                active: np.inDev === modelData
                                onClicked: np.setDefault(modelData)
                            }
                        }
                    }
                }

                Footer { label: "Sound settings"; cmd: ["pavucontrol"] }
            }
        }
    }

}
