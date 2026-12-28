#pragma once

#include <QElapsedTimer>
#include <Plasma/ContainmentActions>

class KandoMiddleClick : public Plasma::ContainmentActions
{
    Q_OBJECT

public:
    KandoMiddleClick(QObject *parent, const KPluginMetaData &data, const QVariantList &args);
    ~KandoMiddleClick() override = default;

    QList<QAction *> contextualActions() override;

private:
    QString resolveMenuName() const;
    QElapsedTimer m_debounce;
};
