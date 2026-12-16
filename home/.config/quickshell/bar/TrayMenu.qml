// TrayMenu: tray right-click menus drawn by the bar itself, in the bar's style
// (same tint colour/opacity, blur behind, hairline border, primary hover).
// Used from shellbounce5.qml:  trayMenu.open(trayItem, x, y)  (x,y = bar-window coords)
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets

PanelWindow {
    id: menu

    // ---- set by the bar ----
    property var anchorWindow
    property var theme: ({})
    property color tint: "#1a1112"
    property real tintOpacity: 0.75
    property real uiScale: 1.0

    // ---- state ----
    property var rootMenu: null
    property var stack: []                      // submenus opened inside this menu
    readonly property var currentMenu: stack.length > 0 ? stack[stack.length - 1] : rootMenu
    property real ax: 0
    property real ay: 0
    property real contentW: 0
    readonly property real s: uiScale

    // The layer stays mapped the whole time (invisible and click-through when
    // closed), so opening never waits on Hyprland creating a new surface.
    property bool shown: false

    property bool animSize: false   // only animate size changes for submenus
    property int tries: 0

    function open(item, x, y) {
        if (shown && rootMenu === item.menu) { close(); return }
        shown = false
        animSize = false
        rootMenu = item.menu
        stack = []
        ax = x; ay = y
        tries = 0
        settle.restart()          // wait for the app to send its entries, then measure
    }
    function close() { shown = false; stack = []; settle.stop(); remeasure.stop() }
    function enter(entry) { animSize = true; stack = stack.concat([entry]); remeasure.restart() }
    function back() { animSize = true; stack = stack.slice(0, -1); remeasure.restart() }

    // widest row of the entries that are on screen right now
    function measure() {
        let w = backRow.visible ? backRow.naturalWidth : 0
        let rows = 0
        for (let i = 0; i < entries.count; i++) {
            const l = entries.itemAt(i)
            if (l && l.item && l.item.naturalWidth !== undefined) { w = Math.max(w, l.item.naturalWidth); rows++ }
        }
        contentW = w
        return rows
    }

    Timer {
        id: settle
        interval: 60
        onTriggered: {
            // entries arrive from the app over D-Bus; give them a little longer if none yet
            if (menu.measure() === 0 && ++menu.tries < 8) { restart(); return }
            menu.shown = true
            keys.forceActiveFocus()
        }
    }
    Timer { id: remeasure; interval: 60; onTriggered: menu.measure() }

    function col(name, fallback) { return (theme && theme[name]) ? theme[name] : fallback }
    readonly property color fg: col("on_background", "#f0dedf")
    readonly property color accent: col("primary", "#ffb3b5")
    readonly property color accentInk: col("on_primary", col("background", "#1a1112"))

    // A layer of its own (like the bar) so Hyprland's layer blur rule applies.
    screen: anchorWindow ? anchorWindow.screen : null
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-traymenu"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    // Fixed-size, right-anchored surface: the menu's right edge sits under the
    // tray icon and the surface itself never moves or resizes while animating.
    // Only the rounded panel inside it changes size.
    anchors { top: true; right: true }
    margins.right: Math.max(8, (anchorWindow ? anchorWindow.width : 1920) - ax)
    margins.top: ay - slideDist      // room above the menu for the slide-down
    readonly property real slideDist: 10 * s
    implicitWidth: 520 * s
    implicitHeight: 760 * s
    color: "transparent"
    visible: true
    mask: Region { item: menu.shown ? restArea : noClicks }
    Item { id: noClicks; width: 0; height: 0 }

    // Where the menu ends up after sliding in. It never moves, so blur and
    // clicks always cover the whole panel (bg itself is animated).
    Item {
        id: restArea
        anchors.top: parent.top
        anchors.topMargin: menu.slideDist
        anchors.right: parent.right
        width: bg.width
        height: bg.height
    }

    BackgroundEffect.blurRegion: Region { item: menu.shown ? restArea : noClicks; radius: bg.radius }   // rounded, like the menu

    HyprlandFocusGrab {
        windows: [menu, menu.anchorWindow]
        active: menu.shown
        onCleared: menu.close()
    }

    QsMenuOpener { id: opener; menu: menu.currentMenu }

    Item {
        id: keys
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: menu.stack.length > 0 ? menu.back() : menu.close()
    }

    Rectangle {
        id: bg
        anchors.top: parent.top
        anchors.topMargin: menu.slideDist
        anchors.right: parent.right
        width: Math.max(200 * menu.s, Math.min(menu.contentW + 16 * menu.s, menu.implicitWidth))
        height: Math.min(list.implicitHeight + 12 * menu.s, menu.implicitHeight)
        Behavior on width { enabled: menu.animSize; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: menu.animSize; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        radius: 14 * s
        color: Qt.alpha(menu.tint, menu.tintOpacity)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.08)

        opacity: menu.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        // smooth slide down when opening (and back up when closing)
        transform: Translate {
            y: menu.shown ? 0 : -menu.slideDist
            Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }
        }

        Column {
            id: list
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 6 * s
            spacing: 2 * s

            // "Back" row when inside a submenu
            MenuRow {
                id: backRow
                visible: menu.stack.length > 0
                label: "Back"
                leftGlyph: "\u{F0141}"
                onActivated: menu.back()
            }

            Repeater {
                id: entries
                model: opener.children
                delegate: Loader {
                    required property var modelData
                    width: list.width
                    sourceComponent: modelData.isSeparator ? sepComp : rowComp

                    Component {
                        id: sepComp
                        Item {
                            height: 9 * menu.s
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 16 * menu.s
                                height: 1
                                color: Qt.rgba(1, 1, 1, 0.08)
                            }
                        }
                    }
                    Component {
                        id: rowComp
                        MenuRow {
                            entry: modelData
                            label: modelData.text
                            iconSource: modelData.icon || ""
                            buttonType: modelData.buttonType
                            checked: modelData.checkState === Qt.Checked
                            hasChildren: modelData.hasChildren
                            active: modelData.enabled
                            onActivated: {
                                if (modelData.hasChildren) menu.enter(modelData)
                                else { modelData.triggered(); menu.close() }
                            }
                        }
                    }
                }
            }
        }
    }

    // ---------- one menu row ----------
    component MenuRow: Item {
        id: row
        property var entry: null
        property string label: ""
        property string iconSource: ""
        property string leftGlyph: ""
        property int buttonType: QsMenuButtonType.None
        property bool checked: false
        property bool hasChildren: false
        property bool active: true
        signal activated()

        readonly property bool lit: active && hover.containsMouse
        readonly property real naturalWidth: rowLayout.implicitWidth + 20 * menu.s

        width: parent ? parent.width : 0
        height: 30 * menu.s

        Rectangle {
            anchors.fill: parent
            radius: 9 * menu.s
            color: row.lit ? menu.accent : "transparent"
            Behavior on color { ColorAnimation { duration: 100 } }
        }

        RowLayout {
            id: rowLayout
            anchors.fill: parent
            anchors.leftMargin: 10 * menu.s
            anchors.rightMargin: 10 * menu.s
            spacing: 10 * menu.s

            // indicator: radio / checkbox / icon / glyph / nothing
            Item {
                Layout.preferredWidth: 16 * menu.s
                Layout.preferredHeight: 16 * menu.s
                visible: row.buttonType !== QsMenuButtonType.None || row.iconSource !== "" || row.leftGlyph !== ""

                Rectangle {   // radio
                    visible: row.buttonType === QsMenuButtonType.RadioButton
                    anchors.centerIn: parent
                    width: 14 * menu.s; height: width; radius: width / 2
                    color: "transparent"
                    border.width: 1.5
                    border.color: row.lit ? menu.accentInk : menu.fg
                    Rectangle {
                        anchors.centerIn: parent
                        width: 6 * menu.s; height: width; radius: width / 2
                        visible: row.checked
                        color: row.lit ? menu.accentInk : menu.accent
                    }
                }
                Rectangle {   // checkbox
                    visible: row.buttonType === QsMenuButtonType.CheckBox
                    anchors.centerIn: parent
                    width: 14 * menu.s; height: width; radius: 4 * menu.s
                    color: row.checked ? (row.lit ? menu.accentInk : menu.accent) : "transparent"
                    border.width: row.checked ? 0 : 1.5
                    border.color: row.lit ? menu.accentInk : menu.fg
                    Text {
                        anchors.centerIn: parent
                        visible: row.checked
                        text: "\u{F012C}"
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 11 * menu.s
                        color: row.lit ? menu.accent : menu.accentInk
                    }
                }
                IconImage {   // app-provided icon
                    visible: row.buttonType === QsMenuButtonType.None && row.iconSource !== ""
                    anchors.fill: parent
                    source: row.iconSource
                }
                Text {        // our own glyph (Back)
                    visible: row.leftGlyph !== ""
                    anchors.centerIn: parent
                    text: row.leftGlyph
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 15 * menu.s
                    color: row.lit ? menu.accentInk : menu.fg
                }
            }

            Text {
                Layout.fillWidth: true
                text: row.label
                textFormat: Text.PlainText
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 13 * menu.s
                font.bold: !row.active
                color: row.lit ? menu.accentInk : menu.fg
                opacity: row.active ? 1 : 0.55
                elide: Text.ElideNone
            }

            Text {
                visible: row.hasChildren
                text: "\u{F0142}"
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 15 * menu.s
                color: row.lit ? menu.accentInk : menu.fg
                opacity: 0.8
            }
        }

        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            enabled: row.active
            cursorShape: Qt.PointingHandCursor
            onClicked: row.activated()
        }
    }
}
