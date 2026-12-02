pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "KeyNotation.js" as KeyNotation

// What a control does, then its key as keycaps ("Marks" [shift] [M]).
ToolTip {
    id: control
    required property var theme
    property real uiScale: theme.textScale > 0 ? theme.textScale : 1
    // One delay everywhere: long enough not to flicker while the pointer passes.
    delay: 600
    readonly property var tip: KeyNotation.splitTip(text)
    readonly property real limit: Math.min(360 * control.uiScale,
        Math.max(1, (Overlay.overlay ? Overlay.overlay.width : Screen.width) - 16))

    font.family: theme.fontFamily
    font.pixelSize: 12 * control.uiScale
    width: Math.min(implicitWidth, limit)

    contentItem: Row {
        spacing: Math.round(8 * control.uiScale)
        Text {
            id: label
            objectName: "tipLabel"
            anchors.verticalCenter: parent.verticalCenter
            text: control.tip.label
            font: control.font
            color: control.theme.foreground
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            width: Math.min(implicitWidth, Math.max(1, control.limit - control.leftPadding - control.rightPadding - (keys.visible ? keys.width + parent.spacing : 0)))
        }
        Row {
            id: keys
            objectName: "tipKeys"
            anchors.verticalCenter: parent.verticalCenter
            visible: control.tip.keys.length > 0
            spacing: Math.round(4 * control.uiScale)
            Repeater {
                model: control.tip.keys
                delegate: Row {
                    id: alternative
                    required property var modelData
                    required property int index
                    spacing: keys.spacing
                    Text {
                        visible: alternative.index > 0
                        y: Math.round((alternative.height - height) / 2)
                        text: "·"
                        color: control.theme.muted
                        font: control.font
                    }
                    Repeater {
                        model: alternative.modelData
                        delegate: KeyCap { required property string modelData; theme: control.theme; pixelSize: control.font.pixelSize; key: modelData; y: Math.round((alternative.height - height) / 2) }
                    }
                }
            }
        }
    }

    background: Rectangle {
        color: control.theme.surface
        border.color: control.theme.border
        radius: control.theme.cornerRadius
    }
}
