#pragma once

#include <QString>
#include <QList>
#include <QPair>
#include <optional>

namespace cellular::mm {

struct InitialBearer {
    QString apn;
    quint32 ipType = 0; // 1 IPv4, 2 IPv6, 4 IPv4v6
    QString user;
    QString password;
};

struct Rejection {
    quint32 error = 0;
    QString operatorId;
    QString operatorName;
    quint32 accessTechnology = 0;
};

struct Modem {
    QString path;
    quint32 state = 0;
    quint32 failedReason = 0;
    quint32 accessTechnologies = 0;
    quint32 signalQuality = 0;
    QPair<quint32, quint32> currentModes{0, 0};
    QList<QPair<quint32, quint32>> supportedModes;
    quint32 powerState = 0;
    QString model;
    QString revision;
};

struct Modem3gpp {
    quint32 registrationState = 0;
    QString operatorCode;
    QString operatorName;
    std::optional<Rejection> rejection;
    quint32 epsUeMode = 0;
    quint32 packetServiceState = 0;
    std::optional<InitialBearer> initialBearer;
};

struct Snapshot {
    Modem modem;
    Modem3gpp gpp;
};

QStringList modemPaths(QString *error = nullptr);
std::optional<Snapshot> firstModem(QString *error = nullptr);
bool setEpsUeMode(const QString &path, quint32 mode, QString *error = nullptr);
bool setModes(const QString &path, quint32 allowed, quint32 preferred, QString *error = nullptr);

} // namespace cellular::mm
