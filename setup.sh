#!/usr/bin/env bash
# Cutefish GTK + Qt 5 theming fix installer.
#
# What this sets up (see README.md for details):
#   * GTK apps: Adwaita theme, dark while Cutefish is in dark mode.
#   * MacTahoe icons (light/dark variants, downloaded from GitHub) for
#     GTK apps, Qt apps and the Cutefish shell.
#   * GTK apps: Cutefish-matched dark palette + macOS traffic-light buttons.
#   * Qt 5 apps: cutefish platform-theme shim (delegates to the GTK3 theme,
#     live light/dark switching).
#   * Dock Launchpad button: real macOS Launchpad icon (original backed up).
#   * Wine apps: Cutefish title bars, light/dark following, MacTahoe
#     folder/file icons inside Wine.
#
# Undo everything with ./setup.sh --restore
# (or just the dock Launchpad icon with ./setup.sh --restore-launchpad).
#
# Safe to re-run.  Environment knobs:
#   FORCE_ICONS=1   re-download/reinstall MacTahoe icons even if present
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$ROOT/files"
ICON_REPO="vinceliuice/MacTahoe-icon-theme"
ICON_TAG_FALLBACK="2026-09-10"

log() { printf '\n==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v tar >/dev/null || die "tar not found"

# Per-user files go under $HOME, so running the whole script as root would
# install into /root.  Run it as your normal user (it sudoes where needed).
if [ "$(id -u)" -eq 0 ] && [ -z "${ALLOW_ROOT:-}" ]; then
    die "run as your normal user, not root (or set ALLOW_ROOT=1 to override)"
fi

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    command -v sudo >/dev/null || die "sudo not found and not running as root"
    SUDO="sudo"
fi

# Optional restore modes, then exit:
#   --restore-launchpad  only the dock Launchpad icon (from its backup)
#   --restore            undo everything this script installed
RESTORE_MODE=none
for arg in "$@"; do
    case "$arg" in
        --restore-launchpad) RESTORE_MODE=launchpad ;;
        --restore) RESTORE_MODE=full ;;
        -h|--help)
            printf 'Usage: %s [--restore|--restore-launchpad]\n' "$0"
            exit 0
            ;;
        *) die "unknown argument: $arg (try --restore)" ;;
    esac
done

restore_launchpad() {
    SHELL_LAUNCHPAD=/usr/share/cutefish-compositor/shell/launchpad.svg
    if [ -f "$SHELL_LAUNCHPAD.bak-cutefish-fix" ]; then
        $SUDO mv "$SHELL_LAUNCHPAD.bak-cutefish-fix" "$SHELL_LAUNCHPAD"
        rm -f "$HOME/.local/share/cutefish-compositor/shell/launchpad.svg"
        log "Restored original Launchpad icon (restart your session to see it)"
    else
        warn "No Launchpad backup at $SHELL_LAUNCHPAD.bak-cutefish-fix; nothing to restore"
    fi
}

