#include "persist.h"

#include <QFile>
#include <QFileInfo>
#include <QProcess>

namespace cellular::persist {

bool available() {
    return QFileInfo::exists(QString::fromLatin1(kSetupPath))
        && QFileInfo::exists(QString::fromLatin1(kHelperPath));
}

std::optional<QString> readFile(QString *error) {
    QFile f(QString::fromLatin1(kModemModeFile));
    if (!f.exists()) {
        return std::nullopt;
    }
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text)) {
        if (error) *error = f.errorString();
        return std::nullopt;
    }
    return QString::fromUtf8(f.readAll());
}

static bool runPkexec(const QStringList &args, const QByteArray &stdinData, QString *error) {
    QProcess proc;
    QStringList fullArgs;
    fullArgs << QString::fromLatin1(kHelperPath) << args;
    proc.start(QStringLiteral("pkexec"), fullArgs);
    if (!proc.waitForStarted(5000)) {
        if (error) *error = QStringLiteral("pkexec: %1").arg(proc.errorString());
        return false;
    }
    if (!stdinData.isEmpty()) {
        proc.write(stdinData);
    }
    proc.closeWriteChannel();
    if (!proc.waitForFinished(30000)) {
        proc.kill();
        if (error) *error = QStringLiteral("pkexec: timed out");
        return false;
    }
    if (proc.exitStatus() == QProcess::NormalExit && proc.exitCode() == 0) {
        return true;
    }
    QString msg = QString::fromUtf8(proc.readAllStandardError()).trimmed();
    if (msg.isEmpty()) {
        msg = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
    }
    if (msg.isEmpty()) {
        if (proc.exitCode() == 127) {
            msg = QStringLiteral("pkexec: not authorized");
        } else {
            msg = QStringLiteral("pkexec: exited with %1").arg(proc.exitCode());
        }
    }
    if (error) *error = msg;
    return false;
}

bool writeFile(const QString &text, QString *error) {
    return runPkexec({}, text.toUtf8(), error);
}

bool forgetFile(QString *error) {
    return runPkexec({QStringLiteral("--delete")}, {}, error);
}

} // namespace cellular::persist
