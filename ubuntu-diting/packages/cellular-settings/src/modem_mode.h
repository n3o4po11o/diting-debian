#pragma once

#include <QString>
#include <QList>
#include <QMetaType>
#include <optional>
#include <cstdint>

namespace cellular {

enum class Rat : int {
    G2 = 0,
    G3 = 1,
    G4 = 2,
    G5 = 3,
};

QString ratToken(Rat rat);
QString ratName(Rat rat);
quint32 ratBit(Rat rat);
std::optional<Rat> ratFromBit(quint32 bit);
std::optional<Rat> ratFromToken(const QString &token);
QString ratMaskTokens(quint32 mask);

enum class Usage {
    Voice,
    Data,
};

QString usageToken(Usage usage);
std::optional<Usage> usageFromToken(const QString &token);

enum class ServiceDomain {
    CsOnly,
    PsOnly,
    CsPs,
    PsAttach,
    PsDetach,
};

QString serviceDomainToken(ServiceDomain domain);
std::optional<ServiceDomain> serviceDomainFromToken(const QString &token);

namespace eps {
inline constexpr quint32 PS_1 = 1;
inline constexpr quint32 PS_2 = 2;
inline constexpr quint32 CSPS_1 = 3;
inline constexpr quint32 CSPS_2 = 4;

std::optional<Usage> usage(quint32 mode);
std::optional<ServiceDomain> serviceDomain(quint32 mode);
std::optional<quint32> mode(Usage usage, ServiceDomain domain);
} // namespace eps

struct ModemMode {
    QList<Rat> allowed;
    std::optional<Rat> preferred;
    std::optional<Usage> usage;
    std::optional<ServiceDomain> serviceDomain;

    static ModemMode defaults();
    static ModemMode parse(const QString &text);
    QString toText() const;
    quint32 mask() const;
};

struct Preset {
    quint32 allowed;
    std::optional<Rat> preferred;

    QString label() const;
};

const QList<Preset> &allPresets();

QString describeAccessTech(quint32 mask);
QString describeModemState(quint32 state);
QString describeFailedReason(quint32 reason);
QString describePowerState(quint32 state);
QString describeRegState(quint32 state);
QString describePacketState(quint32 state);
QString describeEpsUeMode(quint32 mode);
QString describeNetworkError(quint32 code);
QString describeNmDeviceState(quint32 state);
QString describeNmStateReason(quint32 reason);
QString describeModePair(quint32 allowed, quint32 preferred);

} // namespace cellular
