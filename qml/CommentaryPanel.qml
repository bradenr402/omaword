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
// cursor's verse is at the top. With the keyboard here it is a list, as the
// other panels' are: j k (↑ ↓) step through its entries, gg and shift G go
// to the first and the last, enter selects the entry's first verse in the
// reader, y copies the entry, and d quotes it on the Desk. An entry may run
// to many screens, so ctrl d, ctrl u, and the page keys scroll its text, as
// they do the reader's; h l turn to another commentary.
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
        currentSection = list.length ? 0 : -1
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
        chooseSection(Math.max(0, cursorSection), "top")
    }
    // The current entry, which enter, y, and d act on, marked while the
    // keyboard is here: the one stepped to or clicked. It is always one in
    // sight: scrolled out of it, the entry at the top takes its place.
    property int currentSection: -1
    // (Placing the view for an entry chosen: no scrolling of the reader's.)
    property bool placing: false
    readonly property bool listKeys: shown && controller.marginKeys && !controller.modalOpen
    // A step past the first or the last entry.
    signal boundary()
    // (`place`: "top" as the reading is followed; "show" for a step, which
    // scrolls only as far as it must, as the other panels' lists do; a click
    // scrolls nowhere.)
    function chooseSection(index, place) {
        const was = currentSection
        placing = true
        currentSection = index
        if (place === "top") { list.positionViewAtIndex(index, ListView.Beginning); settle() }
        else if (place === "show") show(index, was)
        placing = false
    }
    // The view places an entry it has not laid out by a guess at the lengths
    // before it, and they differ by screens: laid out, it keeps to its bounds.
    function settle() { list.forceLayout(); list.returnToBounds() }
    // An entry stepped to from `was` comes into sight whole, the view moving no
    // further than that takes: not at all for one in sight, to the view's end
    // for one below it, and to its start for one above or longer than the view.
    function show(index, was) {
        let item = list.itemAtIndex(index), fresh = false
        if (!item) {
            // (Not laid out, so far off: brought in for its own place and length.)
            list.positionViewAtIndex(index, ListView.Beginning)
            list.forceLayout()
            item = list.itemAtIndex(index)
            fresh = true
            if (!item) return
        }
        const fits = item.height <= list.height
        let to = list.contentY
        if (!fits || item.y < to) to = item.y
        else if (item.y + item.height > to + list.height || (fresh && index > was)) to = item.y + item.height - list.height
        list.contentY = to
        settle()
    }
    function moveSection(delta) {
        if (!sections.length) { controller.rejected(); return }
        const next = Math.max(0, Math.min(sections.length - 1, Math.max(0, currentSection) + delta))
        if (next === currentSection) { boundary(); return }
        chooseSection(next, "show")
    }
    function keepCurrentInSight() {
        if (placing || !sections.length) return
        const item = list.itemAtIndex(currentSection)
        if (item && item.y + item.height > list.contentY && item.y < list.contentY + list.height) return
        // (The top of the view may fall between two entries.)
        const y = list.contentY + 6 * uiScale
        const top = list.indexAt(4, y) >= 0 ? list.indexAt(4, y) : list.indexAt(4, y + list.spacing + 1)
        if (top >= 0) currentSection = top
    }
    // ctrl d and ctrl u half a page of the text, ctrl f, ctrl b, and the page keys a page.
    function scrollText(event) {
        const mods = event.modifiers & ~Qt.KeypadModifier
        const page = Math.max(40 * uiScale, list.height - 40 * uiScale)
        let delta = 0
        if (mods === Qt.ControlModifier && event.key === Qt.Key_D) delta = page / 2
        else if (mods === Qt.ControlModifier && event.key === Qt.Key_U) delta = -page / 2
        else if ((mods === Qt.ControlModifier && event.key === Qt.Key_F) || (mods === Qt.NoModifier && event.key === Qt.Key_PageDown)) delta = page
        else if ((mods === Qt.ControlModifier && event.key === Qt.Key_B) || (mods === Qt.NoModifier && event.key === Qt.Key_PageUp)) delta = -page
        else return false
        const top = list.originY, bottom = list.originY + Math.max(0, list.contentHeight - list.height)
        const to = Math.max(top, Math.min(bottom, list.contentY + delta))
        if (to === list.contentY) boundary()
        list.contentY = to
        return true
    }
    // The current entry's menu, by key: beside its title, or the view's top where that is out of sight.
    function menuAtCurrent() {
        const item = list.itemAtIndex(currentSection)
        const at = list.mapToItem(null, 24 * uiScale, Math.min(list.height, (item ? Math.max(0, item.y - list.contentY) : 0) + 28 * uiScale))
        menuRequested(currentSection, at.x, at.y)
    }
    // The keyboard here: on what it has to read, else on its Add button, else
    // on itself. It stays here as that changes (the entries come a moment
    // after the panel opens, and a chapter may have none).
    readonly property Item keyTarget: list.visible ? list : emptyAdd.visible ? emptyAdd : panel
    onKeyTargetChanged: if (shown && controller.marginKeys) controller.restorePanelFocus()
    function focusList() { keyTarget.forceActiveFocus() }
    // Its keys, wherever in it the keyboard is.
    Keys.onPressed: function(event) {
        const mods = event.modifiers & ~Qt.KeypadModifier, plain = mods === Qt.NoModifier
        if (plain && (event.key === Qt.Key_H || event.key === Qt.Key_Left)) step(-1)
        else if (plain && (event.key === Qt.Key_L || event.key === Qt.Key_Right)) step(1)
        else if (mods === Qt.ControlModifier && event.key === Qt.Key_I) controller.openStudyLibrary()
        else if (plain && (event.key === Qt.Key_J || event.key === Qt.Key_Down)) moveSection(1)
        else if (plain && (event.key === Qt.Key_K || event.key === Qt.Key_Up)) moveSection(-1)
        else if (plain && event.key === Qt.Key_Home) moveSection(-sections.length)
        else if ((plain && event.key === Qt.Key_End) || (mods === Qt.ShiftModifier && event.key === Qt.Key_G)) moveSection(sections.length)
        else if (scrollText(event)) { }
        else if (plain && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) selectSection(currentSection)
        else if (plain && event.key === Qt.Key_Y) copySection(currentSection)
        else if (plain && event.key === Qt.Key_D) deskSection(currentSection)
        else return
        event.accepted = true
    }
    function step(direction) {
        if (installed.length < 2) { controller.rejected(installed.length ? "Only " + current.shortName + " is installed" : ""); return }
        choose(installed[(currentIndex + direction + installed.length) % installed.length].id)
    }
    function choose(id) {
        chosen = id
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
        const has = !!sections[currentSection]
        return [installed.length > 1 ? [["H", "L"], "commentary"] : null,
            ["Return", "select", function() { panel.selectSection(panel.currentSection) }, has && sections[currentSection].kind === "entry"],
            ["Y", "copy", function() { panel.copySection(panel.currentSection) }, has],
            installed.length > 1 ? null : ["D", "desk", function() { panel.deskSection(panel.currentSection) }, has],
            controller.moreHint]
    }
    signal menuRequested(int index, real sceneX, real sceneY)
    // The header's dropdown of the commentaries installed, under its left edge.
    signal choicesRequested(real sceneX, real sceneY)
    // gg, and the menu key on the current entry (its other keys are Keys.onPressed's).
    Shortcut { sequence: "G, G"; enabled: panel.listKeys; onActivated: panel.moveSection(-panel.sections.length) }
    Shortcut {
        sequences: ["Menu", "Shift+F10"]
        enabled: panel.listKeys && !!panel.sections[panel.currentSection] && !panel.controller.contextMenuOpen
        onActivated: panel.menuAtCurrent()
    }

    SidePanelHeader {
        objectName: "commentaryHeader"
        controller: panel.controller
        theme: panel.theme
        Layout.fillWidth: true
        title: "Commentary"
        // The commentary read, then the chapter: its name alone where it is
        // the only one, a dropdown of them where there are others.
        subtitle: !panel.current ? panel.backend.passage
            : (panel.installed.length > 1 ? "" : panel.current.shortName + " ") + "· " + panel.backend.passage
        leadShown: panel.installed.length > 1
        lead: AbstractButton {
            id: choice
            objectName: "commentaryChoice"
            text: panel.current ? panel.current.shortName : ""
            padding: 0
            hoverEnabled: true
            // (h and l turn through them by key: this takes no keyboard.)
            focusPolicy: Qt.NoFocus
            implicitWidth: choiceRow.implicitWidth
            implicitHeight: choiceRow.implicitHeight
            readonly property color ink: hovered || down ? panel.theme.accent : panel.theme.muted
            contentItem: Row {
                id: choiceRow
                spacing: 5 * panel.controller.scale
                Text {
                    objectName: "commentaryChoiceName"
                    text: choice.text
                    textFormat: Text.PlainText
                    color: choice.ink
                    font.family: panel.theme.fontFamily
                    font.pixelSize: 13 * panel.controller.scale
                }
                // A chevron down: it opens a list.
                Canvas {
                    width: 9 * panel.controller.scale
                    height: width
                    anchors.verticalCenter: parent.verticalCenter
                    property color ink: choice.ink
                    onInkChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        ctx.scale(width / 9, height / 9)
                        ctx.strokeStyle = ink
                        ctx.lineWidth = 1.3
                        ctx.lineCap = "square"
                        ctx.lineJoin = "miter"
                        ctx.beginPath()
                        ctx.moveTo(1.5, 3.25); ctx.lineTo(4.5, 6.25); ctx.lineTo(7.5, 3.25)
                        ctx.stroke()
                    }
                }
            }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            AppToolTip {
                theme: panel.theme
                uiScale: panel.controller.scale
                visible: choice.hovered
                text: "Choose a commentary · " + choice.Accessible.description
            }
            Accessible.role: Accessible.ButtonMenu
            Accessible.name: "Commentary: " + text
            Accessible.description: KeyNotation.format("H") + " " + KeyNotation.format("L")
            onClicked: {
                const at = mapToItem(null, 0, height + 4 * panel.uiScale)
                panel.choicesRequested(at.x, at.y)
            }
        }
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
            // (The arrows are the panel's, as j and k are: never the view's own current item's.)
            keyNavigationEnabled: false
            model: panel.sections
            // (With an entry's own room around its text, 18 between two entries' texts.)
            spacing: 2 * panel.uiScale
            // Laid out a screen or so ahead: an entry may run to many screens.
            cacheBuffer: Math.max(0, height)
            KineticScroll { animated: !panel.controller.reduceMotion }
            ScrollBar.vertical: OverlayScrollbar { controller: panel.controller; theme: panel.theme }
            onContentYChanged: panel.keepCurrentInSight()
            delegate: Item {
                id: section
                required property var modelData
                required property int index
                // The current entry, marked while the keyboard is here.
                readonly property bool chosen: panel.controller.marginKeys && index === panel.currentSection
                readonly property real pad: 8 * panel.uiScale
                objectName: "commentarySection:" + index
                width: list.width - 10 * panel.uiScale
                height: sectionBody.height + 2 * pad
                Rectangle {
                    objectName: "commentarySectionTint:" + section.index
                    anchors.fill: parent
                    visible: section.chosen
                    color: Qt.rgba(panel.theme.accent.r, panel.theme.accent.g, panel.theme.accent.b, 0.11)
                    radius: Math.min(panel.theme.cornerRadius, width / 2, height / 2)
                }
                // A click makes it the current one (the panel's own press takes the
                // keyboard); a right click opens its menu too.
                MouseArea {
                    id: sectionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: function(mouse) {
                        panel.chooseSection(section.index)
                        if (mouse.button !== Qt.RightButton) return
                        const at = mapToItem(null, mouse.x, mouse.y)
                        panel.menuRequested(section.index, at.x, at.y)
                    }
                }
                Column {
                    id: sectionBody
                    x: section.pad
                    y: section.pad
                    width: parent.width - 2 * section.pad
                    spacing: 4 * panel.uiScale
                    Item {
                        width: parent.width
                        height: Math.max(sectionTitle.implicitHeight, sectionMore.implicitHeight)
                        Text {
                            id: sectionTitle
                            objectName: "commentarySectionTitle:" + section.index
                            width: parent.width - sectionMore.width - 8 * panel.uiScale
                            anchors.verticalCenter: parent.verticalCenter
                            text: section.modelData.kind === "entry" ? section.modelData.title : section.modelData.title + " · introduction"
                            textFormat: Text.PlainText
                            // The entry on the verse read is named in the accent.
                            color: section.index === panel.cursorSection ? panel.theme.accent : panel.theme.muted
                            font.family: panel.theme.fontFamily
                            font.pixelSize: 12 * panel.uiScale
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }
                        RowMore {
                            id: sectionMore
                            objectName: "commentarySectionMore:" + section.index
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            controller: panel.controller
                            theme: panel.theme
                            shown: sectionMouse.containsMouse || section.chosen
                            onMenuRequested: function(sceneX, sceneY) {
                                panel.chooseSection(section.index)
                                panel.menuRequested(section.index, sceneX, sceneY)
                            }
                        }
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
