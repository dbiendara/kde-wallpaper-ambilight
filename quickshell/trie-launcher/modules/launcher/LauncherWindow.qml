pragma ComponentBehavior: Bound
import QtQuick

// The app launcher, trie style only (ported from dhrruvsharma/shell, GPL-3.0).
// Toggled with `qs -c dhr-launcher ipc call launcherWindow toggle`.
// The scene is built for each opening and dropped once it has played out.
Item {
    id: root

    // Up, or on its way out.
    property bool isOpen: false
    // Playing its way out.
    property bool closing: false
    // What's typed (kept so LauncherStage can restore it).
    property string carryQuery: ""
    // Kept for LauncherStage; this port has only one style, so never true.
    property bool restyled: false

    anchors.fill: parent
    enabled: isOpen && !closing

    function toggle() {
        if (isOpen && !closing)
            close();
        else
            open();
    }

    function open() {
        if (isOpen && !closing)
            return;
        if (!isOpen) {
            carryQuery = "";
            restyled = false;
        }
        closing = false;
        isOpen = true;
    }

    function close() {
        if (!isOpen || closing)
            return;
        closing = true;
    }

    // The scene has played out.
    function closed() {
        closing = false;
        isOpen = false;
    }

    Loader {
        anchors.fill: parent
        active: root.isOpen
        focus: true
        sourceComponent: trie
    }

    Component {
        id: trie

        LauncherTrie {
            launcher: root
        }
    }
}
