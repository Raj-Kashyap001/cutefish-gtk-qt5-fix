// Qt 5 platform-theme shim for Cutefish.
//
// Cutefish ships a Qt 6 platform theme (libcutefishplatformtheme.so in the
// Qt 6 plugin dir) and the session exports QT_QPA_PLATFORMTHEME=cutefish for
// every app.  There is no Qt 5 equivalent, so Qt 5 apps fall back to the
// light Fusion palette.  This plugin advertises the "cutefish" key to Qt 5
// and forwards theme creation to the GTK3 theme (fonts, icon theme, hints),
// wrapping it to supply a palette derived from the GTK theme colors.  That
// makes Qt 5 follow the same settings as GTK apps: Adwaita dark while
// Cutefish is in dark mode, MacTahoe-dark icons, and the Cutefish-matched
// colors from ~/.config/gtk-3.0/cutefish-dark.css.

#include <QtGui/qpa/qplatformthemeplugin.h>
#include <QtGui/qpa/qplatformtheme.h>
#include <QtGui/qguiapplication.h>
#include <QtGui/qpa/qplatformdialoghelper.h>
#include <QtGui/qpa/qplatformsystemtrayicon.h>
#include <QtGui/qpa/qplatformmenu.h>
#include <QtGui/qpalette.h>
#include <QtGui/qfont.h>
#include <QtGui/qicon.h>
#include <QtGui/qpixmap.h>
#include <QtGui/qkeysequence.h>
#include <QtCore/qsettings.h>
#include <QtCore/qfileinfo.h>
#include <QtCore/qdatetime.h>
#include <QtCore/qdir.h>
#include <QtCore/qfilesystemwatcher.h>
#include <cstdio>
#include <QtCore/private/qfactoryloader_p.h>

// Minimal GTK declarations (avoid a libgtk-3-dev dependency at build time).
extern "C" {
typedef struct _GtkStyleContext GtkStyleContext;
typedef struct {
    double red;
    double green;
    double blue;
    double alpha;
} GdkRGBA;
int gtk_init_check(int *argc, char ***argv);
GtkStyleContext *gtk_style_context_new(void);
int gtk_style_context_lookup_color(GtkStyleContext *context, const char *color_name, GdkRGBA *color);
void *gtk_settings_get_default(void);
void g_object_get(void *object, const char *property_name, ...);
// g_signal_connect is a macro in glib headers; the real symbol is:
unsigned long g_signal_connect_data(void *instance, const char *detailed_signal,
                                    void *handler, void *data, void *destroy_data, int flags);
// g_signal_handlers_disconnect_by_data is also a macro in glib headers;
// the real symbol takes a match mask (G_SIGNAL_MATCH_DATA == 8).
unsigned int g_signal_handlers_disconnect_matched(void *instance, int match_mask,
                                                  unsigned int signal_id, unsigned int detail,
                                                  void *closure, void *func, void *data);
void g_free(void *mem);
void g_object_unref(void *object);
}

