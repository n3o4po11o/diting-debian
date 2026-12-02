cmake_minimum_required(VERSION 3.22)
project(cellular-settings VERSION 0.2.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

find_package(ECM 6.0 REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
include(ECMQmlModule)
include(CTest)

find_package(Qt6 REQUIRED COMPONENTS Core DBus Gui Qml Quick Widgets Test)
find_package(KF6 REQUIRED COMPONENTS CoreAddons I18n KCMUtils)

add_library(cellular_backend STATIC
    src/modem_mode.cpp
    src/nas_pref.cpp
    src/persist.cpp
    src/mm_client.cpp
    src/nm_client.cpp
    src/cellular_controller.cpp
)
set_target_properties(cellular_backend PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_link_libraries(cellular_backend PUBLIC
    Qt6::Core
    Qt6::DBus
    KF6::I18n
)
target_include_directories(cellular_backend PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)
target_compile_definitions(cellular_backend PRIVATE TRANSLATION_DOMAIN="cellular-settings")

# Standalone application: /usr/bin/cellular-settings
add_executable(cellular-settings
    src/main.cpp
    src/qml.qrc
)
target_link_libraries(cellular-settings PRIVATE
    cellular_backend
    Qt6::Gui
    Qt6::Qml
    Qt6::Quick
    Qt6::Widgets
    KF6::I18n
)
install(TARGETS cellular-settings DESTINATION ${KDE_INSTALL_BINDIR})

# KDE Plasma System Settings KCM plugin (automatically packages ui/*.qml)
kcmutils_add_qml_kcm(kcm_diting_cellular SOURCES src/kcm.cpp)
target_link_libraries(kcm_diting_cellular PRIVATE
    cellular_backend
    Qt6::Qml
    Qt6::Quick
    KF6::CoreAddons
    KF6::I18n
    KF6::KCMUtils
)

# Helper, desktop, policy, icons
install(PROGRAMS src/cellular-settings-write-modem-mode DESTINATION ${CMAKE_INSTALL_LIBEXECDIR})
install(FILES data/io.github.n3o4po11o.cellular-settings.desktop DESTINATION ${KDE_INSTALL_APPDIR})
install(FILES data/io.github.n3o4po11o.cellular-settings.metainfo.xml DESTINATION ${KDE_INSTALL_METAINFODIR})
install(FILES data/io.github.n3o4po11o.cellular-settings.policy DESTINATION share/polkit-1/actions)
install(FILES data/io.github.n3o4po11o.cellular-settings.svg DESTINATION ${KDE_INSTALL_ICONDIR}/hicolor/scalable/apps)
install(FILES data/io.github.n3o4po11o.cellular-settings-symbolic.svg DESTINATION ${KDE_INSTALL_ICONDIR}/hicolor/symbolic/apps)

# Compile gettext catalogs
find_program(MSGFMT_EXECUTABLE msgfmt REQUIRED)
file(GLOB PO_FILES "${CMAKE_CURRENT_SOURCE_DIR}/po/*.po")
set(MO_FILES)
foreach(PO_FILE ${PO_FILES})
    get_filename_component(LANG ${PO_FILE} NAME_WE)
    set(MO_DIR "${CMAKE_CURRENT_BINARY_DIR}/locale/${LANG}/LC_MESSAGES")
    set(MO_FILE "${MO_DIR}/cellular-settings.mo")
    add_custom_command(
        OUTPUT ${MO_FILE}
        COMMAND ${CMAKE_COMMAND} -E make_directory ${MO_DIR}
        COMMAND ${MSGFMT_EXECUTABLE} ${PO_FILE} -o ${MO_FILE}
        DEPENDS ${PO_FILE}
        COMMENT "Compiling ${LANG} translation"
    )
    list(APPEND MO_FILES ${MO_FILE})
    install(FILES ${MO_FILE} DESTINATION ${KDE_INSTALL_LOCALEDIR}/${LANG}/LC_MESSAGES)
endforeach()
add_custom_target(translations ALL DEPENDS ${MO_FILES})

if(BUILD_TESTING)
    add_executable(cellular-settings-tests src/tests.cpp)
    target_link_libraries(cellular-settings-tests PRIVATE cellular_backend Qt6::Test)
    add_test(NAME cellular-settings-tests COMMAND cellular-settings-tests)
endif()
