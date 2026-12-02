pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
// qmllint disable import
import OmaWord.Reader 1.0
// qmllint enable import
import "KeyNotation.js" as KeyNotation

// A peek: what the text points to (a footnote) or how other versions read it
// (Compare), read where it is, without leaving the passage or opening a
// panel. It opens at once below its anchor (above when there is no room),
// keeps the keyboard while open, and closes on esc or a click outside, which
// acts on nothing else; the owner plays its exit (menuGhost, toward
// `origin`). Its actions are a HintRow in buttons mode, as on the selection
// bar; other keys go to the owner (keyPressed).
Popup {
    id: card
    required property var theme
    property real uiScale: theme.textScale > 0 ? theme.textScale : 1
    property string title: ""
    property string body: ""
    property var parts: []
    // A list in place of the body (Compare): rows {title, text, muted}, the
    // current one tinted; a click on a row makes it current (rowClicked).
    // A row with `differs` (spans {start, length} of its text) shows those
    // words at full ink and the rest muted: what a version says otherwise.
    property var rows: []
    property int currentRow: 0
    // How the rows are laid out: "words" is a strip of a verse's words (rows
    // with word, said, gloss, detail), the current one's detail under it;
    // "compare" has each version's name in a column at the left; "wordVerses"
    // heads the list with the word (row 0: lemma, said, number, meaning).
    property string kind: ""
    readonly property bool strip: kind === "words" && rows.length > 0
    property point origin: Qt.point(0, 0)
    signal keyPressed(var event)
    signal rowClicked(int index)

    parent: Overlay.overlay
    modal: true
    dim: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    enter: null
    exit: null
    padding: 0
    width: Math.min((rows.length ? 520 : 420) * uiScale, (parent ? parent.width : 420) - 16)

    // The anchor's line height: the card opens under that line.
    property real anchorLine: 0
    function show(sceneX, sceneY, lineHeight) {
        origin = Qt.point(sceneX, sceneY)
        anchorLine = lineHeight || 0
        open()
        place()
    }
    // Below the anchor's scene point, or above it, kept inside the window;
    // placed again as its size settles (Compare's rows lay out after it opens).
    function place() {
        const area = parent as Item
        const gap = 6 * uiScale
        const below = origin.y + anchorLine + gap
        x = Math.round(Math.max(8, Math.min(origin.x - 12 * uiScale, area.width - width - 8)))
        y = Math.round(below + height <= area.height - 8 ? below : Math.max(8, origin.y - height - gap))
    }
    function markedText(text, spans) {
        const ink = String(theme.foreground)
        let html = "", at = 0
        const plain = function(part) { return KeyNotation.escapeHtml(part).replace(/\n/g, "<br>") }
        for (const span of Array.from(spans || [])) {
            if (span.start < at || span.start + span.length > text.length) continue
            html += plain(text.slice(at, span.start)) + '<font color="' + ink + '">' + plain(text.substr(span.start, span.length)) + "</font>"
            at = span.start + span.length
        }
        return html + plain(text.slice(at))
    }
    onWidthChanged: if (visible) place()
    onHeightChanged: if (visible) place()

    background: Rectangle {
        color: card.theme.background
        border.color: card.theme.border
        radius: Math.min(card.theme.cornerRadius || 0, 12 * card.uiScale)
    }
    contentItem: ColumnLayout {
        spacing: 0
        focus: true
        Keys.onPressed: function(event) { card.keyPressed(event) }
        Accessible.role: Accessible.Dialog
        Accessible.name: card.title
        Accessible.description: card.body
        Label {
            objectName: "peekTitle"
            text: card.title
            textFormat: Text.PlainText
            color: card.theme.muted
            font.family: card.theme.fontFamily
            font.pixelSize: 12 * card.uiScale
            elide: Text.ElideRight
            topPadding: 12 * card.uiScale; leftPadding: 14 * card.uiScale; rightPadding: 14 * card.uiScale
            Layout.fillWidth: true
        }
        ListView {
            id: rowList
            objectName: "peekRows"
            KineticScroll { animated: !!card.theme.animations }
            // Compare: the column of names is as wide as its longest ("NET · reading"), to a limit.
            FontMetrics { id: nameMetrics; font.family: card.theme.fontFamily; font.pixelSize: 12 * card.uiScale; font.weight: Font.Medium }
            readonly property real nameColumn: card.kind !== "compare" ? 0
                : Math.min(0.45 * width, Math.ceil(card.rows.reduce(function(widest, entry) { return Math.max(widest, nameMetrics.advanceWidth(entry.title)) }, 0)) + 18 * card.uiScale)
            visible: card.rows.length > 0 && !card.strip
            Layout.fillWidth: true
            Layout.preferredHeight: visible ? Math.min(contentHeight, 0.5 * ((card.parent as Item)?.height ?? 600)) : 0
            Layout.topMargin: visible ? 6 * card.uiScale : 0
            Layout.bottomMargin: visible ? 6 * card.uiScale : 0
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: card.strip ? [] : card.rows
            currentIndex: card.currentRow
            onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                readonly property bool current: index === card.currentRow
                // Compare: the version's name in a column of its own, its words beside it.
                readonly property bool beside: card.kind === "compare"
                readonly property real nameWidth: beside ? rowList.nameColumn : 0
                // Word study: the word heads the list, and its verses are a line each.
                readonly property bool head: card.kind === "wordVerses" && index === 0
                readonly property bool verseLine: card.kind === "wordVerses" && index > 0
                objectName: "peekRow:" + index
                width: rowList.width
                implicitHeight: (beside ? Math.max(rowTitle.implicitHeight, rowText.implicitHeight) : rowColumn.implicitHeight) + 12 * card.uiScale
                    + (head ? 22 * card.uiScale : 0)
                color: current ? Qt.rgba(card.theme.accent.r, card.theme.accent.g, card.theme.accent.b, 0.11) : "transparent"
                // (Under the word: where its verses begin.)
                Text {
                    visible: row.head && card.rows.length > 1
                    x: 14 * card.uiScale
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 4 * card.uiScale
                    text: "VERSES"
                    color: Qt.rgba(card.theme.muted.r, card.theme.muted.g, card.theme.muted.b, 0.75)
                    font.family: card.theme.fontFamily
                    font.pixelSize: 10.5 * card.uiScale
                    font.letterSpacing: 0.8 * card.uiScale
                }
                Column {
                    id: rowColumn
                    x: 14 * card.uiScale
                    y: 6 * card.uiScale
                    width: parent.width - 28 * card.uiScale
                    spacing: (row.beside ? -rowTitle.implicitHeight : 2 * card.uiScale)
                    Text {
                        id: rowTitle
                        objectName: "peekRowTitle:" + row.index
                        width: row.beside ? row.nameWidth - 8 * card.uiScale : parent.width
                        text: row.modelData.title
                        textFormat: Text.PlainText
                        color: row.current ? card.theme.accent : row.head ? card.theme.foreground : card.theme.muted
                        font.family: card.theme.fontFamily
                        font.pixelSize: (row.head ? 14 : 12) * card.uiScale
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                    Text {
                        id: rowText
                        objectName: "peekRowText:" + row.index
                        x: row.nameWidth
                        width: parent.width - x
                        maximumLineCount: row.verseLine ? 1 : 1000
                        elide: row.verseLine ? Text.ElideRight : Text.ElideNone
                        // A version listed without a passage (Open beside, nothing selected) has its name alone.
                        visible: text.length > 0
                        readonly property string plainText: row.modelData.text
                        readonly property bool marked: row.modelData.differs !== undefined
                        text: marked ? card.markedText(plainText, row.modelData.differs) : plainText
                        textFormat: marked ? Text.StyledText : Text.PlainText
                        wrapMode: Text.Wrap
                        color: row.modelData.muted || marked || row.verseLine ? card.theme.muted : card.theme.foreground
                        font.family: card.theme.fontFamily
                        font.pixelSize: (row.verseLine ? 13 : 14) * card.uiScale
                        lineHeight: 1.25
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.rowClicked(row.index)
                }
            }
        }
        // A verse's words as a strip: each as written, as said, and as translated,
        // the current one tinted and told of under the strip.
        Flickable {
            id: stripView
            objectName: "peekStrip"
            KineticScroll { animated: !!card.theme.animations }
            visible: card.strip
            Layout.fillWidth: true
            Layout.preferredHeight: visible ? Math.min(stripFlow.height + 12 * card.uiScale, 0.4 * ((card.parent as Item)?.height ?? 600)) : 0
            Layout.topMargin: visible ? 6 * card.uiScale : 0
            contentHeight: stripFlow.height + 12 * card.uiScale
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Flow {
                id: stripFlow
                x: 10 * card.uiScale
                width: stripView.width - 2 * x
                spacing: 4 * card.uiScale
                Repeater {
                    model: card.strip ? card.rows : []
                    delegate: Rectangle {
                        id: word
                        required property var modelData
                        required property int index
                        readonly property bool current: index === card.currentRow
                        objectName: "peekRow:" + index
                        width: wordColumn.width + 12 * card.uiScale
                        height: wordColumn.height + 8 * card.uiScale
                        radius: Math.min(card.theme.cornerRadius || 0, 6 * card.uiScale)
                        color: current ? Qt.rgba(card.theme.accent.r, card.theme.accent.g, card.theme.accent.b, 0.2)
                            : wordMouse.containsMouse ? Qt.rgba(card.theme.foreground.r, card.theme.foreground.g, card.theme.foreground.b, 0.05) : "transparent"
                        onCurrentChanged: if (current) { if (y < stripView.contentY) stripView.contentY = y
                            else if (y + height > stripView.contentY + stripView.height) stripView.contentY = y + height - stripView.height }
                        Column {
                            id: wordColumn
                            x: 6 * card.uiScale; y: 4 * card.uiScale
                            spacing: 1 * card.uiScale
                            Text { text: word.modelData.word || ""; textFormat: Text.PlainText; color: card.theme.foreground; font.family: card.theme.fontFamily; font.pixelSize: 15 * card.uiScale }
                            Text { text: word.modelData.said || ""; textFormat: Text.PlainText; color: card.theme.muted; font.family: card.theme.fontFamily; font.pixelSize: 10.5 * card.uiScale }
                            Text { objectName: "peekWordGloss:" + word.index; text: word.modelData.gloss || ""; textFormat: Text.PlainText; color: card.theme.accent; font.family: card.theme.fontFamily; font.pixelSize: 12 * card.uiScale }
                        }
                        MouseArea {
                            id: wordMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.rowClicked(word.index)
                        }
                    }
                }
            }
        }
        Rectangle {
            visible: card.strip
            Layout.fillWidth: true
            Layout.margins: visible ? 10 * card.uiScale : 0
            Layout.topMargin: visible ? 2 * card.uiScale : 0
            implicitHeight: visible ? wordDetail.implicitHeight + 14 * card.uiScale : 0
            color: card.theme.surface
            radius: Math.min(card.theme.cornerRadius || 0, 6 * card.uiScale)
            Text {
                id: wordDetail
                objectName: "peekWordDetail"
                x: 10 * card.uiScale; y: 7 * card.uiScale
                width: parent.width - 2 * x
                text: card.strip && card.rows[card.currentRow] ? card.rows[card.currentRow].detail || "" : ""
                textFormat: Text.StyledText
                wrapMode: Text.Wrap
                color: card.theme.muted
                font.family: card.theme.fontFamily
                font.pixelSize: 12.5 * card.uiScale
                lineHeight: 1.3
            }
        }
        Flickable {
            id: bodyView
            objectName: "peekBodyView"
            KineticScroll { animated: !!card.theme.animations }
            visible: card.rows.length === 0
            Layout.fillWidth: true
            Layout.preferredHeight: visible ? Math.min(bodyText.implicitHeight, 0.4 * ((card.parent as Item)?.height ?? 600)) : 0
            contentHeight: bodyText.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Text {
                id: bodyText
                objectName: "peekBody"
                width: bodyView.width
                text: card.body
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: card.theme.foreground
                font.family: card.theme.fontFamily
                font.pixelSize: 14 * card.uiScale
                lineHeight: 1.25
                topPadding: 6 * card.uiScale; bottomPadding: 12 * card.uiScale
                leftPadding: 14 * card.uiScale; rightPadding: 14 * card.uiScale
            }
        }
        Rectangle { color: card.theme.border; implicitHeight: 1; Layout.fillWidth: true; opacity: 0.65 }
        HintRow {
            objectName: "peekHints"
            theme: card.theme
            parts: card.parts
            pixelSize: 12 * card.uiScale
            partHeight: 30 * card.uiScale
            partPadding: 10 * card.uiScale
            // Its width comes from the card: a Flow sized to its own implicit
            // width keeps any narrower width it was once given.
            Layout.fillWidth: true
            Layout.margins: 1
        }
    }
}