if [ "$RESTORE_MODE" != none ]; then
    if [ "$RESTORE_MODE" = full ]; then
        log "Restoring everything this setup installed"

        # Stop the guard first so it cannot re-apply settings while restoring.
        systemctl --user disable --now cutefish-gtk-appearance-fix.path >/dev/null 2>&1 || true
        rm -f "$HOME/.config/systemd/user/cutefish-gtk-appearance-fix.path" \
              "$HOME/.config/systemd/user/cutefish-gtk-appearance-fix.service" \
              "$HOME/.local/bin/cutefish-gtk-appearance-fix"
        systemctl --user daemon-reload >/dev/null 2>&1 || true
        log "Appearance guard removed"

        # Wine: theme state, custom theme, icons and DLL backups out;
        # stock registry defaults back (best-effort).
        rm -rf "$HOME/.local/share/wine-theme"
        WINEPREFIX="${WINEPREFIX:-$HOME/.wine}"
        WINEUSER="$(id -un)"
        if command -v wine >/dev/null 2>&1 && [ -d "$WINEPREFIX/drive_c" ]; then
            timeout 10 wineserver -k >/dev/null 2>&1 || true
            sleep 1
            for d in "$WINEPREFIX/drive_c/windows/system32" \
                     "$WINEPREFIX/drive_c/windows/syswow64"; do
                [ -f "$d/shell32.dll.bak-before-folder-icons" ] \
                    && mv "$d/shell32.dll.bak-before-folder-icons" "$d/shell32.dll"
            done
            for d in /opt/wine-devel/lib/wine/x86_64-windows \
                     /opt/wine-devel/lib/wine/i386-windows; do
                [ -f "$d/shell32.dll.bak-before-folder-icons" ] \
                    && $SUDO mv "$d/shell32.dll.bak-before-folder-icons" "$d/shell32.dll" || true
            done
            rm -rf "$WINEPREFIX/drive_c/windows/resources/themes/customblack" \
                   "$WINEPREFIX/drive_c/users/$WINEUSER/icons"
            TMPR="$(mktemp)"
            sed "s/@USER@/$WINEUSER/g" "$FILES/wine/restore.reg" > "$TMPR"
            WINEPREFIX="$WINEPREFIX" timeout 120 wine regedit /s "$TMPR" >/dev/null 2>&1 || true
            timeout 10 wineserver -k >/dev/null 2>&1 || true
            rm -f "$TMPR"
            log "Wine setup removed (stock registry defaults restored)"
        fi

        restore_launchpad

        # Qt 5 shim plugin
        for d in /usr/lib/x86_64-linux-gnu/qt5/plugins/platformthemes \
                 /usr/lib/qt5/plugins/platformthemes; do
            [ -f "$d/libcutefishplatformtheme.so" ] && $SUDO rm -f "$d/libcutefishplatformtheme.so"
        done
        log "Qt 5 shim removed"

        # GTK CSS + settings: latest backup back into place, else remove
        # the files this setup created.
        for v in 3.0 4.0; do
            dir="$HOME/.config/gtk-$v"
            for f in gtk.css settings.ini; do
                bak="$(ls -t "$dir/$f".bak-* 2>/dev/null | head -n 1 || true)"
                if [ -n "$bak" ] && [ -f "$bak" ]; then
                    mv "$bak" "$dir/$f"
                    log "Restored $dir/$f from $bak"
                else
                    rm -f "$dir/$f"
                fi
            done
            rm -f "$dir/cutefish-dark.css"
        done

        # Shell/Qt 6 icon theme back to Cutefish, then schema defaults.
        gdbus call --session --dest org.cutefish.Services \
            --object-path /org/cutefish/Services/Appearance \
            --method org.cutefish.Services.Appearance.setIconTheme \
            Cutefish >/dev/null 2>&1 || true
        export GSETTINGS_BACKEND=keyfile
        gsettings reset org.gnome.desktop.interface gtk-theme >/dev/null 2>&1 || true
        gsettings reset org.gnome.desktop.interface icon-theme >/dev/null 2>&1 || true
        gsettings reset org.gnome.desktop.interface color-scheme >/dev/null 2>&1 || true
        log "Icon theme and GTK settings reset (Cutefish services re-applies its own defaults on next login/appearance change)"

        # MacTahoe icons downloaded by this setup
        for variant in MacTahoe MacTahoe-light MacTahoe-dark; do
            rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/icons/$variant"
        done
        log "MacTahoe icon themes removed"
    else
        restore_launchpad
    fi
    log "Restore complete"
    exit 0
fi

