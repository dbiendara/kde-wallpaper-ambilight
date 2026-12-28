import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Wayland

ShellRoot {
    id: root

    // Bildschirmschoner-Zustand
    property bool active: false
    property bool graceActive: false
    property bool showDvdLogo: false
    property bool showEasterEggs: false
    property date now: new Date()

    // Seltenes Easter-Egg (South Park / Simpsons) – nur jeweils auf einem Monitor
    property int eggSeq: 0
    property string eggTargetScreen: ""
    property int eggCharIdx: 0      // 0=Kenny, 1=Cartman, 2=Homer, 3=Bart
    property string eggMode: "scoot" // "scoot" (vorbeihuschen) oder "peek" (kurz reinlugen)
    property bool eggFromLeft: true
    property real eggEdgeYFrac: 0.72

    function spawnEasterEgg() {
        if (!root.active || !root.showEasterEggs) return;
        const screens = Quickshell.screens;
        if (!screens || screens.length === 0) return;
        const chosen = screens[Math.floor(Math.random() * screens.length)];
        root.eggTargetScreen = chosen ? chosen.name : "";
        root.eggCharIdx = Math.floor(Math.random() * 4);
        root.eggMode = (Math.random() < 0.6) ? "scoot" : "peek";
        root.eggFromLeft = Math.random() < 0.5;
        root.eggEdgeYFrac = 0.25 + Math.random() * 0.55;
        root.eggSeq++;
    }

    Timer {
        id: eggTimer
        running: root.active && root.showEasterEggs
        repeat: false
        interval: 45000 + Math.floor(Math.random() * 75000) // 45s .. 120s
        onTriggered: {
            root.spawnEasterEgg();
            interval = 45000 + Math.floor(Math.random() * 75000);
            if (root.active && root.showEasterEggs) restart();
        }
    }

    // Material-You-Farben aus ~/.cache/midikontrol-osd-theme.json
    property color accentColor: "#b4c3eb"
    property color secondaryColor: "#d9b4c3eb"
    property string wallpaperPath: ""

    readonly property string homeDir: {
        const home = Quickshell.env("HOME");
        return (home && home.length > 0) ? home : "/home/dennis";
    }

    readonly property string materialYouThemePath: homeDir + "/.cache/midikontrol-osd-theme.json"
    readonly property string wallpaperCachePath: homeDir + "/.cache/current-sync-wallpaper.txt"
    readonly property string wallpaperUrl: {
        const p = wallpaperPath.trim();
        if (p.length === 0) return "";
        return p.startsWith("file://") ? p : ("file://" + p);
    }

    function parseTheme(raw) {
        if (!raw || raw.trim().length === 0) return;
        try {
            const data = JSON.parse(raw);
            if (data.osd_accent) root.accentColor = data.osd_accent;
            if (data.osd_secondary) {
                root.secondaryColor = data.osd_secondary;
            } else if (data.osd_accent) {
                root.secondaryColor = data.osd_accent;
            }
        } catch (e) {
            // Ignoriere unvollständiges JSON während Schreibvorgängen
        }
    }

    // Dezente Systeminfos (nur aktualisiert, solange Bildschirmschoner aktiv)
    property string sysInfoLine: ""

    Process {
        id: sysInfoProc
        command: ["python3", root.homeDir + "/scripts/screensaver-sysinfo.py"]
        stdout: SplitParser {
            onRead: data => {
                if (!data || data.trim().length === 0) return;
                try {
                    const obj = JSON.parse(data);
                    if (obj.line) root.sysInfoLine = obj.line;
                } catch (e) {}
            }
        }
    }

    Timer {
        id: sysInfoTimer
        interval: 3000
        running: root.active
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!sysInfoProc.running) sysInfoProc.running = true;
        }
    }

    function activate() {
        if (root.active) return;
        root.now = new Date();
        root.syncDisplayMusic();
        root.active = true;
        root.graceActive = true;
        graceTimer.restart();
        openrgbDimProc.running = true;
    }

    function deactivate() {
        if (!root.active) return;
        root.active = false;
        root.graceActive = false;
        graceTimer.stop();
        openrgbRestoreProc.running = true;
    }

    Timer {
        id: graceTimer
        interval: 350
        repeat: false
        onTriggered: root.graceActive = false
    }

    // Uhrzeit jede Sekunde aktualisieren, solange aktiv (HH:MM Anzeige)
    Timer {
        interval: 1000
        running: root.active
        repeat: true
        onTriggered: root.now = new Date()
    }

    FileView {
        id: materialYouWatcher
        path: root.materialYouThemePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseTheme(text())
    }

    FileView {
        id: wallpaperWatcher
        path: root.wallpaperCachePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.wallpaperPath = text().trim()
    }

    // OpenRGB beim Starten auf 20 % dimmen, beim Aufwachen wiederherstellen
    Process {
        id: openrgbDimProc
        command: ["python3", root.homeDir + "/scripts/sync-starship-colors.py", "--openrgb-dim=0.20"]
    }

    Process {
        id: openrgbRestoreProc
        command: ["python3", root.homeDir + "/scripts/sync-starship-colors.py", "--openrgb-restore"]
    }

    // Idle-Überwachung (3 Minuten = 180s, respektiert Wayland-Idle-Inhibitoren)
    IdleMonitor {
        id: idleMonitor
        enabled: true
        timeout: 180
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle && !root.active) {
                root.activate();
            }
        }
    }

    // IPC für Shortcut / StreamDeck / manuelles Testen:
    //   quickshell ipc -c screensaver call screensaver toggle
    //   quickshell ipc -c screensaver call screensaver show
    //   quickshell ipc -c screensaver call screensaver hide
    IpcHandler {
        target: "screensaver"
        function show(): void {
            root.activate();
        }
        function hide(): void {
            root.deactivate();
        }
        function toggle(): void {
            if (root.active) root.deactivate();
            else root.activate();
        }
        function toggleDvd(): void {
            root.showDvdLogo = !root.showDvdLogo;
        }
        function toggleEasterEggs(): void {
            root.showEasterEggs = !root.showEasterEggs;
        }
        function triggerEasterEgg(): void {
            root.spawnEasterEgg();
        }
    }

    // Aktiver MPRIS-Player mit Cover
    readonly property var activePlayer: {
        const list = Mpris.players.values;
        if (!list) return null;
        for (let i = 0; i < list.length; i++) {
            const p = list[i];
            if (p && p.isPlaying && p.trackArtUrl && p.trackArtUrl.length > 0) {
                return p;
            }
        }
        return null;
    }

    readonly property string artUrl: activePlayer ? activePlayer.trackArtUrl : ""
    readonly property string trackTitle: (activePlayer && activePlayer.trackTitle) ? activePlayer.trackTitle : ""
    readonly property string trackArtist: (activePlayer && activePlayer.trackArtist) ? activePlayer.trackArtist : ""
    readonly property bool hasMusic: artUrl.length > 0

    // Verzögertes Ausblenden (3s), damit Cover & Titel beim Trackwechsel nicht flackern
    property string displayArtUrl: ""
    property string displayTrackTitle: ""
    property string displayTrackArtist: ""
    readonly property bool musicVisible: displayArtUrl.length > 0

    function syncDisplayMusic() {
        const url = root.artUrl;
        if (url && url.length > 0) {
            musicHideTimer.stop();
            root.displayArtUrl = url;
            root.displayTrackTitle = (root.activePlayer && root.activePlayer.trackTitle) ? root.activePlayer.trackTitle : root.trackTitle;
            root.displayTrackArtist = (root.activePlayer && root.activePlayer.trackArtist) ? root.activePlayer.trackArtist : root.trackArtist;
        } else if (root.displayArtUrl.length > 0) {
            musicHideTimer.restart();
        }
    }

    onArtUrlChanged: syncDisplayMusic()
    onHasMusicChanged: syncDisplayMusic()
    onTrackTitleChanged: if (root.artUrl.length > 0) root.displayTrackTitle = root.trackTitle
    onTrackArtistChanged: if (root.artUrl.length > 0) root.displayTrackArtist = root.trackArtist
    Component.onCompleted: syncDisplayMusic()

    Timer {
        id: musicHideTimer
        interval: 3000
        repeat: false
        onTriggered: {
            if (root.artUrl.length === 0) {
                root.displayArtUrl = "";
                root.displayTrackTitle = "";
                root.displayTrackArtist = "";
            }
        }
    }

    // Mono-Spektrogramm-Werte (32 Balken, 0..100) via cava
    readonly property int barCount: 32
    property var barValues: []

    Process {
        id: cavaProc
        command: ["cava", "-p", root.homeDir + "/.config/quickshell/screensaver/cava.conf"]
        running: root.active && root.musicVisible

        onRunningChanged: {
            if (!running) {
                root.barValues = [];
            }
        }

        stdout: SplitParser {
            onRead: data => {
                if (!data) return;
                const parts = data.trim().split(";");
                if (parts.length < root.barCount) return;
                const next = [];
                for (let i = 0; i < root.barCount; i++) {
                    const v = parseInt(parts[i], 10);
                    next.push(isNaN(v) ? 0 : Math.max(0, Math.min(100, v)));
                }
                root.barValues = next;
            }
        }
    }

    // Ein Vollbild-Overlay pro aktivem Monitor (DP-1, DP-2 Hochkant, HDMI-A-1)
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: root.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            WlrLayershell.namespace: "quickshell-screensaver"
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"

            visible: root.active || winRoot.opacity > 0.005

            readonly property bool isPortrait: width < height
            readonly property int coverSize: isPortrait ? 340 : 450
            readonly property int shadowPad: 48

            Item {
                id: winRoot
                anchors.fill: parent
                opacity: root.active ? 1.0 : 0.0
                focus: root.active

                Behavior on opacity {
                    NumberAnimation {
                        duration: 300
                        easing.type: Easing.InOutQuad
                    }
                }

                Keys.onPressed: event => {
                    if (!root.active || root.graceActive) return;
                    event.accepted = true;
                    root.deactivate();
                }

                // 1. Vollbild-Hintergrundbild mit leichtem Blur + 75 % Abdunklung
                Rectangle {
                    anchors.fill: parent
                    color: "#060608"
                }

                Image {
                    id: bgImage
                    anchors.fill: parent
                    source: root.wallpaperUrl
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    smooth: true
                    visible: false
                }

                MultiEffect {
                    anchors.fill: bgImage
                    source: bgImage
                    visible: root.wallpaperUrl.length > 0 && bgImage.status === Image.Ready
                    blurEnabled: true
                    blur: 0.35
                    blurMax: 24
                    autoPaddingEnabled: false
                    layer.enabled: true
                }

                Rectangle {
                    anchors.fill: parent
                    color: "#000000"
                    opacity: 0.75
                }

                // 1b. Klassisches springendes DVD-Logo (wechselt bei jedem Wandkontakt die Farbe)
                Item {
                    id: dvdLayer
                    anchors.fill: parent
                    clip: true
                    visible: root.showDvdLogo

                    readonly property var palette: [
                        root.accentColor,
                        "#89b4fa",
                        "#f38ba8",
                        "#a6e3a1",
                        "#fab387",
                        "#cba6f7",
                        "#94e2d5",
                        "#f9e2af"
                    ]
                    property int colorIdx: 0
                    property real posX: Math.max(40, (win.width - dvdItem.width) * 0.18)
                    property real posY: Math.max(40, (win.height - dvdItem.height) * 0.22)
                    property real velX: 145
                    property real velY: 115

                    function nextColor() {
                        colorIdx = (colorIdx + 1) % palette.length;
                    }

                    FrameAnimation {
                        running: root.active && root.showDvdLogo && win.width > 0 && win.height > 0
                        onTriggered: {
                            const dt = Math.min(0.05, frameTime);
                            const maxX = Math.max(0, win.width - dvdItem.width);
                            const maxY = Math.max(0, win.height - dvdItem.height);
                            let nx = dvdLayer.posX + dvdLayer.velX * dt;
                            let ny = dvdLayer.posY + dvdLayer.velY * dt;
                            let bounced = false;

                            if (nx <= 0) {
                                nx = 0;
                                dvdLayer.velX = Math.abs(dvdLayer.velX);
                                bounced = true;
                            } else if (nx >= maxX) {
                                nx = maxX;
                                dvdLayer.velX = -Math.abs(dvdLayer.velX);
                                bounced = true;
                            }

                            if (ny <= 0) {
                                ny = 0;
                                dvdLayer.velY = Math.abs(dvdLayer.velY);
                                bounced = true;
                            } else if (ny >= maxY) {
                                ny = maxY;
                                dvdLayer.velY = -Math.abs(dvdLayer.velY);
                                bounced = true;
                            }

                            dvdLayer.posX = nx;
                            dvdLayer.posY = ny;
                            if (bounced) dvdLayer.nextColor();
                        }
                    }

                    Item {
                        id: dvdItem
                        x: dvdLayer.posX
                        y: dvdLayer.posY
                        width: win.isPortrait ? 132 : 164
                        height: Math.round(width * 0.48)
                        opacity: 0.62

                        readonly property string hexColor: Qt.color(dvdLayer.palette[dvdLayer.colorIdx]).toString()

                        Image {
                            id: dvdSvg
                            anchors.fill: parent
                            sourceSize.width: width * 2
                            sourceSize.height: height * 2
                            smooth: true
                            source: "data:image/svg+xml;utf8," + encodeURIComponent(
                                '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 210 100">' +
                                '<text x="105" y="54" text-anchor="middle" font-family="sans-serif" font-weight="900" font-style="italic" font-size="60" letter-spacing="4" fill="' + dvdItem.hexColor + '">DVD</text>' +
                                '<ellipse cx="105" cy="76" rx="88" ry="14" fill="' + dvdItem.hexColor + '"/>' +
                                '<ellipse cx="105" cy="76" rx="22" ry="4" fill="#000000"/>' +
                                '<text x="105" y="96" text-anchor="middle" font-family="sans-serif" font-weight="700" font-size="13" letter-spacing="8" fill="' + dvdItem.hexColor + '">VIDEO</text>' +
                                '</svg>'
                            )
                        }
                    }
                }

                // 1c. Seltenes Easter-Egg: South Park & Simpsons Figuren huschen kurz durchs Bild
                Item {
                    id: easterEggLayer
                    anchors.fill: parent
                    clip: true
                    visible: root.showEasterEggs

                    property bool eggVisible: false
                    property real eggX: -140
                    property real eggY: win.height - 130
                    property real hopY: 0
                    property int charIdx: 0
                    property bool mirrorX: false

                    function svgForChar(idx) {
                        if (idx === 0) {
                            // Kenny (South Park)
                            return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 120">' +
                                '<ellipse cx="50" cy="48" rx="34" ry="34" fill="#ea6b23" stroke="#111" stroke-width="3"/>' +
                                '<ellipse cx="50" cy="50" rx="22" ry="20" fill="#7a3510" stroke="#111" stroke-width="2.5"/>' +
                                '<ellipse cx="50" cy="50" rx="15" ry="13" fill="#f5cfa8"/>' +
                                '<ellipse cx="44" cy="49" rx="5" ry="6.5" fill="#fff" stroke="#111" stroke-width="1.5"/>' +
                                '<ellipse cx="56" cy="49" rx="5" ry="6.5" fill="#fff" stroke="#111" stroke-width="1.5"/>' +
                                '<circle cx="45" cy="49" r="1.8" fill="#111"/>' +
                                '<circle cx="55" cy="49" r="1.8" fill="#111"/>' +
                                '<path d="M26 76 Q50 70 74 76 L78 106 L22 106 Z" fill="#ea6b23" stroke="#111" stroke-width="3"/>' +
                                '<line x1="50" y1="74" x2="50" y2="106" stroke="#111" stroke-width="2.5"/>' +
                                '<circle cx="23" cy="96" r="6" fill="#6b3416" stroke="#111" stroke-width="2"/>' +
                                '<circle cx="77" cy="96" r="6" fill="#6b3416" stroke="#111" stroke-width="2"/>' +
                                '<ellipse cx="38" cy="110" rx="11" ry="5" fill="#1a1a1a"/>' +
                                '<ellipse cx="62" cy="110" rx="11" ry="5" fill="#1a1a1a"/>' +
                                '</svg>';
                        } else if (idx === 1) {
                            // Cartman (South Park)
                            return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 110 120">' +
                                '<path d="M18 80 Q55 70 92 80 L96 108 L14 108 Z" fill="#d92b2b" stroke="#111" stroke-width="3"/>' +
                                '<ellipse cx="55" cy="49" rx="34" ry="30" fill="#f5cfa8" stroke="#111" stroke-width="3"/>' +
                                '<path d="M21 44 Q55 18 89 44 Q86 22 55 20 Q24 22 21 44 Z" fill="#46b5d1" stroke="#111" stroke-width="3"/>' +
                                '<path d="M20 42 Q55 34 90 42" fill="none" stroke="#f3d442" stroke-width="6" stroke-linecap="round"/>' +
                                '<circle cx="55" cy="15" r="8" fill="#f3d442" stroke="#111" stroke-width="2.5"/>' +
                                '<ellipse cx="47" cy="48" rx="6" ry="7.5" fill="#fff" stroke="#111" stroke-width="1.5"/>' +
                                '<ellipse cx="63" cy="48" rx="6" ry="7.5" fill="#fff" stroke="#111" stroke-width="1.5"/>' +
                                '<circle cx="49" cy="48" r="1.8" fill="#111"/>' +
                                '<circle cx="61" cy="48" r="1.8" fill="#111"/>' +
                                '<path d="M46 65 Q55 69 64 65" fill="none" stroke="#111" stroke-width="2.2" stroke-linecap="round"/>' +
                                '<circle cx="15" cy="96" r="6" fill="#f3d442" stroke="#111" stroke-width="2"/>' +
                                '<circle cx="95" cy="96" r="6" fill="#f3d442" stroke="#111" stroke-width="2"/>' +
                                '<ellipse cx="40" cy="112" rx="13" ry="5" fill="#1a1a1a"/>' +
                                '<ellipse cx="70" cy="112" rx="13" ry="5" fill="#1a1a1a"/>' +
                                '</svg>';
                        } else if (idx === 2) {
                            // Homer (Simpsons)
                            return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 130">' +
                                '<path d="M42 14 Q48 4 54 14 M48 15 Q55 5 60 16" fill="none" stroke="#111" stroke-width="2.5" stroke-linecap="round"/>' +
                                '<rect x="31" y="14" width="38" height="58" rx="19" fill="#fed90f" stroke="#111" stroke-width="3"/>' +
                                '<circle cx="48" cy="39" r="9" fill="#fff" stroke="#111" stroke-width="2"/>' +
                                '<circle cx="63" cy="39" r="9" fill="#fff" stroke="#111" stroke-width="2"/>' +
                                '<circle cx="50" cy="39" r="2.2" fill="#111"/>' +
                                '<circle cx="65" cy="39" r="2.2" fill="#111"/>' +
                                '<path d="M55 46 L68 48 Q71 51 67 54 L54 54" fill="#fed90f" stroke="#111" stroke-width="2.2"/>' +
                                '<ellipse cx="52" cy="61" rx="17" ry="13" fill="#c9a574" stroke="#111" stroke-width="2.5"/>' +
                                '<path d="M44 62 Q54 67 64 60" fill="none" stroke="#111" stroke-width="2.2" stroke-linecap="round"/>' +
                                '<path d="M30 72 L70 72 L74 102 L26 102 Z" fill="#f5f5f5" stroke="#111" stroke-width="3"/>' +
                                '<path d="M29 102 L71 102 L69 122 L31 122 Z" fill="#4b79b8" stroke="#111" stroke-width="3"/>' +
                                '<ellipse cx="40" cy="124" rx="10" ry="4" fill="#222"/>' +
                                '<ellipse cx="60" cy="124" rx="10" ry="4" fill="#222"/>' +
                                '</svg>';
                        } else {
                            // Bart (Simpsons)
                            return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 125">' +
                                '<path d="M32 32 L34 15 L41 26 L46 13 L51 25 L57 13 L61 25 L67 16 L68 32 L68 68 Q50 74 32 68 Z" fill="#fed90f" stroke="#111" stroke-width="3" stroke-linejoin="round"/>' +
                                '<circle cx="48" cy="40" r="8.5" fill="#fff" stroke="#111" stroke-width="2"/>' +
                                '<circle cx="62" cy="40" r="8.5" fill="#fff" stroke="#111" stroke-width="2"/>' +
                                '<circle cx="50" cy="40" r="2.2" fill="#111"/>' +
                                '<circle cx="64" cy="40" r="2.2" fill="#111"/>' +
                                '<path d="M55 47 L67 48 Q69 51 66 53 L54 53" fill="#fed90f" stroke="#111" stroke-width="2"/>' +
                                '<path d="M42 60 Q54 66 64 58" fill="none" stroke="#111" stroke-width="2.2" stroke-linecap="round"/>' +
                                '<path d="M32 71 L68 71 L72 98 L28 98 Z" fill="#e85838" stroke="#111" stroke-width="3"/>' +
                                '<path d="M31 98 L69 98 L67 114 L33 114 Z" fill="#3a6ec4" stroke="#111" stroke-width="3"/>' +
                                '<ellipse cx="41" cy="118" rx="9" ry="4" fill="#3a6ec4" stroke="#111" stroke-width="2"/>' +
                                '<ellipse cx="59" cy="118" rx="9" ry="4" fill="#3a6ec4" stroke="#111" stroke-width="2"/>' +
                                '</svg>';
                        }
                    }

                    Connections {
                        target: root
                        function onEggSeqChanged() {
                            if (!root.active || !root.showEasterEggs) return;
                            if (modelData && modelData.name !== root.eggTargetScreen) return;
                            easterEggLayer.charIdx = root.eggCharIdx;
                            scootAnim.stop();
                            peekAnim.stop();
                            hopAnim.stop();

                            if (root.eggMode === "scoot") {
                                easterEggLayer.eggY = win.height - eggSprite.height - 26;
                                easterEggLayer.mirrorX = !root.eggFromLeft;
                                scootXAnim.from = root.eggFromLeft ? (-eggSprite.width - 10) : (win.width + 10);
                                scootXAnim.to = root.eggFromLeft ? (win.width + 10) : (-eggSprite.width - 10);
                                easterEggLayer.eggVisible = true;
                                hopAnim.start();
                                scootAnim.start();
                            } else {
                                easterEggLayer.eggY = Math.round((win.height - eggSprite.height) * root.eggEdgeYFrac);
                                easterEggLayer.mirrorX = !root.eggFromLeft;
                                peekInAnim.from = root.eggFromLeft ? (-eggSprite.width) : win.width;
                                peekInAnim.to = root.eggFromLeft ? -14 : (win.width - eggSprite.width + 14);
                                peekOutAnim.from = peekInAnim.to;
                                peekOutAnim.to = peekInAnim.from;
                                easterEggLayer.eggVisible = true;
                                peekAnim.start();
                            }
                        }
                        function onActiveChanged() {
                            if (!root.active) {
                                scootAnim.stop();
                                peekAnim.stop();
                                hopAnim.stop();
                                easterEggLayer.eggVisible = false;
                            }
                        }
                    }

                    SequentialAnimation {
                        id: scootAnim
                        NumberAnimation {
                            id: scootXAnim
                            target: easterEggLayer
                            property: "eggX"
                            duration: 5200
                            easing.type: Easing.Linear
                        }
                        ScriptAction {
                            script: {
                                hopAnim.stop();
                                easterEggLayer.hopY = 0;
                                easterEggLayer.eggVisible = false;
                            }
                        }
                    }

                    SequentialAnimation {
                        id: hopAnim
                        loops: Animation.Infinite
                        NumberAnimation { target: easterEggLayer; property: "hopY"; from: 0; to: -10; duration: 150; easing.type: Easing.OutQuad }
                        NumberAnimation { target: easterEggLayer; property: "hopY"; from: -10; to: 0; duration: 150; easing.type: Easing.InQuad }
                    }

                    SequentialAnimation {
                        id: peekAnim
                        NumberAnimation { id: peekInAnim; target: easterEggLayer; property: "eggX"; duration: 420; easing.type: Easing.OutBack }
                        PauseAnimation { duration: 1900 }
                        NumberAnimation { id: peekOutAnim; target: easterEggLayer; property: "eggX"; duration: 360; easing.type: Easing.InQuad }
                        ScriptAction { script: easterEggLayer.eggVisible = false }
                    }

                    Image {
                        id: eggSprite
                        visible: easterEggLayer.eggVisible
                        x: easterEggLayer.eggX
                        y: easterEggLayer.eggY + easterEggLayer.hopY
                        width: win.isPortrait ? 76 : 92
                        height: Math.round(width * 1.2)
                        opacity: 0.72
                        smooth: true
                        sourceSize.width: width * 2
                        sourceSize.height: height * 2
                        source: "data:image/svg+xml;utf8," + encodeURIComponent(easterEggLayer.svgForChar(easterEggLayer.charIdx))
                        transform: Scale {
                            origin.x: eggSprite.width / 2
                            xScale: easterEggLayer.mirrorX ? -1 : 1
                        }
                    }
                }

                // 2. Zentrale Ansicht: Uhr + Datum (immer mittig) + (bei Musik) Cover/Cava dazu ausgerichtet
                Item {
                    id: centerStage
                    anchors.fill: parent

                    property bool hasReadyCover: false
                    readonly property bool showMusicBox: root.musicVisible && hasReadyCover
                    readonly property int colGap: 72
                    readonly property real landscapeStartX: (width - (clockInner.width + colGap + musicCol.width)) / 2
                    readonly property real coverCenterOffsetY: (titleBlock.visible ? (titleBlock.height - 24) : 0) + win.shadowPad + win.coverSize / 2
                    readonly property real portraitTotalHeight: clockInner.height + (showMusicBox ? (28 + musicCol.height) : 0)

                    // Uhr & Datum in "Silkscreen" (bleibt vertikal immer exakt in der Bildschirmmitte)
                    Column {
                        id: clockInner
                        spacing: 12
                        x: (win.isPortrait || !centerStage.showMusicBox)
                            ? (parent.width - width) / 2
                            : centerStage.landscapeStartX
                        y: win.isPortrait
                            ? (parent.height - centerStage.portraitTotalHeight) / 2
                            : (parent.height - height) / 2

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: Qt.formatDateTime(root.now, "HH:mm")
                            font.family: "Silkscreen"
                            font.pixelSize: win.isPortrait ? 104 : 124
                            font.weight: Font.Normal
                            color: "#f4f4f8"
                            renderType: Text.NativeRendering
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: Qt.locale("de_DE").toString(root.now, "dddd, d. MMMM")
                            font.family: "Silkscreen"
                            font.pixelSize: win.isPortrait ? 20 : 24
                            color: root.accentColor
                            renderType: Text.NativeRendering
                        }
                    }

                    // Rechte/Untere Spalte: Interpret & Titel über dem 3D-Albumcover + Cava
                    Column {
                        id: musicCol
                        visible: centerStage.showMusicBox
                        spacing: -24
                        x: win.isPortrait
                            ? (parent.width - width) / 2
                            : (centerStage.landscapeStartX + clockInner.width + centerStage.colGap)
                        y: win.isPortrait
                            ? (clockInner.y + clockInner.height + 28)
                            : (parent.height / 2 - centerStage.coverCenterOffsetY)

                        // Interpret & Titel bei spielender Musik
                        Column {
                            id: titleBlock
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: root.displayTrackTitle.length > 0 || root.displayTrackArtist.length > 0
                                spacing: 6

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: win.coverSize
                                    horizontalAlignment: Text.AlignHCenter
                                    text: root.displayTrackTitle
                                    visible: root.displayTrackTitle.length > 0
                                    font.family: "Silkscreen"
                                    font.pixelSize: win.isPortrait ? 20 : 22
                                    color: "#f4f4f8"
                                    elide: Text.ElideRight
                                    maximumLineCount: 2
                                    wrapMode: Text.Wrap
                                    renderType: Text.NativeRendering
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: win.coverSize
                                    horizontalAlignment: Text.AlignHCenter
                                    text: root.displayTrackArtist
                                    visible: root.displayTrackArtist.length > 0
                                    font.family: "Silkscreen"
                                    font.pixelSize: win.isPortrait ? 16 : 18
                                    color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.85)
                                    elide: Text.ElideRight
                                    renderType: Text.NativeRendering
                                }
                            }

                            // 3D-Schallplatten-Albumcover + Cava-Spektrogramm (identisch zu mpris-cover)
                            Item {
                                id: musicContainer
                                readonly property int spectrumHeight: win.isPortrait ? 170 : 200
                                width: win.coverSize + win.shadowPad * 2
                                height: win.coverSize + spectrumHeight + 8 + win.shadowPad * 2

                            // 1. Tiefer Umgebungsschatten
                            Item {
                                id: ambientShadowLayer
                                width: coverBox.width + win.shadowPad * 2
                                height: coverBox.height + win.shadowPad * 2
                                visible: false
                                layer.enabled: true

                                Rectangle {
                                    x: win.shadowPad - 4
                                    y: win.shadowPad + 14
                                    width: win.coverSize
                                    height: win.coverSize
                                    radius: 6
                                    color: Qt.rgba(0, 0, 0, 0.58)
                                }
                            }

                            MultiEffect {
                                anchors.fill: ambientShadowLayer
                                source: ambientShadowLayer
                                blurEnabled: true
                                blur: 1.0
                                blurMax: 42
                                layer.enabled: true
                            }

                            // 2. Kontaktschatten
                            Item {
                                id: contactShadowLayer
                                width: coverBox.width + win.shadowPad * 2
                                height: coverBox.height + win.shadowPad * 2
                                visible: false
                                layer.enabled: true

                                Rectangle {
                                    x: win.shadowPad - 1
                                    y: win.shadowPad + 5
                                    width: win.coverSize
                                    height: win.coverSize
                                    radius: 6
                                    color: Qt.rgba(0, 0, 0, 0.65)
                                }
                            }

                            MultiEffect {
                                anchors.fill: contactShadowLayer
                                source: contactShadowLayer
                                blurEnabled: true
                                blur: 0.75
                                blurMax: 14
                                layer.enabled: true
                            }

                            // 3. Physische Karton-Dicke
                            Rectangle {
                                x: win.shadowPad - 2
                                y: win.shadowPad + 3
                                width: win.coverSize
                                height: win.coverSize
                                radius: 6
                                color: "#1b1b1e"
                                border.color: Qt.rgba(1, 1, 1, 0.08)
                                border.width: 1
                            }

                            // 4. Schallplatten-Cover
                            Item {
                                id: coverBox
                                x: win.shadowPad
                                y: win.shadowPad
                                width: win.coverSize
                                height: win.coverSize

                                Image {
                                    id: coverImage
                                    anchors.fill: parent
                                    source: root.displayArtUrl
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    smooth: true
                                    mipmap: true
                                    visible: false
                                    onStatusChanged: {
                                        if (status === Image.Ready) {
                                            centerStage.hasReadyCover = true;
                                        } else if (status === Image.Null || status === Image.Error || root.displayArtUrl.length === 0) {
                                            centerStage.hasReadyCover = false;
                                        }
                                    }
                                    Component.onCompleted: {
                                        if (status === Image.Ready) {
                                            centerStage.hasReadyCover = true;
                                        }
                                    }
                                }

                                Rectangle {
                                    id: coverMask
                                    anchors.fill: parent
                                    radius: 6
                                    visible: false
                                    layer.enabled: true
                                }

                                MultiEffect {
                                    anchors.fill: coverImage
                                    source: coverImage
                                    maskEnabled: true
                                    maskSource: coverMask
                                }

                                // LP-Spine / Falz-Schatten links
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: 18
                                    radius: 6
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.14) }
                                        GradientStop { position: 0.25; color: Qt.rgba(0, 0, 0, 0.24) }
                                        GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.06) }
                                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.0) }
                                    }
                                }

                                // Satin-Karton-Lichtverlauf
                                Rectangle {
                                    anchors.fill: parent
                                    radius: 6
                                    gradient: Gradient {
                                        orientation: Gradient.Vertical
                                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.09) }
                                        GradientStop { position: 0.35; color: Qt.rgba(1, 1, 1, 0.0) }
                                        GradientStop { position: 0.72; color: Qt.rgba(0, 0, 0, 0.0) }
                                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.18) }
                                    }
                                }

                                // 3D-Bevel-Lichtkanten
                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 3
                                    anchors.rightMargin: 3
                                    height: 1
                                    color: Qt.rgba(1, 1, 1, 0.34)
                                }

                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.topMargin: 3
                                    anchors.bottomMargin: 3
                                    width: 1
                                    color: Qt.rgba(1, 1, 1, 0.20)
                                }

                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 3
                                    anchors.rightMargin: 3
                                    height: 1
                                    color: Qt.rgba(0, 0, 0, 0.48)
                                }

                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.right: parent.right
                                    anchors.topMargin: 3
                                    anchors.bottomMargin: 3
                                    width: 1
                                    color: Qt.rgba(0, 0, 0, 0.36)
                                }
                            }

                            // 5. Mono-Balken-Spektrogramm unter dem Cover (schlägt nach unten aus)
                            Item {
                                id: spectrumBox
                                x: win.shadowPad + 3
                                y: win.shadowPad + win.coverSize + 8
                                width: win.coverSize - 6
                                height: musicContainer.spectrumHeight

                                readonly property real barSpacing: 4
                                readonly property real barWidth: (width - (root.barCount - 1) * barSpacing) / root.barCount

                                Row {
                                    anchors.fill: parent
                                    spacing: spectrumBox.barSpacing

                                    Repeater {
                                        model: root.barCount

                                        Item {
                                            required property int index
                                            width: spectrumBox.barWidth
                                            height: spectrumBox.height

                                            readonly property int level: (root.barValues && index < root.barValues.length)
                                                ? root.barValues[index]
                                                : 0

                                            Rectangle {
                                                width: parent.width
                                                height: Math.max(4, (parent.level / 100.0) * spectrumBox.height)
                                                anchors.top: parent.top
                                                radius: 4

                                                gradient: Gradient {
                                                    GradientStop {
                                                        position: 0.0
                                                        color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.65)
                                                    }
                                                    GradientStop {
                                                        position: 1.0
                                                        color: Qt.rgba(root.secondaryColor.r, root.secondaryColor.g, root.secondaryColor.b, 0.15)
                                                    }
                                                }

                                                Behavior on height {
                                                    NumberAnimation {
                                                        duration: 45
                                                        easing.type: Easing.OutQuad
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Kaum sichtbare Systeminfo-Zeile am unteren Rand
                Text {
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 24
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width - 80
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: root.sysInfoLine
                    visible: root.sysInfoLine.length > 0
                    font.family: "Silkscreen"
                    font.pixelSize: win.isPortrait ? 11 : 12
                    color: "#e4e4ec"
                    opacity: 0.25
                    renderType: Text.NativeRendering
                }

                // 4. Eingabe-Fänger: >15 px Mausbewegung oder Klick beendet sofort
                MouseArea {
                    id: inputCatcher
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.AllButtons
                    cursorShape: Qt.BlankCursor

                    property bool hasOrigin: false
                    property real originX: 0
                    property real originY: 0

                    Connections {
                        target: root
                        function onActiveChanged() {
                            if (root.active) {
                                inputCatcher.hasOrigin = false;
                            }
                        }
                    }

                    onPressed: mouse => {
                        if (!root.active || root.graceActive) return;
                        mouse.accepted = true;
                        root.deactivate();
                    }

                    onPositionChanged: mouse => {
                        if (!root.active || root.graceActive) return;
                        if (!hasOrigin) {
                            originX = mouse.x;
                            originY = mouse.y;
                            hasOrigin = true;
                            return;
                        }
                        const dx = mouse.x - originX;
                        const dy = mouse.y - originY;
                        if (dx * dx + dy * dy > 225) { // > 15 px
                            root.deactivate();
                        }
                    }
                }
            }
        }
    }
}
