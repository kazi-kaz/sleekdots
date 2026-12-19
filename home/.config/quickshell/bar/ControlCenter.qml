// ControlCenter: drops down from the clock on hover. Media player, volume,
// brightness and quick toggles, in the bar's style (tint, blur, hairline, primary).
// Used from shellbounce5.qml:  ControlCenter { hoverSource: clockHover.containsMouse ... }
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire

PanelWindow {
    id: cc

    // ---- set by the bar ----
    property var theme: ({})
    property color tint: "#1a1112"
    property real tintOpacity: 0.75
    property real uiScale: 1.0
    property real topY: 56              // where the panel's top edge goes (just under the bar)
    property bool hoverSource: false    // the clock is hovered
    property var notifs: null           // the Notifications component (history + do-not-disturb)

    // "Clear all": rows slide up and fade one after another, then they're dismissed.
    property bool clearing: false
    function clearAnimated() {
        if (!notifs || clearing || notifList.count === 0) return
        clearing = true
        clearDone.interval = Math.min(notifList.count, 8) * 45 + 300
        clearDone.restart()
    }
    Timer { id: clearDone; onTriggered: { cc.notifs.clearAll(); cc.clearing = false } }

    readonly property real s: uiScale
    readonly property real slideDist: 10 * s
    function col(name, fallback) { return (theme && theme[name]) ? theme[name] : fallback }
    readonly property color fg: col("on_background", "#f0dedf")
    readonly property color accent: col("primary", "#ffb3b5")
    readonly property color accentInk: col("on_primary", col("background", "#1a1112"))
    readonly property color track: Qt.rgba(1, 1, 1, 0.10)

    // ---- open / close on hover ----
    readonly property bool hovered: hoverSource || panelHover.hovered
    property bool shown: false
    onHoveredChanged: hovered ? (closeTimer.stop(), openTimer.restart()) : (openTimer.stop(), closeTimer.restart())
    Timer { id: openTimer; interval: 220; onTriggered: { cc.shown = true; cc.refresh() } }
    Timer { id: closeTimer; interval: 320; onTriggered: cc.shown = false }

    // A layer of its own, centred under the clock. It stays mapped (invisible and
    // click-through while closed) so it never has to be created mid-animation.
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-controlcenter"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors.top: true
    margins.top: topY - slideDist
    implicitWidth: 440 * s
    implicitHeight: 860 * s
    color: "transparent"
    visible: true

    mask: Region { item: cc.shown ? restArea : noClicks }
    Item { id: noClicks; width: 0; height: 0 }
    Item {   // where the panel rests; blur and input use this, so they never lag the slide
        id: restArea
        anchors.top: parent.top
        anchors.topMargin: cc.slideDist
        anchors.horizontalCenter: parent.horizontalCenter
        width: panel.width
        height: panel.height
    }
    BackgroundEffect.blurRegion: Region { item: cc.shown ? restArea : noClicks; radius: panel.radius }   // rounded, like the panel

    // ---- data ----
    // Quickshell can hang on to a player after its app has quit (Spotify does this),
    // so only trust players whose D-Bus name is still really there.
    property var liveNames: null        // null until checked: trust Mpris meanwhile
    readonly property var players: {
        let live = Mpris.players.values.filter(p =>
            !cc.liveNames || !p.dbusName || cc.liveNames.indexOf(p.dbusName) !== -1)
        // When an app like Spotify restarts it comes back under the same D-Bus name,
        // and the old, dead player can linger beside the new one: keep only the newest.
        const lastFor = {}
        live.forEach((p, i) => { if (p.dbusName) lastFor[p.dbusName] = i })
        live = live.filter((p, i) => !p.dbusName || lastFor[p.dbusName] === i)
        // Browsers can show the same video as two players; keep one of each
        // (same app and same title), preferring the one that's playing.
        const seen = {}, out = []
        for (const p of live) {
            const k = (p.identity || "") + "\u0001" + (p.trackTitle || "") + "\u0001" + (p.trackArtist || "")
            if (!(k in seen)) { seen[k] = out.length; out.push(p) }
            else if (p.isPlaying && !out[seen[k]].isPlaying) out[seen[k]] = p
        }
        return out
    }
    // Click the card to switch to the next player. The pick holds while the panel is
    // open; next time it opens it goes back to whatever is playing.
    property var picked: null
    readonly property var player: {
        const ps = cc.players
        if (cc.picked && ps.indexOf(cc.picked) !== -1) return cc.picked
        for (let i = 0; i < ps.length; i++) if (ps[i].isPlaying) return ps[i]
        return ps.length ? ps[0] : null
    }
    function nextPlayer() {
        const ps = cc.players
        if (ps.length < 2) return
        picked = ps[(ps.indexOf(player) + 1) % ps.length]
    }
    onShownChanged: if (!shown) picked = null

    // Click the title: bring up the song's app (for a browser, its tab) and jump there.
    function openPlayer() {
        const p = player
        if (!p) return
        if (p.canRaise) p.raise()          // browsers switch to the tab; Spotify shows its window
        const names = []
        const add = v => { if (v) { v = String(v).toLowerCase(); names.push(v, v.split(".").pop()) } }
        add(p.desktopEntry); add(p.identity)
        if (p.dbusName) add(p.dbusName.replace(/^org\.mpris\.MediaPlayer2\./, "").split(".")[0])
        focusProc.names = names
        focusProc.running = true
        shown = false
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
                const hits = clients.filter(c => score(c) > 0)
                    .sort((a, b) => score(b) - score(a) || a.focusHistoryID - b.focusHistoryID)
                if (hits.length) Hyprland.dispatch(`hl.dsp.focus({ window = 'address:${hits[0].address}' })`)
            }
        }
    }
    Process {
        id: busRead
        command: ["sh", "-c", "busctl --user list --no-legend --acquired 2>/dev/null | awk '{print $1}' | grep '^org.mpris.MediaPlayer2' || true"]
        stdout: StdioCollector { onStreamFinished: cc.liveNames = this.text.split("\n").filter(l => l !== "") }
    }
    // check when the panel opens, now and then while it's open, and when players come and go
    Timer { running: cc.shown; interval: 3000; repeat: true; onTriggered: busRead.running = true }
    Connections { target: Mpris.players; function onValuesChanged() { busRead.running = true } }
    PwObjectTracker { objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : [] }
    readonly property var sinkAudio: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null

    property real brightness: 0.5
    property bool wifiOn: false
    property bool btOn: false

    function refresh() { busRead.running = true; brightRead.running = true; wifiRead.running = true; btRead.running = true }
    function run(cmd) { Quickshell.execDetached(["sh", "-c", cmd]); refreshSoon.restart() }
    Timer { id: refreshSoon; interval: 700; onTriggered: cc.refresh() }

    Process {
        id: brightRead
        command: ["brightnessctl", "-m"]
        stdout: StdioCollector { onStreamFinished: { const p = this.text.split(","); if (p.length > 3) cc.brightness = parseInt(p[3]) / 100 } }
    }
    Process {
        id: wifiRead
        command: ["nmcli", "radio", "wifi"]
        stdout: StdioCollector { onStreamFinished: cc.wifiOn = this.text.trim() === "enabled" }
    }
    Process {
        id: btRead
        command: ["sh", "-c", "bluetoothctl show | grep -q 'Powered: yes' && echo on || echo off"]
        stdout: StdioCollector { onStreamFinished: cc.btOn = this.text.trim() === "on" }
    }

    // The player card shows while a player app is open (playing or paused) and
    // folds away when it's closed.
    readonly property bool mediaOn: player !== null

    // Mpris only reports the position when asked, so ask while the panel is open.
    Timer {
        running: cc.shown && cc.player !== null && cc.player.isPlaying
        interval: 500; repeat: true
        onTriggered: cc.player.positionChanged()
    }
    // ---- sliding to the next song ----
    // What the card shows. Updated by hand (not bound to the player) so the old
    // song can slide out before the new one slides in.
    property string shownTitle: "Nothing playing"
    property string shownArtist: ""
    property string shownArt: ""
    property real slideX: 0
    property real slideOpacity: 1
    property int slideDir: 1             // 1 = forward (next / song ended), -1 = back (previous)
    readonly property string trackKey: player ? [player.trackTitle, player.trackArtist, player.trackArtUrl].join("|") : ""

    function takeTrack() {
        shownTitle = player ? (player.trackTitle || "Unknown") : "Nothing playing"
        shownArtist = player ? (player.trackArtist || player.identity || "") : ""
        shownArt = player ? (player.trackArtUrl || "") : ""
    }
    // Title, artist and art arrive as separate updates, so wait for them to settle.
    onTrackKeyChanged: settleTimer.restart()
    Timer {
        id: settleTimer
        interval: 80
        onTriggered: {
            if (!cc.shown || cc.shownTitle === "Nothing playing") { cc.takeTrack(); return }
            coverWait.stop(); slideIn.stop(); songSlide.restart()
        }
    }
    Component.onCompleted: takeTrack()

    // Load the next cover in the background so it's ready when the card slides in.
    Image { id: preload; source: cc.player ? cc.player.trackArtUrl : ""; visible: false; asynchronous: true }
    // (the cover itself is double-buffered, see "cover" below)

    SequentialAnimation {
        id: songSlide
        // out: slide away in the direction of travel and fade
        ParallelAnimation {
            NumberAnimation { target: cc; property: "slideX"; to: -28 * cc.s * cc.slideDir; duration: 160; easing.type: Easing.InCubic }
            NumberAnimation { target: cc; property: "slideOpacity"; to: 0; duration: 160; easing.type: Easing.InCubic }
        }
        ScriptAction { script: coverWait.start() }   // continues in slideIn once the cover has loaded
    }
    Timer {
        id: coverWait
        interval: 30; repeat: true
        property int waited: 0
        onRunningChanged: if (running) waited = 0
        onTriggered: {
            waited += interval
            if (preload.status !== Image.Loading || waited >= 450) { stop(); cc.takeTrack(); cc.slideX = 28 * cc.s * cc.slideDir; slideIn.restart() }
        }
    }
    ParallelAnimation {
        id: slideIn
        NumberAnimation { target: cc; property: "slideX"; to: 0; duration: 320; easing.type: Easing.OutQuint }
        NumberAnimation { target: cc; property: "slideOpacity"; to: 1; duration: 260; easing.type: Easing.OutCubic }
        onFinished: cc.slideDir = 1
    }

    function fmt(t) { t = Math.max(0, Math.floor(t || 0)); return Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0") }

    // declared before it is used: Quickshell needs that for delegates
    component NotifRow: Rectangle {
        id: nr
        property var n
        property int row: 0
        transform: Translate { id: nrShift }
        clip: true
        readonly property bool leaving: cc.clearing
        onLeavingChanged: if (leaving) clearAnim.restart()
        SequentialAnimation {
            id: clearAnim
            PauseAnimation { duration: Math.min(nr.row, 7) * 45 }      // top row first, the rest follow
            ParallelAnimation {
                NumberAnimation { target: nrShift; property: "y"; to: -18 * cc.s; duration: 240; easing.type: Easing.InCubic }
                NumberAnimation { target: nr; property: "opacity"; to: 0; duration: 220; easing.type: Easing.InCubic }
                // fold the row away too, so the list (and the panel's bottom edge) shrinks with it
                NumberAnimation { target: nr; property: "height"; to: 0; duration: 280; easing.type: Easing.InOutCubic }
            }
        }
        height: nrBody.implicitHeight + 18 * cc.s
        radius: 12 * cc.s
        color: nrHover.hovered ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(1, 1, 1, 0.05)
        Behavior on color { ColorAnimation { duration: 100 } }
        HoverHandler { id: nrHover }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: cc.notifs.activate(nr.n) }

        RowLayout {
            id: nrBody
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: 9 * cc.s
            spacing: 10 * cc.s

            Item {
                Layout.preferredWidth: 32 * cc.s; Layout.preferredHeight: 32 * cc.s; Layout.alignment: Qt.AlignTop
                Rectangle { anchors.fill: parent; radius: 8 * cc.s; color: Qt.rgba(1, 1, 1, 0.08); visible: nrIcon.status !== Image.Ready
                    Text { anchors.centerIn: parent; text: "󰂚"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 14 * cc.s; color: cc.fg; opacity: 0.7 } }
                Image {
                    id: nrIcon
                    anchors.fill: parent
                    source: nr.n ? cc.notifs.iconFor(nr.n) : ""
                    sourceSize.width: 64; sourceSize.height: 64
                    fillMode: nr.n && nr.n.image ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                    asynchronous: true
                    visible: status === Image.Ready
                    layer.enabled: nr.n && !!nr.n.image
                    layer.effect: MultiEffect { maskEnabled: true; maskSource: nrMask }
                }
                Rectangle { id: nrMask; anchors.fill: parent; radius: 8 * cc.s; visible: false; layer.enabled: true }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1 * cc.s
                RowLayout {
                    Layout.fillWidth: true
                    Text { text: nr.n ? (nr.n.appName || "") : ""; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * cc.s
                           color: cc.fg; opacity: 0.55; elide: Text.ElideRight; Layout.fillWidth: true }
                    Item {   // time, or the close button on hover: same spot, so the row never changes height
                        implicitWidth: Math.max(nrTime.implicitWidth, 14 * cc.s)
                        implicitHeight: nrTime.implicitHeight
                        Text { id: nrTime; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                               text: nr.n ? cc.notifs.ago(nr.n) : ""; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * cc.s
                               color: cc.fg; opacity: nrHover.hovered ? 0 : 0.45
                               Behavior on opacity { NumberAnimation { duration: 120 } } }
                        Text { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                               text: "󰅖"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 * cc.s; color: cc.fg
                               opacity: nrHover.hovered ? (nrClose.containsMouse ? 1 : 0.6) : 0
                               Behavior on opacity { NumberAnimation { duration: 120 } }
                               MouseArea { id: nrClose; anchors.fill: parent; anchors.margins: -6; hoverEnabled: true; enabled: nrHover.hovered
                                           cursorShape: Qt.PointingHandCursor; onClicked: nr.n.dismiss() } }
                    }
                }
                Text { Layout.fillWidth: true; text: nr.n ? nr.n.summary : ""; font.family: "JetBrainsMono Nerd Font"; font.bold: true
                       font.pixelSize: 12 * cc.s; color: cc.fg; elide: Text.ElideRight }
                Text { Layout.fillWidth: true; visible: text !== ""; text: nr.n ? nr.n.body : ""; textFormat: Text.StyledText
                       wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                       font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 * cc.s; color: cc.fg; opacity: 0.8 }
            }
        }
    }

    // ---- the panel ----
    Rectangle {
        id: panel
        anchors.top: parent.top
        anchors.topMargin: cc.slideDist
        anchors.horizontalCenter: parent.horizontalCenter
        width: 420 * cc.s
        height: content.implicitHeight + 28 * cc.s
        Behavior on height { enabled: !cc.clearing; NumberAnimation { duration: 280; easing.type: Easing.OutQuint } }   // grows/shrinks smoothly
        radius: 20 * cc.s
        color: Qt.alpha(cc.tint, cc.tintOpacity)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.08)

        HoverHandler { id: panelHover; enabled: cc.shown }

        opacity: cc.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        transform: Translate {
            y: cc.shown ? 0 : -cc.slideDist
            Behavior on y { NumberAnimation { duration: 280; easing.type: Easing.OutQuint } }
        }

        ColumnLayout {
            id: content
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14 * cc.s
            spacing: 12 * cc.s

            // ===== player =====
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: cc.mediaOn ? 128 * cc.s : 0
                Layout.bottomMargin: cc.mediaOn ? 0 : -12 * cc.s     // fold the gap under it too
                Behavior on Layout.preferredHeight { NumberAnimation { duration: 320; easing.type: Easing.OutQuint } }
                Behavior on Layout.bottomMargin { NumberAnimation { duration: 320; easing.type: Easing.OutQuint } }
                opacity: cc.mediaOn ? 1 : 0
                enabled: cc.mediaOn          // (not "visible": a hidden item drops out of the layout and never grows back)
                Behavior on opacity { NumberAnimation { duration: 220 } }
                radius: 14 * cc.s
                color: Qt.rgba(1, 1, 1, 0.05)
                clip: true

                // soft album-art glow behind the card, made from whichever cover is on screen
                MultiEffect {
                    anchors.fill: parent
                    source: cover.frontImage
                    visible: cover.hasArt
                    blurEnabled: true; blur: 1.0; blurMax: 48
                    opacity: 0.35
                    autoPaddingEnabled: false
                    maskEnabled: true          // keep the glow inside the card's rounded corners
                    maskSource: cardMask
                }
                Rectangle { id: cardMask; anchors.fill: parent; radius: parent.radius; visible: false; layer.enabled: true }

                // click the card (not its buttons) to switch between players
                MouseArea {
                    anchors.fill: parent
                    enabled: cc.players.length > 1
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: cc.nextPlayer()
                }
                // which player this is, when there's more than one
                Row {
                    visible: cc.players.length > 1
                    anchors.bottom: parent.bottom; anchors.right: parent.right
                    anchors.bottomMargin: 10 * cc.s; anchors.rightMargin: 12 * cc.s
                    spacing: 6 * cc.s
                    z: 2
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: cc.player ? (cc.player.identity || "") : ""
                        font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 9.5 * cc.s
                        color: cc.fg; opacity: 0.55
                    }
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3 * cc.s
                        Repeater {
                            model: cc.players.length
                            delegate: Rectangle {
                                required property int index
                                width: (cc.players[index] === cc.player ? 10 : 4) * cc.s; height: 4 * cc.s; radius: 2 * cc.s
                                color: cc.players[index] === cc.player ? cc.accent : Qt.alpha(cc.fg, 0.35)
                                Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                            }
                        }
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 12 * cc.s
                    spacing: 14 * cc.s

                    Item {   // cover (slides with the song)
                        id: cover
                        Layout.preferredWidth: 104 * cc.s
                        Layout.preferredHeight: 104 * cc.s
                        opacity: cc.slideOpacity
                        transform: Translate { x: cc.slideX }

                        // Two slots: the new cover loads into the hidden one and only swaps in
                        // once it's ready, so the slot is never empty (no grey flash).
                        property int front: 0
                        readonly property var frontImage: front === 0 ? imgA : imgB
                        readonly property bool hasArt: frontImage.status === Image.Ready && frontImage.source != ""
                        readonly property string want: cc.shownArt
                        function pick() {
                            const back = front === 0 ? imgB : imgA
                            if (want === "") { imgA.source = ""; imgB.source = ""; return }
                            if (frontImage.source == want && frontImage.status === Image.Ready) return
                            if (back.source != want) back.source = want
                            if (back.status === Image.Ready) front = 1 - front
                        }
                        onWantChanged: pick()
                        Component.onCompleted: pick()

                        Rectangle {   // placeholder, only when there's no art at all
                            anchors.fill: parent; radius: 10 * cc.s; color: Qt.rgba(1, 1, 1, 0.08)
                            visible: !cover.hasArt
                            Text { anchors.centerIn: parent; text: "󰝚"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 34 * cc.s; color: cc.fg; opacity: 0.5 }
                        }
                        Image {
                            id: imgA
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            visible: cover.front === 0 && status === Image.Ready
                            onStatusChanged: if (status === Image.Ready && cover.front !== 0 && source == cover.want) cover.front = 0
                            layer.enabled: true
                            layer.effect: MultiEffect { maskEnabled: true; maskSource: artMask }
                        }
                        Image {
                            id: imgB
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            visible: cover.front === 1 && status === Image.Ready
                            onStatusChanged: if (status === Image.Ready && cover.front !== 1 && source == cover.want) cover.front = 1
                            layer.enabled: true
                            layer.effect: MultiEffect { maskEnabled: true; maskSource: artMask }
                        }
                        Rectangle { id: artMask; anchors.fill: parent; radius: 10 * cc.s; visible: false; layer.enabled: true }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 2 * cc.s

                        Text {   // title and artist slide with the cover, a beat behind it
                            Layout.fillWidth: true
                            text: cc.shownTitle
                            font.underline: titleArea.containsMouse
                            // click to open the song or video in its app
                            MouseArea {
                                id: titleArea
                                anchors.left: parent.left
                                width: Math.min(parent.width, parent.contentWidth); height: parent.height
                                enabled: cc.player !== null
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: cc.openPlayer()
                            }
                            font.family: "JetBrainsMono Nerd Font"; font.bold: true; font.pixelSize: 14 * cc.s
                            color: cc.fg; elide: Text.ElideRight
                            opacity: cc.slideOpacity
                            transform: Translate { x: cc.slideX * 0.7 }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: cc.shownArtist
                            font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 * cc.s
                            color: cc.accent; elide: Text.ElideRight
                            opacity: cc.slideOpacity
                            transform: Translate { x: cc.slideX * 0.5 }
                        }
                        Item { Layout.fillHeight: true }

                        // progress
                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 10 * cc.s
                            visible: cc.player !== null && cc.player.length > 0
                            readonly property real frac: cc.player && cc.player.length > 0 ? Math.min(1, cc.player.position / cc.player.length) : 0
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 4 * cc.s; radius: height / 2; color: cc.track }
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * parent.frac; height: 4 * cc.s; radius: height / 2; color: cc.accent }
                            MouseArea {
                                anchors.fill: parent
                                enabled: cc.player !== null && cc.player.canSeek
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: (m) => cc.player.position = (m.x / width) * cc.player.length
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            visible: cc.player !== null && cc.player.length > 0
                            Text { text: cc.fmt(cc.player ? cc.player.position : 0); font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * cc.s; color: cc.fg; opacity: 0.6 }
                            Item { Layout.fillWidth: true }
                            Text { text: cc.fmt(cc.player ? cc.player.length : 0); font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * cc.s; color: cc.fg; opacity: 0.6 }
                        }

                        // controls
                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 10 * cc.s
                            RoundButton { glyph: "󰒮"; size: 30; enabled: cc.player !== null && cc.player.canGoPrevious
                                          onClicked: { cc.slideDir = -1; cc.player.previous() } }
                            RoundButton { glyph: cc.player && cc.player.isPlaying ? "󰏤" : "󰐊"; size: 38; filled: true
                                          enabled: cc.player !== null && cc.player.canTogglePlaying; onClicked: cc.player.togglePlaying() }
                            RoundButton { glyph: "󰒭"; size: 30; enabled: cc.player !== null && cc.player.canGoNext
                                          onClicked: { cc.slideDir = 1; cc.player.next() } }
                        }
                    }
                }
            }

            // ===== sliders =====
            Slider {
                glyph: cc.sinkAudio && (cc.sinkAudio.muted || cc.sinkAudio.volume <= 0.001) ? "󰝟" : "󰕾"
                value: cc.sinkAudio ? Math.min(1, cc.sinkAudio.volume) : 0
                onMoved: (v) => { if (cc.sinkAudio) { cc.sinkAudio.muted = false; cc.sinkAudio.volume = v } }
                onGlyphClicked: if (cc.sinkAudio) cc.sinkAudio.muted = !cc.sinkAudio.muted
            }
            Slider {
                glyph: "󰃠"
                value: cc.brightness
                onMoved: (v) => { cc.brightness = v; Quickshell.execDetached(["brightnessctl", "-q", "set", Math.max(1, Math.round(v * 100)) + "%"]) }
            }

            // ===== toggles =====
            RowLayout {
                Layout.fillWidth: true
                spacing: 8 * cc.s
                Toggle { label: "Wi-Fi"; glyph: "󰖩"; on: cc.wifiOn; onClicked: cc.run("nmcli radio wifi " + (cc.wifiOn ? "off" : "on")) }
                Toggle { label: "Bluetooth"; glyph: "󰂯"; on: cc.btOn; onClicked: cc.run("bluetoothctl power " + (cc.btOn ? "off" : "on")) }
                Toggle { label: "Silent"; glyph: "󰂛"; on: cc.notifs ? cc.notifs.dnd : false; onClicked: if (cc.notifs) cc.notifs.dnd = !cc.notifs.dnd }
            }

            // ===== notifications =====
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4 * cc.s
                visible: cc.notifs !== null
                Text { text: "Notifications"; font.family: "JetBrainsMono Nerd Font"; font.bold: true; font.pixelSize: 13 * cc.s; color: cc.fg }
                Text { text: cc.notifs && cc.notifs.history.length ? cc.notifs.history.length : ""; font.family: "JetBrainsMono Nerd Font"
                       font.pixelSize: 11 * cc.s; color: cc.accent }
                Item { Layout.fillWidth: true }
                Rectangle {
                    visible: cc.notifs && cc.notifs.history.length > 0
                    implicitWidth: clearText.implicitWidth + 20 * cc.s; implicitHeight: 24 * cc.s; radius: height / 2
                    color: clearArea.containsMouse ? cc.accent : Qt.rgba(1, 1, 1, 0.06)
                    Behavior on color { ColorAnimation { duration: 100 } }
                    Text { id: clearText; anchors.centerIn: parent; text: "Clear all"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 * cc.s
                           color: clearArea.containsMouse ? cc.accentInk : cc.fg }
                    MouseArea { id: clearArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: cc.clearAnimated() }
                }
            }
            Text {
                Layout.fillWidth: true
                Layout.bottomMargin: 6 * cc.s
                visible: cc.notifs !== null && cc.notifs.history.length === 0
                horizontalAlignment: Text.AlignHCenter
                text: cc.notifs && cc.notifs.dnd ? "Silent · nothing new" : "Nothing new"
                font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 * cc.s; color: cc.fg; opacity: 0.5
            }
            ListView {
                id: notifList
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(contentHeight, 300 * cc.s)
                visible: cc.notifs !== null && count > 0
                clip: true
                spacing: cc.clearing ? 0 : 6 * cc.s
                Behavior on spacing { NumberAnimation { duration: 280; easing.type: Easing.InOutCubic } }
                boundsBehavior: Flickable.StopAtBounds
                model: ScriptModel { values: cc.notifs ? cc.notifs.history : [] }
                add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 200 } }
                remove: Transition {
                    enabled: !cc.clearing
                    ParallelAnimation {
                        NumberAnimation { property: "x"; to: 60 * cc.s; duration: 200; easing.type: Easing.InCubic }
                        NumberAnimation { property: "opacity"; to: 0; duration: 180 }
                    }
                }
                displaced: Transition { NumberAnimation { property: "y"; duration: 240; easing.type: Easing.OutQuint } }
                delegate: NotifRow { required property var modelData; required property int index; n: modelData; row: index; width: notifList.width }
            }
        }
    }

    // ---------- pieces ----------
    component RoundButton: Rectangle {
        id: rb
        property string glyph: ""
        property real size: 30
        property bool filled: false
        signal clicked()
        Layout.preferredWidth: size * cc.s
        Layout.preferredHeight: size * cc.s
        implicitWidth: size * cc.s
        implicitHeight: size * cc.s
        radius: width / 2
        opacity: enabled ? 1 : 0.4
        color: filled ? cc.accent : (rbArea.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
        Behavior on color { ColorAnimation { duration: 100 } }
        Text { anchors.centerIn: parent; text: rb.glyph; font.family: "JetBrainsMono Nerd Font"
               font.pixelSize: (rb.filled ? 17 : 15) * cc.s; color: rb.filled ? cc.accentInk : cc.fg }
        MouseArea { id: rbArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: rb.clicked() }
    }

    component Slider: RowLayout {
        id: sl
        property string glyph: ""
        property real value: 0
        signal moved(real v)
        signal glyphClicked()
        Layout.fillWidth: true
        spacing: 10 * cc.s
        Text {
            text: sl.glyph; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16 * cc.s; color: cc.fg
            Layout.preferredWidth: 22 * cc.s; horizontalAlignment: Text.AlignHCenter
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sl.glyphClicked() }
        }
        Item {
            id: trackArea
            Layout.fillWidth: true
            Layout.preferredHeight: 22 * cc.s
            Rectangle { id: tr; anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 8 * cc.s; radius: height / 2; color: cc.track }
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: Math.max(tr.height, parent.width * sl.value); height: tr.height; radius: height / 2; color: cc.accent }
            Rectangle {
                x: Math.max(0, Math.min(parent.width - width, parent.width * sl.value - width / 2))
                anchors.verticalCenter: parent.verticalCenter
                width: 16 * cc.s; height: width; radius: width / 2
                color: cc.fg
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                function set(x) { sl.moved(Math.max(0, Math.min(1, x / width))) }
                onPressed: (m) => set(m.x)
                onPositionChanged: (m) => { if (pressed) set(m.x) }
                onWheel: (w) => sl.moved(Math.max(0, Math.min(1, sl.value + (w.angleDelta.y > 0 ? 0.05 : -0.05))))
            }
        }
        Text {
            text: Math.round(sl.value * 100) + "%"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 * cc.s
            color: cc.fg; opacity: 0.7; Layout.preferredWidth: 36 * cc.s; horizontalAlignment: Text.AlignRight
        }
    }

    component Toggle: Rectangle {
        id: tg
        property string label: ""
        property string glyph: ""
        property bool on: false
        signal clicked()
        Layout.fillWidth: true
        Layout.preferredHeight: 44 * cc.s
        radius: 12 * cc.s
        color: tg.on ? cc.accent : (tgArea.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.05))
        Behavior on color { ColorAnimation { duration: 120 } }
        Row {
            anchors.centerIn: parent
            spacing: 8 * cc.s
            Text { text: tg.glyph; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 15 * cc.s; color: tg.on ? cc.accentInk : cc.fg; anchors.verticalCenter: parent.verticalCenter }
            Text { text: tg.label; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 * cc.s; font.bold: tg.on; color: tg.on ? cc.accentInk : cc.fg; anchors.verticalCenter: parent.verticalCenter }
        }
        MouseArea { id: tgArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tg.clicked() }
    }
}
