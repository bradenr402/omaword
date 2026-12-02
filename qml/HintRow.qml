pragma ComponentBehavior: Bound

import QtQuick
import "KeyNotation.js" as KeyNotation

// A row of key hints ("enter open    esc close"), shared by every panel and
// modal. Parts are [sequences, label, run, enabled]: a part with `run` is
// clickable while it is enabled (the action works with the current focus),
// showing a pointing hand and a light tint on hover. Navigation parts (↑ ↓,
// j k, ← →, tabs, choose) carry no `run` and stay display only. Unhovered,
// each key is a small keycap and its label is muted; `text` keeps the
// styled-text markup the row replaced. The row is one line: parts that do
// not fit are left out, never wrapped, and a last part labelled "more"
// (Main's moreHint) stays at the right edge (`wrap` rows aside). An owner that cycles through
// its parts by key (the chapter find prompt) marks the current one with
// `markedPart` (an index among the clickable parts) and runs it with
// `activatePart`.
Item {
    id: row
    required property var theme
    property var parts: []
    property real pixelSize: 11
    property int markedPart: -1
    // A toolbar (the selection bar): with a partHeight, every part is a
    // button that tall, its hint centred between partPadding on each side,
    // edge to edge with the next, its hover and press tint filling it.
    property real partHeight: 0
    property real partPadding: 0
    readonly property bool buttons: partHeight > 0
    readonly property var entries: KeyNotation.hintParts(parts)
    readonly property string text: KeyNotation.hint(parts, theme.foreground, theme.muted)
    readonly property string plainText: KeyNotation.hintPlain(parts)
    // The muted ink of the labels (keys are in the foreground), as on the plain hint.
    readonly property color color: theme.muted
    function activatePart(index) {
        const part = partItems()[index]
        if (part) part.activate()
    }
    // The clickable parts, in order.
    function partItems() {
        const items = []
        for (let i = 0; i < repeater.count; ++i) {
            const part = repeater.itemAt(i) as HintPart
            if (part && part.clickable) items.push(part)
        }
        return items
    }
    // The gap between parts: two characters (the keycaps set the parts apart).
    readonly property real gapWidth: gap.advanceWidth
    property real spacing: 0
    TextMetrics { id: gap; font.family: row.theme.fontFamily; font.pixelSize: row.pixelSize; text: "\u00a0\u00a0" }
    // The part pinned to the right edge: a last part labelled "more".
    readonly property int moreIndex: !buttons && entries.length > 1 && entries[entries.length - 1].label === "more" ? entries.length - 1 : -1
    readonly property real capHeight: Math.round(pixelSize * 1.4)
    // A row that lists more than a panel's few keys (Keybindings' essentials)
    // wraps instead, and pins nothing.
    property bool wrap: false
    function partWidth(index) { const part = repeater.itemAt(index) as HintPart; return part ? part.implicitWidth : 0 }
    readonly property real lineHeight: buttons ? partHeight : capHeight
    readonly property real lineGap: Math.round(pixelSize * 0.35)
    // Where each part stands, and whether it shows: one line, a part shown
    // only where all of it fits before the pinned "more"; or, wrapping, line
    // after line.
    readonly property var places: {
        const count = repeater.count // (itemAt alone would not follow the parts made later.)
        const gapW = buttons ? 0 : gapWidth, pinned = wrap ? -1 : moreIndex
        const limit = width <= 0 ? Infinity : pinned >= 0 ? width - partWidth(pinned) - gapW : width
        const parts = []
        let x = 0, y = 0, natural = 0, dropped = false
        for (let i = 0; i < count; ++i) {
            const w = partWidth(i)
            if (i === pinned) { parts.push({ x: width > 0 ? Math.max(x, width - w) : x, y: 0, shown: true }); natural = Math.max(natural, x + w); continue }
            // (One left out, so are those after it: the row keeps its order.)
            let shown = !dropped
            if (shown && x > 0 && x + w > (wrap && width > 0 ? width : limit) + 0.5) {
                if (wrap) { x = 0; y += lineHeight + lineGap }
                else shown = false
            }
            parts.push({ x: x, y: y, shown: shown })
            if (!shown) { dropped = true; continue }
            natural = Math.max(natural, x + w)
            x += w + gapW
        }
        return { parts: parts, height: y + lineHeight, natural: natural }
    }
    function place(index) { return places.parts[index] || { x: 0, y: 0, shown: true } }
    readonly property real naturalWidth: {
        repeater.count
        let total = 0
        for (let i = 0; i < repeater.count; ++i) total += partWidth(i) + (i && !buttons ? gapWidth : 0)
        return total
    }
    implicitWidth: naturalWidth
    implicitHeight: places.height
    component HintPart: Item {
        required property var modelData
        readonly property bool clickable: typeof modelData.run === "function" && modelData.enabled
    }
    Repeater {
        id: repeater
        model: row.entries
        delegate: HintPart {
            id: part
            required property int index
            readonly property bool hovered: mouse.containsMouse
            function activate() { if (clickable && fits) modelData.run() }
            objectName: row.objectName.length ? row.objectName + "Part:" + modelData.label : ""
            readonly property real padding: row.buttons ? row.partPadding : 0
            readonly property var place: row.place(index)
            readonly property bool fits: place.shown
            x: place.x
            y: place.y
            visible: fits
            implicitWidth: content.implicitWidth + 2 * padding
            implicitHeight: row.buttons ? row.partHeight : row.capHeight
            width: implicitWidth
            height: implicitHeight
            readonly property bool marked: row.markedPart >= 0 && row.partItems().indexOf(part) === row.markedPart
            Rectangle {
                objectName: part.objectName.length ? part.objectName + ":tint" : ""
                anchors.fill: row.buttons ? part : content
                anchors.leftMargin: row.buttons ? 0 : -3
                anchors.rightMargin: row.buttons ? 0 : -3
                z: -1
                visible: part.clickable && (part.hovered || part.marked)
                color: Qt.rgba(row.theme.accent.r, row.theme.accent.g, row.theme.accent.b,
                    mouse.pressed ? 0.18 : part.marked && !part.hovered ? 0.06 : row.buttons ? 0.09 : 0.12)
                border.width: part.marked ? 1 : 0
                border.color: row.theme.accent
                radius: Math.min(row.theme.cornerRadius || 0, height / 2)
            }
            Row {
                id: content
                x: part.padding
                anchors.verticalCenter: part.verticalCenter
                spacing: Math.round(row.pixelSize * 0.4)
                Repeater {
                    model: part.modelData.keys ? part.modelData.keys.split(" ") : []
                    delegate: KeyCap { required property string modelData; theme: row.theme; pixelSize: row.pixelSize; key: modelData; y: Math.round((content.height - height) / 2) }
                }
                Text {
                    id: label
                    y: Math.round((content.height - height) / 2)
                    text: part.modelData.label
                    color: row.theme.muted
                    font.family: row.theme.fontFamily
                    font.pixelSize: row.pixelSize
                }
            }
            MouseArea {
                id: mouse
                anchors.fill: row.buttons ? part : content
                enabled: part.clickable
                hoverEnabled: true
                // A disabled MouseArea still sets the cursor: a pointing hand
                // only where a click acts.
                cursorShape: part.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: part.activate()
            }
            Accessible.role: part.clickable ? Accessible.Button : Accessible.StaticText
            Accessible.name: part.modelData.name
            Accessible.description: part.modelData.keys
            Accessible.onPressAction: part.activate()
        }
    }
}
