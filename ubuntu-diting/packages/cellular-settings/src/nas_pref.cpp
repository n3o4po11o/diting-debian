#include "nas_pref.h"

#include <QFileInfo>
#include <QProcess>

namespace cellular::nas {

std::optional<quint32> Preference::ueMode() const {
    if (!usage.has_value() || !serviceDomain.has_value()) {
        return std::nullopt;
    }
    return eps::mode(*usage, *serviceDomain);
}

bool available() {
    return QFileInfo::exists(QString::fromLatin1(kToolPath));
}

static bool runTool(const QStringList &args, QString *stdoutOut, QString *error) {
    QProcess proc;
    proc.start(QString::fromLatin1(kToolPath), args);
    if (!proc.waitForStarted(5000)) {
        if (error) *error = QStringLiteral("%1: %2").arg(QLatin1String(kToolPath), proc.errorString());
        return false;
    }
    // apply() polls the modem for up to ~30 s
    if (!proc.waitForFinished(35000)) {
        proc.kill();
        if (error) *error = QStringLiteral("%1: timed out").arg(QLatin1String(kToolPath));
        return false;
    }
    const QString out = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
    const QString err = QString::fromUtf8(proc.readAllStandardError()).trimmed();
    if (proc.exitStatus() != QProcess::NormalExit || proc.exitCode() != 0) {
        if (error) *error = err.isEmpty() ? out : err;
        return false;
    }
    if (stdoutOut) *stdoutOut = out;
    return true;
}

Preference parseOutput(const QString &text, QString *error) {
    Preference pref;
    std::optional<QString> usageStr;
    std::optional<QString> domainStr;
    for (const QString &line : text.split(QLatin1Char('\n'))) {
        if (line.startsWith(QLatin1String("usage:"))) {
            usageStr = line.mid(6).trimmed();
        } else if (line.startsWith(QLatin1String("service-domain:"))) {
            domainStr = line.mid(15).trimmed();
        }
    }
    if (!usageStr.has_value()) {
        if (error) *error = QStringLiteral("%1: no usage in its answer").arg(QLatin1String(kToolPath));
        return pref;
    }
    if (!domainStr.has_value()) {
        if (error) *error = QStringLiteral("%1: no service domain in its answer").arg(QLatin1String(kToolPath));
        return pref;
    }
    if (usageStr->endsWith(QLatin1String("-centric"))) {
        pref.usage = usageFromToken(usageStr->chopped(8));
    }
    pref.serviceDomain = serviceDomainFromToken(*domainStr);
    return pref;
}

std::optional<Preference> read(QString *error) {
    QString out;
    if (!runTool({}, &out, error)) {
        return std::nullopt;
    }
    QString parseErr;
    Preference pref = parseOutput(out, &parseErr);
    if (!parseErr.isEmpty()) {
        if (error) *error = parseErr;
        return std::nullopt;
    }
    return pref;
}

bool apply(Usage usage, ServiceDomain domain, QString *error) {
    const QStringList args = {
        QStringLiteral("usage=%1").arg(usageToken(usage)),
        QStringLiteral("service-domain=%1").arg(serviceDomainToken(domain)),
    };
    return runTool(args, nullptr, error);
}

} // namespace cellular::nas
