pragma Singleton
import QtQuick
import Quickshell
import qs.colors

// Minimal replacement for the original shell's ControlStyle: one plain look.
Singleton {
    readonly property string themeId: ""
    readonly property bool paper: false
    readonly property bool darkScheme: Qt.color(Colors.background).hslLightness < 0.5

    // Fonts: set these to your own if you like.
    readonly property string body: Qt.application.font.family
    readonly property string ui: body
    readonly property string display: body
    readonly property string mono: "monospace"

    readonly property int caps: Font.MixedCase
    readonly property real labelSpacing: 1

    function label(text) { return text; }

    function word(key) {
        const words = {
            launcher: "Applications",
            launcherSearch: "Search apps",
            launcherEmpty: "No apps match"
        };
        return words[key] ?? key;
    }
}
