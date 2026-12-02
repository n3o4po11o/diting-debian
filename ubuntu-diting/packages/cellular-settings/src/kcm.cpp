#include "cellular_controller.h"

#include <KLocalizedString>
#include <KPluginFactory>
#include <KQuickConfigModule>
#include <QQmlEngine>

class CellularSettingsKcm : public KQuickConfigModule {
    Q_OBJECT
    Q_PROPERTY(cellular::CellularController *controller READ controller CONSTANT)

public:
    CellularSettingsKcm(QObject *parent, const KPluginMetaData &data)
        : KQuickConfigModule(parent, data)
        , m_controller(new cellular::CellularController(this)) {
        setButtons(NoAdditionalButton);
    }

    cellular::CellularController *controller() const { return m_controller; }

private:
    cellular::CellularController *m_controller = nullptr;
};

K_PLUGIN_CLASS_WITH_JSON(CellularSettingsKcm, "../kcm_diting_cellular.json")

#include "kcm.moc"
