pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls

// A version read beside the one read, in the reader's own window: the chapter
// read, in a column of its own to the right, with that version's marks,
// laid out as the flowing layouts lay text out (in the Verse layout, a verse
// a line). It only shows. The cursor, selections, and notes are the version
// read's: a click on a verse selects it there, and scrolling the reader
// scrolls this, the same verse kept at the reading line (Main.readingLine).
// Its text comes from a backend of its own (BibleBackend.columnBackend),
// which reads no place: only the rows of the chapter shown.
Item {
    id: column
    // The reader window (Main), the live theme, and the window's backend (the
    // version read's).
    required property var controller
    required property var theme
    required property var primary
    required property string versionId
    // Its text's left edge and width, in this item.
    required property real textX
    required property real textWidth
    // The reading line (Main.readingLine): the verse at it and how far into
    // it (or through the chapter's header, above its first verse), and how
    // far down the view the line is.
    property var line: null

    property var backend: null
    readonly property string abbreviation: backend ? backend.versionAbbreviation : ""
    // The chapter read, in this version: its rows ([] where it has none).
    property var rows: []
    readonly property bool missing: !!backend && rows.length === 0
    readonly property alias view: view
    readonly property alias text: text
    clip: true
    // The words of the cursor verse this version words differently from the
    // one read ({start, length} into the verse's text; Main.besideDiffers).
    property var differs: []
    function verseText(number) {
        const row = rows.find(function(entry) { return entry.number === number })
        return row ? String(row.text || "") : ""
    }
    onRowsChanged: controller.scheduleDiffers()

    // Its backend is made a turn later: making one tells every other of the
    // library, which a binding still settling (the columns shown) would read again.
    onVersionIdChanged: openTimer.restart()
    Component.onCompleted: openTimer.restart()
    Component.onDestruction: openTimer.stop()
    Timer { id: openTimer; interval: 0; onTriggered: column.open() }
    function open() {
        // (No version: its place is going, and keeps its text until it has.)
        if (!versionId.length || (backend && backend.versionId === versionId)) return
        const old = backend
        // (This column owns it: it goes with the column, after its text.)
        backend = primary.columnBackend(versionId, column)
        if (old) primary.closeColumn(old)
        rowsKey = ""
        read()
    }
    // The chapter's rows, read again as the chapter, the text, or its marks
    // change (rows equal but for nothing keep the list: nothing is laid out).
    readonly property string chapterKey: (backend ? backend.textGeneration : "") + ":" + primary.book + ":" + primary.chapter
    property string rowsKey: ""
    onChapterKeyChanged: read()
    function read() {
        const fresh = backend && backend.ready ? Array.from(backend.chapterRows([{ book: primary.book, chapter: primary.chapter }])[0] || []) : []
        if (rowsKey === chapterKey && controller.marksKey(fresh) === controller.marksKey(rows)) return
        rowsKey = chapterKey
        rows = fresh
    }
    Connections {
        target: column.backend
        function onCollectionChanged() { Qt.callLater(column.read) }
        function onTagsChanged() { Qt.callLater(column.read) }
        // Removed from the library (its backend then reads another): the column goes.
        function onVersionChanged() { if (column.backend.versionId !== column.versionId) column.controller.closeColumn(column.versionId, true) }
    }
    // The verses selected in the version read, where they are this chapter's.
    readonly property bool selectionHere: !primary.crossChapterSelection
    readonly property var bookEntry: backend ? Array.from(backend.books).find(function(entry) { return entry.id === column.primary.book }) || null : null

    Flickable {
        id: view
        objectName: "columnView:" + column.versionId
        anchors.fill: parent
        interactive: false
        contentWidth: width
        contentHeight: content.height
        Column {
            id: content
            width: view.width
            // As the reader's column.
            topPadding: 48 * column.controller.readerScale
            bottomPadding: column.controller.floatingSafety + 3 * column.controller.readerLineHeight
            onHeightChanged: column.place()
            ChapterHeader {
                id: header
                objectName: "columnTitle:" + column.versionId
                controller: column.controller
                theme: column.theme
                // Its names are centered over the text, which starts at the gutter.
                x: column.textX - column.controller.verseGutter
                width: column.textWidth + column.controller.verseGutter + 9
                opacity: column.controller.focusDimmedOpacity
                book: column.primary.book
                chapterNumber: column.primary.chapter
                entry: column.bookEntry
                title: column.backend ? column.backend.passageReference(column.primary.book, column.primary.chapter) : ""
            }
            Item {
                width: view.width
                height: text.height
                visible: !column.missing
                BlockReader {
                    id: text
                    objectName: "columnReader:" + column.versionId
                    controller: column.controller
                    // (Until its own is made, a turn after it: the window's, with no rows.)
                    backend: column.backend || column.primary
                    theme: column.theme
                    viewport: view
                    x: column.textX
                    width: column.textWidth
                    // As the reader lays its own out: a version without
                    // paragraphs reads a verse a line in Paragraph too.
                    mode: column.primary.readingMode === "paragraph" && column.backend && !column.backend.hasParagraphs ? "verse" : column.primary.readingMode
                    beside: true
                    incremental: true
                    namePrefix: "column:" + column.versionId + ":"
                    verses: column.rows
                    book: column.primary.book
                    chapterNumber: column.primary.chapter
                    selectedFirst: column.selectionHere ? column.primary.selectedStart : 0
                    selectedLast: column.selectionHere ? column.primary.selectedEnd : 0
                    besideTint: column.selectionHere ? column.primary.cursorVerse : 0
                    opener: function(entry, sceneX, sceneY, height) { column.controller.openColumnMark(column, entry, sceneX, sceneY, height) }
                    onBuilt: column.place()
                    onLayoutRefreshed: column.place()
                }
            }
            Label {
                objectName: "columnMissing:" + column.versionId
                visible: column.missing
                x: column.textX
                width: column.textWidth
                text: column.abbreviation + " has no " + (header.title || "such chapter") + "."
                textFormat: Text.PlainText
                color: column.theme.muted
                font.family: column.theme.fontFamily
                font.pixelSize: 13 * column.controller.scale
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }
    DifferMarks {
        body: text.body
        ink: column.theme.accent
        uiScale: column.controller.readerScale
        tinted: column.controller.cursorStyle === "underline"
        ranges: {
            const out = []
            if (!text.building && column.selectionHere) for (const span of column.differs) {
                const range = Array.from(text.mapping.documentRange(column.primary.cursorVerse, span.start, span.length))
                if (range.length === 2) out.push(range)
            }
            return out
        }
    }
    // A hairline divides it from the column before, and its version's name
    // stays at the top as the text scrolls: a click on it is the column's menu
    // (read it here, open it in a window, close it), and the cross closes it.
    Rectangle { width: 1; height: parent.height; color: column.theme.border; opacity: column.controller.focusDimmedOpacity }
    Rectangle {
        objectName: "columnLabelStrip:" + column.versionId
        x: 1
        width: parent.width - 1
        height: column.controller.columnLabelHeight
        color: column.theme.background
        opacity: column.controller.focusDimmedOpacity
        Text {
            id: columnLabel
            objectName: "columnLabel:" + column.versionId
            color: labelMouse.containsMouse ? column.theme.accent : column.theme.muted
            x: column.textX
            anchors.verticalCenter: parent.verticalCenter
            text: column.abbreviation
            textFormat: Text.PlainText
            font.family: column.theme.fontFamily
            font.pixelSize: 11 * column.controller.scale
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 0.8 * column.controller.scale
        }
        MouseArea {
            id: labelMouse
            objectName: "columnLabelMouse:" + column.versionId
            x: column.textX - 6 * column.controller.scale
            width: columnLabel.width + 12 * column.controller.scale
            height: parent.height
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: { const at = mapToItem(null, 0, height); column.controller.openColumnMenu(column.versionId, at.x, at.y) }
            AppToolTip { theme: column.theme; uiScale: column.controller.scale; visible: labelMouse.containsMouse && !column.primary.focusMode; text: "More actions" }
        }
        Text {
            objectName: "columnClose:" + column.versionId
            // (At the end of its text's width: clear of the window's edge, where the reader's scrollbar is.)
            x: column.textX + column.textWidth - width
            anchors.verticalCenter: parent.verticalCenter
            text: "\u2715"
            textFormat: Text.PlainText
            color: closeMouse.containsMouse ? column.theme.accent : column.theme.muted
            font.family: column.theme.fontFamily
            font.pixelSize: 11 * column.controller.scale
            Accessible.role: Accessible.Button
            Accessible.name: "Close " + column.abbreviation
            Accessible.onPressAction: column.controller.closeColumn(column.versionId)
            MouseArea {
                id: closeMouse
                anchors.fill: parent
                anchors.margins: -6 * column.controller.scale
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: column.controller.closeColumn(column.versionId)
                AppToolTip { theme: column.theme; uiScale: column.controller.scale; visible: closeMouse.containsMouse; text: "Close " + column.abbreviation }
            }
        }
    }
    // Where the text of verse `number` begins, in the view's content; NaN
    // while it is not laid out.
    function verseTop(number) {
        if (text.building) return NaN
        const rect = text.verseRect(number)
        return rect.height > 0 ? text.mapToItem(content, 0, rect.y).y : NaN
    }
    // The view placed so that the reading line lies where the reader's does:
    // through the header by the same share above the first verse, else as
    // far into the verse there (the nearest before it, where this version
    // has no such verse), to the next verse's start or the text's end.
    onLineChanged: place()
    function place() {
        const end = Math.max(0, content.height - view.height)
        if (!line || !rows.length || text.building) { view.contentY = 0; return }
        const numbers = rows.map(function(row) { return row.number })
        const first = verseTop(numbers[0])
        if (isNaN(first)) return
        let at = line.head * first
        if (line.head >= 1) {
            let i = 0
            while (i + 1 < numbers.length && numbers[i + 1] <= line.verse) ++i
            const top = verseTop(numbers[i]), next = i + 1 < numbers.length ? verseTop(numbers[i + 1]) : content.height
            if (isNaN(top) || isNaN(next)) return
            at = top + (numbers[i] === line.verse ? line.fraction : 1) * (next - top)
        }
        view.contentY = Math.max(0, Math.min(end, Math.round(at - line.share * view.height)))
    }
    onHeightChanged: place()
}
