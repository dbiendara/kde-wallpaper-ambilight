pragma Singleton
import QtQuick
import Quickshell
import qs.colors

// The original shell has per-theme accents; here the accents come straight from
// the Noctalia palette.
Singleton {
    function accentOf(themeId) { return Qt.color(Colors.primary); }
    function accent2Of(themeId) { return Qt.color(Colors.tertiary); }
}
