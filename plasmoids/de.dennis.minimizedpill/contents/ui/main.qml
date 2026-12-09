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

    TaskManager.TasksModel {
        id: tasksModel
        filterByScreen: false
        filterByVirtualDesktop: false
        filterByActivity: true
        filterMinimized: false
        groupMode: TaskManager.TasksModel.GroupDisabled
    }

    property var minimizedItems: []
    readonly property bool hasMinimized: minimizedItems.length > 0

    function refreshMinimized() {
        var list = [];
        for (var i = 0; i < tasksModel.count; i++) {
            var idx = tasksModel.index(i, 0);
            if (tasksModel.data(idx, TaskManager.AbstractTasksModel.IsMinimized)) {
                var title = tasksModel.data(idx, Qt.DisplayRole) || tasksModel.data(idx, TaskManager.AbstractTasksModel.AppName) || "Fenster";
                var icon = tasksModel.data(idx, Qt.DecorationRole) || "window";
                list.push({ row: i, title: String(title), icon: icon });
            }
        }
        root.minimizedItems = list;
    }

    Connections {
        target: tasksModel
        function onDataChanged() { root.refreshMinimized(); }
        function onRowsInserted() { root.refreshMinimized(); }
        function onRowsRemoved() { root.refreshMinimized(); }
        function onModelReset() { root.refreshMinimized(); }
    }

    Component.onCompleted: refreshMinimized()

    Plasmoid.status: hasMinimized ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
    visible: hasMinimized
    Layout.fillHeight: true
    Layout.minimumWidth: hasMinimized ? (iconRow.implicitWidth + 16) : 0
    Layout.preferredWidth: hasMinimized ? (iconRow.implicitWidth + 16) : 0
    Layout.maximumWidth: hasMinimized ? 260 : 0

    fullRepresentation: Item {
        visible: root.hasMinimized
        Layout.fillHeight: true
        Layout.minimumWidth: root.hasMinimized ? (iconRow.implicitWidth + 16) : 0
        Layout.preferredWidth: root.hasMinimized ? (iconRow.implicitWidth + 16) : 0

        RowLayout {
            id: iconRow
            anchors.centerIn: parent
            spacing: 6

            Repeater {
                model: root.minimizedItems

                Item {
                    Layout.preferredWidth: 22
                    Layout.preferredHeight: 22

                    Kirigami.Icon {
                        anchors.centerIn: parent
                        width: 18
                        height: 18
                        source: modelData.icon
                        opacity: ma.containsMouse ? 1.0 : 0.85
                    }

                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            var idx = tasksModel.index(modelData.row, 0);
                            tasksModel.requestActivate(idx);
                        }
                    }

                    PlasmaComponents.ToolTip {
                        visible: ma.containsMouse
                        text: "Wiederherstellen: " + modelData.title
                    }
                }
            }
        }
    }
}
