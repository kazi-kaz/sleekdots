// PodsPopup: when the AirPods connect, a card drops down from under the clock (where
// the control center opens) with both buds, the case, and battery rings that fill in,
// like the iPhone pop-up. Reads Pods' live feed (`pods watch`).
// Used from shellbounce5.qml:  PodsPopup { topY: ...; blocked: controlCenter.shown ... }
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: pp

    // ---- set by the bar ----
    property var theme: ({})
    property color tint: "#1a1112"
    property real tintOpacity: 0.75
    property real uiScale: 1.0
    property real topY: 56
    property bool blocked: false        // e.g. the control center is open
    property string podsBin: Quickshell.env("HOME") + "/.local/bin/pods"
    property int stayMs: 5000           // how long it stays when not hovered

    readonly property real s: uiScale
    readonly property real slideDist: 14 * s
    function col(name, fallback) { return (theme && theme[name]) ? theme[name] : fallback }
    readonly property color fg: col("on_background", "#f0dedf")
    readonly property color accent: col("primary", "#ffb3b5")
    readonly property color low: col("error", "#ff8a80")
    readonly property color track: Qt.rgba(1, 1, 1, 0.10)

    // ---- Pods state ----
    property bool seen: false           // ignore whatever is connected when the shell starts
    property bool connected: false
    property string name: ""
    property var left: ({})
    property var right: ({})
    property var podCase: ({})

    function read(line) {
        let d
        try { d = JSON.parse(line) } catch (e) { return }
        const was = connected
        connected = d.connected === true
        name = d.device_name || d.model_name || ""
        left = d.left || {}; right = d.right || {}; podCase = d["case"] || {}
        if (seen && connected && !was) pending = true
        if (!connected) { pending = false; waitBattery.stop(); shown = false }
        // Pods says "connected" a moment before it has the battery levels. Wait for
        // them (up to a few seconds) so the card opens with real numbers.
        if (pending) {
            const ready = left.available === true || right.available === true || podCase.available === true
            if (ready) { pending = false; waitBattery.stop(); settle.restart() }
            else if (!waitBattery.running) waitBattery.start()
        }
        seen = true
    }
    property bool pending: false
    Timer { id: waitBattery; interval: 4000; onTriggered: { pp.pending = false; pp.open() } }
    Timer { id: settle; interval: 350; onTriggered: pp.open() }   // let the other bud and the case report too
    // a shaky connection can drop and come back several times; only pop up once a minute
    property double lastShown: 0
    Process {
        id: watchProc
        command: [pp.podsBin, "watch"]
        running: true
        stdout: SplitParser { onRead: (line) => pp.read(line) }
        onExited: restart.start()
    }
    Timer { id: restart; interval: 3000; onTriggered: watchProc.running = true }

    // ---- open / close ----
    property bool shown: false
    function open(force) {
        if (blocked || !connected && !force) return
        if (!force && Date.now() - lastShown < 60000) return
        lastShown = Date.now()
        shown = true
        intro.restart()
    }
    Timer {
        interval: pp.stayMs
        running: pp.shown && !cardHover.hovered
        onTriggered: pp.shown = false
    }
    onBlockedChanged: if (blocked) shown = false

    // entrance: buds swing in from the sides, the case rises, then the rings fill
    property real budIn: 0
    property real caseIn: 0
    property real ringIn: 0
    SequentialAnimation {
        id: intro
        ScriptAction { script: { pp.budIn = 0; pp.caseIn = 0; pp.ringIn = 0 } }
        PauseAnimation { duration: 120 }
        ParallelAnimation {
            NumberAnimation { target: pp; property: "budIn"; to: 1; duration: 620; easing.type: Easing.OutBack; easing.overshoot: 1.4 }
            SequentialAnimation {
                PauseAnimation { duration: 90 }
                NumberAnimation { target: pp; property: "caseIn"; to: 1; duration: 600; easing.type: Easing.OutBack; easing.overshoot: 1.2 }
            }
            SequentialAnimation {
                PauseAnimation { duration: 330 }
                NumberAnimation { target: pp; property: "ringIn"; to: 1; duration: 900; easing.type: Easing.OutCubic }
            }
        }
    }

    // ---- surface: same spot as the control center, always mapped ----
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-podspopup"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors.top: true
    margins.top: topY - slideDist
    implicitWidth: 420 * s
    implicitHeight: 300 * s
    color: "transparent"
    visible: true

    mask: Region { item: pp.shown ? restArea : noClicks }
    Item { id: noClicks; width: 0; height: 0 }
    Item {
        id: restArea
        anchors.top: parent.top
        anchors.topMargin: pp.slideDist
        anchors.horizontalCenter: parent.horizontalCenter
        width: card.width
        height: card.height
    }
    BackgroundEffect.blurRegion: Region { item: pp.shown ? restArea : noClicks; radius: card.radius }

    // ---- one battery ring ----
    component Ring: Item {
        id: ring
        property var part: ({})
        readonly property bool avail: part.available === true
        property real level: avail ? (part.level || 0) : 0
        Behavior on level { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
        readonly property real shownLevel: level * pp.ringIn
        width: 40 * pp.s; height: width

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: pp.track; strokeWidth: 3.5 * pp.s; fillColor: "transparent"
                PathAngleArc { centerX: ring.width / 2; centerY: ring.height / 2
                               radiusX: ring.width / 2 - 2.5 * pp.s; radiusY: radiusX; startAngle: 0; sweepAngle: 360 }
            }
            ShapePath {
                strokeColor: ring.level <= 20 && !ring.part.charging ? pp.low : pp.accent
                strokeWidth: 3.5 * pp.s; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                PathAngleArc { centerX: ring.width / 2; centerY: ring.height / 2
                               radiusX: ring.width / 2 - 2.5 * pp.s; radiusY: radiusX
                               startAngle: -90; sweepAngle: 3.6 * ring.shownLevel }
            }
        }
        Text {
            anchors.centerIn: parent
            text: ring.avail ? Math.round(ring.shownLevel) + "" : "–"
            font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 * pp.s; font.bold: true
            color: pp.fg
        }
        Text {   // charging bolt, tucked on the ring's top edge
            visible: ring.avail && ring.part.charging === true
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.top
            text: "󱐋"
            font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 * pp.s
            color: pp.accent
            style: Text.Outline; styleColor: Qt.alpha(pp.tint, 0.9)
        }
    }

    // ---- the card ----
    Rectangle {
        id: card
        anchors.top: parent.top
        anchors.topMargin: pp.slideDist
        anchors.horizontalCenter: parent.horizontalCenter
        width: 340 * pp.s
        height: body.implicitHeight + 30 * pp.s
        radius: 26 * pp.s
        color: Qt.alpha(pp.tint, pp.tintOpacity)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.08)

        HoverHandler { id: cardHover; enabled: pp.shown }
        TapHandler { enabled: pp.shown; onTapped: pp.shown = false }

        // drops down and settles with a little spring, from the top edge
        opacity: pp.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: pp.shown ? 200 : 240; easing.type: Easing.OutCubic } }
        transform: [
            Scale {
                origin.x: card.width / 2; origin.y: 0
                xScale: pp.shown ? 1 : 0.86; yScale: xScale
                Behavior on xScale { NumberAnimation { duration: pp.shown ? 560 : 260; easing.type: pp.shown ? Easing.OutBack : Easing.InCubic; easing.overshoot: 1.6 } }
            },
            Translate {
                y: pp.shown ? 0 : -pp.slideDist
                Behavior on y { NumberAnimation { duration: pp.shown ? 520 : 260; easing.type: pp.shown ? Easing.OutQuint : Easing.InCubic } }
            }
        ]

        ColumnLayout {
            id: body
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.topMargin: 16 * pp.s
            spacing: 10 * pp.s

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: pp.name || "AirPods Pro"
                font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 15 * pp.s; font.bold: true
                color: pp.fg
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: -8 * pp.s
                text: "Connected"
                font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 * pp.s
                color: pp.fg; opacity: 0.55
            }

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 4 * pp.s
                spacing: 26 * pp.s

                // the buds, each with its own ring
                Repeater {
                    model: [ { side: "L", right: false }, { side: "R", right: true } ]
                    delegate: ColumnLayout {
                        required property var modelData
                        readonly property var part: modelData.right ? pp.right : pp.left
                        spacing: 8 * pp.s
                        Item {
                            Layout.alignment: Qt.AlignHCenter
                            implicitWidth: 62 * pp.s; implicitHeight: 78 * pp.s
                            Image {
                                anchors.fill: parent
                                source: Qt.resolvedUrl("pods-bud.svg")
                                sourceSize.height: 180
                                fillMode: Image.PreserveAspectFit
                                smooth: true; mipmap: true
                                mirror: modelData.right
                                opacity: (part.available === true ? 1 : 0.35) * Math.min(1, pp.budIn * 1.6)
                                Behavior on opacity { NumberAnimation { duration: 300 } }
                                transform: [
                                    Rotation { origin.x: width / 2; origin.y: height * 0.3
                                               angle: (1 - pp.budIn) * (modelData.right ? 28 : -28) },
                                    Translate { x: (1 - pp.budIn) * (modelData.right ? 40 : -40) * pp.s
                                                y: (1 - pp.budIn) * 10 * pp.s }
                                ]
                            }
                        }
                        Ring { Layout.alignment: Qt.AlignHCenter; part: parent.part }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: -4 * pp.s
                            text: modelData.side
                            font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * pp.s
                            color: pp.fg; opacity: 0.5
                        }
                    }
                }

                ColumnLayout {   // case
                    spacing: 8 * pp.s
                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 96 * pp.s; implicitHeight: 78 * pp.s
                        Image {
                            anchors.fill: parent
                            source: Qt.resolvedUrl("pods-case.svg")
                            sourceSize.width: 260
                            fillMode: Image.PreserveAspectFit
                            smooth: true; mipmap: true
                            opacity: (pp.podCase.available === true ? 1 : 0.35) * Math.min(1, pp.caseIn * 1.6)
                            Behavior on opacity { NumberAnimation { duration: 300 } }
                            transform: Translate { y: (1 - pp.caseIn) * 26 * pp.s }
                        }
                    }
                    Ring { Layout.alignment: Qt.AlignHCenter; part: pp.podCase }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: -4 * pp.s
                        text: "Case"
                        font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 * pp.s
                        color: pp.fg; opacity: 0.5
                    }
                }
            }
        }
    }

    // test without reconnecting:  touch /tmp/pods-popup-test
    property bool testReady: false
    Component.onCompleted: Quickshell.execDetached(["touch", "/tmp/pods-popup-test"])
    Timer { interval: 2000; running: true; onTriggered: pp.testReady = true }
    FileView {
        path: "/tmp/pods-popup-test"
        watchChanges: true
        onFileChanged: if (pp.testReady) pp.open(true)
    }
}
