# dhr-launcher: the trie launcher, standalone

Ported from `ooNyxoo/umbriel-dots/.config/quickshell/dhr-launcher` (upstream `dhrruvsharma/shell`, GPL-3.0). Only the **trie** style is
included: app names grow out of a seed at the left edge, one letter to a branch.
The wheel and card-catalogue styles are left out (they depend on that shell's lock-screen themes).

## Install
1. Packages: `quickshell` (gives you `qs`), `python`, and the font
   `ttf-material-symbols-variable` (AUR) for the icons.
2. Copy this folder to `~/.config/quickshell/dhr-launcher`.
3. Noctalia colors: copy `dhr-colors.json.tmpl` to `~/.config/noctalia/templates/` and add
   to Noctalia's config:

       [theme.templates.user.dhr_launcher]
       input_path = "$XDG_CONFIG_HOME/noctalia/templates/dhr-colors.json.tmpl"
       output_path = "$XDG_CONFIG_HOME/quickshell/dhr-launcher/colors/Colors.json"

   Without it the launcher uses its built-in purple fallback palette.
4. Umbriel `config.toml`:

       [general]
       autostart = ["noctalia", "/usr/bin/kdeconnectd", "qs -c dhr-launcher"]

   `kbinds.toml`:

       "Mod+D" = "spawn qs -c dhr-launcher ipc call launcherWindow toggle"

Test first with `qs -c dhr-launcher` in a terminal to see QML errors.

## Tweaks
- `services/BarLayout.qml`: pixels to keep free at each edge (set the one your Noctalia bar uses).
- `modules/control/ControlStyle.qml`: fonts, and the three wording strings.
- `services/DesktopTheme.qml`: which palette colors are the two accents.
- Usage counts live in `~/.cache/quickshell/appusage.json` (most-used branches grow thickest).
