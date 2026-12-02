import QtQuick

// The words of a verse that another version beside it words differently:
// a thin underline under each, or a tint where the cursor is the underline.
// It is a child of the text it marks (a TextEdit), in its coordinates.
Item {
    id: marks
    // The text (positionToRectangle), and the document ranges [[start, end]].
    property var body: null
    property var ranges: []
    property bool tinted: false
    property color ink: "white"
    property real uiScale: 1
    parent: body
    anchors.fill: parent
    visible: rects.length > 0
    // One rectangle a line of each range.
    property var rects: []
    onRangesChanged: Qt.callLater(marks.measure)
    onWidthChanged: Qt.callLater(marks.measure)
    onHeightChanged: Qt.callLater(marks.measure)
    onBodyChanged: Qt.callLater(marks.measure)
    function measure() {
        const out = []
        if (body) for (const range of ranges) {
            let line = null
            for (let at = range[0]; at < range[1]; ++at) {
                const from = body.positionToRectangle(at), to = body.positionToRectangle(at + 1)
                // (The last character of a line: the next one is on the line below.)
                const right = to.y === from.y && to.x > from.x ? to.x : from.x + from.height * 0.5
                if (line && line.y === from.y) line.width = right - line.x
                else { line = { x: from.x, y: from.y, width: right - from.x, height: from.height }; out.push(line) }
            }
        }
        rects = out
    }
    Repeater {
        model: marks.rects
        delegate: Rectangle {
            required property var modelData
            readonly property real stroke: Math.max(1, Math.round(marks.uiScale))
            x: modelData.x
            y: marks.tinted ? modelData.y : Math.round(modelData.y + modelData.height - 2 * stroke)
            width: modelData.width
            height: marks.tinted ? modelData.height : stroke
            color: Qt.rgba(marks.ink.r, marks.ink.g, marks.ink.b, marks.tinted ? 0.2 : 0.6)
        }
    }
}
