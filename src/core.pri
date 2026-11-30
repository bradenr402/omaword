# Links the core library (src.pro), built in the sibling build directory src.
# A static library: each consumer takes only the objects it references.
INCLUDEPATH += $$PWD
core_library = $$OUT_PWD/../src/libomawordcore.a
LIBS = $$core_library $$LIBS
PRE_TARGETDEPS += $$core_library
CONFIG += link_pkgconfig
PKGCONFIG += fontconfig libpipewire-0.3
# The backend's study library (StudyLibrary) downloads from AO Lab: whatever
# links the backend links QtNetwork.
QT += network