namespace {

QColor colorFromGtk(GtkStyleContext *context, const char *name, bool *ok)
{
    GdkRGBA c;
    const int found = gtk_style_context_lookup_color(context, name, &c);
    *ok = found != 0;
    if (!found)
        return QColor();
    return QColor::fromRgbF(c.red, c.green, c.blue, c.alpha);
}

QString gtkSettingsPath()
{
    return QDir::homePath() + QStringLiteral("/.config/gtk-3.0/settings.ini");
}

bool preferDark()
{
    // settings.ini is what the guard maintains on every toggle, and it
    // updates reliably even when GtkSettings inside this process has not
    // noticed the change yet, so trust the file first.
    QSettings settings(gtkSettingsPath(), QSettings::IniFormat);
    settings.beginGroup(QStringLiteral("Settings"));
    const bool found = settings.contains(QStringLiteral("gtk-application-prefer-dark-theme"));
    const bool value = settings.value(QStringLiteral("gtk-application-prefer-dark-theme")).toBool();
    settings.endGroup();
    if (found)
        return value;

    if (gtk_init_check(nullptr, nullptr)) {
        if (void *gs = gtk_settings_get_default()) {
            bool v = false;
            g_object_get(gs, "gtk-application-prefer-dark-theme", &v, nullptr);
            return v;
        }
    }
    return false;
}

// Part of the palette cache key: a theme switch that changes only the
// GTK theme name (same dark/light flag) must still rebuild the palette.
QString currentGtkThemeName()
{
    // File first, for the same reason as in preferDark().
    QSettings settings(gtkSettingsPath(), QSettings::IniFormat);
    settings.beginGroup(QStringLiteral("Settings"));
    const QString fromFile = settings.value(QStringLiteral("gtk-theme-name")).toString();
    settings.endGroup();
    if (!fromFile.isEmpty())
        return fromFile;

    if (gtk_init_check(nullptr, nullptr)) {
        if (void *gs = gtk_settings_get_default()) {
            char *value = nullptr;
            g_object_get(gs, "gtk-theme-name", &value, nullptr);
            if (value) {
                const QString result = QString::fromUtf8(value);
                g_free(value);
                return result;
            }
        }
    }
    return QString();
}

class CutefishTheme : public QPlatformTheme
{
public:
    explicit CutefishTheme(QPlatformTheme *delegate)
        : m_delegate(delegate)
    {
        // Refresh the application palette live when light/dark changes.
        // GTK notifies here when settings.ini / GSettings are updated by
        // the Cutefish appearance guard; without this a running Qt 5 app
        // would keep the palette it started with.
        if (gtk_init_check(nullptr, nullptr)) {
            m_settings = gtk_settings_get_default();
            if (m_settings) {
                g_signal_connect_data(m_settings, "notify::gtk-application-prefer-dark-theme",
                                      reinterpret_cast<void *>(&CutefishTheme::onSettingsNotify),
                                      this, nullptr, 0);
                g_signal_connect_data(m_settings, "notify::gtk-theme-name",
                                      reinterpret_cast<void *>(&CutefishTheme::onSettingsNotify),
                                      this, nullptr, 0);
            }
        }

        // Belt and braces: GtkSettings inside a Qt process does not always
        // notice settings.ini changing (no GTK main loop is running), so
        // also watch the files the guard rewrites on every toggle.
        // Deferred until the event loop runs: creating the watcher during
        // QGuiApplication construction fails socket-notifier setup
        // because no event dispatcher exists for this thread yet.
        if (QCoreApplication::instance()) {
            QMetaObject::invokeMethod(QCoreApplication::instance(),
                                      [this]() { setupWatcher(); }, Qt::QueuedConnection);
        } else {
            setupWatcher();
        }
    }

    static void onSettingsNotify(void *, void *, void *data)
    {
        auto *self = static_cast<CutefishTheme *>(data);
        if (!qgetenv("CUTEFISH_THEME_DEBUG").isEmpty())
            std::fprintf(stderr, "[cutefish-theme] GtkSettings notify\n");
        if (QGuiApplication::instance())
            QGuiApplication::setPalette(*self->palette());
    }

    ~CutefishTheme() override
    {
        m_alive = false;
        // Delete the watcher first: its connections (and their lambda
        // capturing `this`) die with it, so nothing can call back into a
        // half-destroyed theme during application shutdown.
        delete m_watcher;
        m_watcher = nullptr;
        if (m_settings)
            g_signal_handlers_disconnect_matched(m_settings, 8 /* G_SIGNAL_MATCH_DATA */,
                                                 0, 0, nullptr, nullptr, this);
        delete m_delegate;
    }

