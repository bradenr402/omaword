import QtQuick
import "HandDrawn.js" as HandDrawn

// What an empty panel says: a highlighter's stroke, drawn as the reader
// draws one (HandDrawn), over a line saying what goes here. With `keys`, a
// title over the keys that put something here, then a dimmed sample of one.
// Display only: clicks pass through to what lies under it.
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
    // The guide: [[a key as shown, what it does]], under `title`; `sample` is
    // the words of the sample row beside the stroke, `caption` the line under it.
    property string title: ""
    property var keys: []
    property string sample: ""
    property string caption: ""
    readonly property bool guide: keys.length > 0
    Accessible.name: text
    spacing: 10 * uiScale
    Text {
        objectName: empty.objectName.length ? empty.objectName + "Title" : ""
        visible: empty.guide
        width: parent.width
        text: empty.title
        textFormat: Text.PlainText
        color: empty.theme.foreground
        font.family: empty.theme.fontFamily
        font.pixelSize: 14 * empty.uiScale
        wrapMode: Text.Wrap
    }
    Column {
        visible: empty.guide
        width: parent.width
        spacing: 6 * empty.uiScale
        Repeater {
            model: empty.keys
            delegate: Row {
                id: keyLine
                required property var modelData
                spacing: 8 * empty.uiScale
                Row {
                    spacing: 3 * empty.uiScale
                    Repeater {
                        model: String(keyLine.modelData[0]).split(" ")
                        delegate: KeyCap { required property string modelData; theme: empty.theme; key: modelData; pixelSize: 11 * empty.uiScale }
                    }
                }
                Text {
                    text: keyLine.modelData[1]
                    textFormat: Text.PlainText
                    color: empty.theme.muted
                    font.family: empty.theme.fontFamily
                    font.pixelSize: 12.5 * empty.uiScale
                }
            }
        }
    }
    Rectangle { visible: empty.guide && empty.stroke; width: parent.width; height: 1; color: empty.theme.border }
    Item {
        visible: empty.stroke
        width: parent.width
        height: mark.height
        opacity: empty.guide ? 0.6 : 1
        Text {
            visible: empty.guide
            x: mark.width + 8 * empty.uiScale
            width: parent.width - x
            anchors.verticalCenter: parent.verticalCenter
            text: empty.sample
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: empty.theme.foreground
            font.family: empty.theme.fontFamily
            font.pixelSize: 12.5 * empty.uiScale
        }
    Canvas {
        id: mark
        objectName: empty.objectName.length ? empty.objectName + "Stroke" : ""
        x: empty.guide ? 0 : (parent.width - width) / 2
        width: (empty.guide ? 28 : 64) * empty.uiScale
        height: 16 * empty.uiScale
        readonly property var paintKey: [empty.stroke, width, height, empty.ink, empty.inkAlpha, empty.uiScale]
        onPaintKeyChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            if (!empty.stroke) return
            HandDrawn.highlighterStroke(ctx, Qt.rect(4 * empty.uiScale, 4 * empty.uiScale, width - 8 * empty.uiScale, height - 8 * empty.uiScale),
                empty.ink, empty.inkAlpha, HandDrawn.seed("empty", empty.objectName), empty.uiScale)
        }
    }
    }
    Text {
        visible: empty.guide && empty.caption.length > 0
        width: parent.width
        text: empty.caption
        textFormat: Text.PlainText
        color: Qt.rgba(empty.theme.muted.r, empty.theme.muted.g, empty.theme.muted.b, 0.7)
        font.family: empty.theme.fontFamily
        font.pixelSize: 11 * empty.uiScale
        wrapMode: Text.Wrap
    }
    Text {
        objectName: empty.objectName.length ? empty.objectName + "Text" : ""
        visible: !empty.guide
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
