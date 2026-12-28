import QtQuick

// Draggable circular dial on the screen edge where all radial fan blades converge.
Item {
    id: hub

    property real u: 1
    property real size: 96 * u
    property int number: 1
    property string total: "0"
    property string label: "LOCAL"
    property real spin: 0
    property real aim: 0
    property bool held: false
    property color accent: "#f8b6b8"
    property color ink: "#eee8e8"
    property color muted: "#9f8c8d"
    property color surface: "#1b1619"

    width: size + 28 * u
    height: width

    // Rotating ring of 60 ticks (every 5th major)
    Item {
        anchors.fill: parent
        rotation: hub.spin

        Repeater {
            model: 60

            Rectangle {
                id: tick
                required property int index
                readonly property bool major: index % 5 === 0

                x: hub.width / 2 - width / 2
                y: hub.width / 2 - hub.size / 2 - 4 * hub.u - height
                width: Math.max(1, (major ? 1.8 : 1) * hub.u)
                height: (major ? 8 : 4.5) * hub.u
                antialiasing: true
                color: Qt.rgba(hub.ink.r, hub.ink.g, hub.ink.b, tick.major ? 0.72 : 0.34)
                transform: Rotation {
                    origin.x: tick.width / 2
                    origin.y: hub.width / 2 - tick.y
                    angle: tick.index * 6
                }
            }
        }
    }

    // Dial face
    Rectangle {
        anchors.centerIn: parent
        width: hub.size
        height: width
        radius: width / 2
        color: Qt.rgba(hub.surface.r, hub.surface.g, hub.surface.b, 0.90)
        border.width: Math.max(1.2, (hub.held ? 2.4 : 1.5) * hub.u)
        border.color: Qt.rgba(hub.accent.r, hub.accent.g, hub.accent.b, hub.held ? 0.95 : 0.65)
    }

    // Diamond pointer aimed along the active blade
    Rectangle {
        x: hub.width / 2 - Math.cos(hub.aim) * (hub.size / 2 + 1 * hub.u) - width / 2
        y: hub.height / 2 + Math.sin(hub.aim) * (hub.size / 2 + 1 * hub.u) - height / 2
        width: 10 * hub.u
        height: width
        rotation: 45
        antialiasing: true
        color: hub.accent
    }

    Column {
        anchors.centerIn: parent
        spacing: 1 * hub.u

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: hub.number < 10 ? "0" + hub.number : String(hub.number)
            font.pixelSize: 28 * hub.u
            font.weight: Font.Bold
            color: hub.ink
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: hub.label.toUpperCase()
            font.pixelSize: 7.5 * hub.u
            font.weight: Font.DemiBold
            font.letterSpacing: 0.7 * hub.u
            color: hub.muted
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "/ " + hub.total
            font.pixelSize: 9.5 * hub.u
            font.weight: Font.DemiBold
            color: hub.accent
        }
    }
}
