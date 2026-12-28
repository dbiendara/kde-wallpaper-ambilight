pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    // Parse the live Material-You theme JSON (~/.cache/midikontrol-osd-theme.json)
    readonly property var _colorsData: {
        const text = colorsFile.text();
        if (!text || !text.trim()) return {};
        try {
            return JSON.parse(text);
        } catch (e) {
            console.warn("Failed to parse theme JSON:", e);
            return {};
        }
    }

    function _solid(c, fallback) {
        if (!c) return fallback;
        const q = Qt.color(c);
        return Qt.rgba(q.r, q.g, q.b, 1.0).toString();
    }

    readonly property string _osdBg: _solid(_colorsData.osd_bg, "#141218")
    readonly property string _osdAccent: _solid(_colorsData.osd_accent, "#d0bcfe")
    readonly property string _osdSecondary: _solid(_colorsData.osd_secondary, "#ccc2db")
    readonly property string _osdText: _solid(_colorsData.osd_text, "#e6e0e9")
    readonly property string _osdMuted: _solid(_colorsData.osd_muted_text, "#cac4cf")
    readonly property string _osdBorder: _solid(_colorsData.osd_border, "#948f99")
    readonly property string _osdMute: _solid(_colorsData.osd_mute, "#ffb4ab")

    // Color properties – mapped from midikontrol-osd-theme.json with Material You fallback
    property string background:                _colorsData.background                ?? _osdBg
    property string error:                     _colorsData.error                     ?? _osdMute
    property string error_container:           _colorsData.error_container           ?? "#93000a"
    property string inverse_on_surface:        _colorsData.inverse_on_surface        ?? "#322f35"
    property string inverse_primary:           _colorsData.inverse_primary           ?? _osdAccent
    property string inverse_surface:           _colorsData.inverse_surface           ?? _osdText
    property string on_background:             _colorsData.on_background             ?? _osdText
    property string on_error:                  _colorsData.on_error                  ?? "#690005"
    property string on_error_container:        _colorsData.on_error_container        ?? "#ffdad6"
    property string on_primary:                _colorsData.on_primary                ?? "#1c1220"
    property string on_primary_container:      _colorsData.on_primary_container      ?? _osdText
    property string on_primary_fixed:          _colorsData.on_primary_fixed          ?? "#210f47"
    property string on_primary_fixed_variant:  _colorsData.on_primary_fixed_variant  ?? _osdAccent
    property string on_secondary:              _colorsData.on_secondary              ?? "#332d41"
    property string on_secondary_container:    _colorsData.on_secondary_container    ?? _osdText
    property string on_secondary_fixed:        _colorsData.on_secondary_fixed        ?? "#1e192b"
    property string on_secondary_fixed_variant:_colorsData.on_secondary_fixed_variant?? _osdSecondary
    property string on_surface:                 _colorsData.on_surface                ?? _osdText
    property string on_surface_variant:         _colorsData.on_surface_variant        ?? _osdMuted
    property string on_tertiary:                _colorsData.on_tertiary                ?? "#4a2532"
    property string on_tertiary_container:      _colorsData.on_tertiary_container      ?? _osdText
    property string on_tertiary_fixed:          _colorsData.on_tertiary_fixed          ?? "#31101d"
    property string on_tertiary_fixed_variant:  _colorsData.on_tertiary_fixed_variant  ?? _osdSecondary
    property string outline:                     _colorsData.outline                     ?? _osdBorder
    property string outline_variant:             _colorsData.outline_variant             ?? _osdBorder
    property string primary:                     _colorsData.primary                     ?? _osdAccent
    property string primary_container:           _colorsData.primary_container           ?? _osdAccent
    property string primary_fixed:               _colorsData.primary_fixed               ?? _osdText
    property string primary_fixed_dim:           _colorsData.primary_fixed_dim           ?? _osdAccent
    property string scrim:                        _colorsData.scrim                        ?? "#000000"
    property string secondary:                    _colorsData.secondary                    ?? _osdSecondary
    property string secondary_container:          _colorsData.secondary_container          ?? _osdBorder
    property string secondary_fixed:              _colorsData.secondary_fixed              ?? _osdText
    property string secondary_fixed_dim:          _colorsData.secondary_fixed_dim          ?? _osdSecondary
    property string shadow:                        _colorsData.shadow                        ?? "#000000"
    property string source_color:                  _colorsData.source_color                  ?? _osdAccent
    property string surface:                       _colorsData.surface                       ?? _osdBg
    property string surface_bright:                _colorsData.surface_bright                ?? "#3b383e"
    property string surface_container:             _colorsData.surface_container             ?? _osdBg
    property string surface_container_high:        _colorsData.surface_container_high        ?? _osdBg
    property string surface_container_highest:     _colorsData.surface_container_highest     ?? _osdBg
    property string surface_container_low:         _colorsData.surface_container_low         ?? _osdBg
    property string surface_container_lowest:      _colorsData.surface_container_lowest      ?? "#0f0d13"
    property string surface_dim:                   _colorsData.surface_dim                   ?? _osdBg
    property string surface_tint:                  _colorsData.surface_tint                  ?? _osdAccent
    property string surface_variant:               _colorsData.surface_variant               ?? _osdBorder
    property string tertiary:                       _colorsData.tertiary                       ?? _osdSecondary
    property string tertiary_container:             _colorsData.tertiary_container             ?? _osdBorder
    property string tertiary_fixed:                 _colorsData.tertiary_fixed                 ?? _osdText
    property string tertiary_fixed_dim:             _colorsData.tertiary_fixed_dim             ?? _osdSecondary

    // Semantic aliases used by the workspace disc (zesis-style naming)
    readonly property string accent:      primary
    readonly property string onAccent:    on_primary
    readonly property string surfaceHigh: surface_container_high
    readonly property string text:        on_surface
    readonly property string bg:          background

    function reloadTheme() {
        colorsFile.reload();
    }

    // Return a copy of `base` with its alpha multiplied by `a` (0..1)
    function withAlpha(base, a) {
        const c = Qt.color(base)
        return Qt.rgba(c.r, c.g, c.b, c.a * a)
    }

    // Timer to debounce reloads and avoid multiple rapid updates
    Timer {
        id: reloadTimer
        interval: 100
        onTriggered: colorsFile.reload()
    }

    // File viewer – watches Dennis's live Material-You theme JSON
    FileView {
        id: colorsFile
        path: (Quickshell.env("HOME") || "/home/dennis") + "/.cache/midikontrol-osd-theme.json"
        printErrors: false
        watchChanges: true
        onFileChanged: reloadTimer.restart()
    }
}