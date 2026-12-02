#include "modem_mode.h"

#include <QStringList>
#include <array>

namespace cellular {

static constexpr std::array<Rat, 4> kAllRats = {Rat::G2, Rat::G3, Rat::G4, Rat::G5};

QString ratToken(Rat rat) {
    switch (rat) {
    case Rat::G2: return QStringLiteral("2g");
    case Rat::G3: return QStringLiteral("3g");
    case Rat::G4: return QStringLiteral("4g");
    case Rat::G5: return QStringLiteral("5g");
    }
    return {};
}

QString ratName(Rat rat) {
    switch (rat) {
    case Rat::G2: return QStringLiteral("2G");
    case Rat::G3: return QStringLiteral("3G");
    case Rat::G4: return QStringLiteral("4G");
    case Rat::G5: return QStringLiteral("5G");
    }
    return {};
}

quint32 ratBit(Rat rat) {
    return 1u << (static_cast<quint32>(rat) + 1u);
}

std::optional<Rat> ratFromBit(quint32 bit) {
    for (Rat r : kAllRats) {
        if (ratBit(r) == bit) {
            return r;
        }
    }
    return std::nullopt;
}

std::optional<Rat> ratFromToken(const QString &token) {
    for (Rat r : kAllRats) {
        if (ratToken(r) == token) {
            return r;
        }
    }
    return std::nullopt;
}

QString ratMaskTokens(quint32 mask) {
    QStringList parts;
    for (Rat r : kAllRats) {
        if (mask & ratBit(r)) {
            parts.append(ratToken(r));
        }
    }
    return parts.join(QLatin1Char('|'));
}

QString usageToken(Usage usage) {
    return usage == Usage::Voice ? QStringLiteral("voice") : QStringLiteral("data");
}

std::optional<Usage> usageFromToken(const QString &token) {
    if (token == QLatin1String("voice")) return Usage::Voice;
    if (token == QLatin1String("data")) return Usage::Data;
    return std::nullopt;
}

QString serviceDomainToken(ServiceDomain domain) {
    switch (domain) {
    case ServiceDomain::CsOnly: return QStringLiteral("cs-only");
    case ServiceDomain::PsOnly: return QStringLiteral("ps-only");
    case ServiceDomain::CsPs: return QStringLiteral("cs-ps");
    case ServiceDomain::PsAttach: return QStringLiteral("cs-attach");
    case ServiceDomain::PsDetach: return QStringLiteral("ps-detach");
    }
    return {};
}

std::optional<ServiceDomain> serviceDomainFromToken(const QString &token) {
    if (token == QLatin1String("cs-only")) return ServiceDomain::CsOnly;
    if (token == QLatin1String("ps-only")) return ServiceDomain::PsOnly;
    if (token == QLatin1String("cs-ps")) return ServiceDomain::CsPs;
    if (token == QLatin1String("cs-attach")) return ServiceDomain::PsAttach;
    if (token == QLatin1String("ps-detach")) return ServiceDomain::PsDetach;
    return std::nullopt;
}

namespace eps {

std::optional<Usage> usage(quint32 mode) {
    if (mode == PS_1 || mode == CSPS_1) return Usage::Voice;
    if (mode == PS_2 || mode == CSPS_2) return Usage::Data;
    return std::nullopt;
}

std::optional<ServiceDomain> serviceDomain(quint32 mode) {
    if (mode == PS_1 || mode == PS_2) return ServiceDomain::PsOnly;
    if (mode == CSPS_1 || mode == CSPS_2) return ServiceDomain::CsPs;
    return std::nullopt;
}

std::optional<quint32> mode(Usage u, ServiceDomain d) {
    if (u == Usage::Voice && d == ServiceDomain::PsOnly) return PS_1;
    if (u == Usage::Data && d == ServiceDomain::PsOnly) return PS_2;
    if (u == Usage::Voice && d == ServiceDomain::CsPs) return CSPS_1;
    if (u == Usage::Data && d == ServiceDomain::CsPs) return CSPS_2;
    return std::nullopt;
}

} // namespace eps

static std::optional<QString> assignValue(const QString &rest) {
    QString s = rest.trimmed();
    if (!s.startsWith(QLatin1Char('='))) return std::nullopt;
    s = s.mid(1).trimmed();
    if (s.isEmpty()) return std::nullopt;
    const QChar quote = s.at(0);
    if (quote != QLatin1Char('"') && quote != QLatin1Char('\'')) return std::nullopt;
    const int end = s.indexOf(quote, 1);
    if (end < 0) return std::nullopt;
    if (!s.mid(end + 1).trimmed().isEmpty()) return std::nullopt;
    const QString value = s.mid(1, end - 1);
    if (value.contains(QLatin1Char('\\')) || value.contains(QLatin1Char('$')) || value.contains(QLatin1Char('`'))) {
        return std::nullopt;
    }
    return value;
}

ModemMode ModemMode::defaults() {
    ModemMode m;
    m.allowed = {Rat::G2, Rat::G3, Rat::G4, Rat::G5};
    return m;
}

ModemMode ModemMode::parse(const QString &text) {
    std::optional<QString> allowedRaw;
    std::optional<QString> preferredRaw;
    std::optional<QString> usageRaw;
    std::optional<QString> domainRaw;

    for (const QString &rawLine : text.split(QLatin1Char('\n'))) {
        const QString line = rawLine.trimmed();
        auto checkKey = [&](const QString &key, std::optional<QString> &slot) {
            if (line.startsWith(key)) {
                if (auto val = assignValue(line.mid(key.size()))) {
                    slot = val;
                }
            }
        };
        checkKey(QStringLiteral("allowed"), allowedRaw);
        checkKey(QStringLiteral("preferred"), preferredRaw);
        checkKey(QStringLiteral("usage"), usageRaw);
        checkKey(QStringLiteral("service_domain"), domainRaw);
    }

    ModemMode out = defaults();
    if (allowedRaw.has_value()) {
        const QStringList words = allowedRaw->split(QLatin1Char('|'), Qt::SkipEmptyParts);
        QList<Rat> parsed;
        bool valid = true;
        for (const QString &w : words) {
            if (auto r = ratFromToken(w)) {
                parsed.append(*r);
            } else {
                valid = false;
                break;
            }
        }
        if (valid) {
            out.allowed = parsed;
        }
    }

    if (preferredRaw.has_value()) {
        const QString tokensWrap = QLatin1Char('|') + ratMaskTokens(out.mask()) + QLatin1Char('|');
        if (tokensWrap.contains(QLatin1Char('|') + *preferredRaw + QLatin1Char('|'))) {
            out.preferred = ratFromToken(*preferredRaw);
        }
    }

    if (usageRaw.has_value()) {
        out.usage = usageFromToken(*usageRaw);
    }
    if (domainRaw.has_value()) {
        out.serviceDomain = serviceDomainFromToken(*domainRaw);
    }
    return out;
}

QString ModemMode::toText() const {
    QStringList allowedTokens;
    for (Rat r : allowed) {
        allowedTokens.append(ratToken(r));
    }
    QString text = QStringLiteral(
        "# /etc/diting/modem-mode: read by diting-modem-setup at every boot.\n"
        "# Written by Cellular Settings. Keep to key=\"value\" lines.\n");
    text += QStringLiteral("allowed=\"%1\"\n").arg(allowedTokens.join(QLatin1Char('|')));
    if (preferred.has_value()) {
        text += QStringLiteral("preferred=\"%1\"\n").arg(ratToken(*preferred));
    }
    if (usage.has_value()) {
        text += QStringLiteral("usage=\"%1\"\n").arg(usageToken(*usage));
    }
    if (serviceDomain.has_value()) {
        text += QStringLiteral("service_domain=\"%1\"\n").arg(serviceDomainToken(*serviceDomain));
    }
    return text;
}

quint32 ModemMode::mask() const {
    quint32 m = 0;
    for (Rat r : allowed) {
        m |= ratBit(r);
    }
    return m;
}

static constexpr quint32 maskOf(std::initializer_list<Rat> rats) {
    quint32 m = 0;
    for (Rat r : rats) {
        m |= 1u << (static_cast<quint32>(r) + 1u);
    }
    return m;
}

const QList<Preset> &allPresets() {
    static const QList<Preset> presets = {
        {maskOf({Rat::G2, Rat::G3, Rat::G4, Rat::G5}), Rat::G5},
        {maskOf({Rat::G2, Rat::G3, Rat::G4, Rat::G5}), Rat::G4},
        {maskOf({Rat::G2, Rat::G3, Rat::G4, Rat::G5}), std::nullopt},
        {maskOf({Rat::G3, Rat::G4, Rat::G5}), Rat::G5},
        {maskOf({Rat::G3, Rat::G4, Rat::G5}), Rat::G4},
        {maskOf({Rat::G3, Rat::G4, Rat::G5}), std::nullopt},
        {maskOf({Rat::G4, Rat::G5}), Rat::G5},
        {maskOf({Rat::G4, Rat::G5}), Rat::G4},
        {maskOf({Rat::G4, Rat::G5}), std::nullopt},
        {maskOf({Rat::G2, Rat::G3, Rat::G4}), Rat::G4},
        {maskOf({Rat::G2, Rat::G3, Rat::G4}), std::nullopt},
        {maskOf({Rat::G3, Rat::G4}), Rat::G4},
        {maskOf({Rat::G3, Rat::G4}), std::nullopt},
        {maskOf({Rat::G2, Rat::G3}), Rat::G3},
        {maskOf({Rat::G2, Rat::G3}), std::nullopt},
        {maskOf({Rat::G5}), std::nullopt},
        {maskOf({Rat::G4}), std::nullopt},
        {maskOf({Rat::G3}), std::nullopt},
        {maskOf({Rat::G2}), std::nullopt},
    };
    return presets;
}

QString Preset::label() const {
    return describeModePair(allowed, preferred.has_value() ? ratBit(*preferred) : 0u);
}

QString describeModePair(quint32 allowed, quint32 preferred) {
    QStringList names;
    for (Rat r : kAllRats) {
        if (allowed & ratBit(r)) {
            names.append(ratName(r));
        }
    }
    if (names.isEmpty()) {
        return QStringLiteral("None");
    }
    QString base = names.join(QStringLiteral(", "));
    if (auto p = ratFromBit(preferred)) {
        if (names.size() > 1) {
            return QStringLiteral("%1 (%2 preferred)").arg(base, ratName(*p));
        }
    }
    return base;
}

QString describeAccessTech(quint32 mask) {
    if (mask == 0) return QStringLiteral("None");
    QStringList list;
    if (mask & (1u << 14)) list << QStringLiteral("LTE");
    if (mask & (1u << 15)) list << QStringLiteral("5G NR");
    if (mask & ((1u << 5) | (1u << 6) | (1u << 7) | (1u << 8) | (1u << 9))) list << QStringLiteral("3G");
    if (mask & ((1u << 1) | (1u << 2) | (1u << 3) | (1u << 4))) list << QStringLiteral("2G");
    if (list.isEmpty()) return QStringLiteral("0x%1").arg(mask, 0, 16);
    return list.join(QStringLiteral(" + "));
}

QString describeModemState(quint32 state) {
    switch (state) {
    case 0: return QStringLiteral("Failed");
    case 1: return QStringLiteral("Unknown");
    case 2: return QStringLiteral("Initializing");
    case 3: return QStringLiteral("Locked");
    case 4: return QStringLiteral("Disabled");
    case 5: return QStringLiteral("Disabling");
    case 6: return QStringLiteral("Enabling");
    case 7: return QStringLiteral("Enabled");
    case 8: return QStringLiteral("Searching");
    case 9: return QStringLiteral("Registered");
    case 10: return QStringLiteral("Disconnecting");
    case 11: return QStringLiteral("Connecting");
    case 12: return QStringLiteral("Connected");
    default: return QStringLiteral("State %1").arg(state);
    }
}

QString describeFailedReason(quint32 reason) {
    switch (reason) {
    case 0: return {};
    case 1: return QStringLiteral("Unknown");
    case 2: return QStringLiteral("SIM missing");
    case 3: return QStringLiteral("SIM error");
    default: return QStringLiteral("Reason %1").arg(reason);
    }
}

QString describePowerState(quint32 state) {
    switch (state) {
    case 0: return QStringLiteral("Unknown");
    case 1: return QStringLiteral("Off");
    case 2: return QStringLiteral("Low");
    case 3: return QStringLiteral("On");
    default: return QStringLiteral("Power %1").arg(state);
    }
}

QString describeRegState(quint32 state) {
    switch (state) {
    case 0: return QStringLiteral("Idle");
    case 1: return QStringLiteral("Home");
    case 2: return QStringLiteral("Searching");
    case 3: return QStringLiteral("Denied");
    case 4: return QStringLiteral("Unknown");
    case 5: return QStringLiteral("Roaming");
    case 6: return QStringLiteral("Home (SMS only)");
    case 7: return QStringLiteral("Roaming (SMS only)");
    case 8: return QStringLiteral("Emergency only");
    case 9: return QStringLiteral("Home (CSFB not preferred)");
    case 10: return QStringLiteral("Roaming (CSFB not preferred)");
    default: return QStringLiteral("Reg %1").arg(state);
    }
}

QString describePacketState(quint32 state) {
    switch (state) {
    case 0: return QStringLiteral("Unknown");
    case 1: return QStringLiteral("Detached");
    case 2: return QStringLiteral("Attached");
    default: return QStringLiteral("Packet %1").arg(state);
    }
}

QString describeEpsUeMode(quint32 mode) {
    switch (mode) {
    case 0: return QStringLiteral("Unknown");
    case eps::PS_1: return QStringLiteral("PS mode 1 (voice-centric, EPS only)");
    case eps::PS_2: return QStringLiteral("PS mode 2 (data-centric, EPS only)");
    case eps::CSPS_1: return QStringLiteral("CS/PS mode 1 (voice-centric, CS+PS)");
    case eps::CSPS_2: return QStringLiteral("CS/PS mode 2 (data-centric, CS+PS)");
    default: return QStringLiteral("Mode %1").arg(mode);
    }
}

QString describeNetworkError(quint32 code) {
    switch (code) {
    case 0: return {};
    case 2: return QStringLiteral("IMSI unknown in HLR");
    case 3: return QStringLiteral("Illegal MS");
    case 6: return QStringLiteral("Illegal ME");
    case 7: return QStringLiteral("GPRS services not allowed");
    case 8: return QStringLiteral("GPRS and non-GPRS services not allowed");
    case 11: return QStringLiteral("PLMN not allowed");
    case 12: return QStringLiteral("Location area not allowed");
    case 13: return QStringLiteral("Roaming not allowed in this location area");
    case 14: return QStringLiteral("GPRS services not allowed in this PLMN");
    case 15: return QStringLiteral("No suitable cells in location area");
    case 18: return QStringLiteral("CS domain not available");
    case 22: return QStringLiteral("Congestion");
    default: return QStringLiteral("Error %1").arg(code);
    }
}

QString describeNmDeviceState(quint32 state) {
    switch (state) {
    case 0: return QStringLiteral("Unknown");
    case 10: return QStringLiteral("Unmanaged");
    case 20: return QStringLiteral("Unavailable");
    case 30: return QStringLiteral("Disconnected");
    case 40: return QStringLiteral("Prepare");
    case 50: return QStringLiteral("Config");
    case 60: return QStringLiteral("Need auth");
    case 70: return QStringLiteral("IP config");
    case 80: return QStringLiteral("IP check");
    case 90: return QStringLiteral("Secondaries");
    case 100: return QStringLiteral("Activated");
    case 110: return QStringLiteral("Deactivating");
    case 120: return QStringLiteral("Failed");
    default: return QStringLiteral("State %1").arg(state);
    }
}

QString describeNmStateReason(quint32 reason) {
    switch (reason) {
    case 0: return {};
    case 1: return QStringLiteral("Unknown");
    case 2: return QStringLiteral("Now managed");
    case 3: return QStringLiteral("Now unmanaged");
    case 4: return QStringLiteral("Config failed");
    case 5: return QStringLiteral("Config unavailable");
    case 6: return QStringLiteral("Config expired");
    case 7: return QStringLiteral("No secrets");
    case 16: return QStringLiteral("Modem busy");
    case 17: return QStringLiteral("Modem no dial tone");
    case 18: return QStringLiteral("Modem no carrier");
    case 19: return QStringLiteral("Modem dial timeout");
    case 20: return QStringLiteral("Modem dial failed");
    case 21: return QStringLiteral("Modem init failed");
    case 22: return QStringLiteral("GSM APN failed");
    case 23: return QStringLiteral("GSM registration not searching");
    case 24: return QStringLiteral("GSM registration denied");
    case 25: return QStringLiteral("GSM registration timeout");
    case 26: return QStringLiteral("GSM registration failed");
    case 27: return QStringLiteral("GSM PIN check failed");
    case 28: return QStringLiteral("Firmware missing");
    case 29: return QStringLiteral("Device removed");
    case 35: return QStringLiteral("Modem not found");
    case 42: return QStringLiteral("User requested");
    case 57: return QStringLiteral("Carrier changed");
    case 60: return QStringLiteral("Modem unavailable");
    default: return QStringLiteral("Reason %1").arg(reason);
    }
}

} // namespace cellular
