import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import org.kde.plasma.private.mpris as Mpris

PlasmoidItem {
    id: root

    preferredRepresentation: fullRepresentation
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground

    Mpris.Mpris2Model {
        id: mprisModel
    }

    readonly property var player: mprisModel.currentPlayer
    readonly property string trackTitle: player && player.track ? String(player.track) : ""
    readonly property string trackArtist: player && player.artist ? String(player.artist) : ""
    readonly property bool isPlaying: player ? (player.playbackStatus === Mpris.PlaybackStatus.Playing) : false
    readonly property bool hasMedia: !!player && isPlaying && trackTitle.length > 0
    readonly property string displayText: trackArtist.length > 0 ? (trackArtist + " – " + trackTitle) : trackTitle

    Plasmoid.status: hasMedia ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
    visible: hasMedia
    Layout.fillHeight: true
    Layout.minimumWidth: hasMedia ? (contentRow.implicitWidth + 20) : 0
    Layout.preferredWidth: hasMedia ? Math.min(contentRow.implicitWidth + 20, 320) : 0
    Layout.maximumWidth: hasMedia ? 320 : 0

    fullRepresentation: Item {
        visible: root.hasMedia
        Layout.fillHeight: true
        Layout.minimumWidth: root.hasMedia ? (contentRow.implicitWidth + 20) : 0
        Layout.preferredWidth: root.hasMedia ? Math.min(contentRow.implicitWidth + 20, 320) : 0

        RowLayout {
            id: contentRow
            anchors.centerIn: parent
            spacing: 7

            Kirigami.Icon {
                source: root.isPlaying ? "media-playback-start-symbolic" : "media-playback-pause-symbolic"
                Layout.preferredWidth: 15
                Layout.preferredHeight: 15
            }

            PlasmaComponents.Label {
                text: root.displayText
                elide: Text.ElideRight
                Layout.maximumWidth: 270
                font.family: "Silkscreen"
                font.pointSize: 10
                font.weight: Font.Normal
                verticalAlignment: Text.AlignVCenter
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (root.player && root.player.canControl) {
                    root.player.PlayPause();
                }
            }
            onWheel: function(wheel) {
                if (root.player && root.player.canControl) {
                    if (wheel.angleDelta.y > 0) {
                        root.player.Previous();
                    } else if (wheel.angleDelta.y < 0) {
                        root.player.Next();
                    }
                }
            }
        }
    }
}
