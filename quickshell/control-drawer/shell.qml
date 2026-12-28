import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    // Drawer-Zustand
    property bool drawerOpen: false
    property bool powerMenuOpen: false
    property string lastActivatedScene: ""

    // System-Status (via control-center-helper.py)
    property string userName: "Dennis Biendara"
    property string userHandle: "dennis@mediapclx"
    property string userAvatar: "/var/lib/AccountsService/icons/dennis"

    property string netIface: "br0"
    property bool netConnected: true
    property string netSubtitle: "Verbunden"

    property bool btPowered: true
    property string btSubtitle: "Aktiv"

    property bool dndActive: false

    property bool nightLightActive: false
    property string nightLightSubtitle: "Aus"

    property bool kdeConnectActive: false
    property string kdeConnectSubtitle: "Kein Gerät"

    property bool goveeEnabled: false

    property string powerProfile: "balanced"

    ListModel {
        id: displaysModel
        ListElement { displayId: "display0"; label: "Samsung LC34G55T (DP-1)"; percent: 50 }
        ListElement { displayId: "display2"; label: "Samsung LF24T35 (DP-2)"; percent: 45 }
    }
    property string draggingDisplayId: ""
    property string pendingDisplayId: ""
    property int pendingDisplayPct: 50

    // Live-Netzwerk-Verlauf (letzte 50 Sekunden, 1 Hz)
    property real netRxBps: 0
    property real netTxBps: 0
    property var netRxHistory: []
    property var netTxHistory: []
    readonly property int netHistoryMax: 50

    // Einheitliches Material-You Glass-OSD
    property bool osdVisible: false
    property string osdMode: "toast" // "toast" oder "desktop"
    property string osdIcon: "✦"
    property string osdTitle: ""
    property string osdSubtitle: ""
    property int desktopCurrent: 1
    property int desktopCount: 4

    // Material-You-Farben (live aus ~/.cache/midikontrol-osd-theme.json)
    property color bgColor: "#eb1b1619"
    property color accentColor: "#f8b6b8"
    property color secondaryColor: "#d9f8b6b8"
    property color borderColor: "#8ca17576"
    property color textColor: "#eee8e8"
    property color mutedTextColor: "#9f8c8d"
    property color dangerColor: "#ff6f79"

    readonly property string homeDir: {
        const home = Quickshell.env("HOME");
        return (home && home.length > 0) ? home : "/home/dennis";
    }

    readonly property string helperPath: homeDir + "/scripts/control-center-helper.py"
    readonly property string themePath: homeDir + "/.cache/midikontrol-osd-theme.json"

    readonly property var sceneList: [
        { key: "1", icon: "☀", name: "Arbeiten", entity: "scene.arbeiten", danger: false },
        { key: "2", icon: "☾", name: "Cozy Tisch", entity: "scene.cozy_schreibtisch", danger: false },
        { key: "3", icon: "◈", name: "Gaming", entity: "scene.gaming", danger: false },
        { key: "4", icon: "○", name: "Tisch aus", entity: "scene.schreibtisch_aus", danger: false },
        { key: "5", icon: "⏻", name: "Alles aus", entity: "scene.alles_aus", danger: true }
    ]

    readonly property var powerProfiles: [
        { id: "power-saver", icon: "◔", label: "Sparen" },
        { id: "balanced", icon: "◑", label: "Balance" },
        { id: "performance", icon: "●", label: "Leistung" }
    ]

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

    Component.onCompleted: {
        // Verlaufs-Arrays mit Nullen vorfüllen für saubere Grafik ab Sekunde 1
        let rxInit = [];
        let txInit = [];
        for (let i = 0; i < root.netHistoryMax; i++) {
            rxInit.push(0);
            txInit.push(0);
        }
        root.netRxHistory = rxInit;
        root.netTxHistory = txInit;
        refreshStatus();
    }

    function formatSpeed(bps) {
        if (!bps || bps < 1024) return Math.round(bps || 0) + " B/s";
        if (bps < 1024 * 1024) return (bps / 1024).toFixed(1) + " KB/s";
        return (bps / (1024 * 1024)).toFixed(2) + " MB/s";
    }

    function parseTheme(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const d = JSON.parse(raw);
            if (d.osd_bg) root.bgColor = d.osd_bg;
            if (d.osd_accent) root.accentColor = d.osd_accent;
            if (d.osd_secondary) root.secondaryColor = d.osd_secondary;
            if (d.osd_border) root.borderColor = d.osd_border;
            if (d.osd_text) root.textColor = d.osd_text;
            if (d.osd_muted_text) root.mutedTextColor = d.osd_muted_text;
            if (d.osd_mute) root.dangerColor = d.osd_mute;
            if (netGraphCanvas) netGraphCanvas.requestPaint();
        } catch (e) {}
    }

    function parseStatus(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const s = JSON.parse(raw);
            if (s.user) {
                if (s.user.name) root.userName = s.user.name;
                if (s.user.handle) root.userHandle = s.user.handle;
                if (s.user.avatar) root.userAvatar = s.user.avatar;
            }
            if (s.network) {
                root.netIface = s.network.iface || "br0";
                root.netConnected = !!s.network.connected;
                root.netSubtitle = s.network.subtitle || (root.netConnected ? "Verbunden" : "Getrennt");
            }
            if (s.bluetooth) {
                root.btPowered = !!s.bluetooth.powered;
                root.btSubtitle = s.bluetooth.subtitle || (root.btPowered ? "Aktiv" : "Aus");
            }
            if (s.dnd) {
                root.dndActive = !!s.dnd.active;
            }
            if (s.nightlight) {
                root.nightLightActive = !!s.nightlight.active;
                root.nightLightSubtitle = s.nightlight.subtitle || (root.nightLightActive ? "Aktiv" : "Aus");
            }
            if (s.kdeconnect) {
                root.kdeConnectActive = !!s.kdeconnect.connected;
                root.kdeConnectSubtitle = s.kdeconnect.subtitle || "Kein Gerät";
            }
            if (Array.isArray(s.displays) && s.displays.length > 0) {
                let sameIds = (displaysModel.count === s.displays.length);
                if (sameIds) {
                    for (let i = 0; i < s.displays.length; i++) {
                        if (displaysModel.get(i).displayId !== s.displays[i].id) {
                            sameIds = false;
                            break;
                        }
                    }
                }
                if (sameIds) {
                    for (let i = 0; i < s.displays.length; i++) {
                        const d = s.displays[i];
                        displaysModel.setProperty(i, "label", d.label);
                        if (root.draggingDisplayId !== d.id) {
                            displaysModel.setProperty(i, "percent", d.percent);
                        }
                    }
                } else {
                    displaysModel.clear();
                    for (let i = 0; i < s.displays.length; i++) {
                        const d = s.displays[i];
                        displaysModel.append({ displayId: d.id, label: d.label, percent: d.percent });
                    }
                }
            }
            if (s.power_profile) {
                root.powerProfile = s.power_profile;
            }
            if (s.govee) {
                root.goveeEnabled = !!s.govee.enabled;
            }
        } catch (e) {}
    }

    function refreshStatus() {
        if (statusProc.running) statusProc.running = false;
        statusProc.running = true;
    }

    function runAction(actionName, arg, refreshDelayMs) {
        if (actionProc.running) actionProc.running = false;
        if (arg !== undefined && arg !== null && String(arg).length > 0) {
            actionProc.command = ["python3", root.helperPath, "action", actionName, String(arg)];
        } else {
            actionProc.command = ["python3", root.helperPath, "action", actionName];
        }
        actionProc.running = true;
        if (refreshDelayMs && refreshDelayMs > 0) {
            delayedRefreshTimer.interval = refreshDelayMs;
            delayedRefreshTimer.restart();
        }
    }

    function applyDisplayBrightness(displayId, pct) {
        const clamped = Math.max(0, Math.min(100, Math.round(pct)));
        for (let i = 0; i < displaysModel.count; i++) {
            if (displaysModel.get(i).displayId === displayId) {
                displaysModel.setProperty(i, "percent", clamped);
                break;
            }
        }
        root.pendingDisplayId = displayId;
        root.pendingDisplayPct = clamped;
        brightnessDebounce.restart();
    }

    function selectPowerProfile(profId, label) {
        root.powerProfile = profId;
        root.runAction("set-power-profile", profId, 350);
        root.showToastOsd("⚡", "Energieprofil: " + label, "CPU-Governor & Frequenz angepasst", 1900);
    }

    function showToastOsd(icon, title, subtitle, timeoutMs) {
        root.osdMode = "toast";
        root.osdIcon = icon || "✦";
        root.osdTitle = title || "";
        root.osdSubtitle = subtitle || "";
        root.osdVisible = true;
        osdHideTimer.interval = (timeoutMs && timeoutMs > 0) ? timeoutMs : 2100;
        osdHideTimer.restart();
    }

    function showDesktopOsd(currentIdx, totalCount) {
        root.osdMode = "desktop";
        root.desktopCurrent = Math.max(1, currentIdx || 1);
        root.desktopCount = Math.max(1, totalCount || 4);
        root.osdIcon = "▣";
        root.osdTitle = "Arbeitsfläche " + root.desktopCurrent;
        root.osdSubtitle = root.desktopCurrent + " von " + root.desktopCount;
        root.osdVisible = true;
        osdHideTimer.interval = 1400;
        osdHideTimer.restart();
    }

    function activateScene(sceneObj) {
        if (!sceneObj || !sceneObj.entity) return;
        root.lastActivatedScene = sceneObj.entity;
        haSceneProc.command = [root.homeDir + "/scripts/ha-service.sh", "scene", "turn_on", sceneObj.entity];
        haSceneProc.running = true;
        root.showToastOsd(sceneObj.icon, sceneObj.name, "Home Assistant Szene aktiviert", 2000);
        sceneHighlightTimer.restart();
    }

    function openDrawer() {
        root.powerMenuOpen = false;
        themeWatcher.reload();
        root.refreshStatus();
        root.drawerOpen = true;
        Qt.callLater(() => {
            drawerScope.forceActiveFocus();
            if (netGraphCanvas) netGraphCanvas.requestPaint();
        });
    }

    function closeDrawer() {
        root.drawerOpen = false;
        root.powerMenuOpen = false;
    }

    function toggleDrawer() {
        if (root.drawerOpen) root.closeDrawer();
        else root.openDrawer();
    }

    Timer {
        id: osdHideTimer
        interval: 2100
        repeat: false
        onTriggered: root.osdVisible = false
    }

    Timer {
        id: sceneHighlightTimer
        interval: 1600
        repeat: false
        onTriggered: root.lastActivatedScene = ""
    }

    Timer {
        id: delayedRefreshTimer
        interval: 350
        repeat: false
        onTriggered: root.refreshStatus()
    }

    Timer {
        id: brightnessDebounce
        interval: 60
        repeat: false
        onTriggered: {
            if (!root.pendingDisplayId) return;
            if (brightnessProc.running) brightnessProc.running = false;
            brightnessProc.command = [
                "python3", root.helperPath, "action",
                "set-display-brightness", root.pendingDisplayId, String(root.pendingDisplayPct)
            ];
            brightnessProc.running = true;
        }
    }

    // Periodisches Status-Refresh solange Drawer geöffnet ist
    Timer {
        interval: 4000
        running: root.drawerOpen
        repeat: true
        onTriggered: root.refreshStatus()
    }

    FileView {
        id: themeWatcher
        path: root.themePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseTheme(text())
    }

    Process {
        id: statusProc
        command: ["python3", root.helperPath, "status"]
        stdout: SplitParser {
            onRead: (line) => root.parseStatus(line)
        }
    }

    Process {
        id: actionProc
        command: ["python3", root.helperPath, "status"]
    }

    Process {
        id: brightnessProc
        command: ["python3", root.helperPath, "status"]
    }

    // Kontinuierlicher 1-Hz Netzwerk-Stream für sofort gefüllten Verlaufsgraph
    Process {
        id: netWatchProc
        running: true
        command: ["python3", root.helperPath, "net-watch"]
        stdout: SplitParser {
            onRead: (line) => {
                try {
                    const d = JSON.parse(line);
                    if (d.iface) root.netIface = d.iface;
                    root.netRxBps = d.rx_bps || 0;
                    root.netTxBps = d.tx_bps || 0;
                    let rx = root.netRxHistory.slice(1);
                    rx.push(root.netRxBps);
                    root.netRxHistory = rx;
                    let tx = root.netTxHistory.slice(1);
                    tx.push(root.netTxBps);
                    root.netTxHistory = tx;
                    if (root.drawerOpen && netGraphCanvas) {
                        netGraphCanvas.requestPaint();
                    }
                } catch (e) {}
            }
        }
    }

    // Home Assistant Szene auslösen
    Process {
        id: haSceneProc
        command: [root.homeDir + "/scripts/ha-service.sh"]
    }

    // Quick-Action Prozesse
    Process {
        id: openPickerProc
        command: [root.homeDir + "/scripts/toggle-wallpaper-picker.sh"]
    }

    Process {
        id: nextWpProc
        command: [root.homeDir + "/scripts/next-wallpaper.sh"]
    }

    Process {
        id: toggleGoveeProc
        command: [root.homeDir + "/scripts/toggle-govee-sync.sh"]
        onExited: root.refreshStatus()
    }

    Process {
        id: toggleScreensaverProc
        command: [root.homeDir + "/scripts/toggle-screensaver.sh"]
    }

    // KWin VirtualDesktopManager Monitor für einheitliches Arbeitsflächen-OSD
    Process {
        id: desktopMonitorProc
        running: true
        command: ["gdbus", "monitor", "--session", "--dest", "org.kde.KWin", "--object-path", "/VirtualDesktopManager"]
        stdout: SplitParser {
            onRead: (line) => {
                if (line.indexOf("currentChanged") !== -1) {
                    queryDesktopProc.running = true;
                }
            }
        }
    }

    Process {
        id: queryDesktopProc
        command: ["sh", "-c", "printf '%s %s\\n' \"$(qdbus6 org.kde.KWin /KWin currentDesktop 2>/dev/null || echo 1)\" \"$(qdbus6 org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager.count 2>/dev/null || echo 4)\""]
        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split(/\s+/);
                if (parts.length >= 2) {
                    const cur = parseInt(parts[0], 10);
                    const cnt = parseInt(parts[1], 10);
                    if (!isNaN(cur) && !isNaN(cnt)) {
                        root.showDesktopOsd(cur, cnt);
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "drawer"
        function toggle() { root.toggleDrawer(); }
        function open() { root.openDrawer(); }
        function close() { root.closeDrawer(); }
    }

    IpcHandler {
        target: "osd"
        function reloadTheme() { themeWatcher.reload(); }
        function show(icon: string, title: string, subtitle: string) {
            root.showToastOsd(icon, title, subtitle, 2200);
        }
        function showDesktop(currentIdx: int, totalCount: int) {
            root.showDesktopOsd(currentIdx, totalCount);
        }
    }

    // Wiederverwendbare Schnell-Toggle-Kachel
    component QuickToggleTile: Rectangle {
        id: tile
        property string iconText: "●"
        property string titleText: ""
        property string subtitleText: ""
        property bool activeState: false
        signal clicked()
        signal rightClicked()

        Layout.fillWidth: true
        Layout.preferredHeight: 54
        radius: 14
        color: tile.activeState
               ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, tileMa.containsMouse ? 0.28 : 0.20)
               : (tileMa.containsMouse ? Qt.rgba(1, 1, 1, 0.11) : Qt.rgba(1, 1, 1, 0.05))
        border.width: tile.activeState || tileMa.containsMouse ? 1.2 : 1
        border.color: tile.activeState
                      ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.72)
                      : (tileMa.containsMouse ? root.borderColor : Qt.rgba(1, 1, 1, 0.09))

        Behavior on color { ColorAnimation { duration: 140 } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 34
                radius: 17
                color: tile.activeState ? root.accentColor : Qt.rgba(1, 1, 1, 0.10)
                Behavior on color { ColorAnimation { duration: 140 } }

                Text {
                    anchors.centerIn: parent
                    text: tile.iconText
                    color: tile.activeState ? "#151316" : root.textColor
                    font.pixelSize: 15
                    font.weight: Font.Bold
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: tile.titleText
                    color: root.textColor
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: tile.subtitleText
                    color: tile.activeState ? root.accentColor : root.mutedTextColor
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
            }
        }

        MouseArea {
            id: tileMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: (mouse) => {
                if (mouse.button === Qt.RightButton) tile.rightClicked();
                else tile.clicked();
            }
        }
    }

    // =========================================================================
    // 1. ALL-IN-ONE CONTROL CENTER (rechter Bildschirmrand)
    // =========================================================================
    PanelWindow {
        id: drawerWindow
        screen: root.primaryScreen
        visible: root.drawerOpen
        color: "transparent"

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-control-drawer"
        WlrLayershell.keyboardFocus: root.drawerOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        // Subtiler Backdrop (Klick außerhalb schließt)
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0.02, 0.02, 0.03, 0.30)
            MouseArea {
                anchors.fill: parent
                onClicked: root.closeDrawer()
            }
        }

        FocusScope {
            id: drawerScope
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: 16
            anchors.topMargin: 52
            width: 416
            height: Math.min(parent.height - 76, drawerCol.implicitHeight + 36)
            focus: true

            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Escape) {
                    if (root.powerMenuOpen) root.powerMenuOpen = false;
                    else root.closeDrawer();
                    event.accepted = true;
                    return;
                }
                if (event.key >= Qt.Key_1 && event.key <= Qt.Key_5) {
                    const idx = event.key - Qt.Key_1;
                    if (idx >= 0 && idx < root.sceneList.length) {
                        root.activateScene(root.sceneList[idx]);
                        event.accepted = true;
                        return;
                    }
                }
                if (event.key === Qt.Key_W) {
                    root.closeDrawer();
                    openPickerProc.running = true;
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_G) {
                    toggleGoveeProc.running = true;
                    event.accepted = true;
                    return;
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: 22
                color: Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.92)
                border.width: 1.5
                border.color: root.borderColor
                clip: true

                MouseArea { anchors.fill: parent }

                // Top Akzentlinie
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 2
                    color: root.accentColor
                    opacity: 0.80
                }

                ColumnLayout {
                    id: drawerCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 18
                    spacing: 12

                    // ── 1. USER-HEADER & POWER-BUTTON ────────────────────────
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        // User-Karte
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 52
                            radius: 15
                            color: Qt.rgba(1, 1, 1, 0.05)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.10)

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 12
                                spacing: 11

                                // Rundes Profilbild
                                Rectangle {
                                    Layout.preferredWidth: 36
                                    Layout.preferredHeight: 36
                                    radius: 18
                                    color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.25)
                                    border.width: 1.5
                                    border.color: root.accentColor
                                    clip: true

                                    Image {
                                        anchors.fill: parent
                                        source: root.userAvatar.length > 0 ? ("file://" + root.userAvatar) : ""
                                        fillMode: Image.PreserveAspectCrop
                                        smooth: true
                                        visible: status === Image.Ready
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "D"
                                        color: root.accentColor
                                        font.pixelSize: 15
                                        font.weight: Font.Bold
                                        visible: root.userAvatar.length === 0
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Text {
                                        text: root.userName
                                        color: root.textColor
                                        font.pixelSize: 14
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: root.userHandle
                                        color: root.mutedTextColor
                                        font.pixelSize: 11
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }

                        // Power-Menü Toggle
                        Rectangle {
                            Layout.preferredWidth: 52
                            Layout.preferredHeight: 52
                            radius: 15
                            color: root.powerMenuOpen
                                   ? Qt.rgba(root.dangerColor.r, root.dangerColor.g, root.dangerColor.b, 0.28)
                                   : (powerBtnMa.containsMouse ? Qt.rgba(root.dangerColor.r, root.dangerColor.g, root.dangerColor.b, 0.18) : Qt.rgba(1, 1, 1, 0.05))
                            border.width: 1.2
                            border.color: root.powerMenuOpen || powerBtnMa.containsMouse ? root.dangerColor : Qt.rgba(1, 1, 1, 0.10)

                            Text {
                                anchors.centerIn: parent
                                text: "⏻"
                                color: root.powerMenuOpen || powerBtnMa.containsMouse ? root.dangerColor : root.textColor
                                font.pixelSize: 20
                            }

                            MouseArea {
                                id: powerBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.powerMenuOpen = !root.powerMenuOpen
                            }
                        }
                    }

                    // Ausklappbares Power-Menü
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        visible: root.powerMenuOpen

                        Repeater {
                            model: [
                                { icon: "🔒", label: "Sperren", cmd: "lock", danger: false },
                                { icon: "☾", label: "Standby", cmd: "suspend", danger: false },
                                { icon: "↻", label: "Neustart", cmd: "reboot", danger: false },
                                { icon: "⏻", label: "Aus", cmd: "shutdown", danger: true }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.preferredHeight: 38
                                radius: 11
                                color: pActMa.containsMouse
                                       ? Qt.rgba((modelData.danger ? root.dangerColor : root.accentColor).r, (modelData.danger ? root.dangerColor : root.accentColor).g, (modelData.danger ? root.dangerColor : root.accentColor).b, 0.26)
                                       : Qt.rgba(1, 1, 1, 0.06)
                                border.width: 1
                                border.color: pActMa.containsMouse ? (modelData.danger ? root.dangerColor : root.accentColor) : Qt.rgba(1, 1, 1, 0.10)

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.icon + " " + modelData.label
                                    color: modelData.danger ? root.dangerColor : root.textColor
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    id: pActMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.closeDrawer();
                                        root.runAction("power", modelData.cmd, 0);
                                    }
                                }
                            }
                        }
                    }

                    // ── 2. SCHNELL-TOGGLES (2×3 GRID, NULL ABGESCHNITTENE TEXTE) ──
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        rowSpacing: 8
                        columnSpacing: 8

                        QuickToggleTile {
                            iconText: "⇄"
                            titleText: "Netzwerk"
                            subtitleText: root.netConnected ? (root.netIface + " · " + root.netSubtitle) : "Getrennt"
                            activeState: root.netConnected
                            onClicked: { root.closeDrawer(); root.runAction("open-network", "", 0); }
                            onRightClicked: { root.closeDrawer(); root.runAction("open-network", "", 0); }
                        }

                        QuickToggleTile {
                            iconText: "ᛒ"
                            titleText: "Bluetooth"
                            subtitleText: root.btSubtitle
                            activeState: root.btPowered
                            onClicked: {
                                root.btPowered = !root.btPowered;
                                root.btSubtitle = root.btPowered ? "Aktiv" : "Aus";
                                root.runAction("toggle-bluetooth", "", 550);
                            }
                            onRightClicked: { root.closeDrawer(); root.runAction("open-bluetooth", "", 0); }
                        }

                        QuickToggleTile {
                            iconText: root.dndActive ? "🔕" : "🔔"
                            titleText: "Nicht stören"
                            subtitleText: root.dndActive ? "Stummgeschaltet" : "Aus"
                            activeState: root.dndActive
                            onClicked: {
                                root.dndActive = !root.dndActive;
                                root.runAction("toggle-dnd", "", 300);
                            }
                        }

                        QuickToggleTile {
                            iconText: "☾"
                            titleText: "Nachtlicht"
                            subtitleText: root.nightLightSubtitle
                            activeState: root.nightLightActive
                            onClicked: {
                                root.nightLightActive = !root.nightLightActive;
                                root.nightLightSubtitle = root.nightLightActive ? "Aktiv" : "Aus";
                                root.runAction("toggle-nightlight", "", 400);
                            }
                        }

                        QuickToggleTile {
                            iconText: "📱"
                            titleText: "KDE Connect"
                            subtitleText: root.kdeConnectSubtitle
                            activeState: root.kdeConnectActive
                            onClicked: { root.closeDrawer(); root.runAction("open-kdeconnect", "", 0); }
                        }

                        QuickToggleTile {
                            iconText: "✦"
                            titleText: "Govee Sync"
                            subtitleText: root.goveeEnabled ? "Ambilight aktiv" : "Manuell"
                            activeState: root.goveeEnabled
                            onClicked: {
                                root.goveeEnabled = !root.goveeEnabled;
                                toggleGoveeProc.running = true;
                            }
                        }
                    }

                    // ── 3. ENERGIEPROFIL-AUSWAHL ─────────────────────────────
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        radius: 14
                        color: Qt.rgba(1, 1, 1, 0.05)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.09)

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 4
                            spacing: 4

                            Repeater {
                                model: root.powerProfiles
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool selected: root.powerProfile === modelData.id

                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 10
                                    color: selected
                                           ? root.accentColor
                                           : (ppMa.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
                                    Behavior on color { ColorAnimation { duration: 140 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.icon + " " + modelData.label
                                        color: selected ? "#151316" : root.textColor
                                        font.pixelSize: 12
                                        font.weight: selected ? Font.Bold : Font.Medium
                                    }

                                    MouseArea {
                                        id: ppMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectPowerProfile(modelData.id, modelData.label)
                                    }
                                }
                            }
                        }
                    }

                    // ── 4. MONITOR-HELLIGKEIT (DP-1 & DP-2 VIA KDE SCREENBRIGHTNESS) ──
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: brightnessCol.implicitHeight + 20
                        radius: 15
                        color: Qt.rgba(1, 1, 1, 0.05)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.09)

                        ColumnLayout {
                            id: brightnessCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 13
                            anchors.rightMargin: 13
                            anchors.topMargin: 10
                            spacing: 10

                            Repeater {
                                model: displaysModel
                                delegate: ColumnLayout {
                                    id: dispRow
                                    required property string displayId
                                    required property string label
                                    required property int percent
                                    required property int index
                                    readonly property bool isDragging: root.draggingDisplayId === displayId

                                    Layout.fillWidth: true
                                    spacing: 5

                                    Rectangle {
                                        visible: dispRow.index > 0
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 1
                                        Layout.bottomMargin: 3
                                        color: Qt.rgba(1, 1, 1, 0.08)
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            Layout.fillWidth: true
                                            text: "☀  " + dispRow.label
                                            color: root.textColor
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            text: dispRow.percent + " %"
                                            color: root.accentColor
                                            font.pixelSize: 12
                                            font.weight: Font.Bold
                                        }
                                    }

                                    // Custom Material-You Pill-Slider
                                    Item {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 20

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width
                                            height: 11
                                            radius: 6
                                            color: Qt.rgba(1, 1, 1, 0.12)

                                            Rectangle {
                                                height: parent.height
                                                width: Math.max(11, parent.width * (dispRow.percent / 100.0))
                                                radius: 6
                                                color: root.accentColor
                                                Behavior on width {
                                                    enabled: !dispRow.isDragging
                                                    NumberAnimation { duration: 100 }
                                                }
                                            }
                                        }

                                        Rectangle {
                                            width: 17
                                            height: 17
                                            radius: 9
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: Math.max(0, Math.min(parent.width - width, (parent.width - width) * (dispRow.percent / 100.0)))
                                            color: "#ffffff"
                                            border.width: 2
                                            border.color: root.accentColor
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onPressed: (mouse) => {
                                                root.draggingDisplayId = dispRow.displayId;
                                                root.applyDisplayBrightness(dispRow.displayId, (mouse.x / width) * 100);
                                            }
                                            onPositionChanged: (mouse) => {
                                                if (pressed) root.applyDisplayBrightness(dispRow.displayId, (mouse.x / width) * 100);
                                            }
                                            onReleased: root.draggingDisplayId = ""
                                            onWheel: (wheel) => {
                                                const delta = wheel.angleDelta.y > 0 ? 5 : -5;
                                                root.applyDisplayBrightness(dispRow.displayId, dispRow.percent + delta);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── 5. LIVE-NETZWERKAUSLASTUNG MIT VERLAUFS-GRAPH ────────
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 108
                        radius: 15
                        color: Qt.rgba(1, 1, 1, 0.05)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.09)

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 13
                            anchors.rightMargin: 13
                            anchors.topMargin: 9
                            anchors.bottomMargin: 9
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Text {
                                    text: "NETZWERK · " + root.netIface.toUpperCase()
                                    color: root.mutedTextColor
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 0.9
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: "↓ " + root.formatSpeed(root.netRxBps)
                                    color: root.accentColor
                                    font.pixelSize: 12
                                    font.weight: Font.Bold
                                }

                                Text {
                                    text: "↑ " + root.formatSpeed(root.netTxBps)
                                    color: root.textColor
                                    opacity: 0.80
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                }
                            }

                            Canvas {
                                id: netGraphCanvas
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                onPaint: {
                                    const ctx = getContext("2d");
                                    ctx.clearRect(0, 0, width, height);

                                    const rx = root.netRxHistory;
                                    const tx = root.netTxHistory;
                                    const n = Math.max(2, rx.length);

                                    // Dynamische Obergrenze (mind. 128 KB/s für ruhige Skala)
                                    let peak = 131072;
                                    for (let i = 0; i < rx.length; i++) {
                                        if (rx[i] > peak) peak = rx[i];
                                        if (tx[i] > peak) peak = tx[i];
                                    }
                                    peak *= 1.15;

                                    // Dezente horizontale Hilfslinien
                                    ctx.strokeStyle = "rgba(255,255,255,0.08)";
                                    ctx.lineWidth = 1;
                                    for (let g = 1; g <= 2; g++) {
                                        const gy = Math.round((height / 3) * g) + 0.5;
                                        ctx.beginPath();
                                        ctx.moveTo(0, gy);
                                        ctx.lineTo(width, gy);
                                        ctx.stroke();
                                    }

                                    const stepX = width / (n - 1);
                                    const padTop = 4;
                                    const usableH = height - padTop - 2;

                                    // Download-Fläche (Akzent-Gradient)
                                    const grad = ctx.createLinearGradient(0, 0, 0, height);
                                    grad.addColorStop(0, Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.42).toString());
                                    grad.addColorStop(1, Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.02).toString());

                                    ctx.beginPath();
                                    ctx.moveTo(0, height);
                                    for (let i = 0; i < rx.length; i++) {
                                        const x = i * stepX;
                                        const y = height - 2 - (Math.min(1, rx[i] / peak) * usableH);
                                        ctx.lineTo(x, y);
                                    }
                                    ctx.lineTo(width, height);
                                    ctx.closePath();
                                    ctx.fillStyle = grad;
                                    ctx.fill();

                                    // Download-Linie
                                    ctx.beginPath();
                                    for (let i = 0; i < rx.length; i++) {
                                        const x = i * stepX;
                                        const y = height - 2 - (Math.min(1, rx[i] / peak) * usableH);
                                        if (i === 0) ctx.moveTo(x, y);
                                        else ctx.lineTo(x, y);
                                    }
                                    ctx.strokeStyle = root.accentColor.toString();
                                    ctx.lineWidth = 2;
                                    ctx.lineJoin = "round";
                                    ctx.stroke();

                                    // Upload-Linie (dezenter, hell)
                                    ctx.beginPath();
                                    for (let i = 0; i < tx.length; i++) {
                                        const x = i * stepX;
                                        const y = height - 2 - (Math.min(1, tx[i] / peak) * usableH);
                                        if (i === 0) ctx.moveTo(x, y);
                                        else ctx.lineTo(x, y);
                                    }
                                    ctx.strokeStyle = Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.52).toString();
                                    ctx.lineWidth = 1.4;
                                    ctx.lineJoin = "round";
                                    ctx.stroke();

                                    // Peak-Label links oben im Graphen
                                    ctx.fillStyle = Qt.rgba(root.mutedTextColor.r, root.mutedTextColor.g, root.mutedTextColor.b, 0.85).toString();
                                    ctx.font = "10px sans-serif";
                                    ctx.fillText("Max " + root.formatSpeed(peak), 2, 11);
                                }
                            }
                        }
                    }

                    // ── 6. HOME ASSISTANT SCHREIBTISCH-SZENEN ────────────────
                    Text {
                        text: "SCHREIBTISCH-SZENEN (TASTEN 1–5)"
                        color: root.accentColor
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.letterSpacing: 1.0
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        rowSpacing: 7
                        columnSpacing: 7

                        Repeater {
                            model: root.sceneList
                            delegate: Rectangle {
                                id: sceneBtn
                                required property var modelData
                                required property int index
                                readonly property bool isJustTriggered: root.lastActivatedScene === modelData.entity
                                readonly property color sAccent: modelData.danger ? root.dangerColor : root.accentColor

                                Layout.fillWidth: true
                                Layout.columnSpan: index === 4 ? 2 : 1
                                Layout.preferredHeight: 40
                                radius: 12
                                color: isJustTriggered
                                       ? Qt.rgba(sAccent.r, sAccent.g, sAccent.b, 0.28)
                                       : (sMa.containsMouse ? Qt.rgba(sAccent.r, sAccent.g, sAccent.b, 0.16) : Qt.rgba(1, 1, 1, 0.05))
                                border.width: isJustTriggered || sMa.containsMouse ? 1.2 : 1
                                border.color: isJustTriggered || sMa.containsMouse ? sAccent : Qt.rgba(1, 1, 1, 0.09)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 11
                                    anchors.rightMargin: 10
                                    spacing: 8

                                    Text {
                                        text: sceneBtn.modelData.icon
                                        color: sceneBtn.sAccent
                                        font.pixelSize: 14
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: sceneBtn.isJustTriggered ? (sceneBtn.modelData.name + " ✓") : sceneBtn.modelData.name
                                        color: sceneBtn.isJustTriggered ? sceneBtn.sAccent : root.textColor
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: sceneBtn.modelData.key
                                        color: root.mutedTextColor
                                        font.pixelSize: 10
                                    }
                                }

                                MouseArea {
                                    id: sMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.activateScene(sceneBtn.modelData)
                                }
                            }
                        }
                    }

                    // ── 7. DESKTOP QUICKBAR ──────────────────────────────────
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            radius: 11
                            color: qa1Ma.containsMouse ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20) : Qt.rgba(1, 1, 1, 0.05)
                            border.width: 1
                            border.color: qa1Ma.containsMouse ? root.accentColor : Qt.rgba(1, 1, 1, 0.09)
                            Text { anchors.centerIn: parent; text: "🖼 Galerie"; color: root.textColor; font.pixelSize: 12; font.weight: Font.Medium }
                            MouseArea {
                                id: qa1Ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: { root.closeDrawer(); openPickerProc.running = true; }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            radius: 11
                            color: qa2Ma.containsMouse ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20) : Qt.rgba(1, 1, 1, 0.05)
                            border.width: 1
                            border.color: qa2Ma.containsMouse ? root.accentColor : Qt.rgba(1, 1, 1, 0.09)
                            Text { anchors.centerIn: parent; text: "🎲 Nächstes"; color: root.textColor; font.pixelSize: 12; font.weight: Font.Medium }
                            MouseArea {
                                id: qa2Ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    nextWpProc.running = true;
                                    root.showToastOsd("🖼", "Nächstes Wallpaper", "Farben & Ambilight werden angepasst…", 2000);
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            radius: 11
                            color: qa3Ma.containsMouse ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20) : Qt.rgba(1, 1, 1, 0.05)
                            border.width: 1
                            border.color: qa3Ma.containsMouse ? root.accentColor : Qt.rgba(1, 1, 1, 0.09)
                            Text { anchors.centerIn: parent; text: "☾ Schoner"; color: root.textColor; font.pixelSize: 12; font.weight: Font.Medium }
                            MouseArea {
                                id: qa3Ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: { root.closeDrawer(); toggleScreensaverProc.running = true; }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 2. EINHEITLICHES MATERIAL-YOU GLASS-OSD (unten mittig, click-through)
    // =========================================================================
    PanelWindow {
        id: glassOsdWindow
        screen: root.primaryScreen
        visible: osdPill.opacity > 0.01
        color: "transparent"

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-glass-osd"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        mask: Region {}

        anchors {
            bottom: true
            left: true
            right: true
        }
        implicitHeight: 120

        Rectangle {
            id: osdPill
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 36

            width: Math.max(240, Math.min(540, osdContentRow.implicitWidth + 36))
            height: 62
            radius: 18
            color: Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.90)
            border.width: 1.5
            border.color: root.borderColor

            opacity: root.osdVisible ? 1.0 : 0.0
            scale: root.osdVisible ? 1.0 : 0.94

            Behavior on opacity { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }

            RowLayout {
                id: osdContentRow
                anchors.centerIn: parent
                spacing: 14

                Rectangle {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    radius: 11
                    color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20)
                    border.width: 1
                    border.color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.45)

                    Text {
                        anchors.centerIn: parent
                        text: root.osdIcon
                        color: root.accentColor
                        font.pixelSize: 16
                    }
                }

                ColumnLayout {
                    spacing: 2

                    Text {
                        text: root.osdTitle
                        color: root.textColor
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }

                    Row {
                        visible: root.osdMode === "desktop"
                        spacing: 6
                        Repeater {
                            model: root.desktopCount
                            Rectangle {
                                required property int index
                                readonly property bool activeDot: (index + 1) === root.desktopCurrent
                                width: activeDot ? 24 : 8
                                height: 7
                                radius: 4
                                color: activeDot ? root.accentColor : Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.26)
                                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            }
                        }
                    }

                    Text {
                        visible: root.osdMode !== "desktop" && root.osdSubtitle.length > 0
                        text: root.osdSubtitle
                        color: root.mutedTextColor
                        font.pixelSize: 11
                    }
                }
            }
        }
    }
}
