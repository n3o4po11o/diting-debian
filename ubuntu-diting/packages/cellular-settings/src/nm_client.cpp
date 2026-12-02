#include "nm_client.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusReply>
#include <QUuid>

namespace {

struct DbusStateReason {
    quint32 state = 0;
    quint32 reason = 0;
};

QDBusArgument &operator<<(QDBusArgument &arg, const DbusStateReason &sr) {
    arg.beginStructure();
    arg << sr.state << sr.reason;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, DbusStateReason &sr) {
    arg.beginStructure();
    arg >> sr.state >> sr.reason;
    arg.endStructure();
    return arg;
}

void ensureNmMetaTypes() {
    static const bool registered = []() {
        qDBusRegisterMetaType<DbusStateReason>();
        qDBusRegisterMetaType<cellular::nm::Settings>();
        return true;
    }();
    Q_UNUSED(registered);
}

constexpr const char *kNmService = "org.freedesktop.NetworkManager";
constexpr const char *kNmRoot = "/org/freedesktop/NetworkManager";
constexpr const char *kNmSettingsPath = "/org/freedesktop/NetworkManager/Settings";
constexpr const char *kIfaceManager = "org.freedesktop.NetworkManager";
constexpr const char *kIfaceSettings = "org.freedesktop.NetworkManager.Settings";
constexpr const char *kIfaceConn = "org.freedesktop.NetworkManager.Settings.Connection";
constexpr const char *kIfaceDevice = "org.freedesktop.NetworkManager.Device";
constexpr const char *kIfaceActive = "org.freedesktop.NetworkManager.Connection.Active";

QVariantMap getAllProps(const QString &path, const QString &iface, QString *error) {
    QDBusInterface prop(QString::fromLatin1(kNmService), path,
                        QStringLiteral("org.freedesktop.DBus.Properties"),
                        QDBusConnection::systemBus());
    QDBusReply<QVariantMap> reply = prop.call(QStringLiteral("GetAll"), iface);
    if (!reply.isValid()) {
        if (error) *error = reply.error().message();
        return {};
    }
    return reply.value();
}

QList<QDBusObjectPath> getObjectPaths(const QString &path, const QString &iface, const QString &propName, QString *error) {
    QDBusInterface prop(QString::fromLatin1(kNmService), path,
                        QStringLiteral("org.freedesktop.DBus.Properties"),
                        QDBusConnection::systemBus());
    QDBusReply<QVariant> reply = prop.call(QStringLiteral("Get"), iface, propName);
    if (!reply.isValid()) {
        if (error) *error = reply.error().message();
        return {};
    }
    const QVariant v = reply.value();
    if (v.canConvert<QList<QDBusObjectPath>>()) {
        return v.value<QList<QDBusObjectPath>>();
    }
    if (v.canConvert<QDBusArgument>()) {
        return qdbus_cast<QList<QDBusObjectPath>>(v.value<QDBusArgument>());
    }
    return {};
}

} // namespace

Q_DECLARE_METATYPE(DbusStateReason)
Q_DECLARE_METATYPE(cellular::nm::Settings)

