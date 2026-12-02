#pragma once

#include <QString>
#include <optional>

namespace cellular::persist {

inline constexpr const char *kModemModeFile = "/etc/diting/modem-mode";
inline constexpr const char *kHelperPath = "/usr/libexec/cellular-settings-write-modem-mode";
inline constexpr const char *kSetupPath = "/usr/lib/diting/diting-modem-setup";

bool available();
std::optional<QString> readFile(QString *error = nullptr);
bool writeFile(const QString &text, QString *error = nullptr);
bool forgetFile(QString *error = nullptr);

} // namespace cellular::persist
