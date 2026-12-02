import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// A mode's line in the footer: the mode as a chip ("VERSES", "CHARACTERS",
// a pending count or prefix), the passage where the line takes the whole
// row (`reference`), then its keys as a hint row (the ones that do not fit
// left out).
Item {
    id: root
    // The reader window (Main) it belongs to, and the live theme.
    required property var controller
    required property var theme
    property string title: ""
    property string reference: ""
    // A click on the chip leaves the mode, where `leaveTip` says so (the
    // footer's mode button, which did, steps aside for the line).
    property string leaveTip: ""
    signal leave()
    property alias parts: hints.parts
    // Tests address the parts by name: "<names>Title", "<names>Hints".
    property string names: ""
    // The chip and the passage: what the line keeps before its keys.
    readonly property real leadWidth: chipBox.implicitWidth + (referenceLabel.visible ? content.spacing + referenceLabel.implicitWidth : 0)
    implicitHeight: content.implicitHeight
    height: parent ? parent.height : implicitHeight
    RowLayout {
        id: content
        anchors.fill: parent
        spacing: 14 * root.controller.scale
        Rectangle {
            id: chipBox
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: chip.implicitWidth + 16 * root.controller.scale
            implicitHeight: chip.implicitHeight + 6 * root.controller.scale
            color: root.theme.accent
            opacity: chipMouse.pressed ? 0.8 : 1
            radius: Math.min((root.theme.cornerRadius || 0) / 2, height / 2)
            MouseArea {
                id: chipMouse
                objectName: root.names + "Leave"
                anchors.fill: parent
                enabled: root.leaveTip.length > 0
                hoverEnabled: true
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.leave()
                AppToolTip { theme: root.theme; uiScale: root.controller.scale; visible: chipMouse.containsMouse && root.leaveTip.length > 0; text: root.leaveTip }
            }
            Accessible.role: root.leaveTip.length ? Accessible.Button : Accessible.StaticText
            Accessible.name: root.leaveTip.length ? root.leaveTip : root.title
            Accessible.onPressAction: if (root.leaveTip.length) root.leave()
            Label {
                id: chip
                objectName: root.names + "Title"
                anchors.centerIn: parent
                text: root.title
                textFormat: Text.PlainText
                color: root.theme.background
                font.pixelSize: 12 * root.controller.scale
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.6 * root.controller.scale
            }
        }
        Label {
            id: referenceLabel
            objectName: root.names + "Reference"
            visible: root.reference.length > 0
            Layout.alignment: Qt.AlignVCenter
            Layout.maximumWidth: root.width * 0.35
            text: root.reference
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: root.theme.foreground
            font.pixelSize: 13 * root.controller.scale
        }
        HintRow {
            id: hints
            objectName: root.names + "Hints"
            Layout.fillWidth: true
            Layout.preferredWidth: 0
            Layout.alignment: Qt.AlignVCenter
            theme: root.theme
            pixelSize: 12 * root.controller.scale
        }
    }
}
