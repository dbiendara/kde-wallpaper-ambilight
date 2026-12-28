#include "kandomiddleclick.h"

#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <KPluginFactory>

KandoMiddleClick::KandoMiddleClick(QObject *parent, const KPluginMetaData &data, const QVariantList &args)
    : Plasma::ContainmentActions(parent, args)
{
    Q_UNUSED(data);
    m_debounce.start();
}

QString KandoMiddleClick::resolveMenuName() const
{
    // 1. Optionaler Override über ~/.config/kando/desktop-menu-name.txt
    const QString overridePath = QDir::homePath() + QStringLiteral("/.config/kando/desktop-menu-name.txt");
    QFile overrideFile(overridePath);
    if (overrideFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
        const QString name = QString::fromUtf8(overrideFile.readAll()).trimmed();
        if (!name.isEmpty()) {
            return name;
        }
    }

    // 2. Erstes Menü aus ~/.config/kando/menus.json
    const QString menusPath = QDir::homePath() + QStringLiteral("/.config/kando/menus.json");
    QFile menusFile(menusPath);
    if (menusFile.open(QIODevice::ReadOnly)) {
        const QJsonDocument doc = QJsonDocument::fromJson(menusFile.readAll());
        const QJsonArray menus = doc.object().value(QStringLiteral("menus")).toArray();
        if (!menus.isEmpty()) {
            const QString firstName = menus.at(0).toObject()
                .value(QStringLiteral("root")).toObject()
                .value(QStringLiteral("name")).toString().trimmed();
            if (!firstName.isEmpty()) {
                return firstName;
            }
        }
    }

    return QStringLiteral("Beispiel-Menü");
}

QList<QAction *> KandoMiddleClick::contextualActions()
{
    if (m_debounce.isValid() && m_debounce.elapsed() < 150) {
        return {};
    }
    m_debounce.restart();

    QProcess::startDetached(QStringLiteral("/home/dennis/scripts/toggle-trie-launcher.sh"), {});

    return {};
}

K_PLUGIN_CLASS_WITH_JSON(KandoMiddleClick, "metadata.json")

#include "kandomiddleclick.moc"
