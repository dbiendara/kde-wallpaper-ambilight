import QtQuick
import qs.colors

// Icon glyph with graceful fallback when Material Symbols Rounded isn't installed.
Text {
    id: glyph
    property bool filled: false
    property int weight: 500
    property string iconName: ""

    readonly property bool isTerminal: text === "terminal"
    font.family: isTerminal ? "monospace" : "sans-serif"
    font.weight: isTerminal ? Font.Bold : Font.Normal
    color: Colors.on_surface
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    Component.onCompleted: {
        if (text === "terminal") text = ">_";
    }
}
