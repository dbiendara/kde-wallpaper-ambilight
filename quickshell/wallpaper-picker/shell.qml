import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Full-screen Radial Wedge / Fan Wallpaper Picker for KDE Plasma 6 (Wayland).
// Inspired by dhrruvsharma/shell's fan view, integrated with Dennis's Material-You,
// OpenRGB & Govee Ambilight pipeline (next-wallpaper.sh & wallpaper-picker-index.py).
ShellRoot {
    id: root

    property bool open: false
    property bool choosing: false
    property bool autoMode: false
    property int autoTargetIndex: -1
    property var allItems: []
    property var filteredItems: []
    property var favouritesMap: ({})
    property bool onlyFavourites: false
    property string sortMode: "name" // "name" | "color"
    property string searchQuery: ""
    property bool searchOpen: false
    property string currentWallpaper: ""
    property string statusToast: ""

    // Fractional blade position (smoothly animated) & target integer index
    property real pos: 0
    property int currentIndex: 0
    property real fold: 0      // 0..1 fan unfold animation
    property real fanOpen: 0   // 0..1 chosen blade bloom animation
    property real deal: 0      // 0..1 HUD entrance

    Behavior on pos {
        enabled: !root.scrubbing && !fanDrag.active && !autoRollAnim.running
        NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
    }

    onPosChanged: {
        if (autoRollAnim.running && root.filteredItems.length > 0) {
            const idx = Math.max(0, Math.min(root.filteredItems.length - 1, Math.round(root.pos)));
            if (idx !== root.currentIndex) root.currentIndex = idx;
        }
    }

    property bool scrubbing: false

    // Material-You base colors (live from ~/.cache/midikontrol-osd-theme.json)
    property color bgColor: "#1b1619"
    property color accentColor: "#f8b6b8"
    property color secondaryColor: "#d9f8b6b8"
    property color borderColor: "#8ca17576"
    property color textColor: "#eee8e8"
    property color mutedTextColor: "#b4a3a5"
    property color dangerColor: "#ff6f79"

    // Live-tinted accent follows the focused wallpaper's dominant swatch
    readonly property var activeItem: (filteredItems.length > 0 && currentIndex >= 0 && currentIndex < filteredItems.length)
                                      ? filteredItems[currentIndex] : null
    readonly property color liveAccent: {
        if (activeItem && activeItem.swatches && activeItem.swatches.length > 0 && activeItem.swatches[0]) {
            return Qt.color(activeItem.swatches[0]);
        }
        return accentColor;
    }
    property color shownAccent: accentColor
    Behavior on shownAccent { ColorAnimation { duration: 260; easing.type: Easing.OutCubic } }
    onLiveAccentChanged: shownAccent = liveAccent

    readonly property string homeDir: {
        const home = Quickshell.env("HOME");
        return (home && home.length > 0) ? home : "/home/dennis";
    }
    readonly property string themePath: homeDir + "/.cache/midikontrol-osd-theme.json"
    readonly property string indexPath: homeDir + "/.cache/wallpaper-picker-index.json"
    readonly property string currentWpPath: homeDir + "/.cache/current-sync-wallpaper.txt"
    readonly property string favPath: homeDir + "/.cache/wallpaper-picker-favourites.json"
    readonly property string hubPath: homeDir + "/.cache/wallpaper-picker-hub.json"

    // Draggable hub position (fraction of screen width/height)
    property real hubFracX: 1.0
    property real hubFracY: 0.5
    property bool hubDragging: false
    property real hubDragX: 0
    property real hubDragY: 0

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

    // ── Helpers ──────────────────────────────────────────────────────────────

    function hueOf(hex) {
        if (!hex || hex.length < 7) return 999;
        const c = Qt.color(hex);
        const h = c.hslHue;
        return h < 0 ? 999 : h;
    }

    function isFav(path) {
        return !!(path && favouritesMap[path]);
    }

    readonly property int favCount: {
        let n = 0;
        for (let i = 0; i < allItems.length; i++) {
            if (isFav(allItems[i].path)) n++;
        }
        return n;
    }

    readonly property int desktopIndex: {
        if (!currentWallpaper) return -1;
        for (let i = 0; i < filteredItems.length; i++) {
            if (filteredItems[i].path === currentWallpaper) return i;
        }
        return -1;
    }

    readonly property var ribbonColors: filteredItems.map(it => (it.swatches && it.swatches[0]) ? it.swatches[0] : "")
    readonly property var ribbonThumbs: filteredItems.map(it => it.thumb ? "file://" + it.thumb : "")
    readonly property var ribbonNames: filteredItems.map(it => it.name || "")
    readonly property var ribbonFavs: {
        const out = [];
        for (let i = 0; i < filteredItems.length; i++) {
            if (isFav(filteredItems[i].path)) out.push(i);
        }
        return out;
    }

    function parseTheme(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const d = JSON.parse(raw);
            if (d.osd_bg) {
                const b = Qt.color(d.osd_bg);
                root.bgColor = Qt.rgba(b.r, b.g, b.b, 1.0);
            }
            if (d.osd_accent) root.accentColor = d.osd_accent;
            if (d.osd_secondary) root.secondaryColor = d.osd_secondary;
            if (d.osd_border) root.borderColor = d.osd_border;
            if (d.osd_text) root.textColor = d.osd_text;
            if (d.osd_muted_text) root.mutedTextColor = d.osd_muted_text;
            if (d.osd_mute) root.dangerColor = d.osd_mute;
            if (!root.open) root.shownAccent = root.accentColor;
        } catch (e) {}
    }

    function parseIndex(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const arr = JSON.parse(raw);
            if (Array.isArray(arr)) {
                root.allItems = arr;
                root.applyFilter(true);
            }
        } catch (e) {}
    }

    function parseFavs(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const obj = JSON.parse(raw);
            if (obj && typeof obj === "object") root.favouritesMap = obj;
        } catch (e) {}
    }

    function parseHub(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const obj = JSON.parse(raw);
            if (typeof obj.x === "number") root.hubFracX = Math.max(0, Math.min(1, obj.x));
            if (typeof obj.y === "number") root.hubFracY = Math.max(0, Math.min(1, obj.y));
        } catch (e) {}
    }

    function saveFavs() {
        const json = JSON.stringify(root.favouritesMap);
        saveFavsProc.command = ["python3", "-c", "import sys, pathlib; pathlib.Path(sys.argv[1]).write_text(sys.argv[2], encoding='utf-8')", root.favPath, json];
        saveFavsProc.running = true;
    }

    function saveHub() {
        const json = JSON.stringify({ x: root.hubFracX, y: root.hubFracY });
        saveHubProc.command = ["python3", "-c", "import sys, pathlib; pathlib.Path(sys.argv[1]).write_text(sys.argv[2], encoding='utf-8')", root.hubPath, json];
        saveHubProc.running = true;
    }

    function toggleFav() {
        const it = root.activeItem;
        if (!it || !it.path) return;
        const copy = Object.assign({}, root.favouritesMap);
        if (copy[it.path]) {
            delete copy[it.path];
            root.showToast("Aus Favoriten entfernt");
        } else {
            copy[it.path] = true;
            root.showToast("Zu Favoriten hinzugefügt");
        }
        root.favouritesMap = copy;
        root.saveFavs();
        if (root.onlyFavourites) root.applyFilter(false);
    }

    function applyFilter(jumpToCurrent) {
        const q = root.searchQuery.trim().toLowerCase();
        const tokens = q.length > 0 ? q.split(/\s+/) : [];
        let result = [];

        for (let i = 0; i < root.allItems.length; i++) {
            const it = root.allItems[i];
            if (root.onlyFavourites && !root.isFav(it.path)) continue;
            if (tokens.length > 0) {
                const hay = ((it.name || "") + " " + (it.folder || "") + " " + (it.filename || "")).toLowerCase();
                let ok = true;
                for (let t = 0; t < tokens.length; t++) {
                    if (hay.indexOf(tokens[t]) === -1) { ok = false; break; }
                }
                if (!ok) continue;
            }
            result.push(it);
        }

        if (root.sortMode === "color") {
            result.sort((a, b) => {
                const ha = hueOf((a.swatches && a.swatches[0]) ? a.swatches[0] : "");
                const hb = hueOf((b.swatches && b.swatches[0]) ? b.swatches[0] : "");
                if (Math.abs(ha - hb) > 0.001) return ha - hb;
                return (a.name || "").localeCompare(b.name || "");
            });
        } else {
            result.sort((a, b) => (a.name || "").localeCompare(b.name || ""));
        }

        root.filteredItems = result;
        if (result.length === 0) {
            root.currentIndex = 0;
            root.pos = 0;
            return;
        }
        if (jumpToCurrent) {
            root.focusCurrentWallpaper();
        } else {
            root.go(Math.min(root.currentIndex, result.length - 1));
        }
    }

    function focusCurrentWallpaper() {
        if (root.filteredItems.length === 0) return;
        let idx = 0;
        if (root.currentWallpaper.length > 0) {
            for (let i = 0; i < root.filteredItems.length; i++) {
                if (root.filteredItems[i].path === root.currentWallpaper) {
                    idx = i;
                    break;
                }
            }
        }
        root.currentIndex = idx;
        root.scrubbing = true;
        root.pos = idx;
        root.scrubbing = false;
    }

    function go(idx) {
        if (root.filteredItems.length === 0) return;
        const clamped = Math.max(0, Math.min(root.filteredItems.length - 1, idx));
        root.currentIndex = clamped;
        root.pos = clamped;
    }

    function step(delta) {
        root.go(root.currentIndex + delta);
    }

    function jumpRandom() {
        if (root.filteredItems.length <= 1) return;
        let idx = root.currentIndex;
        while (idx === root.currentIndex) {
            idx = Math.floor(Math.random() * root.filteredItems.length);
        }
        root.go(idx);
    }

    function showToast(msg) {
        root.statusToast = msg;
        toastTimer.restart();
    }

    function openPicker() {
        autoRollAnim.stop();
        root.autoMode = false;
        root.choosing = false;
        root.searchQuery = "";
        root.searchOpen = false;
        searchInput.text = "";
        root.fanOpen = 0;
        root.fold = 0;
        root.deal = 0;
        themeWatcher.reload();
        currentWpWatcher.reload();
        favWatcher.reload();
        indexWatcher.reload();
        refreshIndexProc.running = true;
        root.open = true;
        root.applyFilter(true);
        openAnim.restart();
        Qt.callLater(() => {
            root.focusCurrentWallpaper();
            keyScope.forceActiveFocus();
        });
    }

    function autoRandom() {
        if (root.open || root.choosing || root.autoMode) return;
        root.onlyFavourites = false;
        root.searchQuery = "";
        root.searchOpen = false;
        searchInput.text = "";
        themeWatcher.reload();
        currentWpWatcher.reload();
        favWatcher.reload();
        if (root.allItems.length <= 1) {
            indexWatcher.reload();
            return;
        }
        root.applyFilter(false);
        const len = root.filteredItems.length;
        if (len <= 1) return;

        // Aktuelles Wallpaper bestimmen, damit wir sicher ein anderes wählen
        let curIdx = -1;
        if (root.currentWallpaper.length > 0) {
            for (let i = 0; i < len; i++) {
                if (root.filteredItems[i].path === root.currentWallpaper) {
                    curIdx = i;
                    break;
                }
            }
        }

        let targetIdx = curIdx;
        let guard = 0;
        while ((targetIdx === curIdx || targetIdx < 0) && guard < 20) {
            targetIdx = Math.floor(Math.random() * len);
            guard++;
        }

        // Direkt vom aktuellen Wallpaper zum echten Zufallsbild durchscrollen
        const startIdx = (curIdx >= 0) ? curIdx : 0;
        const dist = Math.abs(targetIdx - startIdx);
        autoPosAnim.duration = Math.min(3200, Math.max(2500, 2100 + Math.round(dist * 3)));

        root.autoTargetIndex = targetIdx;
        root.autoMode = true;
        root.choosing = false;
        root.fanOpen = 0;
        root.fold = 0;
        root.deal = 0;
        root.scrubbing = true;
        root.currentIndex = startIdx;
        root.pos = startIdx;
        root.scrubbing = false;
        root.open = true;

        autoPosAnim.from = startIdx;
        autoPosAnim.to = targetIdx;
        autoRollAnim.restart();
    }

    function cancelAuto() {
        if (!root.autoMode) return;
        autoRollAnim.stop();
        bloomAnim.stop();
        root.autoMode = false;
        root.autoTargetIndex = -1;
        root.closePicker();
    }

    function closePicker() {
        if (!root.open) return;
        autoRollAnim.stop();
        root.autoMode = false;
        root.autoTargetIndex = -1;
        root.choosing = false;
        root.searchOpen = false;
        searchInput.focus = false;
        closeAnim.restart();
    }

    function togglePicker() {
        if (root.open) root.closePicker();
        else root.openPicker();
    }

    function applySelected(closeAfter) {
        const it = root.activeItem;
        if (!it || !it.path) return;
        root.currentWallpaper = it.path;
        applyWpProc.command = [root.homeDir + "/scripts/next-wallpaper.sh", it.path];
        applyWpProc.running = true;
        root.showToast("Aktiviert: " + it.name);
        if (closeAfter && !root.choosing) {
            root.choosing = true;
            bloomAnim.restart();
        }
    }

    function rejectSelected() {
        const it = root.activeItem;
        if (!it || !it.path) return;
        const rejectPath = it.path;
        const rejectName = it.name;
        const oldIdx = root.currentIndex;

        root.allItems = root.allItems.filter(x => x.path !== rejectPath);
        root.applyFilter(false);
        if (root.filteredItems.length > 0) {
            root.go(Math.min(oldIdx, root.filteredItems.length - 1));
        }

        rejectWpProc.command = ["python3", root.homeDir + "/scripts/wallpaper-picker-index.py", "--reject", rejectPath];
        rejectWpProc.running = true;
        root.showToast("Aussortiert → _aussortiert/: " + rejectName);

        if (rejectPath === root.currentWallpaper && root.activeItem && root.activeItem.path) {
            root.currentWallpaper = root.activeItem.path;
            applyWpProc.command = [root.homeDir + "/scripts/next-wallpaper.sh", root.activeItem.path];
            applyWpProc.running = true;
        }
    }

    // ── Animations ───────────────────────────────────────────────────────────

    ParallelAnimation {
        id: openAnim
        NumberAnimation { target: root; property: "fold"; to: 1; duration: 480; easing.type: Easing.OutCubic }
        NumberAnimation { target: root; property: "deal"; to: 1; duration: 420; easing.type: Easing.OutCubic }
    }

    ParallelAnimation {
        id: closeAnim
        NumberAnimation { target: root; property: "deal"; to: 0; duration: 180; easing.type: Easing.InCubic }
        NumberAnimation { target: root; property: "fold"; to: 0; duration: 240; easing.type: Easing.InCubic }
        onFinished: {
            root.open = false;
            root.fanOpen = 0;
        }
    }

    SequentialAnimation {
        id: bloomAnim
        NumberAnimation { target: root; property: "fanOpen"; to: 1; duration: 460; easing.type: Easing.InOutCubic }
        onFinished: {
            root.open = false;
            root.choosing = false;
            root.autoMode = false;
            root.autoTargetIndex = -1;
            root.fanOpen = 0;
            root.fold = 0;
            root.deal = 0;
        }
    }

    SequentialAnimation {
        id: autoRollAnim
        ParallelAnimation {
            NumberAnimation { target: root; property: "fold"; to: 1; duration: 480; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "deal"; to: 1; duration: 420; easing.type: Easing.OutCubic }
        }
        NumberAnimation {
            id: autoPosAnim
            target: root
            property: "pos"
            duration: 3000
            // Deluxe Speed-Ramp: weich anfahren, zügig durchziehen, lang & sanft ausrollen
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.35, 0.0, 0.12, 1.0, 1.0, 1.0]
        }
        ScriptAction {
            script: {
                if (root.autoTargetIndex >= 0 && root.autoTargetIndex < root.filteredItems.length) {
                    root.currentIndex = root.autoTargetIndex;
                }
            }
        }
        PauseAnimation { duration: 850 }
        ScriptAction {
            script: {
                if (root.autoMode) root.applySelected(true);
            }
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        repeat: false
        onTriggered: root.statusToast = ""
    }

    // ── Data & IPC ───────────────────────────────────────────────────────────

    FileView {
        id: themeWatcher
        path: root.themePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseTheme(text())
    }

    FileView {
        id: indexWatcher
        path: root.indexPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseIndex(text())
    }

    FileView {
        id: currentWpWatcher
        path: root.currentWpPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.currentWallpaper = (text() || "").trim()
    }

    FileView {
        id: favWatcher
        path: root.favPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseFavs(text())
    }

    FileView {
        id: hubWatcher
        path: root.hubPath
        printErrors: false
        onLoaded: root.parseHub(text())
    }

    Process {
        id: refreshIndexProc
        command: ["python3", root.homeDir + "/scripts/wallpaper-picker-index.py"]
    }

    Process { id: applyWpProc; command: [root.homeDir + "/scripts/next-wallpaper.sh"] }
    Process { id: rejectWpProc; command: ["python3", root.homeDir + "/scripts/wallpaper-picker-index.py"] }
    Process { id: saveFavsProc }
    Process { id: saveHubProc }

    IpcHandler {
        target: "picker"
        function toggle(): void { root.togglePicker(); }
        function open(): void { root.openPicker(); }
        function close(): void { root.closePicker(); }
        function autoRandom(): void { root.autoRandom(); }
        function cancelAuto(): void { root.cancelAuto(); }
        function refresh(): void { refreshIndexProc.running = true; }
    }

    IpcHandler {
        target: "osd"
        function reloadTheme(): void { themeWatcher.reload(); }
    }

    // ── Full-screen Radial Wedge Overlay ─────────────────────────────────────

    PanelWindow {
        id: win
        screen: root.primaryScreen
        visible: root.open
        color: "transparent"

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-wallpaper-picker"
        WlrLayershell.keyboardFocus: (root.open && !root.autoMode) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        readonly property real u: Math.max(0.85, Math.min(1.25, win.height / 1080))
        readonly property int side: 9
        readonly property int slots: side * 2 + 1
        readonly property real hubInset: 66 * u
        readonly property real hubTop: 180 * u
        readonly property real fanMax: 88 * Math.PI / 180
        readonly property real fanRatio: 0.68
        readonly property real fanPitch: 95 * u

        function hubTrack(x, y) {
            const l = hubInset, r = Math.max(l, width - hubInset);
            const t = Math.min(hubTop, height / 2), b = Math.max(t, height - hubInset);
            const pts = [
                Qt.point(l, Math.max(t, Math.min(b, y))),
                Qt.point(r, Math.max(t, Math.min(b, y))),
                Qt.point(Math.max(l, Math.min(r, x)), b)
            ];
            let best = pts[0], bestD = 1e12;
            for (const p of pts) {
                const d = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y);
                if (d < bestD) { best = p; bestD = d; }
            }
            return best;
        }

        readonly property point hubAt: root.hubDragging
            ? hubTrack(root.hubDragX, root.hubDragY)
            : hubTrack(root.hubFracX * width, root.hubFracY * height)
        readonly property real hubX: hubAt.x
        readonly property real hubY: hubAt.y

        function rayLength(a) {
            const dx = -Math.cos(a), dy = Math.sin(a);
            let t = 1e9;
            if (dx < -1e-6) t = Math.min(t, hubX / -dx);
            else if (dx > 1e-6) t = Math.min(t, (width - hubX) / dx);
            if (dy < -1e-6) t = Math.min(t, hubY / -dy);
            else if (dy > 1e-6) t = Math.min(t, (height - hubY) / dy);
            return t;
        }

        readonly property real fanAim: Math.atan2(height / 2 - hubY, hubX - width / 2)
        readonly property real fanFocus: Math.min(0.6 * fanMax, Math.atan(0.55 * Math.min(width, height) / Math.max(1, rayLength(fanAim))))

        function fanAngle(t) {
            const a = Math.abs(t);
            const F = fanFocus, M = fanMax;
            let r = a <= 0.5 ? 2 * F * a : F + (M - F) * (1 - Math.pow(fanRatio, a - 0.5)) / (1 - Math.pow(fanRatio, side));
            r = Math.min(r, M);
            if (root.fanOpen > 0) {
                const Fo = F + (M - F) * root.fanOpen;
                r = a <= 0.5 ? r * Fo / F : Fo + (r - F) * (M - Fo) / (M - F);
            }
            return (t < 0 ? -1 : 1) * r * root.fold;
        }

        // Solid dark backdrop behind blades so seams never flash transparent
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(root.bgColor.r * 0.4, root.bgColor.g * 0.4, root.bgColor.b * 0.4, 0.88 * Math.min(1, root.fold * 2))
        }

        FocusScope {
            id: keyScope
            anchors.fill: parent
            focus: true

            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Escape) {
                    if (root.searchOpen) {
                        root.searchOpen = false;
                        searchInput.text = "";
                        root.searchQuery = "";
                        root.applyFilter(false);
                        keyScope.forceActiveFocus();
                    } else {
                        root.closePicker();
                    }
                    event.accepted = true;
                    return;
                }
                if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                    root.searchOpen = true;
                    Qt.callLater(() => { searchInput.forceActiveFocus(); searchInput.selectAll(); });
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_Slash) {
                    root.searchOpen = true;
                    Qt.callLater(() => searchInput.forceActiveFocus());
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Up || event.key === Qt.Key_Left || (!searchInput.activeFocus && (event.key === Qt.Key_K || event.key === Qt.Key_H))) {
                    root.step(-1);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Down || event.key === Qt.Key_Right || (!searchInput.activeFocus && (event.key === Qt.Key_J || event.key === Qt.Key_L))) {
                    root.step(1);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_PageUp) {
                    root.step(-5);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_PageDown) {
                    root.step(5);
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_Home) {
                    root.go(0);
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_End) {
                    root.go(root.filteredItems.length - 1);
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.applySelected(!(event.modifiers & Qt.ShiftModifier));
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_Space) {
                    root.applySelected(false);
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_F) {
                    root.toggleFav();
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_S) {
                    root.sortMode = (root.sortMode === "name") ? "color" : "name";
                    root.applyFilter(false);
                    event.accepted = true;
                    return;
                }
                if (!searchInput.activeFocus && event.key === Qt.Key_R) {
                    root.jumpRandom();
                    event.accepted = true;
                    return;
                }
                if (event.key === Qt.Key_Delete) {
                    root.rejectSelected();
                    event.accepted = true;
                    return;
                }
            }

            // ── The Radial Wedge Fan ─────────────────────────────────────────
            Item {
                id: fanLayer
                anchors.fill: parent

                DragHandler {
                    id: fanDrag
                    target: null
                    enabled: !root.choosing && !root.hubDragging
                    property real fromPos: 0
                    onActiveChanged: {
                        if (active) {
                            fromPos = root.pos;
                        } else {
                            root.go(Math.round(root.pos - centroid.velocity.y / win.fanPitch * 0.16));
                        }
                    }
                    onTranslationChanged: {
                        if (active) {
                            root.pos = Math.max(-0.4, Math.min(root.filteredItems.length - 0.6, fromPos - translation.y / win.fanPitch));
                        }
                    }
                }

                MouseArea {
                    id: fanMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    property int hoveredIdx: -1

                    function bladeAt(x, y) {
                        let psi = Math.atan2(y - win.hubY, win.hubX - x) - win.fanAim;
                        psi = Math.atan2(Math.sin(psi), Math.cos(psi));
                        for (let i = 0; i < blades.count; i++) {
                            const b = blades.itemAt(i);
                            if (b && b.visible && psi >= b.a0 - win.fanAim && psi < b.a1 - win.fanAim) {
                                return b.idx;
                            }
                        }
                        return -1;
                    }

                    onPositionChanged: (m) => hoveredIdx = bladeAt(m.x, m.y)
                    onExited: hoveredIdx = -1
                    onClicked: (m) => {
                        if (root.autoMode) { root.cancelAuto(); return; }
                        if (root.choosing) return;
                        const idx = bladeAt(m.x, m.y);
                        if (idx === -1) return;
                        if (idx === root.currentIndex) {
                            root.applySelected(false);
                        } else {
                            root.go(idx);
                        }
                    }
                    onDoubleClicked: (m) => {
                        if (root.autoMode) { root.cancelAuto(); return; }
                        if (root.choosing) return;
                        const idx = bladeAt(m.x, m.y);
                        if (idx >= 0) {
                            root.go(idx);
                            root.applySelected(true);
                        }
                    }
                    onWheel: (wheel) => {
                        if (root.autoMode || root.choosing) return;
                        if (wheel.angleDelta.y > 0 || wheel.angleDelta.x > 0) root.step(-1);
                        else if (wheel.angleDelta.y < 0 || wheel.angleDelta.x < 0) root.step(1);
                    }
                }

                // All 19 radial shader blades
                Item {
                    anchors.fill: parent

                    Repeater {
                        id: blades
                        model: win.slots

                        FanWedge {
                            id: blade
                            required property int index

                            readonly property int centerIdx: Math.round(root.pos)
                            // Map slot cleanly to nearest wallpaper index so blades never jump
                            readonly property int offsetFromCenter: index - win.side
                            readonly property int idx: {
                                if (root.filteredItems.length === 0) return -1;
                                const base = Math.floor((root.pos + win.side - index) / win.slots) * win.slots + index;
                                return base >= 0 && base < root.filteredItems.length ? base : (centerIdx + offsetFromCenter);
                            }
                            readonly property bool live: idx >= 0 && idx < root.filteredItems.length
                            readonly property var entry: live ? root.filteredItems[idx] : null
                            readonly property real d: idx - root.pos
                            readonly property real near: Math.max(0, 1 - Math.abs(d))
                            readonly property bool chosenOne: idx === root.currentIndex
                            readonly property bool hovered: fanMouse.hoveredIdx === idx && !root.choosing && near < 0.5
                            readonly property color swatch: (entry && entry.swatches && entry.swatches[0]) ? Qt.color(entry.swatches[0]) : root.bgColor

                            screenW: win.width
                            screenH: win.height
                            hubX: win.hubX
                            hubY: win.hubY
                            a0: win.fanAim + win.fanAngle(d - 0.5)
                            a1: win.fanAim + win.fanAngle(d + 0.5)
                            visible: live && a1 - a0 > 0.0004 && opacity > 0.01
                            z: chosenOne ? 4 : Math.max(0, 3 - Math.abs(d) * 0.2)
                            opacity: Math.min(1, root.fold * 3) * (chosenOne ? 1 : (1 - Math.pow(root.fanOpen, 3)))

                            source: (fullPic.status === Image.Ready && Math.abs(d) <= 1.2) ? fullPic : thumbPic
                            sourceAspect: (fullPic.status === Image.Ready && Math.abs(d) <= 1.2 && fullPic.implicitHeight > 0)
                                          ? (fullPic.implicitWidth / fullPic.implicitHeight)
                                          : (thumbPic.implicitHeight > 0 ? thumbPic.implicitWidth / thumbPic.implicitHeight : 16 / 9)
                            picture: (thumbPic.status === Image.Ready || fullPic.status === Image.Ready) ? 1 : 0
                            solid: 1
                            fill: blade.swatch
                            dim: (1 - near) * 0.42 + (hovered ? -0.18 : 0)
                            shade: 0.28 * (1 - root.fanOpen)
                            edge0: (0.42 + 0.58 * Math.max(near, hovered ? 0.8 : 0)) * (1 - root.fanOpen)
                            edge1: Math.max(near, hovered ? 0.8 : 0) * (1 - root.fanOpen)
                            lineColor: (near > 0.5 || hovered) ? root.shownAccent : Qt.rgba(1, 1, 1, 0.55)
                            lineWidth: (near > 0.5 ? 1.8 : 1.1) * win.u

                            Image {
                                id: thumbPic
                                visible: false
                                asynchronous: true
                                source: (blade.entry && blade.entry.thumb) ? "file://" + blade.entry.thumb : ""
                                sourceSize: Qt.size(360, 202)
                                fillMode: Image.PreserveAspectCrop
                            }

                            Image {
                                id: fullPic
                                visible: false
                                asynchronous: true
                                source: (blade.entry && Math.abs(blade.d) <= 1.5 && blade.entry.path) ? "file://" + blade.entry.path : ""
                                sourceSize: Qt.size(Math.min(2560, win.width), Math.min(1440, win.height))
                                fillMode: Image.PreserveAspectCrop
                            }
                        }
                    }
                }

                // Subtle top & bottom gradient scrims so HUD text stays crisp on any wallpaper
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 180 * win.u
                    opacity: root.deal * (1 - root.fanOpen)
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(0.04, 0.03, 0.05, 0.78) }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 220 * win.u
                    opacity: root.deal * (1 - root.fanOpen)
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 1.0; color: Qt.rgba(0.04, 0.03, 0.05, 0.84) }
                    }
                }

                // ── Draggable Fan Hub Dial ───────────────────────────────────
                FanHub {
                    id: hub
                    u: win.u
                    x: win.hubX - width / 2
                    y: win.hubY - height / 2
                    number: root.filteredItems.length > 0 ? root.currentIndex + 1 : 0
                    total: String(root.filteredItems.length)
                    label: root.onlyFavourites ? "FAV" : "LOCAL"
                    spin: -root.pos * 12
                    aim: win.fanAim
                    held: root.hubDragging
                    accent: root.shownAccent
                    ink: root.textColor
                    muted: root.mutedTextColor
                    surface: root.bgColor
                    opacity: Math.min(1, root.deal * 1.4) * (1 - root.fanOpen)
                    z: 20

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: root.hubDragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        onPressed: (m) => {
                            const p = mapToItem(fanLayer, m.x, m.y);
                            root.hubDragX = p.x;
                            root.hubDragY = p.y;
                            root.hubDragging = true;
                        }
                        onPositionChanged: (m) => {
                            if (!root.hubDragging) return;
                            const p = mapToItem(fanLayer, m.x, m.y);
                            root.hubDragX = p.x;
                            root.hubDragY = p.y;
                        }
                        onReleased: {
                            if (!root.hubDragging) return;
                            const p = win.hubTrack(root.hubDragX, root.hubDragY);
                            root.hubFracX = p.x / Math.max(1, win.width);
                            root.hubFracY = p.y / Math.max(1, win.height);
                            root.hubDragging = false;
                            root.saveHub();
                        }
                        onDoubleClicked: {
                            root.hubFracX = 1.0;
                            root.hubFracY = 0.5;
                            root.saveHub();
                        }
                    }
                }

                // ── Top Header & Spectrum Ribbon ─────────────────────────────
                ColumnLayout {
                    id: topChrome
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.topMargin: 28 * win.u
                    anchors.leftMargin: 36 * win.u
                    anchors.rightMargin: 36 * win.u
                    spacing: 12 * win.u
                    opacity: root.deal * (1 - root.fanOpen)
                    z: 30

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 14 * win.u

                        // Title + Counter
                        ColumnLayout {
                            spacing: 2 * win.u
                            Text {
                                text: "Wallpapers"
                                color: root.textColor
                                font.pixelSize: 24 * win.u
                                font.weight: Font.DemiBold
                            }
                            Text {
                                text: (root.filteredItems.length > 0 ? (root.currentIndex + 1) : 0) + " von " + root.filteredItems.length
                                      + "  •  " + (root.sortMode === "color" ? "nach Farbe" : "nach Name")
                                      + (root.statusToast.length > 0 ? "  •  " + root.statusToast : "")
                                color: root.statusToast.length > 0 ? root.shownAccent : root.mutedTextColor
                                font.pixelSize: 12.5 * win.u
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Center source/filter pills
                        Rectangle {
                            height: 36 * win.u
                            implicitWidth: filterRow.implicitWidth + 10 * win.u
                            radius: 18 * win.u
                            color: Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.72)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.14)

                            Row {
                                id: filterRow
                                anchors.centerIn: parent
                                spacing: 4 * win.u

                                Repeater {
                                    model: [
                                        { id: "all", label: "Alle" },
                                        { id: "fav", label: "Favoriten: " + root.favCount }
                                    ]

                                    Rectangle {
                                        required property var modelData
                                        readonly property bool active: (modelData.id === "fav") === root.onlyFavourites
                                        height: 28 * win.u
                                        width: pillTxt.implicitWidth + 22 * win.u
                                        radius: 14 * win.u
                                        color: active ? root.shownAccent : (pillMa.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
                                        Text {
                                            id: pillTxt
                                            anchors.centerIn: parent
                                            text: modelData.label
                                            font.pixelSize: 12 * win.u
                                            font.weight: active ? Font.DemiBold : Font.Normal
                                            color: active ? "#141016" : root.textColor
                                        }
                                        MouseArea {
                                            id: pillMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                root.onlyFavourites = (modelData.id === "fav");
                                                root.applyFilter(true);
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Right sort / search / close pills
                        RowLayout {
                            spacing: 8 * win.u

                            // Sort toggle pill
                            Rectangle {
                                height: 34 * win.u
                                width: sortRow.implicitWidth + 20 * win.u
                                radius: 17 * win.u
                                color: sortMa.containsMouse ? Qt.rgba(root.shownAccent.r, root.shownAccent.g, root.shownAccent.b, 0.25) : Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.72)
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, 0.14)
                                Row {
                                    id: sortRow
                                    anchors.centerIn: parent
                                    spacing: 6 * win.u
                                    Text {
                                        text: root.sortMode === "color" ? "Farbe" : "Name"
                                        font.pixelSize: 12 * win.u
                                        color: root.textColor
                                    }
                                }
                                MouseArea {
                                    id: sortMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.sortMode = (root.sortMode === "name") ? "color" : "name";
                                        root.applyFilter(false);
                                    }
                                }
                            }

                            // Search box
                            Rectangle {
                                height: 34 * win.u
                                Layout.preferredWidth: root.searchOpen ? 230 * win.u : 34 * win.u
                                radius: 17 * win.u
                                color: Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.76)
                                border.width: 1
                                border.color: (root.searchOpen && searchInput.activeFocus) ? root.shownAccent : Qt.rgba(1, 1, 1, 0.16)
                                clip: true

                                Behavior on Layout.preferredWidth { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !root.searchOpen
                                    text: "⌕"
                                    font.pixelSize: 17 * win.u
                                    color: root.textColor
                                }

                                TextInput {
                                    id: searchInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 14 * win.u
                                    anchors.rightMargin: 14 * win.u
                                    verticalAlignment: TextInput.AlignVCenter
                                    visible: root.searchOpen
                                    color: root.textColor
                                    font.pixelSize: 12.5 * win.u
                                    selectByMouse: true
                                    onTextChanged: {
                                        root.searchQuery = text;
                                        root.applyFilter(false);
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 14 * win.u
                                    visible: root.searchOpen && searchInput.text.length === 0
                                    text: "Suchen…"
                                    color: root.mutedTextColor
                                    font.pixelSize: 12.5 * win.u
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    visible: !root.searchOpen
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.searchOpen = true;
                                        Qt.callLater(() => searchInput.forceActiveFocus());
                                    }
                                }
                            }

                            // Close circle button
                            Rectangle {
                                width: 34 * win.u
                                height: 34 * win.u
                                radius: 17 * win.u
                                color: closeMa.containsMouse ? Qt.rgba(root.dangerColor.r, root.dangerColor.g, root.dangerColor.b, 0.45) : Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.72)
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, 0.16)
                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    font.pixelSize: 19 * win.u
                                    color: root.textColor
                                }
                                MouseArea {
                                    id: closeMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.closePicker()
                                }
                            }
                        }
                    }

                    // Full-width Color Spectrum Ribbon
                    SpectrumRibbon {
                        Layout.fillWidth: true
                        u: win.u
                        colors: root.ribbonColors
                        favourites: root.ribbonFavs
                        thumbs: root.ribbonThumbs
                        names: root.ribbonNames
                        pos: root.pos
                        span: win.side
                        activeIndex: root.desktopIndex
                        accent: root.shownAccent
                        ink: root.textColor
                        surface: root.bgColor
                        onScrub: (idx) => {
                            root.scrubbing = true;
                            root.pos = idx;
                            root.currentIndex = Math.round(idx);
                        }
                        onSettle: (idx) => {
                            root.scrubbing = false;
                            root.go(idx);
                        }
                    }

                    // Keybind legend
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "↑ ↓ oder Mausrad  •  Enter Übernehmen  •  Space Live-Test  •  F Favorit  •  S Sortieren  •  R Zufall  •  Entf Aussortieren  •  Esc Schließen"
                        color: Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.62)
                        font.pixelSize: 11 * win.u
                    }
                }

                // ── Bottom-Left Active Wallpaper Info & Actions ──────────────
                ColumnLayout {
                    id: footerInfo
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 36 * win.u
                    anchors.bottomMargin: 36 * win.u
                    spacing: 10 * win.u
                    opacity: root.deal * (1 - root.fanOpen)
                    z: 25

                    // Name + Folder + Color Swatch Chips
                    ColumnLayout {
                        spacing: 4 * win.u
                        Text {
                            text: root.activeItem ? root.activeItem.name : "Keine Wallpaper gefunden"
                            color: root.textColor
                            font.pixelSize: 22 * win.u
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            Layout.maximumWidth: 720 * win.u
                        }

                        RowLayout {
                            spacing: 10 * win.u

                            Text {
                                visible: root.activeItem !== null
                                text: root.activeItem ? (root.activeItem.folder + (root.activeItem.path === root.currentWallpaper ? "  •  Aktiv" : "")) : ""
                                color: root.mutedTextColor
                                font.pixelSize: 12.5 * win.u
                            }

                            // Extracted Material swatch chips with hex codes
                            Row {
                                spacing: 6 * win.u
                                Repeater {
                                    model: (root.activeItem && root.activeItem.swatches) ? root.activeItem.swatches : []
                                    Rectangle {
                                        required property string modelData
                                        height: 22 * win.u
                                        width: swRow.implicitWidth + 14 * win.u
                                        radius: 11 * win.u
                                        color: Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.78)
                                        border.width: 1
                                        border.color: Qt.rgba(1, 1, 1, 0.16)
                                        Row {
                                            id: swRow
                                            anchors.centerIn: parent
                                            spacing: 5 * win.u
                                            Rectangle {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 10 * win.u
                                                height: 10 * win.u
                                                radius: 5 * win.u
                                                color: modelData
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modelData.toUpperCase()
                                                font.family: "monospace"
                                                font.pixelSize: 10 * win.u
                                                color: root.textColor
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Action Pills
                    Row {
                        spacing: 8 * win.u

                        Rectangle {
                            height: 36 * win.u
                            width: setTxt.implicitWidth + 32 * win.u
                            radius: 18 * win.u
                            color: root.shownAccent
                            opacity: setMa.containsMouse ? 0.92 : 1.0
                            Text {
                                id: setTxt
                                anchors.centerIn: parent
                                text: (root.activeItem && root.activeItem.path === root.currentWallpaper) ? "✓ Aktiv" : "Übernehmen"
                                color: "#141016"
                                font.pixelSize: 12.5 * win.u
                                font.weight: Font.DemiBold
                            }
                            MouseArea {
                                id: setMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applySelected(true)
                            }
                        }

                        Rectangle {
                            height: 36 * win.u
                            width: 36 * win.u
                            radius: 18 * win.u
                            readonly property bool fav: root.activeItem ? root.isFav(root.activeItem.path) : false
                            color: fav ? Qt.rgba(1, 0.42, 0.56, 0.28) : Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.76)
                            border.width: 1
                            border.color: fav ? "#ff7a93" : Qt.rgba(1, 1, 1, 0.18)
                            Text {
                                anchors.centerIn: parent
                                text: parent.fav ? "♥" : "♡"
                                font.pixelSize: 16 * win.u
                                color: parent.fav ? "#ff7a93" : root.textColor
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleFav()
                            }
                        }

                        Rectangle {
                            height: 36 * win.u
                            width: testTxt.implicitWidth + 26 * win.u
                            radius: 18 * win.u
                            color: testMa.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(root.bgColor.r, root.bgColor.g, root.bgColor.b, 0.76)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.18)
                            Text {
                                id: testTxt
                                anchors.centerIn: parent
                                text: "Live-Test"
                                color: root.textColor
                                font.pixelSize: 12 * win.u
                            }
                            MouseArea {
                                id: testMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applySelected(false)
                            }
                        }

                        Rectangle {
                            height: 36 * win.u
                            width: rejTxt.implicitWidth + 26 * win.u
                            radius: 18 * win.u
                            color: rejMa.containsMouse ? Qt.rgba(root.dangerColor.r, root.dangerColor.g, root.dangerColor.b, 0.42) : Qt.rgba(root.dangerColor.r, root.dangerColor.g, root.dangerColor.b, 0.18)
                            border.width: 1
                            border.color: Qt.rgba(root.dangerColor.r, root.dangerColor.g, root.dangerColor.b, 0.65)
                            Text {
                                id: rejTxt
                                anchors.centerIn: parent
                                text: "Aussortieren"
                                color: root.textColor
                                font.pixelSize: 12 * win.u
                            }
                            MouseArea {
                                id: rejMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.rejectSelected()
                            }
                        }
                    }
                }
            }
        }
    }
}