namespace cellular::nm {

QString ipTypeLabel(IpType t) {
    switch (t) {
    case IpType::Auto: return QStringLiteral("Automatic");
    case IpType::Ipv4v6: return QStringLiteral("IPv4 & IPv6");
    case IpType::Ipv4: return QStringLiteral("IPv4 only");
    case IpType::Ipv6: return QStringLiteral("IPv6 only");
    }
    return QStringLiteral("Automatic");
}

IpType ipTypeFromMm(quint32 mmFamily) {
    switch (mmFamily) {
    case 1: return IpType::Ipv4;
    case 2: return IpType::Ipv6;
    case 3:
    case 4: return IpType::Ipv4v6;
    default: return IpType::Auto;
    }
}

IpType ipTypeOfSettings(const Settings &settings) {
    const QString v4 = settings.value(QStringLiteral("ipv4")).value(QStringLiteral("method")).toString();
    const QString v6 = settings.value(QStringLiteral("ipv6")).value(QStringLiteral("method")).toString();
    if (v4 == QLatin1String("disabled") && !v6.isEmpty() && v6 != QLatin1String("disabled")) {
        return IpType::Ipv6;
    }
    if (v6 == QLatin1String("disabled") && !v4.isEmpty() && v4 != QLatin1String("disabled")) {
        return IpType::Ipv4;
    }
    if (!v4.isEmpty() && !v6.isEmpty()) {
        return IpType::Ipv4v6;
    }
    return IpType::Auto;
}

Form formOfProfile(const Profile &profile) {
    Form f;
    const QVariantMap conn = profile.settings.value(QStringLiteral("connection"));
    const QVariantMap gsm = profile.settings.value(QStringLiteral("gsm"));
    f.id = conn.value(QStringLiteral("id")).toString();
    f.apn = gsm.value(QStringLiteral("apn")).toString();
    f.ipType = ipTypeOfSettings(profile.settings);
    f.autoconnect = conn.contains(QStringLiteral("autoconnect"))
        ? conn.value(QStringLiteral("autoconnect")).toBool()
        : true;
    const QVariant retriesVar = conn.value(QStringLiteral("autoconnect-retries"));
    if (retriesVar.isValid() && retriesVar.toInt() >= 0) {
        f.autoconnectRetries = retriesVar.toInt();
    } else {
        f.autoconnectRetries = kDefaultRetries;
    }
    f.homeOnly = gsm.value(QStringLiteral("home-only")).toBool();
    f.username = gsm.value(QStringLiteral("username")).toString();
    f.password = std::nullopt;
    return f;
}

void applyFormToSettings(Settings &settings, const Form &form) {
    QVariantMap &conn = settings[QStringLiteral("connection")];
    conn[QStringLiteral("id")] = form.id;
    conn[QStringLiteral("type")] = QStringLiteral("gsm");
    conn[QStringLiteral("autoconnect")] = form.autoconnect;
    conn[QStringLiteral("autoconnect-retries")] = form.autoconnectRetries;

    QVariantMap &gsm = settings[QStringLiteral("gsm")];
    gsm[QStringLiteral("apn")] = form.apn;
    gsm[QStringLiteral("home-only")] = form.homeOnly;
    gsm.remove(QStringLiteral("ip-type"));
    if (form.username.isEmpty()) {
        gsm.remove(QStringLiteral("username"));
    } else {
        gsm[QStringLiteral("username")] = form.username;
    }
    if (form.password.has_value()) {
        if (form.password->isEmpty()) {
            gsm.remove(QStringLiteral("password"));
        } else {
            gsm[QStringLiteral("password")] = *form.password;
        }
    }

    const bool wantV4 = (form.ipType != IpType::Ipv6);
    const bool wantV6 = (form.ipType != IpType::Ipv4);
    for (const auto &[group, want] : {std::pair{QStringLiteral("ipv4"), wantV4},
                                      std::pair{QStringLiteral("ipv6"), wantV6}}) {
        QVariantMap &ip = settings[group];
        const QString cur = ip.value(QStringLiteral("method")).toString();
        if (want) {
            if (cur.isEmpty() || cur == QLatin1String("disabled")) {
                ip[QStringLiteral("method")] = QStringLiteral("auto");
            }
        } else {
            ip[QStringLiteral("method")] = QStringLiteral("disabled");
        }
    }
}

Settings newSettingsFromForm(const Form &form, const QString &uuid) {
    Settings s;
    QVariantMap identity;
    identity[QStringLiteral("id")] = form.id;
    identity[QStringLiteral("uuid")] = uuid;
    identity[QStringLiteral("type")] = QStringLiteral("gsm");
    s[QStringLiteral("connection")] = identity;

    for (const QString &g : {QStringLiteral("ipv4"), QStringLiteral("ipv6")}) {
        QVariantMap ip;
        ip[QStringLiteral("method")] = QStringLiteral("auto");
        s[g] = ip;
    }
    applyFormToSettings(s, form);
    return s;
}

State readState(QString *error) {
    ensureNmMetaTypes();
    State state;
    QString err;

    const auto devices = getObjectPaths(QString::fromLatin1(kNmRoot), QString::fromLatin1(kIfaceManager),
                                        QStringLiteral("Devices"), &err);
    if (!err.isEmpty()) {
        if (error) *error = err;
        return state;
    }
    for (const QDBusObjectPath &p : devices) {
        QString dErr;
        const QVariantMap props = getAllProps(p.path(), QString::fromLatin1(kIfaceDevice), &dErr);
        if (!dErr.isEmpty()) continue;
        if (props.value(QStringLiteral("DeviceType")).toUInt() == kDeviceTypeModem) {
            Device d;
            d.path = p.path();
            d.interfaceName = props.value(QStringLiteral("Interface")).toString();
            d.deviceType = kDeviceTypeModem;
            d.udi = props.value(QStringLiteral("Udi")).toString();
            d.state = props.value(QStringLiteral("State")).toUInt();
            const QVariant srVar = props.value(QStringLiteral("StateReason"));
            if (srVar.canConvert<QDBusArgument>()) {
                DbusStateReason sr{};
                srVar.value<QDBusArgument>() >> sr;
                d.reason = sr.reason;
            }
            state.device = d;
            break;
        }
    }

    QDBusInterface settingsIface(QString::fromLatin1(kNmService), QString::fromLatin1(kNmSettingsPath),
                                 QString::fromLatin1(kIfaceSettings), QDBusConnection::systemBus());
    QDBusReply<QList<QDBusObjectPath>> connsReply = settingsIface.call(QStringLiteral("ListConnections"));
    if (connsReply.isValid()) {
        for (const QDBusObjectPath &cp : connsReply.value()) {
            QDBusInterface cIface(QString::fromLatin1(kNmService), cp.path(),
                                  QString::fromLatin1(kIfaceConn), QDBusConnection::systemBus());
            QDBusReply<Settings> sReply = cIface.call(QStringLiteral("GetSettings"));
            if (!sReply.isValid()) continue;
            const Settings s = sReply.value();
            if (s.value(QStringLiteral("connection")).value(QStringLiteral("type")).toString() == QLatin1String("gsm")) {
                Profile prof;
                prof.path = cp.path();
                prof.settings = s;
                state.connections.append(prof);
            }
        }
    }

    const auto actives = getObjectPaths(QString::fromLatin1(kNmRoot), QString::fromLatin1(kIfaceManager),
                                        QStringLiteral("ActiveConnections"), &err);
    for (const QDBusObjectPath &ap : actives) {
        QString aErr;
        const QVariantMap props = getAllProps(ap.path(), QString::fromLatin1(kIfaceActive), &aErr);
        if (!aErr.isEmpty()) continue;
        Active a;
        a.path = ap.path();
        a.connection = props.value(QStringLiteral("Connection")).value<QDBusObjectPath>().path();
        a.state = props.value(QStringLiteral("State")).toUInt();
        state.active.append(a);
    }

    return state;
}

bool saveForm(const Form &form, const QString &existingPath, QString *error) {
    ensureNmMetaTypes();
    if (!existingPath.isEmpty()) {
        QDBusInterface cIface(QString::fromLatin1(kNmService), existingPath,
                              QString::fromLatin1(kIfaceConn), QDBusConnection::systemBus());
        QDBusReply<Settings> sReply = cIface.call(QStringLiteral("GetSettings"));
        if (!sReply.isValid()) {
            if (error) *error = sReply.error().message();
            return false;
        }
        Settings s = sReply.value();
        applyFormToSettings(s, form);
        QDBusMessage upd = cIface.call(QStringLiteral("Update"), QVariant::fromValue(s));
        if (upd.type() == QDBusMessage::ErrorMessage) {
            if (error) *error = upd.errorMessage();
            return false;
        }
        return true;
    }

    const QString uuid = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const Settings s = newSettingsFromForm(form, uuid);
    QDBusInterface settingsIface(QString::fromLatin1(kNmService), QString::fromLatin1(kNmSettingsPath),
                                 QString::fromLatin1(kIfaceSettings), QDBusConnection::systemBus());
    QDBusReply<QDBusObjectPath> reply = settingsIface.call(QStringLiteral("AddConnection"), QVariant::fromValue(s));
    if (!reply.isValid()) {
        if (error) *error = reply.error().message();
        return false;
    }
    return true;
}

bool deleteConnection(const QString &path, QString *error) {
    QDBusInterface cIface(QString::fromLatin1(kNmService), path,
                          QString::fromLatin1(kIfaceConn), QDBusConnection::systemBus());
    QDBusMessage reply = cIface.call(QStringLiteral("Delete"));
    if (reply.type() == QDBusMessage::ErrorMessage) {
        if (error) *error = reply.errorMessage();
        return false;
    }
    return true;
}

bool activate(const QString &profilePath, const QString &devicePath, QString *error) {
    QDBusInterface nm(QString::fromLatin1(kNmService), QString::fromLatin1(kNmRoot),
                      QString::fromLatin1(kIfaceManager), QDBusConnection::systemBus());
    QDBusReply<QDBusObjectPath> reply = nm.call(
        QStringLiteral("ActivateConnection"),
        QVariant::fromValue(QDBusObjectPath(profilePath)),
        QVariant::fromValue(QDBusObjectPath(devicePath)),
        QVariant::fromValue(QDBusObjectPath(QStringLiteral("/"))));
    if (!reply.isValid()) {
        if (error) *error = reply.error().message();
        return false;
    }
    return true;
}

bool deactivate(const QString &activePath, QString *error) {
    QDBusInterface nm(QString::fromLatin1(kNmService), QString::fromLatin1(kNmRoot),
                      QString::fromLatin1(kIfaceManager), QDBusConnection::systemBus());
    QDBusMessage reply = nm.call(QStringLiteral("DeactivateConnection"),
                                 QVariant::fromValue(QDBusObjectPath(activePath)));
    if (reply.type() == QDBusMessage::ErrorMessage) {
        if (error) *error = reply.errorMessage();
        return false;
    }
    return true;
}

} // namespace cellular::nm
