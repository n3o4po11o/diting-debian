#include "mm_client.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusReply>
#include <QVariantMap>

namespace {

struct DbusModePair {
    quint32 allowed = 0;
    quint32 preferred = 0;
};

struct DbusSignalQuality {
    quint32 quality = 0;
    bool recent = false;
};

using InterfaceMap = QMap<QString, QVariantMap>;
using ManagedObjectMap = QMap<QDBusObjectPath, InterfaceMap>;

QDBusArgument &operator<<(QDBusArgument &arg, const DbusModePair &p) {
    arg.beginStructure();
    arg << p.allowed << p.preferred;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, DbusModePair &p) {
    arg.beginStructure();
    arg >> p.allowed >> p.preferred;
    arg.endStructure();
    return arg;
}

QDBusArgument &operator<<(QDBusArgument &arg, const DbusSignalQuality &s) {
    arg.beginStructure();
    arg << s.quality << s.recent;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, DbusSignalQuality &s) {
    arg.beginStructure();
    arg >> s.quality >> s.recent;
    arg.endStructure();
    return arg;
}

void ensureMetaTypes() {
    static const bool registered = []() {
        qDBusRegisterMetaType<DbusModePair>();
        qDBusRegisterMetaType<QList<DbusModePair>>();
        qDBusRegisterMetaType<DbusSignalQuality>();
        qDBusRegisterMetaType<InterfaceMap>();
        qDBusRegisterMetaType<ManagedObjectMap>();
        return true;
    }();
    Q_UNUSED(registered);
}

constexpr const char *kService = "org.freedesktop.ModemManager1";
constexpr const char *kRoot = "/org/freedesktop/ModemManager1";
constexpr const char *kIfaceModem = "org.freedesktop.ModemManager1.Modem";
constexpr const char *kIface3gpp = "org.freedesktop.ModemManager1.Modem.Modem3gpp";
constexpr const char *kIfaceBearer = "org.freedesktop.ModemManager1.Bearer";

QVariantMap getAllProps(const QString &path, const QString &iface, QString *error) {
    QDBusInterface propIface(QString::fromLatin1(kService), path,
                             QStringLiteral("org.freedesktop.DBus.Properties"),
                             QDBusConnection::systemBus());
    QDBusReply<QVariantMap> reply = propIface.call(QStringLiteral("GetAll"), iface);
    if (!reply.isValid()) {
        if (error) *error = reply.error().message();
        return {};
    }
    return reply.value();
}

template <typename T>
T extractDbus(const QVariant &v, const T &fallback = T{}) {
    if (!v.isValid()) return fallback;
    if (v.canConvert<T>() && !v.canConvert<QDBusArgument>()) {
        return v.value<T>();
    }
    if (v.canConvert<QDBusArgument>()) {
        const QDBusArgument arg = v.value<QDBusArgument>();
        T out{};
        arg >> out;
        return out;
    }
    return fallback;
}

QVariantMap extractVariantMap(const QVariant &v) {
    if (!v.isValid()) return {};
    if (v.metaType().id() == QMetaType::QVariantMap) {
        return v.toMap();
    }
    if (v.canConvert<QDBusArgument>()) {
        return qdbus_cast<QVariantMap>(v.value<QDBusArgument>());
    }
    return {};
}

std::optional<cellular::mm::InitialBearer> bearerFromDict(const QVariantMap &dict) {
    const QString apn = dict.value(QStringLiteral("apn")).toString();
    if (apn.trimmed().isEmpty()) {
        return std::nullopt;
    }
    cellular::mm::InitialBearer b;
    b.apn = apn;
    b.ipType = dict.value(QStringLiteral("ip-type")).toUInt();
    b.user = dict.value(QStringLiteral("user")).toString();
    b.password = dict.value(QStringLiteral("password")).toString();
    return b;
}

} // namespace

Q_DECLARE_METATYPE(DbusModePair)
Q_DECLARE_METATYPE(DbusSignalQuality)