# --------------------------------------------------------------------------
# 1. Packages: the GTK3 platform theme plugin for Qt 5 (the shim delegates
#    to it).  The GTK theme itself is the built-in Adwaita, nothing to fetch.
# --------------------------------------------------------------------------
if command -v apt-get >/dev/null && ! dpkg -s qt5-gtk-platformtheme >/dev/null 2>&1; then
    log "Installing qt5-gtk-platformtheme"
    $SUDO apt-get update -qq || warn "apt-get update failed; continuing"
    $SUDO apt-get install -y -qq --no-install-recommends \
        qt5-gtk-platformtheme curl ca-certificates \
        || warn "package install failed; the Qt 5 shim needs qt5-gtk-platformtheme at runtime"
fi

# --------------------------------------------------------------------------
# 2. MacTahoe icons from GitHub (latest release tarball -> upstream installer)
# --------------------------------------------------------------------------
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons"
if [ -d "$ICON_DIR/MacTahoe-dark" ] && [ -z "${FORCE_ICONS:-}" ]; then
    log "MacTahoe icons already present in $ICON_DIR, skipping download (FORCE_ICONS=1 to reinstall)"
else
    log "Downloading MacTahoe icon theme from GitHub ($ICON_REPO)"
    command -v curl >/dev/null || command -v wget >/dev/null \
        || die "need curl or wget to download the icon theme"
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT

    TAG=""
    if command -v curl >/dev/null; then
        TAG="$(curl -fsSL "https://api.github.com/repos/${ICON_REPO}/releases/latest" 2>/dev/null \
            | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)" || true
    fi
    [ -n "$TAG" ] || TAG="$ICON_TAG_FALLBACK"
    URL="https://github.com/${ICON_REPO}/archive/refs/tags/${TAG}.tar.gz"
    log "Fetching $URL"
    if command -v curl >/dev/null; then
        curl -fL --retry 3 -o "$TMP/repo.tar.gz" "$URL"
    else
        wget -O "$TMP/repo.tar.gz" "$URL"
    fi
    tar -xzf "$TMP/repo.tar.gz" -C "$TMP"
    SRC="$(find "$TMP" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [ -n "$SRC" ] && [ -f "$SRC/install.sh" ] \
        || die "upstream install.sh not found in downloaded archive"
    bash "$SRC/install.sh" -t default
    [ -d "$ICON_DIR/MacTahoe-dark" ] \
        || die "MacTahoe-dark was not installed to $ICON_DIR"
    log "MacTahoe icons installed to $ICON_DIR"
fi