    const QPalette *palette(Palette type = SystemPalette) const override
    {
        if (type != SystemPalette)
            return m_delegate ? m_delegate->palette(type) : QPlatformTheme::palette(type);

        // Cached by (dark flag, GTK theme name): palette() may be queried
        // often, but the expensive style-context lookups only run when the
        // appearance actually changes.  A toggle flips the key, so
        // light/dark still switches instantly, whether Qt queries us or
        // our GtkSettings notify handler re-applies the palette.
        // Fast path: if the settings file has not changed since the last
        // build, return the cached palette without re-parsing it.  The
        // watcher still triggers rebuilds the moment the file changes,
        // and prefer-dark flips also change the file size.
        const QFileInfo settingsInfo(gtkSettingsPath());
        const QDateTime mtime = settingsInfo.lastModified();
        const qint64 fileSize = settingsInfo.size();
        if (m_paletteBuilt && settingsInfo.exists() && mtime == m_cachedMtime
            && fileSize == m_cachedSize) {
            return &m_palette;
        }

        const bool dark = preferDark();
        const QString themeName = currentGtkThemeName();
        const bool debug = !qgetenv("CUTEFISH_THEME_DEBUG").isEmpty();
        if (debug) {
            std::fprintf(stderr,
                         "[cutefish-theme] palette() dark=%d theme=%s built=%d cachedDark=%d\n",
                         dark ? 1 : 0, qPrintable(themeName), m_paletteBuilt ? 1 : 0,
                         m_cachedDark ? 1 : 0);
        }
        if (m_paletteBuilt && dark == m_cachedDark && themeName == m_cachedThemeName)
            return &m_palette;

        if (dark) {
            bool haveGtk = false;
            if (gtk_init_check(nullptr, nullptr)) {
                if (GtkStyleContext *context = gtk_style_context_new()) {
                    bool ok = false;
                    const QColor bg = colorFromGtk(context, "theme_bg_color", &ok);
                    const QColor base = ok ? colorFromGtk(context, "theme_base_color", &ok) : QColor();
                    const QColor fg = ok ? colorFromGtk(context, "theme_fg_color", &ok) : QColor();
                    const QColor text = ok ? colorFromGtk(context, "theme_text_color", &ok) : QColor();
                    const QColor selectedBg =
                        ok ? colorFromGtk(context, "theme_selected_bg_color", &ok) : QColor();
                    const QColor selectedFg =
                        ok ? colorFromGtk(context, "theme_selected_fg_color", &ok) : QColor();
                    g_object_unref(context);
                    // Guard against a stale GtkSettings inside this
                    // process still reporting light colors after the
                    // guard has switched the file to dark.
                    if (ok && bg.lightness() <= 128) {
                        buildPalette(bg, base, fg, text, selectedBg, selectedFg);
                        haveGtk = true;
                    }
                }
            }
            if (!haveGtk) {
                // No usable GTK display: fall back to the palette Cutefish
                // itself uses for dark mode.
                buildPalette(QColor("#2c2c2d"), QColor("#2c2c2d"), QColor("#ffffff"),
                             QColor("#ffffff"), QColor("#2b8ada"), QColor("#ffffff"));
            }
        } else {
            // The user GTK CSS pins the named colors to the dark palette,
            // so in light mode use the Adwaita light colors directly
            // instead of the (still dark) GtkStyleContext lookups.
            buildPalette(QColor("#f6f5f4"), QColor("#ffffff"), QColor("#2e3436"),
                         QColor("#000000"), QColor("#2b8ada"), QColor("#ffffff"));
        }
        m_cachedDark = dark;
        m_cachedThemeName = themeName;
        m_cachedMtime = mtime;
        m_cachedSize = fileSize;
        return &m_palette;
    }

    const QFont *font(Font type = SystemFont) const override
    {
        return m_delegate ? m_delegate->font(type) : QPlatformTheme::font(type);
    }

    QVariant themeHint(ThemeHint hint) const override
    {
        return m_delegate ? m_delegate->themeHint(hint) : QPlatformTheme::themeHint(hint);
    }

    QPixmap standardPixmap(StandardPixmap sp, const QSizeF &size) const override
    {
        return m_delegate ? m_delegate->standardPixmap(sp, size)
                          : QPlatformTheme::standardPixmap(sp, size);
    }

    QIcon fileIcon(const QFileInfo &fileInfo, IconOptions iconOptions) const override
    {
        return m_delegate ? m_delegate->fileIcon(fileInfo, iconOptions)
                          : QPlatformTheme::fileIcon(fileInfo, iconOptions);
    }

