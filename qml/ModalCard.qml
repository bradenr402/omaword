pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls

// A modal dialog card in the theme's colors, centered over a dimmed window:
// the surface color inside a hairline border, and no shadow.
Dialog {
    id: modalCard
    // The reader window (Main) it belongs to, and the live theme.
    required property var controller
    required property var theme
    modal: true
    anchors.centerIn: parent
    padding: 24
    width: Math.min(600 * modalCard.controller.scale, modalCard.controller.width - 48)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    // The esc keycap at the title's right (a click closes the card): off where
    // the first line is a field or tabs.
    property bool escCap: true
    background: Rectangle {
        color: modalCard.theme.surface
        radius: Math.min(modalCard.theme.cornerRadius, width / 2, height / 2)
        border.color: modalCard.theme.border
        KeyCap {
            id: escKey
            objectName: modalCard.objectName + "Esc"
            visible: modalCard.escCap
            theme: modalCard.theme
            key: "esc"
            pixelSize: 11 * modalCard.controller.scale
            x: parent.width - width - modalCard.rightPadding
            y: modalCard.topPadding + Math.round((20 * modalCard.controller.scale - height) / 2)
            opacity: escMouse.containsMouse ? 1 : 0.75
            MouseArea {
                id: escMouse
                anchors.fill: parent
                anchors.margins: -6 * modalCard.controller.scale
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: modalCard.close()
            }
        }
    }
    Overlay.modal: Rectangle { color: modalCard.controller.tint(modalCard.theme.background, 0.72) }
    // Every modal opens at once and closes at once (it stops counting as
    // open, and focus returns, immediately); modalGhost plays its exit.
    enter: null
    exit: null
    Connections {
        target: modalCard
        function onAboutToHide() { modalCard.controller.modalExitRelease(modalCard) }
    }
}
