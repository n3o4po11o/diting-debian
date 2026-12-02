#include "cellular_controller.h"
#include "persist.h"

#include <KLocalizedString>
#include <QMetaObject>
#include <QThread>

namespace cellular {

CellularController::CellularController(QObject *parent)
    : QObject(parent)
    , m_persistAvailable(persist::available()) {
    m_pollTimer.setInterval(10000);
    connect(&m_pollTimer, &QTimer::timeout, this, [this]() { refresh(false); });
    m_pollTimer.start();
    refresh(true);
}

void CellularController::setBusy(bool b) {
    if (m_busy != b) {
        m_busy = b;
        Q_EMIT busyChanged();
    }
}

void CellularController::setError(const QString &msg) {
    m_errorMessage = msg;
    m_infoMessage.clear();
    Q_EMIT statusMessageChanged();
}

void CellularController::setInfo(const QString &msg) {
    m_infoMessage = msg;
    m_errorMessage.clear();
    Q_EMIT statusMessageChanged();
}

void CellularController::clearMessages() {
    m_errorMessage.clear();
    m_infoMessage.clear();
    Q_EMIT statusMessageChanged();
}

void CellularController::runAsync(std::function<void()> work) {
    if (m_busy) return;
    setBusy(true);
    QThread *t = QThread::create(std::move(work));
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    t->start();
}

void CellularController::refresh(bool forceNas) {
    if (m_busy) return;
    const bool needNas = nas::available()
        && (forceNas || !m_lastNasRead.isValid() || m_lastNasRead.secsTo(QDateTime::currentDateTimeUtc()) >= 20);
    const auto prevNas = m_nas;

    runAsync([this, needNas, prevNas]() {
        QString mmErr;
        auto mmSnap = mm::firstModem(&mmErr);

        QString nmErr;
        auto nmState = nm::readState(&nmErr);

        std::optional<nas::Preference> nasPref = prevNas;
        QDateTime nasTime = m_lastNasRead;
        if (needNas) {
            QString nasErr;
            if (auto r = nas::read(&nasErr)) {
                nasPref = r;
                nasTime = QDateTime::currentDateTimeUtc();
            }
        }

        QString persistErr;
        const bool bootFileExists = persist::readFile(&persistErr).has_value();

        QMetaObject::invokeMethod(this, [this, mmSnap, mmErr, nmState, nmErr, nasPref, nasTime, bootFileExists]() {
            m_mm = mmSnap;
            m_nm = nmState;
            m_nas = nasPref;
            if (nasTime.isValid()) {
                m_lastNasRead = nasTime;
            }
            m_savedBootFileExists = bootFileExists;
            rebuildDerivedModels();
            Q_EMIT dataChanged();
            setBusy(false);
        }, Qt::QueuedConnection);
    });
}

void CellularController::rebuildDerivedModels() {
    m_presets.clear();
    m_currentPresetIndex = -1;
    m_currentEpsMode = 0;

    if (m_mm.has_value()) {
        const auto &sup = m_mm->modem.supportedModes;
        const auto &cur = m_mm->modem.currentModes;
        for (const Preset &p : allPresets()) {
            const quint32 prefBit = p.preferred.has_value() ? ratBit(*p.preferred) : 0u;
            bool supported = sup.isEmpty();
            for (const auto &s : sup) {
                if (s.first == p.allowed && s.second == prefBit) {
                    supported = true;
                    break;
                }
            }
            if (!supported) continue;

            if (cur.first == p.allowed && cur.second == prefBit) {
                m_currentPresetIndex = m_presets.size();
            }
            QVariantMap item;
            item[QStringLiteral("label")] = p.label();
            item[QStringLiteral("allowed")] = p.allowed;
            item[QStringLiteral("preferred")] = prefBit;
            m_presets.append(item);
        }

        if (nas::available() && m_nas.has_value()) {
            m_currentEpsMode = static_cast<int>(m_nas->ueMode().value_or(0));
        } else {
            m_currentEpsMode = static_cast<int>(m_mm->gpp.epsUeMode);
        }
    }

    m_connections.clear();
    for (const nm::Profile &prof : m_nm.connections) {
        const nm::Form form = nm::formOfProfile(prof);
        QString activePath;
        for (const nm::Active &act : m_nm.active) {
            if (act.connection == prof.path) {
                activePath = act.path;
                break;
            }
        }
        QVariantMap item;
        item[QStringLiteral("path")] = prof.path;
        item[QStringLiteral("id")] = form.id;
        item[QStringLiteral("apn")] = form.apn;
        item[QStringLiteral("ipType")] = static_cast<int>(form.ipType);
        item[QStringLiteral("ipTypeLabel")] = nm::ipTypeLabel(form.ipType);
        item[QStringLiteral("autoconnect")] = form.autoconnect;
        item[QStringLiteral("retries")] = form.autoconnectRetries;
        item[QStringLiteral("homeOnly")] = form.homeOnly;
        item[QStringLiteral("username")] = form.username;
        item[QStringLiteral("activePath")] = activePath;
        item[QStringLiteral("isActive")] = !activePath.isEmpty();
        m_connections.append(item);
    }
}

void CellularController::applyNetwork(int presetIndex, int epsMode, bool keepForNextBoot) {
    if (!m_mm.has_value()) {
        setError(i18n("No modem found."));
        return;
    }
    if (presetIndex < 0 || presetIndex >= m_presets.size()) {
        setError(i18n("Invalid network mode selection."));
        return;
    }

    const QString modemPath = m_mm->modem.path;
    const QVariantMap chosen = m_presets.at(presetIndex).toMap();
    const quint32 allowed = chosen.value(QStringLiteral("allowed")).toUInt();
    const quint32 preferred = chosen.value(QStringLiteral("preferred")).toUInt();
    const quint32 targetEps = static_cast<quint32>(epsMode);

    runAsync([this, modemPath, allowed, preferred, targetEps, keepForNextBoot]() {
        QString err;
        if (!mm::setModes(modemPath, allowed, preferred, &err)) {
            QMetaObject::invokeMethod(this, [this, err]() {
                setBusy(false);
                setError(err);
            }, Qt::QueuedConnection);
            return;
        }

        if (targetEps > 0) {
            auto u = eps::usage(targetEps);
            auto d = eps::serviceDomain(targetEps);
            if (nas::available() && u.has_value() && d.has_value()) {
                if (!nas::apply(*u, *d, &err)) {
                    QMetaObject::invokeMethod(this, [this, err]() {
                        setBusy(false);
                        setError(err);
                    }, Qt::QueuedConnection);
                    return;
                }
            } else if (!mm::setEpsUeMode(modemPath, targetEps, &err)) {
                QMetaObject::invokeMethod(this, [this, err]() {
                    setBusy(false);
                    setError(err);
                }, Qt::QueuedConnection);
                return;
            }
        }

        if (keepForNextBoot && persist::available()) {
            ModemMode mode;
            mode.allowed.clear();
            for (Rat r : {Rat::G2, Rat::G3, Rat::G4, Rat::G5}) {
                if (allowed & ratBit(r)) mode.allowed.append(r);
            }
            mode.preferred = ratFromBit(preferred);
            if (targetEps > 0) {
                mode.usage = eps::usage(targetEps);
                mode.serviceDomain = eps::serviceDomain(targetEps);
            }
            if (!persist::writeFile(mode.toText(), &err)) {
                QMetaObject::invokeMethod(this, [this, err]() {
                    setBusy(false);
                    setError(err);
                }, Qt::QueuedConnection);
                return;
            }
        }

        QMetaObject::invokeMethod(this, [this]() {
            setBusy(false);
            setInfo(i18n("Network settings applied."));
            refresh(true);
        }, Qt::QueuedConnection);
    });
}

void CellularController::forgetBootMode() {
    runAsync([this]() {
        QString err;
        const bool ok = persist::forgetFile(&err);
        QMetaObject::invokeMethod(this, [this, ok, err]() {
            setBusy(false);
            if (!ok) {
                setError(err);
            } else {
                setInfo(i18n("Saved boot mode removed."));
                refresh(false);
            }
        }, Qt::QueuedConnection);
    });
}

void CellularController::saveConnection(const QString &path,
                                        const QString &id,
                                        const QString &apn,
                                        int ipType,
                                        bool autoconnect,
                                        int retries,
                                        bool homeOnly,
                                        const QString &username,
                                        const QString &password,
                                        bool clearPassword) {
    nm::Form form;
    form.id = id.trimmed();
    form.apn = apn.trimmed();
    form.ipType = static_cast<nm::IpType>(qBound(0, ipType, 3));
    form.autoconnect = autoconnect;
    form.autoconnectRetries = qMax(0, retries);
    form.homeOnly = homeOnly;
    form.username = username.trimmed();
    if (clearPassword) {
        form.password = QString();
    } else if (!password.isEmpty()) {
        form.password = password;
    }

    runAsync([this, form, path]() {
        QString err;
        const bool ok = nm::saveForm(form, path, &err);
        QMetaObject::invokeMethod(this, [this, ok, err]() {
            setBusy(false);
            if (!ok) {
                setError(err);
            } else {
                setInfo(i18n("Connection saved."));
                refresh(false);
            }
        }, Qt::QueuedConnection);
    });
}

void CellularController::deleteConnection(const QString &path) {
    runAsync([this, path]() {
        QString err;
        const bool ok = nm::deleteConnection(path, &err);
        QMetaObject::invokeMethod(this, [this, ok, err]() {
            setBusy(false);
            if (!ok) {
                setError(err);
            } else {
                setInfo(i18n("Connection deleted."));
                refresh(false);
            }
        }, Qt::QueuedConnection);
    });
}

void CellularController::toggleConnection(const QString &profilePath, const QString &activePath) {
    const QString devPath = m_nm.device.has_value() ? m_nm.device->path : QString();
    runAsync([this, profilePath, activePath, devPath]() {
        QString err;
        bool ok = false;
        if (!activePath.isEmpty()) {
            ok = nm::deactivate(activePath, &err);
        } else if (!devPath.isEmpty()) {
            ok = nm::activate(profilePath, devPath, &err);
        } else {
            err = i18n("No cellular device in NetworkManager.");
        }
        QMetaObject::invokeMethod(this, [this, ok, err]() {
            setBusy(false);
            if (!ok) {
                setError(err);
            } else {
                refresh(false);
            }
        }, Qt::QueuedConnection);
    });
}

QString CellularController::modemState() const {
    return m_mm ? describeModemState(m_mm->modem.state) : i18n("Unavailable");
}

QString CellularController::failedReason() const {
    return m_mm ? describeFailedReason(m_mm->modem.failedReason) : QString();
}

QString CellularController::operatorText() const {
    if (!m_mm) return {};
    const auto &g = m_mm->gpp;
    if (!g.operatorName.isEmpty() && !g.operatorCode.isEmpty()) {
        return QStringLiteral("%1 (%2)").arg(g.operatorName, g.operatorCode);
    }
    return !g.operatorName.isEmpty() ? g.operatorName : g.operatorCode;
}

QString CellularController::accessTech() const {
    return m_mm ? describeAccessTech(m_mm->modem.accessTechnologies) : QString();
}

int CellularController::signalQuality() const {
    return m_mm ? static_cast<int>(m_mm->modem.signalQuality) : 0;
}

QString CellularController::powerState() const {
    return m_mm ? describePowerState(m_mm->modem.powerState) : QString();
}

QString CellularController::model() const {
    return m_mm ? m_mm->modem.model : QString();
}

QString CellularController::revision() const {
    return m_mm ? m_mm->modem.revision : QString();
}

QString CellularController::registrationState() const {
    return m_mm ? describeRegState(m_mm->gpp.registrationState) : QString();
}

QString CellularController::packetState() const {
    return m_mm ? describePacketState(m_mm->gpp.packetServiceState) : QString();
}

QString CellularController::epsUeModeText() const {
    if (!m_mm) return {};
    if (nas::available() && m_nas.has_value()) {
        if (auto m = m_nas->ueMode()) {
            return describeEpsUeMode(*m);
        }
    }
    return describeEpsUeMode(m_mm->gpp.epsUeMode);
}

QString CellularController::currentModeText() const {
    if (!m_mm) return {};
    return describeModePair(m_mm->modem.currentModes.first, m_mm->modem.currentModes.second);
}

QString CellularController::rejectionText() const {
    if (!m_mm || !m_mm->gpp.rejection.has_value()) return {};
    const auto &r = *m_mm->gpp.rejection;
    if (r.error == 0) return {};
    const QString err = describeNetworkError(r.error);
    if (!r.operatorName.isEmpty()) {
        return QStringLiteral("%1 (%2)").arg(err, r.operatorName);
    }
    return err;
}

bool CellularController::csDomainRejected() const {
    return m_mm && m_mm->gpp.rejection.has_value() && m_mm->gpp.rejection->error == 18;
}

QString CellularController::nmDeviceState() const {
    if (!m_nm.device) return i18n("No cellular device");
    const QString s = describeNmDeviceState(m_nm.device->state);
    const QString r = describeNmStateReason(m_nm.device->reason);
    return r.isEmpty() ? s : QStringLiteral("%1: %2").arg(s, r);
}

QVariantMap CellularController::initialBearer() const {
    QVariantMap map;
    if (!m_mm || !m_mm->gpp.initialBearer.has_value()) {
        map[QStringLiteral("hasBearer")] = false;
        return map;
    }
    const auto &b = *m_mm->gpp.initialBearer;
    map[QStringLiteral("hasBearer")] = true;
    map[QStringLiteral("apn")] = b.apn;
    map[QStringLiteral("ipType")] = static_cast<int>(nm::ipTypeFromMm(b.ipType));
    map[QStringLiteral("user")] = b.user;
    map[QStringLiteral("password")] = b.password;
    return map;
}

} // namespace cellular
