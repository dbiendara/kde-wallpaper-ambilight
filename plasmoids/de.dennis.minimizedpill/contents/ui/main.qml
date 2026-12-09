import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import org.kde.taskmanager as TaskManager

PlasmoidItem {
    id: root

    preferredRepresentation: fullRepresentation
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground

    TaskManager.VirtualDesktopInfo {
        id: virtualDesktopInfo
        onCurrentDesktopChanged: root.refreshWindows()
    }

    TaskManager.TasksModel {
        id: tasksModel
        virtualDesktop: virtualDesktopInfo.currentDesktop
        filterByScreen: false
        filterByVirtualDesktop: true
        filterByActivity: true
        filterMinimized: false
        groupMode: TaskManager.TasksModel.GroupDisabled
    }

    property var windowItems: []
    readonly property bool hasWindows: windowItems.length > 0

    function refreshWindows() {
        var list = [];
        for (var i = 0; i < tasksModel.count; i++) {
            var idx = tasksModel.index(i, 0);
            if (tasksModel.data(idx, TaskManager.AbstractTasksModel.IsWindow)) {
                var title = tasksModel.data(idx, Qt.DisplayRole) || tasksModel.data(idx, TaskManager.AbstractTasksModel.AppName) || "Fenster";
                var icon = tasksModel.data(idx, Qt.DecorationRole) || "window";
                var isMin = !!tasksModel.data(idx, TaskManager.AbstractTasksModel.IsMinimized);
                var isAct = !!tasksModel.data(idx, TaskManager.AbstractTasksModel.IsActive);
                list.push({ row: i, title: String(title), icon: icon, minimized: isMin, active: isAct });
            }
        }
        root.windowItems = list;
    }

    Connections {
        target: tasksModel
        function onDataChanged() { root.refreshWindows(); }
        function onRowsInserted() { root.refreshWindows(); }
        function onRowsRemoved() { root.refreshWindows(); }
        function onModelReset() { root.refreshWindows(); }
    }

    Component.onCompleted: refreshWindows()

    Plasmoid.status: hasWindows ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
    visible: hasWindows
    Layout.fillHeight: true
    Layout.minimumWidth: hasWindows ? (iconRow.implicitWidth + 16) : 0
    Layout.preferredWidth: hasWindows ? Math.min(iconRow.implicitWidth + 16, 420) : 0
    Layout.maximumWidth: hasWindows ? 420 : 0

    fullRepresentation: Item {
        visible: root.hasWindows
        Layout.fillHeight: true
        Layout.minimumWidth: root.hasWindows ? (iconRow.implicitWidth + 16) : 0
        Layout.preferredWidth: root.hasWindows ? Math.min(iconRow.implicitWidth + 16, 420) : 0

        RowLayout {
            id: iconRow
            anchors.centerIn: parent
            spacing: 6

            Repeater {
                model: root.windowItems

                Item {
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 26

                    Kirigami.Icon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: 2
                        width: 18
                        height: 18
                        source: modelData.icon
                        opacity: modelData.minimized ? (ma.containsMouse ? 0.72 : 0.38) : (modelData.active || ma.containsMouse ? 1.0 : 0.85)
                    }

                    // Aktiv-Indikator (leuchtender Material-You-Akzentstrich unten)
                    Rectangle {
                        visible: modelData.active && !modelData.minimized
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        width: 12
                        height: 2.5
                        radius: 1.5
                        color: Kirigami.Theme.highlightColor
                    }

                    // Minimiert-Kennzeichnung: dezenter kleiner "–"-Badge unten rechts
                    Rectangle {
                        visible: modelData.minimized
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 2
                        width: 9
                        height: 4
                        radius: 2
                        color: Kirigami.Theme.textColor
                        opacity: 0.75
                    }

                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            var idx = tasksModel.index(modelData.row, 0);
                            if (mouse.button === Qt.MiddleButton) {
                                tasksModel.requestClose(idx);
                            } else if (modelData.active && !modelData.minimized) {
                                tasksModel.requestToggleMinimized(idx);
                            } else {
                                tasksModel.requestActivate(idx);
                            }
                        }
                    }

                    PlasmaComponents.ToolTip {
                        visible: ma.containsMouse
                        text: (modelData.minimized ? "[Minimiert] " : "") + modelData.title + "\n(Mittelklick: Schließen)"
                    }
                }
            }
        }
    }
}