# --------------------------------------------------------------------------
# 2b. Fill in Cutefish's own app icons, which MacTahoe does not ship
#     (cutefish-clock, cutefish-overview, cutefish-preview, ...).
# --------------------------------------------------------------------------
log "Filling missing Cutefish app icons in MacTahoe themes"
CUTE_ICONS=/usr/share/icons/Cutefish
if [ -d "$CUTE_ICONS/apps/scalable" ]; then
    for variant in MacTahoe MacTahoe-light MacTahoe-dark; do
        [ -d "$ICON_DIR/$variant" ] || continue
        dest="$ICON_DIR/$variant/apps/scalable"
        mkdir -p "$dest"
        for d in /usr/share/applications/cutefish-*.desktop; do
            [ -f "$d" ] || continue
            n="$(sed -n 's/^Icon=//p' "$d" | head -n 1)"
            [ -n "$n" ] || continue
            case "$n" in /*) continue;; esac
            if ! find "$ICON_DIR/$variant" -name "$n.*" -print -quit | grep -q .; then
                if [ -f "$CUTE_ICONS/apps/scalable/$n.svg" ]; then
                    cp "$CUTE_ICONS/apps/scalable/$n.svg" "$dest/$n.svg"
                elif [ -f "$CUTE_ICONS/apps/scalable/$n.png" ]; then
                    cp "$CUTE_ICONS/apps/scalable/$n.png" "$dest/$n.png"
                fi
            fi
        done
        idx="$ICON_DIR/$variant/index.theme"
        if [ -f "$idx" ] && ! grep -q 'Cutefish' "$idx"; then
            sed -i -E 's/^Inherits=(.+)$/Inherits=\1,Cutefish/' "$idx"
        fi
        command -v gtk-update-icon-cache >/dev/null \
            && gtk-update-icon-cache -q "$ICON_DIR/$variant" || true
    done
fi

# Dynamic calendar icon: Cutefish's toolkit IconLoader redraws icons found
# in a sibling "scalable@dated" directory with today's date (weekday + day
# number), refreshed by a midnight timer.  MacTahoe ships only a static
# calendar icon, so install Cutefish's dated template (as both calendar
# and office-calendar) into every MacTahoe variant to keep the dock and
# launchpad calendar icon dynamic.
DATED_SRC=/usr/share/icons/Cutefish/apps/scalable@dated/calendar.svg
if [ -f "$DATED_SRC" ]; then
    for variant in MacTahoe MacTahoe-light MacTahoe-dark; do
        [ -d "$ICON_DIR/$variant/apps/scalable" ] || continue
        dest="$ICON_DIR/$variant/apps/scalable@dated"
        mkdir -p "$dest"
        cp "$DATED_SRC" "$dest/calendar.svg"
        cp "$DATED_SRC" "$dest/office-calendar.svg"
    done
fi

# --------------------------------------------------------------------------
# 3. Appearance guard: stops Cutefish from resetting GTK to a light theme /
#    Cutefish icons.  Follows Cutefish's own DarkMode setting.
# --------------------------------------------------------------------------
log "Installing appearance guard"
install -Dm755 "$FILES/guard/cutefish-gtk-appearance-fix" \
    "$HOME/.local/bin/cutefish-gtk-appearance-fix"
install -Dm644 "$FILES/guard/cutefish-gtk-appearance-fix.service" \
    "$HOME/.config/systemd/user/cutefish-gtk-appearance-fix.service"
install -Dm644 "$FILES/guard/cutefish-gtk-appearance-fix.path" \
    "$HOME/.config/systemd/user/cutefish-gtk-appearance-fix.path"
systemctl --user daemon-reload
systemctl --user enable --now cutefish-gtk-appearance-fix.path
systemctl --user start cutefish-gtk-appearance-fix.service || true

# --------------------------------------------------------------------------
# 3b. Wine apps: Cutefish title bars (X11-first graphics; Wine's Wayland
#     driver has no server-side decorations), light/dark following via
#     the guard (files/wine/{dark,light}.reg), MacTahoe folder/file
#     icons inside Wine (shell32.dll resources + per-type DefaultIcon
#     associations) and a custom dark msstyles with light button text.
#     Best-effort: skipped with a warning when Wine or the Python
#     libraries are unavailable. Close Wine apps first (DLLs edited).
# --------------------------------------------------------------------------
if command -v wine >/dev/null 2>&1; then
    log "Setting up Wine decorations, theme following and icons"
    mkdir -p "$HOME/.local/share/wine-theme"
    install -m644 "$FILES/wine/dark.reg" "$FILES/wine/light.reg" \
        "$HOME/.local/share/wine-theme/"
    rm -f "$HOME/.local/share/wine-theme/state"
    WINEPREFIX="${WINEPREFIX:-$HOME/.wine}"
    WINEUSER="$(id -un)"
    if [ -d "$WINEPREFIX/drive_c" ]; then
        mkdir -p "$WINEPREFIX/drive_c/users/$WINEUSER/icons"
        cp "$FILES/wine/icons/"*.ico "$WINEPREFIX/drive_c/users/$WINEUSER/icons/" 2>/dev/null || true
        TMPREG="$(mktemp)"
        sed "s/@USER@/$WINEUSER/g" "$FILES/wine/base.reg" > "$TMPREG"
        WINEPREFIX="$WINEPREFIX" timeout 120 wine regedit /s "$TMPREG" >/dev/null 2>&1 \
            || warn "Wine base registry import failed (continuing)"
        rm -f "$TMPREG"
        if ! python3 -c 'import pefile, PIL, cairosvg' 2>/dev/null; then
            if command -v apt-get >/dev/null; then
                $SUDO apt-get install -y -qq python3-pefile python3-pil python3-cairosvg \
                    || warn "Python library install failed; skipping Wine icon edits"
            else
                warn "python3-pefile/PIL/cairosvg not available; skipping Wine icon edits"
            fi
        fi
        if python3 -c 'import pefile, PIL, cairosvg' 2>/dev/null; then
            timeout 10 wineserver -k >/dev/null 2>&1 || true
            sleep 1
            for dll in "$WINEPREFIX/drive_c/windows/system32/shell32.dll" \
                       "$WINEPREFIX/drive_c/windows/syswow64/shell32.dll"; do
                [ -f "$dll" ] && python3 "$FILES/wine/edit_shell32_icons.py" "$dll" \
                    || warn "no $dll in prefix; skipping its icon edit"
            done
            python3 "$FILES/wine/edit_msstyles.py" "$WINEPREFIX" \
                || warn "custom msstyles build failed; dark Wine dialogs keep stock button colors"
            for d in /opt/wine-devel/lib/wine/x86_64-windows \
                     /opt/wine-devel/lib/wine/i386-windows; do
                [ -f "$d/shell32.dll" ] || continue
                $SUDO cp -n "$d/shell32.dll" "$d/shell32.dll.bak-before-folder-icons" 2>/dev/null || true
                OPTTMP="$(mktemp -d)"
                if cp "$d/shell32.dll" "$OPTTMP/shell32.dll" 2>/dev/null; then
                    if python3 "$FILES/wine/edit_shell32_icons.py" "$OPTTMP/shell32.dll"; then
                        $SUDO mv "$OPTTMP/shell32.dll" "$d/shell32.dll" 2>/dev/null \
                            || warn "could not install edited $d/shell32.dll"
                    fi
                fi
                rm -rf "$OPTTMP"
            done
        fi
    else
        warn "$WINEPREFIX/drive_c not found; run any Wine app once to create the prefix, then re-run setup for the Wine parts"
    fi
else
    log "Wine not found; skipping Wine setup"
fi

# --------------------------------------------------------------------------
# 4. GTK CSS overrides: Cutefish-matched palette + traffic-light buttons.
# --------------------------------------------------------------------------
log "Installing GTK CSS overrides"
STAMP="$(date +%Y%m%d-%H%M%S)"
for v in 3.0 4.0; do
    dir="$HOME/.config/gtk-$v"
    mkdir -p "$dir"
    install -m644 "$FILES/gtk-$v/cutefish-dark.css" "$dir/cutefish-dark.css"

    css="$dir/gtk.css"
    [ -f "$css" ] || : > "$css"
    import_line="@import url(\"file://$dir/cutefish-dark.css\");"
    if ! grep -qxF "$import_line" "$css"; then
        [ -s "$css" ] && cp -a "$css" "$css.bak-$STAMP" || true
        [ -f "$dir/settings.ini" ] && cp -a "$dir/settings.ini" "$dir/settings.ini.bak-$STAMP" || true
        # Keep Cutefish's own window-decoration tweaks if it ships any.
        syscss="/usr/share/cutefish-services/gtk/gtk-$v.css"
        if [ -f "$syscss" ] && ! grep -qF "$syscss" "$css"; then
            printf '@import url("file://%s");\n' "$syscss" >> "$css"
        fi
        printf '%s\n' "$import_line" >> "$css"
        log "Updated $css"
    fi
done

# --------------------------------------------------------------------------
# 5. Apply GTK settings for the current Cutefish light/dark state.
# --------------------------------------------------------------------------
log "Applying GTK settings (Adwaita, MacTahoe-dark icons)"
"$HOME/.local/bin/cutefish-gtk-appearance-fix"

# --------------------------------------------------------------------------
# 6. Qt 5 platform-theme shim (Qt 6 plugin dir is a different path and is
#    deliberately not touched).
# --------------------------------------------------------------------------
log "Installing Qt 5 platform-theme shim"
PLUGIN_DIR=""
for d in /usr/lib/x86_64-linux-gnu/qt5/plugins/platformthemes \
         /usr/lib/qt5/plugins/platformthemes; do
    [ -d "$d" ] && { PLUGIN_DIR="$d"; break; }
done
if [ -z "$PLUGIN_DIR" ]; then
    found="$(find /usr -name libqgtk3.so -print -quit 2>/dev/null || true)"
    [ -n "$found" ] && PLUGIN_DIR="$(dirname "$found")"
fi
if [ -n "$PLUGIN_DIR" ] && [ -d "$PLUGIN_DIR" ]; then
    $SUDO install -m644 "$FILES/qt5-plugin/libcutefishplatformtheme.so" \
        "$PLUGIN_DIR/libcutefishplatformtheme.so"
    log "Installed $PLUGIN_DIR/libcutefishplatformtheme.so"
else
    warn "Qt 5 platform-theme directory not found (is qtbase5 / qt5-gtk-platformtheme installed?); skipping Qt 5 shim"
fi

# --------------------------------------------------------------------------
# 7. Real macOS Launchpad icon for the dock's Launchpad button.
#    The shell loads cutefish-compositor/shell/launchpad.svg at startup
#    (the rocket icon), so replace that file (keeping a backup of the
#    original); also install it under the theme names other toolkits use.
#    A session restart (log out/in) is needed for the dock to pick it up.
# --------------------------------------------------------------------------
log "Installing macOS Launchpad icon"
for variant in MacTahoe MacTahoe-light MacTahoe-dark; do
    dest="$ICON_DIR/$variant/apps/scalable"
    [ -d "$ICON_DIR/$variant" ] || continue
    mkdir -p "$dest"
    cp "$FILES/icons/launchpad-real.svg" "$dest/cutefish-launchpad.svg"
    cp "$FILES/icons/launchpad-real.svg" "$dest/launchpad.svg"
    cp "$FILES/icons/launchpad-main.png" "$dest/cutefish-launchpad.png"
    cp "$FILES/icons/launchpad-main.png" "$dest/launchpad.png"
    command -v gtk-update-icon-cache >/dev/null \
        && gtk-update-icon-cache -q "$ICON_DIR/$variant" || true
done
mkdir -p "$HOME/.local/share/cutefish-compositor/shell"
cp "$FILES/icons/launchpad-real.svg" \
    "$HOME/.local/share/cutefish-compositor/shell/launchpad.svg"
SHELL_LAUNCHPAD=/usr/share/cutefish-compositor/shell/launchpad.svg
if [ -f "$SHELL_LAUNCHPAD" ]; then
    if [ ! -f "$SHELL_LAUNCHPAD.bak-cutefish-fix" ]; then
        $SUDO cp -a "$SHELL_LAUNCHPAD" "$SHELL_LAUNCHPAD.bak-cutefish-fix"
    fi
    $SUDO install -m644 "$FILES/icons/launchpad-real.svg" "$SHELL_LAUNCHPAD"
    log "Replaced $SHELL_LAUNCHPAD (original backed up alongside)"
fi

# --------------------------------------------------------------------------
log "Done"
printf 'GTK settings: %s\n' "$(grep -hE 'gtk-theme-name|gtk-icon-theme-name|prefer-dark' \
    "$HOME/.config/gtk-3.0/settings.ini" 2>/dev/null | tr '\n' ' ')"
cat <<'EOF'

Reopen GTK and Qt 5 apps to pick up the changes.
Restart your Cutefish session (log out/in) for the dock Launchpad icon to refresh.
The Cutefish shell, Qt 6 apps and window buttons also use MacTahoe
(light/dark variant follows the mode, set by the appearance guard).
Toggle dark mode in Cutefish Settings: GTK, Qt 6 and Qt 5 all follow live.
EOF