    QIconEngine *createIconEngine(const QString &iconName) const override
    {
        return m_delegate ? m_delegate->createIconEngine(iconName)
                          : QPlatformTheme::createIconEngine(iconName);
    }

#ifndef QT_NO_SHORTCUT
    QList<QKeySequence> keyBindings(QKeySequence::StandardKey key) const override
    {
        return m_delegate ? m_delegate->keyBindings(key) : QPlatformTheme::keyBindings(key);
    }
#endif

    QString standardButtonText(int button) const override
    {
        return m_delegate ? m_delegate->standardButtonText(button)
                          : QPlatformTheme::standardButtonText(button);
    }

    QKeySequence standardButtonShortcut(int button) const override
    {
        return m_delegate ? m_delegate->standardButtonShortcut(button)
                          : QPlatformTheme::standardButtonShortcut(button);
    }

    bool usePlatformNativeDialog(DialogType type) const override
    {
        return m_delegate ? m_delegate->usePlatformNativeDialog(type)
                          : QPlatformTheme::usePlatformNativeDialog(type);
    }

    QPlatformDialogHelper *createPlatformDialogHelper(DialogType type) const override
    {
        return m_delegate ? m_delegate->createPlatformDialogHelper(type)
                          : QPlatformTheme::createPlatformDialogHelper(type);
    }

#ifndef QT_NO_SYSTEMTRAYICON
    QPlatformSystemTrayIcon *createPlatformSystemTrayIcon() const override
    {
        return m_delegate ? m_delegate->createPlatformSystemTrayIcon()
                          : QPlatformTheme::createPlatformSystemTrayIcon();
    }
#endif

    QPlatformMenuItem *createPlatformMenuItem() const override
    {
        return m_delegate ? m_delegate->createPlatformMenuItem()
                          : QPlatformTheme::createPlatformMenuItem();
    }

    QPlatformMenu *createPlatformMenu() const override
    {
        return m_delegate ? m_delegate->createPlatformMenu()
                          : QPlatformTheme::createPlatformMenu();
    }

    QPlatformMenuBar *createPlatformMenuBar() const override
    {
        return m_delegate ? m_delegate->createPlatformMenuBar()
                          : QPlatformTheme::createPlatformMenuBar();
    }

    void showPlatformMenuBar() override
    {
        if (m_delegate)
            m_delegate->showPlatformMenuBar();
        else
            QPlatformTheme::showPlatformMenuBar();
    }

private:
    void setupWatcher()
    {
        if (m_watcher || !m_alive)
            return;
        m_watcher = new QFileSystemWatcher();
        const QString configHome = QDir::homePath() + QStringLiteral("/.config");
        m_watchPaths = QStringList()
            << gtkSettingsPath()
            << (configHome + QStringLiteral("/glib-2.0/settings/keyfile"));
        for (const QString &path : m_watchPaths)
            m_watcher->addPath(path);
        // Parent directories too: the guard / gsettings replace these
        // files atomically, which drops the inode watch on the file.
        m_watcher->addPath(configHome + QStringLiteral("/gtk-3.0"));
        m_watcher->addPath(configHome + QStringLiteral("/glib-2.0/settings"));

        auto refresh = [this](const QString &changedPath) {
            for (const QString &path : m_watchPaths) {
                if (!m_watcher->files().contains(path))
                    m_watcher->addPath(path);
            }
            if (!qgetenv("CUTEFISH_THEME_DEBUG").isEmpty())
                std::fprintf(stderr, "[cutefish-theme] watcher fired: %s\n",
                             qPrintable(changedPath));
            if (QGuiApplication::instance())
                QGuiApplication::setPalette(*palette());
        };
        QObject::connect(m_watcher, &QFileSystemWatcher::fileChanged, m_watcher, refresh);
        QObject::connect(m_watcher, &QFileSystemWatcher::directoryChanged, m_watcher, refresh);
    }

