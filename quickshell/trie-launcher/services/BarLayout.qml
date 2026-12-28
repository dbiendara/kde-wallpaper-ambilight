pragma Singleton
import QtQuick
import Quickshell

// Room to leave free at the screen edges (e.g. for Noctalia's bar). The launcher
// draws its scene in what's left. Set the edge your bar sits on, in pixels.
Singleton {
    readonly property real reserveLeft: 0
    readonly property real reserveTop: 48
    readonly property real reserveRight: 0
    readonly property real reserveBottom: 0
}
