#include "modem_mode.h"
#include "nas_pref.h"
#include "nm_client.h"

#include <QTest>

using namespace cellular;

class CellularSettingsTests : public QObject {
    Q_OBJECT

private Q_SLOTS:
    void modemModeParseAndRoundTrip() {
        const QString text = QStringLiteral(
            "# comment\n"
            "allowed=\"3g|4g|5g\"\n"
            "preferred=\"5g\"\n"
            "usage=\"data\"\n"
            "service_domain=\"ps-only\"\n");
        const ModemMode m = ModemMode::parse(text);
        QCOMPARE(m.allowed.size(), 3);
        QCOMPARE(m.preferred, std::optional<Rat>(Rat::G5));
        QCOMPARE(m.usage, std::optional<Usage>(Usage::Data));
        QCOMPARE(m.serviceDomain, std::optional<ServiceDomain>(ServiceDomain::PsOnly));

        const ModemMode reparsed = ModemMode::parse(m.toText());
        QCOMPARE(reparsed.mask(), m.mask());
        QCOMPARE(reparsed.preferred, m.preferred);
        QCOMPARE(reparsed.usage, m.usage);
        QCOMPARE(reparsed.serviceDomain, m.serviceDomain);
    }

    void epsModeMapping() {
        QCOMPARE(eps::mode(Usage::Data, ServiceDomain::PsOnly), std::optional<quint32>(eps::PS_2));
        QCOMPARE(eps::mode(Usage::Voice, ServiceDomain::CsPs), std::optional<quint32>(eps::CSPS_1));
        QCOMPARE(eps::usage(eps::CSPS_2), std::optional<Usage>(Usage::Data));
        QCOMPARE(eps::serviceDomain(eps::PS_1), std::optional<ServiceDomain>(ServiceDomain::PsOnly));
    }

    void nasOutputParsing() {
        QString err;
        const auto p1 = nas::parseOutput(
            QStringLiteral("usage: data-centric\nvoice-domain: cs-preferred\nservice-domain: ps-only\n"), &err);
        QVERIFY(err.isEmpty());
        QCOMPARE(p1.ueMode(), std::optional<quint32>(eps::PS_2));

        const auto p2 = nas::parseOutput(
            QStringLiteral("usage: voice-centric\nvoice-domain: cs-preferred\nservice-domain: cs-ps\n"), &err);
        QVERIFY(err.isEmpty());
        QCOMPARE(p2.ueMode(), std::optional<quint32>(eps::CSPS_1));

        const auto p3 = nas::parseOutput(
            QStringLiteral("usage: unknown\nvoice-domain: unknown\nservice-domain: unknown\n"), &err);
        QVERIFY(err.isEmpty());
        QCOMPARE(p3.ueMode(), std::nullopt);
    }

    void nmFormIpMapping() {
        nm::Form form;
        form.id = QStringLiteral("Test");
        form.apn = QStringLiteral("ctnet");
        form.ipType = nm::IpType::Ipv4v6;
        form.autoconnect = true;
        form.autoconnectRetries = 1;
        const nm::Settings s = nm::newSettingsFromForm(form, QStringLiteral("11111111-1111-1111-1111-111111111111"));
        QCOMPARE(s.value(QStringLiteral("connection")).value(QStringLiteral("autoconnect-retries")).toInt(), 1);
        QCOMPARE(nm::ipTypeOfSettings(s), nm::IpType::Ipv4v6);
    }
};

QTEST_MAIN(CellularSettingsTests)
#include "tests.moc"
