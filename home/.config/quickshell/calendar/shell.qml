import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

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

    property var today: new Date()
    property var selectedDate: new Date()
    property int viewYear: today.getFullYear()
    property int viewMonth: today.getMonth()
    property string agendaText: "Loading..."
    property var todosModel: []

    readonly property var monthNames: ["January","February","March","April","May","June","July","August","September","October","November","December"]
    readonly property var dayNames: ["Su","Mo","Tu","We","Th","Fr","Sa"]

    function pad(n) { return n < 10 ? "0" + n : "" + n }
    function fmtDate(d) { return d.getFullYear() + "-" + pad(d.getMonth()+1) + "-" + pad(d.getDate()) }
    function daysInMonth(y, m) { return new Date(y, m+1, 0).getDate() }
    function firstWeekday(y, m) { return new Date(y, m, 1).getDay() }

    function prevMonth() {
        if (viewMonth === 0) { viewMonth = 11; viewYear -= 1 } else { viewMonth -= 1 }
    }
    function nextMonth() {
        if (viewMonth === 11) { viewMonth = 0; viewYear += 1 } else { viewMonth += 1 }
    }

    function selectDay(day) {
        selectedDate = new Date(viewYear, viewMonth, day)
        refreshAgenda()
    }

    function refreshAgenda() {
        var start = fmtDate(selectedDate)
        var next = new Date(selectedDate)
        next.setDate(next.getDate() + 1)
        var end = fmtDate(next)
        agendaProc.exec(["gcalcli", "--nocolor", "agenda", start, end])
    }

    function refreshTodos() {
        todosProc.exec(["todo", "--porcelain", "list", "--status", "ANY"])
    }

    function addTodo(text) {
        if (text.trim() === "") return
        addTodoProc.exec(["todo", "new", text])
    }

    function completeTodo(id) {
        doneProc.exec(["todo", "done", String(id)])
    }

    function deleteTodo(id) {
        deleteProc.exec(["todo", "delete", String(id), "--yes"])
    }

    Component.onCompleted: {
        refreshAgenda()
        refreshTodos()
    }

    Process {
        id: agendaProc
        stdout: StdioCollector {
            onStreamFinished: agendaText = this.text.trim() === "" ? "No events" : this.text.trim()
        }
    }

    Process {
        id: todosProc
        stdout: StdioCollector {
            onStreamFinished: {
                try { todosModel = JSON.parse(this.text) } catch (e) { todosModel = [] }
            }
        }
    }

    Process {
        id: addTodoProc
        stdout: StdioCollector { onStreamFinished: refreshTodos() }
    }

    Process {
        id: doneProc
        stdout: StdioCollector { onStreamFinished: refreshTodos() }
    }

    Process {
        id: deleteProc
        stdout: StdioCollector { onStreamFinished: refreshTodos() }
    }

    PanelWindow {
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.namespace: "quickshell-calendar"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        Item {
            id: rootItem
            anchors.fill: parent
            focus: true
            Component.onCompleted: forceActiveFocus()
            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Escape) Qt.quit()
            }

            MouseArea {
                anchors.fill: parent
                onClicked: Qt.quit()
            }

            Rectangle {
                id: card
                anchors.centerIn: parent
                width: 400
                height: 640
                radius: 24
                color: colors.background
                opacity: 0.92
            }

            Rectangle {
                anchors.fill: card
                radius: card.radius
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.08)
            }

            MouseArea { anchors.fill: card; onClicked: {} }

            ColumnLayout {
                anchors.fill: card
                anchors.margins: 20
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true

                    Rectangle {
                        width: 28; height: 28; radius: 14
                        color: prevHover.containsMouse ? colors.primary : colors.surface
                        Text { anchors.centerIn: parent; text: "<"; color: colors.on_background; font.family: "JetBrainsMono Nerd Font"; font.bold: true }
                        MouseArea { id: prevHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: prevMonth() }
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: monthNames[viewMonth] + " " + viewYear
                        font.pixelSize: 16
                        font.bold: true
                        font.family: "JetBrainsMono Nerd Font"
                        color: colors.on_background
                    }

                    Rectangle {
                        width: 28; height: 28; radius: 14
                        color: nextHover.containsMouse ? colors.primary : colors.surface
                        Text { anchors.centerIn: parent; text: ">"; color: colors.on_background; font.family: "JetBrainsMono Nerd Font"; font.bold: true }
                        MouseArea { id: nextHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: nextMonth() }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Repeater {
                        model: dayNames
                        delegate: Text {
                            required property string modelData
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData
                            font.pixelSize: 10
                            font.family: "JetBrainsMono Nerd Font"
                            color: colors.secondary
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 7
                    rowSpacing: 4
                    columnSpacing: 4

                    Repeater {
                        model: 42
                        delegate: Rectangle {
                            required property int index
                            property int dayNum: index - firstWeekday(viewYear, viewMonth) + 1
                            property bool valid: dayNum >= 1 && dayNum <= daysInMonth(viewYear, viewMonth)
                            property bool isToday: valid && dayNum === today.getDate() && viewMonth === today.getMonth() && viewYear === today.getFullYear()
                            property bool isSelected: valid && dayNum === selectedDate.getDate() && viewMonth === selectedDate.getMonth() && viewYear === selectedDate.getFullYear()
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 8
                            color: isSelected ? colors.primary : (isToday ? colors.surface : "transparent")
                            visible: valid

                            Text {
                                anchors.centerIn: parent
                                text: parent.valid ? parent.dayNum : ""
                                font.pixelSize: 11
                                font.family: "JetBrainsMono Nerd Font"
                                color: colors.on_background
                            }

                            MouseArea {
                                anchors.fill: parent
                                visible: parent.valid
                                cursorShape: Qt.PointingHandCursor
                                onClicked: selectDay(parent.dayNum)
                            }
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(1,1,1,0.08) }

                Text {
                    text: "Agenda — " + fmtDate(selectedDate)
                    font.pixelSize: 12
                    font.bold: true
                    font.family: "JetBrainsMono Nerd Font"
                    color: colors.primary
                }

                Text {
                    Layout.fillWidth: true
                    text: agendaText
                    wrapMode: Text.WordWrap
                    font.pixelSize: 11
                    font.family: "JetBrainsMono Nerd Font"
                    color: colors.on_background
                }

                Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(1,1,1,0.08) }

                Text {
                    text: "Todos"
                    font.pixelSize: 12
                    font.bold: true
                    font.family: "JetBrainsMono Nerd Font"
                    color: colors.primary
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 4
                    model: todosModel

                    delegate: RowLayout {
                        required property var modelData
                        width: ListView.view.width
                        spacing: 8

                        Rectangle {
                            width: 16; height: 16; radius: 4
                            border.width: 1
                            border.color: colors.secondary
                            color: modelData.completed ? colors.primary : "transparent"

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: completeTodo(modelData.id)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: modelData.summary
                            opacity: modelData.completed ? 0.5 : 1.0
                            font.strikeout: modelData.completed
                            font.pixelSize: 11
                            font.family: "JetBrainsMono Nerd Font"
                            color: colors.on_background
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            width: 18; height: 18; radius: 9
                            color: delHover.containsMouse ? colors.error : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "x"
                                font.pixelSize: 10
                                font.family: "JetBrainsMono Nerd Font"
                                color: colors.on_background
                            }

                            MouseArea {
                                id: delHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: deleteTodo(modelData.id)
                            }
                        }
                    }
                }

                Rectangle {
                    id: inputBox
                    Layout.fillWidth: true
                    height: 34
                    radius: 10
                    color: colors.surface

                    FocusScope {
                        id: inputScope
                        anchors.fill: parent
                        anchors.margins: 8

                        TextInput {
                            id: addInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: colors.on_background
                            font.pixelSize: 11
                            font.family: "JetBrainsMono Nerd Font"
                            clip: true
                            focus: true

                            Text {
                                anchors.fill: parent
                                text: "Add a todo, press Enter..."
                                color: colors.secondary
                                font.pixelSize: 11
                                font.family: "JetBrainsMono Nerd Font"
                                visible: addInput.text.length === 0
                            }

                            Keys.onReturnPressed: {
                                addTodo(addInput.text)
                                addInput.text = ""
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: inputScope.forceActiveFocus()
                    }
                }
            }
        }
    }
}
