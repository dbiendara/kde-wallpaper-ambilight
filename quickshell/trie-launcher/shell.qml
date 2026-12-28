//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.colors
import qs.modules.launcher

// Standalone host for the trie launcher on KDE Plasma 6 (Wayland):
//   quickshell -c trie-launcher
//   quickshell ipc -c trie-launcher call launcherWindow toggle
ShellRoot {
    id: root

    readonly property var primaryScreen: {
        const screens = Quickshell.screens;
        if (!screens || screens.length === 0) return null;
        let best = screens[0];
        for (let i = 1; i < screens.length; i++) {
            const s = screens[i];
            if (s && (!best || (s.width > s.height && (best.width <= best.height || s.width > best.width)))) {
                best = s;
            }
        }
        return best;
    }

    PanelWindow {
        id: win
        screen: root.primaryScreen

        // Only exists while the launcher is up (or playing out).
        visible: launcher.isOpen
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore

        WlrLayershell.namespace: "trie-launcher"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: launcher.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        LauncherWindow {
            id: launcher
        }
    }

    IpcHandler {
        target: "launcherWindow"

        function toggle(): void { launcher.toggle(); }
        function open(): void { launcher.open(); }
        function close(): void { launcher.close(); }
    }

    IpcHandler {
        target: "osd"

        function reloadTheme(): void { Colors.reloadTheme(); }
    }
}
