import QtQuick

// A side panel's list row, behind its content: the cursor row has an accent
// rule at its left (muted while the keyboard is in the text) and no tint
// block; the pointer tints a row lightly.
Item {
    id: ground
    required property var theme
    property real uiScale: 1
    property bool current: false
    property bool hovered: false
    // The keyboard is in the panel (else the rule steps back).
    property bool keys: true
    Rectangle {
        anchors.fill: parent
        visible: ground.hovered && !ground.current
        color: Qt.rgba(ground.theme.foreground.r, ground.theme.foreground.g, ground.theme.foreground.b, 0.05)
        radius: Math.min(ground.theme.cornerRadius || 0, width / 2, height / 2)
    }
    Rectangle {
        objectName: "rowRule"
        visible: ground.current
        width: Math.max(2, Math.round(2 * ground.uiScale))
        height: parent.height
        color: ground.keys ? ground.theme.accent : ground.theme.muted
    }
}
