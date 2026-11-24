import QtQuick
import "HandDrawn.js" as HandDrawn

// What an empty panel says: a highlighter's stroke, drawn as the reader
// draws one (HandDrawn), over a line saying what goes here. Display only:
// clicks pass through to what lies under it.
Column {
    id: empty
    required property var theme
    property real uiScale: 1
    property string text: ""
    // Drawn where the panel is empty, not where a filter matches nothing.
    property bool stroke: true
    // The reader's highlighter ink and its strength.
    property color ink: theme.accent
    property real inkAlpha: 0.35
    spacing: 10 * uiScale
    Canvas {
        id: mark
        objectName: empty.objectName.length ? empty.objectName + "Stroke" : ""
        visible: empty.stroke
        anchors.horizontalCenter: parent.horizontalCenter
        width: 64 * empty.uiScale
        height: 16 * empty.uiScale
        readonly property var paintKey: [visible, width, height, empty.ink, empty.inkAlpha, empty.uiScale]
        onPaintKeyChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            if (!visible) return
            HandDrawn.highlighterStroke(ctx, Qt.rect(4 * empty.uiScale, 4 * empty.uiScale, width - 8 * empty.uiScale, height - 8 * empty.uiScale),
                empty.ink, empty.inkAlpha, HandDrawn.seed("empty", empty.objectName), empty.uiScale)
        }
    }
    Text {
        objectName: empty.objectName.length ? empty.objectName + "Text" : ""
        width: parent.width
        text: empty.text
        textFormat: Text.PlainText
        color: empty.theme.muted
        font.family: empty.theme.fontFamily
        font.pixelSize: 13 * empty.uiScale
        lineHeight: 1.2
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
    }
}
