import QtQuick
import OmaWord.Reader 1.0

// A Markdown preview's layout (TextEdit.MarkdownText, MarkdownQuotes): one
// line of the text's height between paragraphs, lists, and quotes, as a blank
// line reads; lists indented 1.6 em a level, room for a bullet or "10." (Qt's
// own 40 px reads as a deep step); and for block quotes a small indent per level
// and a muted bar beside each, the way quotes are usually drawn; links in
// the theme's `linkColor`, inline code on `codeFill`, a code block on a
// panel of it with a gap around, and a rule in `color`. A child of the
// TextEdit, behind its text, so the bars and panels scroll with it.
Item {
    id: root
    required property TextEdit target
    required property color color
    required property color linkColor
    required property color codeFill
    // The panel behind a quotation (none where it has no alpha).
    property color quoteFill: Qt.rgba(0, 0, 0, 0)
    property real cornerRadius: 0
    property real uiScale: 1
    anchors.fill: parent
    z: -1
    FontMetrics { id: line; font: root.target.font }
    MarkdownQuotes {
        id: quotes
        document: root.target.textDocument
        indent: Math.round(14 * root.uiScale)
        listIndent: Math.round(1.6 * root.target.font.pixelSize)
        gap: Math.round(line.lineSpacing)
        linkColor: root.linkColor
        codeFill: root.codeFill
        ruleColor: root.color
        codePad: Math.round(8 * root.uiScale)
    }
    Repeater {
        model: quotes.codeBlocks
        delegate: Rectangle {
            required property var modelData
            required property int index
            // Past the block's first and last lines by a little, into the gap around it.
            readonly property real reach: Math.round(0.6 * quotes.codePad)
            objectName: root.objectName + ":code:" + index
            x: root.target.leftPadding + modelData.x
            y: root.target.topPadding + modelData.y - reach
            width: modelData.width
            height: modelData.height + 2 * reach
            radius: Math.min(root.cornerRadius, height / 2)
            color: root.codeFill
        }
    }
    // A quotation is one block: a quiet panel behind it, from its bar to the text's right edge.
    Repeater {
        model: root.quoteFill.a > 0 ? quotes.bars : []
        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property real reach: Math.round(4 * root.uiScale)
            objectName: root.objectName + ":panel:" + index
            visible: modelData.level === undefined || modelData.level <= 1
            x: root.target.leftPadding + modelData.x
            y: root.target.topPadding + modelData.y - reach
            width: Math.max(0, root.target.width - root.target.rightPadding - x)
            height: modelData.height + 2 * reach
            radius: Math.min(root.cornerRadius, height / 2)
            color: root.quoteFill
        }
    }
    Repeater {
        model: quotes.bars
        delegate: Rectangle {
            required property var modelData
            required property int index
            objectName: root.objectName + ":" + index
            x: root.target.leftPadding + modelData.x
            y: root.target.topPadding + modelData.y
            width: Math.max(2, Math.round(3 * root.uiScale))
            height: modelData.height
            radius: width / 2
            color: root.color
        }
    }
}
