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

    Layout.fillHeight: true
    Layout.minimumWidth: contentRow.implicitWidth + 20
    Layout.preferredWidth: Math.min(contentRow.implicitWidth + 20, 340)

    TaskManager.TasksModel {
        id: tasksModel
        filterByScreen: false
        filterByVirtualDesktop: true
        filterByActivity: true
        groupMode: TaskManager.TasksModel.GroupDisabled
    }

    property string activeTitle: "Desktop"
    property var activeIcon: "user-desktop"

    function updateActiveWindow() {
        var found = false;
        for (var i = 0; i < tasksModel.count; i++) {
            var idx = tasksModel.index(i, 0);
            if (tasksModel.data(idx, TaskManager.AbstractTasksModel.IsActive)) {
                var appName = tasksModel.data(idx, TaskManager.AbstractTasksModel.AppName);
                var display = tasksModel.data(idx, Qt.DisplayRole);
                var icon = tasksModel.data(idx, Qt.DecorationRole);
                root.activeTitle = (appName && appName.length > 0) ? appName : (display || "Fenster");
                root.activeIcon = icon || "window";
                found = true;
                break;
            }
        }
        if (!found) {
            root.activeTitle = "Desktop";
            root.activeIcon = "user-desktop";
        }
    }

    Connections {
        target: tasksModel
        function onDataChanged() { root.updateActiveWindow(); }
        function onRowsInserted() { root.updateActiveWindow(); }
        function onRowsRemoved() { root.updateActiveWindow(); }
        function onModelReset() { root.updateActiveWindow(); }
    }

    Component.onCompleted: updateActiveWindow()

    fullRepresentation: Item {
        Layout.fillHeight: true
        Layout.minimumWidth: contentRow.implicitWidth + 20
        Layout.preferredWidth: Math.min(contentRow.implicitWidth + 20, 340)

        RowLayout {
            id: contentRow
            anchors.centerIn: parent
            spacing: 7

            Kirigami.Icon {
                source: root.activeIcon
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
                visible: !!source
            }

            PlasmaComponents.Label {
                text: root.activeTitle
                elide: Text.ElideRight
                Layout.maximumWidth: 290
                font.family: "Silkscreen"
                font.pointSize: 10
                font.weight: Font.Normal
                verticalAlignment: Text.AlignVCenter
            }
        }
    }
}
