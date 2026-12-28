import QtQuick

// Full-width color spectrum bar of every wallpaper's dominant color.
// Hover for a quick thumbnail glimpse; click or drag to scrub.
Item {
    id: ribbon

    property var colors: []
    property var favourites: []
    property real pos: 0
    property int span: 9
    property int activeIndex: -1
    property real u: 1
    property color accent: "#f8b6b8"
    property color ink: "#eee8e8"
    property color surface: "#1b1619"
    property var thumbs: []
    property var names: []

    readonly property int count: colors.length
    readonly property real seg: count > 0 ? width / count : 0
    readonly property bool active: mouse.containsMouse || mouse.pressed

    signal scrub(real index)
    signal settle(int index)

    implicitHeight: 26 * u

    // Spectrum track
    Item {
        id: track
        width: parent.width
        height: (ribbon.active ? 12 : 8) * ribbon.u
        anchors.verticalCenter: parent.verticalCenter

        Behavior on height {
            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }

        Repeater {
            model: ribbon.count

            Rectangle {
                required property int index
                readonly property string c: ribbon.colors[index] ?? ""
                x: index * ribbon.seg
                width: Math.max(0.8, ribbon.seg + 0.6)
                height: track.height
                color: c !== "" ? c : Qt.rgba(ribbon.ink.r, ribbon.ink.g, ribbon.ink.b, 0.16)
                topLeftRadius: index === 0 ? height / 2 : 0
                bottomLeftRadius: topLeftRadius
                topRightRadius: index === ribbon.count - 1 ? height / 2 : 0
                bottomRightRadius: topRightRadius
            }
        }
    }

    // Favorite ticks above the track
    Repeater {
        model: ribbon.favourites

        Rectangle {
            required property int modelData
            x: (modelData + 0.5) * ribbon.seg - width / 2
            y: track.y - 5 * ribbon.u
            width: Math.max(2, Math.min(ribbon.seg - 0.5, 3 * ribbon.u))
            height: 3 * ribbon.u
            radius: width / 2
            color: "#ff7a93"
        }
    }

    // Current desktop wallpaper dot under the track
    Rectangle {
        visible: ribbon.activeIndex >= 0
        x: (ribbon.activeIndex + 0.5) * ribbon.seg - width / 2
        y: track.y + track.height + 3 * ribbon.u
        width: 4.5 * ribbon.u
        height: width
        radius: width / 2
        color: ribbon.ink
    }

    // Bracket around visible fan blades
    Rectangle {
        readonly property real from: Math.max(0, ribbon.pos - ribbon.span)
        readonly property real to: Math.min(ribbon.count, ribbon.pos + ribbon.span + 1)
        visible: ribbon.count > 0
        x: from * ribbon.seg - 3 * ribbon.u
        width: Math.max(6 * ribbon.u, (to - from) * ribbon.seg + 6 * ribbon.u)
        y: track.y - 4 * ribbon.u
        height: track.height + 8 * ribbon.u
        radius: 5 * ribbon.u
        color: "transparent"
        border.width: Math.max(1, 1.3 * ribbon.u)
        border.color: Qt.rgba(ribbon.ink.r, ribbon.ink.g, ribbon.ink.b, 0.55)
    }

    // Active blade cursor
    Rectangle {
        visible: ribbon.count > 0
        x: (ribbon.pos + 0.5) * ribbon.seg - width / 2
        y: track.y - 6 * ribbon.u
        width: Math.max(3.5 * ribbon.u, Math.min(ribbon.seg, 6 * ribbon.u))
        height: track.height + 12 * ribbon.u
        radius: width / 2
        color: ribbon.accent
        border.width: 1
        border.color: Qt.rgba(0, 0, 0, 0.45)
    }

    MouseArea {
        id: mouse
        readonly property int at: ribbon.count > 0 ? Math.max(0, Math.min(ribbon.count - 1, Math.floor(mouseX / ribbon.seg))) : -1

        anchors.fill: parent
        anchors.topMargin: -6 * ribbon.u
        anchors.bottomMargin: -6 * ribbon.u
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        onPressed: (m) => ribbon.scrub(Math.max(0, Math.min(ribbon.count - 1, m.x / ribbon.seg - 0.5)))
        onPositionChanged: (m) => {
            if (pressed)
                ribbon.scrub(Math.max(0, Math.min(ribbon.count - 1, m.x / ribbon.seg - 0.5)));
        }
        onReleased: ribbon.settle(at)
    }

    // Hover thumbnail glimpse
    Rectangle {
        id: glimpse
        readonly property int index: mouse.at
        property string shown: ""

        visible: mouse.containsMouse && !mouse.pressed && index >= 0 && index < ribbon.count
        x: Math.max(0, Math.min(ribbon.width - width, mouse.mouseX - width / 2))
        y: ribbon.height + 10 * ribbon.u
        width: 184 * ribbon.u
        height: glimpseCol.implicitHeight + 12 * ribbon.u
        radius: 12 * ribbon.u
        color: Qt.rgba(ribbon.surface.r, ribbon.surface.g, ribbon.surface.b, 0.94)
        border.width: 1
        border.color: Qt.rgba(ribbon.ink.r, ribbon.ink.g, ribbon.ink.b, 0.18)

        onIndexChanged: glimpseTimer.restart()
        onVisibleChanged: {
            if (visible) glimpseTimer.restart();
        }

        Timer {
            id: glimpseTimer
            interval: 60
            onTriggered: glimpse.shown = (glimpse.index >= 0 && glimpse.index < ribbon.thumbs.length) ? (ribbon.thumbs[glimpse.index] ?? "") : ""
        }

        Column {
            id: glimpseCol
            x: 6 * ribbon.u
            y: 6 * ribbon.u
            width: parent.width - 12 * ribbon.u
            spacing: 5 * ribbon.u

            Rectangle {
                width: parent.width
                height: Math.round(width * 9 / 16)
                radius: 8 * ribbon.u
                clip: true
                color: (glimpse.index >= 0 && ribbon.colors[glimpse.index]) ? ribbon.colors[glimpse.index] : "#222"

                Image {
                    anchors.fill: parent
                    source: glimpse.shown
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(360, 202)
                    asynchronous: true
                    smooth: true
                }
            }

            Text {
                width: parent.width
                text: glimpse.index >= 0 ? (glimpse.index + 1) + "  ·  " + (ribbon.names[glimpse.index] ?? "") : ""
                elide: Text.ElideMiddle
                font.pixelSize: 11 * ribbon.u
                color: ribbon.ink
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }
}
