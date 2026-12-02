#pragma once

#include "mm_client.h"
#include "modem_mode.h"
#include "nas_pref.h"
#include "nm_client.h"

#include <QDateTime>
#include <QObject>
#include <QTimer>
#include <QVariantList>
#include <optional>

namespace cellular {

class CellularController : public QObject {
    Q_OBJECT

    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY statusMessageChanged)
    Q_PROPERTY(QString infoMessage READ infoMessage NOTIFY statusMessageChanged)

    // Status page
    Q_PROPERTY(bool modemAvailable READ modemAvailable NOTIFY dataChanged)
    Q_PROPERTY(QString modemState READ modemState NOTIFY dataChanged)
    Q_PROPERTY(QString failedReason READ failedReason NOTIFY dataChanged)
    Q_PROPERTY(QString operatorText READ operatorText NOTIFY dataChanged)
    Q_PROPERTY(QString accessTech READ accessTech NOTIFY dataChanged)
    Q_PROPERTY(int signalQuality READ signalQuality NOTIFY dataChanged)
    Q_PROPERTY(QString powerState READ powerState NOTIFY dataChanged)
    Q_PROPERTY(QString model READ model NOTIFY dataChanged)
    Q_PROPERTY(QString revision READ revision NOTIFY dataChanged)
    Q_PROPERTY(QString registrationState READ registrationState NOTIFY dataChanged)
    Q_PROPERTY(QString packetState READ packetState NOTIFY dataChanged)
    Q_PROPERTY(QString epsUeModeText READ epsUeModeText NOTIFY dataChanged)
    Q_PROPERTY(QString currentModeText READ currentModeText NOTIFY dataChanged)
    Q_PROPERTY(QString rejectionText READ rejectionText NOTIFY dataChanged)
    Q_PROPERTY(bool csDomainRejected READ csDomainRejected NOTIFY dataChanged)

    // Network page
    Q_PROPERTY(QVariantList presets READ presets NOTIFY dataChanged)
    Q_PROPERTY(int currentPresetIndex READ currentPresetIndex NOTIFY dataChanged)
    Q_PROPERTY(int currentEpsMode READ currentEpsMode NOTIFY dataChanged)
    Q_PROPERTY(bool persistAvailable READ persistAvailable CONSTANT)
    Q_PROPERTY(bool savedBootFileExists READ savedBootFileExists NOTIFY dataChanged)

    // Mobile data page
    Q_PROPERTY(bool nmDeviceAvailable READ nmDeviceAvailable NOTIFY dataChanged)
    Q_PROPERTY(QString nmDeviceState READ nmDeviceState NOTIFY dataChanged)
    Q_PROPERTY(QVariantList connections READ connections NOTIFY dataChanged)
    Q_PROPERTY(QVariantMap initialBearer READ initialBearer NOTIFY dataChanged)

public:
    explicit CellularController(QObject *parent = nullptr);

    bool busy() const { return m_busy; }
    QString errorMessage() const { return m_errorMessage; }
    QString infoMessage() const { return m_infoMessage; }

    bool modemAvailable() const { return m_mm.has_value(); }
    QString modemState() const;
    QString failedReason() const;
    QString operatorText() const;
    QString accessTech() const;
    int signalQuality() const;
    QString powerState() const;
    QString model() const;
    QString revision() const;
    QString registrationState() const;
    QString packetState() const;
    QString epsUeModeText() const;
    QString currentModeText() const;
    QString rejectionText() const;
    bool csDomainRejected() const;

    QVariantList presets() const { return m_presets; }
    int currentPresetIndex() const { return m_currentPresetIndex; }
    int currentEpsMode() const { return m_currentEpsMode; }
    bool persistAvailable() const { return m_persistAvailable; }
    bool savedBootFileExists() const { return m_savedBootFileExists; }

    bool nmDeviceAvailable() const { return m_nm.device.has_value(); }
    QString nmDeviceState() const;
    QVariantList connections() const { return m_connections; }
    QVariantMap initialBearer() const;

    Q_INVOKABLE void refresh(bool forceNas = false);
    Q_INVOKABLE void clearMessages();
    Q_INVOKABLE void applyNetwork(int presetIndex, int epsMode, bool keepForNextBoot);
    Q_INVOKABLE void forgetBootMode();
    Q_INVOKABLE void saveConnection(const QString &path,
                                    const QString &id,
                                    const QString &apn,
                                    int ipType,
                                    bool autoconnect,
                                    int retries,
                                    bool homeOnly,
                                    const QString &username,
                                    const QString &password,
                                    bool clearPassword);
    Q_INVOKABLE void deleteConnection(const QString &path);
    Q_INVOKABLE void toggleConnection(const QString &profilePath, const QString &activePath);

Q_SIGNALS:
    void busyChanged();
    void statusMessageChanged();
    void dataChanged();

private:
    void setBusy(bool b);
    void setError(const QString &msg);
    void setInfo(const QString &msg);
    void rebuildDerivedModels();
    void runAsync(std::function<void()> work);

    bool m_busy = false;
    QString m_errorMessage;
    QString m_infoMessage;

    std::optional<mm::Snapshot> m_mm;
    std::optional<nas::Preference> m_nas;
    QDateTime m_lastNasRead;
    nm::State m_nm;
    bool m_persistAvailable = false;
    bool m_savedBootFileExists = false;

    QVariantList m_presets;
    int m_currentPresetIndex = -1;
    int m_currentEpsMode = 0;
    QVariantList m_connections;

    QTimer m_pollTimer;
};

} // namespace cellular