    void buildPalette(const QColor &bg, const QColor &base, const QColor &fg,
                      const QColor &text, const QColor &selectedBg, const QColor &selectedFg) const
    {
        QPalette &p = const_cast<QPalette &>(m_palette);
        p = QPalette();

        const QColor altBase = bg.lighter(108);
        const QColor link = selectedBg;
        const QColor placeholder = QColor(fg.red(), fg.green(), fg.blue(), 140);
        const QColor disabledFg = QColor(fg.red(), fg.green(), fg.blue(), 128);

        const QPalette::ColorGroup active = QPalette::Active;
        const QPalette::ColorGroup inactive = QPalette::Inactive;
        const QPalette::ColorGroup disabled = QPalette::Disabled;

        for (QPalette::ColorGroup group : {active, inactive}) {
            p.setColor(group, QPalette::Window, bg);
            p.setColor(group, QPalette::WindowText, fg);
            p.setColor(group, QPalette::Base, base);
            p.setColor(group, QPalette::AlternateBase, altBase);
            p.setColor(group, QPalette::Text, text);
            p.setColor(group, QPalette::Button, bg);
            p.setColor(group, QPalette::ButtonText, fg);
            p.setColor(group, QPalette::BrightText, QColor("#ffffff"));
            p.setColor(group, QPalette::Link, link);
            p.setColor(group, QPalette::Highlight, selectedBg);
            p.setColor(group, QPalette::HighlightedText, selectedFg);
            p.setColor(group, QPalette::ToolTipBase, base);
            p.setColor(group, QPalette::ToolTipText, fg);
            p.setColor(group, QPalette::PlaceholderText, placeholder);
        }

        p.setColor(disabled, QPalette::Window, bg);
        p.setColor(disabled, QPalette::WindowText, disabledFg);
        p.setColor(disabled, QPalette::Base, base);
        p.setColor(disabled, QPalette::AlternateBase, altBase);
        p.setColor(disabled, QPalette::Text, disabledFg);
        p.setColor(disabled, QPalette::Button, bg);
        p.setColor(disabled, QPalette::ButtonText, disabledFg);
        p.setColor(disabled, QPalette::BrightText, QColor("#ffffff"));
        p.setColor(disabled, QPalette::Link, link);
        p.setColor(disabled, QPalette::Highlight, selectedBg);
        p.setColor(disabled, QPalette::HighlightedText, selectedFg);
        p.setColor(disabled, QPalette::ToolTipBase, base);
        p.setColor(disabled, QPalette::ToolTipText, disabledFg);
        p.setColor(disabled, QPalette::PlaceholderText, disabledFg);
        m_paletteBuilt = true;
    }

    QPlatformTheme *m_delegate;
    void *m_settings = nullptr;
    QFileSystemWatcher *m_watcher = nullptr;
    bool m_alive = true;
    QStringList m_watchPaths;
    mutable QPalette m_palette;
    mutable bool m_paletteBuilt = false;
    mutable bool m_cachedDark = false;
    mutable QString m_cachedThemeName;
    mutable QDateTime m_cachedMtime;
    mutable qint64 m_cachedSize = -1;
};

} // namespace

class CutefishThemePlugin : public QPlatformThemePlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QPlatformThemeFactoryInterface_iid FILE "cutefish.json")

public:
    QPlatformTheme *create(const QString &key, const QStringList &paramList) override
    {
        Q_UNUSED(key);

        // Static so the GTK3 plugin library stays loaded for the lifetime
        // of the theme object we return.
        static QFactoryLoader *loader = new QFactoryLoader(
            QPlatformThemeFactoryInterface_iid, QStringLiteral("/platformthemes"),
            Qt::CaseInsensitive);

        const int index = loader->indexOf(QStringLiteral("gtk3"));
        if (index == -1)
            return nullptr;

        QObject *factoryObject = loader->instance(index);
        if (!factoryObject)
            return nullptr;

        auto *gtk3Plugin = qobject_cast<QPlatformThemePlugin *>(factoryObject);
        if (!gtk3Plugin)
            return nullptr;

        QPlatformTheme *delegate = gtk3Plugin->create(QStringLiteral("gtk3"), paramList);
        return delegate ? new CutefishTheme(delegate) : nullptr;
    }
};

#include "moc_cutefishplugin.cpp"
