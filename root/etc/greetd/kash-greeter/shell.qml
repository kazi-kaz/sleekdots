//@ pragma UseQApplication
// kash-greeter: Quickshell login screen for greetd.
// Reads /var/lib/kash-greeter/{wallpaper,colors.json} (kept in sync by greeter-sync).
// Preview without greetd:  qs -p /etc/greetd/kash-greeter   (login is disabled in preview)
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import QtQuick
import QtQuick.Effects

ShellRoot {
    id: shell

    readonly property string dataDir: "/var/lib/kash-greeter"
    readonly property string userName: Quickshell.env("KASH_GREETER_USER") || "kash"
    readonly property string sessionName: Quickshell.env("KASH_GREETER_SESSION_NAME") || "Hyprland"
    readonly property var sessionCmd: (Quickshell.env("KASH_GREETER_SESSION") || "start-hyprland").split(" ")
    readonly property bool preview: !Greetd.available

    // ---------- sessions (from /usr/share/wayland-sessions) ----------
    property var sessions: []
    property int sessionIndex: 0
    readonly property var session: sessions.length > 0 ? sessions[sessionIndex]
        : ({ name: sessionName, exec: sessionCmd.join(" "), desktop: sessionName })

    function cycleSession(step) {
        if (sessions.length < 2) return
        sessionIndex = (sessionIndex + step + sessions.length) % sessions.length
    }
    function pickDefault() {
        if (sessions.length === 0) return
        const last = (lastSession.text() || "").trim()
        let i = sessions.findIndex(x => x.name === last)
        if (i < 0) i = sessions.findIndex(x => x.name === "Hyprland")
        if (i < 0) i = sessions.findIndex(x => x.name.indexOf("Hyprland") === 0)
        sessionIndex = Math.max(0, i)
    }

    Process {
        running: true
        command: ["sh", "-c", "for f in /usr/share/wayland-sessions/*.desktop; do [ -f \"$f\" ] || continue; grep -q '^NoDisplay=true' \"$f\" && continue; n=$(grep -m1 '^Name=' \"$f\" | cut -d= -f2-); e=$(grep -m1 '^Exec=' \"$f\" | cut -d= -f2-); d=$(grep -m1 '^DesktopNames=' \"$f\" | cut -d= -f2- | cut -d';' -f1); printf '%s\\t%s\\t%s\\n' \"$n\" \"$e\" \"${d:-$n}\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const list = []
                for (const line of this.text.split("\n")) {
                    const p = line.split("\t")
                    if (p.length >= 2 && p[0] && p[1]) list.push({ name: p[0], exec: p[1], desktop: p[2] || p[0] })
                }
                shell.sessions = list
                shell.pickDefault()
            }
        }
    }

    // remembers the last session chosen (file is owned by the greeter user)
    FileView {
        id: lastSession
        path: shell.dataDir + "/last-session"
        printErrors: false
        blockWrites: true
        onLoaded: shell.pickDefault()
    }

    FileView { id: colorFile; path: shell.dataDir + "/colors.json"; printErrors: false }
    property var colors: {
        try { return JSON.parse(colorFile.text()) }
        catch (e) { return { background: "#1a1112", primary: "#ffb3b5", on_primary: "#561d22", on_background: "#f0dedf", surface: "#3d3132" } }
    }

    // ---------- login state ----------
    property string status: ""
    readonly property string statusText: status !== "" ? status
        : (preview ? "preview · greetd not running" : session.name + " · enter to log in")
    property bool busy: false
    property bool failed: false

    function submit() {
        if (busy) return
        if (preview) { shake(); return }
        busy = true
        failed = false
        Greetd.createSession(userName)
    }
    function shake() { shakeAnim.restart() }

    Connections {
        target: Greetd
        function onAuthMessage(message, error, responseRequired, echoResponse) {
            if (responseRequired) Greetd.respond(pw.text)
            else if (error) shell.status = message
        }
        function onReadyToLaunch() {
            const s = shell.session
            shell.status = "starting " + s.name + "…"
            try { lastSession.setText(s.name) } catch (e) {}
            Greetd.launch(s.exec.split(" ").filter(x => x.length > 0),
                          ["XDG_SESSION_TYPE=wayland", "XDG_CURRENT_DESKTOP=" + s.desktop, "XDG_SESSION_DESKTOP=" + s.desktop])
        }
        function onAuthFailure(message) {
            shell.busy = false
            shell.failed = true
            pw.text = ""
            shell.status = "wrong password"
            shell.shake()
        }
        function onError(error) {
            shell.busy = false
            shell.status = error
            Greetd.cancelSession()
        }
    }

    FloatingWindow {
        id: win
        color: shell.colors.background
        implicitWidth: 1920
        implicitHeight: 1080

        // ---------- wallpaper ----------
        Image {
            id: wall
            anchors.fill: parent
            source: "file://" + shell.dataDir + "/wallpaper"
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            layer.enabled: true
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: 0.7
                blurMax: 24
                brightness: -0.08
                saturation: -0.15
            }
        }

        component Glass: Rectangle {
            radius: height / 2
            color: Qt.alpha(shell.colors.background, 0.72)
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.08)
        }

        // ---------- clock (bottom-left) ----------
        Column {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 80
            anchors.bottomMargin: 110
            spacing: 6

            Text {
                id: clock
                font.family: "Fira Sans"
                font.weight: Font.Light
                font.pixelSize: 120
                color: shell.colors.on_background
            }
            Text {
                id: dateText
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 18
                font.letterSpacing: 2
                color: shell.colors.primary
            }
            Timer {
                interval: 1000; running: true; repeat: true; triggeredOnStart: true
                onTriggered: {
                    const d = new Date()
                    clock.text = Qt.formatTime(d, "h:mm")
                    dateText.text = Qt.formatDate(d, "ddd · MMM d").toUpperCase()
                }
            }
        }

        // ---------- login pill (bottom-centre) ----------
        Glass {
            id: loginPill
            width: 474
            height: 56
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 120
            border.color: shell.failed ? Qt.rgba(1, 0.4, 0.4, 0.5) : Qt.rgba(1, 1, 1, 0.08)

            transform: Translate { id: shakeX; x: 0 }
            SequentialAnimation {
                id: shakeAnim
                NumberAnimation { target: shakeX; property: "x"; to: -12; duration: 50 }
                NumberAnimation { target: shakeX; property: "x"; to: 10; duration: 60 }
                NumberAnimation { target: shakeX; property: "x"; to: -6; duration: 60 }
                NumberAnimation { target: shakeX; property: "x"; to: 0; duration: 60 }
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 14

                // avatar
                Rectangle {
                    width: 40; height: 40; radius: 20
                    anchors.verticalCenter: parent.verticalCenter
                    color: shell.colors.primary
                    Image {
                        id: face
                        anchors.fill: parent
                        source: "file:///var/lib/AccountsService/icons/" + shell.userName
                        fillMode: Image.PreserveAspectCrop
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect { maskEnabled: true; maskSource: faceMask }
                    }
                    Rectangle { id: faceMask; anchors.fill: parent; radius: 20; visible: false; layer.enabled: true }
                    Text {
                        anchors.centerIn: parent
                        visible: face.status !== Image.Ready
                        text: "\u{F0004}"
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 20
                        color: shell.colors.on_primary || shell.colors.background
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: shell.userName
                    font.family: "JetBrainsMono Nerd Font"
                    font.bold: true
                    font.pixelSize: 15
                    color: shell.colors.on_background
                }

                Rectangle {
                    width: 1; height: 26
                    anchors.verticalCenter: parent.verticalCenter
                    color: Qt.rgba(1, 1, 1, 0.12)
                }

                TextInput {
                    id: pw
                    width: 280
                    anchors.verticalCenter: parent.verticalCenter
                    onTextEdited: { shell.failed = false; if (!shell.busy) shell.status = "" }
                    echoMode: TextInput.Password
                    passwordCharacter: "•"
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 20
                    font.letterSpacing: 4
                    color: shell.colors.on_background
                    selectionColor: shell.colors.primary
                    cursorDelegate: Rectangle {
                        width: 2
                        color: shell.colors.primary
                        visible: pw.activeFocus
                        SequentialAnimation on opacity {
                            loops: Animation.Infinite
                            NumberAnimation { to: 0; duration: 500 }
                            NumberAnimation { to: 1; duration: 500 }
                        }
                    }
                    focus: true
                    enabled: !shell.busy
                    clip: true
                    Keys.onReturnPressed: shell.submit()
                    Keys.onEnterPressed: shell.submit()
                    Keys.onEscapePressed: text = ""
                    Component.onCompleted: forceActiveFocus()
                }

                Rectangle {
                    width: 40; height: 40; radius: 20
                    anchors.verticalCenter: parent.verticalCenter
                    color: goHover.containsMouse ? Qt.lighter(shell.colors.primary, 1.1) : shell.colors.primary
                    opacity: shell.busy ? 0.6 : 1
                    Text {
                        anchors.centerIn: parent
                        text: shell.busy ? "\u{F0450}" : "\u{F0054}"
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 18
                        color: shell.colors.on_primary || shell.colors.background
                    }
                    MouseArea {
                        id: goHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shell.submit()
                    }
                }
            }
        }

        // status line: session name (click to change) · hint, or an error/status message
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: loginPill.bottom
            anchors.topMargin: 14
            spacing: 0

            Text {
                id: sessionLink
                visible: shell.status === ""
                text: shell.session.name
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
                font.letterSpacing: 1
                font.underline: sessionHover.containsMouse && shell.sessions.length > 1
                color: sessionHover.containsMouse && shell.sessions.length > 1 ? shell.colors.primary : shell.colors.on_background
                opacity: sessionHover.containsMouse ? 1 : 0.75
                MouseArea {
                    id: sessionHover
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: shell.sessions.length > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: (mouse) => shell.cycleSession(mouse.button === Qt.RightButton ? -1 : 1)
                }
            }
            Text {
                text: shell.status !== "" ? shell.status
                    : (shell.preview ? "  ·  preview" : "  ·  enter to log in")
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
                font.letterSpacing: 1
                color: shell.failed ? "#ffb4ab" : shell.colors.on_background
                opacity: shell.failed ? 0.9 : 0.6
            }
        }

        // ---------- power pill (bottom-right) ----------
        Glass {
            width: powerRow.implicitWidth + 12
            height: 44
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 40
            anchors.bottomMargin: 36

            Row {
                id: powerRow
                anchors.centerIn: parent
                spacing: 6
                Repeater {
                    model: [
                        { icon: "\u{F0904}", cmd: ["systemctl", "suspend"] },
                        { icon: "\u{F0709}", cmd: ["systemctl", "reboot"] },
                        { icon: "\u{F0425}", cmd: ["systemctl", "poweroff"] }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: 32; height: 32; radius: 16
                        color: ph.containsMouse ? shell.colors.primary : "transparent"
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Text {
                            anchors.centerIn: parent
                            text: modelData.icon
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 16
                            color: ph.containsMouse ? (shell.colors.on_primary || shell.colors.background) : shell.colors.on_background
                        }
                        MouseArea {
                            id: ph
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (!shell.preview) Quickshell.execDetached(modelData.cmd)
                        }
                    }
                }
            }
        }
    }
}
