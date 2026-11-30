# Everything but main() and the QML's own C++ types (qml.pro), compiled once
# for the app and every test suite.
QT += core gui widgets qml quick quickcontrols2 sql concurrent dbus network
CONFIG += c++17 link_pkgconfig staticlib
PKGCONFIG += fontconfig libpipewire-0.3
include(../branding.pri)
TEMPLATE = lib
TARGET = omawordcore
SOURCES += singleinstance.cpp windowmanager.cpp desktop.cpp biblebackend.cpp aoimporter.cpp biblebooks.cpp versioncatalog.cpp
HEADERS += singleinstance.h windowmanager.h desktop.h biblebackend.h aoimporter.h biblebooks.h versioncatalog.h
SOURCES += soundeffects.cpp scripturesearch.cpp textselection.cpp textdiff.cpp commandline.cpp executablewatch.cpp studylibrary.cpp
HEADERS += soundeffects.h scripturesearch.h textselection.h textdiff.h commandline.h executablewatch.h studylibrary.h
# Data the core reads itself (BibleBackend and `omaword completion` register it: Q_INIT_RESOURCE(core)).
RESOURCES += core.qrc
