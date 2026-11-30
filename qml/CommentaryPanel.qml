pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
// qmllint disable import
import OmaWord.Reader 1.0
// qmllint enable import
import "KeyNotation.js" as KeyNotation

// The Margin's Commentary panel: what an installed commentary says on the
// chapter read, an entry after another, each under the verses it is on (to
// the one before the next entry's), after the chapter's introduction. It
// follows the reading: while the reader has the keyboard, the entry on the
// cursor's verse is at the top. With the keyboard here, j k scroll, h l turn
// to another commentary, enter selects the entry's first verse in the
// reader, y copies the entry, and d quotes it on the Desk.
ColumnLayout {
    id: panel
    // The reader window (Main), the live theme, the window's backend, and
    // its study library (StudyLibrary).
    required property var controller
    required property var theme
    required property var backend
    required property var library
    readonly property real uiScale: controller.scale
    readonly property bool shown: !!controller.commentaryOpen
    readonly property var installed: Array.from(library.commentaries)
    // The commentary read: the one chosen last (a preference every window
    // and the command line begin with), else the first installed.
    property string chosen: backend.savedCommentary()
    readonly property int currentIndex: installed.length ? Math.max(0, installed.findIndex(function(entry) { return entry.id === panel.chosen })) : -1
    readonly property var current: currentIndex >= 0 ? installed[currentIndex] : null
    // Its sections on the chapter read: {kind ("book", "chapter", "entry"),
    // first, last (an entry's verses), title, text}.
    property var sections: []
    readonly property string chapterKey: shown && current && backend.ready
        ? [current.id, current.current, backend.textGeneration, backend.book, backend.chapter].join(":") : ""
    onChapterKeyChanged: load()
    function load() {
        const list = []
        if (chapterKey.length) {
            const data = library.commentary(current.id, backend.book, backend.chapter)
            const entries = Array.from(data.entries || [])
            const rows = controller.verseRows
            const end = rows.length ? rows[rows.length - 1] : 0
            if (data.bookIntroduction) list.push({ kind: "book", first: 0, last: 0, title: controller.bookName(backend.book), text: data.bookIntroduction })
            if (data.introduction) list.push({ kind: "chapter", first: 0, last: 0, title: backend.passage, text: data.introduction })
            entries.forEach(function(entry, i) {
                const first = Math.max(1, entry.verse)
                const last = Math.max(first, i + 1 < entries.length ? entries[i + 1].verse - 1 : end)
                list.push({ kind: "entry", first: first, last: last, text: entry.text,
                    title: panel.backend.passageReference(panel.backend.book, panel.backend.chapter, first, last) })
            })
        }
        sections = list
        Qt.callLater(function() { panel.follow(true) })
    }
    // The entry on the cursor's verse (-1: none, or nothing selected).
    readonly property int cursorSection: {
        const verse = backend.selectedStart > 0 && !backend.crossChapterSelection ? backend.cursorVerse : 0
        let found = -1
        for (let i = 0; i < sections.length; ++i) if (sections[i].kind === "entry" && sections[i].first <= verse) found = i
        return found
    }
    onCursorSectionChanged: follow(false)
    // The entry on the verse read comes to the top (the chapter's first
    // section without one): as a chapter's commentary is first shown (`now`),
    // and from then on while the reader has the keyboard; with the keyboard
    // here the reader scrolls it themselves.
    function follow(now) {
        if (!shown || !sections.length || (controller.marginKeys && now !== true)) return
        list.positionViewAtIndex(Math.max(0, cursorSection), ListView.Beginning)
    }
    // The section at the top of the view: what enter and y act on.
    readonly property int topSection: sections.length ? Math.max(0, list.indexAt(4, list.contentY + 6 * uiScale)) : -1
    // The keyboard here: on what it has to read, else on its Add button, else on itself.
    function focusList() { (list.visible ? list : emptyAdd.visible ? emptyAdd : panel).forceActiveFocus() }
    Keys.onPressed: function(event) {
        const mods = event.modifiers & ~Qt.KeypadModifier
        if (mods === Qt.NoModifier && (event.key === Qt.Key_H || event.key === Qt.Key_Left)) step(-1)
        else if (mods === Qt.NoModifier && (event.key === Qt.Key_L || event.key === Qt.Key_Right)) step(1)
        else if (mods === Qt.ControlModifier && event.key === Qt.Key_I) controller.openStudyLibrary()
        else return
        event.accepted = true
    }
    function step(direction) {
        if (installed.length < 2) { controller.rejected(installed.length ? "Only " + current.shortName + " is installed" : ""); return }
        chosen = installed[(currentIndex + direction + installed.length) % installed.length].id
        backend.saveCommentary(chosen)
    }
    function selectSection(index) {
        const section = sections[index]
        if (!section || section.kind !== "entry" || !controller.verseRows.includes(section.first)) {
            controller.rejected(section ? "No verse to select for this section" : ""); return
        }
        controller.selectVerse(section.first, false)
    }
    function sectionText(index) {
        const section = sections[index]
        return section ? section.title + " · " + current.name + "\n\n" + section.text : ""
    }
    function copySection(index) {
        if (!sections[index]) { controller.rejected(); return }
        controller.copyText(sectionText(index), current.shortName + " on " + sections[index].title)
    }
    function deskSection(index) {
        const section = sections[index]
        if (!section) { controller.rejected(); return }
        controller.addQuoteToDesk(section.text, current.name + " on " + section.title)
    }
    function hintParts() {
        if (!controller.marginKeys) return controller.panelAwayHints
        const has = topSection >= 0
        return [installed.length > 1 ? [["H", "L"], "commentary"] : null,
            ["Return", "select", function() { panel.selectSection(panel.topSection) }, has && sections[topSection].kind === "entry"],
            ["Y", "copy", function() { panel.copySection(panel.topSection) }, has],
            installed.length > 1 ? null : ["D", "desk", function() { panel.deskSection(panel.topSection) }, has],
            controller.moreHint]
    }
    signal menuRequested(int index, real sceneX, real sceneY)

    SidePanelHeader {
        objectName: "commentaryHeader"
        controller: panel.controller
        theme: panel.theme
        Layout.fillWidth: true
        title: "Commentary"
        subtitle: panel.current ? panel.current.shortName + " · " + panel.backend.passage
                  + (panel.installed.length > 1 ? " · " + (panel.currentIndex + 1) + " of " + panel.installed.length : "") : panel.backend.passage
        titleName: "commentaryTitle"; subtitleName: "commentarySubtitle"; closeName: "commentaryClose"
        closeTip: "Close Commentary · " + panel.controller.escapeText
        onCloseRequested: panel.controller.closeNotes()
        QuietButton {
            objectName: "commentaryAdd"
            controller: panel.controller
            theme: panel.theme
            text: "Add…"; compact: true
            enabled: !panel.backend.busy
            keys: KeyNotation.format("Ctrl+I")
            tip: "Add or remove commentaries · " + keys
            onClicked: panel.controller.openStudyLibrary()
        }
    }
    Rule { theme: panel.theme; Layout.fillWidth: true }
    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true
        ListView {
            id: list
            objectName: "commentaryList"
            anchors.fill: parent
            visible: panel.sections.length > 0
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            activeFocusOnTab: true
            model: panel.sections
            spacing: 18 * panel.uiScale
            // Laid out a screen or so ahead: an entry may run to many screens.
            cacheBuffer: Math.max(0, height)
            KineticScroll { animated: !panel.controller.reduceMotion }
            ScrollBar.vertical: OverlayScrollbar { controller: panel.controller; theme: panel.theme }
            Keys.onPressed: function(event) {
                const plain = (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier
                if (panel.controller.scrollKey(list, event)) return
                if (plain && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) panel.selectSection(panel.topSection)
                else if (plain && event.key === Qt.Key_Y) panel.copySection(panel.topSection)
                else if (plain && event.key === Qt.Key_D) panel.deskSection(panel.topSection)
                else return
                event.accepted = true
            }
            delegate: Column {
                id: section
                required property var modelData
                required property int index
                objectName: "commentarySection:" + index
                width: list.width - 10 * panel.uiScale
                spacing: 4 * panel.uiScale
                Text {
                    objectName: "commentarySectionTitle:" + section.index
                    width: parent.width
                    text: section.modelData.kind === "entry" ? section.modelData.title : section.modelData.title + " · introduction"
                    textFormat: Text.PlainText
                    // The entry on the verse read is named in the accent.
                    color: section.index === panel.cursorSection ? panel.theme.accent : panel.theme.muted
                    font.family: panel.theme.fontFamily
                    font.pixelSize: 12 * panel.uiScale
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
                Text {
                    objectName: "commentarySectionText:" + section.index
                    width: parent.width
                    // Its paragraphs stand apart (the sources break lines between them).
                    text: section.modelData.text.replace(/\n+/g, "\n\n")
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: panel.theme.foreground
                    font.family: panel.theme.fontFamily
                    font.pixelSize: 14 * panel.uiScale
                    lineHeight: 1.35
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton
                        onClicked: function(mouse) {
                            const at = mapToItem(null, mouse.x, mouse.y)
                            panel.menuRequested(section.index, at.x, at.y)
                        }
                    }
                }
            }
        }
        // Nothing to read: none installed, or nothing on this chapter.
        ColumnLayout {
            objectName: "commentaryEmptyState"
            anchors.centerIn: parent
            width: parent.width - 24 * panel.uiScale
            visible: panel.sections.length === 0
            spacing: 14 * panel.uiScale
            EmptyState {
                objectName: "commentaryEmpty"
                Layout.fillWidth: true
                theme: panel.theme
                uiScale: panel.uiScale
                ink: panel.controller.highlightInk
                inkAlpha: panel.controller.highlightAlpha
                stroke: !panel.current
                text: panel.current ? panel.current.shortName + " has nothing on " + panel.backend.passage + "."
                    : "No commentary yet. Add one to read it beside the text: it stays on this device."
            }
            QuietButton {
                id: emptyAdd
                objectName: "commentaryEmptyAdd"
                Layout.alignment: Qt.AlignHCenter
                visible: !panel.current
                controller: panel.controller
                theme: panel.theme
                text: "Add a commentary…"
                keys: KeyNotation.format("Ctrl+I")
                tip: "Add or remove commentaries · " + keys
                onClicked: panel.controller.openStudyLibrary()
            }
        }
    }
    Rule { theme: panel.theme; Layout.fillWidth: true }
    HintRow {
        objectName: "commentaryHints"
        theme: panel.theme
        parts: panel.hintParts()
        pixelSize: 11 * panel.uiScale
        Layout.fillWidth: true
    }
}
