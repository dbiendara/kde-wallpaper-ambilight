pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.utils

// The applications on this computer, from their desktop entries: Quickshell's
// DesktopEntries index, which parses each entry's Exec line into the command
// to run and follows installs and removals as they happen. Icons are looked
// up in the GTK icon theme (scripts/app-icons.py), so every app list in the
// shell shows the same ones.
//
// launch() starts an app detached from the shell (a reload doesn't take it
// down with it, and an app that's still running doesn't hold up the next),
// in its working directory, and in a terminal when its entry asks for one
// (btop, htop, nvim…). It also counts what's launched, for search().
Singleton {
    id: registry

    // { id, name, genericName, comment, keywords, categories, icon (a file
    // path, or the bare name if the theme hasn't got it), iconName, exec
    // (the command as a shell takes it), command (its words),
    // workingDirectory, terminal, wmClass, desktopId, actions: [{ name,
    // icon, command }] }, by name.
    property var apps: []
    property var classToIcon: ({})
    property var desktopIdToIcon: ({})
    property var nameToIcon: ({})

    signal ready()

    // Entries kept out of the lists (desktop file ids).
    readonly property var hiddenIds: ["xfce4-about", "avahi-discover", "bssh", "bvnc", "qv4l2", "qvidcap", "lstopo", "uuctl", "codium", "xgps", "xgpsspeed"]

    // Runs the apps whose entries ask for a terminal.
    readonly property string terminal: Quickshell.env("TERMINAL") || "konsole"

    function iconForDesktopIcon(icon) {
        if (!icon) return ""

        if (icon.startsWith("file://") || icon.startsWith("qrc:/") || icon.startsWith("image://"))
            return icon

        if (icon.startsWith("/"))
            return "file://" + icon

        return Quickshell.iconPath(icon)
    }

    function iconForClass(id) {
        if (!id) return ""

        const lower = id.toLowerCase()

        if (classToIcon[lower])
            return iconForDesktopIcon(classToIcon[lower])

        if (desktopIdToIcon[lower])
            return iconForDesktopIcon(desktopIdToIcon[lower])

        if (nameToIcon[lower])
            return iconForDesktopIcon(nameToIcon[lower])

        // fuzzy contains match against wmClass map
        for (let key in classToIcon) {
            if (lower.includes(key) || key.includes(lower))
                return iconForDesktopIcon(classToIcon[key])
        }

        // fuzzy against desktop ids
        for (let key in desktopIdToIcon) {
            if (lower.includes(key) || key.includes(lower))
                return iconForDesktopIcon(desktopIdToIcon[key])
        }

        // fuzzy against names
        for (let key in nameToIcon) {
            if (lower.includes(key) || key.includes(lower))
                return iconForDesktopIcon(nameToIcon[key])
        }

        // final fallback to theme resolution
        const resolved = FileUtils.resolveIcon(id)
        return iconForDesktopIcon(resolved)
    }

    // Extra helper: resolve icon using any metadata we might have (Hyprland, Niri, etc.)
    function iconForAppMeta(meta) {
        if (!meta) return Quickshell.iconPath("application-x-executable")

        const candidates = [
            meta.appId,
            meta.class,
            meta.initialClass,
            meta.desktopId,
            meta.title,
            meta.name
        ]

        for (let c of candidates) {
            const icon = iconForClass(c)
            if (icon !== "")
                return icon
        }

        // fallback: try compositor provided icon name
        if (meta.icon)
            return iconForDesktopIcon(meta.icon)

        // hard fallback icons (guaranteed to exist in most themes)
        const fallbacks = [
            "application-x-executable",
            "application-default-icon",
            "window"
        ]

        for (let f of fallbacks) {
            const resolved = Quickshell.iconPath(f)
            if (resolved)
                return resolved
        }

        return ""
    }

    // ── Running apps ─────────────────────────────────────────────────────────

    // Starts `app`, or one of its desktop actions ("New Private Window"),
    // in its own transient systemd scope so it survives launcher restarts.
    function launch(app, action) {
        const words = action ? action.command : app ? app.command : null
        if (!words || words.length === 0)
            return false

        const inner = app.terminal ? [terminal, "-e"].concat(words) : words
        Quickshell.execDetached({
            command: ["systemd-run", "--user", "--scope", "--quiet", "--collect", "--"].concat(inner),
            workingDirectory: app.workingDirectory || Quickshell.env("HOME")
        })
        _countLaunch(app)
        return true
    }

    // Starts the app whose command `exec` is (as `exec` gave it, the pet's
    // pinned apps keep it), so it gets its terminal; false if no app has it.
    function launchExec(exec) {
        const plain = s => String(s ?? "").trim().replace(/\s+/g, " ")
        const want = plain(exec)
        const app = want ? apps.find(a => plain(a.exec) === want) : null
        return app ? launch(app) : false
    }

    // The command as a shell takes it: each word quoted where it must be.
    function _shellWords(words) {
        return words.map(w => /^[A-Za-z0-9_@%+=:,.\/~-]+$/.test(w) ? w : "'" + w.replace(/'/g, "'\\''") + "'").join(" ")
    }

    // ── Search (Fuzzy + German/English function/intent synonyms) ─────────────

    readonly property var _intentSynonyms: ({
        festplatte: ["disk", "drive", "storage", "partition", "gparted", "filelight", "baobab", "qdirstat", "ncdu", "smart", "volume", "mount", "space", "platz", "speicher", "belegung", "fs", "btrfs", "ssd", "hdd"],
        speicher: ["disk", "storage", "space", "filelight", "baobab", "qdirstat", "ncdu", "gparted", "partition", "ram", "memory", "drive"],
        speicherplatz: ["filelight", "baobab", "qdirstat", "ncdu", "disk", "storage", "usage", "space", "gparted", "partition"],
        partition: ["gparted", "partition", "disk", "drive", "storage", "format", "volume", "fdisk"],
        laufwerk: ["disk", "drive", "mount", "storage", "partition", "gparted", "usb", "iso"],
        disk: ["disk", "drive", "storage", "partition", "gparted", "filelight", "baobab", "qdirstat", "ncdu", "smart", "volume"],
        datei: ["file", "manager", "dolphin", "nautilus", "thunar", "explorer", "folder", "directory"],
        ordner: ["file", "manager", "dolphin", "nautilus", "thunar", "explorer", "folder", "directory"],
        explorer: ["file", "manager", "dolphin", "nautilus", "thunar", "folder"],
        browser: ["browser", "web", "internet", "vivaldi", "firefox", "chrome", "chromium", "brave", "librewolf"],
        internet: ["browser", "web", "vivaldi", "firefox", "chrome", "chromium", "brave", "network"],
        bild: ["image", "photo", "picture", "graphics", "digikam", "gimp", "krita", "inkscape", "gwenview", "feh", "imv", "darktable", "viewer", "paint"],
        foto: ["photo", "image", "picture", "digikam", "darktable", "rawtherapee", "gwenview", "gimp", "camera", "viewer"],
        grafik: ["graphics", "image", "gimp", "krita", "inkscape", "blender", "vector", "paint", "draw"],
        malen: ["paint", "draw", "krita", "gimp", "inkscape", "graphics"],
        zeichnen: ["draw", "paint", "inkscape", "krita", "cad", "vector"],
        video: ["video", "movie", "media", "player", "mpv", "vlc", "haruna", "obs", "kdenlive", "shotcut", "ffmpeg", "stream", "record"],
        film: ["video", "movie", "media", "player", "mpv", "vlc", "haruna", "kodi", "jellyfin"],
        musik: ["music", "audio", "sound", "player", "spotify", "tauon", "elisa", "strawberry", "clementine", "vlc", "mpv"],
        audio: ["audio", "sound", "music", "volume", "mixer", "pipewire", "pavucontrol", "easyeffects", "qpwgraph", "equalizer", "mic"],
        sound: ["audio", "sound", "volume", "mixer", "easyeffects", "pavucontrol", "qpwgraph", "pipewire", "equalizer"],
        lautstaerke: ["volume", "audio", "sound", "mixer", "pavucontrol", "easyeffects", "pipewire"],
        mail: ["mail", "email", "outlook", "prospect", "thunderbird", "kmail", "kontact", "post", "message"],
        email: ["mail", "email", "outlook", "prospect", "thunderbird", "kmail", "kontact"],
        kalender: ["calendar", "outlook", "prospect", "thunderbird", "event", "appointment", "kontact", "korganizer"],
        chat: ["chat", "message", "messenger", "teams", "discord", "signal", "telegram", "slack", "element", "chatterino", "irc"],
        nachricht: ["chat", "message", "messenger", "teams", "discord", "signal", "telegram", "mail"],
        telefon: ["phone", "call", "voip", "sip", "swyx", "teams", "kdeconnect"],
        anruf: ["phone", "call", "voip", "swyx", "teams", "discord"],
        notiz: ["note", "notes", "obsidian", "markdown", "journal", "editor", "kate", "kwrite", "todo"],
        editor: ["editor", "text", "kate", "kwrite", "code", "vscode", "vscodium", "nvim", "neovim", "vim", "obsidian", "antigravity"],
        code: ["code", "vscode", "vscodium", "ide", "development", "programming", "antigravity", "nvim", "git", "kate"],
        programmieren: ["development", "ide", "code", "vscode", "antigravity", "git", "cmake", "compiler", "terminal"],
        terminal: ["terminal", "console", "konsole", "kitty", "alacritty", "foot", "shell", "bash", "zsh", "fish"],
        konsole: ["terminal", "console", "konsole", "kitty", "alacritty", "shell"],
        task: ["task", "process", "system", "monitor", "btop", "htop", "ksysguard", "performance", "cpu", "ram", "sensor"],
        prozess: ["process", "task", "monitor", "btop", "htop", "system", "ksysguard"],
        leistung: ["monitor", "system", "performance", "btop", "htop", "cpu", "ram", "gpu", "sensor"],
        cpu: ["monitor", "system", "btop", "htop", "sensor", "cpu", "hardware"],
        temperatur: ["sensor", "temperature", "hardware", "monitor", "btop", "fan", "cooler"],
        einstellungen: ["settings", "systemsettings", "control", "config", "preferences", "display", "plasma"],
        bildschirm: ["display", "screen", "monitor", "settings", "resolution", "xrandr", "kscreen", "brightness"],
        netzwerk: ["network", "wifi", "wlan", "vpn", "wireguard", "firewall", "ssh", "rdp", "vnc", "wireshark", "nmap", "remmina", "rustdesk"],
        wlan: ["wifi", "wireless", "network", "nm", "connection"],
        vpn: ["vpn", "wireguard", "openvpn", "tailscale", "network", "security"],
        remote: ["remote", "rdp", "vnc", "ssh", "rustdesk", "remmina", "moonlight", "sunshine", "anydesk"],
        passwort: ["password", "vault", "keepass", "bitwarden", "security", "kwallet", "wallet", "key", "gpg", "kleopatra", "1password"],
        sicherheit: ["security", "password", "firewall", "gpg", "kleopatra", "keepass", "bitwarden", "vpn", "antivirus"],
        drucker: ["print", "printer", "cups", "scan", "scanner", "pdf", "document"],
        scanner: ["scan", "scanner", "skanlite", "skanpage", "xsane", "document", "ocr", "pdf"],
        pdf: ["pdf", "document", "okular", "evince", "viewer", "office", "print", "stirling"],
        dokument: ["document", "pdf", "office", "libreoffice", "writer", "okular", "notes", "obsidian"],
        buero: ["office", "libreoffice", "calc", "writer", "impress", "pdf", "document", "mail"],
        tabelle: ["spreadsheet", "calc", "excel", "libreoffice", "csv", "office"],
        archiv: ["archive", "zip", "rar", "7z", "tar", "ark", "compress", "extract", "file-roller"],
        zip: ["archive", "zip", "rar", "7z", "tar", "ark", "compress", "extract"],
        entpacken: ["archive", "zip", "rar", "7z", "tar", "ark", "extract"],
        spiel: ["game", "gaming", "steam", "heroic", "lutris", "retroarch", "wine", "proton", "bottles", "emulator"],
        zocken: ["game", "gaming", "steam", "heroic", "lutris", "retroarch", "bottles"],
        update: ["update", "upgrade", "package", "software", "discover", "octopi", "pamac", "cachy", "flatpak", "install"],
        software: ["software", "package", "install", "store", "discover", "octopi", "pamac", "flatpak", "app"],
        rgb: ["rgb", "openrgb", "light", "color", "calibrator", "govee", "ambilight", "led", "fan"],
        licht: ["light", "rgb", "openrgb", "govee", "ambilight", "brightness", "color"],
        wallpaper: ["wallpaper", "background", "hintergrund", "wonderwall", "theme", "picker", "gallery"],
        hintergrund: ["wallpaper", "background", "wonderwall", "theme", "picker", "gallery"],
        farbe: ["color", "colour", "palette", "calibrator", "picker", "theme", "rgb"],
        screenshot: ["screenshot", "spectacle", "flameshot", "capture", "record", "screen", "obs"],
        bildschirmfoto: ["screenshot", "spectacle", "flameshot", "capture", "screen"],
        aufnahme: ["record", "obs", "audio", "video", "screen", "capture", "screencast", "mic"],
        backup: ["backup", "snapshot", "timeshift", "restore", "btrfs", "sync", "rclone", "clone"],
        sicherung: ["backup", "snapshot", "timeshift", "restore", "btrfs", "sync"],
        cad: ["cad", "3d", "blender", "freecad", "solidcraft", "orca", "prusa", "bambu", "cura", "slicer", "stl"],
        slicer: ["slicer", "3d", "orca", "prusa", "bambu", "cura", "print", "stl"],
        vm: ["virtual", "vm", "qemu", "kvm", "virt", "virtualbox", "docker", "podman", "container", "distrobox"],
        docker: ["docker", "podman", "container", "portainer", "virtual", "compose"],
        rechner: ["calculator", "kcalc", "calc", "math", "converter"],
        uhr: ["clock", "timer", "alarm", "stopwatch", "time"],
        wetter: ["weather", "forecast", "temperature"],
        bluetooth: ["bluetooth", "bt", "wireless", "device", "audio", "headset"],
        usb: ["usb", "flash", "iso", "etcher", "ventoy", "imagewriter", "disk", "device", "boot"],
        iso: ["iso", "usb", "flash", "etcher", "ventoy", "imagewriter", "boot", "disk"],
        kamera: ["camera", "webcam", "cheese", "kamoso", "photo", "video", "obs"],
        handy: ["phone", "mobile", "android", "ios", "iphone", "kdeconnect", "cydia", "adb", "scrcpy"],
        iphone: ["ios", "iphone", "apple", "cydia", "impactor", "sideload", "mobile", "phone"],
        ki: ["ai", "llm", "ollama", "assistant", "antigravity", "chat", "claude", "gemini"],
        ai: ["ai", "llm", "ollama", "assistant", "antigravity", "chat", "claude", "gemini"],
        suche: ["search", "find", "launcher", "vicinae", "krunner", "everything", "file"]
    })

    // Normalize German umlauts & punctuation for forgiving matching
    function _normDe(s) {
        return String(s ?? "")
            .toLowerCase()
            .replace(/ä/g, "ae")
            .replace(/ö/g, "oe")
            .replace(/ü/g, "ue")
            .replace(/ß/g, "ss")
    }

    // Expand a query token via prefix-matching against the synonym table
    function _expandIntents(t) {
        const out = []
        const seen = ({})
        const tn = _normDe(t)
        if (tn.length < 3)
            return out
        for (const key in _intentSynonyms) {
            if (key === tn || key.startsWith(tn) || (tn.length >= 4 && tn.startsWith(key))) {
                for (const syn of _intentSynonyms[key]) {
                    if (!seen[syn]) {
                        seen[syn] = true
                        out.push(syn)
                    }
                }
            }
        }
        return out
    }

    // Fast Damerau-Levenshtein edit distance (with early cutoff at maxD)
    function _editDist(a, b, maxD) {
        const la = a.length
        const lb = b.length
        if (Math.abs(la - lb) > maxD)
            return maxD + 1
        const dp = new Array(la + 1)
        for (let i = 0; i <= la; i++) {
            dp[i] = new Array(lb + 1)
            dp[i][0] = i
        }
        for (let j = 0; j <= lb; j++)
            dp[0][j] = j
        for (let i = 1; i <= la; i++) {
            let rowMin = maxD + 1
            for (let j = 1; j <= lb; j++) {
                const cost = a[i - 1] === b[j - 1] ? 0 : 1
                let v = Math.min(dp[i - 1][j] + 1, dp[i][j - 1] + 1, dp[i - 1][j - 1] + cost)
                if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1])
                    v = Math.min(v, dp[i - 2][j - 2] + cost)
                dp[i][j] = v
                if (v < rowMin)
                    rowMin = v
            }
            if (rowMin > maxD)
                return maxD + 1
        }
        return dp[la][lb]
    }

    function _fuzzyWordScore(word, t) {
        if (!word || t.length < 3)
            return 0
        const maxD = t.length <= 4 ? 1 : 2
        // Check whole word and same-length prefix (handles missing/swapped letters while typing)
        const dFull = _editDist(word, t, maxD)
        if (dFull <= maxD)
            return 260 - dFull * 70
        if (word.length > t.length + 1) {
            const dPre = _editDist(word.slice(0, t.length), t, maxD)
            if (dPre <= maxD)
                return 220 - dPre * 70
        }
        return 0
    }

    // Whether `query` triggers any built-in DE/EN function synonym
    function hasIntentMatch(query) {
        const terms = String(query ?? "").trim().split(/\s+/).filter(t => t.length >= 3)
        return terms.some(t => _expandIntents(t).length > 0)
    }

    // The apps that match `query`, best first: exact/prefix/word/initials/
    // generic/keywords/exec/categories/comment, then German/English function
    // synonyms (e.g. "festplatte" → GParted, Filelight, Disks…), then
    // Damerau-Levenshtein typo tolerance, then subsequence.
    function search(query) {
        const rawTerms = String(query ?? "").trim().toLowerCase().split(/\s+/).filter(t => t.length > 0)
        if (rawTerms.length === 0)
            return apps

        const scored = []
        for (const app of apps) {
            let total = 0
            for (const rt of rawTerms) {
                const t = _normDe(rt)
                const s = _score(app, t)
                if (s <= 0) {
                    total = 0
                    break
                }
                total += s
            }
            if (total > 0)
                scored.push({ app: app, score: total + _lift(app) })
        }
        scored.sort((a, b) => b.score - a.score || a.app.name.localeCompare(b.app.name))
        return scored.map(s => s.app)
    }

    function _scoreDirect(app, t) {
        const name = app._nameNorm
        if (name === t)
            return 1000
        if (name.startsWith(t))
            return 900 - name.length
        const word = app._wordsNorm.findIndex(w => w.startsWith(t))
        if (word > 0)
            return 700 - word * 10
        if (t.length > 1 && app._initials.startsWith(t))
            return 650
        const at = name.indexOf(t)
        if (at > 0)
            return 500 - at
        if (app._genericNorm.includes(t))
            return 420
        if (app._keywordsNorm.some(k => k.includes(t)))
            return 390
        if (app._exec.includes(t))
            return 310
        if (t.length > 2 && app._categoriesNorm.includes(t))
            return 270
        if (t.length > 2 && app._commentNorm.includes(t))
            return 250
        // Typo-tolerant fuzzy match on name words & keywords
        let bestFuzz = 0
        for (const w of app._wordsNorm) {
            const fs = _fuzzyWordScore(w, t)
            if (fs > bestFuzz)
                bestFuzz = fs
        }
        if (bestFuzz > 0)
            return bestFuzz
        return _subsequence(name, t)
    }

    function _score(app, t) {
        let best = _scoreDirect(app, t)
        // Function / intent synonyms (DE ↔ EN)
        const syns = _expandIntents(t)
        if (syns.length > 0) {
            const hay = app._intentHay
            let hits = 0
            for (const syn of syns) {
                if (hay.includes(syn))
                    hits++
            }
            if (hits > 0) {
                const synScore = 360 + Math.min(180, hits * 35)
                if (synScore > best)
                    best = synScore
            }
        }
        return best
    }

    // Letters in order, the closer together the better ("fm" in "EZ File
    // Manager"); 0 when they're spread too thin to mean it.
    function _subsequence(text, t) {
        if (t.length < 2)
            return 0
        let at = -1
        let first = -1
        for (const c of t) {
            at = text.indexOf(c, at + 1)
            if (at < 0)
                return 0
            if (first < 0)
                first = at
        }
        const spread = at - first + 1 - t.length
        return spread > t.length * 3 ? 0 : 120 - spread * 4 - first
    }

    // ── Launch counts (~/.cache/quickshell/appusage.json) ────────────────────

    // How much more an app ranks for being used: by how often, on a log
    // scale, and a little for having been used today.
    function _lift(app) {
        const u = usage.counts[app.id]
        if (!u)
            return 0
        const recent = Date.now() - (usage.last[app.id] ?? 0) < 86400000 ? 25 : 0
        return Math.min(160, 40 * Math.log2(1 + u)) + recent
    }

    // For the launchers: how much an app's use weighs (0 for never, up to
    // ~185), how often it's been launched, and when last (ms, 0 for never).
    function usageWeight(app) {
        return app ? _lift(app) : 0
    }

    function launchCount(app) {
        return app ? usage.counts[app.id] ?? 0 : 0
    }

    function lastLaunched(app) {
        return app ? usage.last[app.id] ?? 0 : 0
    }

    function _countLaunch(app) {
        if (!app || !app.id)
            return
        const counts = Object.assign({}, usage.counts)
        const last = Object.assign({}, usage.last)
        counts[app.id] = (counts[app.id] ?? 0) + 1
        last[app.id] = Date.now()
        usage.counts = counts
        usage.last = last
    }

    FileView {
        id: usageFile
        path: Quickshell.env("HOME") + "/.cache/quickshell/appusage.json"
        printErrors: false
        onAdapterUpdated: usageWrite.restart()

        adapter: JsonAdapter {
            id: usage
            property var counts: ({})
            property var last: ({})
        }
    }

    Timer {
        id: usageWrite
        interval: 1000
        onTriggered: usageFile.writeAdapter()
    }

    // ── Favorites (~/.cache/quickshell/appfavorites.json) ────────────────────

    property int _favRev: 0

    readonly property var favoriteApps: {
        const rev = _favRev; // reactive dependency
        void rev;
        const ids = favData.ids || {};
        return apps.filter(a => !!ids[a.id]);
    }

    function isFavorite(app) {
        const rev = _favRev;
        void rev;
        return !!(app && app.id && favData.ids && favData.ids[app.id]);
    }

    function toggleFavorite(app) {
        if (!app || !app.id)
            return false;
        const ids = Object.assign({}, favData.ids || {});
        const nowFav = !ids[app.id];
        if (nowFav)
            ids[app.id] = true;
        else
            delete ids[app.id];
        favData.ids = ids;
        _favRev += 1;
        favWrite.restart();
        return nowFav;
    }

    FileView {
        id: favFile
        path: Quickshell.env("HOME") + "/.cache/quickshell/appfavorites.json"
        printErrors: false
        onLoaded: registry._favRev += 1
        onAdapterUpdated: favWrite.restart()

        adapter: JsonAdapter {
            id: favData
            property var ids: ({})
        }
    }

    Timer {
        id: favWrite
        interval: 200
        onTriggered: favFile.writeAdapter()
    }

    // ── The index ────────────────────────────────────────────────────────────

    // The index announces every entry of a scan on its own: build the list
    // once they've all come.
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() {
            rescan.restart()
        }
    }

    Timer {
        id: rescan
        interval: 80
        running: true
        onTriggered: registry._scan()
    }

    // Icon paths by Icon= name, as app-icons.py found them ("" = not found).
    property var _icons: ({})
    property bool _scanAgain: false

    function _scan() {
        if (iconLookup.running) {
            _scanAgain = true
            return
        }
        const names = ["application-x-executable"]
        for (const e of DesktopEntries.applications.values) {
            if (e.icon && !(e.icon in _icons) && !names.includes(e.icon))
                names.push(e.icon)
            for (const a of e.actions)
                if (a.icon && !(a.icon in _icons) && !names.includes(a.icon))
                    names.push(a.icon)
        }
        if (names.length === 1 && "application-x-executable" in _icons) {
            _publish()
            return
        }
        iconLookup.names = names
        iconLookup.command = ["python3", Quickshell.shellPath("scripts/app-icons.py")].concat(names)
        iconLookup.running = true
    }

    Process {
        id: iconLookup

        property var names: []

        stdout: StdioCollector {
            onStreamFinished: {
                const icons = Object.assign({}, registry._icons)
                for (const n of iconLookup.names)
                    icons[n] = ""
                for (const line of text.split("\n")) {
                    const tab = line.indexOf("\t")
                    if (tab > 0)
                        icons[line.slice(0, tab)] = line.slice(tab + 1)
                }
                registry._icons = icons
            }
        }

        onExited: {
            registry._publish()
            if (registry._scanAgain) {
                registry._scanAgain = false
                rescan.restart()
            }
        }
    }

    // An icon to show for Icon= `name`: its file, or the shell's own lookup
    // when the theme hasn't got it, or a generic one.
    function _iconFor(name) {
        if (!name)
            return _icons["application-x-executable"] || "application-x-executable"
        if (_icons[name])
            return _icons[name]
        if (name.startsWith("/") || Quickshell.iconPath(name, true) !== "")
            return name
        return _icons["application-x-executable"] || "application-x-executable"
    }

    function _publish() {
        const list = []
        const classes = {}
        const ids = {}
        const names = {}

        for (const e of DesktopEntries.applications.values) {
            if (hiddenIds.includes(e.id) || !e.name || e.command.length === 0)
                continue

            const icon = _iconFor(e.icon)
            const words = e.name.toLowerCase().split(/[\s\-_.,:;()\[\]\/+·]+/).filter(w => w.length > 0)
            list.push({
                id: e.id,
                name: e.name,
                genericName: e.genericName,
                comment: e.comment,
                keywords: e.keywords,
                categories: e.categories,
                icon: icon,
                iconName: e.icon,
                exec: _shellWords(e.command),
                command: e.command,
                workingDirectory: e.workingDirectory,
                terminal: e.runInTerminal,
                wmClass: e.startupClass,
                desktopId: e.id,
                actions: e.actions.filter(a => a.command.length > 0).map(a => ({
                    name: a.name,
                    icon: a.icon ? _iconFor(a.icon) : "",
                    command: a.command
                })),
                // For search().
                _name: e.name.toLowerCase(),
                _nameNorm: _normDe(e.name),
                _words: words,
                _wordsNorm: words.map(w => _normDe(w)),
                _initials: words.map(w => w[0]).join(""),
                _generic: (e.genericName || "").toLowerCase(),
                _genericNorm: _normDe(e.genericName || ""),
                _keywords: e.keywords.map(k => k.toLowerCase()),
                _keywordsNorm: e.keywords.map(k => _normDe(k)),
                _categoriesNorm: _normDe((e.categories || []).join(" ")),
                _exec: (e.id + " " + e.command.map(w => w.replace(/^.*\//, "")).join(" ")).toLowerCase(),
                _comment: (e.comment || "").toLowerCase(),
                _commentNorm: _normDe(e.comment || ""),
                _intentHay: _normDe([
                    e.name || "",
                    e.id || "",
                    e.genericName || "",
                    e.comment || "",
                    (e.keywords || []).join(" "),
                    (e.categories || []).join(" "),
                    e.command.map(w => w.replace(/^.*\//, "")).join(" ")
                ].join(" "))
            })

            if (e.startupClass)
                classes[e.startupClass.toLowerCase()] = icon
            ids[e.id.toLowerCase()] = icon
            names[e.name.toLowerCase()] = icon

            // Hard aliases for apps with messy WM_CLASS values
            if (e.name.toLowerCase().includes("visual studio code") ||
                String(e.icon).toLowerCase().includes("code")) {

                classes["code"] = icon
                classes["code-oss"] = icon
                classes["code-url-handler"] = icon
                ids["code.desktop"] = icon
                ids["code-oss.desktop"] = icon
            }
        }

        list.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base" }))
        // A rescan that changed nothing (the index rescans on any change
        // in the folders it watches) leaves the lists, and what's built on
        // them, alone.
        const key = list.map(a => [a.id, a.name, a.icon, a.exec, a.terminal, a.comment, a.actions.length].join("\u0001")).join("\n")
        if (key === _published)
            return
        _published = key
        classToIcon = classes
        desktopIdToIcon = ids
        nameToIcon = names
        apps = list
        ready()
    }

    property string _published: ""
}