namespace cellular::mm {

QStringList modemPaths(QString *error) {
    ensureMetaTypes();
    QDBusInterface om(QString::fromLatin1(kService), QString::fromLatin1(kRoot),
                      QStringLiteral("org.freedesktop.DBus.ObjectManager"),
                      QDBusConnection::systemBus());
    QDBusReply<ManagedObjectMap> reply = om.call(QStringLiteral("GetManagedObjects"));
    if (!reply.isValid()) {
        if (error) *error = reply.error().message();
        return {};
    }
    QStringList paths;
    const ManagedObjectMap objs = reply.value();
    for (auto it = objs.cbegin(); it != objs.cend(); ++it) {
        if (it.value().contains(QString::fromLatin1(kIfaceModem))) {
            paths.append(it.key().path());
        }
    }
    paths.sort();
    return paths;
}

std::optional<Snapshot> firstModem(QString *error) {
    ensureMetaTypes();
    QString err;
    const QStringList paths = modemPaths(&err);
    if (!err.isEmpty()) {
        if (error) *error = err;
        return std::nullopt;
    }
    if (paths.isEmpty()) {
        if (error) *error = QStringLiteral("no modem");
        return std::nullopt;
    }

    const QString path = paths.first();
    const QVariantMap mProps = getAllProps(path, QString::fromLatin1(kIfaceModem), &err);
    if (!err.isEmpty()) {
        if (error) *error = err;
        return std::nullopt;
    }
    const QVariantMap gProps = getAllProps(path, QString::fromLatin1(kIface3gpp), &err);
    if (!err.isEmpty()) {
        if (error) *error = err;
        return std::nullopt;
    }

    Snapshot snap;
    snap.modem.path = path;
    // State may be int32 or uint32 depending on ModemManager build
    const QVariant stateVar = mProps.value(QStringLiteral("State"));
    snap.modem.state = (stateVar.metaType().id() == QMetaType::Int)
        ? static_cast<quint32>(stateVar.toInt())
        : stateVar.toUInt();
    snap.modem.failedReason = mProps.value(QStringLiteral("StateFailedReason")).toUInt();
    snap.modem.accessTechnologies = mProps.value(QStringLiteral("AccessTechnologies")).toUInt();
    const DbusSignalQuality sq = extractDbus<DbusSignalQuality>(mProps.value(QStringLiteral("SignalQuality")));
    snap.modem.signalQuality = sq.quality;
    const DbusModePair cur = extractDbus<DbusModePair>(mProps.value(QStringLiteral("CurrentModes")));
    snap.modem.currentModes = {cur.allowed, cur.preferred};

    const QList<DbusModePair> sup = extractDbus<QList<DbusModePair>>(mProps.value(QStringLiteral("SupportedModes")));
    for (const auto &p : sup) {
        snap.modem.supportedModes.append({p.allowed, p.preferred});
    }
    snap.modem.powerState = mProps.value(QStringLiteral("PowerState")).toUInt();
    snap.modem.model = mProps.value(QStringLiteral("Model")).toString();
    snap.modem.revision = mProps.value(QStringLiteral("Revision")).toString();

    snap.gpp.registrationState = gProps.value(QStringLiteral("RegistrationState")).toUInt();
    snap.gpp.operatorCode = gProps.value(QStringLiteral("OperatorCode")).toString();
    snap.gpp.operatorName = gProps.value(QStringLiteral("OperatorName")).toString();
    snap.gpp.epsUeMode = gProps.value(QStringLiteral("EpsUeModeOperation")).toUInt();
    snap.gpp.packetServiceState = gProps.value(QStringLiteral("PacketServiceState")).toUInt();

    const QVariantMap rejMap = extractVariantMap(gProps.value(QStringLiteral("NetworkRejection")));
    if (rejMap.contains(QStringLiteral("error"))) {
        Rejection rej;
        rej.error = rejMap.value(QStringLiteral("error")).toUInt();
        rej.operatorId = rejMap.value(QStringLiteral("operator-id")).toString();
        rej.operatorName = rejMap.value(QStringLiteral("operator-name")).toString();
        rej.accessTechnology = rejMap.value(QStringLiteral("access-technology")).toUInt();
        snap.gpp.rejection = rej;
    }

    const QVariantMap initSettings = extractVariantMap(gProps.value(QStringLiteral("InitialEpsBearerSettings")));
    snap.gpp.initialBearer = bearerFromDict(initSettings);
    if (!snap.gpp.initialBearer.has_value()) {
        const QDBusObjectPath bearerPath = gProps.value(QStringLiteral("InitialEpsBearer")).value<QDBusObjectPath>();
        if (!bearerPath.path().isEmpty() && bearerPath.path() != QLatin1String("/")) {
            QString bErr;
            const QVariantMap bProps = getAllProps(bearerPath.path(), QString::fromLatin1(kIfaceBearer), &bErr);
            if (bErr.isEmpty()) {
                snap.gpp.initialBearer = bearerFromDict(extractVariantMap(bProps.value(QStringLiteral("Properties"))));
            }
        }
    }

    return snap;
}

bool setEpsUeMode(const QString &path, quint32 mode, QString *error) {
    ensureMetaTypes();
    QDBusInterface iface(QString::fromLatin1(kService), path, QString::fromLatin1(kIface3gpp),
                         QDBusConnection::systemBus());
    QDBusMessage reply = iface.call(QStringLiteral("SetEpsUeModeOperation"), mode);
    if (reply.type() == QDBusMessage::ErrorMessage) {
        if (error) *error = reply.errorMessage();
        return false;
    }
    return true;
}

bool setModes(const QString &path, quint32 allowed, quint32 preferred, QString *error) {
    ensureMetaTypes();
    QDBusInterface iface(QString::fromLatin1(kService), path, QString::fromLatin1(kIfaceModem),
                         QDBusConnection::systemBus());
    DbusModePair pair{allowed, preferred};
    QDBusMessage reply = iface.call(QStringLiteral("SetCurrentModes"), QVariant::fromValue(pair));
    if (reply.type() == QDBusMessage::ErrorMessage) {
        if (error) *error = reply.errorMessage();
        return false;
    }
    return true;
}

} // namespace cellular::mm
