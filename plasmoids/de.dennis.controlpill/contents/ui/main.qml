import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    preferredRepresentation: fullRepresentation
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground

    Layout.fillHeight: true

    property string voiceState: "off"

    Plasma5Support.DataSource {
        id: executable
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);
        }
        function run(cmd) {
            connectSource(cmd);
        }
    }

    Plasma5Support.DataSource {
        id: voiceStatus
        engine: "executable"
        connectedSources: ["/home/dennis/scripts/agy-voice-ctl.sh status"]
        interval: 800
        onNewData: (sourceName, data) => {
            var out = (data["stdout"] || "").trim();
            if (out === "live" || out === "starting" || out === "muted" || out === "off") {
                root.voiceState = out;
            } else {
                root.voiceState = "off";
            }
        }
    }

    function startVoice() {
        root.voiceState = "starting";
        executable.run("/home/dennis/scripts/agy-voice-ctl.sh start");
    }

    function toggleVoiceWindow() {
        executable.run("/home/dennis/scripts/agy-voice-ctl.sh window");
    }

    function stopVoice() {
        root.voiceState = "off";
        executable.run("/home/dennis/scripts/agy-voice-ctl.sh stop");
    }

    function toggleDrawer() {
        executable.run("/home/dennis/scripts/toggle-control-drawer.sh");
    }

    function toggleWallpaperPicker() {
        executable.run("/home/dennis/scripts/toggle-wallpaper-picker.sh");
    }

    function nextWallpaper() {
        executable.run("/home/dennis/scripts/next-wallpaper.sh");
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: "Wallpaper-Galerie öffnen"
            icon.name: "preferences-desktop-wallpaper"
            onTriggered: root.toggleWallpaperPicker()
        },
        PlasmaCore.Action {
            text: "Nächstes Wallpaper"
            icon.name: "media-playlist-shuffle"
            onTriggered: root.nextWallpaper()
        }
    ]

    fullRepresentation: RowLayout {
        id: pillRoot
        Layout.fillHeight: true
        Layout.minimumWidth: 60 + voicePill.implicitWidth + 2
        Layout.preferredWidth: 60 + voicePill.implicitWidth + 2
        spacing: 2

        PlasmaCore.ToolTipArea {
            id: voicePill
            Layout.fillHeight: true
            Layout.preferredWidth: implicitWidth
            Layout.minimumWidth: implicitWidth
            implicitWidth: root.voiceState !== "off" ? (voiceRow.implicitWidth + 16) : 28
            mainText: root.voiceState === "live"
                      ? "Antigravity Voice (Live)"
                      : (root.voiceState === "starting"
                         ? "Antigravity Voice (Startet…)"
                         : (root.voiceState === "muted" ? "Antigravity Voice (Stumm)" : "Antigravity Voice"))
            subText: root.voiceState === "off"
                     ? "Linksklick: Live-Sprachmodus starten (Meta+Umschalt+A)"
                     : "Linksklick: Textfenster öffnen/schließen · Mittelklick: Sprachmodus beenden"
            icon: "microphone-sensitivity-high"

            // Stylized monochrome Antigravity arch rendered as transparent PNG (avoids Kirigami.Icon isMask box bug)
            Image {
                anchors.centerIn: parent
                visible: root.voiceState === "off"
                width: 17
                height: 17
                source: Qt.resolvedUrl("../icons/antigravity-stylized.png")
                sourceSize.width: 34
                sourceSize.height: 34
                smooth: true
                mipmap: true
                opacity: voiceHover.containsMouse ? 1.0 : 0.88
                scale: voiceHover.containsMouse ? 1.12 : 1.0

                Behavior on opacity { NumberAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            }

            // Expanded status capsule while starting / live / muted
            Rectangle {
                anchors.centerIn: parent
                visible: root.voiceState !== "off"
                width: voiceRow.implicitWidth + 14
                height: 22
                radius: 11
                color: voiceHover.containsMouse
                       ? Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.28)
                       : (root.voiceState === "live"
                          ? Qt.rgba(0.91, 0.30, 0.24, 0.22)
                          : (root.voiceState === "starting"
                             ? Qt.rgba(0.95, 0.65, 0.15, 0.22)
                             : Qt.rgba(0.55, 0.60, 0.62, 0.22)))
                border.width: 1
                border.color: root.voiceState === "live"
                              ? Qt.rgba(0.91, 0.30, 0.24, 0.72)
                              : (root.voiceState === "starting"
                                 ? Qt.rgba(0.95, 0.65, 0.15, 0.65)
                                 : Qt.rgba(0.55, 0.60, 0.62, 0.5))

                Behavior on color { ColorAnimation { duration: 140 } }

                Row {
                    id: voiceRow
                    anchors.centerIn: parent
                    spacing: 5

                    Rectangle {
                        id: voiceDot
                        width: 7
                        height: 7
                        radius: 3.5
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.voiceState === "live"
                               ? "#ff5544"
                               : (root.voiceState === "starting" ? "#f5a623" : "#93a1a1")

                        SequentialAnimation on opacity {
                            running: root.voiceState === "live" || root.voiceState === "starting"
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                        }
                    }

                    PlasmaComponents.Label {
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: Kirigami.Theme.textColor
                        text: root.voiceState === "live"
                              ? "Voice"
                              : (root.voiceState === "starting" ? "Start…" : "Stumm")
                    }
                }
            }

            MouseArea {
                id: voiceHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                onClicked: (mouse) => {
                    if (root.voiceState === "off") {
                        if (mouse.button === Qt.LeftButton) {
                            root.startVoice();
                        }
                    } else if (mouse.button === Qt.MiddleButton) {
                        root.stopVoice();
                    } else {
                        root.toggleVoiceWindow();
                    }
                }
            }
        }

        PlasmaCore.ToolTipArea {
            Layout.fillHeight: true
            Layout.preferredWidth: 28
            Layout.minimumWidth: 28
            mainText: "Control Center"
            subText: "Linksklick: Szenen & Quick-Actions · Mittelklick: Wallpaper-Galerie"
            icon: "configure"

            Kirigami.Icon {
                anchors.centerIn: parent
                width: 17
                height: 17
                source: Qt.resolvedUrl("../icons/wrench.svg")
                isMask: true
                color: hoverArea.containsMouse ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
                scale: hoverArea.containsMouse ? 1.12 : 1.0

                Behavior on color { ColorAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            }

            MouseArea {
                id: hoverArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                onClicked: (mouse) => {
                    if (mouse.button === Qt.MiddleButton) {
                        root.toggleWallpaperPicker();
                    } else {
                        root.toggleDrawer();
                    }
                }
            }
        }
    }
}
