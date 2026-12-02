#include "cellular_controller.h"

#include <KLocalizedContext>
#include <KLocalizedString>
#include <QApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlContext>

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    KLocalizedString::setApplicationDomain("cellular-settings");
    app.setApplicationName(QStringLiteral("cellular-settings"));
    app.setApplicationDisplayName(i18n("Cellular Settings"));
    app.setDesktopFileName(QStringLiteral("io.github.n3o4po11o.cellular-settings"));
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral("io.github.n3o4po11o.cellular-settings")));

    cellular::CellularController controller;

    QQmlApplicationEngine engine;
    auto *l10n = new KLocalizedContext(&engine);
    l10n->setTranslationDomain(QStringLiteral("cellular-settings"));
    engine.rootContext()->setContextObject(l10n);
    engine.rootContext()->setContextProperty(QStringLiteral("cellularCtrl"), &controller);

    engine.load(QUrl(QStringLiteral("qrc:/qt/qml/org/diting/cellularsettings/AppWindow.qml")));
    if (engine.rootObjects().isEmpty()) {
        return 1;
    }
    return app.exec();
}
