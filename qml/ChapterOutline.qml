pragma ComponentBehavior: Bound

import QtQuick
// qmllint disable import
import OmaWord.Reader 1.0
// qmllint enable import

// Chapter outline: the book over a grid of its chapters and the section
// headings of the one read, on a rail with their start verses, in the left
// margin (in the whole book, the book over its chapters, each with its
// headings under it). It stays put while the reader scrolls, highlights the
// current section (the title before the first heading), and scrolls itself to
// keep that entry visible when it is taller than its space. Clicking an entry
// asks the reader to jump there; clicking the title, to the top.
//
// It is two pages, one shown: another book's outline (`page`) comes on the
// other, already at its current section, sliding in as the one shown slides
// out the way the reading went (down, back into the book before). What the
// reader gives it (headings, title, current, page) settles first, then is
// shown (sync), so the page leaving keeps what it had.
Item {
    id: root
    // [{verse, text}]; in the whole book [{key, chapter, verse, text, level}]:
    // a chapter (level 0, verse 0) and its headings (level 1).
    required property var headings
    required property var theme
    property string title: "" // e.g. "John 3", or the book's name
    // Which book's outline, by its place among the books (0: a chapter's):
    // another's turns the page.
    property int page: 0
    // The current entry's key (an entry's key, else its verse); 0: the title.
    property var current: 0
    property real uiScale: 1
    // How long the list glides to an entry it brings into view (0: at once).
    property int slideMs: 0
    // Tooltips naming the keyboard equivalents (the app fills in its keys).
    property string titleTip: ""
    property string entryTip: ""
    // The book's chapters, a small grid under the title (0: none, as in the
    // whole book, whose entries are its chapters), and the one read.
    property int chapters: 0
    property int chapter: 0
    property string chapterTip: ""
    signal chapterActivated(int number)
    signal activated(var entry)
    signal activatedTop()
    function entryKey(entry) { return entry.key !== undefined ? entry.key : entry.verse }
    // Reached by tab from the reader: scroll keys move the outline; esc
    // (or tab onward) leaves it. `scrollKey(flickable, event)` is the app's.
    signal leave()
    // { } step between sections from the outline too (the app's heading keys).
    signal stepHeading(int direction)
    property var scrollKey: null
    activeFocusOnTab: true
    // The keyboard's entry: 0 the title, i + 1 heading i. It starts on the
    // current section; ↑ ↓ (j k) move it, enter (space) jumps there.
    property int keyIndex: 0
    readonly property int currentIndex: {
        const shown = front.headings
        for (let i = 0; i < shown.length; ++i) if (entryKey(shown[i]) === front.current) return i + 1
        return 0
    }
    onActiveFocusChanged: if (activeFocus) keyIndex = currentIndex
    onCurrentIndexChanged: if (activeFocus) keyIndex = currentIndex
    function moveKey(delta) {
        const list = front
        const next = Math.max(0, Math.min(list.headings.length, keyIndex + delta))
        if (next === keyIndex) return false
        keyIndex = next
        list.stopSlide()
        const entry = next === 0 ? list.heading : list.rows.itemAt(next - 1)
        if (entry && entry.y < list.contentY) list.contentY = entry.y
        else if (entry && entry.y + entry.height > list.contentY + list.height) list.contentY = Math.min(list.contentHeight - list.height, entry.y + entry.height - list.height)
        return true
    }
    function activateKey() {
        if (keyIndex === 0) root.activatedTop()
        else if (front.headings[keyIndex - 1]) root.activated(front.headings[keyIndex - 1])
    }
    signal boundary()
    Keys.onEscapePressed: root.leave()
    Keys.onPressed: function(event) {
        const plain = (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier
        if (plain && [Qt.Key_Up, Qt.Key_Down, Qt.Key_J, Qt.Key_K].includes(event.key)) {
            if (!root.moveKey(event.key === Qt.Key_Down || event.key === Qt.Key_J ? 1 : -1)) root.boundary()
            event.accepted = true
        } else if (plain && [Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
            root.activateKey(); event.accepted = true
        } else if (event.text === "{" || event.text === "}") {
            root.stepHeading(event.text === "}" ? 1 : -1); event.accepted = true
        } else if (root.scrollKey) root.scrollKey(front, event)
    }
    Rectangle {
        objectName: "outlineFocus"
        anchors.fill: parent
        anchors.margins: -4 * root.uiScale
        visible: root.activeFocus
        color: "transparent"
        border.width: 1
        border.color: root.theme.accent
        radius: Math.min(root.theme.cornerRadius || 0, 8 * root.uiScale)
    }

    // The page shown, and the other: empty, or leaving. `turned` runs from 0
    // to 1 as one takes the other's place, `turnWay` the way they go (1: up,
    // on into a later book).
    property OutlinePage front: pageA
    readonly property OutlinePage back: front === pageA ? pageB : pageA
    property real turned: 1
    property int turnWay: 1
    NumberAnimation {
        id: turn
        objectName: "outlineTurn"
        target: root; property: "turned"; from: 0; to: 1
        duration: 2 * root.slideMs; easing.type: Easing.OutCubic
        onStopped: { root.turned = 1; root.back.headings = [] }
    }
    // What is shown, as given: the headings (a list made again with the same
    // sections, as marks change, makes no entry again and scrolls nothing).
    property var given: null
    property string shownSections: ""
    property int shownPage: 0
    onHeadingsChanged: Qt.callLater(root.sync)
    onTitleChanged: Qt.callLater(root.sync)
    onCurrentChanged: Qt.callLater(root.sync)
    onPageChanged: Qt.callLater(root.sync)
    Component.onCompleted: sync()
    function sync() {
        let fresh = false
        if (headings !== given) {
            given = headings
            const sections = JSON.stringify(Array.from(headings).map(function(entry) { return [root.entryKey(entry), entry.text, entry.level] }))
            fresh = sections !== shownSections
            shownSections = sections
        }
        const turning = fresh && page > 0 && shownPage > 0 && page !== shownPage && slideMs > 0 && visible && height > 0
        if (turning) {
            turn.stop()
            turnWay = page > shownPage ? 1 : -1
            front = back
        }
        shownPage = page
        if (fresh) front.headings = headings
        front.title = title
        front.current = current
        // A new outline is at its current section at once; in the one shown, the list glides there.
        if (fresh) front.reveal(true)
        else front.revealCurrent()
        if (turning) turn.start()
    }
    function revealAgain() { front.reveal(false) }
    onHeightChanged: Qt.callLater(root.revealAgain)

    component OutlinePage: Flickable {
        id: list
        property var headings: []
        property string title: ""
        // The current entry's key; 0: the title.
        property var current: 0
        // The page shown has the outline's names; the other's are apart.
        readonly property bool shown: root.front === list
        readonly property string names: shown ? "" : "leaving:"
        readonly property alias rows: entries
        readonly property alias heading: titleEntry
        objectName: names + "outlineList"
        width: parent.width
        height: parent.height
        y: (shown ? 1 - root.turned : -root.turned) * root.turnWay * root.height
        visible: shown || root.turned < 1
        clip: true
        contentWidth: width
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        onMovementStarted: listSlide.stop()
        KineticScroll { animated: root.slideMs > 0; onStarted: listSlide.stop() }
        function stopSlide() { listSlide.stop() }
        // The entry last brought into view: a current entry that only flickered
        // (the reader placing a chapter it loaded above) scrolls nothing.
        property var revealed: null
        function revealCurrent() { if (current !== revealed) reveal(false) }
        // `instant`: placed, not glided to (an outline just shown).
        function reveal(instant) {
            revealed = current
            // (Entries just made have their places once the column is laid out.)
            column.forceLayout()
            if (current === 0) { scrollList(0, instant); return }
            for (let i = 0; i < entries.count; ++i) {
                const entry = entries.itemAt(i)
                if (!entry || !headings[i] || root.entryKey(headings[i]) !== current) continue
                const top = listSlide.running ? listSlide.to : contentY
                if (instant || entry.y < top || entry.y + entry.height > top + height)
                    scrollList(Math.max(0, Math.min(contentHeight - height, entry.y - (height - entry.height) / 2)), instant)
                return
            }
        }
        function scrollList(y, instant) {
            listSlide.stop()
            if (instant || !root.slideMs || !root.visible || Math.abs(y - contentY) < 1) { contentY = y; return }
            listSlide.to = y
            listSlide.start()
        }
        NumberAnimation { id: listSlide; objectName: list.names + "outlineSlide"; target: list; property: "contentY"; duration: root.slideMs; easing.type: Easing.OutCubic }
        Column {
            id: column
            width: list.width
            Item {
                id: titleEntry
                readonly property bool isCurrent: list.current === 0
                objectName: list.names + "outlineTitle"
                width: column.width
                height: titleLabel.implicitHeight + 14 * root.uiScale
                Accessible.role: Accessible.Button
                Accessible.name: list.title + (isCurrent ? ", current" : "")
                Accessible.onPressAction: root.activatedTop()
                Rectangle {
                    objectName: list.names + "outlineTitleKey"
                    anchors.fill: parent
                    visible: list.shown && root.activeFocus && root.keyIndex === 0
                    color: Qt.rgba(root.theme.accent.r, root.theme.accent.g, root.theme.accent.b, 0.11)
                    radius: Math.min(root.theme.cornerRadius || 0, height / 2)
                }
                Rectangle {
                    objectName: list.names + "outlineTitleMark"
                    visible: titleEntry.isCurrent
                    x: 0
                    y: 5 * root.uiScale
                    width: 2 * root.uiScale
                    height: titleLabel.implicitHeight
                    color: root.theme.accent
                }
                Text {
                    id: titleLabel
                    objectName: list.names + "outlineTitleText"
                    x: 10 * root.uiScale
                    y: 5 * root.uiScale
                    width: parent.width - x
                    text: list.title
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.family: root.theme.fontFamily
                    font.pixelSize: 15 * root.uiScale
                    font.weight: Font.Bold
                    color: titleEntry.isCurrent || titleMouse.containsMouse ? root.theme.foreground : root.theme.muted
                }
                MouseArea {
                    id: titleMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.activatedTop()
                }
                AppToolTip {
                    theme: root.theme
                    uiScale: root.uiScale
                    visible: titleMouse.containsMouse && root.titleTip.length > 0
                    text: root.titleTip
                }
            }
            // The chapters of the book: a click opens one.
            Grid {
                id: chapterGrid
                objectName: list.names + "outlineChapters"
                readonly property real cell: Math.floor(column.width / 7)
                visible: root.chapters > 1
                columns: 7
                bottomPadding: 8 * root.uiScale
                Repeater {
                    model: chapterGrid.visible ? root.chapters : 0
                    delegate: Item {
                        id: chapterCell
                        required property int index
                        readonly property bool isCurrent: index + 1 === root.chapter
                        objectName: list.names + "outlineChapter:" + (index + 1)
                        width: chapterGrid.cell
                        height: Math.round(22 * root.uiScale)
                        Accessible.role: Accessible.Button
                        Accessible.name: "Chapter " + (index + 1) + (isCurrent ? ", current" : "")
                        Accessible.onPressAction: root.chapterActivated(index + 1)
                        Rectangle {
                            anchors.fill: parent
                            visible: chapterCell.isCurrent || chapterMouse.containsMouse
                            color: Qt.rgba(root.theme.accent.r, root.theme.accent.g, root.theme.accent.b, chapterCell.isCurrent ? 0.2 : 0.08)
                            radius: Math.min(root.theme.cornerRadius || 0, height / 2)
                        }
                        Text {
                            anchors.centerIn: parent
                            text: chapterCell.index + 1
                            textFormat: Text.PlainText
                            font.family: root.theme.fontFamily
                            font.pixelSize: 12 * root.uiScale
                            color: chapterCell.isCurrent ? root.theme.accent : chapterMouse.containsMouse ? root.theme.foreground : root.theme.muted
                        }
                        MouseArea {
                            id: chapterMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.chapterActivated(chapterCell.index + 1)
                        }
                        Loader {
                            active: chapterMouse.containsMouse && root.chapterTip.length > 0
                            sourceComponent: AppToolTip {
                                parent: chapterCell
                                theme: root.theme
                                uiScale: root.uiScale
                                visible: true
                                text: root.chapterTip
                            }
                        }
                    }
                }
            }
            Repeater {
                id: entries
                model: list.headings
                delegate: Item {
                    id: entry
                    required property var modelData
                    required property int index
                    readonly property var key: root.entryKey(modelData)
                    readonly property bool isCurrent: list.current === key
                    // A chapter in the whole book's outline (its headings under it).
                    readonly property bool chapter: modelData.level === 0
                    objectName: list.names + "outlineEntry:" + key
                    width: column.width
                    height: label.implicitHeight + 10 * root.uiScale
                    Accessible.role: Accessible.Button
                    Accessible.name: (chapter ? "" : "Section ") + modelData.text + (isCurrent ? ", current" : "")
                    Accessible.onPressAction: root.activated(entry.modelData)
                    Rectangle {
                        objectName: list.names + "outlineEntryKey:" + entry.key
                        anchors.fill: parent
                        visible: list.shown && root.activeFocus && root.keyIndex === entry.index + 1
                        color: Qt.rgba(root.theme.accent.r, root.theme.accent.g, root.theme.accent.b, 0.11)
                        radius: Math.min(root.theme.cornerRadius || 0, height / 2)
                    }
                    // The rail the sections hang on; the accent tick is the one read.
                    Rectangle {
                        width: 1
                        height: parent.height
                        color: root.theme.border
                    }
                    Rectangle {
                        objectName: list.names + "outlineCurrentMark"
                        visible: entry.isCurrent
                        x: 0
                        y: 2 * root.uiScale
                        width: 2 * root.uiScale
                        height: parent.height - 2 * y
                        color: root.theme.accent
                    }
                    // Where the section starts.
                    Text {
                        id: startVerse
                        objectName: list.names + "outlineEntryVerse:" + entry.key
                        visible: !entry.chapter && entry.modelData.verse > 0
                        anchors.right: parent.right
                        y: label.y + (label.font.pixelSize - font.pixelSize) / 2
                        text: visible ? entry.modelData.verse : ""
                        textFormat: Text.PlainText
                        font.family: root.theme.fontFamily
                        font.pixelSize: 11 * root.uiScale
                        color: entry.isCurrent ? root.theme.accent
                            : Qt.rgba(root.theme.muted.r, root.theme.muted.g, root.theme.muted.b, 0.7)
                    }
                    Text {
                        id: label
                        objectName: list.names + "outlineEntryText:" + entry.key
                        x: (entry.modelData.level === 1 ? 22 : 10) * root.uiScale
                        y: 5 * root.uiScale
                        width: parent.width - x - (startVerse.visible ? startVerse.implicitWidth + 8 * root.uiScale : 0)
                        // An LRM keeps a Hebrew-first heading ("א Aleph") in an
                        // LTR paragraph, as the reader shows it; display only.
                        text: entry.modelData.text.split("\n").map(function(line) { return "\u200E" + line }).join("\n")
                        horizontalAlignment: Text.AlignLeft
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.family: root.theme.fontFamily
                        font.pixelSize: (entry.chapter ? 13.5 : 12.5) * root.uiScale
                        font.weight: entry.isCurrent || entry.chapter ? Font.DemiBold : Font.Normal
                        color: entry.isCurrent || mouse.containsMouse ? root.theme.foreground : root.theme.muted
                    }
                    MouseArea {
                        id: mouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.activated(entry.modelData)
                    }
                    // Made while hovered: a tooltip per entry is costly to make,
                    // and a chapter's entries are made again with each chapter.
                    Loader {
                        active: mouse.containsMouse && root.entryTip.length > 0
                        sourceComponent: AppToolTip {
                            parent: entry
                            theme: root.theme
                            uiScale: root.uiScale
                            visible: true
                            text: root.entryTip
                        }
                    }
                }
            }
        }
    }
    // Pages slide within the outline's own room.
    Item {
        anchors.fill: parent
        clip: true
        OutlinePage { id: pageA }
        OutlinePage { id: pageB }
    }
}
