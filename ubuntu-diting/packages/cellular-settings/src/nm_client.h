#pragma once

#include <QMap>
#include <QList>
#include <QString>
#include <QVariantMap>
#include <optional>

namespace cellular::nm {

inline constexpr quint32 kDeviceTypeModem = 8;
inline constexpr qint32 kDefaultRetries = 4;

using Settings = QMap<QString, QVariantMap>;

enum class IpType : int {
    Auto = 0,
    Ipv4v6 = 1,
    Ipv4 = 2,
    Ipv6 = 3,
};

QString ipTypeLabel(IpType t);
IpType ipTypeFromMm(quint32 mmFamily);
IpType ipTypeOfSettings(const Settings &settings);

struct Device {
    QString path;
    QString interfaceName;
    quint32 deviceType = 0;
    QString udi;
    quint32 state = 0;
    quint32 reason = 0;
};

struct Profile {
    QString path;
    Settings settings;
};

struct Active {
    QString path;
    QString connection;
    quint32 state = 0;
};

struct State {
    std::optional<Device> device;
    QList<Profile> connections;
    QList<Active> active;
};

struct Form {
    QString id;
    QString apn;
    IpType ipType = IpType::Auto;
    bool autoconnect = true;
    qint32 autoconnectRetries = 1;
    bool homeOnly = false;
    QString username;
    // std::nullopt = keep as is; empty = remove; non-empty = set
    std::optional<QString> password;
};

Form formOfProfile(const Profile &profile);
Settings newSettingsFromForm(const Form &form, const QString &uuid);
void applyFormToSettings(Settings &settings, const Form &form);

State readState(QString *error = nullptr);
bool saveForm(const Form &form, const QString &existingPath, QString *error = nullptr);
bool deleteConnection(const QString &path, QString *error = nullptr);
bool activate(const QString &profilePath, const QString &devicePath, QString *error = nullptr);
bool deactivate(const QString &activePath, QString *error = nullptr);

} // namespace cellular::nm
