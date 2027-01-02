# Cutefish GTK + Qt 5 theming fix

Makes GTK, Qt 5 and Wine apps follow Cutefish’s light/dark mode, with
MacTahoe icons for GTK/Qt apps and the Cutefish shell, with the
light/dark variant following the mode (MacTahoe-light / MacTahoe-dark).

## Install

```sh
tar xzf cutefish-gtk-qt5-fix.tar.gz
cd cutefish-gtk-qt5-fix
./setup.sh            # asks for sudo once (apt + Qt 5 plugin dir)
FORCE_ICONS=1 ./setup.sh   # optional: re-download icons
```

Re-running `setup.sh` is safe. GTK/Qt 5 apps that are already running
need to be reopened once to pick up the theme.

## What it does

1. **Icons (GitHub):** downloads the latest
   [`vinceliuice/MacTahoe-icon-theme`](https://github.com/vinceliuice/MacTahoe-icon-theme)
   release tarball and installs `MacTahoe`, `MacTahoe-light` and
   `MacTahoe-dark` to `~/.local/share/icons` via the upstream installer.
   Skipped if `MacTahoe-dark` is already present. Cutefish’s own app
   icons (clock, overview, preview, …), which MacTahoe does not ship,
   are copied in from the Cutefish theme, and Cutefish is added as an
   `Inherits` fallback in each MacTahoe variant. The calendar icon stays
   dynamic: Cutefish’s dated-icon template is installed into each
   variant’s `apps/scalable@dated/`, so the dock/launchpad calendar
   shows today’s weekday and day number.
2. **GTK theme:** uses the built-in Adwaita theme (there is no file to
   download). The bug being fixed: Cutefish set the GTK theme name to
   `Adwaita-dark`, which does not exist as a GTK 3 theme, so GTK apps
   fell back to light. Correct setup is `Adwaita` +
   `gtk-application-prefer-dark-theme` following Cutefish’s DarkMode.
3. **Guard:** `~/.local/bin/cutefish-gtk-appearance-fix` (+ a systemd
   user path unit) re-applies the GTK settings whenever Cutefish tries
   to reset them, and follows light/dark toggles.
4. **GTK CSS:** `~/.config/gtk-{3,4}.0/cutefish-dark.css` — dark palette
   matched to Cutefish (`#2c2c2d` windows, `#2b8ada` accent) plus
   macOS-style traffic-light window buttons (13 px, glyph on hover).
5. **Launchpad icon:** the dock’s Launchpad button (Cutefish’s rocket)
   is replaced with the classic macOS Launchpad icon (dark plate with a
   colorful 3×3 grid; artwork via macosicons.com). It is installed as
   `cutefish-launchpad`/`launchpad` theme icons and over the shell’s
   bundled `cutefish-compositor/shell/launchpad.svg` (original kept as
   `launchpad.svg.bak-cutefish-fix`). Log out/in once so the shell,
   which loads that file at startup, picks it up.
6. **Qt 5 shim:** Cutefish ships a Qt 6 platform theme only, so Qt 5
   ignored `QT_QPA_PLATFORMTHEME=cutefish` and stayed light Fusion.
   `files/qt5-plugin/libcutefishplatformtheme.so` advertises the
   `cutefish` key to Qt 5, delegates fonts/icons to the GTK3 theme
   (`qt5-gtk-platformtheme` package, installed by `setup.sh`), supplies
   the palette itself, and updates live on light/dark toggles.

7. **Wine apps:** forces Wine's X11 driver first so Cutefish draws the
   title bars (Wine's Wayland driver has no server-side decorations),
   follows light/dark via the guard's Wine section (themed Black scheme
   in dark mode from a custom `customblack.msstyles` built from the
   stock Windows 10 theme, white dialog face in light mode), and uses
   MacTahoe folder/file icons inside Wine (shell32.dll icons and
   per-type `DefaultIcon` associations for C/Java/Python/Rust/TS).
   Needs `wine` and `python3-pefile` (setup installs it via apt when
   available); Wine apps must be closed while setup runs its DLL
   edits, and reopened after a theme toggle.

## Optional demo

`files/demo/qt_demo.py` shows Qt 5 vs Qt 6 theming side by side
(needs `python3-pyqt5` / `python3-pyqt6`, not installed by setup):

```sh
python3 files/demo/qt_demo.py 6
python3 files/demo/qt_demo.py 5   # with python3-pyqt5 installed
```

## Rebuilding the Qt 5 shim

Source: `files/qt5-plugin/cutefishplugin.cpp`. On Debian/Ubuntu:

```sh
sudo apt install qtbase5-dev qtbase5-private-dev qtbase5-dev-tools g++
DEV=/usr/include/x86_64-linux-gnu/qt5
moc -I$DEV -I$DEV/QtCore -I$DEV/QtGui -I$DEV/QtGui/5.15.15 \
    -I$DEV/QtGui/5.15.15/QtGui -I$DEV/QtCore/5.15.15 \
    -I$DEV/QtCore/5.15.15/QtCore cutefishplugin.cpp -o moc_cutefishplugin.cpp
g++ -std=c++17 -fPIC -shared -O2 -I$DEV -I$DEV/QtCore -I$DEV/QtGui \
    -I$DEV/QtGui/5.15.15 -I$DEV/QtGui/5.15.15/QtGui \
    -I$DEV/QtCore/5.15.15 -I$DEV/QtCore/5.15.15/QtCore \
    cutefishplugin.cpp -o libcutefishplatformtheme.so \
    -l:libQt5Gui.so.5 -l:libQt5Core.so.5 -l:libgtk-3.so.0 -l:libgobject-2.0.so.0
sudo install -m644 libcutefishplatformtheme.so \
    /usr/lib/x86_64-linux-gnu/qt5/plugins/platformthemes/
```

## Undo

```sh
./setup.sh --restore   # undo everything installed by setup.sh
# or, just the dock Launchpad icon:
./setup.sh --restore-launchpad
```
