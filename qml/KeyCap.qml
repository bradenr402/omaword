import QtQuick

// One key as a small keycap ("ctrl", "k", "↓"): wherever a key is shown
// beside what it does (hint rows, tooltips, menus, Keybindings).
Rectangle {
    id: cap
    required property var theme
    property string key
    property real pixelSize: 11
    implicitWidth: label.implicitWidth + 2 * Math.round(pixelSize * 0.36)
    implicitHeight: Math.round(pixelSize * 1.4)
    // (A theme being replaced is null for a moment.)
    color: theme ? theme.surface : "transparent"
    border.width: 1
    border.color: theme ? theme.border : "transparent"
    radius: Math.min(((theme ? theme.cornerRadius : 0) || 0) / 2, height / 2)
    Text {
        id: label
        anchors.centerIn: parent
        text: cap.key
        color: cap.theme ? cap.theme.foreground : "transparent"
        font.family: cap.theme ? cap.theme.fontFamily : ""
        font.pixelSize: Math.round(cap.pixelSize * 0.92)
    }
}
