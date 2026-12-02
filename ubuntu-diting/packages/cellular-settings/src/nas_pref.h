#pragma once

#include "modem_mode.h"
#include <QString>
#include <optional>

namespace cellular::nas {

inline constexpr const char *kToolPath = "/usr/lib/diting/diting-nas-pref";

struct Preference {
    std::optional<Usage> usage;
    std::optional<ServiceDomain> serviceDomain;

    std::optional<quint32> ueMode() const;
};

bool available();
Preference parseOutput(const QString &text, QString *error = nullptr);
std::optional<Preference> read(QString *error = nullptr);
bool apply(Usage usage, ServiceDomain domain, QString *error = nullptr);

} // namespace cellular::nas
