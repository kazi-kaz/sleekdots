//@ pragma UseQApplication
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import Quickshell.Services.SystemTray
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris

ShellRoot {
    FileView {
        id: colorFile
        path: "/home/kash/.config/kash/colors/colors.json"
        watchChanges: true
        onFileChanged: this.reload()
    }

    property var colors: {
        try { return JSON.parse(colorFile.text()) }
        catch (e) { return { background: "#1e1e2e", surface: "#313244", primary: "#89b4fa", secondary: "#a6adc8", on_background: "#cdd6f4", error: "#f38ba8" } }
    }

    // Bar tint opacity, set with the barblur command. Lower shows more of the blur.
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

    // Bar colour, set with the barcolor command: "<colour key or #hex> [lighten]".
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

    property string clockText: ""
    property string dateText: ""
    property real barScale: 1.0
    property var wsObjectMap: ({})

    property string batteryPercent: "0%"
    property bool batteryCharging: false
    property string batteryTimeText: ""
    property bool showTimeRemaining: false
    property string currentProfile: "balanced"
    property int bounceTargetId: -999

    ListModel { id: wsModel }

    function syncWorkspaceModel(newIds) {
        for (var i = wsModel.count - 1; i >= 0; i--) {
            if (newIds.indexOf(wsModel.get(i).wsId) === -1) {
                wsModel.remove(i)
            }
        }
        for (var j = 0; j < newIds.length; j++) {
            var id = newIds[j]
            var found = false
            for (var k = 0; k < wsModel.count; k++) {
                if (wsModel.get(k).wsId === id) { found = true; break }
            }
            if (!found) {
                wsModel.insert(j, { wsId: id })
            }
        }
    }

    function refreshWorkspaces() {
        wsListProc.exec(["hyprctl", "-j", "workspaces"])
    }

    function switchToWorkspace(id) {
        if (wsObjectMap[id]) {
            wsObjectMap[id].activate()
        }
    }

    function batteryIconGlyph() {
        var pct = parseInt(batteryPercent) || 0
        if (pct >= 80) return "\uf240"
        if (pct >= 55) return "\uf241"
        if (pct >= 30) return "\uf242"
        if (pct >= 10) return "\uf243"
        return "\uf244"
    }

    function profileIconGlyph() {
        if (currentProfile === "performance") return "\uf0e4"
        if (currentProfile === "power-saver") return "\uf06c"
        return "\uf24e"
    }

    function cycleProfile() {
        var order = ["performance", "balanced", "power-saver"]
        var idx = order.indexOf(currentProfile)
        var next = order[(idx + 1) % order.length]
        profSetProc.exec(["powerprofilesctl", "set", next])
        currentProfile = next
    }

    function refreshBattery() {
        batStdoutProc.exec(["bash", "-c", "upower -i $(upower -e | grep BAT)"])
    }

    Component.onCompleted: {
        refreshBattery()
        refreshWorkspaces()
    }

    Repeater {
        model: Hyprland.workspaces
        delegate: Item {
            id: wsRef
            required property var modelData
            visible: false
            width: 0
            height: 0
            Component.onCompleted: wsObjectMap[wsRef.modelData.id] = wsRef.modelData
        }
    }

    Process {
        id: wsListProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var raw = JSON.parse(this.text)
                    raw.sort(function(a, b) { return a.id - b.id })
                    var ids = raw.filter(function(w) { return w.id > 0 }).map(function(w) { return w.id })
                    syncWorkspaceModel(ids)
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            var now = new Date()
            clockText = Qt.formatTime(now, "h:mm AP")
            dateText = Qt.formatDate(now, "ddd, MMM d, yyyy")
        }
    }

    Timer {
        id: bounceResetTimer
        interval: 800
        onTriggered: bounceTargetId = -999
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var relevant = ["workspace", "workspacev2", "createworkspace", "createworkspacev2", "destroyworkspace", "destroyworkspacev2", "moveworkspace", "moveworkspacev2", "focusedmon", "focusedmonv2"]
            if (relevant.indexOf(event.name) !== -1) {
                refreshWorkspaces()
            }
        }
        function onFocusedWorkspaceChanged() {
            if (Hyprland.focusedWorkspace) {
                bounceTargetId = Hyprland.focusedWorkspace.id
                bounceResetTimer.restart()
            }
        }
    }

    Process { id: profSetProc }

    // Optional: map a tray id/title keyword to the window class when they don't match naturally
    property var trayClassOverrides: ({
        "electron": "equibop",
        "chrome_status_icon": "equibop",
        "vencord": "equibop",
    })

    property var pendingTrayItem: null

    // ---------------- Pods: only show its tray icon while the AirPods are connected ----------------
    property bool podsConnected: false
    readonly property string podsBin: "/home/kash/.local/bin/pods"

    function readPodsState(line) {
        try { podsConnected = JSON.parse(line).connected === true } catch (e) {}
    }

    // Current state once at startup...
    Process {
        id: podsStatusProc
        command: [podsBin, "status"]
        running: true
        stdout: StdioCollector { onStreamFinished: readPodsState(this.text) }
    }

    // ...then every change as it happens. Restarts if the daemon restarts.
    Process {
        id: podsWatchProc
        command: [podsBin, "watch"]
        running: true
        stdout: SplitParser { onRead: (line) => readPodsState(line) }
        onExited: {
            podsConnected = false
            podsWatchRestart.start()
        }
    }

    Timer {
        id: podsWatchRestart
        interval: 3000
        onTriggered: {
            podsStatusProc.running = true
            podsWatchProc.running = true
        }
    }

    function focusTrayItem(item) {
        pendingTrayItem = item
        trayFocusProc.exec(["hyprctl", "-j", "clients"])
    }

    Process {
        id: trayFocusProc
        stdout: StdioCollector {
            onStreamFinished: {
                var item = pendingTrayItem
                if (!item) return
                var found = null
                try {
                    var clients = JSON.parse(this.text)
                    var tokens = [(item.id || ""), (item.title || "")]
                        .map(function(s) { return s.toLowerCase() })
                        .filter(function(s) { return s.length > 2 })
                    // apply overrides
                    var extra = []
                    tokens.forEach(function(t) {
                        for (var key in trayClassOverrides) {
                            if (t.indexOf(key) !== -1) extra.push(trayClassOverrides[key].toLowerCase())
                        }
                    })
                    tokens = tokens.concat(extra)

                    for (var i = 0; i < clients.length && !found; i++) {
                        var cls = (clients[i].class || "").toLowerCase()
                        var icls = (clients[i].initialClass || "").toLowerCase()
                        for (var j = 0; j < tokens.length; j++) {
                            var t = tokens[j]
                            if ((cls.length > 1 && (t.indexOf(cls) !== -1 || cls.indexOf(t) !== -1)) ||
                                (icls.length > 1 && (t.indexOf(icls) !== -1 || icls.indexOf(t) !== -1))) {
                                found = clients[i]
                                break
                            }
                        }
                    }
                } catch (e) {}

                if (found) {
                    Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' + found.address + '" })'])
                } else {
                    item.activate()
                }
                pendingTrayItem = null
            }
        }
    }

    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: false
        onTriggered: refreshBattery()
    }

    Process {
        id: batStdoutProc
        stdout: StdioCollector {
            onStreamFinished: {
                var text = this.text
                var pctMatch = text.match(/percentage:\s+(\d+)%/)
                var stateMatch = text.match(/state:\s+(\w+)/)
                var timeMatch = text.match(/time to (?:empty|full):\s+([^\n]+)/)
                if (pctMatch) batteryPercent = pctMatch[1] + "%"
                if (stateMatch) batteryCharging = stateMatch[1] === "charging"
                batteryTimeText = timeMatch ? timeMatch[1].trim() : ""
            }
        }
    }

    Process {
        id: profGetProc
        command: ["powerprofilesctl", "get"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: currentProfile = this.text.trim()
        }
    }

    IpcHandler {
        target: "bar"
        function setScale(scale: real): void { barScale = scale }
        function getScale(): real { return barScale }
    }

    // ---------------- Music visualizer around the clock (cava) ----------------
    // Right-click the clock to turn the visualizer off or on (cava then never runs).
    // Remembered in ~/.cache/kash-viz.
    property bool vizEnabled: true
    FileView {
        id: vizPref
        path: Quickshell.env("HOME") + "/.cache/kash-viz"
        printErrors: false
        onLoaded: vizEnabled = text().trim() !== "off"
    }
    function toggleViz() {
        vizEnabled = !vizEnabled
        vizPref.setText(vizEnabled ? "on\n" : "off\n")
    }
    readonly property int vizBars: 30            // bars on each side of the clock
    property var vizValues: []                    // 0..1 per bar, from cava
    property bool vizActive: false                // true while there is sound

    // Only run cava while something is playing, so it costs nothing otherwise.
    readonly property bool musicPlaying: {
        var players = Mpris.players.values
        for (var i = 0; i < players.length; i++) if (players[i].isPlaying) return true
        return false
    }

    Process {
        id: cavaProc
        running: vizEnabled && musicPlaying
        // Writes a small cava config (raw numbers to stdout, mono, 0-100) and runs it.
        command: ["sh", "-c",
            "conf=\"${XDG_RUNTIME_DIR:-/tmp}/bar-cava.conf\"; " +
            "printf '%s\\n' '[general]' 'framerate = 60' 'bars = " + vizBars + "' 'autosens = 0' 'sensitivity = 1200' " +
            "'[input]' 'method = pipewire' 'source = auto' " +
            "'[output]' 'method = raw' 'raw_target = /dev/stdout' 'data_format = ascii' " +
            "'ascii_max_range = 100' 'bar_delimiter = 59' 'frame_delimiter = 10' " +
            "'channels = mono' 'mono_option = average' " +
            "'[smoothing]' 'noise_reduction = 20' > \"$conf\"; " +
            "exec cava -p \"$conf\""]
        stdout: SplitParser {
            onRead: (line) => {
                var parts = line.split(";")
                var vals = []
                var any = false
                for (var i = 0; i < vizBars; i++) {
                    var v = Math.min(1, (parseInt(parts[i]) || 0) / 100)
                    if (v > 0.02) any = true
                    vals.push(v)
                }
                vizValues = vals
                if (any) {
                    vizActive = true
                    vizIdle.restart()
                }
            }
        }
        onRunningChanged: if (!running) { vizActive = false; vizValues = [] }
    }

    // Fade the bars out after a second of silence.
    Timer {
        id: vizIdle
        interval: 1000
        onTriggered: vizActive = false
    }

    PanelWindow {
        id: barWindow
        anchors { top: true; left: true; right: true }
        implicitHeight: 20 + pill.height + 60
        exclusiveZone: 20 + pill.height
        color: "transparent"
        mask: Region { item: pill }
        // Quickshell 0.3 tells Hyprland where to blur, so ask for blur behind the pill.
        BackgroundEffect.blurRegion: Region { item: pill; radius: pill.radius }

        Notifications {
            id: notifs
            theme: colors
            tint: barColor
            tintOpacity: barOpacity
            uiScale: barScale
            topY: pill.y + pill.height + 8 * barScale
            rightGap: barWindow.width - (pill.x + pill.width)
            shift: netPanel.shown ? 390 * barScale : 0
        }

        ControlCenter {
            id: controlCenter
            theme: colors
            tint: barColor
            tintOpacity: barOpacity
            uiScale: barScale
            topY: pill.y + pill.height + 8 * barScale
            hoverSource: clockHover.containsMouse
            notifs: notifs
        }


        NetPanel {
            id: netPanel
            theme: colors
            tint: barColor
            tintOpacity: barOpacity
            uiScale: barScale
            topY: pill.y + pill.height + 8 * barScale
            rightGap: barWindow.width - (pill.x + pill.width)
        }

        TrayMenu {
            id: trayMenu
            anchorWindow: barWindow
            theme: colors
            tint: barColor
            tintOpacity: barOpacity
            uiScale: barScale
        }
        WlrLayershell.namespace: "quickshell-bar"
        WlrLayershell.layer: WlrLayer.Top

        Rectangle {
            id: pill
            anchors { left: parent.left; right: parent.right; top: parent.top }
            anchors.margins: 20
            height: 28 * barScale
            radius: 14 * barScale
            color: barColor
            opacity: barOpacity
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on opacity { NumberAnimation { duration: 150 } }
        }

        Rectangle {
            anchors.fill: pill
            radius: pill.radius
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.08)
        }

        Row {
            anchors.left: pill.left
            anchors.leftMargin: 12
            anchors.verticalCenter: pill.verticalCenter
            spacing: 6

            move: Transition {
                NumberAnimation { properties: "x"; duration: 180; easing.type: Easing.OutQuad }
            }
            add: Transition {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 220; easing.type: Easing.OutQuad }
            }
            populate: Transition {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 220; easing.type: Easing.OutQuad }
            }

            Repeater {
                model: wsModel
                delegate: Rectangle {
                    id: wsDelegate
                    required property int wsId
                    property bool isBounceTarget: wsId === bounceTargetId
                    width: 20 * barScale
                    height: 20 * barScale
                    color: "transparent"

                    onIsBounceTargetChanged: if (isBounceTarget) bounceAnim.start()

                    Rectangle {
                        id: innerPill
                        width: parent.width
                        height: parent.height
                        x: 0
                        y: 0
                        radius: 10 * barScale
                        color: wsDelegate.wsId === Hyprland.focusedWorkspace?.id ? colors.primary : colors.surface
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: wsDelegate.wsId
                            font.pixelSize: 10 * barScale
                            font.family: "JetBrainsMono Nerd Font"
                            color: colors.on_background
                        }
                    }

                    SequentialAnimation {
                        id: bounceAnim
                        NumberAnimation { target: innerPill; property: "y"; to: -5; duration: 90; easing.type: Easing.OutQuad }
                        NumberAnimation { target: innerPill; property: "y"; to: 0; duration: 260; easing.type: Easing.OutBounce }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: switchToWorkspace(wsDelegate.wsId)
                    }
                }
            }
        }

        Item {
            id: clockArea
            anchors.centerIn: pill
            // Hugs the time, and widens for the date on hover so the visualizer moves out with it.
            width: clockHover.containsMouse ? dateLabel.implicitWidth : timeLabel.implicitWidth
            height: Math.max(timeLabel.implicitHeight, dateLabel.implicitHeight)
            Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.InOutQuad } }

            Text {
                id: timeLabel
                anchors.centerIn: parent
                text: clockText
                font.pixelSize: 13 * barScale
                font.family: "JetBrainsMono Nerd Font"
                font.bold: true
                color: colors.on_background
                opacity: clockHover.containsMouse ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.InOutQuad } }
            }

            Text {
                id: dateLabel
                anchors.centerIn: parent
                text: dateText
                font.pixelSize: 13 * barScale
                font.family: "JetBrainsMono Nerd Font"
                font.bold: true
                color: colors.primary
                opacity: clockHover.containsMouse ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.InOutQuad } }
            }

            MouseArea {
                id: clockHover
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.RightButton
                onClicked: toggleViz()
            }
        }

        // Visualizer: mirrored bars that grow out from both sides of the clock.
        Repeater {
            model: 2   // 0 = left side, 1 = right side
            delegate: Row {
                id: vizSide
                required property int index
                readonly property bool leftSide: index === 0
                anchors.verticalCenter: pill.verticalCenter
                anchors.right: leftSide ? clockArea.left : undefined
                anchors.left: leftSide ? undefined : clockArea.right
                anchors.rightMargin: 10 * barScale
                anchors.leftMargin: 10 * barScale
                layoutDirection: leftSide ? Qt.RightToLeft : Qt.LeftToRight
                spacing: 2 * barScale
                opacity: vizActive ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 350; easing.type: Easing.InOutQuad } }

                Repeater {
                    model: vizBars
                    delegate: Rectangle {
                        required property int index
                        readonly property real level: vizValues.length > index ? vizValues[index] : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3 * barScale
                        height: Math.max(3 * barScale, level * (pill.height - 8 * barScale))
                        radius: width / 2
                        color: colors.primary
                        // Bars further from the clock are a little fainter.
                        opacity: 1 - index / (vizBars * 1.6)
                        Behavior on height { NumberAnimation { duration: 60 } }
                    }
                }
            }
        }

        RowLayout {
            anchors.right: pill.right
            anchors.rightMargin: 12
            anchors.verticalCenter: pill.verticalCenter
            spacing: 6 * barScale

            Repeater {
                model: SystemTray.items
                delegate: Item {
                    id: trayIcon
                    required property var modelData

                    // Hide the wifi/bluetooth tray applets (they have their own buttons below)
                    readonly property bool hiddenApplet: {
                        var s = ((modelData.id || "") + " " + (modelData.title || "") + " " + (modelData.icon || "")).toLowerCase()
                        return /nm-applet|networkmanager|network|nm-signal|wifi|wireless|blueman|bluetooth/.test(s)
                    }

                    readonly property bool isPods: (modelData.id || "") === "superwhisper-pods"

                    visible: !hiddenApplet && (!isPods || podsConnected)
                    Layout.preferredWidth: 16 * barScale
                    Layout.preferredHeight: 16 * barScale
                    Layout.alignment: Qt.AlignVCenter

                    // Symbolic icons (like Pods) are drawn dark, so they get recoloured white below
                    readonly property bool isSymbolic: String(modelData.icon || "").indexOf("symbolic") !== -1

                    Image {
                        id: trayImage
                        anchors.fill: parent
                        source: trayIcon.modelData.icon
                        fillMode: Image.PreserveAspectFit
                        visible: !trayIcon.isSymbolic
                    }

                    MultiEffect {
                        anchors.fill: trayImage
                        source: trayImage
                        visible: trayIcon.isSymbolic
                        brightness: 1.0
                    }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) {
                                if (trayIcon.modelData.hasMenu) {
                                    var pos = trayIcon.mapToItem(barWindow.contentItem, 0, trayIcon.height)
                                    trayMenu.open(trayIcon.modelData, pos.x + trayIcon.width, pill.y + pill.height + 8 * barScale)
                                } else {
                                    trayIcon.modelData.secondaryActivate()
                                }
                            } else {
                                focusTrayItem(trayIcon.modelData)
                            }
                        }
                    }
                }
            }

            Rectangle {
                id: batteryPill
                Layout.preferredHeight: 20 * barScale
                Layout.preferredWidth: batteryRow.implicitWidth + 12 * barScale
                radius: 10 * barScale
                color: batHover.containsMouse ? colors.primary : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }

                Row {
                    id: batteryRow
                    anchors.centerIn: parent
                    spacing: 4 * barScale

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: (batteryCharging ? "\uf0e7 " : "") + batteryIconGlyph()
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 14 * barScale
                        color: colors.on_background
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: showTimeRemaining && batteryTimeText !== "" ? batteryTimeText : batteryPercent
                        font.pixelSize: 10 * barScale
                        font.family: "JetBrainsMono Nerd Font"
                        color: colors.on_background
                    }
                }

                MouseArea {
                    id: batHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: (mouse) => {
                        if (mouse.button === Qt.RightButton) {
                            Quickshell.execDetached(["kitty", "--class", "btopmenu", "-e", "btop"])
                        } else {
                            showTimeRemaining = !showTimeRemaining
                            refreshBattery()
                        }
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 20 * barScale
                Layout.preferredHeight: 20 * barScale
                radius: 10 * barScale
                color: profHover.containsMouse ? colors.primary : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    anchors.centerIn: parent
                    text: profileIconGlyph()
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 13 * barScale
                    color: colors.on_background
                }

                MouseArea {
                    id: profHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cycleProfile()
                }
            }

            // Volume: scroll to change, left click opens the mixer, right click mutes
            Rectangle {
                id: volButton
                Layout.preferredWidth: 20 * barScale
                Layout.preferredHeight: 20 * barScale
                radius: 10 * barScale
                color: volHover.containsMouse ? colors.primary : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }

                readonly property var sinkAudio: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null

                function glyph() {
                    if (!sinkAudio || sinkAudio.muted || sinkAudio.volume <= 0.001) return ""
                    return sinkAudio.volume < 0.4 ? "" : ""
                }

                Text {
                    anchors.centerIn: parent
                    text: volButton.glyph()
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 13 * barScale
                    color: colors.on_background
                }

                MouseArea {
                    id: volHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: (mouse) => {
                        if (mouse.button === Qt.RightButton) {
                            if (volButton.sinkAudio) volButton.sinkAudio.muted = !volButton.sinkAudio.muted
                        } else {
                            netPanel.toggle("sound")
                        }
                    }
                    // Touchpads send many tiny scroll events, so add them up and
                    // step only once per full mouse-wheel notch (120 units).
                    property real scrollAccum: 0
                    onWheel: (wheel) => {
                        var a = volButton.sinkAudio
                        if (!a) return
                        scrollAccum += wheel.angleDelta.y
                        var notches = Math.trunc(scrollAccum / 120)
                        if (notches === 0) return
                        scrollAccum -= notches * 120
                        var step = notches * 0.02
                        if (a.muted && step > 0) a.muted = false
                        a.volume = Math.max(0, Math.min(1, Math.round((a.volume + step) * 100) / 100))
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 20 * barScale
                Layout.preferredHeight: 20 * barScale
                radius: 10 * barScale
                color: btHover.containsMouse ? colors.primary : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: 1 * barScale
                    text: netPanel.btGlyph2
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 15 * barScale
                    color: colors.on_background
                    opacity: netPanel.btOn ? 1 : 0.5
                }

                MouseArea {
                    id: btHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: netPanel.toggle("bluetooth")
                }
            }

            Rectangle {
                Layout.preferredWidth: 20 * barScale
                Layout.preferredHeight: 20 * barScale
                radius: 10 * barScale
                color: wifiHover.containsMouse ? colors.primary : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: 1 * barScale
                    text: netPanel.wifiGlyph
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 15 * barScale
                    color: colors.on_background
                    opacity: netPanel.wifiOn ? 1 : 0.5
                }

                MouseArea {
                    id: wifiHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: netPanel.toggle("wifi")
                }
            }
        }
    }

    // ---------------- OSD (volume / brightness) ----------------
    property string osdKind: "volume"
    property real osdValue: 0
    property string osdLabel: ""
    property bool osdMuted: false
    property bool osdShown: false
    property bool osdArmed: false
    property real lastBrightness: -1

    // ignore the burst of signals PipeWire emits while it starts up
    Timer {
        interval: 2000
        running: true
        onTriggered: osdArmed = true
    }

    Timer {
        id: osdHideTimer
        interval: 1500
        onTriggered: osdShown = false
    }

    // A tiny pop whose pitch follows the level (sounds in ~/.local/share/sounds/kash).
    property real lastTick: 0
    function osdTick() {
        if (controlCenter.shown) return                  // quiet while using the control center's sliders
        if (Date.now() - lastTick < 60) return          // a quick run of key presses doesn't machine-gun it
        lastTick = Date.now()
        var dir = Quickshell.env("HOME") + "/.local/share/sounds/kash/"
        if (osdKind === "brightness") {                  // brightness: one pop, same pitch every time
            Quickshell.execDetached(["pw-play", dir + "brightness.wav"])
            return
        }
        var i = Math.round(Math.max(0, Math.min(1, osdValue)) * 10)   // volume: pitch follows the level
        Quickshell.execDetached(["pw-play", dir + "level-" + (i < 10 ? "0" : "") + i + ".wav"])
    }

    function osdShow() {
        osdShown = true
        osdHideTimer.restart()
        osdTick()
    }

    function showVolumeOsd() {
        if (!osdArmed) return
        var a = Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
        if (!a) return
        osdKind = "volume"
        osdMuted = a.muted
        osdValue = a.muted ? 0 : Math.min(a.volume, 1)
        osdLabel = a.muted ? "mute" : Math.round(a.volume * 100) + "%"
        osdShow()
    }

    function showBrightnessOsd(frac) {
        osdKind = "brightness"
        osdMuted = false
        osdValue = frac
        osdLabel = Math.round(frac * 100) + "%"
        osdShow()
    }

    function osdIconGlyph() {
        if (osdKind === "brightness") return "\uf185"
        if (osdMuted) return "\uf026"
        return osdValue < 0.4 ? "\uf027" : "\uf028"
    }

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink]
    }

    Connections {
        target: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
        ignoreUnknownSignals: true
        function onVolumeChanged() { showVolumeOsd() }
        function onMutedChanged() { showVolumeOsd() }
    }

    Process {
        id: brightProc
        stdout: StdioCollector {
            onStreamFinished: {
                var p = this.text.trim().split(/\s+/)
                var cur = parseFloat(p[0])
                var max = parseFloat(p[1])
                if (!(max > 0)) return
                var frac = cur / max
                if (lastBrightness >= 0 && Math.abs(frac - lastBrightness) > 0.001)
                    showBrightnessOsd(frac)
                lastBrightness = frac
            }
        }
    }

    Timer {
        interval: 200
        running: true
        repeat: true
        onTriggered: brightProc.exec(["bash", "-c", "d=$(ls -d /sys/class/backlight/* 2>/dev/null | head -n1); [ -n \"$d\" ] && echo $(cat $d/brightness) $(cat $d/max_brightness)"])
    }

    PanelWindow {
        id: osdWindow
        anchors { bottom: true }
        margins { bottom: 100 }
        implicitWidth: 290 * barScale
        implicitHeight: 45 * barScale
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        visible: osdRoot.opacity > 0
        mask: Region {}
        BackgroundEffect.blurRegion: Region { item: osdRoot }
        WlrLayershell.namespace: "quickshell-osd"
        WlrLayershell.layer: WlrLayer.Overlay

        Item {
            id: osdRoot
            anchors.fill: parent
            opacity: osdShown ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.InOutQuad } }

            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: colors.background
                opacity: 0.75
            }

            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.08)
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 17 * barScale
                anchors.rightMargin: 17 * barScale
                spacing: 12 * barScale

                Text {
                    Layout.preferredWidth: 22 * barScale
                    horizontalAlignment: Text.AlignHCenter
                    text: osdIconGlyph()
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 17 * barScale
                    color: colors.on_background
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 7 * barScale
                    radius: height / 2
                    color: colors.surface

                    Rectangle {
                        width: parent.width * osdValue
                        height: parent.height
                        radius: parent.radius
                        color: colors.primary
                        Behavior on width { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }
                    }
                }

                Text {
                    Layout.preferredWidth: 42 * barScale
                    horizontalAlignment: Text.AlignRight
                    text: osdLabel
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 12 * barScale
                    color: colors.on_background
                }
            }
        }
    }
}


