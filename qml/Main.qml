pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQml
import QtCore
import "HandDrawn.js" as HandDrawn
import "KeyNotation.js" as KeyNotation
import "Margins.js" as Margins
import "RowMenu.js" as RowMenu
import "TypeScale.js" as TypeScale
// The controls in their own files, which Main binds to its window below.
import "." as Shared
// qmllint disable import
import OmaWord.Reader 1.0
// qmllint enable import

ApplicationWindow {
    id: app
    objectName: "readerWindow"
    signal newWindowRequested()
    // Follow ("Open beside", WindowManager): a window reading another
    // version beside this one, the two keeping the same passage and the
    // same verse at the top (followMoved here reaches followTo there).
    signal besideRequested(string versionId)
    signal unfollowRequested()
    signal followMoved(var location)
    // The version the window beside reads; empty when there is none.
    property string followPartner: ""
    readonly property bool following: followPartner.length > 0
    width: 1120
    height: 820
    minimumWidth: 640
    minimumHeight: 480
    visible: true
    title: bible.ready ? bible.passage + " — " + desktop.appName : desktop.appName
    color: desktop.background
    font.family: desktop.fontFamily
    font.pixelSize: Math.round(14 * app.scale)
    palette.window: desktop.background
    palette.windowText: desktop.foreground
    palette.base: desktop.background
    palette.alternateBase: desktop.surface
    palette.text: desktop.foreground
    palette.button: desktop.surface
    palette.buttonText: desktop.foreground
    palette.highlight: desktop.accent
    palette.highlightedText: desktop.background
    palette.placeholderText: desktop.muted
    palette.mid: desktop.border
    palette.toolTipBase: desktop.surface
    palette.toolTipText: desktop.foreground

    // The side panels share one drawer beside the text, the Margin
    // (notesDrawer), showing one at a time (marginMode): Notes ("notes"), the
    // Desk ("desk"), Marks ("marks"), and See also ("related").
    property string marginMode: "notes"
    readonly property bool marginOpen: notesDrawer.shown
    readonly property bool notesOpen: marginOpen && marginMode === "notes"
    readonly property bool deskOpen: marginOpen && marginMode === "desk"
    readonly property bool marksOpen: marginOpen && marginMode === "marks"
    readonly property bool relatedOpen: marginOpen && marginMode === "related"
    readonly property bool commentaryOpen: marginOpen && marginMode === "commentary"
    // Commentaries and the original languages' words (StudyLibrary).
    readonly property var study: bible.study
    // Marks' own keys: the keyboard in Marks, no menu, picker, or field in the way.
    readonly property bool marksKeys: marksOpen && marginKeys && !contextMenu.visible && !tagsUi.visibleModal && !textInputActive()
    function focusedSavedEntry() {
        let focused = activeFocusItem
        while (focused && focused !== collectionList) {
            const row = focused as SavedEntry
            if (row) return row.modelData
            focused = focused.parent
        }
        return collectionList.model[collectionList.currentIndex] || null
    }
    onNotesOpenChanged: clearCount()
    property bool notePreview: false
    property bool syncingNote: true
    // Typing saves after this pause (ms), so a keystroke never waits on the
    // disk; every flushNote() saves a pending draft at once. 0 saves on every
    // change (the test harnesses' setting).
    property int noteSaveDelay: 400
    Timer { id: noteSaveTimer; objectName: "noteSaveTimer"; interval: Math.max(1, app.noteSaveDelay); onTriggered: app.flushNote() }
    property string loadedNoteReference: ""
    property string loadedVersionId: ""
    property string loadedNoteText: ""
    property bool noteConflict: false
    property bool closingWindow: false
    property string downloadId: ""
    property url pendingDownload: ""
    property string downloadMessage: ""
    property string importingCatalogId: ""
    property bool replacingCatalogVersion: false
    function installedVersion(id) {
        return Array.from(bible.versions).some(function(entry) { return entry.id === id })
    }
    function installVersion(id) {
        if (closingWindow || bible.busy || catalog.busy || !flushNote()) return
        pendingDownload = ""
        downloadMessage = ""
        downloadId = id
        catalog.clearError()
        catalog.download(id)
    }
    // Re-import an installed version AO's catalog lists another revision of:
    // it downloads again through the install/replace flow, so annotations
    // (keyed by version) stay.
    function catalogEntry(id) { return Array.from(catalog.entries).find(function(entry) { return entry.id === id }) || null }
    function reimportVersion(entry) {
        if (!entry || closingWindow || bible.busy || catalog.busy || !flushNote()) return
        versionDialog.close()
        settingsDialog.close()
        importGuide.open()
        installVersion(entry.id)
    }
    // What an error's title says could not be done ("install NET"): named as
    // something that can fail begins, and forgotten once that is over.
    property string attempt: ""
    property string errorTitle: "Something went wrong"
    function attempting(what) { attempt = what; Qt.callLater(app.forgetAttempt) }
    function forgetAttempt() { if (!bible.busy) attempt = "" }
    function versionShortName(id) {
        const installed = Array.from(bible.versions).find(function(entry) { return entry.id === id })
        const listed = installed || catalogEntry(id)
        return listed ? listed.abbreviation || listed.name : id
    }
    function importChosen(file) {
        if (closingWindow || bible.busy || catalog.busy || !flushNote()) return
        attempting("import that file")
        bible.clearError(); bible.importAo(file)
    }
    function cancelDownload() {
        dismissDownload()
        catalog.cancel()
    }
    // Forget a download attempt and the alert it left in Add version.
    function dismissDownload() {
        downloadId = ""
        pendingDownload = ""
        downloadMessage = ""
        catalog.clearError()
        bible.clearError()
    }
    function importDownloaded() {
        if (closingWindow || !pendingDownload.toString().length) return
        if (bible.busy || !flushNote()) {
            downloadMessage = bible.busy ? "Download ready. Wait for the current import, then retry."
                : "Download ready. Save or resolve your note draft, then retry."
            return
        }
        const file = pendingDownload
        // Set completion context before importUsfm emits busyChanged synchronously.
        importingCatalogId = downloadId
        replacingCatalogVersion = installedVersion(downloadId)
        downloadMessage = ""
        attempting((replacingCatalogVersion ? "reimport " : "install ") + versionShortName(downloadId))
        bible.clearError()
        bible.importAo(file, downloadId)
        if (bible.busy) {
            // Add version stays open, as Commentaries and words does: the
            // version's row shows the import, then that it is installed.
            pendingDownload = ""
            downloadId = ""
        } else {
            importingCatalogId = ""
            replacingCatalogVersion = false
            downloadMessage = bible.error || "Download ready. Resolve any unsaved drafts, then retry."
        }
    }
    readonly property bool noteScopeMatches: loadedVersionId === bible.versionId && loadedNoteReference === bible.selectionReference
    readonly property string observedNoteText: bible.noteText
    onObservedNoteTextChanged: syncNote()
    readonly property bool observedReady: bible.ready
    onObservedReadyChanged: { if (observedReady) { restorePosition(); introduceKeys() } }
    property bool verseMode: false
    property var pendingActionCollapse: null
    readonly property string selectionIdentity: bible.versionId + "\n" + bible.selectionReference
        + "\n" + JSON.stringify(bible.tagScope()) + "\n" + bible.book + ":" + bible.chapter + ":" + bible.cursorVerse
    onSelectionIdentityChanged: {
        if (pendingActionCollapse && pendingActionCollapse.identity !== selectionIdentity)
            pendingActionCollapse = null
        openedTagActionScope = null
        openedNoteActionScope = null
        if (tagsUi) tagsUi.followSelection()
    }
    function actionScope() {
        return { identity: selectionIdentity, versionId: bible.versionId,
            reference: bible.selectionReference, range: bible.tagScope(), cursor: bible.cursorVerse, visual: verseMode }
    }
    function sameTagScope(a, b) {
        return !!a && !!b && ["versionId", "reference", "book", "chapter", "start", "endBook", "endChapter", "end"].every(function(key) {
            return a[key] === b[key]
        })
    }
    function completeRangeAction(scope, pinned) {
        if (!scope || !scope.visual || !verseMode || scope.identity !== selectionIdentity) return
        verseMode = false
        clearCount()
        pendingActionCollapse = scope
        if (!pinned) editingPanelClosed()
    }
    function editingPanelClosed() {
        if (notesOpen || tagsUi.scopePinned || !pendingActionCollapse) return
        const scope = pendingActionCollapse
        pendingActionCollapse = null
        if (scope.identity !== selectionIdentity) return
        bible.selectVerses(scope.cursor, scope.cursor)
        selectionAnchor = bible.cursorVerse
        syncNote()
    }
    property var openedTagActionScope: null
    property var openedNoteActionScope: null
    function tagActionCompleted(scope) {
        const captured = openedTagActionScope
        if (scope && captured && !sameTagScope(scope, captured.range)) return
        completeRangeAction(captured, true)
    }
    function openPassageTags(scope) {
        if (bible.busy || !flushNote()) return
        if (typeof scope === "string") {
            if (!bible.navigate(scope)) return
            scope = bible.tagScope()
        }
        clearCount()
        openedTagActionScope = actionScope()
        // Marker scopes already contain immutable endpoint metadata. Opening a
        // picker must not navigate or reduce that range to the clicked verse.
        if (scope && !sameTagScope(scope, openedTagActionScope.range))
            openedTagActionScope = null
        tagsUi.anchorNext = tagAnchor(scope)
        tagsUi.open(scope || bible.tagScope())
    }
    // Where the tag picker's card opens: by the row of Marks or See also it
    // was opened from, else under the passage in the text.
    function tagAnchor(scope) {
        if (marginOpen && marginKeys && marksOpen && collectionList.currentItem) return sceneRowPoint(collectionList.currentItem)
        if (marginOpen && marginKeys && relatedOpen) return tagsUi.currentRowPoint()
        const inChapter = !scope || (scope.book === bible.book && scope.chapter === bible.chapter)
        return verseMenuPoint(inChapter && scope && scope.end ? scope.end : bible.selectedEnd || bible.cursorVerse)
    }
    function openManageTags() {
        if (bible.busy || !flushNote()) return
        clearCount()
        tagsUi.openManage()
    }
    readonly property alias tagsUi: tagsUi
    readonly property var tagBackend: bible
    readonly property var tagDesktop: desktop
    TagsPanel {
        id: tagsUi
        objectName: "tagsUi"
        app: app; bible: app.tagBackend; desktop: app.tagDesktop
        relatedHost: relatedPanel
    }
    onVerseModeChanged: clearCount()
    property string verseCount: ""
    // Pending z prefix for zz/zt/zb. Implemented as single-key shortcuts,
    // since Qt's multi-key sequences stay in a partial-match state that
    // swallows unrelated keys (digits, Ctrl+K) across focus changes.
    property bool zPending: false
    // Pending g prefix for gg (20gg), gb, gm, gi, gv, gy, … the same way; it
    // keeps a count for gg. While it waits only its keys act: any other
    // reader key is spent, as in Vim.
    property bool gPending: false
    // Which key: a key that waits for another (z, g, a count, character
    // selection's g, i, a) shows what can follow after a moment, in the
    // key header (headerMode "pending").
    readonly property bool keyPending: zPending || gPending || verseCount.length > 0 || (charMode && charPending.length > 0)
    property bool whichKeyShown: false
    onKeyPendingChanged: { whichKeyShown = false; if (keyPending) whichKeyTimer.restart(); else whichKeyTimer.stop() }
    Timer { id: whichKeyTimer; objectName: "whichKeyTimer"; interval: 300; onTriggered: app.whichKeyShown = app.keyPending }
    function whichKeyParts() {
        if (charMode && charPending === "g") return [["G", "chapter start"], ["E", "previous word end"]]
        if (charMode && (charPending === "i" || charPending === "a")) return [["W", charPending === "i" ? "word" : "word and space"], ["S", "sentence"]]
        if (zPending) return [["Z", "center"], ["T", "to top"], ["B", "to bottom"]]
        if (gPending) return [["G, G", verseCount.length ? "verse " + verseCount : "chapter start"], [["G, B", "G, Shift+B"], "next, previous book"],
            ["G, C", "chapters"], [["G, M", "G, Shift+M"], "mark"], [["G, N", "G, Shift+N"], "note"], [["G, T", "G, Shift+T"], "tagged"],
            ["G, I", "last note"], ["G, V", "earlier selection"], ["G, Y", "copy reference"], ["Escape", "cancel", function() { app.clearCount() }]]
        if (verseCount.length) return [[["J", "K"], verseCount + " verses"], ["G, G", "verse " + verseCount], [["H", "L"], verseCount + " chapters"],
            ["Escape", "cancel", function() { app.clearCount() }]]
        return []
    }
    // Shown once, after the first version is installed: the keys to start with.
    Settings {
        id: discovery
        location: StandardPaths.writableLocation(StandardPaths.AppConfigLocation) + "/discovery.ini"
        category: "keys"
        property bool introduced: false
    }
    property bool keyStripShown: false
    function introduceKeys() { if (readerInitialized && !discovery.introduced) { keyStripShown = true; discovery.introduced = true } }
    function dismissKeyStrip() { keyStripShown = false }
    onActiveFocusItemChanged: {
        clearCount()
        if (activeFocusItem && focusWithin(notesDrawer.contentItem.parent)) marginKeys = true
    }
    // Notes sits beside the text: the keyboard belongs either to it
    // (marginKeys) or to the reader. Focus entering Notes gives it to Notes;
    // only the reader taking it (readerFocus, a text drag) gives it back.
    // Menus, dialogs, and pickers, and Qt's own hand-back as a popup closes,
    // leave it as it was, so restorePanelFocus returns the keyboard to where
    // it came from.
    property bool marginKeys: false
    // Notes in Write mode: while the keyboard is in Notes, the editor keeps
    // it. A press anywhere on the panel's chrome (its buttons, labels,
    // background; notesPanel's passive PointHandler) hands it straight back,
    // as do closing menus and dialogs (restorePanelFocus, the menu's own
    // restore) and Write. Only Linked from (ctrl ↓) takes it, until esc.
    readonly property bool notesWriting: notesOpen && notesDrawer.shown && hasSelection && !notePreview && !dialogOpen && !modalOpen
    onNotesWritingChanged: if (notesWriting) noteRefocusTimer.restart()
    Timer { id: noteRefocusTimer; interval: 0; onTriggered: app.keepNoteEditorFocus() }
    function keepNoteEditorFocus() {
        if (!notesWriting || !marginKeys || bible.busy || noteEditor.activeFocus || linkedList.activeFocus) return
        const item = activeFocusItem
        const chrome = !item || item === notesDrawer.contentItem.parent || focusWithin(notesDrawer.contentItem)
        if (chrome && noteEditor.enabled) noteEditor.forceActiveFocus()
    }
    property bool restoringPosition: true
    property bool positionJumpToSelection: false
    readonly property int readerSize: bible.fontSize
    // ctrl + wheel: partial wheel steps (touchpads) add up to whole sizes.
    property real zoomSteps: 0
    // The page's body text, in pixels: every step of TypeScale.js is relative to it.
    readonly property real readerBodySize: readerSize * readerScale
    property int selectionAnchor: 0
    property bool movingSelection: false
    property int paletteBook: 0
    property string paletteBookName: ""
    // The palette's History: every passage kept in History, newest first
    // (ctrl h, or "All History" below the recent passages).
    property bool paletteHistory: false
    // A book's chapters are a grid of numbers (paletteChapters); everything
    // else is a list (paletteResults). paletteList is the one showing.
    // In the pane beside the list, which stays (its book chosen); in a
    // window too narrow for the pane beside, the grid has the list's place.
    readonly property bool paletteGridInPane: paletteChapterGrid && palettePaneBeside
    function paletteColumnsFor(width) { return Math.max(4, Math.min(10, Math.floor(width / (30 * scale)))) }
    readonly property int paletteColumns: paletteColumnsFor(paletteChapters.width)
    onPaletteGridInPaneChanged: Qt.callLater(app.holdPaletteBook)
    onPaletteBookChanged: Qt.callLater(app.holdPaletteBook)
    // The list's cursor on the book whose chapters the pane shows.
    function holdPaletteBook() {
        if (!paletteGridInPane) return
        const row = Array.from(paletteResults.model).findIndex(function(entry) { return entry.book === paletteBook && !entry.recent })
        if (row < 0) return
        paletteResults.currentIndex = row
        paletteResults.positionViewAtIndex(row, ListView.Contain)
    }
    readonly property bool paletteChapterGrid: !paletteTextMode && paletteBook > 0 && !referenceInput.text.trim().startsWith(">")
    readonly property Item paletteList: paletteChapterGrid ? paletteChapters : paletteResults
    property bool paletteArrowUsed: false
    property var paletteSnapshot: null
    property bool paletteCleared: false
    readonly property bool paletteTextMode: referenceInput.text.trim().startsWith("/")
    readonly property string paletteTextQuery: paletteTextMode ? referenceInput.text.trim().substring(1).trim() : ""
    property string submittedSearchQuery: ""
    property string submittedSearchGeneration: ""
    property var pendingSearchResume: null
    readonly property bool paletteSearchCurrent: paletteTextMode && !bibleSearchTimer.running
        && submittedSearchQuery === paletteTextQuery && submittedSearchGeneration === bible.textGeneration
    property string acceptedSearchQuery: ""
    property bool acceptedSearchBibleSyntax: false
    property string chapterQueryHistory: ""
    property var searchMatches: []
    property int searchMatchIndex: -1
    property string searchError: ""
    property string searchMatchIdentity: ""
    property var findSnapshot: null
    readonly property bool findPromptOpen: chapterFind.opened
    readonly property var searchActiveMatch: searchMatches[searchMatchIndex] || null
    readonly property var searchSegments: {
        const segments = []
        searchMatches.forEach(function(match, index) {
            Array.from(match.segments || []).forEach(function(segment) {
                segments.push({ verse: segment.verse, start: segment.start, length: segment.length, active: index === searchMatchIndex })
            })
        })
        return segments
    }
    readonly property string searchScope: bible.textGeneration + ":" + bible.book + ":" + bible.chapter
    onSearchScopeChanged: if (readerInitialized) searchRefreshTimer.restart()
    // Bible search results reapply their own syntax; chapter find (`/`) takes
    // a smart-case regular expression (\c ignores case, \C matches it).
    function localSearch(query, bibleSyntax) {
        const result = bibleSyntax ? bible.findInChapter(query, true) : bible.findPatternInChapter(query)
        searchError = result.error || ""
        searchMatches = Array.from(result.matches || []).sort(function(a, b) {
            return a.start - b.start || a.segments[0].start - b.segments[0].start || a.end - b.end
        })
        searchMatchIndex = -1
        searchMatchIdentity = ""
    }
    function nearestSearchMatch() {
        return searchMatches.findIndex(function(match) { return match.start >= bible.cursorVerse })
    }
    function refreshAcceptedSearch() {
        if (findPromptOpen) { chapterFind.cancelPending(); chapterFind.opened = false; findSnapshot = null; readerFocus() }
        localSearch(acceptedSearchQuery, acceptedSearchBibleSyntax)
        // Reapply ink only: chapter/version navigation owns its own viewport.
    }
    function clearSearch() {
        acceptedSearchQuery = ""; searchMatches = []; searchMatchIndex = -1
        searchMatchIdentity = ""; searchError = ""
    }
    function beginChapterFind() {
        if (!bible.ready || bible.busy || !flushNote()) return
        if (verseMode && !setVisualMode(false)) return
        clearCount(); clearTextSelection(); positionTimer.stop(); positionSaveTimer.stop()
        findSnapshot = { query: acceptedSearchQuery, bibleSyntax: acceptedSearchBibleSyntax,
            matches: searchMatches, index: searchMatchIndex, identity: searchMatchIdentity,
            error: searchError, scope: bible.tagScope(), cursor: bible.cursorVerse,
            anchor: selectionAnchor, position: readerTargetY(), generation: searchScope }
        chapterFind.begin(chapterQueryHistory)
        previewChapterFind(chapterQueryHistory)
    }
    function previewChapterFind(query) {
        if (!findPromptOpen) return
        localSearch(query, false)
        searchMatchIndex = nearestSearchMatch()
        const match = searchActiveMatch
        if (match) scrollSearchMatch(match)
        else if (searchMatches.length && !searchError.length) searchError = "No matches after cursor"
    }
    function acceptChapterFind(query) {
        if (!findPromptOpen || !flushNote()) return
        previewChapterFind(query)
        if (searchMatchIndex < 0 && searchMatches.length) {
            searchMatchIndex = 0
            searchError = ""
        }
        if (searchError.length) { rejected(searchError); return }
        const match = searchActiveMatch
        if (!query.trim().length || !match || !focusSearchMatch(match)) return
        chapterQueryHistory = query
        acceptedSearchQuery = query
        acceptedSearchBibleSyntax = false
        chapterFind.opened = false; findSnapshot = null
        readerFocus()
    }
    function acceptFindByClick() {
        if (!findPromptOpen) return
        chapterFind.cancelPending()
        if (chapterFind.query.trim().length) acceptChapterFind(chapterFind.query)
        if (findPromptOpen) cancelChapterFind()
    }
    function cancelChapterFind() {
        chapterFind.cancelPending()
        const saved = findSnapshot
        chapterFind.opened = false; findSnapshot = null
        if (saved && saved.generation === searchScope) {
            acceptedSearchQuery = saved.query; acceptedSearchBibleSyntax = saved.bibleSyntax
            searchMatches = saved.matches; searchMatchIndex = saved.index
            searchMatchIdentity = saved.identity; searchError = saved.error
            // Preview never changes the canonical scope or its direction.
            selectionAnchor = saved.anchor; verseMode = false
            positionTimer.stop(); positionSaveTimer.stop(); restoringPosition = false
            setReaderY(saved.position); savePosition()
        } else refreshAcceptedSearch()
        readerFocus()
    }
    function focusSearchMatch(match) {
        if (!match || !flushNote()) return false
        pendingActionCollapse = null; clearTextSelection(); verseMode = false
        bible.selectVerses(match.start, match.end)
        selectionAnchor = match.start; syncNote()
        searchMatchIdentity = selectionIdentity
        positionTimer.stop(); restoringPosition = false
        scrollSearchMatch(match); savePosition()
        return true
    }
    function navigateSearch(direction, count) {
        if (!acceptedSearchQuery.length) return
        if (searchRefreshTimer.running) { searchRefreshTimer.stop(); refreshAcceptedSearch() }
        if (!searchMatches.length) { notify("No matches in this chapter", true); sounds.play("boundary"); return }
        let current = searchMatchIdentity === selectionIdentity ? searchMatchIndex : -1
        let target
        if (current >= 0) target = current + direction * count
        else if (direction > 0) {
            current = searchMatches.findIndex(function(match) { return match.start >= bible.cursorVerse })
            target = (current < 0 ? searchMatches.length : current) + count - 1
        } else {
            current = searchMatches.length - 1
            while (current >= 0 && searchMatches[current].start > bible.cursorVerse) --current
            target = current - count + 1
        }
        const clamped = Math.max(0, Math.min(searchMatches.length - 1, target))
        if (!focusSearchMatch(searchMatches[clamped])) return
        searchMatchIndex = clamped
        if (target !== clamped) {
            notify(direction > 0 ? "No matches after cursor" : "No matches before cursor", true)
            sounds.play("boundary")
        }
        readerFocus()
        pulseDestination()
    }
    function scrollSearchMatch(match) {
        const segment = match && match.segments[0]
        if (!segment) return
        layOutReader()
        const block = blockLoader.item as BlockReader
        const index = Array.from(bible.verses).findIndex(function(row) { return row.number === segment.verse })
        const row = rowItem(index) as VerseItem
        const rect = block ? block.searchRect(segment) : row ? row.searchOverlay.rectFor(segment.start, segment.length) : null
        if (!rect || rect.height <= 0 || focusLayout) { scrollToVerse(segment.verse, false); return }
        const y = block ? blockLoader.mapToItem(readerColumn, rect.x, rect.y).y
            : row.body.mapToItem(readerColumn, rect.x, rect.y).y
        const available = Math.max(1, reading.height - Math.max(floatingSafety, findPromptOpen ? chapterFind.height : 0))
        const margin = Math.min(readerLineHeight * 2, available * 0.2)
        let target = readerTargetY()
        if (y < target + margin) target = y - margin
        else if (y + rect.height > target + available - margin) target = y + rect.height - available + margin
        slideReader(target)
    }
    function openTextSearch() {
        if (!bible.ready || !flushNote()) return
        openPalette(false)
        referenceInput.text = "/ "
        referenceInput.cursorPosition = 2
    }
    function cyclePaletteMode(direction) {
        if (!bible.ready) return
        const current = paletteTextMode ? 1 : referenceInput.text.trim().startsWith(">") ? 2 : 0
        setPaletteMode(["passage", "search", "commands"][(current + direction + 3) % 3])
    }
    // The text in the palette without the mark of its mode ("/" or ">").
    function paletteTyped() {
        const text = referenceInput.text.trim()
        return text.startsWith("/") || text.startsWith(">") ? text.substring(1).trim() : text
    }
    // The open palette keeps the typed text when its mode changes: only the
    // mark changes. A closed palette, or the same mode again, opens empty.
    function setPaletteMode(mode) {
        const from = paletteMode() === "history" ? "passage" : paletteMode()
        let typed = passagePalette.visible && from !== mode ? paletteTyped() : ""
        // (Passage has no mark, so text that starts with one stays in its own mode.)
        if (mode === "passage" && (typed.startsWith("/") || typed.startsWith(">"))) typed = ""
        if (mode === "search") openTextSearch()
        else openPalette(mode === "commands")
        if (!typed.length || !passagePalette.visible || paletteMode() !== mode) return
        referenceInput.text = (mode === "search" ? "/ " : mode === "commands" ? "> " : "") + typed
        referenceInput.cursorPosition = referenceInput.text.length
    }
    // How many versions the shown results come from.
    readonly property int searchedVersions: {
        const versions = {}
        for (const entry of Array.from(bible.searchBooks)) versions[entry.versionId] = true
        return Object.keys(versions).length
    }
    // alt a: Bible search in every installed version, or the active one only.
    function toggleSearchScope() {
        if (bible.versions.length < 2) { rejected("Add another version to search them all"); return }
        bible.setSearchAllVersions(!bible.searchAllVersions)
        notify(bible.searchAllVersions ? "Searching every version" : "Searching " + bible.versionAbbreviation + " only", true)
        if (paletteTextMode && paletteTextQuery.length) submitBibleSearch()
    }
    function scheduleBibleSearch() {
        pendingSearchResume = null
        bibleSearchTimer.stop()
        submittedSearchQuery = ""; submittedSearchGeneration = ""
        bible.cancelScriptureSearch()
        // onTextChanged can run before the derived mode/query bindings update.
        const text = referenceInput.text.trim()
        if (text.startsWith("/") && text.substring(1).trim().length) bibleSearchTimer.restart()
    }
    function submitBibleSearch() {
        submittedSearchQuery = paletteTextQuery
        submittedSearchGeneration = bible.textGeneration
        bible.searchScripture(submittedSearchQuery)
    }
    function restoreSearchPalette() {
        const saved = pendingSearchResume
        if (!saved || !paletteSearchCurrent || bible.searchBusy) return
        if (saved.query !== referenceInput.text || saved.generation !== bible.textGeneration) { pendingSearchResume = null; return }
        if (bible.searchResults.length <= saved.row && bible.searchResults.length < bible.searchResultCount) {
            bible.loadMoreSearchResults(); return
        }
        pendingSearchResume = null
        paletteResults.currentIndex = Math.max(0, Math.min(saved.row, paletteResults.count - 1))
        paletteArrowUsed = saved.arrow
        Qt.callLater(function() {
            if (referenceInput.text !== saved.query) return
            paletteResults.positionViewAtIndex(paletteResults.currentIndex, ListView.Contain)
            paletteResults.contentY = saved.position
        })
    }
    function acceptBibleResult(entry) {
        if (!paletteSearchCurrent || bible.searchBusy || !entry || entry.recentQuery || !flushNote()) return
        const query = submittedSearchQuery
        const from = beginJump()
        if (!bible.openTaggedPassage(entry)) return
        endJump(from)
        bible.recordQuery(query)
        acceptedSearchQuery = query; acceptedSearchBibleSyntax = true
        searchRefreshTimer.stop(); localSearch(query, true)
        searchMatchIndex = searchMatches.findIndex(function(match) {
            return match.start === entry.start && match.end === entry.end
                && JSON.stringify(match.segments) === JSON.stringify(entry.segments)
        })
        if (searchMatchIndex < 0) searchMatchIndex = searchMatches.findIndex(function(match) { return match.start === entry.start && match.end === entry.end })
        searchMatchIdentity = selectionIdentity; verseMode = false; syncNote()
        passagePalette.navigated = true; passagePalette.close(); readerFocus()
        positionTimer.stop(); restoringPosition = false
        pulseDestination()
        Qt.callLater(function() { app.scrollSearchMatch(entry); app.savePosition() })
    }
    Timer { id: bibleSearchTimer; interval: 150; onTriggered: app.submitBibleSearch() }
    Timer { id: searchRefreshTimer; interval: 0; onTriggered: app.refreshAcceptedSearch() }
    readonly property var paletteDestination: {
        if (paletteTextMode) return { entry: paletteSearchCurrent || !paletteTextQuery.length ? paletteResults.model[paletteResults.currentIndex] : null, reference: "" }
        let query = referenceInput.text.trim()
        let entry = paletteList.model[paletteList.currentIndex]
        if (entry && entry.candidate) return { entry: entry, reference: entry.reference }
        if (entry && (paletteArrowUsed || !query || query.startsWith(">") || paletteHistory
                || (paletteBook > 0 && /^\d+$/.test(query))
                || (paletteBook === 0 && !/\d/.test(query)))) {
            return { entry: entry, reference: entry.chapter ? entry.title : "" }
        }
        // A book's grid takes "3:16" for that book's chapter and verse.
        return { entry: null, reference: paletteBook > 0 && /^[\d:\s–-]+$/.test(query) ? paletteBookName + " " + query : query }
    }
    readonly property var paletteResolution: {
        if (paletteTextMode) return { valid: false, reference: "", error: "" }
        // Relative references depend on the current book, even though the resolver is pure.
        let currentBook = bible.book
        let ready = bible.ready
        let destination = paletteDestination
        if (destination.entry && !destination.reference)
            return { valid: true, reference: destination.entry.book ? "Browse " + destination.entry.title : destination.entry.title }
        return bible.resolveReference(destination.reference)
    }
    // The desktop text scale sizes the reader text. The Text size preference
    // (bible.fontSize, default 18) also scales every other piece of UI text
    // and its controls proportionally, so `scale` is the product of both.
    // A new size (setTextSize) reaches the rest of the UI a frame after the
    // reader's text: that first frame lays out the text alone (the whole UI,
    // hidden dialogs too, takes some 30 ms more).
    readonly property real systemScale: desktop.textScale > 0 ? desktop.textScale : 1
    readonly property real readerScale: systemScale
    readonly property real fontScale: bible.fontSize > 0 ? bible.fontSize / 18 : 1
    property int heldTextSize: 0
    readonly property real scale: systemScale * (heldTextSize > 0 ? heldTextSize / 18 : fontScale)
    function setTextSize(size) {
        const previous = bible.fontSize, anchor = readingAnchor()
        if (!heldTextSize) heldTextSize = previous
        bible.setFontSize(size)
        if (bible.fontSize === previous) return
        // Laid out now, the text and its marks show at the new size in that
        // frame, the verse read where it was.
        settleReaderLayout()
        if (anchor) { holdReadingAnchor(anchor); setReaderY(reading.contentY) }
    }
    // afterAnimating is the last step before a frame's sync: the UI follows once that frame is synced.
    property bool textSizeSynced: false
    onAfterAnimating: if (heldTextSize && !textSizeSynced) { textSizeSynced = true; Qt.callLater(app.releaseTextSize) }
    function releaseTextSize() { heldTextSize = 0; textSizeSynced = false }
    readonly property bool hasSelection: bible.ready && bible.selectedStart > 0
    readonly property bool contextMenuOpen: contextMenu.visible
    readonly property bool modalOpen: dialogOpen || tagsUi.visibleModal
    // Everything modal: menus, cards, palettes, pickers, and dialogs.
    readonly property bool dialogOpen: contextMenu.visible || peekCard.visible || tagsUi.pickerVisible || verseTagMenu.visible || backupScope.visible || versionDialog.visible || passagePalette.visible || cleanDeskConfirmation.visible || clearHistoryConfirmation.visible || helpDialog.visible || settingsDialog.visible || aboutDialog.visible || importGuide.visible || catalogDetails.visible || errorDialog.visible || restoreConfirmation.visible || importDialog.visible || exportDialog.visible || backupDialog.visible || restoreDialog.visible || studyDialog.visible
    // One side panel at a time, in the Margin. Its opening key brings the
    // keyboard to it; another panel's key turns the Margin to that panel.
    readonly property string sidePanel: notesOpen ? "notes" : deskOpen ? "desk" : marksOpen ? "annotations"
        : relatedOpen ? "related" : commentaryOpen ? "commentary" : ""
    readonly property var panelActions: ["notes", "notesPanel", "annotations", "desk", "related", "commentary"]
    // With the keyboard in a side panel, these keys still act, over it:
    // palettes, dialogs, and reading toggles.
    readonly property var panelLeavingActions: ["books", "history", "bibleSearch", "commands", "help", "settings", "switchVersion",
        "about", "import", "removeVersion", "focus", "numbers", "headings", "wordsOfJesus", "chapterOutline",
        "marginNotes", "readingMode", "readingSpan", "cursorStyle", "defaultCursor", "defaultNumbers", "soundEffects", "reduceMotion"]
    readonly property bool panelSwitchKeys: sidePanel.length > 0 && bible.ready && !bible.busy && !dialogOpen
        && !findPromptOpen && !textInputActive()
    // Leaves the open side panel for another (the Margin stays open and
    // turns to it) or for none (target "": the Margin closes). Its drafts
    // save first (a note, the Desk page, a mark's note written in place);
    // when one cannot, the panel stays with its error.
    function leaveSidePanel(target) {
        const current = sidePanel
        if (current === target) return false
        if (!flushNote()) return false
        if (current === "annotations" && markEditKey.length && !finishMarkNote(false)) return false
        return target.length > 0 || closeNotes()
    }
    // The chapter outline, reached by tab, keeps its scroll keys.
    readonly property bool readerBase: bible.ready && !bible.busy && !modalOpen && !(marginOpen && marginKeys) && !findPromptOpen && !textInputActive()
        && !(chapterOutline && chapterOutline.activeFocus)
    // Character selection takes the reader's keys itself (charKey).
    readonly property bool readerKeys: readerBase && !charMode
    onReaderKeysChanged: { if (!readerKeys) clearCount() }
    // Notes docks beside the text where the window keeps a comfortable column
    // (and the reader's widest side insets) beside it: the reader and footer
    // make room. Narrower, it is a sheet over the reader's right side.
    // Neither dims or blocks the text.
    readonly property real readerComfortWidth: readerMeasure + verseGutter + 9 + Math.max(48, chapterNavReserve) + Math.max(48, marginRightInset)
    readonly property real notesMinWidth: Math.min(390 * scale, width - 40)
    readonly property real notesMaxWidth: 620 * scale
    readonly property bool notesDocked: width >= readerComfortWidth + notesMinWidth
    // Docked, it grows into the room the text does not need, up to
    // notesMaxWidth; margin notes step aside while it is open (marginSpace).
    readonly property real notesWidth: notesDocked
        ? Math.max(notesMinWidth, Math.min(notesMaxWidth, width - readerComfortWidth)) : notesMinWidth
    // The room docked Notes takes from the reader (dockMargin): the reader
    // lays out once at its new width and glides there from where it was
    // (glideFromDock, as soon as the column's new place is known); the footer
    // and the other chrome at the bottom follow chromeDock, which glides
    // alongside. Resizes jump.
    property real notesDock: 0
    property real chromeDock: 0
    // The column's x before a dock change whose new width is still to land.
    property real dockSlideFrom: NaN
    NumberAnimation { id: chromeGlide; target: app; property: "chromeDock"; duration: app.panelEnterMs; easing.type: Easing.OutCubic }
    function dockMargin() {
        const target = notesDocked && marginOpen ? notesWidth : 0
        if (target === notesDock) return
        const glide = (target > 0) !== (notesDock > 0) && !reduceMotion && readerInitialized && bible.ready
        dockSlideFrom = glide ? readerColumn.x : NaN
        notesDock = target
        chromeGlide.stop()
        if (glide) { chromeGlide.from = chromeDock; chromeGlide.to = target; chromeGlide.start() }
        else chromeDock = target
    }
    onMarginOpenChanged: dockMargin()
    onNotesDockedChanged: dockMargin()
    onNotesWidthChanged: dockMargin()
    onColumnTargetXChanged: if (!isNaN(dockSlideFrom)) glideFromDock()
    function glideFromDock() {
        marginSlide.stop()
        marginSlideOffset = dockSlideFrom - columnTargetX
        marginsAttached = marginSlideOffset !== 0
        if (marginsAttached) marginSlide.start()
    }
    function endDockGlide() { dockSlideFrom = NaN }
    // The window's width beside docked Notes: the footer's.
    readonly property real stageWidth: width - notesDock
    readonly property real readerLineHeight: readerMetrics.height * bible.lineHeight
    readonly property real observedLineHeight: bible.lineHeight
    // Passage text in panels follows the reader's line height proportionally:
    // 1.25 at the default 1.5, so the panels stay compact but track the setting.
    readonly property real panelLineHeight: bible.lineHeight > 0 ? bible.lineHeight / 1.5 * 1.25 : 1.25
    onObservedLineHeightChanged: {
        // Replacing the rich document invalidates Qt's selection offsets.
        // Clear the shared clipboard source in the same update as the paint;
        // a character selection is mapped onto the new layout instead.
        relayoutTextSelection()
        draggingText = false
        dragAnchorRow = -1
    }
    readonly property real floatingSafety: focusLayout ? 0 : Math.max(72 * systemScale, footerHeight + 2 * footerMargin)
    readonly property real verseGutter: 76 * readerScale
    // Each row's rail lanes (a chapter view's). Source rows, rather than
    // numeric verse labels, define chapter intervals. Union each kind's
    // continuous coverage: overlapping logical ranges already share one rail.
    // Allocate once per interval so later starts/ends never bend it.
    function packAnnotationLanes(sourceRows) {
        const rows = Array.from(sourceRows), kinds = ["tag", "note"]
        const intervals = [], lanes = rows.map(function() { return {} })
        kinds.forEach(function(kind, priority) {
            let interval = null
            rows.forEach(function(row, ordinal) {
                if (Array.from(row[kind + "Ranges"] || []).length) {
                    if (!interval) {
                        interval = { kind: kind, priority: priority, start: ordinal, end: ordinal }
                        intervals.push(interval)
                    }
                    interval.end = ordinal
                } else interval = null
            })
        })
        intervals.sort(function(a, b) { return a.start - b.start || a.priority - b.priority })
        const occupiedUntil = [-1, -1]
        intervals.forEach(function(interval) {
            const lane = occupiedUntil.findIndex(function(end) { return end < interval.start })
            occupiedUntil[lane] = interval.end
            for (let row = interval.start; row <= interval.end; ++row) lanes[row][interval.kind] = lane
        })
        return lanes
    }
    readonly property bool continuousReader: bible.readingMode === "block" || (bible.readingMode === "paragraph" && bible.hasParagraphs)
    onContinuousReaderChanged: if (readerInitialized) { clearPreparedViews(); showChapterRead(true) }
    property bool readerInitialized: false
    readonly property string observedReadingMode: bible.readingMode
    onObservedReadingModeChanged: {
        if (!readerInitialized) return
        clearTextSelection()
        readingModeRestoreTimer.restart()
    }
    readonly property bool observedFocusMode: bible.focusMode
    onObservedFocusModeChanged: {
        toastTimer.stop(); footerHoverRevealed = false; footerHideTimer.stop()
        applyFocusLayout()
        Qt.callLater(app.applyFocusMode)
    }
    function applyFocusMode() {
        if (observedFocusMode) {
            if (!closeNotes()) { bible.setFocusMode(false); return }
            tagsUi.closeForFocusMode()
            verseTagMenu.close()
            passagePalette.close(); helpDialog.close(); aboutDialog.close()
            if (!settingsDialog.visible) readerFocus()
        }
    }
    // Focus mode's layout (no headings, verse numbers, decoration cells,
    // margins, or room for the footer) follows bible.focusMode through
    // focusLayout, flipped in one step that settles the new layout before its
    // first frame: one rebuild; the reading position keeps its place on
    // screen, then (entering, with a selection) slides to the typewriter line;
    // the column glides between its margin and centred places while the
    // margins fade out with it, or fade in where they settle. Paint-only
    // effects (dimming, the quiet footer) follow bible.focusMode itself.
    property bool focusLayout: false // bible.focusMode on completion, then applyFocusLayout
    function applyFocusLayout() {
        const entering = bible.focusMode
        if (focusLayout === entering) return
        marginExit.stop(); marginEnter.stop()
        if (!readerInitialized || !bible.ready) {
            focusLayout = entering; marginsLeaving = false; marginFocusLevel = entering ? 0 : 1
            return
        }
        const motion = !reduceMotion
        const anchor = readingAnchor()
        const atTop = reading.contentY <= 1
        const fromX = readerColumn.x
        const titleFrom = chapterTitle.mapToItem(reading, 0, 0).y
        // The chapter buttons' centre, less the part the layout moves.
        const navFrom = chapterNavShift - floatingSafety / 2
        const marginsShown = marginFocusLevel > 0 && (marginSpace.notes.visible || outlineShown)
        // Entering, shown margins stay laid out (beside the reflowed text) while they fade.
        if (entering) { leavingSpace = marginSpace; marginsLeaving = motion && marginsShown; focusLayout = true }
        else { focusLayout = false; marginsLeaving = false }
        settleReaderLayout()
        if (anchor) holdReadingAnchor(anchor)
        // The chapter title stays where it was through the hold, then moves
        // only as the reader's slide below scrolls it.
        titleSettle.stop(); titleHold = 0
        if (motion) { titleHold = titleFrom - chapterTitle.mapToItem(reading, 0, 0).y; if (titleHold) titleSettle.start() }
        // Shown margins move with the column; hidden ones appear where they settle.
        marginsAttached = motion && marginsShown
        marginSlide.stop()
        marginSlideOffset = motion ? fromX - columnTargetX : 0
        if (marginSlideOffset !== 0) marginSlide.start()
        chapterNavGlide.stop()
        chapterNavShift = motion ? navFrom + floatingSafety / 2 : 0
        if (chapterNavShift !== 0) chapterNavGlide.start()
        if (entering && marginsLeaving) marginExit.start()
        else if (!entering && motion) marginEnter.start()
        else marginFocusLevel = entering ? 0 : 1
        // Then the typewriter line (entering), the chapter top for a reader
        // who was there, or back inside the content's ends.
        if (entering && hasSelection) placeVerse(bible.cursorVerse, false, !motion)
        else slideReader(atTop ? 0 : reading.contentY)
    }
    // The column laid out now, with the Columns in it, which its layout does
    // not reach: the chapter read's rows and the chapters shown beside.
    function layOutReader() {
        for (const repeater of [contextBeforeRepeater, contextAfterRepeater])
            for (let i = 0; i < repeater.count; ++i) {
                const item = repeater.itemAt(i) as ContextChapter
                if (item) item.layOut()
            }
        if (verseHost.item) { verseHost.item.settle(); verseHost.item.forceLayout() }
        readerColumn.forceLayout()
    }
    // A layout change applied now rather than on the timers' next turn: the
    // Paragraph/Block rebuild, the column's positions, the margins placed
    // (which the margin timer, restarted by the change, need not redo).
    function settleReaderLayout() {
        const block = blockLoader.item as BlockReader
        if (block) block.settle()
        for (const repeater of [contextBeforeRepeater, contextAfterRepeater]) {
            for (let i = 0; i < repeater.count; ++i) {
                const item = repeater.itemAt(i) as ContextChapter
                if (item) item.settle()
            }
        }
        layOutReader()
        updateMargins()
        marginTimer.stop()
    }
    // The verse holding the reading position, with its top's place in the
    // viewport: the cursor verse while it is on screen, else the first one
    // showing.
    function readingAnchor() {
        const top = reading.contentY, bottom = top + Math.max(1, reading.height - floatingSafety)
        let anchor = hasSelection && !bible.crossChapterSelection ? measureVerse(bible.cursorVerse) : null
        if (!anchor || anchor.bottom <= top || anchor.top >= bottom) {
            const extents = measureVerses()
            anchor = extents.find(function(e) { return e.bottom > top }) || extents[extents.length - 1] || null
        }
        return anchor ? { verse: anchor.number, offset: anchor.top - top } : null
    }
    // After a relayout, the anchor verse back at its place on screen, for a
    // moment even past the content's ends (the slide that follows clamps).
    function holdReadingAnchor(anchor) {
        const extent = measureVerse(anchor.verse)
        if (!extent) return
        readerSlide.stop()
        reading.contentY = extent.top - anchor.offset
    }
    readonly property real controlScale: Math.min(scale, 1.4)
    // Motion feedback is paint-only: opacity and translucent layers never change
    // layout, text, selection, copy output, or hit-testing. Reduce motion (shared
    // app-wide on `sounds`) collapses every duration to an instant change.
    // Motion needs both the app's Animations setting and Hyprland's.
    readonly property bool reduceMotion: sounds.reduceMotion || !desktop.animations
    readonly property int fadeMs: reduceMotion ? 0 : 100
    // Side panels: enter 125 ms over the full slide; exit 85 ms over a short one.
    readonly property int panelEnterMs: reduceMotion ? 0 : 125
    readonly property int panelExitMs: reduceMotion ? 0 : 85
    readonly property real panelExitPosition: reduceMotion ? 0 : 0.85
    readonly property real focusDimOpacity: 0.32
    // Focus mode keeps the selection, else the cursor verse, at full strength.
    readonly property int focusFirst: bible.selectedStart > 0 ? bible.selectedStart : bible.cursorVerse
    readonly property int focusLast: bible.selectedStart > 0 ? bible.selectedEnd : bible.cursorVerse
    // Display-only LRM at each line start: plain Text has no base-direction
    // setting, and a Hebrew-first line must stay an LTR paragraph.
    function leftToRightText(text) {
        return text ? String(text).split("\n").map(function(line) { return "\u200E" + line }).join("\n") : ""
    }
    function verseDimmed(number) { return bible.focusMode && (number < focusFirst || number > focusLast) }
    // 0 → 1 as focus mode is entered: the only dimming that fades. Which verses
    // are dimmed follows the cursor instantly.
    property real focusDimLevel: bible.focusMode ? 1 : 0
    Behavior on focusDimLevel { NumberAnimation { duration: app.fadeMs } }
    readonly property real focusDimmedOpacity: 1 - (1 - focusDimOpacity) * focusDimLevel
    property int pulseFirst: 0
    property int pulseLast: 0
    property real pulseLevel: 0
    property int flashFirst: 0
    property int flashLast: 0
    property real flashLevel: 0
    readonly property bool pulseActive: pulseAnimation.running
    readonly property bool flashActive: flashAnimation.running
    onReduceMotionChanged: if (reduceMotion) { pulseAnimation.stop(); flashAnimation.stop(); pulseLevel = 0; flashLevel = 0; settleMargins() }
    // Deferred so the pulse marks the final selection after navigation settles.
    function pulseDestination() { Qt.callLater(app.startPulse) }
    function startPulse() { pulseVerses(focusFirst, focusLast) }
    function pulseVerses(first, last) {
        if (reduceMotion || !bible.ready || first <= 0) return
        pulseFirst = first
        pulseLast = last
        pulseAnimation.restart()
    }
    // A counted step (5j, 10k) is a jump: the verse it lands on pulses, as
    // after 20gg (in Visual mode, only that verse, not the whole range).
    function pulseCursor() { Qt.callLater(function() { app.pulseVerses(bible.cursorVerse, bible.cursorVerse) }) }
    function flashVerses(first, last) {
        if (reduceMotion || first <= 0) return
        flashFirst = first
        flashLast = Math.max(first, last)
        flashAnimation.restart()
    }
    function flashChapter() {
        const rows = Array.from(bible.verses)
        if (rows.length) flashVerses(rows[0].number, rows[rows.length - 1].number)
    }
    function flashScope(scope) {
        if (scope && scope.book === bible.book && scope.chapter === bible.chapter && (scope.endBook || scope.book) === bible.book
                && (scope.endChapter || scope.chapter) === bible.chapter) flashVerses(scope.start, scope.end)
    }
    // Jump pulse and copy flash: a quick rise, a longer settle.
    readonly property int pulseInMs: 125
    readonly property int pulseOutMs: 295
    readonly property int flashInMs: 65
    readonly property int flashOutMs: 180
    SequentialAnimation {
        id: pulseAnimation
        NumberAnimation { target: app; property: "pulseLevel"; from: 0; to: 1; duration: app.pulseInMs; easing.type: Easing.OutQuad }
        NumberAnimation { target: app; property: "pulseLevel"; to: 0; duration: app.pulseOutMs; easing.type: Easing.InOutQuad }
    }
    SequentialAnimation {
        id: flashAnimation
        NumberAnimation { target: app; property: "flashLevel"; from: 0; to: 1; duration: app.flashInMs; easing.type: Easing.OutQuad }
        NumberAnimation { target: app; property: "flashLevel"; to: 0; duration: app.flashOutMs; easing.type: Easing.InQuad }
    }
    FontMetrics { id: readerMetrics; font.family: desktop.fontFamily; font.pixelSize: app.readerSize * app.readerScale }
    // Highlights: a highlighter pen in the theme's yellow (Omarchy color3,
    // else the accent), one light stroke per line under the lower half of
    // the letters: from the middle of the x-height to a little below the
    // baseline, never the full line, offset from the line's top (text sits
    // at the top of its line box).
    readonly property color highlightInk: desktop.color3 !== undefined && desktop.color3.valid ? desktop.color3 : desktop.accent
    readonly property real highlightAlpha: desktop.dark ? 0.26 : 0.28
    // The highlighters, in the theme's colors: yellow (the first), green, cyan, red.
    // A count before x picks one (2x), and x alone uses the one used last.
    readonly property var highlightInks: [highlightInk, desktop.color2, desktop.color6, desktop.color1]
    readonly property var highlightNames: ["yellow", "green", "cyan", "red"]
    function highlightInkFor(color) { return highlightInks[Math.max(1, Math.min(highlightInks.length, color || 1)) - 1] }
    readonly property var highlightBand: highlightBandFor(readerMetrics)
    function highlightBandFor(metrics) { return HandDrawn.highlightBand(metrics.ascent, metrics.descent, metrics.xHeight) }
    // The selection: the focused (cursor's) verse is tinted; the verses of a
    // range (several, or reaching into other chapters) are underlined with
    // dots, as is text selected by character, which no tint marks.
    readonly property bool cursorTinted: hasSelection && !charMode && !freeSelectedText.length
    // Visual mode underlines its range from the first verse, as character
    // selection marks its first character.
    readonly property bool rangeUnderlined: cursorTinted && (verseMode || bible.selectedStart !== bible.selectedEnd || bible.crossChapterSelection)
    // The focused character's tint, and a range's or a character
    // selection's wash under its dots: the full tint means "selected". The
    // verse the cursor is on alone has the soft one (cursorTint), or, by the
    // Cursor verse setting, a line under it or the full ink to itself.
    readonly property color focusTint: tint(desktop.accent, 0.22)
    readonly property color rangeTint: tint(desktop.accent, 0.2)
    readonly property color cursorTint: tint(desktop.accent, 0.11)
    readonly property string cursorStyle: bible.cursorStyle
    // Ink: every verse but the cursor's (or the selection's) steps back.
    readonly property bool inkCursor: cursorStyle === "ink" && cursorTinted && !bible.focusMode
    readonly property real inkDimOpacity: 0.6
    // Focus mode dims by distance: the verses next to the focus half as much.
    readonly property real focusNearOpacity: 0.62
    readonly property real focusNearDimmedOpacity: 1 - (1 - focusNearOpacity) * focusDimLevel
    function rowOpacity(number) {
        if (number >= focusFirst && number <= focusLast) return 1
        if (inkCursor) return inkDimOpacity
        return number === focusFirst - 1 || number === focusLast + 1 ? focusNearDimmedOpacity : focusDimmedOpacity
    }
    readonly property real underlineDot: HandDrawn.underlineDot(readerScale)
    readonly property real underlineTop: HandDrawn.underlineTop(readerMetrics.ascent, readerMetrics.descent, readerMetrics.xHeight, underlineDot)
    // The chapter read's verse numbers, changing only with its verses (not
    // its marks); its text shows in its chapter view (showChapterRead).
    property var verseRows: []
    property string verseRowsKey: ""
    // The chapter read's rows as its view holds them, as values: every read
    // of bible.verses converts each row again (a long chapter's take a while,
    // and leave the collector much to do).
    readonly property var chapterRows: continuousReader ? (blockLoader.item ? blockLoader.item.verses : [])
        : verseHost.item ? verseHost.item.verses : []
    // Its footnotes, in order, read from those rows (bible.footnotes is read
    // again whole for each note an Array.from takes from it).
    readonly property var chapterFootnotes: {
        const notes = []
        for (const row of chapterRows) for (const note of row.footnotes || []) notes.push(note)
        return notes
    }
    readonly property var noVerse: ({ number: 0, text: "", html: "", heading: "", footnotes: [], indents: [],
        highlightRanges: [], tagRanges: [], noteRanges: [], hasNote: false, hasTags: false })
    function syncVerseRows() {
        showChapterRead()
        const verses = chapterRows
        const key = [bible.textGeneration, bible.book, bible.chapter, verses.length,
            verses.length ? verses[0].number + "-" + verses[verses.length - 1].number : ""].join(":")
        if (key === verseRowsKey) return
        verseRowsKey = key
        verseRows = Array.from(verses).map(function(verse) { return verse.number })
    }
    // Chapter views: a chapter's text, laid out (Verse: a VerseView of its
    // rows; Paragraph and Block: a BlockReader). The chapter read's shows in
    // the reader (verseHost or blockLoader), and each chapter shown beside it
    // has its own (ContextChapter). A chapter shown beside that becomes the
    // one read (a step or a click into it) brings its view along, and the one
    // it leaves keeps its own beside: a crossing lays nothing out again.
    // Views belong to the window (viewShelf, where those between owners wait
    // for the turn to end, and those made ahead to be shown: out of the
    // window, text would wait to be laid out until shown), and every view of
    // a layout is as wide, wherever it shows.
    Component { id: verseViewComponent; VerseView {} }
    Component {
        id: blockViewComponent
        BlockReader { controller: app; backend: bible; theme: desktop; viewport: reading; mode: bible.readingMode; width: app.blockViewWidth }
    }
    Item { id: viewShelf; visible: false; Repeater { id: noVerseRows; model: 0 } }
    readonly property real blockViewWidth: readerColumn.width - verseGutter - 9
    property var shelvedViews: ({})
    function chapterViewKey(book, chapter) {
        return [bible.versionId, bible.textGeneration, continuousReader ? "flow" : "verse", book, chapter].join(":")
    }
    // The chapter read's rows, as shown (Verse) or laid out (Paragraph and Block).
    readonly property Repeater verseRepeater: verseHost.item ? verseHost.item.repeater : noVerseRows
    // Its rows are verse indexes [rowsFirst, rowsEnd) (a long chapter jumped
    // into makes them over a few turns); rowItem(i): verse index i's, if made.
    readonly property int rowsFirst: verseHost.item ? verseHost.item.firstRow : 0
    readonly property int rowsEnd: rowsFirst + verseRepeater.count
    // A chapter longer than this (verses) gets its rows a window at a time,
    // as does any the layout switches to (switching) with a verse read, and
    // any read after one (rather than unmaking its many rows).
    readonly property int windowRows: 40
    function rowItem(i) { return verseHost.item ? verseHost.item.rowAt(i) : null }
    function showChapterRead(switching) {
        const host = continuousReader ? blockLoader : verseHost, other = continuousReader ? verseHost : blockLoader
        if (other.item) { retireView(other.item); other.item = null }
        const key = chapterViewKey(bible.book, bible.chapter)
        let view = host.item, made = false
        if (!view || view.viewKey !== key) {
            const kept = takeChapterView(key)
            if (kept) {
                // Beside it in the whole book (a chapter shown beside takes it); else made, for a step back.
                if (view && spanning) shelveChapterView(view)
                else if (view) { leftViewKey = view.viewKey; keepPrepared(view) }
                view = kept
            } else if (!view || (!continuousReader && (bible.verses.length > windowRows || view.building || view.repeater.count > windowRows))) {
                // A long chapter (or one left before its rows were all made,
                // or a long one left) gets a view of its own, its rows made
                // about the verse read first (VerseView's window); the one
                // left stays made, for a jump back.
                const long = !!view && !continuousReader && view.repeater.count > windowRows
                if (view && spanning) shelveChapterView(view)
                else if (view) { leftViewKey = view.viewKey; keepPrepared(view) }
                // Made with a copy of the rows (see below), its window starting at the verse read.
                const verses = JSON.parse(bible.versesJson())
                const windowed = !continuousReader && (verses.length > windowRows || (switching && hasSelection) || long)
                view = newChapterView(windowed ? { windowTarget: Math.max(0, verses.findIndex(function(verse) { return verse.number === bible.cursorVerse })) } : {}, verses)
                made = true
                if (!continuousReader) {
                    const fresh = view
                    fresh.built.connect(function() { if (verseHost.item === fresh) app.savePosition() })
                }
            }
            placeChapterView(view, host, null)
            host.item = view
            neighbourTimer.restart()
        }
        // A view of this chapter (shown beside or made until now) has an equal
        // copy, but for marks. Copies (versesJson), as bible.verses is a live
        // reference, which kept rows would read again later (another
        // chapter's), and which converts a value at a time.
        if (!made) {
            const rows = JSON.parse(bible.versesJson())
            if (view.viewKey !== key || marksKey(rows) !== marksKey(view.verses)) view.verses = rows
        }
        view.viewKey = key
        view.book = bible.book; view.chapterNumber = bible.chapter
    }
    // `verses`: its chapter's rows, kept as that very list (createObject
    // copies one given it, and rows holding an equal copy read the chapter's
    // own all again where placeChapterView binds them); a flowing view is
    // made with none, to build them rather than the chapter read's.
    function newChapterView(properties, verses) {
        const flowing = continuousReader
        const view = (flowing ? blockViewComponent : verseViewComponent).createObject(viewShelf,
            flowing && verses ? Object.assign({ verses: [] }, properties) : properties)
        if (verses) view.verses = verses
        if (flowing)
            view.layoutRefreshed.connect(function() { if (blockLoader.item === view) { app.scheduleMargins(); app.placeSelectionBar() } })
        return view
    }
    // Shows `view` in `host`: beside, for `chapter` (a ContextChapter), else as the chapter read's.
    function placeChapterView(view, host, chapter) {
        if (!continuousReader) view.thaw()
        view.parent = host
        view.beside = !!chapter
        view.namePrefix = chapter ? chapter.namePrefix : ""
        view.objectName = chapter ? "" : continuousReader ? "blockReader" : "verseView"
        if (!continuousReader) view.title = chapter ? chapter.title : ""
        if (chapter) {
            view.verses = Qt.binding(function() { return chapter.rows })
            view.selectedFirst = Qt.binding(function() { return chapter.first })
            view.selectedLast = Qt.binding(function() { return chapter.last })
        } else {
            // Given (showChapterRead), not bound to the chapter beside it leaves.
            view.verses = view.verses
            // Character selection leaves the Verse layout's numbers selected.
            const flow = continuousReader
            view.selectedFirst = Qt.binding(function() { return flow && app.charMode ? 0 : bible.selectedStart })
            view.selectedLast = Qt.binding(function() { return bible.selectedEnd })
        }
    }
    function takeChapterView(key) {
        const shelved = shelvedViews[key]
        if (shelved) { delete shelvedViews[key]; return shelved }
        const prepared = takePreparedView(key)
        if (prepared) return prepared
        for (const repeater of [contextBeforeRepeater, contextAfterRepeater])
            for (let i = 0; i < repeater.count; ++i) {
                const chapter = repeater.itemAt(i) as ContextChapter
                if (chapter && chapter.view && chapter.view.viewKey === key) return chapter.takeView()
            }
        return null
    }
    function shelveChapterView(view) {
        const old = shelvedViews[view.viewKey]
        if (old && old !== view) retireView(old)
        view.parent = viewShelf
        shelvedViews[view.viewKey] = view
        Qt.callLater(app.clearViewShelf)
    }
    // Views no chapter took by the end of the turn go.
    function clearViewShelf() {
        for (const key in shelvedViews) retireView(shelvedViews[key])
        shelvedViews = ({})
    }
    // Views no longer wanted go one a frame, after the frame showing what
    // took their place, a Verse view's rows a few a frame first (a long
    // chapter's take some 20 ms to destroy: dismantle), named apart and
    // rebuilding nothing meanwhile.
    property var retiredViews: []
    property bool retiring: false
    function retireView(view) {
        if (view.destroying !== undefined) view.destroying = true
        else { view.freeze(); view.title = "" }
        view.parent = viewShelf
        view.namePrefix = "retired:"
        view.objectName = ""
        retiredViews.push(view)
        retiring = true
    }
    Connections {
        target: app
        enabled: app.retiring
        function onFrameSwapped() {
            const view = app.retiredViews[0]
            if (view && view.dismantle && !view.dismantle()) { app.update(); return }
            app.retiredViews.shift()
            if (view) view.destroy()
            app.retiring = app.retiredViews.length > 0
            if (app.retiring) app.update()
        }
    }
    // The rows a chapter about to be shown beside already has: its shelved
    // view's (the chapter read's until now), or its prepared one's.
    function shelvedRows(book, chapter) {
        const key = chapterViewKey(book, chapter)
        const view = shelvedViews[key] || preparedViews[key]
        return view ? view.verses : null
    }
    // A chapter shown beside takes its view: its chapter's shelved or
    // prepared one, else a new one.
    function adoptChapterView(chapter, host) {
        const key = chapterViewKey(chapter.book, chapter.chapterNumber)
        let view = shelvedViews[key]
        // (The chapter read's until now, all of its rows made: none come beside it later.)
        if (view) { delete shelvedViews[key]; view.finish() }
        else view = takePreparedView(key)
        if (!view) view = newChapterView({ beside: true, namePrefix: chapter.namePrefix, book: chapter.book, chapterNumber: chapter.chapterNumber,
            selectedFirst: chapter.first, selectedLast: chapter.last }, chapter.rows)
        view.viewKey = key
        placeChapterView(view, host, chapter)
        return view
    }
    // The Verse layout's chapter view (see chapter views): a row per verse,
    // as the chapter read's (its selection, search, motion, and character
    // selection) or a chapter's shown beside it (beside: its selected verses,
    // a click selecting there). Rows read their verse in place, so marks
    // update a row rather than making it again, and a longer chapter makes
    // only the rows it adds.
    component VerseView: Column {
        id: view
        property bool beside: false
        // Names its items apart from the chapter read's ("context:John 3:"); beside, its chapter's title.
        property string namePrefix: ""
        property string title: ""
        property string viewKey: ""
        property var verses: []
        property int book: 0
        property int chapterNumber: 0
        property int selectedFirst: 0
        property int selectedLast: 0
        readonly property alias repeater: rowRepeater
        // Each row's rail lanes (packAnnotationLanes).
        readonly property var lanes: app.packAnnotationLanes(verses)
        // What its rows are laid out with, the reader's while it shows: one
        // waiting (made ahead, or left) keeps those it was made with
        // (freeze), so a change of text size, spacing, width, or focus mode's
        // layout lays out no waiting view (they go, to be made again:
        // Main.viewLayoutKey).
        property real bodySize: app.readerBodySize
        property real lineHeight: bible.lineHeight
        property bool focused: app.focusLayout
        width: readerColumn.width
        function freeze() { bodySize = bodySize; lineHeight = lineHeight; focused = focused; width = width }
        function thaw() {
            bodySize = Qt.binding(function() { return app.readerBodySize })
            lineHeight = Qt.binding(function() { return bible.lineHeight })
            focused = Qt.binding(function() { return app.focusLayout })
            width = Qt.binding(function() { return readerColumn.width })
        }
        // A row is laid out at those it was made with (rowEntry) until it is
        // given the view's new ones (relaySome): the rows showing before the
        // next frame, the others a few each frame after, outward from them,
        // what shows staying in place (a long chapter's rows all at once
        // took some 200 ms).
        function rowEntry(i) { return { row: i, textSize: bodySize, textSpacing: lineHeight, textWidth: width, textFocus: focused } }
        onBodySizeChanged: if (!relayTimer.running) relayTimer.start()
        onLineHeightChanged: if (!relayTimer.running) relayTimer.start()
        onFocusedChanged: if (!relayTimer.running) relayTimer.start()
        onWidthChanged: if (!relayTimer.running) relayTimer.start()
        Timer { id: relayTimer; interval: 0; onTriggered: view.relaySome() }
        property bool relaying: false
        Connections { target: app; enabled: view.relaying; function onFrameSwapped() { view.relaySome() } }
        // The rows showing given the view's values now (Main settles it before measuring).
        function settle() { if (relayTimer.running) { relayTimer.stop(); relaySome() } }
        function relaySome() {
            relaying = false
            const count = rowModel.count
            if (!count) return
            const started = Date.now(), values = { textSize: bodySize, textSpacing: lineHeight, textWidth: width, textFocus: focused }
            let changed = false
            const relay = function(i) {
                const entry = rowModel.get(i)
                if (entry.textSize === values.textSize && entry.textSpacing === values.textSpacing && entry.textWidth === values.textWidth
                    && entry.textFocus === values.textFocus) return
                rowModel.set(i, values)
                changed = true
            }
            // The rows showing, a quarter screen about them too, and the one
            // kept in place: the cursor verse's, else the first showing (or,
            // the view all above them, its end), as Main.readingAnchor.
            const top = view.mapToItem(reading.contentItem, 0, 0).y
            const from = reading.contentY - reading.height / 4, to = reading.contentY + 1.25 * reading.height
            const cursor = !beside && app.hasSelection ? bible.cursorVerse : 0
            let first = count, last = -1, anchor = null
            for (let i = 0; i < count; ++i) {
                const row = rowRepeater.itemAt(i)
                if (!row || top + row.y + row.height < from) continue
                if (top + row.y > to) break
                if (first === count) first = i
                last = i
                const showing = top + row.y + row.height > reading.contentY && top + row.y < reading.contentY + reading.height
                if (showing && (!anchor || (verses[firstRow + i] || {}).number === cursor)) anchor = { row: row, y: top + row.y }
            }
            if (!anchor && top + view.height <= reading.contentY) anchor = { row: null, y: top + view.height }
            for (let i = first; i <= last; ++i) relay(i)
            let below = last + 1, above = Math.min(first, count) - 1
            while ((below < count || above >= 0) && Date.now() - started < 8) {
                if (below < count) relay(below++)
                if (above >= 0) relay(above--)
            }
            if (changed && anchor) {
                app.layOutReader()
                const after = view.mapToItem(reading.contentItem, 0, 0).y + (anchor.row ? anchor.row.y : view.height)
                // (What shows stays put: no scroll for Follow to send.)
                app.growingRows = true
                app.shiftReader(after - anchor.y)
                app.growingRows = false
            }
            if (below < count || above >= 0) { relaying = true; app.update() }
        }
        onVersesChanged: syncRows()
        Component.onCompleted: syncRows()
        // Prepared ahead (prepareChapterView): its rows are made a few a
        // turn, each turn within a few milliseconds, one after each frame
        // (nextTurn: a turn queued for when the event loop is free can run
        // ahead of a key's frame, holding it back); built once all are.
        property bool incremental: false
        property bool turning: false
        Connections {
            target: app
            enabled: view.turning
            function onFrameSwapped() { view.turning = false; if (view.incremental) view.buildSome(); else view.growSome() }
        }
        function nextTurn() { turning = true; app.update() }
        readonly property bool building: rowModel.count < verses.length
        signal built()
        // Its rows are those of verses [firstRow, firstRow + rowModel.count).
        // A long chapter jumped into (windowTarget: a verse index) first has
        // only those about that verse that fill the reader, then the rest a
        // few a turn, below, then above (growSome), the reader kept in place.
        property int firstRow: 0
        property int windowTarget: -1
        // The row of verse index `i`, when made.
        function rowAt(i) { return i >= firstRow && i < firstRow + rowRepeater.count ? rowRepeater.itemAt(i - firstRow) as VerseItem : null }
        function syncRows() {
            const count = verses.length
            if (firstRow > 0 && firstRow >= count) { rowModel.clear(); firstRow = 0 }
            if (firstRow + rowModel.count > count) rowModel.remove(count - firstRow, firstRow + rowModel.count - count)
            // (Counted here: `building` may not have followed new verses yet.)
            if (incremental) { if (rowModel.count < count) nextTurn(); else built() }
            else if (windowTarget >= 0 && !rowModel.count && count) { makeWindow(Math.min(windowTarget, count - 1)); nextTurn() }
            else if (firstRow > 0) nextTurn()
            else appendRows()
        }
        function buildSome() {
            if (!incremental || !building) return
            const started = Date.now()
            while (building && Date.now() - started < 6) rowModel.append(rowEntry(rowModel.count))
            if (building) nextTurn()
            else built()
        }
        // Rows from `target` down to fill the reader, and above it for the
        // room a jump leaves there (its margin; focus mode's 40%).
        function makeWindow(target) {
            firstRow = target
            let below = 0, above = 0
            for (let i = target; i < verses.length && below < reading.height; ++i) {
                rowModel.append(rowEntry(i))
                below += rowRepeater.itemAt(rowModel.count - 1).height
            }
            while (firstRow > 0 && above < (app.focusLayout ? 0.45 : 0.15) * reading.height) {
                rowModel.insert(0, rowEntry(firstRow - 1))
                firstRow -= 1
                above += rowRepeater.itemAt(0).height
            }
        }
        function growSome() {
            if (incremental || !building) return
            const started = Date.now()
            while (firstRow + rowModel.count < verses.length && Date.now() - started < 6) rowModel.append(rowEntry(firstRow + rowModel.count))
            const left = 6 - (Date.now() - started)
            if (left > 0) makeAbove(left)
            // The margins place notes by the rows made.
            if (verseHost.item === view) app.scheduleMargins()
            if (building) nextTurn()
            else built()
        }
        // Rows above those made, for `ms` (negative: to row `to`): shown,
        // the reader keeps what it shows where it is.
        function makeAbove(ms, to) {
            const stop = to || 0
            if (firstRow <= stop) return
            const started = Date.now(), shown = verseHost.item === view, anchor = rowRepeater.itemAt(0) as VerseItem
            if (shown) app.layOutReader()
            const before = anchor ? anchor.y : 0
            // (What shows stays put: no scroll for Follow to send.)
            app.growingRows = true
            while (firstRow > stop && (ms < 0 || Date.now() - started < ms)) { rowModel.insert(0, rowEntry(firstRow - 1)); firstRow -= 1 }
            if (shown && anchor) { app.layOutReader(); app.shiftReader(anchor.y - before) }
            app.growingRows = false
        }
        // Rows up to verse index `i` now (those still to come keep coming).
        function makeTo(i) {
            if (i < 0 || i >= verses.length) return
            while (firstRow + rowModel.count <= i) rowModel.append(rowEntry(firstRow + rowModel.count))
            makeAbove(-1, i)
        }
        function appendRows() {
            const added = []
            for (let i = firstRow + rowModel.count; i < verses.length; ++i) added.push(rowEntry(i))
            if (added.length) rowModel.append(added)
        }
        // Shown before it was done, or wanted whole: the rest now; made at once from then on.
        function finish() { incremental = false; appendRows(); makeAbove(-1) }
        // No longer wanted (retireView): its rows unmade, for a few ms a call; whether none are left.
        function dismantle() {
            turning = false
            const started = Date.now()
            while (rowModel.count && Date.now() - started < 4) rowModel.remove(rowModel.count - 1)
            return rowModel.count === 0
        }
        // Where each verse's text is: {number, top, bottom}, in this view
        // as laid out (Main settles it first where that matters).
        function verseExtents() {
            const out = []
            // (Rows the verses just left go once syncRows runs.)
            for (let i = firstRow; i < Math.min(firstRow + rowRepeater.count, view.verses.length); ++i) {
                const row = rowAt(i)
                if (row) out.push({ number: view.verses[i].number, top: row.y + row.textOffset, bottom: row.y + row.textOffset + row.textHeight })
            }
            return out
        }
        ListModel { id: rowModel }
        Repeater {
            id: rowRepeater
            model: rowModel
            delegate: VerseItem {
                id: verseRow
                // Its verse's index in `verses` (not its place among the rows made).
                required property int row
                // The text size, line height, width, and focus mode's layout it is laid out at (relaySome).
                required property real textSize
                required property real textSpacing
                required property real textWidth
                required property bool textFocus
                // Read in place: a change to marks updates the row rather than making it again.
                // (A row of a longer chapter reads nothing for the moment before it goes.)
                readonly property var modelData: view.verses[row] || app.noVerse
                readonly property bool selected: modelData.number >= view.selectedFirst && modelData.number <= view.selectedLast && view.selectedFirst > 0
                objectName: view.beside ? "contextVerse:" + view.title + ":" + modelData.number : ""
                readonly property bool textSelected: verseBody.selectionStart !== verseBody.selectionEnd
                readonly property bool inRange: selected && app.rangeUnderlined
                readonly property bool underlined: textSelected || inRange
                // The verse the cursor is on, in the chapter read.
                readonly property bool cursorRow: selected && !view.beside && modelData.number === bible.cursorVerse && app.cursorTinted
                // All of its line boxes (row coordinates), for the Underline cursor.
                readonly property var cursorLines: {
                    if (!cursorRow || app.cursorStyle !== "underline") return []
                    const watch = [verseBody.width, verseBody.height, verseBody.y, bodyHtml]
                    const length = String(modelData.text || "").length
                    if (!watch || length <= 0) return []
                    return Array.from(verseSearch.lineRects(0, length)).map(function(r) {
                        return { x: verseBody.x + r.x, y: verseBody.y + r.y, width: r.width, height: r.height }
                    })
                }
                // Its marked line boxes (row coordinates): the text selected by
                // character, else all of its text.
                readonly property var markLines: {
                    if (!underlined) return []
                    const watch = [verseBody.width, verseBody.height, verseBody.y, bodyHtml]
                    let start = 0, end = String(modelData.text || "").length
                    if (textSelected) {
                        start = verseSearch.sourceAt(verseBody.selectionStart, true)
                        end = verseSearch.sourceAt(verseBody.selectionEnd, false)
                    }
                    if (!watch || start < 0 || end <= start) return []
                    return Array.from(verseSearch.lineRects(start, end - start)).map(function(r) {
                        return { x: verseBody.x + r.x, y: verseBody.y + r.y, width: r.width, height: r.height }
                    })
                }
                // Character selection's focused character, when it is in this
                // verse: its box (body coordinates), tinted as a focused verse.
                readonly property var cursorBox: {
                    const cursor = app.charMode && !view.beside ? app.charCursor : null
                    if (!cursor || cursor.verse !== modelData.number) return null
                    const watch = [verseBody.width, verseBody.height, bodyHtml]
                    const rects = !watch ? [] : Array.from(verseSearch.lineRects(cursor.offset, app.charLength(cursor)))
                    return rects.length ? rects[0] : null
                }
                readonly property real gutter: app.verseGutter
                // What a change of marks leaves alone, as values (a string or a
                // number changes only when its value does): the text and the
                // number (VerseHighlights and FootnoteMarks keep their lists so).
                readonly property int verseNumber: modelData.number || 0
                readonly property string bodyHtml: '<div style="line-height:' + (textSpacing * 100) + '%">'
                    + (app.footnoteHtml(app.verseHtml(modelData.html), modelData.footnotes, textSize, textFocus) || String(modelData.text || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\n/g, "<br>")) + '</div>'
                body: verseBody
                searchOverlay: verseSearch
                textOffset: verseHeading.height
                textHeight: verseBody.height
                width: textWidth
                height: verseHeading.height + verseBody.height + 7 * app.readerScale
                // Focus-mode dimming: paint-only, so layout and hit-testing are unchanged.
                readonly property bool dimmed: view.beside ? bible.focusMode && !selected : app.verseDimmed(modelData.number)
                // Outside focus mode (dimmed opacity 1) it reads no selection,
                // so a verse step does not reevaluate it on every row. Beside,
                // the verses selected there are the focus.
                opacity: app.focusDimmedOpacity === 1 && !app.inkCursor ? 1 : view.beside ? (selected || !bible.focusMode ? 1 : app.focusDimmedOpacity)
                    : app.rowOpacity(modelData.number)
                // Beside: a click selects there, its chapter becoming the one read
                // (Main.besideClick); rails and footnote marks lie above it.
                MouseArea {
                    z: 1
                    anchors.fill: parent
                    enabled: view.beside
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onClicked: function(mouse) {
                        const p = mapToItem(null, mouse.x, mouse.y)
                        app.besideClick(view.book, view.chapterNumber, verseRow.modelData.number, mouse.button, mouse.modifiers, p.x, p.y)
                    }
                }
                Item {
                    id: verseHeading
                    objectName: view.namePrefix + "verseHeading" + verseRow.modelData.number
                    readonly property bool hasHeading: bible.showHeadings && !verseRow.textFocus && (verseRow.modelData.heading || "").length > 0
                    width: parent.width - verseRow.gutter - 6
                    x: verseRow.gutter
                    // Measure text at a fixed width, independent of effective
                    // visibility. First import creates rows inside a hidden
                    // reader; Label height/implicitHeight/padding feedback
                    // otherwise re-enters when that ancestor becomes visible.
                    height: hasHeading && headingText.item ? headingText.item.implicitHeight + headingText.item.y + TypeScale.size(verseRow.textSize, TypeScale.headingBelow) : 0
                    visible: hasHeading
                    // Made only for a row with a heading (most have none, and
                    // a chapter's rows are made at once).
                    Loader {
                        id: headingText
                        active: verseHeading.hasHeading
                        sourceComponent: Text {
                            objectName: view.namePrefix + "headingText" + verseRow.modelData.number
                            width: verseHeading.width
                            // Under the chapter title, its own space suffices,
                            // as in the other layouts (a document's first block
                            // takes no top margin).
                            y: verseRow.row === 0 ? 0 : TypeScale.size(verseRow.textSize, TypeScale.headingAbove)
                            // An LRM keeps a Hebrew-first heading ("א Aleph")
                            // in an LTR paragraph; display only.
                            text: app.leftToRightText(verseRow.modelData.heading)
                            horizontalAlignment: Text.AlignLeft
                            textFormat: Text.PlainText
                            font.family: desktop.fontFamily
                            font.pixelSize: TypeScale.size(verseRow.textSize, TypeScale.heading)
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 0.12 * TypeScale.size(verseRow.textSize, TypeScale.heading)
                            wrapMode: Text.Wrap
                            color: desktop.muted
                        }
                    }
                }
                // Tag and note rails, made only for rows they mark (most rows
                // have none, and a chapter's rows are made at once).
                Loader {
                    z: 2
                    active: Array.from(verseRow.modelData.tagRanges || []).length > 0
                    sourceComponent: RangeMarker {
                        objectName: view.namePrefix + "verseTagMarker" + verseRow.modelData.number
                        lanes: view.lanes
                        kind: "tag"; number: verseRow.modelData.number; rowIndex: verseRow.row
                        ranges: Array.from(verseRow.modelData.tagRanges || [])
                        headingHeight: verseHeading.height; bodyHeight: verseBody.height
                        height: verseRow.height
                    }
                }
                Loader {
                    z: 2
                    active: Array.from(verseRow.modelData.noteRanges || []).length > 0
                    sourceComponent: RangeMarker {
                        objectName: view.namePrefix + "verseNoteMarker" + verseRow.modelData.number
                        lanes: view.lanes
                        kind: "note"; number: verseRow.modelData.number; rowIndex: verseRow.row
                        ranges: Array.from(verseRow.modelData.noteRanges || [])
                        headingHeight: verseHeading.height; bodyHeight: verseBody.height
                        height: verseRow.height
                        visible: ranges.length > 0 && !bible.focusMode && app.inlineNoteMarks
                    }
                }
                // The marks below are made only where and while they show:
                // most rows have none, and a long chapter's rows are many
                // (each made costs a row's making several times over).
                Loader {
                    active: !bible.focusMode && HandDrawn.tintCount(verseRow.modelData) > 0
                    sourceComponent: VerseTint {
                        objectName: view.namePrefix + "annotationTint" + verseRow.modelData.number
                        row: verseRow.modelData
                        previous: verseRow.row > 0 ? view.verses[verseRow.row - 1] : null
                        next: view.verses[verseRow.row + 1] || null
                        headingHeight: verseHeading.height
                        bodyHeight: verseBody.height
                        versionId: bible.versionId
                        focusMode: bible.focusMode
                        x: verseRow.gutter - 9 * app.readerScale
                        width: verseRow.width - x
                        height: verseRow.height
                    }
                }
                Loader {
                    active: !view.beside && app.pulseActive && verseRow.verseNumber >= app.pulseFirst && verseRow.verseNumber <= app.pulseLast
                    sourceComponent: Rectangle {
                        objectName: view.namePrefix + "jumpPulse" + verseRow.modelData.number
                        x: verseRow.gutter - 9 * app.readerScale
                        y: verseHeading.height
                        width: verseRow.width - x
                        height: verseBody.height + 3
                        color: desktop.accent
                        opacity: 0.24 * app.pulseLevel
                        visible: opacity > 0
                    }
                }
                Loader {
                    active: !view.beside && app.flashActive && verseRow.verseNumber >= app.flashFirst && verseRow.verseNumber <= app.flashLast
                    sourceComponent: Rectangle {
                        objectName: view.namePrefix + "copyFlash" + verseRow.modelData.number
                        x: verseRow.gutter - 9 * app.readerScale
                        y: verseHeading.height
                        width: verseRow.width - x
                        height: verseBody.height + 3
                        color: desktop.accent
                        opacity: 0.3 * app.flashLevel
                        visible: opacity > 0
                    }
                }
                Loader {
                    active: Array.from(verseRow.modelData.highlightRanges || []).length > 0
                    sourceComponent: VerseHighlights {
                        namePrefix: view.namePrefix
                        row: verseRow.modelData
                        versionId: bible.versionId
                        gutter: verseRow.gutter
                        rowWidth: verseRow.width
                        rowHeight: verseRow.height
                        headingHeight: verseHeading.height
                        body: verseBody
                        lines: verseRow.searchOverlay
                    }
                }
                // A range's faint wash: a selected row after the first joins
                // the row above, as the range is one (no verse row is read here:
                // every row reevaluates this on each verse step).
                Loader {
                    active: verseRow.inRange
                    sourceComponent: Rectangle {
                        objectName: view.namePrefix + "selectionRange" + verseRow.modelData.number
                        x: verseRow.gutter - 9 * app.readerScale
                        y: verseRow.modelData.number > view.selectedFirst ? 0 : verseHeading.height
                        width: verseRow.width - x
                        height: (verseRow.modelData.number < view.selectedLast ? verseRow.height : verseHeading.height + verseBody.height + 3) - y
                        color: app.rangeTint
                    }
                }
                // The cursor verse's soft tint (Focus mode has none: the ink
                // there says it); beside, none.
                Loader {
                    active: verseRow.cursorRow && app.cursorStyle === "tint" && !bible.focusMode
                    sourceComponent: Rectangle {
                        objectName: view.namePrefix + "selectionSegment" + verseRow.modelData.number
                        x: verseRow.gutter - 9 * app.readerScale
                        y: verseHeading.height
                        width: verseRow.width - x
                        height: verseBody.height + 3
                        color: app.cursorTint
                    }
                }
                // Or a line under each of its lines.
                Loader {
                    active: verseRow.cursorRow && app.cursorStyle === "underline" && !bible.focusMode
                    sourceComponent: Item {
                        objectName: view.namePrefix + "cursorUnderline" + verseRow.modelData.number
                        readonly property int count: lines.count
                        Repeater {
                            id: lines
                            model: verseRow.cursorLines
                            delegate: Rectangle {
                                required property var modelData
                                x: Math.round(modelData.x); y: Math.round(modelData.y + app.underlineTop)
                                width: Math.round(modelData.width); height: Math.max(1, Math.round(app.readerScale))
                                color: desktop.accent
                            }
                        }
                    }
                }
                // A range's verses, or text selected by character (washed line
                // by line, a range having its band): dotted underlines.
                Loader {
                    active: verseRow.underlined
                    sourceComponent: SelectionMarks {
                        objectName: view.namePrefix + "selectionUnderline" + verseRow.modelData.number
                        lines: verseRow.markLines
                        fill: verseRow.textSelected ? app.rangeTint : "transparent"
                    }
                }
                Loader {
                    active: !!verseRow.cursorBox
                    sourceComponent: Rectangle {
                        objectName: view.namePrefix + "charCursorTint" + verseRow.modelData.number
                        x: verseBody.x + (verseRow.cursorBox ? verseRow.cursorBox.x : 0)
                        y: verseBody.y + (verseRow.cursorBox ? verseRow.cursorBox.y : 0)
                        width: verseRow.cursorBox ? verseRow.cursorBox.width : 0
                        height: verseRow.cursorBox ? verseRow.cursorBox.height : 0
                        color: app.focusTint
                    }
                }
                Item {
                    id: verseNumber
                    objectName: view.namePrefix + "verseNumber" + verseRow.modelData.number
                    x: 54 * app.readerScale
                    width: 17 * app.readerScale
                    y: verseHeading.height
                    height: Math.max(32, verseBody.height)
                    Accessible.role: Accessible.Button
                    Accessible.name: "Verse " + verseRow.modelData.number + (verseRow.modelData.hasNote ? ", has note" : "") + (verseRow.modelData.hasTags ? ", tagged" : "")
                    Accessible.onPressAction: view.beside ? app.selectContextVerse(view.book, view.chapterNumber, verseRow.modelData.number, false)
                        : app.selectVerse(verseRow.modelData.number, false)
                    Label {
                        id: numberLabel
                        objectName: view.namePrefix + "verseNumberLabel" + verseRow.modelData.number
                        // Focus mode shows the cursor verse's alone (its place is the gutter's: no word moves).
                        visible: bible.showVerseNumbers && (!bible.focusMode || verseRow.cursorRow)
                        anchors.top: parent.top
                        anchors.topMargin: Math.max(0, readerMetrics.ascent + readerMetrics.tightBoundingRect("H").y
                            - numberMetrics.ascent - numberMetrics.tightBoundingRect("0").y)
                        anchors.right: parent.right
                        anchors.rightMargin: 8 * app.readerScale
                        // Three-digit labels must also fit between the
                        // packed annotation lane (glyph ends at 50) and
                        // the 8px clearance before the highlight accent.
                        width: 12 * app.readerScale
                        horizontalAlignment: Text.AlignRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 1
                        text: verseRow.modelData.number
                        font.pixelSize: TypeScale.size(verseRow.textSize, TypeScale.number)
                        font.weight: verseRow.selected ? Font.Bold : Font.Normal
                        color: verseRow.selected ? desktop.accent : desktop.muted
                        FontMetrics { id: numberMetrics; font: numberLabel.font }
                    }
                    MouseArea {
                        id: numberMouse
                        anchors.fill: parent
                        enabled: !view.beside
                        // Hidden numbers leave a blank gutter: no hand, no tooltip there.
                        cursorShape: numberLabel.visible ? Qt.PointingHandCursor : Qt.ArrowCursor
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        preventStealing: true
                        onPressed: function(mouse) { if (mouse.button === Qt.LeftButton) app.beginTextDrag(verseRow.row, numberMouse, mouse, true) }
                        onPositionChanged: function(mouse) { if (pressedButtons & Qt.LeftButton) app.updateTextDrag(numberMouse, mouse) }
                        onReleased: function(mouse) {
                            if (mouse.button === Qt.LeftButton) app.finishTextDrag(verseRow.modelData.number, mouse)
                            else if (mouse.button === Qt.MiddleButton) app.copyClickedVerse(verseRow.modelData.number, false)
                            else { const p = numberMouse.mapToItem(null, mouse.x, mouse.y); app.openPassageMenu(verseRow.modelData.number, p.x, p.y) }
                        }
                        onCanceled: { app.draggingText = false; app.dragAnchorRow = -1 }
                        onDoubleClicked: function(mouse) {
                            if (mouse.button !== Qt.LeftButton) return
                            app.selectVerse(verseRow.modelData.number, false)
                            app.openNotes(true)
                        }
                    }
                    // Made while hovered: a tooltip per row is costly to make.
                    Loader {
                        active: numberMouse.containsMouse && numberLabel.visible
                        sourceComponent: AppToolTip {
                            parent: verseNumber
                            theme: desktop
                            uiScale: app.scale
                            visible: true
                            text: "Select verse " + verseRow.modelData.number + (verseRow.modelData.hasNote ? " · has a note" : "") + (verseRow.modelData.hasTags ? " · tagged" : "")
                        }
                    }
                }
                // Its notes' marks, made only for a row with notes.
                Loader {
                    z: 3
                    active: Array.from(verseRow.modelData.footnotes || []).length > 0
                    sourceComponent: FootnoteMarks {
                        namePrefix: view.namePrefix
                        row: verseRow.modelData
                        body: verseBody
                        size: verseRow.textSize
                        bare: verseRow.textFocus
                        // Beside, its verse is selected first, its chapter becoming the one read.
                        onActivated: function(note, x, y, height) {
                            if (view.beside) app.selectContextVerse(view.book, view.chapterNumber, verseRow.modelData.number, false)
                            app.peekFootnote(verseRow.modelData.number, note.seq, x, y, height)
                        }
                    }
                }
                SearchHighlights {
                    id: verseSearch
                    objectName: view.namePrefix + "verseSearch" + verseRow.modelData.number
                    markScale: app.readerScale
                    x: verseBody.x; y: verseBody.y
                    width: verseBody.width; height: verseBody.height
                    body: verseBody
                    sourceText: verseRow.modelData.text
                    lineIndents: verseRow.modelData.indents || []
                    indentUnit: verseRow.textSize * TypeScale.poetryIndent
                    theme: desktop
                    segments: view.beside ? [] : app.searchSegments.filter(function(segment) { return segment.verse === verseRow.verseNumber })
                }
                TextEdit {
                    id: verseBody
                    property SearchHighlights searchOverlay: verseSearch
                    objectName: view.namePrefix + "verseBody" + verseRow.modelData.number
                    x: verseRow.gutter
                    y: verseHeading.height
                    width: parent.width - x - 9
                    height: contentHeight
                    text: verseRow.bodyHtml
                    textFormat: Text.RichText
                    horizontalAlignment: TextEdit.AlignLeft
                    font.family: desktop.fontFamily
                    font.pixelSize: verseRow.textSize
                    color: desktop.foreground
                    // Selected text keeps its look: a dotted underline marks it
                    // (the background at no alpha: Qt veils selected inline cells
                    // with this color at half).
                    selectionColor: Qt.rgba(desktop.background.r, desktop.background.g, desktop.background.b, 0)
                    selectedTextColor: "transparent"
                    readOnly: true
                    selectByMouse: !view.beside
                    wrapMode: TextEdit.Wrap
                    persistentSelection: true
                    activeFocusOnTab: false
                    padding: 0
                    onLinkActivated: function(link) { desktop.openExternal(link) }
                    Accessible.name: "Verse " + verseRow.modelData.number + ": " + verseRow.modelData.text
                    Keys.onShortcutOverride: function(event) {
                        if (event.key === Qt.Key_A && event.modifiers === Qt.ControlModifier && app.readerKeys) event.accepted = true
                        if (event.key === Qt.Key_C && event.modifiers === Qt.ControlModifier && app.freeSelectedText.length) event.accepted = true
                    }
                    Keys.onPressed: function(event) {
                        // Ctrl a never selects one verse's text: reader selection spans verses.
                        if (event.key === Qt.Key_A && event.modifiers === Qt.ControlModifier && app.readerKeys) event.accepted = true
                        if (event.key === Qt.Key_C && event.modifiers === Qt.ControlModifier && app.freeSelectedText.length) { app.copySelectedText(false); event.accepted = true }
                    }
                    MouseArea {
                        id: bodyMouse
                        anchors.fill: parent
                        enabled: !view.beside
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        cursorShape: Qt.IBeamCursor
                        preventStealing: true
                        onPressed: function(mouse) { if (mouse.button === Qt.LeftButton) app.beginTextDrag(verseRow.row, bodyMouse, mouse, false) }
                        onPositionChanged: function(mouse) { if (pressedButtons & Qt.LeftButton) app.updateTextDrag(bodyMouse, mouse) }
                        onReleased: function(mouse) {
                            if (mouse.button === Qt.LeftButton) app.finishTextDrag(verseRow.modelData.number, mouse)
                            else if (mouse.button === Qt.MiddleButton) app.copyClickedVerse(verseRow.modelData.number, false)
                            else { const p = bodyMouse.mapToItem(null, mouse.x, mouse.y); app.openPassageMenu(verseRow.modelData.number, p.x, p.y) }
                        }
                        onCanceled: { app.draggingText = false; app.dragAnchorRow = -1 }
                        onDoubleClicked: function(mouse) { if (mouse.button === Qt.LeftButton) app.selectWordAt(verseRow.row, bodyMouse, mouse) }
                    }
                }
            }
        }
    }
    Connections { target: bible; function onVersesChanged() { app.syncVerseRows() } }
    // Repaints every highlight (tests: paint is deterministic).
    signal highlightsRepaint()
    function refreshHighlights() { highlightsRepaint(); const block = blockLoader.item as BlockReader; if (block) block.repaintAnnotations() }

    // Positions are TextEdit document offsets (UTF-16), never verse numbers or
    // HTML offsets. Each delegate keeps its own rich layout and selection paint.
    property int dragAnchorRow: -1
    property int dragAnchorPosition: 0
    property bool draggingText: false
    property bool gutterDrag: false
    property point dragOrigin
    property point dragPoint
    property string freeSelectedText: ""
    // A relayout (text size, line height) replaces the documents: a
    // character selection is kept and reselected from its source positions
    // once the new layout exists; anything else is cleared.
    function relayoutTextSelection() {
        if (charMode) Qt.callLater(app.reapplyCharSelection)
        else clearTextSelection()
    }
    function clearTextSelection() {
        // (A character selection going on into another chapter keeps it.)
        if (charCrossing) return
        freeSelectedText = ""
        if (charMode) { charMode = false; charPending = ""; charAnchor = null; charCursor = null }
        paintBeside(null)
        let block = blockLoader.item as BlockReader
        if (block) block.clearSelection()
        for (let i = 0; i < verseRepeater.count; ++i) {
            let row = verseRepeater.itemAt(i) as VerseItem
            if (row && row.body) row.body.deselect()
        }
    }
    function textHit(point) {
        for (let i = rowsFirst; i < rowsEnd; ++i) {
            let row = rowItem(i) as VerseItem
            let p = row.body.mapFromItem(reading, point.x, point.y)
            if (p.y <= row.body.height || i === rowsEnd - 1) {
                let position = p.y < 0 ? 0 : p.y > row.body.height ? row.body.length
                    : row.body.positionAt(p.x, p.y)
                return { row: i, position: position }
            }
        }
        return { row: -1, position: 0 }
    }
    function beginTextDrag(index, source, mouse, gutter) {
        dragOrigin = source.mapToItem(reading, mouse.x, mouse.y)
        dragPoint = dragOrigin
        dragAnchorRow = index
        let body = (rowItem(index) as VerseItem).body
        let p = body.mapFromItem(reading, dragPoint.x, dragPoint.y)
        dragAnchorPosition = body.positionAt(p.x, p.y)
        gutterDrag = gutter
        draggingText = false
    }
    function updateTextDrag(source, mouse) {
        dragPoint = source.mapToItem(reading, mouse.x, mouse.y)
        // Qt exposes this runtime style hint without QML property metadata.
        // qmllint disable missing-property
        if (!draggingText && Math.hypot(dragPoint.x - dragOrigin.x, dragPoint.y - dragOrigin.y) < Qt.styleHints.startDragDistance) return
        // qmllint enable missing-property
        if (!draggingText) {
            clearTextSelection()
            draggingText = true
            if (!gutterDrag) textDragFocus((rowItem(dragAnchorRow) as VerseItem).body)
        }
        applyTextDrag()
    }
    function applyTextDrag() {
        let hit = textHit(dragPoint)
        if (hit.row < 0 || dragAnchorRow < 0) return
        // The anchor is a real row, so omitted verse numbers are harmless.
        const moved = dragSelectVerses(bible.verses[dragAnchorRow].number, bible.verses[hit.row].number)
        if (gutterDrag) {
            if (moved) readerFocus()
            return
        }
        let forward = hit.row > dragAnchorRow || (hit.row === dragAnchorRow && hit.position >= dragAnchorPosition)
        let first = forward ? dragAnchorRow : hit.row
        let last = forward ? hit.row : dragAnchorRow
        let start = forward ? dragAnchorPosition : hit.position
        let end = forward ? hit.position : dragAnchorPosition
        let pieces = []
        for (let i = rowsFirst; i < rowsEnd; ++i) {
            let body = (rowItem(i) as VerseItem).body
            if (i < first || i > last) body.deselect()
            else {
                body.select(i === first ? start : 0, i === last ? end : body.length)
                pieces.push(body.selectedText.replace(/[\uFFFC\u2060]/g, ""))
            }
        }
        freeSelectedText = pieces.join("\n")
    }
    // A drag, over the numbers or the text, selects the verses it runs over
    // as it goes: from the one it began in to the one under the pointer. The
    // selection bar waits for the release (mouseSelected). Whether it moved.
    function dragSelectVerses(from, to) {
        if (from <= 0 || to <= 0) return false
        if (bible.selectedStart === Math.min(from, to) && bible.selectedEnd === Math.max(from, to) && bible.cursorVerse === to) return false
        if (!flushNote()) return false
        selectionBarWanted = false
        selectionAnchor = from
        bible.selectVerses(from, to)
        syncNote()
        return true
    }
    // Double-clicking verse text selects the word under the pointer (the verse
    // number opens Notes). The release that ends the double click keeps it.
    property bool wordClick: false
    function selectWordAt(index, source, mouse) {
        const row = rowItem(index) as VerseItem
        if (!row || !row.body) return
        clearTextSelection()
        const p = row.body.mapFromItem(source, mouse.x, mouse.y)
        row.body.cursorPosition = row.body.positionAt(p.x, p.y)
        row.body.selectWord()
        freeSelectedText = row.body.selectedText.replace(/[\uFFFC\u2060]/g, "")
        wordClick = freeSelectedText.length > 0
        publishPrimary()
    }
    // A finished mouse selection (drag or double-clicked word) becomes the
    // desktop's PRIMARY selection, as plain selected text.
    function publishPrimary() { if (freeSelectedText.length) bible.setPrimarySelection(freeSelectedText) }
    // Text dragged over, or a double-clicked word, becomes a character
    // selection (beginCharMode); a click, or a drag over the numbers, offers
    // the selection bar.
    function finishTextDrag(number, mouse) {
        if (wordClick) { wordClick = false; draggingText = false; dragAnchorRow = -1; beginCharMode(true); return }
        if (draggingText) publishPrimary()
        if (!draggingText) { clearTextSelection(); selectVerse(number, !!(mouse.modifiers & Qt.ShiftModifier)) }
        let characters = false
        if (draggingText && !gutterDrag) {
            // Let go before where it began: the cursor is the selection's start.
            const hit = textHit(dragPoint)
            characters = beginCharMode(true, hit.row < dragAnchorRow || (hit.row === dragAnchorRow && hit.position < dragAnchorPosition))
        }
        draggingText = false
        dragAnchorRow = -1
        if (!characters) mouseSelected()
    }
    // A selection made with the mouse offers its common actions in a bar
    // above it (Highlight · Note · Tag · Copy · more); any key, another
    // selection by key, or a panel puts the bar away.
    property bool selectionBarWanted: false
    // Its own ⋯ menu keeps it up.
    readonly property bool selectionBarShown: selectionBarWanted && hasSelection
        && (readerKeys || (contextMenu.visible && contextMenu.target === "selectionBar"))
    function mouseSelected() { selectionBarWanted = hasSelection; Qt.callLater(app.placeSelectionBar) }
    property real selectionBarY: 0
    function placeSelectionBar() {
        if (!selectionBarWanted || !hasSelection) return
        // Rows rebuilt for new marks are placed at the next polish: place them now.
        layOutReader()
        const number = bible.selectedStart
        const block = blockLoader.item as BlockReader
        let at = Qt.point(verseGutter, 0)
        if (block) { const r = block.verseRect(number); at = block.body.mapToItem(readerColumn, r.x, r.y) }
        else {
            const index = Array.from(bible.verses).findIndex(function(v) { return v.number === number })
            const row = index >= 0 ? rowItem(index) as VerseItem : null
            if (row && row.body) at = row.body.mapToItem(readerColumn, 0, 0)
        }
        selectionBarX = readerColumn.x + at.x
        selectionBarY = readerColumn.y + at.y
    }
    property real selectionBarX: 0
    // Actions that open something else (Notes, the tag picker, Versions,
    // Study) put the bar away; the rest keep it up for the next.
    function selectionBarRun(action, leaves) {
        if (leaves) selectionBarWanted = false
        runCommand(action)
    }
    function selectionBarParts() {
        const ready = selectionBarShown
        return [["X", bible.selectionHighlighted ? "unhighlight" : "highlight", function() { app.selectionBarRun("highlight") }, ready],
            ["W", "note", function() { app.selectionBarRun("notes", true) }, ready],
            ["T", "tag", function() { app.selectionBarRun("tags", true) }, ready],
            ["Y", "copy", function() { app.selectionBarRun("copyText") }, ready],
            [[], "⋯", app.selectionBarMore, ready, "More: Desk, Compare versions, Copy plain text, See also"]]
    }
    function selectionBarMore() {
        const more = selectionBarHints.partItems()[4]
        const p = more ? more.mapToItem(null, 0, more.height) : selectionBar.mapToItem(null, selectionBar.width, selectionBar.height)
        contextMenu.show("selectionBar", [
            { id: "desk", text: "Add to Desk", shortcut: menuKey("toggleDesk"),
                enabled: actionAvailable("toggleDesk"), run: function() { app.selectionBarRun("toggleDesk") } },
            { id: "compare", text: "Compare versions", shortcut: menuKey("compare"),
                enabled: actionAvailable("compare"), run: function() { app.selectionBarRun("compare", true) } },
            { id: "copyPlain", text: "Copy plain text", shortcut: menuKey("copyPlain"),
                enabled: actionAvailable("copyPlain"), run: function() { app.selectionBarRun("copyPlain") } },
            { id: "related", text: "See also", shortcut: menuKey("related"),
                enabled: actionAvailable("related"), run: function() { app.selectionBarRun("related", true) } }
        ], p.x, p.y)
    }
    function copyFreeText() {
        if (freeSelectedText.length) bible.copyText(freeSelectedText)
    }
    // Context menu: one themed menu for passages, markers, Desk items,
    // annotation rows, and search results. Items reuse the catalog actions.
    readonly property var menuDivider: ({ separator: true })
    // Menus show an action's primary key only.
    function menuKey(action) { const keys = actionKeys(action); return keys.length ? KeyNotation.format(keys[0]) : "" }
    function menuAction(id, text, action) {
        return { id: id, text: text, shortcut: menuKey(action), enabled: actionAvailable(action),
            run: function() { app.runCommand(action) } }
    }
    // The cursor verse's annotation ranges of one kind (every layout reads bible.verses).
    function cursorRanges(kind) {
        const row = Array.from(bible.verses).find(function(verse) { return verse.number === bible.cursorVerse })
        return row ? Array.from(row[kind + "Ranges"] || []) : []
    }
    // Opens a kind's range at the cursor; overlapping ranges get the chooser.
    function openCursorRanges(kind, sceneX, sceneY) {
        const ranges = cursorRanges(kind)
        if (!ranges.length) { rejected(); return }
        if (ranges.length === 1) {
            if (kind === "tag") openPassageTags(ranges[0])
            else openNoteScope(ranges[0])
            return
        }
        verseTagMenu.annotationKind = kind
        verseTagMenu.entries = ranges
        verseTagMenu.origin = Qt.point(sceneX, sceneY)
        verseTagMenu.popup(sceneX, sceneY)
    }
    function openRangeEntries(sceneX, sceneY) {
        const ready = !bible.busy
        const entries = [["note", "openNote", "Open note"], ["tag", "openTags", "Open tags…"]]
            .filter(function(kind) { return app.cursorRanges(kind[0]).length > 0 })
            .map(function(kind) {
                const many = app.cursorRanges(kind[0]).length > 1
                return { id: kind[1], text: kind[2] + (many ? " (choose)" : ""), enabled: ready,
                    run: function() { app.openCursorRanges(kind[0], sceneX, sceneY) } }
            })
        return entries.length ? [menuDivider].concat(entries) : []
    }
    function selectedTextEntries() {
        return [{ id: "copySelected", text: "Copy selected text", shortcut: menuKey("copyText"), enabled: !bible.busy,
            run: function() { app.copyMenuSelection(false) } },
            { id: "copySelectedPlain", text: "Copy selected plain text", shortcut: menuKey("copyTextPlain"), enabled: !bible.busy,
            run: function() { app.copyMenuSelection(true) } }, menuDivider]
    }
    // Copying from the menu ends a character selection, as y does.
    function copyMenuSelection(plainText) {
        if (charMode) copyCharSelection(plainText)
        else copySelectedText(plainText)
    }
    // Selected text (mouse-dragged or character selection): ctrl c copies it
    // as a quotation (ellipses at cut verses, numbers for verses whose start is
    // selected), ctrl shift C as plain text, exactly as selected. A selection
    // that maps to no Scripture text (a heading alone) copies its plain text.
    function copySelectedText(plainText) {
        if (!freeSelectedText.length || bible.busy) { rejected(bible.busy ? unavailableReason("copy") : "Nothing selected to copy"); return false }
        // Plain text is the selection as shown (character selection: its source text).
        const range = plainText ? null : selectedSourceRange()
        const across = !!range && charAcross(range)
        const text = !range ? "" : across ? bible.copyCharactersAcross(range.start, range.end, false)
            : bible.copyCharacters(range.start.verse, range.start.offset, range.end.verse, range.end.offset, false)
        if (!text.length) copyFreeText()
        // (Across chapters, the chapter read's part.)
        if (range && text.length) flashVerses(inRead(range.start) ? range.start.verse : verseRows[0], inRead(range.end) ? range.end.verse : verseRows[verseRows.length - 1])
        notify(plainText || !text.length ? "Selected text copied as plain text" : "Selected text copied as quotation", true)
        sounds.play("chime")
        return true
    }

    // ── Character selection (v): Vim's charwise visual over the source
    // text. Positions are {book, chapter, verse, offset}: a verse number and a
    // UTF-16 offset into that verse's plain text, shared by all three layouts;
    // each layout maps them into its own document (SearchDocument per Verse
    // row, BlockDocument in Paragraph/Block) and paints the native selection.
    // Motions and copy text come from the backend (textselection.cpp); lines
    // (j k 0 ^ $) come from the layout's geometry. The cursor is always in the
    // chapter read; past its ends it goes on into the next chapter, which the
    // reader then reads (crossChars), the anchor staying where it was.
    property bool charMode: false
    property var charAnchor: null
    property var charCursor: null
    property real charColumn: -1
    property string charPending: ""
    readonly property string charChapterKey: bible.versionId + ":" + bible.book + ":" + bible.chapter + ":" + bible.readingMode
    onCharChapterKeyChanged: if (charMode && !charCrossing) endCharMode()
    function charPos(verse, offset) { return { book: bible.book, chapter: bible.chapter, verse: verse, offset: offset } }
    // Whether a position is in the chapter read (one without a chapter is).
    function inRead(pos) { return pos.book === undefined || (pos.book === bible.book && pos.chapter === bible.chapter) }
    readonly property var bookOrder: {
        const order = {}
        Array.from(bible.books).forEach(function(book, i) { order[book.id] = i })
        return order
    }
    function chapterOrder(pos) { return pos.book === undefined ? chapterOrder(charPos(0, 0)) : (bookOrder[pos.book] || 0) * 1000 + pos.chapter }
    // The passage menu opened from character selection keeps it (its copy
    // entries copy it); anything else that takes the reader ends it.
    onReaderBaseChanged: if (!readerBase && charMode && !(contextMenu.visible && contextMenu.target === "passage")
                                 && !(peekCard.visible && (peekKind === "words" || peekKind === "wordVerses"))) endCharMode()
    function verseText(number) {
        const row = Array.from(bible.verses).find(function(v) { return v.number === number })
        return row ? String(row.text || "") : ""
    }
    function verseRowFor(number) {
        const index = Array.from(bible.verses).findIndex(function(v) { return v.number === number })
        return index >= 0 ? rowItem(index) as VerseItem : null
    }
    // A source range of one verse in its layout: {body, start, end} document positions.
    function charDocRange(verse, offset, length) {
        const block = blockLoader.item as BlockReader
        let range = []
        let body = null
        if (block) { range = Array.from(block.mapping.documentRange(verse, offset, length)); body = block.body }
        else {
            const row = verseRowFor(verse)
            if (!row || !row.searchOverlay) return null
            range = Array.from(row.searchOverlay.documentRange(offset, length)); body = row.body
        }
        return range.length === 2 ? { body: body, start: range[0], end: range[1] } : null
    }
    // A document position of `body` (verse row `verse`, or the block body) back
    // to source: forward → the first character at/after it, else the exclusive end before it.
    function charSourceAt(body, verse, position, forward) {
        const block = blockLoader.item as BlockReader
        if (block) {
            const at = block.mapping.sourceAt(position, forward)
            return at && at.verse ? { verse: at.verse, offset: at.offset } : null
        }
        const row = verseRowFor(verse)
        if (!row || !row.searchOverlay) return null
        const offset = row.searchOverlay.sourceAt(position, forward)
        return forward ? (offset >= 0 ? { verse: verse, offset: offset } : null) : { verse: verse, offset: offset }
    }
    function charLength(pos) { return Math.max(1, bible.characterEnd(pos.verse, pos.offset) - pos.offset) }
    // The character's box in readerColumn coordinates (x, y, height), with its body.
    function charRect(pos) {
        if (!pos) return null
        const range = charDocRange(pos.verse, pos.offset, charLength(pos))
        if (!range) return null
        const r = range.body.positionToRectangle(range.start)
        const p = range.body.mapToItem(readerColumn, r.x, r.y)
        return { x: p.x, y: p.y, height: r.height, body: range.body, verse: pos.verse, position: range.start }
    }
    function charCompare(a, b) {
        const chapters = chapterOrder(a) - chapterOrder(b)
        if (chapters) return chapters
        return a.verse !== b.verse ? (inRead(a) ? verseOrder(a.verse) - verseOrder(b.verse) : a.verse - b.verse) : a.offset - b.offset
    }
    function verseOrder(number) { return Array.from(bible.verses).findIndex(function(v) { return v.number === number }) }
    // [start, end) of the character selection, end exclusive.
    function charRange() {
        if (!charMode || !charAnchor || !charCursor) return null
        const forward = charCompare(charAnchor, charCursor) <= 0
        const first = forward ? charAnchor : charCursor, last = forward ? charCursor : charAnchor
        return { start: Object.assign({}, first),
                 end: Object.assign({}, last, { offset: inRead(last) ? bible.characterEnd(last.verse, last.offset) : bible.characterEndAt(last) }) }
    }
    function charAcross(range) { return !inRead(range.start) || !inRead(range.end) }
    // The mouse-dragged selection as source [start, end), or the character selection.
    function selectedSourceRange() {
        if (charMode) return charRange()
        const block = blockLoader.item as BlockReader
        if (block) {
            const body = block.body
            if (body.selectionStart === body.selectionEnd) return null
            const start = charSourceAt(body, 0, body.selectionStart, true)
            const end = charSourceAt(body, 0, body.selectionEnd, false)
            return start && end && charCompare(start, end) < 0 ? { start: start, end: end } : null
        }
        let start = null, end = null
        for (let i = rowsFirst; i < rowsEnd; ++i) {
            const row = rowItem(i) as VerseItem
            if (!row || !row.body || row.body.selectionStart === row.body.selectionEnd) continue
            const number = bible.verses[i].number
            if (!start) start = charSourceAt(row.body, number, row.body.selectionStart, true) || { verse: number, offset: verseText(number).length }
            end = charSourceAt(row.body, number, row.body.selectionEnd, false)
        }
        return start && end && charCompare(start, end) < 0 ? { start: start, end: end } : null
    }
    // Paints the character selection with the layouts' native text selection.
    function applyCharSelection(reveal) {
        const range = charRange()
        if (!range) return
        // The chapter read's part: from its start, or to its end, where the
        // selection reaches past them (paintBeside paints the rest).
        const forward = charCompare(charAnchor, charCursor) <= 0
        const start = inRead(range.start) ? range.start : bible.textMotion("gg", charCursor.verse, charCursor.offset)
        const last = inRead(range.end) ? (forward ? charCursor : charAnchor) : bible.textMotion("G", charCursor.verse, charCursor.offset)
        const first = charDocRange(start.verse, start.offset, charLength(start))
        const end = charDocRange(last.verse, last.offset, charLength(last))
        const block = blockLoader.item as BlockReader
        if (block) {
            if (first && end) block.body.select(first.start, end.end)
        } else {
            const a = verseOrder(start.verse), z = verseOrder(last.verse)
            for (let i = rowsFirst; i < rowsEnd; ++i) {
                const row = rowItem(i) as VerseItem
                if (!row || !row.body) continue
                if (i < a || i > z) { row.body.deselect(); continue }
                row.body.select(i === a && first ? first.start : 0, i === z && end ? end.end : row.body.length)
            }
        }
        paintBeside(range)
        freeSelectedText = charAcross(range) ? bible.characterTextAcross(range.start, range.end, false)
            : bible.characterText(range.start.verse, range.start.offset, range.end.verse, range.end.offset, false)
        if (reveal !== false) revealChar()
    }
    // A character selection's text in the chapters shown beside the one read
    // that it reaches into, selected in their views as in the reader's (none
    // without a selection, `range` null).
    property bool charBeside: false
    function paintBeside(range) {
        if (!range && !charBeside) return
        charBeside = false
        for (const repeater of [contextBeforeRepeater, contextAfterRepeater]) {
            for (let i = 0; i < repeater.count; ++i) {
                const chapter = repeater.itemAt(i) as ContextChapter
                const view = chapter ? chapter.view : null
                if (!view) continue
                const here = chapterOrder({ book: chapter.book, chapter: chapter.chapterNumber })
                const rows = view.verses
                const inside = !!range && rows.length > 0 && here >= chapterOrder(range.start) && here <= chapterOrder(range.end)
                // Its part: from the selection's start, else its own; to the selection's end, else its own.
                const lastRow = rows.length ? rows[rows.length - 1] : null
                const from = inside && here === chapterOrder(range.start) ? range.start : { verse: rows.length ? rows[0].number : 0, offset: 0 }
                const to = inside && here === chapterOrder(range.end) ? range.end : { verse: lastRow ? lastRow.number : 0, offset: lastRow ? String(lastRow.text || "").length : 0 }
                if (chapter.continuous) {
                    const block = view as BlockReader
                    const fromRow = inside ? Array.from(rows).find(function(row) { return row.number === from.verse }) : null
                    const a = fromRow ? Array.from(block.mapping.documentRange(from.verse, from.offset, Math.max(1, String(fromRow.text || "").length - from.offset))) : []
                    const z = inside ? Array.from(block.mapping.documentRange(to.verse, 0, to.offset)) : []
                    if (a.length === 2 && z.length === 2) block.body.select(a[0], z[1])
                    else block.clearSelection()
                } else {
                    for (let j = 0; j < rows.length; ++j) {
                        const row = view.rowAt(j) as VerseItem
                        const number = j < rows.length ? rows[j].number : 0
                        if (!row || !row.body) continue
                        if (!inside || number < from.verse || number > to.verse) { row.body.deselect(); continue }
                        const a = number === from.verse ? Array.from(row.searchOverlay.documentRange(from.offset, Math.max(1, String(rows[j].text || "").length - from.offset))) : []
                        const z = number === to.verse ? Array.from(row.searchOverlay.documentRange(0, to.offset)) : []
                        row.body.select(a.length === 2 ? a[0] : 0, z.length === 2 ? z[1] : row.body.length)
                    }
                }
                if (inside) charBeside = true
            }
        }
    }
    function revealChar() {
        const rect = charRect(charCursor)
        if (!rect) return
        // (Below a mode's key header.)
        const available = Math.max(1, reading.height - floatingSafety - topSafety)
        const margin = Math.min(2 * readerLineHeight, available / 4)
        const top = readerTargetY() + topSafety
        if (rect.y < top + margin) slideReader(rect.y - margin - topSafety)
        else if (rect.y + rect.height > top + available - margin) slideReader(rect.y + rect.height - available + margin - topSafety)
    }
    function firstInk(verse) {
        const text = verseText(verse)
        let i = 0
        while (i < text.length - 1 && /\s/.test(text.charAt(i))) ++i
        return i
    }
    // v; or, `fromMouse`, the end of a drag over the text or of a double
    // click on a word, which begins it quietly: no toast, no scroll, no
    // selection bar, the cursor at the end the pointer let go (`backward`:
    // the start). From the mouse, a selection holding no Scripture text (a
    // heading alone) stays as it is. Whether it began.
    function beginCharMode(fromMouse, backward) {
        if (!bible.ready || bible.busy || !bible.verses.length) { if (!fromMouse) rejected(unavailableReason("characterVisual")); return false }
        // A mouse-dragged selection becomes the character selection.
        const dragged = freeSelectedText.length ? selectedSourceRange() : null
        if (fromMouse && !dragged) return false
        clearCount()
        let anchor, cursor
        if (dragged) {
            anchor = dragged.start
            cursor = bible.textMotion("", dragged.end.verse, Math.max(0, dragged.end.offset - 1))
            if (backward) { const end = cursor; cursor = anchor; anchor = end }
        } else {
            // The cursor verse when one is selected, else the first text on screen.
            const number = hasSelection && bible.cursorVerse > 0 ? bible.cursorVerse : 0
            anchor = number ? bible.textMotion("", number, firstInk(number)) : firstVisibleChar()
            cursor = anchor
        }
        if (!anchor || !anchor.verse || !cursor || !cursor.verse) { if (!fromMouse) rejected(); return false }
        if (verseMode) { verseMode = false }
        charAnchor = charPos(anchor.verse, anchor.offset)
        charCursor = charPos(cursor.verse, cursor.offset)
        charColumn = -1
        charPending = ""
        charMode = true
        readerFocus()
        if (fromMouse) { selectionBarWanted = false; applyCharSelection(false); return true }
        applyCharSelection()
        notify("Character selection", true)
        return true
    }
    function firstVisibleChar() {
        const top = readerTargetY()
        const bottom = top + Math.max(1, reading.height - floatingSafety)
        for (let y = Math.max(top, 0) + 4; y < bottom; y += Math.max(2, readerLineHeight / 3)) {
            // The start of the first line whose text is on screen.
            const hit = charAtPoint(0, y)
            if (hit && hit.rect.y >= top) return hit.pos
        }
        const first = bible.verses[0].number
        return bible.textMotion("", first, firstInk(first))
    }
    // Reselects after a relayout, leaving the view where it is (a reveal
    // would scroll the text from under the pointer that just selected it).
    function reapplyCharSelection() { if (charMode && charAnchor && charCursor) applyCharSelection(false) }
    // Text size and scale reflow the Verse rows too: reselect once laid out.
    readonly property var charLayoutKey: [readerSize, readerScale, bible.lineHeight]
    onCharLayoutKeyChanged: if (charMode) charReapplyTimer.restart()
    Timer { id: charReapplyTimer; interval: 0; onTriggered: app.reapplyCharSelection() }
    function endCharMode() {
        if (!charMode) return
        charMode = false
        charPending = ""
        charAnchor = null
        charCursor = null
        clearCount()
        clearTextSelection()
        // Gone across chapters, the verses it ran over stay selected no more.
        if (charSpanned && bible.crossChapterSelection) bible.selectVerses(bible.cursorVerse, bible.cursorVerse)
        charSpanned = false
    }
    function setCharCursor(pos, keepColumn) {
        if (!pos || !pos.verse) { rejected(); return }
        if (!inRead(pos)) { crossChars(pos, keepColumn); return }
        charCursor = charPos(pos.verse, pos.offset)
        if (!keepColumn) charColumn = -1
        applyCharSelection()
    }
    // The cursor going on past the chapter read into another: the reader
    // reads that one, as a verse step across does, the selection's verses
    // running from the anchor's to the cursor's (the chapters between, and
    // the anchor's, shown beside it with their part of the text selected).
    property bool charCrossing: false
    property bool charSpanned: false
    function crossChars(pos, keepColumn) {
        if (!flushNote()) return
        const anchor = charAnchor
        charCrossing = true
        if (inRead(anchor)) bible.selectVerses(anchor.verse, charCursor.verse)
        changeSelection(function() { bible.selectThrough(pos.book, pos.chapter, pos.verse, true) })
        charCrossing = false
        if (!inRead(pos)) { endCharMode(); return }
        charSpanned = true
        charCursor = charPos(pos.verse, pos.offset)
        if (!keepColumn) charColumn = -1
        applyCharSelection(false)
    }
    function charCount() {
        const count = Math.max(1, Math.min(999999, Number(verseCount) || 1))
        clearCount()
        return count
    }
    function charMotion(motion, counted) {
        let count = 1
        if (counted === false) clearCount()
        else count = charCount()
        // gg and G keep to the chapter's ends; the others go on past them.
        const next = motion === "gg" || motion === "G" ? bible.textMotion(motion, charCursor.verse, charCursor.offset, count)
            : bible.textMotionAcross(motion, charCursor.verse, charCursor.offset, count)
        if (next && inRead(next) && next.verse === charCursor.verse && next.offset === charCursor.offset) sounds.play("boundary")
        setCharCursor(next)
    }
    function charObject(object) {
        const count = charCount()
        // An anchor in another chapter stands, here, at this chapter's end toward it.
        const anchor = inRead(charAnchor) ? charAnchor
            : bible.textMotion(charCompare(charAnchor, charCursor) < 0 ? "gg" : "G", charCursor.verse, charCursor.offset)
        const range = bible.textObject(object, anchor.verse, anchor.offset, charCursor.verse, charCursor.offset, count)
        if (!range || !range.anchor || !range.anchor.verse) { rejected(); return }
        if (inRead(charAnchor)) charAnchor = charPos(range.anchor.verse, range.anchor.offset)
        setCharCursor(range.cursor)
    }
    // o: the cursor goes to the selection's other end (Visual mode, any range
    // of verses, or characters), where motions then grow or shrink it from.
    function swapEnds() {
        clearCount()
        if (charMode) {
            if (!charCompare(charAnchor, charCursor)) { rejected("Nothing to swap: the selection is one character"); return }
            const toStart = charCompare(charCursor, charAnchor) > 0, anchor = charAnchor
            charAnchor = charCursor
            setCharCursor(anchor)
            notify(toStart ? "Cursor at the selection's start" : "Cursor at the selection's end", true)
            return
        }
        if (!actionAvailable("swapEnds")) { rejected(unavailableReason("swapEnds")); return }
        if (!flushNote()) return
        const scope = bible.tagScope()
        const toStart = bible.book === scope.endBook && bible.chapter === scope.endChapter && bible.cursorVerse === scope.end
        // The other end may lie in another chapter: the cursor goes there as a step would.
        changeSelection(function() {
            if (bible.crossChapterSelection) bible.restoreSelection(scope, toStart)
            else bible.selectVerses(bible.cursorVerse, toStart ? bible.selectedStart : bible.selectedEnd)
        })
        notify(toStart ? "Cursor at the selection's start" : "Cursor at the selection's end", true)
    }
    // The character under a readerColumn point, on that point's line.
    function charAtPoint(x, y) {
        const block = blockLoader.item as BlockReader
        let body = null, verse = 0, position = 0
        if (block) {
            body = block.body
            const p = body.mapFromItem(readerColumn, x, y)
            position = body.positionAt(p.x, p.y)
        } else {
            // Only a point on a row's text: headings and row gaps hold none.
            for (let i = rowsFirst; i < rowsEnd && !body; ++i) {
                const row = rowItem(i) as VerseItem
                const p = row && row.body ? row.body.mapFromItem(readerColumn, x, y) : null
                if (!p || p.y < 0 || p.y > row.body.height) continue
                body = row.body
                verse = bible.verses[i].number
                position = body.positionAt(p.x, p.y)
            }
            if (!body) return null
        }
        // Below a line's glyphs (line spacing) Qt answers the document end:
        // ask again at the middle of the line that position is on.
        const line = body.positionToRectangle(position)
        const local = body.mapFromItem(readerColumn, x, y)
        position = body.positionAt(local.x, line.y + line.height / 2)
        const lineY = body.positionToRectangle(position).y
        let at = charSourceAt(body, verse, position, true)
        let rect = at ? charRect(at) : null
        // Past the line's last character: take that character instead.
        if (!rect || body.mapFromItem(readerColumn, rect.x, rect.y).y > lineY + 1) {
            const before = charSourceAt(body, verse, position, false)
            if (!before || before.offset <= 0) return rect ? { pos: at, rect: rect } : null
            at = bible.textMotion("", before.verse, before.offset - 1)
            rect = charRect(at)
        }
        return rect ? { pos: at, rect: rect } : null
    }
    function charLineStep(direction) {
        const count = charCount()
        let pos = charCursor
        let rect = charRect(pos)
        if (!rect) { rejected(); return }
        if (charColumn < 0) charColumn = rect.x
        let moved = false
        for (let i = 0; i < count; ++i) {
            let next = null
            let y = direction > 0 ? rect.y + rect.height + 1 : rect.y - 1
            const step = Math.max(2, rect.height / 3)
            for (let n = 0; n < 600 && y >= 0 && y <= readerColumn.height; ++n, y += direction * step) {
                const hit = charAtPoint(charColumn, y)
                if (hit && (direction > 0 ? hit.rect.y > rect.y + rect.height / 2 : hit.rect.y + hit.rect.height / 2 < rect.y)) { next = hit; break }
            }
            if (!next) break
            pos = next.pos; rect = next.rect; moved = true
        }
        if (!moved) {
            // Past the chapter's last (first) line: on into the next (previous) chapter's text.
            const edge = bible.textMotion(direction > 0 ? "G" : "gg", charCursor.verse, charCursor.offset)
            const beyond = edge ? bible.textMotionAcross(direction > 0 ? "l" : "h", edge.verse, edge.offset, 1) : null
            if (beyond && beyond.verse && !inRead(beyond)) setCharCursor(beyond, true)
            else sounds.play("boundary")
            return
        }
        setCharCursor(pos, true)
    }
    // 0 ^ $: the cursor's visual line in the current layout.
    function charLineEdge(edge) {
        clearCount()
        const rect = charRect(charCursor)
        if (!rect) { rejected(); return }
        const body = rect.body
        const local = body.mapFromItem(readerColumn, rect.x, rect.y + rect.height / 2)
        const lineStart = charSourceAt(body, rect.verse, body.positionAt(0, local.y), true)
        const lineEndExclusive = charSourceAt(body, rect.verse, body.positionAt(body.width + 1000, local.y), false)
        if (!lineStart || !lineEndExclusive) { rejected(); return }
        let pos = lineStart
        if (edge === "end") {
            pos = bible.textMotion("", lineEndExclusive.verse, Math.max(0, lineEndExclusive.offset - 1))
            // A wrapped line's trailing space is invisible: stop on the last ink.
            while (pos.offset > 0 && /\s/.test(verseText(pos.verse).charAt(pos.offset)) && charCompare(pos, lineStart) > 0)
                pos = bible.textMotion("h", pos.verse, pos.offset, 1)
        } else if (edge === "first") {
            let guard = 0
            while (/\s/.test(verseText(pos.verse).charAt(pos.offset)) && charCompare(pos, lineEndExclusive) < 0 && guard++ < 500) {
                const next = bible.textMotion("l", pos.verse, pos.offset, 1)
                if (next.verse === pos.verse && next.offset === pos.offset) break
                pos = next
            }
        }
        setCharCursor(pos)
    }
    function copyCharSelection(plainText) {
        clearCount()
        if (copySelectedText(plainText)) endCharMode()
        readerFocus()
    }
    // Keys while selecting characters; returns whether the key was used.
    function charKey(event) {
        const mods = event.modifiers & ~Qt.KeypadModifier
        if ([Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Meta].includes(event.key)) return false
        if (event.key === Qt.Key_Escape) {
            if (charPending.length || verseCount.length) { charPending = ""; clearCount() }
            else { endCharMode(); readerFocus() }
            return true
        }
        // The passage menu at the cursor: its copy entries copy this selection.
        if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (mods & Qt.ShiftModifier))) {
            clearCount(); charPending = ""; openPassageMenuAtCursor(); return true
        }
        // Scroll keys scroll the reader; the cursor stays where it is.
        const page = Math.max(readerLineHeight, reading.height - floatingSafety - 2 * readerLineHeight)
        const scroll = mods === Qt.ControlModifier
            ? { [Qt.Key_D]: page / 2, [Qt.Key_U]: -page / 2, [Qt.Key_F]: page, [Qt.Key_B]: -page }[event.key]
            : mods === Qt.NoModifier ? { [Qt.Key_PageDown]: page, [Qt.Key_PageUp]: -page }[event.key] : undefined
        if (scroll !== undefined) {
            clearCount(); charPending = ""
            const target = Math.max(0, Math.min(reading.contentHeight - reading.height, readerTargetY() + scroll))
            if (Math.abs(target - readerTargetY()) < 1) sounds.play("boundary")
            else slideReader(target)
            return true
        }
        if (mods & Qt.ControlModifier) {
            if (event.key === Qt.Key_C && !(mods & Qt.AltModifier)) { copyCharSelection(!!(mods & Qt.ShiftModifier)); return true }
            // ctrl z undoes, ctrl shift Z and ctrl r redo, as in the reader.
            const shifted = !!(mods & Qt.ShiftModifier)
            const undoKey = event.key === Qt.Key_Z && !shifted
            if (!(mods & Qt.AltModifier) && (undoKey || (event.key === Qt.Key_Z && shifted) || (event.key === Qt.Key_R && !shifted))) {
                clearCount(); charPending = ""; runCommand(undoKey ? "undo" : "redo"); return true
            }
            clearCount(); rejected(charKeyReason); return true
        }
        if (mods & Qt.AltModifier) { clearCount(); rejected(charKeyReason); return true }
        // Named keys are motions, never count digits (home is 0's motion, not a 0).
        const named = { [Qt.Key_Left]: "h", [Qt.Key_Right]: "l", [Qt.Key_Up]: "k", [Qt.Key_Down]: "j", [Qt.Key_Home]: "0", [Qt.Key_End]: "$" }
        const isNamed = named[event.key] !== undefined
        let text = named[event.key] || event.text
        // A shifted letter is its capital even where the event's text is not.
        if (!isNamed && (mods & Qt.ShiftModifier) && event.key >= Qt.Key_A && event.key <= Qt.Key_Z && text.length === 1)
            text = text.toUpperCase()
        if (!text.length) { clearCount(); rejected(charKeyReason); return true }
        if (charPending.length) {
            const pending = charPending
            charPending = ""
            if (pending === "g") {
                if (text === "g") charMotion("gg", false)
                else if (text === "e" || text === "E") charMotion("g" + text)
                else { clearCount(); rejected() }
            } else if (text === "w" || text === "s") charObject(pending + text)
            else { clearCount(); rejected() }
            return true
        }
        if (!isNamed && (/^[1-9]$/.test(text) || (text === "0" && verseCount.length))) { countDigit(text); return true }
        switch (text) {
        case "h": case "l": case "w": case "b": case "e": case "W": case "B": case "E": case "(": case ")": charMotion(text); break
        case "j": charLineStep(1); break
        case "k": charLineStep(-1); break
        case "0": charLineEdge("start"); break
        case "^": charLineEdge("first"); break
        case "$": charLineEdge("end"); break
        case "G": charMotion("G", false); break
        case "g": case "i": case "a": charPending = text; break
        case "o": swapEnds(); break
        case "s": clearCount(); peekWords(); break
        case "y": copyCharSelection(false); break
        case "Y": copyCharSelection(true); break
        case "u": clearCount(); runCommand("undo"); break
        // v (its own key) leaves; shift V switches to verse (Visual) selection.
        case "v": endCharMode(); readerFocus(); break
        case "V": endCharMode(); setVisualMode(true); readerFocus(); break
        default: clearCount(); rejected(charKeyReason)
        }
        return true
    }
    readonly property string charKeyReason: "Not a key in character selection · " + KeyNotation.format("Escape") + " leaves it"
    // The key header showing (modeHeaders), the most pressing: keys waiting
    // on another (after a moment, as the which-key list did), a selection
    // mode, a range of verses, chapter find's matches, or Follow.
    readonly property bool rangeSelected: hasSelection && !verseMode && !charMode && !freeSelectedText.length
        && (bible.selectedStart !== bible.selectedEnd || bible.crossChapterSelection)
    readonly property string headerMode: !bible.ready ? ""
        : whichKeyShown && keyPending ? "pending"
        : charMode ? "characters" : verseMode ? "visual" : rangeSelected ? "range"
        : acceptedSearchQuery.length > 0 && !findPromptOpen ? "find" : following ? "follow" : ""
    // (A mode's keys stand in the footer: nothing covers the reader's top.)
    readonly property real topSafety: 0
    // Visual mode's keys (its header): those the selection mode makes its own.
    function visualHintParts() {
        const ready = verseMode && !bible.busy
        return [["X", bible.selectionHighlighted ? "unhighlight" : "highlight", function() { app.runCommand("highlight") }, ready],
            ["W", "note", function() { app.runCommand("notes") }, ready],
            ["Y", "copy", function() { app.runCommand("copy") }, ready],
            ["O", "swap", app.swapEnds, ready], moreHint]
    }
    // A range of verses outside Visual mode: the keys that act on it.
    function rangeHintParts() {
        const ready = rangeSelected && !bible.busy
        return [["X", bible.selectionHighlighted ? "unhighlight" : "highlight", function() { app.runCommand("highlight") }, ready],
            ["W", "note", function() { app.runCommand("notes") }, ready],
            ["Y", "copy", function() { app.runCommand("copy") }, ready],
            ["O", "swap", app.swapEnds, ready], moreHint]
    }
    // Chapter find's matches: how many, which, and the keys between them.
    readonly property string findCount: searchError || (searchMatches.length ? (searchMatchIndex < 0
        ? searchMatches.length + " matches" : (searchMatchIndex + 1) + " / " + searchMatches.length) : "No matches")
    function findHintParts() {
        const ready = acceptedSearchQuery.length > 0
        return [[[], findCount], ["N", "next", function() { app.runCommand("nextMatch") }, ready && searchMatches.length > 0],
            ["Shift+N", "previous", function() { app.runCommand("previousMatch") }, ready && searchMatches.length > 0],
            ["Escape", "clear", function() { app.clearSearch(); app.readerFocus() }, ready]]
    }
    function followHintParts() {
        return [[[], "stop following", function() { app.runCommand("unfollow") }, following]]
    }
    function characterHintParts() {
        const ready = charMode && !bible.busy
        return [["Y", "copy", function() { app.copyCharSelection(false) }, ready],
            ["Shift+Y", "plain text", function() { app.copyCharSelection(true) }, ready],
            ["O", "swap", app.swapEnds, ready], moreHint]
    }
    // Highlight, as a row of the highlighters to pick from, after a cross that
    // erases: enter (or a click beside them) does what x would, and the cursor
    // starts there (on the cross over a highlight, else on the color used last).
    function highlightMenuEntry() {
        const entry = menuAction("highlight", bible.selectionHighlighted ? "Remove highlight" : "Highlight", "highlight")
        const key = menuKey("highlight"), own = bible.selectionHighlightColor
        entry.choices = [{ id: "none", text: "Remove highlight", key: key, glyph: "\u2715", enabled: bible.selectionHighlighted,
            run: function() { if (bible.selectionHighlighted) app.runCommand("highlight") } }]
            .concat(highlightInks.map(function(ink, index) {
                const color = index + 1, name = highlightNames[index]
                return { id: name, text: name.charAt(0).toUpperCase() + name.slice(1), key: color + key, ink: ink, current: own === color,
                    // (Its own color again changes nothing: the cross erases.)
                    run: function() { if (bible.selectionHighlightColor !== color) app.highlightPassage(color) } }
            }))
        entry.choice = bible.selectionHighlighted ? 0 : Math.max(1, Math.min(highlightInks.length, bible.highlightColor || 1))
        return entry
    }
    // What a passage's menu acts on, over its entries.
    function passageMenuTitle() { return (bible.selectionReference || bible.passage) + " · " + bible.versionAbbreviation }
    function passageMenuEntries(sceneX, sceneY) {
        return [
            menuAction("copy", "Copy quotation", "copy"),
            menuAction("copyPlain", "Copy plain text", "copyPlain"),
            menuDivider,
            highlightMenuEntry(),
            menuAction("note", bible.noteText.length ? "Edit note" : "Write note", "notes"),
            menuAction("tags", "Tags…", "tags")
        ].concat(undoMenuEntries()).concat([
            menuDivider,
            menuAction("desk", "Add to Desk", "toggleDesk"),
            menuDivider,
            menuAction("related", "See also", "related"),
            menuAction("chapterFind", "Find in chapter", "chapterFind")
        ]).concat(openRangeEntries(sceneX, sceneY))
            .concat(bible.focusMode ? [menuDivider, menuAction("leaveFocus", "Leave focus mode", "focus")] : [])
    }
    // Undo and Redo, named, while there is something to undo or redo.
    function undoMenuEntries() {
        return (bible.canUndo ? [menuAction("undo", "Undo " + bible.undoLabel, "undo")] : [])
            .concat(bible.canRedo ? [menuAction("redo", "Redo " + bible.redoLabel, "redo")] : [])
    }
    // Right-click outside the selection selects that verse; inside keeps the range.
    function openPassageMenu(number, sceneX, sceneY) {
        if (!bible.ready || bible.busy) return
        clearCount()
        // Selected text (mouse-dragged or character selection) stays selected
        // when the click is on it: the menu leads with copying it. A click
        // elsewhere drops it and takes the verse path below.
        if (freeSelectedText.length) {
            if (pointInSelectedText(sceneX, sceneY)) {
                contextMenu.showTitled("passage", selectedTextEntries().concat(passageMenuEntries(sceneX, sceneY)), sceneX, sceneY, passageMenuTitle())
                return
            }
            clearTextSelection()
        }
        if (number > 0) {
            const inside = hasSelection && number >= bible.selectedStart && number <= bible.selectedEnd
            if (!inside) {
                selectVerse(number, false)
                if (bible.selectedStart !== number) return
            }
        }
        contextMenu.showTitled("passage", passageMenuEntries(sceneX, sceneY), sceneX, sceneY, passageMenuTitle())
    }
    // Whether a scene point is on the selected text (its line, within a line
    // height of a selected character).
    function pointInSelectedText(sceneX, sceneY) {
        const range = selectedSourceRange()
        if (!range) return false
        const p = readerColumn.mapFromItem(null, sceneX, sceneY)
        const hit = charAtPoint(p.x, p.y)
        if (!hit || Math.abs(hit.rect.x - p.x) > readerLineHeight) return false
        return charCompare(hit.pos, range.start) >= 0 && charCompare(hit.pos, range.end) < 0
    }
    function verseMenuPoint(number) {
        const view = reading.mapToItem(null, 0, 0)
        let point = Qt.point(view.x + reading.width / 3, view.y + reading.height / 3)
        const block = blockLoader.item as BlockReader
        if (block) {
            const r = block.verseRect(number)
            point = block.body.mapToItem(null, r.x, r.y + r.height)
        } else {
            const index = Array.from(bible.verses).findIndex(function(v) { return v.number === number })
            const row = index >= 0 ? rowItem(index) as VerseItem : null
            if (row && row.body) point = row.body.mapToItem(null, 24 * readerScale, Math.min(row.body.height, readerLineHeight))
        }
        return Qt.point(point.x, Math.max(view.y, Math.min(view.y + reading.height - 24 * readerScale, point.y)))
    }
    // The menu key (shift F10) in a text field opens its text menu at the caret,
    // except in the palette while its current row has a menu: the key opens
    // that row's menu there (a right click on the field still gives the text menu).
    Shortcut {
        objectName: "textMenuKey"
        // Application context: modal popups (palette, dialogs) hold text fields too.
        context: Qt.ApplicationShortcut
        sequences: ["Menu", "Shift+F10"]
        enabled: app.active && app.textInputActive() && !app.contextMenuOpen
            && !(passagePalette.visible && paletteResults.currentIndex >= 0 && !!app.paletteRowMenu(paletteResults.model[paletteResults.currentIndex]))
        onActivated: {
            const field = app.activeFocusItem
            if (!field || typeof field.positionToRectangle !== "function") { app.rejected(); return }
            const r = field.positionToRectangle(field.cursorPosition)
            app.openTextMenu(field, Qt.point(r.x, r.y + r.height))
        }
    }
    // Text fields use the app's menu, never Qt's built-in editing menu
    // (ContextMenu.menu: null): Cut · Copy · Paste · Select all, and in the
    // note editor Open link and Preview. `position` is in the field's coordinates.
    function openTextMenu(field, position) {
        if (!field) return
        const point = field.mapToItem(null, position.x, position.y)
        const editable = !field.readOnly && field.enabled
        const selected = field.selectedText.length > 0
        let entries = [
            { id: "cut", text: "Cut", shortcut: KeyNotation.format("Ctrl+X"), enabled: editable && selected, run: function() { field.cut() } },
            { id: "copyField", text: "Copy", shortcut: KeyNotation.format("Ctrl+C"), enabled: selected, run: function() { field.copy() } },
            { id: "paste", text: "Paste", shortcut: KeyNotation.format("Ctrl+V"), enabled: editable && field.canPaste, run: function() { field.paste() } },
            { id: "selectAll", text: "Select all", shortcut: KeyNotation.format("Ctrl+A"), enabled: field.length > 0, run: function() { field.selectAll() } }
        ]
        if (field === noteEditor) {
            // The link under the pointer (else at the caret) opens as alt enter does.
            const at = field.positionAt(position.x, position.y)
            if (!selected) field.cursorPosition = at
            entries = entries.concat([menuDivider,
                { id: "openLink", text: "Open link", shortcut: menuKey("openNoteLink"), enabled: !!noteLinkAtCursor || noteUrlAtCursor.length > 0,
                    run: function() { app.openNoteLinkAtCursor() } },
                { id: "preview", text: "Preview", shortcut: menuKey("notePreview"), enabled: hasSelection, run: function() { app.toggleNotePreview() } },
                { id: "tidy", text: "Clean up formatting", shortcut: menuKey("noteTidy"), enabled: hasSelection && field.length > 0, run: function() { app.runCommand("noteTidy") } }])
        } else if (field === deskEditor) {
            entries = entries.concat([menuDivider,
                { id: "tidy", text: "Clean up formatting", shortcut: menuKey("noteTidy"), enabled: field.length > 0, run: function() { app.runCommand("noteTidy") } }])
        } else if (field === notePreviewText) {
            entries = entries.concat([menuDivider,
                { id: "write", text: "Write", shortcut: menuKey("notePreview"), enabled: hasSelection, run: function() { app.toggleNotePreview() } }])
        }
        field.forceActiveFocus()
        contextMenu.show("text", entries, point.x, point.y)
    }
    function openPassageMenuAt(sceneX, sceneY) {
        if (!bible.ready || bible.busy) return
        clearCount()
        if (freeSelectedText.length) {
            if (pointInSelectedText(sceneX, sceneY)) {
                contextMenu.showTitled("passage", selectedTextEntries().concat(passageMenuEntries(sceneX, sceneY)), sceneX, sceneY, passageMenuTitle())
                return
            }
            clearTextSelection()
        }
        if (!hasSelection) {
            const rows = Array.from(bible.verses)
            const number = bible.cursorVerse > 0 ? bible.cursorVerse : rows.length ? rows[0].number : 0
            if (number > 0) selectVerse(number, false)
        }
        contextMenu.showTitled("passage", passageMenuEntries(sceneX, sceneY), sceneX, sceneY, passageMenuTitle())
    }
    function openPassageMenuAtCursor() {
        if (!bible.ready || bible.busy) return
        if (!hasSelection && !freeSelectedText.length) {
            const rows = Array.from(bible.verses)
            const number = bible.cursorVerse > 0 ? bible.cursorVerse : rows.length ? rows[0].number : 0
            if (number > 0) selectVerse(number, false)
        }
        let point = verseMenuPoint(bible.cursorVerse)
        // Character selection: at its cursor.
        const rect = charMode ? charRect(charCursor) : null
        if (rect) point = readerColumn.mapToItem(null, rect.x, rect.y + rect.height)
        contextMenu.showTitled("passage", (freeSelectedText.length ? selectedTextEntries() : []).concat(passageMenuEntries(point.x, point.y)), point.x, point.y, passageMenuTitle())
    }
    function sceneRowPoint(item) {
        return item ? item.mapToItem(null, 24 * scale, Math.min(item.height, 28 * scale)) : Qt.point(width / 3, height / 3)
    }
    function copyScope(scope, plainText) {
        if (!scope || bible.busy) { rejected(unavailableReason("copy")); return }
        const copied = bible.copyScope(scope, !!plainText)
        if (copied.length) {
            flashScope(scope)
            notify((scope.reference || "Passage") + (plainText ? " copied as plain text" : " copied"), true)
            sounds.play("chime")
        } else sounds.play("error")
    }
    function removeMarkerAnnotation(scope, kind) {
        if (bible.busy || !scope || !flushNote()) return
        if (kind === "tag") {
            const tags = Array.from(bible.tagsForScope(scope))
            if (tags.length && bible.setTags(scope, tags.map(function(tag) { return tag.id }), false)) {
                notify((scope.reference || "Passage") + " tags removed", true); sounds.play("remove")
            } else sounds.play("error")
        } else deleteScope(scope, true)
    }
    // noteOnly deletes just the note on this exact range (marker menu);
    // otherwise every mark, the note, and tags go. Either is one undo step.
    function deleteScope(entry, noteOnly) {
        if (bible.busy || !entry) return false
        // Freeze identity before flushing drafts can publish a replacement model.
        const scope = Object.freeze({ versionId: entry.versionId, reference: entry.reference,
            book: entry.book, chapter: entry.chapter, start: entry.start,
            endBook: entry.endBook, endChapter: entry.endChapter, end: entry.end })
        if (!flushNote() || bible.busy) return false
        if (!savedScopeExists(scope)) { sounds.play("error"); return false }
        if (!(noteOnly ? bible.deleteNoteScope(scope) : bible.deleteAnnotationScope(scope))) return false
        syncNote()
        notify((scope.reference || "Passage") + (noteOnly ? " note deleted" : " deleted"), true)
        sounds.play("remove")
        return true
    }
    // Note and tag markers in every layout. One choice targets
    // that range; several overlapping ranges keep Open's chooser and Move here.
    function sameScope(a, b) {
        return !!a && !!b && ["versionId", "book", "chapter", "start", "endBook", "endChapter", "end"].every(function(key) { return a[key] === b[key] })
    }
    // Move here: a mark's note and tags move from their range to the verses
    // selected now (in the same version); a note already there comes first,
    // the moved one after a blank line. Highlights are paint: x paints and
    // erases them. u undoes the move.
    function moveHereEntry(choices, sceneX, sceneY) {
        const here = hasSelection ? bible.tagScope() : null
        const movable = here ? choices.filter(function(scope) { return scope.versionId === here.versionId && !sameScope(scope, here) }) : []
        return { id: "moveHere", text: here ? "Move here (" + here.reference + ")" + (movable.length > 1 ? "…" : "") : "Move here",
            enabled: !bible.busy && movable.length > 0,
            run: function() { app.onMarkerScope(movable, function(scope) { app.moveMark(scope) }, sceneX, sceneY) } }
    }
    function moveMark(scope) {
        if (bible.busy || !hasSelection || !flushNote()) return
        const snapshot = bible.annotationSnapshot(scope)
        if (!snapshot.ok) { rejected(snapshot.error); return }
        const components = { note: snapshot.note.length > 0, tags: Array.from(snapshot.tags).map(function(tag) { return tag.id }) }
        if (!components.note && !components.tags.length) { rejected("Only a highlight is there · x paints and erases highlights"); return }
        const destination = bible.tagScope()
        const preview = bible.previewRangeChange(snapshot, destination, components)
        if (!preview.ok) { rejected(preview.error); return }
        if (!bible.changeAnnotationRange(snapshot, destination, components, preview.needsNoteMerge, preview.destinationToken || "")) {
            rejected(bible.error.replace(/\.$/, "")); bible.clearError(); return
        }
        syncNote()
        notify((snapshot.scope.reference || "Mark") + " moved to " + destination.reference + (preview.needsNoteMerge ? " · notes combined" : ""), true)
        sounds.play("chime")
    }
    // An action on one of overlapping ranges: run at once for one range, else
    // a second menu at the same point asks which range.
    function onMarkerScope(choices, run, sceneX, sceneY) {
        if (choices.length === 1) { run(choices[0]); return }
        contextMenu.show("markerChoice", choices.map(function(scope, index) {
            return { id: "range:" + index, text: scope.reference || "Range " + (index + 1), enabled: !bible.busy, run: function() { run(scope) } }
        }), sceneX, sceneY)
    }
    function openMarkerMenu(choices, kind, openMarker, sceneX, sceneY) {
        choices = Array.from(choices || []).filter(function(scope) { return !!scope })
        const several = choices.length > 1
        const ready = !bible.busy
        const which = several ? "…" : ""
        const removeText = kind === "tag" ? "Remove tags" : "Delete note"
        contextMenu.show("marker", [
            { id: "open", text: "Open", enabled: ready, run: openMarker },
            menuDivider,
            moveHereEntry(choices, sceneX, sceneY),
            { id: "remove", text: removeText + which, enabled: ready && choices.length > 0,
                run: function() { app.onMarkerScope(choices, function(scope) { app.removeMarkerAnnotation(scope, kind) }, sceneX, sceneY) } },
            menuDivider,
            { id: "copy", text: "Copy passage" + which, enabled: !bible.busy && choices.length > 0,
                run: function() { app.onMarkerScope(choices, function(scope) { app.copyScope(scope) }, sceneX, sceneY) } },
            { id: "copyPlain", text: "Copy plain text" + which, enabled: !bible.busy && choices.length > 0,
                run: function() { app.onMarkerScope(choices, function(scope) { app.copyScope(scope, true) }, sceneX, sceneY) } },
            menuDivider,
            { id: "desk", text: several ? "Add to Desk…" : "Add to Desk",
                enabled: ready && choices.length > 0,
                run: function() { app.onMarkerScope(choices, function(scope) { app.addToDesk(scope) }, sceneX, sceneY) } }
        ], sceneX, sceneY)
    }
    function openSavedMenu(row, sceneX, sceneY) {
        const entry = collectionList.model[row]
        if (!entry) return
        collectionList.currentIndex = row
        collectionList.forceActiveFocus()
        const ready = !bible.busy
        const extras = [
            { id: "note", text: entry.note.length ? "Edit note" : "Write note", shortcut: KeyNotation.format("W"), enabled: ready, run: function() { app.editMarkNote(entry) } },
            { id: "tags", text: "Edit tags…", shortcut: KeyNotation.format("T"), enabled: ready, run: function() { app.openPassageTags(tagsUi.snapshot(entry)) } },
            moveHereEntry([entry]),
            { id: "delete", text: "Delete", shortcut: KeyNotation.format("Delete"), enabled: ready, run: function() {
                collectionList.currentIndex = row
                collectionList.forceActiveFocus()
                app.deleteSaved()
            } }].concat(undoMenuEntries())
        contextMenu.show("annotation", RowMenu.entries(app, { busy: bible.busy, scope: entry,
            open: function() { app.openSaved(entry) }, extras: extras }), sceneX, sceneY)
    }
    // Palette rows with a passage (search results, recent passages) or a
    // recent search share the row menu; y, shift Y, d type in the input, so
    // the menu shows only enter.
    function paletteRowMenu(entry) {
        if (!entry) return null
        if (entry.recentQuery) {
            const query = entry.recentQuery
            const copy = function() { app.copyText(query, "Search “" + query + "”") }
            return RowMenu.entries(app, { busy: bible.busy, keys: false, desk: false, openText: "Search again",
                open: function() { app.activatePaletteEntry(entry) }, copy: copy, copyPlain: copy })
        }
        if (entry.recent) return historyRowMenu(entry.recent)
        if (entry.ribbon) return ribbonRowMenu()
        if (paletteTextMode && entry.reference && entry.start)
            return RowMenu.entries(app, { busy: bible.busy, keys: false, scope: entry,
                open: function() { app.acceptBibleResult(entry) } })
        return null
    }
    function openSearchMenu(row, sceneX, sceneY) {
        const entry = paletteResults.model[row]
        const entries = paletteRowMenu(entry)
        if (!entries) return
        paletteResults.currentIndex = row
        paletteArrowUsed = true
        contextMenu.show("search", entries, sceneX, sceneY)
    }
    // Copies plain text that is not a passage (a recent search).
    function copyText(text, label) {
        if (!text.length || bible.busy) { sounds.play("error"); return }
        bible.copyText(text)
        notify(label + " copied", true)
        sounds.play("chime")
    }
    // Panels outside Main (Study) show their rows' menus through here.
    function showContextMenu(kind, entries, sceneX, sceneY) { contextMenu.show(kind, entries, sceneX, sceneY) }
    function mouseNavigate(forward) {
        if (contextMenu.visible) { contextMenu.close(); return }
        if (passagePalette.visible) {
            if (!forward && (paletteBook > 0 || paletteHistory)) backToBooks()
            else rejected()
            return
        }
        // A modal: back closes the top one (a step back where it has steps).
        if (dialogOpen) {
            if (forward) { rejected(); return }
            if (errorDialog.visible) errorDialog.close()
            else if (peekCard.visible) peekCard.close()
            else if (catalogDetails.visible) catalogDetails.close()
            else if (cleanDeskConfirmation.visible) cleanDeskConfirmation.close()
            else if (clearHistoryConfirmation.visible) clearHistoryConfirmation.close()
            else if (restoreConfirmation.visible) restoreConfirmation.close()
            else if (verseTagMenu.visible) verseTagMenu.close()
            else if (tagsUi.pickerVisible) tagsUi.handleEscape()
            else if (backupScope.visible) backupScope.close()
            else if (importGuide.visible) importGuide.close()
            else if (versionDialog.visible) { if (versionDialog.step > 0) backVersion(); else versionDialog.close() }
            else if (helpDialog.visible) helpDialog.close()
            else if (settingsDialog.visible) settingsDialog.close()
            else if (aboutDialog.visible) aboutDialog.close()
            else rejected()
            return
        }
        if (sidePanel.length) {
            if (forward) rejected()
            else if (leaveSidePanel("")) readerFocus()
            return
        }
        if (!readerKeys) { rejected(unavailableReason("historyBack")); return }
        clearCount()
        historyStep(forward ? 1 : -1)
    }
    AppContextMenu {
        id: contextMenu
        uiScale: app.scale
        objectName: "contextMenu"
        theme: desktop
        onRejected: sounds.play("error")
        onAboutToHide: menuGhost.release(contextMenu, contextMenu.origin)
    }
    PeekCard {
        id: peekCard
        objectName: "peekCard"
        theme: desktop
        uiScale: app.scale
        parts: app.peekParts()
        kind: app.peekKind
        onKeyPressed: function(event) { app.peekKey(event) }
        onRowClicked: function(index) { app.compareRow = index }
        onAboutToHide: menuGhost.release(peekCard, peekCard.origin)
        onClosed: app.restorePanelFocus()
    }
    // Exit motion (interfaces.dev: exits subtler than entrances, from their
    // trigger; frequent popups open instantly). Menus and modals open at once
    // and close at once; a ghost of what closed fades and shrinks slightly
    // toward its trigger (a menu's pointer or anchor point) or centre (a
    // modal), never taking input. Disable animations: no ghost.
    ExitGhost {
        id: menuGhost
        objectName: "menuGhost"
        duration: app.reduceMotion ? 0 : 75
        endScale: 0.95
    }
    ExitGhost {
        id: modalGhost
        objectName: "modalGhost"
        duration: app.reduceMotion ? 0 : 85
        // Modals are large: a slight scale reads as the same motion as a menu's.
        endScale: 0.985
        dimmed: true
        dimColor: app.tint(desktop.background, 0.72)
        suppressDim: app.dialogOpen
    }
    function modalExitRelease(popup) { modalGhost.release(popup, null) }
    // A modal card opened by a passage (the tag picker): toward where it
    // opened, as a menu or a peek closes.
    function cardExitRelease(popup, origin) { modalGhost.release(popup, origin, menuGhost.endScale) }
    // The mouse's back and forward buttons, anywhere in the window: a menu
    // closes; the palette steps back toward its book list; an open side panel
    // closes; the reader travels its jumps like [ and ].
    // Back and forward anywhere, dialogs and panels included, so it lies over
    // them; a MouseArea here would be an overlay child above every popup,
    // which Qt counts as a popup's one chance to close on a press outside it
    // (6.12), leaving dialogs open on a click beside them. A handler takes
    // only the buttons it is given and leaves the press to them.
    // Back and forward anywhere, dialogs and panels included (MouseNavigation:
    // an item over them would stand above every popup, which Qt counts as a
    // popup's one chance to close on a press beside it).
    MouseNavigation { objectName: "mouseNavigation"; window: app; onNavigated: function(forward) { app.mouseNavigate(forward) } }
    MouseArea {
        objectName: "contextMenuOutside"
        parent: Overlay.overlay
        anchors.fill: parent
        z: contextMenu.z - 0.5
        visible: contextMenu.visible
        acceptedButtons: Qt.AllButtons
        onPressed: function(mouse) { mouse.accepted = contextMenu.pressedOutside(mouse.button) }
        onWheel: function(wheel) { wheel.accepted = true }
    }
    function copyClickedVerse(number, plainText) {
        if (!flushNote()) return
        const scope = actionScope()
        const inside = hasSelection && number >= bible.selectedStart && number <= bible.selectedEnd
        const first = inside ? bible.selectedStart : number, last = inside ? bible.selectedEnd : number
        const reference = inside ? bible.selectionReference : bible.passageReference(bible.book, bible.chapter, number)
        // The selection API preserves an inside-hit range. copyVerse focuses an
        // outside hit only after the backend has successfully read/copied it.
        const copied = inside ? bible.copySelection(plainText) : bible.copyVerse(number, plainText)
        if (copied.length) {
            flashVerses(first, last)
            if (inside) completeRangeAction(scope, false)
            if (!inside) selectionAnchor = bible.cursorVerse
            syncNote()
            notify(reference + (plainText ? " copied as plain text" : " copied"))
            sounds.play("chime")
        }
    }
    Timer {
        interval: 16
        repeat: true
        running: app.draggingText
        onTriggered: {
            let edge = 48 * app.readerScale, top = app.topSafety + edge
            let bottom = reading.height - app.floatingSafety
            let speed = app.dragPoint.y < top ? -Math.min(edge, top - app.dragPoint.y)
                : app.dragPoint.y > bottom - edge ? Math.min(edge, app.dragPoint.y - bottom + edge) : 0
            if (speed) { app.scrollBy(speed * 0.35); app.applyTextDrag() }
        }
    }

    function clearCount() { verseCount = ""; zPending = false; gPending = false; if (countTimer) countTimer.stop() }
    function countDigit(digit) {
        zPending = false
        if (verseCount.length < 6) verseCount += digit
        countTimer.restart()
    }
    function countedVerse(last) {
        if (!verseCount.length) { chapterEdge(last); return }
        let number = Number(verseCount)
        clearCount()
        // Only existing rows are valid: omitted verses must not silently resolve nearby.
        if (!Array.from(bible.verses).some(function(verse) { return verse.number === number })) {
            notify("Verse " + number + " is not available in " + bible.passage)
            return
        }
        const from = beginJump()
        selectVerse(number, false)
        endJump(from)
        Qt.callLater(function() { app.scrollToVerse(bible.cursorVerse, false) })
        pulseDestination()
    }

    function tint(color, alpha) { return Qt.rgba(color.r, color.g, color.b, alpha) }
    // The bar beside a block quote in Markdown previews (QuoteBars).
    readonly property color quoteBarColor: tint(desktop.muted, 0.55)
    // What code stands on, in a preview and as it is written.
    readonly property color codeFill: tint(desktop.foreground, 0.09)
    // Words of Jesus: the importer marks \wj as <span class="wj">. Coloring only
    // swaps that span's style, so glyphs, layout, offsets, and copy never change.
    readonly property string wordsOfJesusColor: bible.wordsOfJesus ? String(desktop.color1) : ""
    function verseHtml(html) {
        if (!wordsOfJesusColor || !html || html.indexOf('<span class="wj">') < 0) return html
        return html.split('<span class="wj">').join('<span class="wj" style="color:' + wordsOfJesusColor + '">')
    }
    function tagsPlainText(tags) { return Array.from(tags || []).map(function(t) { return t.name }).join(", ") }
    Menu {
        id: verseTagMenu
        objectName: "verseTagMenu"
        property var entries: []
        // Opens at once; its exit is menuGhost's, toward where it opened.
        property point origin: Qt.point(0, 0)
        enter: null
        exit: null
        onAboutToHide: menuGhost.release(verseTagMenu, verseTagMenu.origin)
        property string annotationKind: "tag"
        modal: true
        focus: true
        popupType: Popup.Item
        onOpened: { currentIndex = 0; if (itemAt(0)) itemAt(0).forceActiveFocus() }
        background: Rectangle {
            implicitWidth: 260 * app.scale
            color: desktop.background; border.color: desktop.border
            radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
        }
        Instantiator {
            model: verseTagMenu.entries
            delegate: MenuItem {
                id: verseTagAction
                required property var modelData
                objectName: "verseTagAction:" + modelData.reference
                text: modelData.reference + (verseTagMenu.annotationKind === "tag" ? " · " + app.tagsPlainText(modelData.tags) : " · Note")
                onTriggered: {
                    if (verseTagMenu.annotationKind === "note") app.openNoteScope(modelData)
                    else app.openPassageTags(modelData)
                }
                Keys.onPressed: function(event) { if (event.modifiers !== Qt.NoModifier) event.accepted = true }
                Keys.onReleased: function(event) { if (event.modifiers !== Qt.NoModifier) event.accepted = true }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                contentItem: Text { text: verseTagAction.text; textFormat: Text.PlainText; color: desktop.foreground; font: verseTagAction.font }
                background: Rectangle {
                    implicitHeight: 36 * app.scale
                    color: verseTagAction.highlighted ? app.tint(desktop.accent, 0.16) : "transparent"
                    radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
                }
            }
            onObjectAdded: function(index, object) { verseTagMenu.insertItem(index, object) }
            onObjectRemoved: function(index, object) { verseTagMenu.removeItem(object) }
        }
    }
    // Passage links in notes: exact plain-text references (bible.passageLinks)
    // open as History jumps; typing [[ suggests references from the shared
    // fuzzy parser and inserts the full reference, without brackets.
    readonly property var noteLinks: bible.ready ? Array.from(bible.passageLinks(noteEditor.text)) : []
    readonly property var noteLinkAtCursor: {
        const at = noteEditor.cursorPosition
        return noteLinks.find(function(link) { return at >= link.start && at <= link.start + link.length }) || null
    }
    // A web address (http/https) at the note cursor, without trailing punctuation.
    readonly property string noteUrlAtCursor: urlAt(noteEditor.text, noteEditor.cursorPosition)
    function urlAt(text, at) {
        const pattern = /https?:\/\/[^\s<>"'\]\[()]+/g
        let match
        while ((match = pattern.exec(text)) !== null) {
            const url = match[0].replace(/[.,;:!?]+$/, "")
            if (at >= match.index && at <= match.index + url.length) return url
        }
        return ""
    }
    readonly property var linkedFrom: {
        const watched = [bible.collection, bible.selectionReference, bible.passage, bible.noteText]
        return bible.ready && notesOpen && watched ? Array.from(bible.linkedNotes()) : []
    }
    property int linkQueryStart: -1
    property int linkDismissedAt: -1
    property string linkQuery: ""
    property var linkSuggestions: []
    property int linkSuggestionIndex: 0
    property bool acceptingLink: false
    readonly property bool linkSuggesting: linkQueryStart >= 0 && noteEditor.activeFocus && !notePreview
    function updateLinkSuggestions() {
        if (acceptingLink || syncingNote) return
        const text = noteEditor.text, at = noteEditor.cursorPosition
        if (linkDismissedAt >= 0 && text.substr(linkDismissedAt, 2) !== "[[") linkDismissedAt = -1
        const open = at >= 2 ? text.lastIndexOf("[[", at - 2) : -1
        // One "]" after the query keeps its suggestions: the next accepts one (the editor's keys).
        const query = open >= 0 ? text.substring(open + 2, at).replace(/\]$/, "") : ""
        if (open < 0 || open === linkDismissedAt || /[\[\]\n]/.test(query) || query.length > 40) {
            linkQueryStart = -1; linkQuery = ""; linkSuggestions = []
            return
        }
        linkQueryStart = open
        if (query === linkQuery && linkSuggestions.length) return
        linkQuery = query
        linkSuggestions = query.trim().length ? Array.from(bible.referenceCandidates(query.trim(), 6)) : []
        linkSuggestionIndex = 0
    }
    // Where the pointer was last seen over a suggestion (scene point; null
    // since the list last changed). A row chooses itself only when the pointer
    // has moved from there: Qt also reports a resting pointer whose row came
    // up, or moved, under it.
    property var linkPointer: null
    onLinkSuggestionsChanged: linkPointer = null
    function hoverLinkSuggestion(index, at) {
        const moved = linkPointer !== null && (Math.abs(at.x - linkPointer.x) >= 1 || Math.abs(at.y - linkPointer.y) >= 1)
        linkPointer = at
        if (moved) linkSuggestionIndex = index
    }
    function moveLinkSuggestion(delta) {
        linkSuggestionIndex = Math.max(0, Math.min(linkSuggestions.length - 1, linkSuggestionIndex + delta))
    }
    function acceptLinkSuggestion(index) {
        const candidate = linkSuggestions[index === undefined ? linkSuggestionIndex : index]
        if (!candidate || linkQueryStart < 0) return false
        const start = linkQueryStart, end = noteEditor.cursorPosition
        acceptingLink = true
        noteEditor.remove(start, end)
        noteEditor.insert(start, candidate.reference)
        noteEditor.cursorPosition = start + candidate.reference.length
        acceptingLink = false
        linkQueryStart = -1; linkQuery = ""; linkSuggestions = []
        flushNote()
        return true
    }
    function dismissLinkSuggestions() {
        linkDismissedAt = linkQueryStart
        linkQueryStart = -1; linkQuery = ""; linkSuggestions = []
    }
    // Markdown preview with each passage link made clickable. A "!" right
    // before one is escaped: "Wow!John 3:16" must not become an image.
    function linkedMarkdown(text) {
        const links = Array.from(bible.passageLinks(text))
        for (let i = links.length - 1; i >= 0; --i) {
            const link = links[i]
            let backslashes = 0
            while (text.charAt(link.start - 2 - backslashes) === "\\") ++backslashes
            const bang = text.charAt(link.start - 1) === "!" && backslashes % 2 === 0 ? "\\" : ""
            text = text.slice(0, link.start - bang.length) + bang + text.slice(link.start - bang.length, link.start)
                + "[" + link.text + "](omaword-passage:" + encodeURIComponent(link.reference) + ")"
                + text.slice(link.start + link.length)
        }
        return text
    }
    // A preview loads nothing an image or HTML in the text names (a web
    // address, a file): an image becomes a link to it, its alt text (else
    // "image") after a mark MarkdownQuotes draws as an image glyph, and
    // HTML shows as typed, its "<" escaped. Code spans, autolinks
    // (<https://…>), and a link destination in brackets stay as written.
    readonly property string previewImageMark: "\u2063"
    // Around a footnote's label, which MarkdownQuotes raises (Qt's Markdown has no footnotes).
    readonly property string previewNoteMark: "\u2064"
    readonly property var previewAutolink: /^<(?:[A-Za-z][A-Za-z0-9+.\-]{1,31}:[^\s<>]*|[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~\-]+@[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)*)>/
    function inertMarkdownLine(line) {
        let out = ""
        for (let i = 0; i < line.length;) {
            const c = line.charAt(i)
            if (c === "\\" && i + 1 < line.length) { out += line.substr(i, 2); i += 2; continue }
            if (c === "`") {
                // A code span runs to the next run of as many backticks; unmatched, they are text.
                let n = 0
                while (line.charAt(i + n) === "`") ++n
                let end = i + n
                for (let j = end; j < line.length;) {
                    let k = j
                    while (line.charAt(k) === "`") ++k
                    if (k - j === n) { end = k; break }
                    j = k > j ? k : j + 1
                }
                out += line.slice(i, end); i = end
                continue
            }
            if (c === "[" && line.charAt(i + 1) === "^") {
                const close = line.indexOf("]", i), label = close > 0 ? line.slice(i + 2, close) : ""
                if (label.length && !/\s/.test(label)) { out += previewNoteMark + label + previewNoteMark; i = close + 1; continue }
            }
            if (c === "!" && line.charAt(i + 1) === "[") {
                out += previewImageMark + "[" + (line.charAt(i + 2) === "]" ? "image" : "")
                i += 2
                continue
            }
            if (c === "<" && !previewAutolink.test(line.slice(i)) && !out.endsWith("](") && !/^ {0,3}\[[^\]]+\]:\s*$/.test(out)) {
                out += "\\<"; ++i
                continue
            }
            out += c; ++i
        }
        return out
    }
    // Emphasis written with underscores, written with asterisks: Qt's
    // Markdown underlines _this_. A run of underscores at a word's edge pairs
    // with the next of its length, as Markdown pairs them; code, escapes,
    // tags, and addresses are passed over.
    function starredLine(line) {
        if (line.indexOf("_") < 0) return line
        // Punctuation and symbols, by their ranges (this engine's expressions have no Unicode classes).
        const space = /\s/, mark = /[!-\/:-@\[-`{-~\u00A1-\u00BF\u00D7\u00F7\u2010-\u2027\u2030-\u205E\u2190-\u23FF\u3001-\u3003\u3008-\u3011]/
        const runs = []
        for (let i = 0; i < line.length;) {
            const c = line.charAt(i)
            if (c === "\\") { i += 2; continue }
            if (c === "`") {
                let n = 0
                while (line.charAt(i + n) === "`") ++n
                const close = line.indexOf("`".repeat(n), i + n)
                i = close < 0 ? i + n : close + n
                continue
            }
            if (c === "<" || (c === "(" && i > 0 && line.charAt(i - 1) === "]")) {
                const close = line.indexOf(c === "<" ? ">" : ")", i)
                if (close > 0 && (c === "(" || !space.test(line.slice(i, close)))) { i = close + 1; continue }
            }
            if (c === "h" && /^https?:\/\//.test(line.substr(i, 8))) {
                while (i < line.length && !space.test(line.charAt(i))) ++i
                continue
            }
            if (c !== "_") { ++i; continue }
            let n = 0
            while (line.charAt(i + n) === "_") ++n
            const before = i ? line.charAt(i - 1) : " ", after = line.charAt(i + n) || " "
            const left = !space.test(after) && (!mark.test(after) || space.test(before) || mark.test(before))
            const right = !space.test(before) && (!mark.test(before) || space.test(after) || mark.test(after))
            runs.push({ at: i, length: n, opens: left && (!right || mark.test(before)), closes: right && (!left || mark.test(after)) })
            i += n
        }
        const out = line.split(""), open = []
        for (const run of runs) {
            let closed = false
            if (run.closes) for (let k = open.length - 1; k >= 0 && !closed; --k) {
                if (open[k].length !== run.length) continue
                for (const paired of [open[k], run]) out.fill("*", paired.at, paired.at + paired.length)
                open.length = k
                closed = true
            }
            if (!closed && run.opens) open.push(run)
        }
        return out.join("")
    }
    // A Markdown preview's text: passage links, and a single Enter as a line
    // break (as GitHub comments and Obsidian take it). Qt keeps no trace of
    // where a quote starts or which blocks a hard break split, so zero-width
    // spaces mark them for MarkdownQuotes (QuoteBars), which reads and
    // removes them: one opening each quote's first line, one closing each
    // line a paragraph goes on from. Lines in tables and code keep
    // Markdown's rule. In a list item Qt would turn such a break into an
    // item, so a line the item goes on with joins the line before it across
    // a line separator (U+2028), which breaks the line within its block.
    // Each code block's first line is marked too, so one right after another
    // stands apart from it. A footnote is words with its label raised: its
    // reference, and its note where it is written, the lines under it with it.
    function previewMarkdown(text) {
        let lines = linkedMarkdown(text).split("\n")
        const fenceOpen = /^([ \t]*)(`{3,}|~{3,})/, fenceClose = /^[ \t]*(`{3,}|~{3,})[ \t]*$/
        const closes = function(line, opened) {
            const close = fenceClose.exec(line)
            return !!close && close[1].charAt(0) === opened.charAt(0) && close[1].length >= opened.length
        }
        const noteStart = /^( {0,3})\[\^([^\]\s]+)\]:[ \t]*(.*)$/
        for (let i = 0, inFence = ""; i < lines.length; ++i) {
            const opens = /^ {0,3}(`{3,}|~{3,})/.exec(lines[i])
            if (inFence) { if (closes(lines[i], inFence)) inFence = ""; continue }
            if (opens) { inFence = opens[1]; continue }
            const note = noteStart.exec(lines[i])
            if (!note) continue
            let words = note[3], next = i + 1
            for (; next < lines.length && /^(\t| {4})\s*\S/.test(lines[next]); ++next) {
                if (words.length) lines[next] = lines[next].trim()
                else { words = lines[next].trim(); lines[next] = null }
            }
            lines[i] = note[1] + previewNoteMark + note[2] + previewNoteMark + " " + words
            i = next - 1
        }
        lines = lines.filter(function(line) { return line !== null })
        const fence = /^ {0,3}(```|~~~)/, listMarker = /^ {0,3}([-*+]|\d{1,9}[.)])( +|$)/
        const delimiterRow = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/
        const content = function(line) { return line.replace(/^ {0,3}(?:> ?)*/, "") }
        // A line joined to the one before it (null) was words.
        const blank = function(line) { return line !== null && !content(line).trim().length }
        const startsBlock = /^(?:#{1,6}(?:\s|$)|>|```|~~~|\|)/
        let quoting = false, opening = false, fenced = "", listing = false, indentedCode = false, kept = -1, codeStart = -1
        for (let i = 0; i < lines.length; ++i) {
            // A fence, in a list item's indent too: code to the fence that closes it.
            if (fenced) {
                if (closes(lines[i], fenced)) fenced = ""
                else if (codeStart >= 0) {
                    const lead = Math.min(codeStart, /^[ \t]*/.exec(lines[i])[0].length)
                    lines[i] = lines[i].slice(0, lead) + "\u200b" + lines[i].slice(lead)
                }
                codeStart = -1
                continue
            }
            const opens = fenceOpen.exec(lines[i])
            if (opens && (fence.test(lines[i]) || listing)) {
                fenced = opens[2]
                codeStart = opens[1].length
                kept = -1
                continue
            }
            const wasCode = indentedCode
            // An indented code block: four spaces in (inside a quote, past its
            // marks), after a blank line or more code, outside a list.
            const inner = /^ {0,3}>/.test(lines[i]) ? content(lines[i]) : lines[i]
            indentedCode = !listing && /^(\t| {4})/.test(inner) && (indentedCode || i === 0 || blank(lines[i - 1]))
                || (indentedCode && blank(lines[i]))
            const line = !indentedCode ? starredLine(inertMarkdownLine(lines[i]))
                : wasCode || blank(lines[i]) ? lines[i] : lines[i].replace(/^(\t| {4})/, "$1\u200b")
            const marks = /^( {0,3}(?:> ?)+)/.exec(line), body = content(line)
            if (marks && !quoting) opening = true
            if (listMarker.test(body)) listing = true
            else if (!blank(line) && i > 0 && blank(lines[i - 1]) && !/^ {2,}/.test(body)) listing = false
            // What a list item goes on with, on the line after: the same block, a line down.
            if (listing && !marks && !quoting && !listMarker.test(body) && !blank(line) && kept >= 0 && i > 0 && !blank(lines[i - 1])
                    && !fence.test(lines[kept]) && !startsBlock.test(body.trim()) && !startsBlock.test(content(lines[kept]).trim())
                    && lines[kept].indexOf("|") < 0 && body.indexOf("|") < 0) {
                lines[kept] += "\u2028" + body.trim()
                lines[i] = null
                continue
            }
            let out = line
            if (marks && opening && line.length > marks[1].length) {
                out = marks[1] + "\u200b" + line.slice(marks[1].length)
                opening = false
            }
            // A blank line ends a quote; other lines continue it (lazily).
            quoting = !!marks || (quoting && line.trim().length > 0)
            const next = lines[i + 1]
            if (next !== undefined && !listing && !indentedCode && !blank(line) && !blank(next) && !fence.test(next) && !/^(\t| {4})/.test(body)
                    && body.indexOf("|") < 0 && !delimiterRow.test(content(next)) && !listMarker.test(content(next)))
                out = out.replace(/\s+$/, "") + "\u200b  "
            lines[i] = out
            kept = i
        }
        return lines.filter(function(line) { return line !== null }).join("\n")
    }
    function activateNoteLink(link) {
        if (link.startsWith("omaword-passage:")) followPassageLink(decodeURIComponent(link.substring(16)))
        else desktop.openExternal(link)
    }
    // alt enter: a passage link opens in the reader, a web address in the browser.
    function openNoteLinkAtCursor() {
        if (noteLinkAtCursor) return followPassageLink(noteLinkAtCursor.reference)
        if (noteUrlAtCursor.length) { desktop.openExternal(noteUrlAtCursor); return true }
        sounds.play("boundary")
        return false
    }
    // Keybindings → [[: types [[ at the editor's cursor, which opens the suggestions.
    function startNoteLink() {
        if (!notesOpen || !hasSelection) { rejected(); return }
        if (notePreview) notePreview = false
        noteEditor.forceActiveFocus()
        noteEditor.insert(noteEditor.cursorPosition, "[[")
    }
    // alt v: Write ↔ Preview, from the editor or anywhere in the Notes panel.
    // alt f: the open note's or the Desk's Markdown set evenly (MarkdownTidy),
    // as one step to undo; the page saves as for anything typed.
    function tidyPage() {
        if (deskOpen ? deskConflict : noteConflict) { rejected("Settle the change from another window first"); return }
        const editor = deskOpen ? deskEditor : noteEditor
        const caret = (deskOpen ? deskInk : noteInk).tidy(editor.cursorPosition)
        if (caret >= 0) editor.cursorPosition = caret
        notify(caret >= 0 ? "Formatting cleaned up" : "Nothing to clean up", true)
    }
    function toggleNotePreview() {
        if (!notesOpen || !hasSelection) { rejected(); return }
        if (notePreview) {
            notePreview = false
            noteEditor.forceActiveFocus()
        } else if (flushNote()) {
            notePreview = true
            notePreviewText.forceActiveFocus()
        }
    }
    // Opens a note's passage link as a History jump; Notes stays open on it.
    function followPassageLink(reference) {
        if (!flushNote()) return false
        const joined = bible.resolveReference(reference).note
        const from = beginJump()
        if (!bible.navigate(reference)) return false
        endJump(from)
        syncNote()
        pulseDestination()
        if (joined) notify(joined, true)
        return true
    }
    function openLinkedNote(row) {
        if (!row || !flushNote()) return false
        const from = beginJump()
        if (!bible.openTaggedPassage(row)) return false
        endJump(from)
        syncNote()
        pulseDestination()
        return true
    }
    // Notes → Linked from rows: the shared row menu on the linking note's passage.
    function openLinkedMenu(index, sceneX, sceneY) {
        const row = linkedFrom[index]
        if (!row) return
        linkedList.currentIndex = index
        // The menu names the list's keys (y, shift Y, d): the list holds the keyboard.
        linkedList.forceActiveFocus()
        contextMenu.show("linked", RowMenu.entries(app, { busy: bible.busy, scope: row,
            open: function() { app.openLinkedNote(row) } }), sceneX, sceneY)
    }
    // Tab from the note editor: the Linked from list takes the keyboard.
    function focusLinkedFrom() {
        if (!linkedFrom.length) { rejected("No other notes link here"); return }
        linkedList.currentIndex = Math.max(0, Math.min(linkedFrom.length - 1, linkedList.currentIndex))
        linkedList.forceActiveFocus()
    }
    property bool linkedFirstPending: false
    // Linked from list keys; `run` false only claims them (ShortcutOverride).
    function linkedKey(event, run) {
        const mods = event.modifiers & ~Qt.KeypadModifier
        const row = linkedFrom[linkedList.currentIndex]
        const plain = mods === Qt.NoModifier
        // After a lone g, any key but g completes nothing and is spent, as a
        // key after a waiting g is everywhere (gg is a two-key sequence).
        const modifierKey = [Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Meta].includes(event.key)
        if (linkedFirstPending && !modifierKey && !(plain && event.key === Qt.Key_G)) {
            if (run) { linkedFirstPending = false; event.accepted = true }
            return true
        }
        let action = null
        if (plain && (event.key === Qt.Key_J || event.key === Qt.Key_Down)) action = function() { app.moveLinked(1) }
        else if (plain && (event.key === Qt.Key_K || event.key === Qt.Key_Up)) action = function() { app.moveLinked(-1) }
        // gg (as in every list) or home: the first; a lone g waits for its second.
        else if (plain && event.key === Qt.Key_G) action = function() {
            if (app.linkedFirstPending) { app.linkedFirstPending = false; app.moveLinked(-linkedList.currentIndex) }
            else app.linkedFirstPending = true
        }
        else if (plain && event.key === Qt.Key_Home) action = function() { app.moveLinked(-linkedList.currentIndex) }
        else if ((mods === Qt.ShiftModifier && event.key === Qt.Key_G) || (plain && event.key === Qt.Key_End))
            action = function() { app.moveLinked(app.linkedFrom.length - 1 - linkedList.currentIndex) }
        else if (plain && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) action = function() { if (row) app.openLinkedNote(row); else app.rejected() }
        else if (plain && event.key === Qt.Key_Y) action = function() { app.copyScope(row) }
        else if (mods === Qt.ShiftModifier && event.key === Qt.Key_Y) action = function() { app.copyScope(row, true) }
        else if (plain && event.key === Qt.Key_D) action = function() { app.addToDesk(row) }
        else if ((plain && (event.key === Qt.Key_Escape || event.key === Qt.Key_Tab)) || event.key === Qt.Key_Backtab
                || (mods === Qt.ShiftModifier && event.key === Qt.Key_Tab) || (mods === Qt.ControlModifier && event.key === Qt.Key_Up))
            action = function() { noteEditor.forceActiveFocus() }
        else if ((plain && event.key === Qt.Key_Menu) || (mods === Qt.ShiftModifier && event.key === Qt.Key_F10))
            action = function() {
                const item = linkedRepeater.itemAt(linkedList.currentIndex)
                const at = app.sceneRowPoint(item)
                app.openLinkedMenu(linkedList.currentIndex, at.x, at.y)
            }
        if (!action) return false
        if (run) { event.accepted = true; action() }
        return true
    }
    function moveLinked(delta) {
        const next = linkedList.currentIndex + delta
        if (delta === 0 || next < 0 || next >= linkedFrom.length) { sounds.play("boundary"); return }
        linkedList.currentIndex = next
        // Keep the current row in view in the Notes pane.
        const row = linkedRepeater.itemAt(next)
        const view = notesScroll.contentItem as Flickable
        if (!row || !view) return
        const top = row.mapToItem(view.contentItem, 0, 0).y
        if (top < view.contentY) view.contentY = Math.max(0, top - 8)
        else if (top + row.height > view.contentY + view.height) view.contentY = Math.min(view.contentHeight - view.height, top + row.height - view.height + 8)
    }
    // Scroll keys for scrollable dialogs and panes: j k ↑ ↓ a line, pgup pgdn
    // a page, ctrl d/u half a page, home end the ends. Returns whether it acted.
    function scrollKey(flick, event) {
        if (!flick) return false
        const mods = event.modifiers & ~Qt.KeypadModifier
        const line = 40 * scale, page = Math.max(line, flick.height - line)
        let delta = null
        if (mods === Qt.NoModifier) {
            if (event.key === Qt.Key_J || event.key === Qt.Key_Down) delta = line
            else if (event.key === Qt.Key_K || event.key === Qt.Key_Up) delta = -line
            else if (event.key === Qt.Key_PageDown) delta = page
            else if (event.key === Qt.Key_PageUp) delta = -page
            else if (event.key === Qt.Key_Home) delta = -Infinity
            else if (event.key === Qt.Key_End) delta = Infinity
        } else if (mods === Qt.ControlModifier) {
            if (event.key === Qt.Key_D) delta = page / 2
            else if (event.key === Qt.Key_U) delta = -page / 2
        }
        if (delta === null) return false
        event.accepted = true
        const top = flick.originY, bottom = flick.originY + Math.max(0, flick.contentHeight - flick.height)
        const target = delta === Infinity ? bottom : delta === -Infinity ? top : flick.contentY + delta
        flick.contentY = Math.max(top, Math.min(bottom, target))
        return true
    }
    // Keeps the focused item inside a scrolled pane visible as focus moves (tab).
    function revealFocus(flick) {
        const focused = activeFocusItem
        if (!flick || !focused || !flick.contentItem || flick.height <= 0) return
        let inside = false
        for (let at = focused.parent; at; at = at.parent) if (at === flick.contentItem) { inside = true; break }
        if (!inside) return
        const margin = 12 * scale
        const y = focused.mapToItem(flick.contentItem, 0, 0).y
        const top = flick.originY, bottom = flick.originY + Math.max(0, flick.contentHeight - flick.height)
        let target = flick.contentY
        if (y + focused.height + margin > flick.contentY + flick.height) target = y + focused.height + margin - flick.height
        if (y - margin < target) target = y - margin
        flick.contentY = Math.max(top, Math.min(bottom, target))
    }
    // A key or row that cannot act sounds the error rather than doing nothing.
    // A key or row that cannot act: the error sound, and a short toast saying
    // why when there is a reason a reader can act on.
    // "2.9 MB"; the bytes are a catalog snapshot, so approximate.
    function wantsReimport(version) {
        const details = version ? catalogEntry(version.id) : null
        return !!details && !!details.sha256 && details.sha256 !== version.revision
    }
    function rejected(reason) {
        if (reason) { toastRefusal = true; notify(reason, true) }
        sounds.play("error")
    }
    // Why a catalog action cannot act right now ("" when it can, or when the
    // reason is only that the key belongs elsewhere).
    function unavailableReason(action) {
        if (typeof action === "string") action = actions.find(function(entry) { return entry.id === action })
        if (!action) return ""
        if (bible.busy) return "Wait for the import to finish"
        if (["highlight", "tags", "toggleDesk", "notes", "copy", "copyPlain", "compare", "peek"].includes(action.id) && !hasSelection)
            return "Select a verse first"
        if (action.id === "selectMark" && !hasSelection) return "Select a verse in a mark first"
        if (action.id === "swapEnds" && bible.ready) return "Nothing to swap: select a range first · " + keyText("visual") + " starts one"
        if (["noteLinkSuggest", "openNoteLink", "notePreview", "noteTidy", "noteKeepDraft", "noteUseSaved", "noteLinkedFrom"].includes(action.id) && !notesOpen && !deskOpen)
            return "Open a note first · " + keyText("notes")
        if (action.id === "noteLinkedFrom" && !linkedFrom.length) return "No other notes link here"
        if (action.id === "compare" && hasSelection && bible.versions.length < 2) return "Add another version to compare"
        if (action.id === "peek" && hasSelection) return "No footnotes on " + bible.passageReference(bible.book, bible.chapter, bible.cursorVerse)
        if (action.id === "words" && !hasSelection) return "Select a verse first"
        if (action.id === "undo" && !bible.canUndo) return "Nothing to undo"
        if (action.id === "redo" && !bible.canRedo) return "Nothing to redo"
        if (action.id === "openBeside" && bible.ready && bible.versions.length < 2) return "Add another version to read beside"
        if (action.id === "closeColumns" && bible.ready) return "No version is beside · " + keyText("openBeside") + " opens one"
        if (action.id === "switchPane" && bible.ready && !sidePanel.length) return "No side panel is open · " + keyText("annotations") + ", " + keyText("related") + ", " + keyText("desk") + ", or " + keyText("notes") + " opens one"
        if (action.id === "unfollow" && !following) return "No window follows this one · " + keyText("openBeside") + " opens a version beside it"
        if (action.id === "ribbon" && bible.ready && !bible.ribbon.versionId) return "No ribbon yet · " + keyText("placeRibbon") + " places it"
        if (action.id === "removeRibbon" && bible.ready && !bible.ribbon.versionId) return "No ribbon to remove"
        if (action.id === "reselect" && bible.ready && !earlierRange) return "No earlier selection"
        if (!bible.ready) return "Add a Bible version first"
        return ""
    }
    function textInputActive() {
        let item = activeFocusItem
        while (item) {
            if (item instanceof TextEdit) {
                if (!(item as TextEdit).readOnly) return true
            } else if (item instanceof TextInput) {
                if (!(item as TextInput).readOnly) return true
            }
            item = item.parent
        }
        return false
    }
    function syncNote() {
        if (!noteEditor) return
        if (noteConflict && (!noteScopeMatches || noteEditor.text !== bible.noteText)) return
        // A failed local save leaves the editor ahead of its last synced value.
        // Peer notifications must neither replace that draft nor authorize a save
        // over the peer's newer text. Local successful saves match the editor.
        if (!syncingNote && noteEditor.text !== loadedNoteText) {
            if (!noteScopeMatches || (bible.noteText !== loadedNoteText && bible.noteText !== noteEditor.text)) {
                noteConflict = true
                return
            }
            if (noteEditor.text !== bible.noteText) return
        }
        loadSavedNote()
    }
    function loadSavedNote() {
        syncingNote = true
        loadedNoteReference = bible.selectionReference
        loadedVersionId = bible.versionId
        loadedNoteText = bible.noteText
        if (noteEditor.text !== bible.noteText)
            noteEditor.text = bible.noteText
        noteConflict = false
        syncingNote = false
    }
    // Saves every draft in this window: Marks' note in place, the Desk, and Notes'.
    function flushNote() {
        noteSaveTimer.stop()
        if (!flushMarkNote() || !flushDesk()) return false
        if (syncingNote) return true
        syncNote()
        if (noteConflict) return false
        if (hasSelection && noteScopeMatches && noteEditor.text !== bible.noteText) {
            const scope = openedNoteActionScope
            attempting("save your note")
            bible.setNoteText(noteEditor.text)
            if (!bible.error.length) attempt = ""
            if (noteScopeMatches && noteEditor.text === bible.noteText) completeRangeAction(scope, true)
        }
        // Also advance the baseline when setNoteText was a no-op or emitted no signal.
        syncNote()
        return !noteConflict && noteEditor.text === loadedNoteText
    }
    function retryNote() {
        if (!hasSelection || !noteScopeMatches || bible.busy) return
        // Explicit user choice to replace the current saved text with this draft.
        loadedNoteText = bible.noteText
        noteConflict = false
        flushNote()
    }
    function readerFocus() { readerSurface.forceActiveFocus(); marginKeys = false }
    // A text drag puts the keyboard on the verse text it selects: the reader's.
    function textDragFocus(body) { body.forceActiveFocus(); marginKeys = false }
    // The next (or previous) item on the tab chain from `item`, or the error.
    function focusNext(item, forward) {
        const next = item.nextItemInFocusChain(forward)
        if (next && next !== item) next.forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason)
        else rejected()
    }
    function focusSetup() {
        if (!setupScroll.visible || dialogOpen) return
        if (setupVersions.count) setupVersions.forceActiveFocus(); else setupImport.forceActiveFocus()
    }
    // A conflict appearing in Notes puts the keyboard on its choices, unless
    // the note editor has it: typing is never interrupted. There ctrl s (save
    // my draft) and ctrl shift S (use saved text) resolve it, as the hint
    // row and the buttons' tooltips say.
    onNoteConflictChanged: if (noteConflict) Qt.callLater(function() {
        if (!app.noteConflict || !app.notesOpen || app.dialogOpen || noteEditor.activeFocus) return
        if (noteRetry.enabled) noteRetry.forceActiveFocus(); else noteUseSaved.forceActiveFocus()
    })
    readonly property bool canKeepDraft: noteConflict && noteScopeMatches && hasSelection && !bible.busy
    function keepNoteDraft() { if (canKeepDraft) retryNote(); else rejected() }
    function useSavedNote() { if (noteConflict) loadSavedNote(); else rejected() }
    function focusWithin(container) {
        for (let item = activeFocusItem; item; item = item.parent) if (item === container) return true
        return false
    }
    function restorePanelFocus() {
        // Recheck after popup teardown: a dispatched action may have opened a
        // new modal already. Never steal its focus from a delayed close signal.
        Qt.callLater(function() {
            if (app.dialogOpen || bible.busy) return
            if (app.modalOpen || bible.busy) return
            if (notesDrawer.shown && app.marginKeys) {
                if (app.deskOpen) { if (app.deskPreview) deskPreviewText.forceActiveFocus(); else deskEditor.forceActiveFocus() }
                else if (app.marksOpen) { if (!app.focusWithin(marksPanel)) app.focusSavedList() }
                else if (app.relatedOpen) { if (!tagsUi.focusInBody()) tagsUi.focusResults() }
                else if (app.commentaryOpen) commentaryUi.focusList()
                else if (app.hasSelection && !app.notePreview) noteEditor.forceActiveFocus()
                else if (app.hasSelection) notePreviewText.forceActiveFocus()
                else notesPanel.forceActiveFocus()
            } else app.readerFocus()
        })
    }
    function showFocusedError() {
        if (bible.focusMode && bible.error.length && !bible.busy) {
            errorDialog.message = bible.error
            errorDialog.open()
        }
    }
    // Margins (Margins.js): chapter outline on the left, margin notes on the
    // right. One space computation; notes win and may shift the column left,
    // the outline only takes what is left and never moves it. Both are off in
    // focus mode; entering it, they stay laid out while they fade out
    // (marginsLeaving), as the column glides to its centred place.
    readonly property real readerSideInset: reading.width < 700 ? 24 : 48
    // The text keeps clear of the chapter buttons at its edges, and of the
    // footer's stacked columns.
    readonly property real readerLeftInset: Math.max(readerSideInset, chapterNavReserve, footerSideInset)
    readonly property real readerRightInset: Math.max(readerSideInset, marginRightInset, footerSideInset)
    // A comfortable measure: 66 zeros of the reader's text (CSS 66ch), so the
    // column follows the Text size; plus the verse-number gutter.
    readonly property real readerMeasure: {
        readerMetrics.font // A function call alone would not follow the font.
        return Math.round(TypeScale.measure * readerMetrics.advanceWidth("0"))
    }
    readonly property real readerColumnWidth: columnsActive ? columnTextWidth + verseGutter + 9
        : Math.min(readerMeasure + verseGutter + 9, reading.width - readerLeftInset - readerRightInset)
    readonly property real readerNaturalX: columnsActive ? columnsX
        : Math.min((reading.width - readerColumnWidth) / 2, reading.width - readerRightInset - readerColumnWidth)
    // Versions read beside the one read, each in a column to its right
    // (ReaderColumn), while the window has room: `columnIds` are the versions
    // wanted (saved: what a new window opens with), `columnsShown` those of
    // them shown, as many as fit at half the measure each. Every column's
    // text is as wide, a gutter apart, the group centered; the outline and
    // margin notes give their room up (marginsAllowed).
    property var columnIds: []
    readonly property real columnGutter: Math.round(2.2 * readerBodySize)
    readonly property real columnMinText: Math.round(readerMeasure / 2)
    // Each text's width with `count` columns in all.
    function columnText(count) {
        return Math.floor((reading.width - readerLeftInset - readerRightInset - verseGutter - (count - 1) * columnGutter) / count)
    }
    readonly property var columnsWanted: {
        if (!bible.ready || !columnIds.length) return []
        const installed = Array.from(bible.versions).map(function(entry) { return entry.id })
        return columnIds.filter(function(id) { return id !== bible.versionId && installed.includes(id) })
    }
    readonly property var columnsShown: {
        let count = columnsWanted.length
        while (count > 0 && columnText(count + 1) < columnMinText) --count
        return columnsWanted.slice(0, count)
    }
    readonly property bool columnsActive: columnsShown.length > 0
    // Beside, each version's name stays at the top of its column.
    readonly property real columnLabelHeight: Math.round(24 * scale)
    // The words of the cursor verse each version beside words differently
    // from the one read (by version; "": the one read, against the first
    // beside): marked once the cursor rests.
    property var besideDiffers: ({})
    readonly property string differKey: columnsActive ? bible.versionId + ":" + bible.book + ":" + bible.chapter + ":" + bible.cursorVerse + ":" + columnsShown.join(",") : ""
    onDifferKeyChanged: { if (Object.keys(besideDiffers).length) besideDiffers = ({}); scheduleDiffers() }
    Timer { id: differTimer; objectName: "differTimer"; interval: 140; onTriggered: app.markDiffers() }
    function scheduleDiffers() { if (columnsActive) differTimer.restart() }
    function markDiffers() {
        const out = {}
        const verse = bible.cursorVerse, base = verse > 0 && !bible.crossChapterSelection ? verseText(verse) : ""
        for (let i = 0; base.length && i < columnRepeater.count; ++i) {
            const column = columnRepeater.itemAt(i) as ReaderColumn
            const text = column ? column.verseText(verse) : ""
            if (!text.length) continue
            out[column.versionId] = Array.from(bible.differingWords(base, text))
            if (out[""] === undefined) out[""] = Array.from(bible.differingWords(text, base))
        }
        besideDiffers = out
    }
    readonly property var primaryDifferRanges: {
        const out = []
        for (const span of besideDiffers[""] || []) {
            const range = charDocRange(bible.cursorVerse, span.start, span.length)
            if (range) out.push(range)
        }
        return out
    }
    // The columns made: one kept for each place, whatever version comes to
    // it, so a change makes or unmakes only the columns it adds or takes.
    ListModel { id: columnModel }
    onColumnsShownChanged: {
        for (let i = 0; i < columnsShown.length; ++i) {
            if (i >= columnModel.count) columnModel.append({ version: columnsShown[i] })
            else if (columnModel.get(i).version !== columnsShown[i]) columnModel.setProperty(i, "version", columnsShown[i])
        }
        if (columnModel.count > columnsShown.length) columnModel.remove(columnsShown.length, columnModel.count - columnsShown.length)
    }
    readonly property real columnTextWidth: Math.min(readerMeasure, columnText(columnsShown.length + 1))
    readonly property real columnsWidth: verseGutter + (columnsShown.length + 1) * columnTextWidth + columnsShown.length * columnGutter
    readonly property real columnsX: readerLeftInset + Math.max(0, (reading.width - readerLeftInset - readerRightInset - columnsWidth) / 2)
    // Whether one more column would fit beside those wanted (all of them shown).
    readonly property bool columnFits: columnsShown.length === columnsWanted.length && columnText(columnsShown.length + 2) >= columnMinText
    function setColumns(ids) {
        const installed = Array.from(bible.versions).map(function(entry) { return entry.id })
        const wanted = ids.filter(function(id, i) { return installed.includes(id) && ids.indexOf(id) === i })
        // Saved first: saving tells every backend, those of columns about to go too.
        bible.saveColumns(wanted)
        columnIds = wanted
    }
    function closeColumn(id, quiet) {
        if (!columnIds.includes(id)) return
        const name = versionShortName(id)
        setColumns(columnIds.filter(function(other) { return other !== id }))
        if (!quiet) notify("Closed " + name, true)
    }
    function closeColumns() {
        if (!columnsWanted.length) { rejected(unavailableReason("closeColumns")); return }
        setColumns([])
        notify("Closed the versions beside", true)
    }
    // A window opened beside another (WindowManager) reads its one version.
    function withoutColumns() { columnIds = [] }
    // The version read changed to one shown beside: the two change places.
    property string columnVersion: ""
    function swapColumn() {
        const before = columnVersion
        columnVersion = bible.versionId
        if (!before || before === bible.versionId || !columnIds.includes(bible.versionId)) return
        setColumns(columnIds.map(function(id) { return id === bible.versionId ? before : id }))
    }
    // A column's version name: Read here (the two change places) · Close · Open in a window.
    function openColumnMenu(id, sceneX, sceneY) {
        const name = versionShortName(id)
        contextMenu.show("column", [
            { id: "readHere", text: "Read " + name + " here", enabled: !bible.busy, run: function() { app.switchVersion(id) } },
            { id: "columnWindow", text: "Open in a window", enabled: !bible.busy, run: function() { app.openBeside(id, true) } },
            menuDivider,
            { id: "closeColumn", text: "Close", run: function() { app.closeColumn(id) } }
        ], sceneX, sceneY)
    }
    // A column's markers are its version's. A footnote is peeked at where it
    // is; a note or a tag opens with its version read here, at its passage.
    function openColumnMark(column, entry, sceneX, sceneY, lineHeight) {
        if (modalOpen || bible.busy) return
        if (entry.kind === "footnote") {
            const point = sceneX === undefined ? verseMenuPoint(entry.verse) : Qt.point(sceneX, sceneY)
            peekKind = "column"
            peekIndex = -1
            peekCard.rows = []
            peekCard.title = "Footnote " + footnoteMark(entry.caller) + " · " + column.backend.passageReference(bible.book, bible.chapter, entry.verse)
                + " · " + column.abbreviation
            peekCard.body = entry.text
            peekCard.show(point.x, point.y, lineHeight || 0)
            return
        }
        const scope = entry.scope
        if (!scope || !openLocation(Object.assign({}, scope, { versionId: column.versionId, position: 0 }))) return
        if (entry.kind === "tag") openPassageTags(bible.tagScope())
        else openNotes(true)
    }
    // The reading line: a line across the view that goes down it as the
    // chapter read is scrolled through, at the view's top at the chapter's
    // top and at its end at the chapter's end. Each version beside keeps the
    // same verse at it (ReaderColumn.place), so the verses there stand side
    // by side and both ends of every version can be reached, however much
    // longer one runs. {verse, fraction (how far into it), head (how far
    // through the header above the first verse; 1 from there on), share (how
    // far down the view the line is)}.
    property var readingLine: null
    function updateReadingLine() {
        if (!columnsActive) { if (readingLine) readingLine = null; return }
        const top = chapterTopY(), travel = chapterTravel()
        const share = travel > 0 ? Math.max(0, Math.min(1, (reading.contentY - top) / travel)) : 0
        const at = verseAtLine(reading.contentY + share * reading.height)
        const head = at.above > 0 ? Math.max(0, Math.min(1, 1 - at.above / Math.max(1, at.first - top))) : 1
        readingLine = { verse: at.verse, fraction: at.fraction, head: at.verse ? head : 0, share: share }
    }
    onColumnsActiveChanged: Qt.callLater(app.updateReadingLine)
    property bool marginsLeaving: false
    // The split the leaving margins keep (focus mode's layout has no
    // scrollbar or footer room to reserve).
    property var leavingSpace: null
    readonly property bool marginsAllowed: bible.ready && !columnsActive && (!focusLayout || marginsLeaving)
    // bible.marginNotes as the margins show it: toggling off lags by the notes'
    // fade-out (applyMarginNotes) so they leave before the reader slides back.
    property bool marginNotesOn: false // set from bible.marginNotes on completion, then by applyMarginNotes
    // The notes of the chapters shown (the one read, and those shown beside
    // it), one per annotation, with the first and last verses they cover
    // there: numbers, and keys "book:chapter:verse" (shownVerseSpans).
    readonly property var marginNoteEntries: {
        if (!marginsAllowed || !marginNotesOn) return []
        const byKey = {}, list = []
        const add = function(book, chapter, rows) {
            for (const row of Array.from(rows || [])) {
                for (const range of Array.from(row.noteRanges || [])) {
                    const key = [range.book, range.chapter, range.start, range.endBook, range.endChapter, range.end].join(":")
                    const verse = book + ":" + chapter + ":" + row.number
                    let entry = byKey[key]
                    if (!entry) {
                        entry = byKey[key] = { key: key, reference: range.reference, note: range.note || "", scope: range,
                            first: row.number, firstKey: verse, continuesBefore: !!range.continuesBefore }
                        list.push(entry)
                    }
                    entry.last = row.number
                    entry.lastKey = verse
                    entry.continuesAfter = !!range.continuesAfter
                }
            }
        }
        const beside = function(keys) { for (const key of keys) { const entry = app.contextData[key]; if (entry) add(entry.book, entry.chapter, entry.rows) } }
        beside(contextBefore)
        add(bible.book, bible.chapter, chapterRows)
        beside(contextAfter)
        return list
    }
    // bible.chapterOutline as the margin shows it: toggling off lags by the
    // outline's exit (applyOutline), so it leaves before its room goes.
    property bool outlineOn: false // set from bible.chapterOutline on completion, then by applyOutline
    readonly property var outlineHeadings: !marginsAllowed || !outlineOn ? []
        : bookWindow ? bookOutline
        : Array.from(chapterRows).filter(function(row) { return (row.heading || "").length > 0 })
            .map(function(row) { return { verse: row.number, text: row.heading } })
    // The whole book's outline: its chapters, each followed by its headings
    // (keys "chapter:verse", a chapter's verse 0), read once per book shown:
    // the book being read (in the whole Bible, the one at the reading line).
    readonly property int outlineBook: !bookWindow ? 0 : spanPlace ? spanPlace.book : bible.book
    readonly property var bookOutline: !bible.ready || !bible.textGeneration ? [] : outlineEntries(outlineBook)
    function outlineEntries(book) {
        const entries = []
        if (!book) return entries
        for (const chapter of Array.from(bible.bookOutline(book))) {
            entries.push({ key: chapter.chapter + ":0", book: book, chapter: chapter.chapter, verse: 0, text: chapter.title, level: 0 })
            for (const heading of Array.from(chapter.headings))
                entries.push({ key: chapter.chapter + ":" + heading.verse, book: book, chapter: chapter.chapter, verse: heading.verse, text: heading.text, level: 1 })
        }
        return entries
    }
    // Connector: "}" (braceWidth) after the text's right edge, an arrow, and a
    // "{" before the note text.
    readonly property real marginBraceWidth: 9 * readerScale
    readonly property real marginTextRight: marginSpace.columnX + readerColumnWidth - 9
    // Previous/next chapter buttons at the reader's outer edges, vertically
    // centred in the viewport. The text, the outline, and margin notes keep
    // clear of them at every width; each is gone where no chapter lies its way
    // (the Bible's first and last), and both hide in focus mode until the
    // pointer is over them (then, like the footer, their clicks wait 300 ms).
    // Mouse only: h and l are the keys.
    readonly property real chapterNavSize: 40 * controlScale
    readonly property real chapterNavEdge: 6 * controlScale
    readonly property real chapterNavReserve: chapterNavEdge + chapterNavSize + 6 * controlScale
    // The scrollbar's width is kept whether it shows or not (as the margins
    // keep it), so the next-chapter button stays put as it comes and goes:
    // in focus mode, or in a chapter short enough not to scroll.
    readonly property real chapterNavScrollbar: readerScrollbar.width
    // The chapters h / l open (across book boundaries), or null at the Bible's bounds.
    readonly property var chapterNeighbors: {
        const books = Array.from(bible.books)
        const at = books.findIndex(function(book) { return book.id === bible.book })
        if (at < 0) return { previous: null, next: null }
        function entry(book, chapter) { return { book: book.id, chapter: chapter, title: bible.passageReference(book.id, chapter) } }
        const chapters = Array.from(books[at].chapterNumbers || [])
        const index = chapters.indexOf(bible.chapter)
        let previous = null, next = null
        if (index > 0) previous = entry(books[at], chapters[index - 1])
        else if (at > 0) { const before = Array.from(books[at - 1].chapterNumbers || []); if (before.length) previous = entry(books[at - 1], before[before.length - 1]) }
        if (index >= 0 && index < chapters.length - 1) next = entry(books[at], chapters[index + 1])
        else if (at < books.length - 1) { const after = Array.from(books[at + 1].chapterNumbers || []); if (after.length) next = entry(books[at + 1], after[0]) }
        return { previous: previous, next: next }
    }
    // While margin notes are on, their room is kept in every chapter, notes
    // or not, and the scrollbar's width is reserved whether it shows or not:
    // the column stays put from chapter to chapter.
    readonly property var marginSpace: marginsLeaving && leavingSpace ? leavingSpace : Margins.space({
        width: reading.width, columnX: readerNaturalX, columnWidth: readerColumnWidth,
        minLeft: readerLeftInset, leftInset: Math.max(24 * readerScale, chapterNavReserve, footerSideInset),
        rightInset: Math.max(28 * readerScale, footerSideInset, marginRightInset),
        wantNotes: marginsAllowed && marginNotesOn && !(marginOpen && notesDocked), connectorWidth: marginConnectorWidth,
        notesMin: 170 * readerScale, notesPreferred: marginNotesPreferred, notesMax: 330 * readerScale,
        wantOutline: marginsAllowed && outlineOn, outlineGap: 12 * readerScale,
        outlineMin: 120 * readerScale, outlineMax: 220 * readerScale
    })
    readonly property real marginConnectorWidth: 3 * readerScale + 2 * marginBraceWidth + 34 * readerScale
    readonly property real marginNotesPreferred: 250 * readerScale
    readonly property real marginRightInset: chapterNavReserve + readerScrollbar.width
    // The outline's room is kept while it is on, headings or not (as margin
    // notes' is): it draws only in chapters with headings.
    readonly property bool outlineShown: marginSpace.outline.visible && outlineHeadings.length > 0
    // While margin notes show for this chapter, the reader drops its inline
    // note marks (Verse rails, Paragraph/Block brackets); other kinds stay.
    readonly property bool inlineNoteMarks: !marginSpace.notes.visible
    readonly property real marginNotePixelSize: TypeScale.size(readerBodySize, TypeScale.note)
    readonly property real marginNoteLineHeight: Math.round(marginNotePixelSize * 1.45)
    // Content-space verse spans {number, top, bottom} (reader column coordinates)
    // and the placed notes, refreshed after layout changes.
    property var verseExtents: []
    property var marginLayout: []
    Timer { id: marginTimer; interval: 0; onTriggered: app.updateMargins() }
    onMarginSpaceChanged: scheduleMargins()
    onMarginNoteEntriesChanged: scheduleMargins()
    onMarginNoteLineHeightChanged: scheduleMargins()
    Connections {
        target: bible
        function onVersesChanged() { app.scheduleMargins() }
    }
    // Another chapter (or version) ends margin motion at once.
    readonly property string marginChapterKey: bible.versionId + ":" + bible.book + ":" + bible.chapter
    onMarginChapterKeyChanged: settleMargins()
    // An actual toggle only: every preference shares one notify signal.
    readonly property bool observedMarginNotes: bible.marginNotes
    onObservedMarginNotesChanged: applyMarginNotes(observedMarginNotes)
    readonly property bool observedOutline: bible.chapterOutline
    onObservedOutlineChanged: applyOutline(observedOutline)
    // Toggling margin notes slides the reader to make or return room, and fades
    // the notes in/out; resizes, chapter changes, range editing, and Disable
    // animations jump (settleMargins).
    readonly property int marginSlideMs: reduceMotion ? 0 : 100
    property real marginSlideOffset: 0
    // Where the column rests: the margins' split, or centred while margins
    // that focus mode turned off still fade out.
    readonly property real columnTargetX: marginsLeaving ? readerNaturalX : marginSpace.columnX
    // Margins shown when a motion starts move with the column, never apart
    // from their text; hidden ones fade in where they settle.
    property bool marginsAttached: false
    readonly property real marginDrift: marginsAttached ? columnTargetX + marginSlideOffset - marginSpace.columnX : 0
    // How far the column's text reaches past the margins' edge for it: a
    // column still gliding into place beside margins that wait there.
    readonly property real marginCover: Math.max(0, columnTargetX + marginSlideOffset - marginDrift - marginSpace.columnX)
    // Margin opacity: the notes' own toggle times focus mode's fade of both margins.
    property real marginNotesLevel: 1
    property real marginFocusLevel: 1
    // The outline's own toggle: it slides in from the left as it fades in,
    // and leaves the same way, quicker (as a side panel does).
    property real outlineLevel: 1
    NumberAnimation { id: outlineFade; objectName: "outlineFade"; target: app; property: "outlineLevel"
        onFinished: if (app.outlineLevel === 0) app.slideMarginsTo(app.marginNotesOn, false) }
    NumberAnimation { id: marginSlide; objectName: "marginSlide"; target: app; property: "marginSlideOffset"; to: 0; duration: app.marginSlideMs; easing.type: Easing.OutCubic
        onFinished: if (!app.marginsLeaving) app.marginsAttached = false }
    NumberAnimation { id: marginFade; target: app; property: "marginNotesLevel"; duration: app.marginSlideMs; easing.type: Easing.OutCubic
        onFinished: if (app.marginNotesLevel === 0) app.slideMarginsTo(false) }
    // Focus mode: the margins' exit (quick and subtle, like a panel's) and entrance.
    NumberAnimation { id: marginExit; objectName: "marginExit"; target: app; property: "marginFocusLevel"; to: 0; duration: app.panelExitMs; easing.type: Easing.InQuad
        onFinished: { app.marginsLeaving = false; app.marginsAttached = false } }
    NumberAnimation { id: marginEnter; objectName: "marginEnter"; target: app; property: "marginFocusLevel"; to: 1; duration: app.marginSlideMs; easing.type: Easing.OutCubic }
    // Focus mode's reflow holds the reading verse in place, which would move
    // the chapter title above it by what changed between them (headings going
    // or coming): it is held by as much (titleHold), let go with the reader's
    // slide (its duration and easing), so it moves only as the text scrolls.
    property real titleHold: 0
    NumberAnimation { id: titleSettle; objectName: "titleSettle"; target: app; property: "titleHold"; to: 0; duration: app.slideMs; easing.type: Easing.OutCubic }
    // Focus mode drops the footer's room, re-centring the chapter buttons:
    // they glide there with the column.
    property real chapterNavShift: 0
    NumberAnimation { id: chapterNavGlide; objectName: "chapterNavGlide"; target: app; property: "chapterNavShift"; to: 0; duration: app.marginSlideMs; easing.type: Easing.OutCubic }
    // Margin notes (and the outline, when given) on or off, the column gliding
    // from where it was to its new place.
    function slideMarginsTo(on, outline) {
        const before = readerColumn.x
        marginNotesOn = on
        if (outline !== undefined) outlineOn = outline
        marginSlide.stop()
        marginSlideOffset = reduceMotion ? 0 : before - columnTargetX
        if (marginSlideOffset !== 0) marginSlide.start()
    }
    function applyMarginNotes(on) {
        marginFade.stop()
        if (on === marginNotesOn && !(on && marginNotesLevel < 1)) return
        if (reduceMotion || !marginSpace.notes.visible && !on) {
            marginNotesLevel = 1; slideMarginsTo(on); return
        }
        if (on) {
            if (!marginNotesOn) marginNotesLevel = 0
            slideMarginsTo(true)
            marginFade.to = 1; marginFade.start()
        } else { marginFade.to = 0; marginFade.start() }
    }
    function applyOutline(on) {
        outlineFade.stop()
        if (on === outlineOn && !(on && outlineLevel < 1)) return
        if (reduceMotion || !marginSpace.outline.visible && !on) {
            outlineLevel = 1; slideMarginsTo(marginNotesOn, on); return
        }
        if (on && !outlineOn) { outlineLevel = 0; slideMarginsTo(marginNotesOn, true) }
        outlineFade.to = on ? 1 : 0
        outlineFade.duration = on ? panelEnterMs : panelExitMs
        outlineFade.easing.type = on ? Easing.OutCubic : Easing.InCubic
        outlineFade.start()
    }
    // Margin motion ends at once: resizes, chapter changes, range editing.
    function settleMargins() {
        if (marginFade.running) { marginFade.stop(); marginNotesLevel = marginFade.to; if (!marginNotesLevel) marginNotesOn = false }
        if (outlineFade.running) { outlineFade.stop(); outlineLevel = outlineFade.to; if (!outlineLevel) outlineOn = false }
        if (marginExit.running) { marginExit.stop(); marginFocusLevel = 0; marginsLeaving = false }
        if (marginEnter.running) { marginEnter.stop(); marginFocusLevel = 1 }
        marginSlide.stop(); marginSlideOffset = 0; marginsAttached = false
        chapterNavGlide.stop(); chapterNavShift = 0
        titleSettle.stop(); titleHold = 0
    }
    Connections {
        target: reading
        function onHeightChanged() { app.scheduleMargins() }
    }
    function scheduleMargins() {
        if (readerInitialized) marginTimer.restart()
        if (charMode) charReapplyTimer.restart()
    }
    function measureVerses() {
        const block = blockLoader.item as BlockReader
        const out = []
        if (block) {
            const offset = block.body.mapToItem(readerColumn, 0, 0).y
            for (const extent of block.verseExtents())
                out.push({ number: extent.number, top: offset + extent.top, bottom: offset + extent.bottom })
        } else {
            for (let i = rowsFirst; i < Math.min(rowsEnd, verseRows.length); ++i) {
                const item = rowItem(i) as VerseItem
                if (!item) continue
                out.push({ number: verseRows[i], top: verseHost.y + item.y + item.textOffset, bottom: verseHost.y + item.y + item.textOffset + item.textHeight })
            }
        }
        return out
    }
    // measureVerses for one verse (null when it is not laid out).
    function measureVerse(number) {
        const block = blockLoader.item as BlockReader
        if (block) {
            const extent = block.verseExtent(number)
            const offset = extent ? block.body.mapToItem(readerColumn, 0, 0).y : 0
            return extent ? { number: number, top: offset + extent.top, bottom: offset + extent.bottom } : null
        }
        const item = rowItem(verseOrder(number)) as VerseItem
        return item ? { number: number, top: verseHost.y + item.y + item.textOffset, bottom: verseHost.y + item.y + item.textOffset + item.textHeight } : null
    }
    // Margins measure only while one is shown; `{`/`}` measure on demand.
    readonly property bool marginsMeasured: (marginSpace.notes.visible && marginNoteEntries.length > 0) || outlineShown
    onMarginsMeasuredChanged: scheduleMargins()
    function updateMargins() {
        if (!bible.ready || !marginsMeasured) {
            if (verseExtents.length) verseExtents = []
            if (marginLayout.length) marginLayout = []
            return
        }
        layOutReader()
        const extents = measureVerses()
        verseExtents = extents
        if (!marginSpace.notes.visible) { if (marginLayout.length) marginLayout = []; return }
        const entries = marginNoteEntries
        const spans = {}
        for (const verse of shownVerseSpans(extents)) spans[verse.key] = verse
        const span = function(first, last) {
            const a = spans[first], z = spans[last]
            return a && z ? { top: a.top, bottom: z.bottom } : null
        }
        const items = [], keys = []
        for (let i = 0; i < entries.length; ++i) {
            const passage = span(entries[i].firstKey, entries[i].lastKey)
            const delegate = marginRepeater.itemAt(i)
            if (!passage || !delegate) continue
            items.push({ top: passage.top, bottom: passage.bottom, lines: Math.max(1, delegate.naturalLines), lineHeight: marginNoteLineHeight, pad: 0 })
            keys.push(entries[i])
        }
        const placed = Margins.place(items, {
            viewport: Math.max(1, reading.height - floatingSafety), gap: Math.round(marginNoteLineHeight * 0.6),
            upMax: marginNoteLineHeight, bounds: { top: 0, bottom: readerColumn.height }
        })
        // Paragraph layouts share lines between neighbouring passages; their
        // "}" braces split such a shared line instead of overlapping.
        const braces = items.map(function(item) { return { top: item.top, bottom: item.bottom } })
        const byTop = braces.map(function(brace, i) { return i }).sort(function(a, b) { return braces[a].top - braces[b].top || a - b })
        for (let n = 1; n < byTop.length; ++n) {
            const previous = braces[byTop[n - 1]], current = braces[byTop[n]]
            if (current.top < previous.bottom && current.top > previous.top && current.bottom > previous.bottom) {
                const split = (current.top + previous.bottom) / 2
                previous.bottom = split; current.top = split
            }
        }
        const layout = placed.map(function(place, i) {
            const note = { top: place.y, bottom: place.y + place.height }
            const passage = braces[i]
            return Object.assign({ key: keys[i].key, reference: keys[i].reference, passageTop: passage.top, passageBottom: passage.bottom,
                naturalLines: items[i].lines, tips: Margins.tips(note, passage, { inset: 3 * readerScale, noteLines: place.lines, passageLine: readerLineHeight }) }, place)
        })
        // Unchanged placements keep their connectors' paint.
        if (JSON.stringify(layout) !== JSON.stringify(marginLayout)) marginLayout = layout
    }
    function marginPlacement(key) { return marginLayout.find(function(place) { return place.key === key }) || null }
    // Plain note text with exact passage links (as in the Notes preview).
    function marginNoteHtml(text) {
        const escape = function(part) { return part.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\n/g, "<br>") }
        const links = Array.from(bible.passageLinks(text)).sort(function(a, b) { return a.start - b.start })
        let out = "", at = 0
        for (const link of links) {
            if (link.start < at) continue
            out += escape(text.slice(at, link.start)) + '<a href="omaword-passage:' + encodeURIComponent(link.reference) + '">' + escape(link.text) + "</a>"
            at = link.start + link.length
        }
        return out + escape(text.slice(at))
    }
    function openMarginNote(entry) {
        if (!entry || modalOpen || bible.busy) return
        openNoteScope(entry.scope)
    }
    function openMarginNoteMenu(entry, sceneX, sceneY) {
        if (!entry || modalOpen || bible.busy) return
        openMarkerMenu([entry.scope], "note", function() { app.openMarginNote(entry) }, sceneX, sceneY)
    }
    function followMarginLink(link) {
        if (modalOpen || bible.busy) return
        if (link.startsWith("omaword-passage:")) jump(decodeURIComponent(link.substring(16)))
        else desktop.openExternal(link)
    }
    // Whether the cursor's verse is being read: on screen where the view is
    // going (a slide's end, not the frames on its way), or a step still
    // placing itself (moveVerse brings it into view), so the outline never
    // flicks back to a section the view only passes.
    function cursorRead(extents, top, available) {
        if (!hasSelection || bible.crossChapterSelection) return false
        if (viewAnchor !== null) return true
        const cursor = extents.find(function(e) { return e.number === bible.cursorVerse })
        return !!cursor && cursor.bottom > top && cursor.top < top + available
    }
    // The section being read: the cursor's while it is read, otherwise the
    // one at a reading line a quarter down the viewport.
    function readingVerse() {
        const available = Math.max(1, reading.height - floatingSafety)
        const top = readerTargetY()
        const extents = verseExtents
        if (cursorRead(extents, top, available)) return bible.cursorVerse
        const line = top + 0.25 * available
        let verse = bible.verses.length ? bible.verses[0].number : 0
        for (const extent of extents) if (extent.top <= line) verse = extent.number
        return verse
    }
    readonly property var outlineCurrent: {
        const watch = [reading.contentY, verseExtents, bible.cursorVerse, bible.selectedStart, contextData]
        if (!watch || !outlineHeadings.length) return 0
        return bookWindow ? bookSection() : Margins.sectionOf(outlineHeadings, readingVerse())
    }
    // Where the span is being read, kept while its outline shows (which
    // names that book, and its section there).
    readonly property var spanPlace: {
        const watch = [reading.contentY, verseExtents, bible.cursorVerse, bible.selectedStart, contextData]
        return watch && bookWindow && marginsAllowed && outlineOn ? bookReadingPlace() : null
    }
    // The whole book's section being read ("chapter:verse" of its outline):
    // the cursor's while it is on screen, otherwise the one at a reading line
    // a quarter down the viewport, in whichever chapter shown it falls.
    function bookSection() {
        const place = spanPlace || bookReadingPlace()
        let key = place.chapter + ":0"
        for (const entry of outlineHeadings) if (entry.chapter === place.chapter && entry.verse > 0 && entry.verse <= place.verse) key = entry.key
        return key
    }
    // Where the span is being read: {book, chapter, verse}, as readingVerse().
    // `extents`: the chapter read's, measured now (else as the margins have them).
    function bookReadingPlace(extents) {
        const verseExtents = extents || app.verseExtents
        const available = Math.max(1, reading.height - floatingSafety)
        const top = readerTargetY(), line = top + 0.25 * available
        if (cursorRead(verseExtents, top, available)) return { book: bible.book, chapter: bible.chapter, verse: bible.cursorVerse }
        const tops = shownChapterTops()
        let at = tops[0]
        for (const entry of tops) if (entry.y <= line) at = entry
        let verse = 0
        if (at.item) { const within = line - at.item.y; for (const extent of at.item.verseExtents()) if (extent.top <= within) verse = extent.number }
        else for (const extent of verseExtents) if (extent.top <= line) verse = extent.number
        return at.item ? { book: at.item.book, chapter: at.item.chapterNumber, verse: verse } : { book: bible.book, chapter: bible.chapter, verse: verse }
    }
    // The whole book's { }: between its sections across chapters, each
    // chapter's top among them (where no heading opens it), as jumps.
    function bookHeadingStep(direction, count) {
        if (!marginsMeasured) { layOutReader(); verseExtents = measureVerses() }
        const here = bookReadingPlace()
        const outline = here.book === outlineBook ? bookOutline : outlineEntries(here.book)
        // A chapter's top stands at its first verse (1, as most begin).
        const stops = [], key = function(chapter, verse) { return chapter * 1000 + Math.max(1, verse) }
        for (const entry of outline) {
            if (entry.verse === 0 && outline.some(function(other) { return other.chapter === entry.chapter && other.verse === 1 })) continue
            stops.push({ verse: key(entry.chapter, entry.verse), entry: entry })
        }
        if (!stops.length) { rejected(); return }
        const step = Margins.headingStep(stops, key(here.chapter, here.verse), direction, count, stops[0].verse)
        if (step.moved) outlineJump(stops.find(function(stop) { return stop.verse === step.verse }).entry)
        if (step.moved && !step.short) return
        // The whole Bible goes on into the next book, or back into the last chapter of the one before.
        const order = readingOrder(), edge = order.index[here.book + ":" + (direction > 0 ? outline[outline.length - 1] : outline[0]).chapter]
        const beyond = bible.readingSpan === "bible" && !step.moved ? order.list[edge + direction] : null
        if (beyond) { openChapter(beyond.book, beyond.chapter); return }
        sounds.play("boundary")
        notify(direction > 0 ? "No more headings below" : "Already at the top of " + bookName(here.book), true)
    }
    // An outline entry: a heading selected and brought to the top, as a
    // jump; in the whole book, a chapter (its first verse) or a heading of
    // another chapter too.
    function outlineJump(entry) {
        if (!bookWindow || (entry.book === bible.book && entry.chapter === bible.chapter)) {
            if (entry.verse) jumpToHeading(entry.verse)
            else if (bible.verses.length) jumpToHeading(bible.verses[0].number)
            return
        }
        if (!entry.verse) { openChapter(entry.book, entry.chapter); return }
        if (!bible.ready || !flushNote()) return
        const from = beginJump()
        bible.selectThrough(entry.book, entry.chapter, entry.verse, false)
        if (bible.book !== entry.book || bible.chapter !== entry.chapter || bible.cursorVerse !== entry.verse) return
        endJump(from)
        pulseDestination()
    }
    // The outline's title: the chapter's top; in the whole book, the book's first chapter.
    function outlineTop() {
        if (!bookWindow) { if (bible.verses.length) jumpToHeading(bible.verses[0].number); return }
        const chapters = Array.from(bible.chaptersForBook(outlineBook))
        if (chapters.length) outlineJump({ book: outlineBook, chapter: chapters[0], verse: 0 })
    }
    // A book of the version read (bible.books), or null.
    function bookEntry(book) { return Array.from(bible.books).find(function(entry) { return entry.id === book }) || null }
    // The parts of the footer's passage ("John 3:16"), where it is in the
    // chapter read: what its text is up to the chapter, and through it (a
    // click on the chapter lists the book's chapters); "" for what is not.
    function passageCrumb(reference) {
        const none = { plain: "", bookText: "", chapterText: "" }
        if (!bible.ready || !reference) return none
        const book = bookName(bible.book), chapter = String(bible.chapter), prefix = book + " " + chapter
        if (!book || (reference !== prefix && !reference.startsWith(prefix + ":"))) return none
        return { plain: reference, bookText: book + " ", chapterText: prefix }
    }
    function bookName(book) {
        const found = bookEntry(book)
        return found ? found.name : ""
    }
    // `{` / `}`: previous/next section heading (counts), a History jump. `{`
    // ends at the chapter top (its first verse, scrolled to the top), also in
    // chapters and versions without headings.
    function headingStep(direction, count) {
        if (bookWindow) { bookHeadingStep(direction, count); return }
        const headings = !bible.hasHeadings ? [] : Array.from(bible.verses)
            .filter(function(row) { return (row.heading || "").length > 0 })
            .map(function(row) { return { verse: row.number } })
        if (direction > 0 && !headings.length) {
            sounds.play("boundary")
            notify(bible.hasHeadings ? "No headings in " + bible.passage
                : bible.versionAbbreviation + " has no section headings", true)
            return
        }
        if (!marginsMeasured) { layOutReader(); verseExtents = measureVerses() }
        const from = hasSelection && !bible.crossChapterSelection ? bible.cursorVerse : readingVerse()
        const top = bible.verses.length ? bible.verses[0].number : 0
        const step = Margins.headingStep(headings, from, direction, count, top)
        if (step.moved) jumpToHeading(step.verse)
        // Scrolled away from the top while the first verse is current.
        else if (direction < 0 && from === top && reading.contentY > 1) jumpToHeading(top)
        else if (direction < 0) {
            sounds.play("boundary")
            notify("Already at the top of " + bible.passage, true)
        }
        if (direction > 0 && step.short) {
            sounds.play("boundary")
            notify("No more headings below", true)
        }
    }
    function jumpToHeading(verse) {
        if (!bible.ready || !flushNote()) return
        const jump = beginJump()
        selectVerse(verse, false)
        if (bible.cursorVerse !== verse) return
        endJump(jump)
        Qt.callLater(function() { app.scrollToVerse(verse, true) })
        pulseDestination()
    }
    property bool toastInFocus: false
    // A toast stays as long as it takes to read: two seconds for a few
    // words, longer for a sentence, never more than seven.
    function toastDuration(message) { return Math.max(2000, Math.min(7000, 1200 + 55 * String(message).length)) }
    // A toast that follows a change of marks names the key that undoes it;
    // one for a key that could not act (rejected) reads as a refusal.
    property bool toastRefused: false
    property bool toastUndoable: false
    property string toastUndoLabel: ""
    readonly property color refusalInk: desktop.color1 !== undefined && desktop.color1.valid ? desktop.color1 : desktop.foreground
    property bool toastRefusal: false
    function notify(message, inFocus) {
        toastInFocus = !!inFocus
        toastRefused = toastRefusal
        toastRefusal = false
        toastUndoable = !toastRefused && bible.canUndo && bible.undoLabel !== toastUndoLabel
        toastUndoLabel = bible.canUndo ? bible.undoLabel : ""
        toast.text = message; toastTimer.interval = toastDuration(message); toastTimer.restart()
    }
    // The first sound effect anyone hears says how to turn them off, after the
    // message of the action that made it (most notify just before they play).
    Connections {
        target: sounds
        function onIntroduced() {
            if (!app.active) return
            const introduction = "Sound effects · " + app.keyText("soundEffects") + " turns them off"
            app.notify(toastTimer.running && toast.text.length ? toast.text + "\n" + introduction : introduction, true)
        }
    }
    // See also for one verse (a footnote's, from Peek), selecting it first.
    function seeAlsoForVerse(verse) {
        if (!bible.ready || bible.busy || modalOpen) return
        if (bible.selectedStart !== verse || bible.selectedEnd !== verse || bible.crossChapterSelection) selectVerse(verse, false)
        if (bible.cursorVerse !== verse) return
        if (sidePanel === "related" || leaveSidePanel("related")) tagsUi.openRelated()
    }
    // Peek (PeekCard): a footnote read where it is (a marker's click, or i on
    // the cursor verse; ↑ ↓ step through the chapter's notes in the card),
    // or the selection in every version (c, Compare).
    property string peekKind: "footnote"
    property int peekIndex: -1
    readonly property var peekNote: peekIndex >= 0 ? chapterFootnotes[peekIndex] || null : null
    function peekFootnote(verse, seq, sceneX, sceneY, lineHeight) {
        if (!bible.ready || bible.busy || modalOpen) return
        const index = chapterFootnotes.findIndex(function(note) { return note.verse === verse && note.seq === seq })
        if (index < 0) { rejected(); return }
        const point = sceneX === undefined ? verseMenuPoint(verse) : Qt.point(sceneX, sceneY)
        peekKind = "footnote"
        peekCard.rows = []
        showPeekNote(index)
        peekCard.show(point.x, point.y, lineHeight || 0)
    }
    function peekVerseFootnotes() {
        const note = chapterFootnotes.find(function(note) { return note.verse === bible.cursorVerse })
        if (!note) { rejected(unavailableReason("peek")); return }
        peekFootnote(note.verse, note.seq)
    }
    function showPeekNote(index) {
        const notes = chapterFootnotes
        peekIndex = index
        const note = notes[index]
        peekCard.title = (note.kind === "fe" ? "Endnote " : "Footnote ") + footnoteMark(note.caller) + " · " + bible.passageReference(bible.book, bible.chapter, note.verse)
            + (notes.length > 1 ? " · " + (index + 1) + " of " + notes.length : "")
        peekCard.body = note.text
    }
    function peekParts() {
        if (peekKind === "compare") {
            const row = compareRows[compareRow]
            const ready = peekCard.opened && !!row && !bible.busy
            const copy = hasSelection ? ["Y", "copy", function() { app.copyCompared(false) }, ready && row.available] : null
            if (compareForBeside) return [["Return", "open beside", app.compareBeside, ready && !row.active],
                ["Shift+Return", "in a window", function() { app.compareBeside(true) }, ready && !row.active], copy]
            return [["Return", "switch", app.switchToCompared, ready && row.available && !row.active], copy,
                ["O", "beside", app.compareBeside, ready && !row.active]]
        }
        if (peekKind === "column") return [["Y", "copy", app.copyPeek, peekCard.opened && !bible.busy]]
        if (peekKind === "words") return [[["H", "L"], "word"], ["Return", "study", app.openWordStudy, peekCard.opened && !!wordRows[compareRow] && !!wordRows[compareRow].strongs],
            ["Y", "copy", app.copyWord, peekCard.opened], moreHint]
        if (peekKind === "wordVerses") return [["Return", "open", app.openWordVerse, peekCard.opened && !!wordStudy && !!wordStudy.rows[compareRow] && !!wordStudy.rows[compareRow].scope],
            ["Backspace", "words", app.closeWordStudy, peekCard.opened], ["Y", "copy", app.copyWord, peekCard.opened], moreHint]
        const ready = peekCard.opened && !!peekNote && !bible.busy
        return [["Return", "see also", app.seeAlsoFromPeek, ready], ["Y", "copy", app.copyPeek, ready],
            chapterFootnotes.length > 1 ? [["Up", "Down"], "notes"] : null]
    }
    // Compare (c): the selection's text in every installed version, in a peek
    // under it; j k choose a version, y copies it (shift Y plain), enter
    // switches to it at the same passage.
    property var compareRows: []
    property int compareRow: 0
    onCompareRowChanged: peekCard.currentRow = compareRow
    // Compare (c): the selection's text in every installed version, the
    // words another version does not share with the one read at full ink
    // and the rest muted (`differs`). Opened to read one beside (shift C,
    // `beside`), it lists the other versions, with the selection's text
    // where there is one, and enter opens the highlighted one beside.
    property bool compareForBeside: false
    function openCompareCard(beside) {
        compareForBeside = !!beside
        if (!beside && !actionAvailable("compare")) { rejected(unavailableReason("compare")); return }
        const rows = hasSelection ? Array.from(bible.compareVersions(bible.tagScope()))
            : Array.from(bible.versions).map(function(version) {
                return { versionId: version.id, abbreviation: version.abbreviation || version.name, active: !!version.active,
                    available: true, text: "", reference: "" }
            })
        compareRows = beside ? rows.filter(function(row) { return !row.active }) : rows
        if (compareRows.length < (beside ? 1 : 2)) { rejected(unavailableReason(beside ? "openBeside" : "compare")); return }
        // (To read one beside: the first not beside yet.)
        const fresh = beside ? compareRows.findIndex(function(row) { return row.available && !app.columnsShown.includes(row.versionId) }) : -1
        const first = fresh >= 0 ? fresh : compareRows.findIndex(function(row) { return !row.active && row.available })
        compareRow = first >= 0 ? first : 0
        peekKind = "compare"
        peekCard.title = beside ? "Open beside" + (hasSelection ? " · " + bible.selectionReference : "")
            : "Compare · " + bible.selectionReference + " · " + compareRows.length + " versions"
        peekCard.body = ""
        peekCard.rows = compareRows.map(function(row) {
            return { title: row.abbreviation + (row.active ? " · reading" : app.columnsShown.includes(row.versionId) ? " · beside" : "")
                    + (row.available && row.reference && row.reference !== bible.selectionReference ? " · " + row.reference : ""),
                text: row.available ? row.text : "Not in this version", muted: !row.available,
                differs: row.differs === undefined ? undefined : Array.from(row.differs) }
        })
        peekCard.currentRow = compareRow
        const point = verseMenuPoint(bible.selectedEnd || bible.cursorVerse)
        peekCard.show(point.x, point.y, 0)
    }
    function stepCompared(delta) {
        const next = compareRow + delta
        if (next < 0 || next >= peekCard.rows.length) { sounds.play("boundary"); return }
        compareRow = next
    }
    function copyCompared(plainText) {
        const row = compareRows[compareRow]
        if (!row || !row.available) { rejected(row ? "Not in " + row.abbreviation : ""); return }
        if (!hasSelection) { rejected(unavailableReason("copy")); return }
        const scope = Object.assign({}, bible.tagScope(), { versionId: row.versionId })
        if (!bible.copyScope(scope, !!plainText).length) { rejected(); return }
        peekCard.close()
        notify(row.reference + " · " + row.abbreviation + (plainText ? " copied as plain text" : " copied"), true)
        sounds.play("chime")
    }
    // o: the highlighted version in a window beside this one, following it.
    // (shift enter, inWindow: in a window whatever room this one has.)
    function compareBeside(inWindow) {
        const row = compareRows[compareRow]
        if (!row || row.active) { rejected(row ? "Already reading " + row.abbreviation + " here" : ""); return }
        if (inWindow !== true && columnsShown.includes(row.versionId)) { rejected(row.abbreviation + " is already beside · " + KeyNotation.format("Delete") + " closes it"); return }
        peekCard.close()
        openBeside(row.versionId, inWindow === true)
    }
    // delete: the highlighted version's column closes.
    function closeCompared() {
        const row = compareRows[compareRow]
        if (!row || !columnsShown.includes(row.versionId)) { rejected(row ? row.abbreviation + " is not beside" : ""); return }
        peekCard.close()
        closeColumn(row.versionId)
    }
    function switchToCompared() {
        const row = compareRows[compareRow]
        if (!row || !row.available) { rejected(row ? "Not in " + row.abbreviation : ""); return }
        if (row.active) { rejected("Already reading " + row.abbreviation); return }
        peekCard.close()
        switchVersion(row.versionId)
    }
    function stepPeek(delta) {
        const next = peekIndex + delta
        if (next < 0 || next >= chapterFootnotes.length) { sounds.play("boundary"); return }
        showPeekNote(next)
    }
    function seeAlsoFromPeek() {
        const note = peekNote
        if (!note) return
        peekCard.close()
        seeAlsoForVerse(note.verse)
    }
    function copyPeek() {
        // (A footnote of a version beside: the card has its text.)
        if (peekKind === "column") { const text = peekCard.body; peekCard.close(); copyText(text, "Footnote"); return }
        const note = peekNote
        if (!note) return
        peekCard.close()
        copyText(note.text, "Footnote " + footnoteMark(note.caller))
    }
    function peekKey(event) {
        if ((event.modifiers & ~Qt.KeypadModifier) & ~Qt.ShiftModifier) return
        const plain = (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier
        if (peekKind === "compare") {
            if (plain && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) { if (compareForBeside) compareBeside(); else switchToCompared() }
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) compareBeside(true)
            else if (plain && event.key === Qt.Key_Delete) closeCompared()
            else if (event.key === Qt.Key_Y) copyCompared(!!(event.modifiers & Qt.ShiftModifier))
            else if (plain && event.key === Qt.Key_O) compareBeside()
            else if (plain && (event.key === Qt.Key_Down || event.key === Qt.Key_J)) stepCompared(1)
            else if (plain && (event.key === Qt.Key_Up || event.key === Qt.Key_K)) stepCompared(-1)
            else if (event.key !== Qt.Key_Escape) { rejected("Not a key in Compare · " + KeyNotation.format("Escape") + " closes it") }
            else return
            event.accepted = true
            return
        }
        if (peekKind === "words" || peekKind === "wordVerses") {
            const verses = peekKind === "wordVerses"
            if (plain && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) { if (verses) openWordVerse(); else openWordStudy() }
            else if (plain && event.key === Qt.Key_Backspace && verses) closeWordStudy()
            else if (plain && event.key === Qt.Key_Y) copyWord()
            else if (plain && (event.key === Qt.Key_Down || event.key === Qt.Key_J)) stepCompared(1)
            else if (plain && (event.key === Qt.Key_Up || event.key === Qt.Key_K)) stepCompared(-1)
            // (The words are a strip: h and l step along it too.)
            else if (plain && !verses && (event.key === Qt.Key_Right || event.key === Qt.Key_L)) stepCompared(1)
            else if (plain && !verses && (event.key === Qt.Key_Left || event.key === Qt.Key_H)) stepCompared(-1)
            else if (event.key !== Qt.Key_Escape) rejected("Not a key in Words · " + KeyNotation.format("Escape") + " closes it")
            else return
            event.accepted = true
            return
        }
        if (peekKind === "column") {
            if (event.key === Qt.Key_Y) copyPeek()
            else if (event.key !== Qt.Key_Escape) rejected("Not a key in the peek · " + KeyNotation.format("Escape") + " closes it")
            else return
            event.accepted = true
            return
        }
        if (plain && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) seeAlsoFromPeek()
        else if (event.key === Qt.Key_Y) copyPeek()
        else if (plain && (event.key === Qt.Key_Down || event.key === Qt.Key_J)) stepPeek(1)
        else if (plain && (event.key === Qt.Key_Up || event.key === Qt.Key_K)) stepPeek(-1)
        else if (event.key !== Qt.Key_Escape) { rejected("Not a key in the peek · " + KeyNotation.format("Escape") + " closes it") }
        else return
        event.accepted = true
    }
    // Footnote and inline annotation markers take clicks a little beyond their
    // drawn cell: a larger, invisible target that never moves the text.
    readonly property real markerHitMargin: 5 * readerScale
    // Footnote markers stay out of the tab order; their tooltips name the key.
    readonly property string footnoteHint: "Peek · " + keyText("peek")
    function footnoteMark(caller) { return /^[A-Za-z0-9]{1,3}$/.test(caller || "") ? caller : "\u2020" }
    // Verse rows reserve footnote cells like BlockDocument: a word joiner and a
    // transparent image at each note's plain-text offset. Paint-only markers
    // sit over them; copy strips the cells, search maps around them.
    function footnoteCellWidth(size) { return Math.max(1, Math.round(size * 0.5)) }
    // (bare: focus mode's layout, which reserves no cells.)
    function footnoteHtml(html, notes, size, bare) {
        if (!notes || !notes.length || bare) return html
        const offsets = Array.from(notes).map(function(note) { return note.offset }).sort(function(a, b) { return a - b })
        const cell = '&#8288;<img src="qrc:/resources/cell.png" width="' + footnoteCellWidth(size) + '" height="1">'
        let out = "", count = 0, next = 0, i = 0
        while (i < html.length) {
            while (next < offsets.length && offsets[next] <= count) { out += cell; ++next }
            const c = html[i]
            if (c === "<") {
                const end = html.indexOf(">", i)
                const tag = end < 0 ? html.substring(i) : html.substring(i, end + 1)
                out += tag; i += tag.length
                if (/^<br\s*\/?>$/i.test(tag)) ++count
                continue
            }
            if (c === "&") {
                const end = html.indexOf(";", i)
                const entity = end < 0 || end - i > 10 ? c : html.substring(i, end + 1)
                out += entity; i += entity.length; ++count
                continue
            }
            out += c; ++i; ++count
        }
        while (next++ < offsets.length) out += cell
        return out
    }
    // Document position of the k-th (offset-sorted) footnote cell's image.
    function footnoteCellPosition(notes, note) {
        const sorted = Array.from(notes).slice().sort(function(a, b) { return a.offset - b.offset || a.seq - b.seq })
        const k = sorted.findIndex(function(entry) { return entry.seq === note.seq })
        return note.offset + 2 * k + 1
    }
    function selectVerse(number, extend) {
        clearCount()
        if (!flushNote()) return
        pendingActionCollapse = null
        clearTextSelection()
        if (extend && bible.selectedStart > 0) {
            // Mouse ranges are chapter-local; never reuse an anchor from another chapter.
            if (bible.crossChapterSelection || !selectionAnchor) selectionAnchor = bible.cursorVerse
            bible.selectVerses(selectionAnchor, number)
        } else {
            selectionAnchor = number
            bible.selectVerses(number, number)
        }
        syncNote()
        readerFocus()
    }
    // Holding a verse motion repeats it immediately after a brief tap window,
    // instead of waiting for the platform's (often ~600 ms) repeat delay.
    readonly property var heldKeys: ({ nextVerse: [Qt.Key_J, Qt.Key_Down], previousVerse: [Qt.Key_K, Qt.Key_Up],
        extendNext: [Qt.Key_J, Qt.Key_Down], extendPrevious: [Qt.Key_K, Qt.Key_Up],
        previousChapter: [Qt.Key_H, Qt.Key_Left], nextChapter: [Qt.Key_L, Qt.Key_Right] })
    readonly property var chapterActions: ["previousChapter", "nextChapter"]
    property string holdAction: ""
    property int holdKey: 0
    property int holdPress: 0
    property real holdTickAt: 0
    property bool holdRepeated: false
    property real holdStartedAt: 0
    function beginHold(action) {
        const keys = heldKeys[action]
        if (!keys) return
        const key = keys.find(function(candidate) { return keyHold.isDown(candidate) })
        if (key === undefined) return
        holdAction = action; holdKey = key; holdPress = keyHold.press(key)
        holdRepeated = false
        holdTimer.stop()
        // The hold window opens once the step's own deferred work (a chapter's
        // layout) has run, so that stall never counts as holding the key.
        Qt.callLater(app.openHoldWindow)
    }
    function openHoldWindow() {
        if (!holdAction || keyHold.press(holdKey) !== holdPress) return
        holdStartedAt = holdTickAt = Date.now()
        holdTimer.interval = 150
        holdTimer.restart()
    }
    function endHold() {
        holdTimer.stop()
        holdAction = ""; holdKey = 0; holdPress = 0; holdRepeated = false
    }
    // qmllint disable import
    KeyHold { id: keyHold; onReleased: function(key) { if (key === app.holdKey) app.endHold() } }
    // qmllint enable import
    Timer {
        id: holdTimer
        repeat: true
        onTriggered: {
            if (!app.active || !app.readerKeys || keyHold.press(app.holdKey) !== app.holdPress) { app.endHold(); return }
            // "Down" only means no release has been processed yet. After the
            // GUI thread stalls (a heavy chapter render), this overdue tick can
            // run before a release still queued behind it, so a late tick
            // never repeats: it restarts the hold window, letting the loop
            // drain input first. A tap must never repeat. Once repeating, the
            // repeats themselves stall (chapter steps), so a late tick only
            // yields one short pass to pending input before continuing.
            const now = Date.now(), late = now - app.holdTickAt > interval + 50
            app.holdTickAt = now
            if (late && !app.holdRepeated) { app.holdStartedAt = now; return }
            if (late) { interval = 10; return }
            // The animation-driven Timer can also fire early after a long frame.
            if (!app.holdRepeated && now - app.holdStartedAt < 140) return
            interval = app.chapterActions.includes(app.holdAction) ? 80 : 33
            app.holdRepeated = true
            app.runCommand(app.holdAction)
            // The repeat's own work is not a stall.
            app.holdTickAt = Date.now()
        }
    }
    onActiveChanged: if (!active) endHold()
    function moveVerse(delta, extend, bulk) {
        clearCount()
        if (!flushNote()) return
        clearTextSelection()
        changeSelection(function() { if (bulk) bible.moveByVerses(delta, extend); else bible.moveSelection(delta, extend) })
    }
    // A selection change that may cross chapters (a step, o).
    function changeSelection(change) {
        positionTimer.stop()
        restoringPosition = true
        movingSelection = true
        const fromChapter = bible.book + ":" + bible.chapter
        captureViewAnchor()
        change()
        movingSelection = false
        syncNote()
        selectionAnchor = bible.crossChapterSelection ? 0
            : bible.cursorVerse === bible.selectedStart ? bible.selectedEnd : bible.selectedStart
        const movedIdentity = selectionIdentity
        Qt.callLater(function() {
            // What was on screen stays where it was (a chapter shown beside
            // becoming the one read, or the other way), then the cursor's
            // verse comes into view from there.
            const kept = app.restoreViewAnchor()
            if (app.selectionIdentity !== movedIdentity) return
            app.layOutReader()
            // Crossing into another chapter has nothing to slide from, unless it was on screen.
            app.placeVerse(bible.cursorVerse, false, bible.book + ":" + bible.chapter !== fromChapter && !kept)
            app.restoringPosition = false
            app.savePosition()
        })
    }
    // A selection reaching into other chapters shows them whole, above and
    // below the chapter read (bible.contextChapters: the nearest three each
    // side), until it reaches into them no more. Their rows, with their
    // marks, are read once per version and text (contextRows), keyed
    // "book:chapter"; a change of marks in any window reads the shown ones
    // again (refreshContextMarks).
    property var contextBefore: []
    property var contextAfter: []
    property var contextData: ({})
    property var contextRows: ({})
    property string contextRowsKey: ""
    property string contextChapterKey: ""
    property string contextSignature: ""
    function updateContextChapters() {
        const generation = bible.versionId + ":" + bible.textGeneration
        if (generation !== contextRowsKey) { contextRows = ({}); contextRowsKey = generation; bookWindow = null; bookParked = ({}); clearPreparedViews() }
        // The span's chapters loaded stay while the chapter read moves
        // among them; anywhere else, only it is, at first.
        const order = readingOrder(), at = bible.ready && spanning ? order.index[bible.book + ":" + bible.chapter] : undefined
        if (at !== undefined) {
            const window = bookWindow, bounds = spanBounds(at)
            if (!window || at < window.first || at > window.last) {
                bookWindow = { first: at, last: at, low: bounds.low, high: bounds.high }
                bookParked = ({})
                // (Entering it, the chapters made either side are its next ones.)
                if (window) clearPreparedViews()
            } else if (window.low !== bounds.low || window.high !== bounds.high) {
                // Another span: what of it is loaded stays.
                bookWindow = { first: Math.max(window.first, bounds.low), last: Math.min(window.last, bounds.high), low: bounds.low, high: bounds.high }
            }
        } else if (bookWindow) { bookWindow = null; bookParked = ({}); clearPreparedViews() }
        const from = bookWindow ? order.list[bookWindow.first] : null, to = bookWindow ? order.list[bookWindow.last] : null
        const chapters = bible.ready ? Array.from(bible.contextChapters(from ? from.book : 0, from ? from.chapter : 0, to ? to.book : 0, to ? to.chapter : 0)) : []
        const here = bible.versionId + ":" + bible.book + ":" + bible.chapter
        // Unchanged (most steps): nothing to do. Rows are compared by their chapter.
        const signature = generation + "|" + JSON.stringify(chapters) + "|" + JSON.stringify(bookParked)
        if (signature === contextSignature) { contextChapterKey = here; return }
        contextSignature = signature
        // Parked chapters (the whole book's, far from the view) lay out nothing: no rows are read for them.
        const parked = function(entry) { return !entry.first && app.bookParked[entry.book + ":" + entry.chapter] !== undefined }
        // The chapter read until now has its rows in its shelved view.
        for (const entry of chapters) {
            const shelved = !parked(entry) && !contextRows[entry.book + ":" + entry.chapter] ? shelvedRows(entry.book, entry.chapter) : null
            if (shelved) contextRows[entry.book + ":" + entry.chapter] = shelved
        }
        const missing = chapters.filter(function(entry) { return !parked(entry) && !app.contextRows[entry.book + ":" + entry.chapter] })
        if (missing.length) {
            const read = Array.from(bible.chapterRows(missing.map(function(entry) { return { book: entry.book, chapter: entry.chapter } })))
            missing.forEach(function(entry, i) { app.contextRows[entry.book + ":" + entry.chapter] = Array.from(read[i] || []) })
        }
        const data = {}, before = [], after = []
        let marked = false
        for (const entry of chapters) {
            const key = entry.book + ":" + entry.chapter
            const away = parked(entry)
            data[key] = { book: entry.book, chapter: entry.chapter, title: entry.title, first: entry.first, last: entry.last,
                rows: away ? [] : contextRows[key], parked: away, height: away ? app.bookParked[key] : 0 }
            if (contextData[key] && (contextData[key].rows !== data[key].rows || contextData[key].parked !== away)) marked = true
            ;(entry.before ? before : after).push(key)
        }
        const same = JSON.stringify(before) === JSON.stringify(contextBefore) && JSON.stringify(after) === JSON.stringify(contextAfter)
        // Chapters coming or going, or their marks changing, while the same
        // one is read: what is on screen stays put. (A step owns its anchor;
        // a jump places itself.)
        const anchoring = (!same || marked) && viewAnchor === null && here === contextChapterKey && !restoringPosition
        // New marks alone move what follows them: the verse at the top stays.
        const verse = anchoring && same ? verseAtViewTop() : null
        if (anchoring && !same) captureViewAnchor()
        contextData = data
        if (!same) {
            contextBefore = before; contextAfter = after
            syncContextModel(contextBeforeModel, before); syncContextModel(contextAfterModel, after)
        }
        contextChapterKey = here
        if (verse) keepVerseAtViewTop(verse)
        else if (anchoring) restoreViewAnchor(true)
    }
    // Every verse shown, in order, in the chapters beside and the one read
    // (its extents measured already, or now): {key "book:chapter:verse",
    // top, bottom} (readerColumn coordinates).
    function shownVerseSpans(extents) {
        const spans = []
        const add = function(book, chapter, extents, offset) {
            for (const extent of extents) spans.push({ key: book + ":" + chapter + ":" + extent.number, top: offset + extent.top, bottom: offset + extent.bottom })
        }
        const beside = function(repeater) {
            for (let i = 0; i < repeater.count; ++i) {
                const item = repeater.itemAt(i) as ContextChapter
                if (item) add(item.book, item.chapterNumber, item.verseExtents(), item.y)
            }
        }
        beside(contextBeforeRepeater)
        add(bible.book, bible.chapter, extents || measureVerses(), 0)
        beside(contextAfterRepeater)
        return spans
    }
    // The verse at the top of the view, and how far below it the view begins.
    function verseAtViewTop() {
        layOutReader()
        const top = reading.contentY
        const span = shownVerseSpans().find(function(span) { return span.bottom > top })
        return span ? { key: span.key, offset: span.top - top } : null
    }
    function keepVerseAtViewTop(verse) {
        settleReaderLayout()
        const span = shownVerseSpans().find(function(span) { return span.key === verse.key })
        if (span) shiftReader(span.top - verse.offset - reading.contentY)
    }
    // What is on screen moved by `delta` (chapters beside came, went, or
    // parked): follow it, a glide under way included (a step's reveal must
    // not stop short because a chapter far above parked).
    function shiftReader(delta) {
        if (Math.abs(delta) < 0.5) return
        if (readerSlide.running) keepReaderText(delta)
        else setReaderY(reading.contentY + delta)
    }
    // Where each chapter shown begins (readerColumn y, its title's top):
    // those shown beside, and the one read.
    function shownChapterTops() {
        const tops = []
        for (let i = 0; i < contextBeforeRepeater.count; ++i) {
            const item = contextBeforeRepeater.itemAt(i) as ContextChapter
            if (item) tops.push({ key: bible.versionId + ":" + item.book + ":" + item.chapterNumber, y: item.y, item: item })
        }
        tops.push({ key: bible.versionId + ":" + bible.book + ":" + bible.chapter, y: chapterTitle.y, item: null })
        for (let i = 0; i < contextAfterRepeater.count; ++i) {
            const item = contextAfterRepeater.itemAt(i) as ContextChapter
            // Its title, below the room before it.
            if (item) tops.push({ key: bible.versionId + ":" + item.book + ":" + item.chapterNumber, y: item.y + item.topPadding, item: item })
        }
        return tops
    }
    // Before the chapters shown change: each one's place on screen (a glide
    // under way included), the one the view begins in first.
    property var viewAnchor: null
    function shownChapters() {
        return JSON.stringify([contextBefore, bible.versionId + ":" + bible.book + ":" + bible.chapter, contextAfter])
    }
    function captureViewAnchor() {
        layOutReader()
        const tops = shownChapterTops(), top = reading.contentY
        let at = 0
        for (let i = 0; i < tops.length; ++i) if (tops[i].y <= top + 1) at = i
        viewAnchor = { shown: shownChapters(), entries: [tops[at]].concat(tops.filter(function(entry, i) { return i !== at }))
            .map(function(entry) { return { key: entry.key, offset: entry.y + columnHold - top } }) }
    }
    // After: the first of them still shown goes back where it was. Whether
    // the chapters shown changed and one was kept.
    // `following`: chapters changed under a glide, which goes on (shiftReader).
    function restoreViewAnchor(following) {
        const anchor = viewAnchor
        viewAnchor = null
        if (!anchor || anchor.shown === shownChapters()) return false
        settleReaderLayout()
        const tops = shownChapterTops()
        for (const entry of anchor.entries) {
            const now = tops.find(function(top) { return top.key === entry.key })
            if (!now) continue
            const target = now.y - entry.offset, kept = clampReaderY(target)
            if (following) shiftReader(kept - reading.contentY)
            else setReaderY(kept)
            holdColumn(kept - target)
            return true
        }
        return false
    }
    // Where what stayed on screen cannot stay exactly (the text now begins,
    // or ends, nearer than where it was), it is held where it was and glides
    // into its place, rather than jumping.
    property real columnHold: 0
    NumberAnimation { id: columnSettle; objectName: "columnSettle"; target: app; property: "columnHold"; to: 0; duration: 2 * app.slideMs; easing.type: Easing.OutCubic }
    function holdColumn(offset) {
        columnSettle.stop()
        columnHold = reduceMotion || Math.abs(offset) < 1 ? 0 : offset
        if (columnHold) columnSettle.start()
    }
    // Where the chapter read begins below any shown above it: its top of view.
    function chapterTopY() { return contextBeforeRepeater.count ? chapterTitle.y - readerColumn.topPadding : 0 }
    // The chapters shown beside, as the Repeaters' models: kept in place as
    // others come and go (the whole book shows many), each a "book:chapter" key.
    ListModel { id: contextBeforeModel }
    ListModel { id: contextAfterModel }
    function syncContextModel(model, keys) {
        const repeater = model === contextBeforeModel ? contextBeforeRepeater : contextAfterRepeater
        for (let i = model.count - 1; i >= 0; --i) {
            if (keys.includes(model.get(i).key)) continue
            // Its view waits on the shelf: the chapter read may be taking it.
            const chapter = repeater.itemAt(i) as ContextChapter
            const view = chapter ? chapter.takeView() : null
            if (view) shelveChapterView(view)
            model.remove(i)
        }
        for (let i = 0; i < keys.length; ++i) if (i >= model.count || model.get(i).key !== keys[i]) model.insert(i, { key: keys[i] })
    }
    // The Span (alt b) past Chapter: the chapters of the book read, or of
    // the whole Bible, are shown above and below it, as those a selection
    // reaches into are, loaded as the view comes near them (bookWindow: the
    // chapters loaded, first to last, and those the span may reach, low to
    // high, as indexes into readingOrder). The chapter read is the
    // selection's: moving or clicking into another makes it the one read, as
    // does scrolling to one and resting there (followReading). Those loaded
    // but far from the view are parked (bookParked: their keys, with the
    // height they had), keeping their room but laying out nothing, so a long
    // read keeps only a few chapters laid out; the whole Bible lets go of all
    // but a few of the parked ones at its window's ends, so however far it is
    // read, it holds no more.
    property var bookWindow: null
    // Every chapter of the version read, in reading order ({book, chapter}),
    // and each one's place there ("book:chapter"), listed once per text.
    readonly property var readingOrderKept: ({ key: "", list: [], index: {} })
    function readingOrder() {
        const kept = readingOrderKept, key = bible.versionId + ":" + bible.textGeneration
        if (kept.key !== key) {
            kept.key = key; kept.list = []; kept.index = {}
            for (const book of Array.from(bible.books))
                for (const chapter of Array.from(book.chapterNumbers)) { kept.index[book.id + ":" + chapter] = kept.list.length; kept.list.push({ book: book.id, chapter: chapter }) }
        }
        return kept
    }
    // The chapters the span reaches from the one at `at`: its book's, or all.
    function spanBounds(at) {
        const list = readingOrder().list
        let low = at, high = at
        if (bible.readingSpan === "bible") return { low: 0, high: list.length - 1 }
        while (low > 0 && list[low - 1].book === list[at].book) --low
        while (high < list.length - 1 && list[high + 1].book === list[at].book) ++high
        return { low: low, high: high }
    }
    readonly property bool spanning: bible.readingSpan !== "chapter"
    property var bookParked: ({})
    readonly property string observedSpan: bible.readingSpan
    onObservedSpanChanged: {
        // The chapter read's header changes with it (ChapterHeader names the
        // book once in the whole book): the verse at the top of the view stays.
        const held = readerInitialized && bible.ready && viewAnchor === null && !restoringPosition ? verseAtViewTop() : null
        updateContextChapters()
        if (held) keepVerseAtViewTop(held)
        Qt.callLater(app.extendBook); neighbourTimer.restart()
    }
    // One more chapter where the view comes within a screen and a half of
    // either end of those loaded (above first), then again a turn later,
    // until it has that room both ways or the span ends; a glide looks as
    // far again as it goes in half a second. Chapters more than five screens
    // from the view park; parked ones within two come back.
    // (The view moving runs it again a quarter screen on: extendedAt.)
    property real extendedAt: NaN
    function extendBook() {
        if (!bookWindow || !spanning || !bible.ready || bible.busy || restoringPosition || viewAnchor !== null) return
        extendedAt = reading.contentY
        updateBiblePlace()
        const order = readingOrder(), list = order.list, whole = bible.readingSpan === "bible"
        const speed = readerScroll.velocity(), up = 0.5 * Math.max(0, -speed), down = 0.5 * Math.max(0, speed)
        const room = 1.5 * reading.height, near = 2 * reading.height, far = 5 * reading.height
        const top = reading.contentY, bottom = top + reading.height
        const at = bookWindow.first, to = bookWindow.last
        const before = at > bookWindow.low ? list[at - 1] : null, after = to < bookWindow.high ? list[to + 1] : null
        // Views are made a few verses a turn: the next chapter each way starts
        // long before the view nears it, so it is ready (a held key can reach
        // a long chapter within a second). The whole Bible, which lets go of
        // chapters far behind, starts one only within twice that room.
        if (before && (!whole || top < 2 * room + up)) prepareChapterView(before.book, before.chapter)
        if (after && (!whole || bottom > reading.contentHeight - 2 * room - down)) prepareChapterView(after.book, after.chapter)
        let first = at, last = to
        if (before && top < room + up) first = at - 1
        else if (after && bottom > reading.contentHeight - room - down) last = to + 1
        const parked = Object.assign({}, bookParked)
        let moved = false
        // The chapters either side of the one read never park: a step into
        // one moves its view, ready, into the reader.
        const read = order.index[bible.book + ":" + bible.chapter]
        const name = function(i) { return list[i] ? list[i].book + ":" + list[i].chapter : "" }, neighbours = [name(read - 1), name(read + 1)]
        for (const repeater of [contextBeforeRepeater, contextAfterRepeater]) {
            for (let i = 0; i < repeater.count; ++i) {
                const item = repeater.itemAt(i) as ContextChapter
                if (!item || item.first > 0) continue
                const key = item.book + ":" + item.chapterNumber, start = item.y, end = item.y + item.height
                const away = parked[key] !== undefined
                if (neighbours.includes(key)) {
                    if (away) { delete parked[key]; moved = true }
                    continue
                }
                if (!away && item.height > 0 && (end < top - far || start > bottom + far)) { parked[key] = item.height; moved = true }
                else if (away && end > top - near && start < bottom + near) { delete parked[key]; moved = true }
            }
        }
        // The whole Bible keeps two parked chapters at either end of those
        // loaded, and lets the ones beyond go (their rows too).
        const gone = []
        if (whole) {
            const parkedFrom = function(from, step) { let run = 0; for (let i = from; i >= first && i <= last && parked[name(i)] !== undefined; i += step) ++run; return run }
            for (let run = parkedFrom(first, 1); run > 2; --run) gone.push(name(first++))
            for (let run = parkedFrom(last, -1); run > 2; --run) gone.push(name(last--))
            for (const key of gone) delete parked[key]
        }
        if (first === at && last === to && !moved) return
        // Chapters coming to show (one more, or one back from parked) wait
        // for their views (extendBook runs again once they are ready).
        const coming = []
        if (first < at) coming.push(list[first])
        if (last > to) coming.push(list[last])
        for (const key in bookParked) if (parked[key] === undefined && !gone.includes(key)) coming.push(list[order.index[key]])
        let waiting = false
        for (const entry of coming) if (!prepareChapterView(entry.book, entry.chapter)) waiting = true
        if (waiting) return
        bookWindow = { first: first, last: last, low: bookWindow.low, high: bookWindow.high }
        bookParked = parked
        for (const key of gone) delete contextRows[key]
        updateContextChapters()
        Qt.callLater(app.extendBook)
    }
    // The whole Bible's place on its scrollbar: where it is read among all
    // its verses (bible.biblePosition), kept as the view moves (with
    // extendBook, and at rest). The scrollbar dragged names the chapter under
    // it, and let go, goes to the verse there, as a jump.
    readonly property bool wholeBible: !!bookWindow && bible.readingSpan === "bible"
    onWholeBibleChanged: Qt.callLater(app.updateBiblePlace)
    function updateBiblePlace() {
        if (!wholeBible || bibleScrollbar.pressed) return
        const place = bookReadingPlace()
        bibleScrollbar.position = bible.biblePosition(place.book, place.chapter, place.verse) * (1 - bibleScrollbar.size)
    }
    function biblePlaceAt() { return bible.bibleLocation(bibleScrollbar.position / (1 - bibleScrollbar.size)) }
    function biblePlaceDragged() { notify(biblePlaceAt().reference, true) }
    function biblePlaceChosen() {
        const to = biblePlaceAt()
        if (!bible.ready || !to.book || !flushNote()) { updateBiblePlace(); return }
        clearTextSelection()
        const from = beginJump()
        bible.selectThrough(to.book, to.chapter, to.verse, false)
        endJump(from)
        syncNote()
        readerFocus()
    }
    // What is read follows the view, once a scroll rests (restTimer). The
    // verse the cursor alone is on, left out of view, gives way to the
    // nearest one in view (verseInView): a step goes on from what is on
    // screen, never back to where the scroll began. In a span, that verse's
    // chapter becomes the one read (its title, the place saved, History's),
    // as does, with nothing selected, the chapter scrolled to. A range
    // selected, or a note being written, stays, its chapter the one read,
    // the range until the view is more than ten chapters from it (the span's
    // window reaches from one to the other), when it is let go, and says so.
    Timer { id: restTimer; objectName: "restTimer"; interval: 150; onTriggered: { if (readerScroll.moving || readerSlide.running) restart(); else app.followReading() } }
    // `now`: what is on screen is put back at once (the window closing saves its place next).
    function followReading(now) {
        restTimer.stop()
        if (!bible.ready || bible.busy || restoringPosition || viewAnchor !== null || followApplying || closingWindow) return
        // (Nor while chapter find shows a match: esc puts the view back, enter moves the cursor to it.)
        if (hasSelection && (notesOpen || modalOpen || findPromptOpen)) return
        const range = hasSelection && (bible.crossChapterSelection || bible.selectedStart !== bible.selectedEnd || verseMode || charMode)
        if (!bookWindow && (range || !hasSelection)) return
        // (Measured for this alone: the margins' own extents are theirs to keep.)
        if (!marginsMeasured) layOutReader()
        const extents = marginsMeasured ? verseExtents : measureVerses()
        updateBiblePlace()
        if (hasSelection && !range) {
            const verse = verseInView(extents)
            if (!verse || !flushNote()) return
            if (verse.book === bible.book && verse.chapter === bible.chapter) {
                selectionAnchor = verse.verse
                bible.selectVerses(verse.verse, verse.verse)
                syncNote()
            } else readShown(function() { bible.selectThrough(verse.book, verse.chapter, verse.verse, false) }, now)
            return
        }
        const place = bookReadingPlace(extents), order = readingOrder().index
        const away = Math.abs(order[place.book + ":" + place.chapter] - order[bible.book + ":" + bible.chapter])
        if (!(away > 0) || (range && away <= 10) || !flushNote()) return
        const left = range ? bible.selectionReference : ""
        readShown(function() { bible.openChapter(place.book, place.chapter) }, now)
        if (left) notify("Let go of " + left + " · " + keyText("reselect") + " selects it again", true)
    }
    // Another chapter shown becomes the one read (`change`), what is on screen staying where it is.
    function readShown(change, now) {
        clearTextSelection()
        positionTimer.stop()
        restoringPosition = true
        movingSelection = true
        captureViewAnchor()
        change()
        movingSelection = false
        verseMode = false
        selectionAnchor = bible.selectedStart
        syncNote()
        const settle = function() { app.restoreViewAnchor(); app.restoringPosition = false; app.savePosition() }
        if (now) settle()
        else Qt.callLater(settle)
    }
    // Where the cursor goes when a scroll has left its verse out of view
    // ({book, chapter, verse}; null while it shows): the nearest verse whole
    // in view, the first from the top if the cursor was left above, the last
    // if below; in focus mode's layout, the one at the line it keeps the
    // cursor on.
    function verseInView(extents) {
        const top = reading.contentY + topSafety, bottom = reading.contentY + Math.max(1, reading.height - floatingSafety)
        const spans = shownVerseSpans(extents)
        const cursor = spans.find(function(span) { return span.key === bible.book + ":" + bible.chapter + ":" + bible.cursorVerse })
        if (cursor && cursor.bottom > top && cursor.top < bottom) return null
        const whole = spans.filter(function(span) { return span.top >= top && span.bottom <= bottom })
        const showing = whole.length ? whole : spans.filter(function(span) { return span.bottom > top && span.top < bottom })
        if (!showing.length) return null
        const verse = function(span) { const parts = span.key.split(":"); return { book: Number(parts[0]), chapter: Number(parts[1]), verse: Number(parts[2]) } }
        if (focusLayout) {
            const line = reading.contentY + 0.4 * reading.height
            return verse(showing.find(function(span) { return span.bottom > line }) || showing[showing.length - 1])
        }
        // (A verse not laid out, in a chapter parked or still being made, is before or after by its place.)
        const first = verse(showing[0]), order = readingOrder().index
        const before = order[bible.book + ":" + bible.chapter] - order[first.book + ":" + first.chapter]
        const above = cursor ? cursor.bottom <= top : before < 0 || (before === 0 && bible.cursorVerse < first.verse)
        return above ? first : verse(showing[showing.length - 1])
    }
    // Chapters coming to show (the whole book's, beside the one read; without
    // it, the one read's neighbours) get their views made ahead on the shelf,
    // a few verses a turn, so that no turn lays out a whole chapter (a key
    // pressed meanwhile waits for none of it). Kept by key until shown, or
    // until the book, version, or layout changes. Whether `chapter`'s is ready.
    property var preparedViews: ({})
    function prepareChapterView(book, chapter) {
        const key = chapterViewKey(book, chapter)
        const prepared = preparedViews[key]
        if (prepared) return prepared.building !== true
        const rowsKey = book + ":" + chapter
        if (!contextRows[rowsKey]) contextRows[rowsKey] = Array.from(bible.chapterRows([{ book: book, chapter: chapter }])[0] || [])
        // Named apart until shown (the reader's names belong to the chapter read).
        const view = newChapterView({ beside: true, namePrefix: "prepared:" + book + ":" + chapter + ":",
            book: book, chapterNumber: chapter, incremental: true }, contextRows[rowsKey])
        if (!continuousReader) view.freeze()
        view.viewKey = key
        preparedViews[key] = view
        // (Made: the whole book's next, or the jumps' targets, may follow.)
        view.built.connect(function() { Qt.callLater(app.extendBook); if (!spanning) neighbourTimer.restart() })
        return false
    }
    // A view waiting is laid out as the reader was when it began to wait (a
    // Verse view frozen, a flowing one not rebuilt once going): another text
    // size, spacing, width, or what the text shows (numbers, headings, focus
    // mode, note marks, the words of Jesus) makes it stale, so it goes, to
    // be made again.
    readonly property string viewLayoutKey: [readerBodySize, bible.lineHeight, readerColumn.width, desktop.fontFamily,
        bible.showVerseNumbers, bible.showHeadings, focusLayout, inlineNoteMarks, wordsOfJesusColor].join(":")
    onViewLayoutKeyChanged: clearPreparedViews()
    // Whether a view is still being made, or its rows relaid, a few a frame:
    // one made ahead, or the chapter read's (tests: their turns render frames).
    function preparing() {
        for (const key in preparedViews) if (preparedViews[key].building) return true
        const view = verseHost.item
        return !!view && (view.building || view.relaying)
    }
    function clearPreparedViews() {
        const any = Object.keys(preparedViews).length > 0
        for (const key in preparedViews) retireView(preparedViews[key])
        preparedViews = ({})
        // Those still wanted are made again.
        if (any) { Qt.callLater(app.extendBook); neighbourTimer.restart() }
    }
    // Without Whole book, the chapters before and after the one read (across
    // books too) are made ahead, a moment after it changes: a step into one
    // moves its view into the reader, and the one left stays made, for a step
    // back. Others go.
    Timer { id: neighbourTimer; interval: 150; onTriggered: app.prepareNeighbours() }
    function neighbourChapters() {
        const books = Array.from(bible.books), at = books.findIndex(function(b) { return b.id === bible.book })
        if (at < 0) return []
        const chapters = Array.from(books[at].chapterNumbers), index = chapters.indexOf(bible.chapter), out = []
        if (index > 0) out.push({ book: bible.book, chapter: chapters[index - 1] })
        else if (index === 0 && at > 0) out.push({ book: books[at - 1].id, chapter: Array.from(books[at - 1].chapterNumbers).pop() })
        if (index >= 0 && index < chapters.length - 1) out.push({ book: bible.book, chapter: chapters[index + 1] })
        else if (index >= 0 && at < books.length - 1) out.push({ book: books[at + 1].id, chapter: Array.from(books[at + 1].chapterNumbers)[0] })
        return out
    }
    function prepareNeighbours() {
        if (!bible.ready || bible.busy || spanning || closingWindow) return
        const wanted = {}
        let ready = true
        for (const entry of neighbourChapters()) {
            wanted[chapterViewKey(entry.book, entry.chapter)] = true
            if (!prepareChapterView(entry.book, entry.chapter)) ready = false
        }
        // The chapter left last stays made, for a jump back; once the
        // neighbours are, so are those [ ] and r would go to.
        if (preparedViews[leftViewKey]) wanted[leftViewKey] = true
        for (const entry of jumpTargets()) {
            const key = chapterViewKey(entry.book, entry.chapter)
            if (!ready && !preparedViews[key]) continue
            wanted[key] = true
            prepareChapterView(entry.book, entry.chapter)
        }
        for (const key in preparedViews) if (!wanted[key]) { retireView(preparedViews[key]); delete preparedViews[key] }
    }
    // The chapters of the jumps back and forward, and of the ribbon, in the version read.
    property string leftViewKey: ""
    function jumpTargets() {
        const here = bible.book + ":" + bible.chapter, out = []
        for (const location of [jumpStack[jumpIndex - 1], jumpStack[jumpIndex + 1], bible.ribbonLocation()])
            if (location && location.versionId === bible.versionId && location.book && location.chapter && location.book + ":" + location.chapter !== here)
                out.push({ book: location.book, chapter: location.chapter })
        return out
    }
    // The chapter read until now, kept made (without Whole book: maybe a neighbour).
    function keepPrepared(view) {
        const old = preparedViews[view.viewKey]
        if (old && old !== view) retireView(old)
        view.parent = viewShelf
        view.beside = true
        view.namePrefix = "prepared:" + view.book + ":" + view.chapterNumber + ":"
        view.objectName = ""
        view.selectedFirst = 0; view.selectedLast = 0
        if (!continuousReader) view.freeze()
        preparedViews[view.viewKey] = view
    }
    // A prepared view, taken to show (its remaining rows made now, if any).
    function takePreparedView(key) {
        const view = preparedViews[key]
        if (!view) return null
        delete preparedViews[key]
        view.finish()
        return view
    }
    // Marks changed (here or in another window): the chapters shown beside
    // read theirs again, and only those whose marks changed show again; the
    // others kept are read again when shown.
    function refreshContextMarks() {
        const shown = contextBefore.concat(contextAfter).filter(function(key) { return !!app.contextData[key] && !app.contextData[key].parked })
        const read = shown.length && bible.ready
            ? Array.from(bible.chapterRows(shown.map(function(key) { return { book: app.contextData[key].book, chapter: app.contextData[key].chapter } }))) : []
        const rows = {}
        shown.forEach(function(key, i) {
            const fresh = Array.from(read[i] || [])
            rows[key] = app.marksKey(fresh) === app.marksKey(app.contextRows[key]) ? app.contextRows[key] : fresh
        })
        // Prepared views take their chapters' marks too.
        for (const key in preparedViews) {
            const view = preparedViews[key], rowsKey = view.book + ":" + view.chapterNumber
            const fresh = Array.from(bible.chapterRows([{ book: view.book, chapter: view.chapterNumber }])[0] || [])
            if (marksKey(fresh) !== marksKey(view.verses)) view.verses = fresh
            rows[rowsKey] = view.verses
        }
        contextRows = rows
        contextSignature = ""
        updateContextChapters()
    }
    function marksKey(rows) {
        return JSON.stringify(Array.from(rows || []).map(function(row) { return [row.highlightRanges, row.noteRanges, row.tagRanges] }))
    }
    // A click on a verse of a chapter shown beside: selects it (shift: from
    // the anchor to it), that chapter becoming the one read, nothing moving.
    // Any button on a verse of a chapter shown beside: the left selects it
    // (shift: extends); the right opens the passage menu (on the selection
    // when it holds the verse, else selecting it first), the middle selects
    // and copies it, as they do in the chapter read.
    function besideClick(book, chapter, verse, button, modifiers, sceneX, sceneY) {
        if (verse <= 0) return
        const scope = hasSelection ? bible.tagScope() : null
        const here = verseKey(book, chapter, verse)
        if (button === Qt.RightButton && scope && scope.start
                && verseKey(scope.book, scope.chapter, scope.start) <= here && here <= verseKey(scope.endBook, scope.endChapter, scope.end)) {
            openPassageMenu(0, sceneX, sceneY)
            return
        }
        selectContextVerse(book, chapter, verse, button === Qt.LeftButton && !!(modifiers & Qt.ShiftModifier))
        if (bible.book !== book || bible.chapter !== chapter || bible.cursorVerse !== verse) return
        if (button === Qt.RightButton) openPassageMenu(verse, sceneX, sceneY)
        else if (button === Qt.MiddleButton) copyClickedVerse(verse, false)
    }
    function selectContextVerse(book, chapter, verse, extend) {
        clearCount()
        if (!flushNote() || bible.busy) return
        pendingActionCollapse = null
        clearTextSelection()
        positionTimer.stop()
        restoringPosition = true
        movingSelection = true
        captureViewAnchor()
        bible.selectThrough(book, chapter, verse, extend)
        movingSelection = false
        selectionAnchor = bible.crossChapterSelection ? 0 : bible.cursorVerse === bible.selectedStart ? bible.selectedEnd : bible.selectedStart
        syncNote()
        readerFocus()
        Qt.callLater(function() {
            app.restoreViewAnchor()
            app.restoringPosition = false
            app.savePosition()
            app.mouseSelected()
        })
    }
    // Selects a scope's verses: in the chapter read only the selection moves;
    // another chapter opens on them. False (with the error sound) where it cannot.
    function selectScope(scope) {
        const here = [scope.book, scope.endBook].every(function(book) { return book === bible.book })
            && [scope.chapter, scope.endChapter].every(function(chapter) { return chapter === bible.chapter })
            && verseRows.includes(scope.start) && verseRows.includes(scope.end)
        if (here) {
            selectionAnchor = scope.start
            bible.selectVerses(scope.start, scope.end)
            return true
        }
        if (bible.restoreSelection(scope, false, -1)) return true
        rejected()
        return false
    }
    // Scrolls the least that shows the selection in the chapter read, its
    // first verse where it cannot all show (focus mode keeps its cursor verse).
    function revealSelection() {
        Qt.callLater(function() {
            app.scrollToVerse(bible.cursorVerse, false)
            if (!app.focusLayout && bible.selectedStart > 0) app.scrollToVerse(bible.selectedStart, false)
        })
    }
    // m: the whole mark the selection sits in (bible.markAround), so its
    // passage can be copied, noted, or tagged at once; again, the next larger.
    function selectMarkAround() {
        const mark = bible.markAround()
        if (!mark.reference) { rejected(mark.reason); return }
        if (!flushNote()) return
        pendingActionCollapse = null
        clearTextSelection()
        if (!selectScope(mark)) return
        syncNote()
        notify("Selected " + mark.reference, true)
        sounds.play("select")
    }
    // gm gM, gn gN, gt gT: the next or previous mark (kind "": any; "note";
    // "tag": a tagged passage) in this version, selected whole; a jump.
    function goToNearMark(direction, kind) {
        const mark = bible.nearMark(direction, kind)
        if (!mark.reference) { sounds.play("boundary"); notify(mark.reason, true); return }
        selectJump(mark)
    }
    // A jump to a scope's verses: in the chapter read the least scroll shows
    // them; another chapter opens with their first verse there at the top
    // (positionTimer, revealIdentity).
    function selectJump(scope) {
        pendingActionCollapse = null
        clearTextSelection()
        const chapter = bible.book + ":" + bible.chapter
        const from = beginJump()
        if (!selectScope(scope)) return false
        endJump(from)
        syncNote()
        if (bible.book + ":" + bible.chapter === chapter) revealSelection()
        else revealIdentity = selectionIdentity
        pulseDestination()
        return true
    }
    property string revealIdentity: ""
    // gv, as in Vim: the range of verses selected before this one, selected
    // again in Visual mode; from a range, gv again swaps back. Growing or
    // shrinking a range from one end keeps it the same selection.
    property var selectedRange: null
    property var earlierRange: null
    function trackRange() {
        const range = bible.selectedStart > 0 && (bible.crossChapterSelection || bible.selectedStart !== bible.selectedEnd) ? bible.tagScope() : null
        const kept = function(keys) { return !!range && keys.every(function(key) { return range[key] === app.selectedRange[key] }) }
        if (selectedRange && !kept(["book", "chapter", "start"]) && !kept(["endBook", "endChapter", "end"])) earlierRange = selectedRange
        selectedRange = range
    }
    function reselect() {
        const now = selectedRange
        if (!selectJump(Object.assign({}, earlierRange, { versionId: bible.versionId }))) return
        if (now) earlierRange = now
        verseMode = true
    }
    function setVisualMode(enabled) {
        clearCount()
        if (!flushNote() || !bible.ready || bible.verses.length === 0) return false
        pendingActionCollapse = null
        if (hasSelection) bible.selectVerses(bible.cursorVerse, bible.cursorVerse)
        else if (enabled) bible.selectVerses(bible.verses[0].number, bible.verses[0].number)
        if (bible.error.length) return false
        selectionAnchor = bible.cursorVerse
        let changed = verseMode !== enabled
        verseMode = enabled
        syncNote()
        if (changed) notify("Verse selection " + (verseMode ? "on" : "off"), true)
        return true
    }
    function extendVerse(delta) {
        if (!verseMode && !setVisualMode(true)) return
        moveVerse(delta, true)
    }
    function chapterEdge(last) {
        clearCount()
        if (!flushNote() || bible.verses.length === 0) return
        let number = bible.verses[last ? bible.verses.length - 1 : 0].number
        const from = beginJump()
        selectVerse(number, false)
        endJump(from)
        Qt.callLater(function() { app.scrollToVerse(bible.cursorVerse, false) })
    }
    function chapterStep(delta) {
        clearCount()
        if (!flushNote()) return
        savePosition()
        // Map once over the books, rather than opening every intervening chapter.
        let books = Array.from(bible.books)
        let chapters = []
        for (let book of books) {
            for (let number of book.chapterNumbers) chapters.push({ book: book.id, chapter: number })
        }
        let current = chapters.findIndex(function(entry) { return entry.book === bible.book && entry.chapter === bible.chapter })
        let target = Math.max(0, Math.min(chapters.length - 1, current + delta))
        if (current >= 0 && target !== current) bible.openChapter(chapters[target].book, chapters[target].chapter)
        readerFocus()
    }
    // gb, gB: the next or previous book, at its first chapter (a jump).
    function bookStep(delta) {
        const books = Array.from(bible.books)
        const index = books.findIndex(function(book) { return book.id === bible.book })
        const target = index >= 0 ? books[index + delta] : null
        if (!target) {
            sounds.play("boundary")
            notify((delta > 0 ? "No book after " : "No book before ") + (index >= 0 ? books[index].name : bible.passage), true)
            return
        }
        openChapter(target.id, target.chapterNumbers[0])
    }
    function jump(reference) { goToReference(reference, false) }
    // firstVerse: a chapter (no verse given) opens on its first verse, as the
    // palette does: "Galatians 2" selects Galatians 2:1.
    function goToReference(reference, firstVerse) {
        if (!flushNote()) return false
        // A verse the version joined to another reads as the one holding it, and says so.
        const joined = bible.resolveReference(reference).note
        const from = beginJump()
        if (!bible.navigate(reference)) return false
        if (firstVerse) selectFirstVerse()
        endJump(from)
        passagePalette.navigated = true
        passagePalette.close()
        readerFocus()
        pulseDestination()
        if (joined) notify(joined, true)
        return true
    }
    // The palette's chapters (its grid) open on their first verse too.
    function openChapter(book, chapter) {
        if (!flushNote()) return
        const from = beginJump()
        bible.openChapter(book, chapter)
        positionTimer.stop()
        setReaderY(0)
        restoringPosition = false
        savePosition()
        selectFirstVerse()
        endJump(from)
        // From the palette's grid; gb opens a chapter without it.
        if (passagePalette.visible) {
            passagePalette.navigated = true
            passagePalette.close()
        }
        readerFocus()
    }
    function selectFirstVerse() {
        if (hasSelection || !bible.ready || !bible.verses.length) return
        const first = bible.verses[0].number
        selectionAnchor = first
        bible.selectVerses(first, first)
        syncNote()
    }
    function openPalette(commands, resume) {
        clearCount()
        if (!flushNote()) return
        if (!resume) {
            resetBooks()
            referenceInput.text = commands || !bible.ready ? "> " : ""
            paletteCleared = false
            rememberPalette()
        } else if (paletteSnapshot) {
            const saved = paletteSnapshot
            paletteBookName = paletteSnapshot.name
            paletteBook = paletteSnapshot.book
            paletteHistory = !!paletteSnapshot.history && bible.historyEnabled
            referenceInput.text = paletteSnapshot.query
            paletteArrowUsed = paletteSnapshot.arrow
            paletteList.currentIndex = paletteSnapshot.row
            paletteList.positionViewAtIndex(paletteSnapshot.row, ListView.Contain)
            if (paletteTextMode) {
                pendingSearchResume = saved
                Qt.callLater(app.restoreSearchPalette)
            }
        }
        paletteCleared = false
        passagePalette.open()
        referenceInput.forceActiveFocus()
    }
    // The Passage palette at the reader's book, its chapter grid with the
    // current one chosen (clicking the chapter title); a book of one chapter
    // has no grid, so the books, it chosen.
    function openChapterList() {
        if (!bible.ready || bible.busy) { rejected(unavailableReason("books")); return }
        const book = Array.from(bible.books).find(function(b) { return b.id === bible.book })
        if (!book) { rejected(); return }
        openPalette(false)
        if (!passagePalette.visible) return
        if (book.chapterNumbers.length === 1) {
            paletteHistory = false
            paletteBook = book.id
            backToBooks()
            return
        }
        paletteBookName = book.name
        paletteBook = book.id
        referenceInput.text = ""
        paletteArrowUsed = true
        const row = Math.max(0, Array.from(book.chapterNumbers).indexOf(bible.chapter))
        paletteChapters.currentIndex = row
        paletteChapters.positionViewAtIndex(row, GridView.Contain)
        referenceInput.forceActiveFocus()
    }
    function rememberPalette() {
        paletteSnapshot = { query: referenceInput.text, book: paletteBook, history: paletteHistory,
            name: paletteBookName, row: paletteList.currentIndex, arrow: paletteArrowUsed,
            position: paletteList.contentY, generation: bible.textGeneration }
    }
    // One esc closes the palette in any mode; space resumes it, query and all.
    function escapePalette() { passagePalette.close() }
    function paletteMode() { return referenceInput.text.trim().startsWith(">") ? "commands" : paletteTextMode ? "search" : paletteHistory ? "history" : "passage" }
    // A different mode's key switches the open palette; its own key does nothing.
    function showPaletteMode(mode) {
        if (passagePalette.visible && paletteMode() === mode) return
        setPaletteMode(mode)
    }
    function openNotes(focusEditor) {
        if (!bible.ready || bible.busy) return
        clearCount()
        if (!notesOpen) openedNoteActionScope = actionScope()
        // From another panel, the Margin stays open and turns to the note.
        const turning = marginOpen && !notesOpen
        marginMode = "notes"
        notesDrawer.focusEditor = focusEditor
        notesDrawer.open()
        if (loadedNoteReference !== bible.selectionReference) syncNote()
        Qt.callLater(app.keepSelectionInView)
        if (focusEditor && hasSelection) {
            notePreview = false
            if (notesDrawer.shown) focusNoteEnd()
        } else if (focusEditor && turning) notesPanel.forceActiveFocus()
    }
    function focusNoteEnd() { noteEditor.forceActiveFocus(); noteEditor.cursorPosition = noteEditor.length }
    // Closes the Notes drawer with the keyboard already outside it: a drawer
    // that closes with focus hands it back when its exit ends, over whatever
    // opened meanwhile (a palette typed into during the exit).
    function dismissNotesDrawer() {
        if (notesDrawer.visible && focusWithin(notesDrawer.contentItem.parent)) readerFocus()
        notesDrawer.close()
    }
    function closeNotes() {
        if (!flushNote()) return false
        dismissNotesDrawer()
        editingPanelClosed()
        return true
    }
    // The Margin turned to a panel (named by the action that opens it), the
    // one it leaves saving its drafts first.
    function turnMargin(panel) {
        // See also needs a passage; after opening a chapter nothing is selected
        // yet, so it follows the first verse, as entering Visual mode does.
        if (panel === "related" && !hasSelection && bible.ready && bible.verses.length) {
            bible.selectVerses(bible.verses[0].number, bible.verses[0].number)
            selectionAnchor = bible.cursorVerse
        }
        if (sidePanel !== panel && !leaveSidePanel(panel)) return
        if (panel === "notes") openNotes(true)
        else if (panel === "annotations") openMarks()
        else if (panel === "desk") openDesk()
        else if (panel === "commentary") openCommentary()
        else tagsUi.openRelated()
    }
    // A panel's tab, or its button in the footer: its key's command, from
    // wherever the keyboard is (typing in a note, a row of Marks).
    function openMarginPanel(panel) {
        if (!bible.ready || bible.busy || modalOpen) { rejected(); return }
        clearCount()
        turnMargin(panel)
    }
    // tab with the keyboard in the Margin: the panel after this one, as the
    // tabs order them (SidePanelHeader), and shift tab the one before, round.
    readonly property var marginTabs: ["notes", "annotations", "related", "commentary", "desk"]
    function stepMargin(direction) {
        const at = marginTabs.indexOf(sidePanel)
        if (at >= 0) openMarginPanel(marginTabs[(at + direction + marginTabs.length) % marginTabs.length])
    }
    // esc in a side panel closes it, its drafts saved (leaveSidePanel), and
    // the keyboard returns to the reader.
    function closePanel() { if (leaveSidePanel("")) readerFocus() }
    // ctrl w (F6): the keyboard to the open side panel, or back to the
    // reader, the panel staying open (Notes follows the selection there).
    function switchPane() {
        if (!sidePanel.length) { rejected(unavailableReason("switchPane")); return }
        if (marginKeys) {
            if (!flushNote() || (markEditKey.length && !finishMarkNote(false))) return
            readerFocus()
        } else {
            marginKeys = true
            restorePanelFocus()
        }
    }
    // While the reader has the keyboard, a side panel's hints are this one;
    // while the panel has it, its own few keys, then "more" (moreHint).
    readonly property var panelAwayHints: [[actionKeys("switchPane")[0], "keys here", switchPane]]
    // The current row of a side panel's list while the reader has the
    // keyboard: grey, as an inactive selection (the accent tint while it has it).
    readonly property color inactiveRowColor: tint(desktop.muted, 0.16)
    function toggleNotes() {
        if (notesOpen) closeNotes()
        else openNotes(true)
    }
    function requestRestore(file) {
        if (!flushNote()) return
        restoreConfirmation.backupFile = file
        restoreConfirmation.open()
    }
    function confirmRestore() {
        if (!flushNote()) return
        attempting("restore that backup")
        if (bible.importBackup(restoreConfirmation.backupFile)) {
            syncNote()
            restoreConfirmation.close()
            notify("Backup restored", true)
        }
    }
    function copyPassage(plainText) {
        clearCount()
        if (!flushNote()) return
        const scope = actionScope()
        const reference = hasSelection ? bible.selectionReference : bible.passage
        const first = hasSelection ? bible.selectedStart : 0, last = bible.selectedEnd
        if (bible.copySelection(!!plainText).length > 0) {
            if (first > 0) flashVerses(first, last); else flashChapter()
            completeRangeAction(scope, false)
            notify(reference + (plainText ? " copied as plain text" : " copied"))
            sounds.play("chime")
        }
    }
    // gy: only the reference ("John 3:16–18"), the chapter's without a selection.
    function copyReference() {
        const scope = actionScope()
        const reference = hasSelection ? bible.selectionReference : bible.passage
        const first = hasSelection ? bible.selectedStart : 0, last = bible.selectedEnd
        bible.copyText(reference)
        if (first > 0) flashVerses(first, last); else flashChapter()
        completeRangeAction(scope, false)
        notify("Reference " + reference + " copied")
        sounds.play("chime")
    }
    // x; with a count (2x), in that highlighter's color, the one x uses from then on.
    function highlightPassage(color) {
        if (!hasSelection || !flushNote()) return
        if (color > highlightInks.length) { rejected("The highlighters are 1 to " + highlightInks.length + ": " + highlightNames.join(", ")); return }
        const scope = actionScope()
        attempting(bible.selectionHighlighted ? "remove the highlight" : "highlight " + bible.selectionReference)
        if (bible.toggleHighlight(color || 0)) {
            const added = bible.selectionHighlighted
            completeRangeAction(scope, false)
            if (added && color) notify("Highlighted in " + highlightNames[color - 1])
            sounds.play(added ? "chime" : "remove")
        } else sounds.play("error")
    }
    // This window's last change to marks, notes, or tags, wherever it is; the
    // toast names it ("Highlight on John 3:16 undone"). A change made since in
    // another window stops it, with a toast saying so.
    function undoChange(undo) {
        const label = undo ? bible.undoLabel : bible.redoLabel
        if (!(undo ? bible.undo() : bible.redo())) {
            notify(bible.error.replace(/\.$/, ""), true)
            bible.clearError()
            return
        }
        syncNote()
        notify(label.charAt(0).toUpperCase() + label.slice(1) + (undo ? " undone" : " redone"), true)
        sounds.play("tick")
    }
    // The Desk: one Markdown page shared by every window (bible.deskPage),
    // shown in the Margin in place of the note. d adds a passage's
    // quotation at its end (u takes it off again); the page is written like
    // a note: it saves after a pause and before anything else happens
    // (flushNote), only over the text it started from, and a change from
    // another window under a draft keeps the draft and offers both.
    property bool deskPreview: false
    property string loadedDeskText: ""
    property bool deskConflict: false
    property bool syncingDesk: false
    readonly property var deskLinks: deskOpen ? Array.from(bible.passageLinks(deskEditor.text)) : []
    readonly property var deskLinkAtCursor: {
        const at = deskEditor.cursorPosition
        return deskLinks.find(function(link) { return at >= link.start && at <= link.start + link.length }) || null
    }
    readonly property string deskUrlAtCursor: deskOpen ? urlAt(deskEditor.text, deskEditor.cursorPosition) : ""
    Timer { id: deskSaveTimer; interval: app.noteSaveDelay; onTriggered: app.flushDesk() }
    // Commentary in the Margin: an installed commentary on the chapter read.
    function openCommentary() {
        if (!bible.ready || bible.busy) return
        clearCount()
        const shown = notesDrawer.shown
        marginMode = "commentary"
        notesDrawer.focusEditor = true
        notesDrawer.open()
        if (shown) commentaryUi.focusList()
        Qt.callLater(app.keepSelectionInView)
    }
    // An entry's menu (its right click, its ⋯, the menu key): Select its verse · Copy · Add to Desk.
    function openCommentaryMenu(index, sceneX, sceneY) {
        const section = commentaryUi.sections[index]
        if (!section) return
        contextMenu.show("commentary", [
            { id: "select", text: "Select " + section.title, shortcut: KeyNotation.format("Return"), enabled: section.kind === "entry" && verseRows.includes(section.first),
                run: function() { commentaryUi.selectSection(index) } },
            { id: "copy", text: "Copy", shortcut: KeyNotation.format("Y"), run: function() { commentaryUi.copySection(index) } },
            { id: "desk", text: "Add to Desk", shortcut: KeyNotation.format("D"), run: function() { commentaryUi.deskSection(index) } }
        ], sceneX, sceneY)
    }
    // Commentaries and the words: what AO Lab offers, installed and removed
    // (the Commentary panel's Add…, Commands, and the word peek without them).
    // (Those on this device first, each group in the catalog's order.)
    readonly property var studyEntries: {
        const all = Array.from(study.catalog)
        return all.filter(function(entry) { return entry.installed }).concat(all.filter(function(entry) { return !entry.installed }))
    }
    // The row chosen stays the one chosen as an install moves it to the first group.
    property string studyChosen: ""
    onStudyShownChanged: {
        const at = studyChosen.length ? studyShown.findIndex(function(entry) { return entry.id === app.studyChosen }) : -1
        if (at >= 0 && at !== studyList.currentIndex) Qt.callLater(function() { studyList.currentIndex = at; studyList.positionViewAtIndex(at, ListView.Contain) })
    }
    // Those its search finds: by name, ID, and what each says of itself.
    readonly property var studyShown: {
        const query = studyFilter.text.trim().toLowerCase()
        if (!query.length) return studyEntries
        return studyEntries.filter(function(entry) {
            return (entry.name + " " + entry.shortName + " " + entry.id + " " + (entry.blurb || "")).toLowerCase().includes(query)
        })
    }
    function studyName(id) {
        const entry = studyEntries.find(function(row) { return row.id === id })
        return entry ? entry.shortName : id
    }
    function openStudyLibrary(id) {
        if (bible.busy) { rejected(unavailableReason("studyLibrary")); return }
        clearCount()
        studyFilter.text = ""
        const at = typeof id === "string" ? studyEntries.findIndex(function(row) { return row.id === id }) : -1
        studyList.currentIndex = at >= 0 ? at : study.busy ? Math.max(0, studyEntries.findIndex(function(row) { return row.id === app.study.installing })) : 0
        studyList.positionViewAtIndex(studyList.currentIndex, ListView.Contain)
        studyDialog.open()
    }
    // What a row says of itself, and how its rights stand.
    function studyState(entry) {
        if (study.installing === entry.id) return Math.round(study.progress * 100) + "%"
        return !entry.installed ? "" : entry.current ? "Installed" : "Installed · AO Lab has another revision"
    }
    function studyRights(entry) {
        const url = entry.licenseUrl || ""
        const terms = entry.kind === "words" || url.includes("publicdomain") ? "Public domain" : url.includes("by-sa") ? "CC BY-SA 4.0"
            : url.includes("crosswire") ? "As CrossWire distributes it" : "See its terms"
        return terms + (url.length ? " · " + url.replace(/^https?:\/\//, "") : "")
    }
    function moveStudyRow(delta) {
        const next = studyList.currentIndex + delta
        if (next < 0 || next >= studyList.count) { sounds.play("boundary"); return }
        studyList.currentIndex = next
        studyList.positionViewAtIndex(next, ListView.Contain)
    }
    // enter: installs it (again, to have AO Lab's copy as it is now), or stops its download.
    function actOnStudyRow(index) {
        const entry = studyShown[index]
        if (!entry) { rejected(); return }
        if (study.installing === entry.id) { study.cancel(); notify("Stopped downloading " + entry.shortName, true); return }
        if (study.busy) { rejected("Wait for " + studyName(study.installing) + " to finish downloading"); return }
        study.install(entry.id)
    }
    function removeStudyRow(index) {
        const entry = studyShown[index]
        if (!entry || !entry.installed) { rejected(entry ? entry.shortName + " is not installed" : ""); return }
        if (!study.remove(entry.id)) { rejected(study.error); return }
        notify("Removed " + entry.shortName, true)
    }
    function openStudyRowMenu(index, sceneX, sceneY) {
        const entry = studyShown[index]
        if (!entry) return
        studyList.currentIndex = index
        const downloading = study.installing === entry.id
        contextMenu.show("study", [
            { id: "install", text: downloading ? "Stop downloading" : entry.installed ? "Download again" : "Install", shortcut: KeyNotation.format("Return"),
                enabled: downloading || !study.busy, run: function() { app.actOnStudyRow(index) } },
            menuDivider,
            { id: "remove", text: "Remove", shortcut: KeyNotation.format("Delete"), enabled: !!entry.installed, run: function() { app.removeStudyRow(index) } }
        ], sceneX, sceneY)
    }
    // The library's keys, from its search field or anywhere in it: ↑ ↓
    // choose, enter installs, and delete removes where it deletes no text
    // (as in History); paging keys scroll the list.
    function studyKey(event) {
        const mods = event.modifiers & ~Qt.KeypadModifier
        const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
        if (mods === Qt.NoModifier && event.key === Qt.Key_Down) moveStudyRow(1)
        else if (mods === Qt.NoModifier && event.key === Qt.Key_Up) moveStudyRow(-1)
        else if (mods === Qt.NoModifier && enter) actOnStudyRow(studyList.currentIndex)
        else if (mods === Qt.NoModifier && event.key === Qt.Key_Delete
                && studyFilter.cursorPosition === studyFilter.text.length && !studyFilter.selectedText.length) removeStudyRow(studyList.currentIndex)
        else {
            if ([Qt.Key_PageUp, Qt.Key_PageDown].includes(event.key) || (mods === Qt.ControlModifier && [Qt.Key_D, Qt.Key_U].includes(event.key))) scrollKey(studyList, event)
            return
        }
        event.accepted = true
    }
    function studyHintParts() {
        const entry = studyShown[studyList.currentIndex]
        if (!entry) return [moreHint]
        const downloading = study.installing === entry.id
        return [["Return", downloading ? "stop" : entry.installed ? "download again" : "install", function() { app.actOnStudyRow(studyList.currentIndex) },
            downloading || !study.busy], moreHint]
    }
    Connections {
        target: app.study
        function onInstalled(id) { app.notify("Installed " + app.studyName(id), true); sounds.play("chime") }
        // (Shown in the dialog while it is open.)
        function onErrorChanged() { if (app.study.error.length && !studyDialog.visible) { app.notify(app.study.error); sounds.play("error") } }
    }
    // s: the cursor verse's words in their own language (the Berean Standard
    // Bible's interlinear tables), a row each in a peek: as written and said,
    // what the BSB has for it, its parsing, and its Strong's number and
    // dictionary form. enter opens the highlighted word: its definition, then
    // every verse with it (enter there goes to one; backspace comes back).
    property var wordRows: []
    property var wordStudy: null
    function peekWords() {
        if (bible.busy || modalOpen) return
        if (!hasSelection) { rejected(unavailableReason("words")); return }
        if (!study.wordsInstalled) { notify("Install Original languages to see a verse's words", true); openStudyLibrary(studyEntries.length ? studyEntries[0].id : ""); return }
        const verse = charMode && charCursor ? charCursor.verse : bible.cursorVerse
        const reference = bible.passageReference(bible.book, bible.chapter, verse)
        const rows = Array.from(study.words(bible.book, bible.chapter, verse))
        if (!rows.length) { rejected("No words for " + reference + ": the Berean Standard Bible numbers its verses otherwise, or lacks it"); return }
        wordRows = rows
        wordStudy = null
        // In character selection, the peek opens at the word that the cursor
        // is on. Only the Berean Standard Bible's text has a place for each
        // word (wordPlaces): in all other text it opens at the first word.
        let at = 0
        if (charMode && charCursor) {
            const offset = charCursor.offset
            const place = Array.from(study.wordPlaces(bible.book, bible.chapter, verse, verseText(verse)))
                .find(function(word) { return offset >= word.start && offset < word.start + word.length })
            const found = place ? rows.findIndex(function(row) { return row.position === place.position }) : -1
            if (found >= 0) at = found
        }
        showWordRows(reference, at)
        const point = verseMenuPoint(verse)
        peekCard.show(point.x, point.y, 0)
    }
    function showWordRows(reference, at) {
        const languages = { greek: "Greek", hebrew: "Hebrew", aramaic: "Aramaic" }
        peekKind = "words"
        peekIndex = -1
        peekCard.title = "Words · " + reference + " · " + (languages[wordRows[0].language] || "BSB interlinear") + " · " + wordRows.length
        peekCard.body = ""
        peekCard.rows = wordRows.map(function(row) {
            return { title: [row.gloss || "\u2014", row.parsingFull].filter(function(part) { return !!part }).join(" · "),
                text: row.text + "   " + row.transliteration + (row.strongs ? "\n" + row.strongs + " " + row.lemma + (row.meaning ? " · " + row.meaning : "") : ""), muted: false,
                // The strip's cell, and the line under the strip for the word the cursor is on.
                word: row.text, said: row.transliteration, gloss: row.gloss || "\u2014",
                detail: (row.lemma ? '<font color="' + desktop.accent + '">' + KeyNotation.escapeHtml(row.lemma) + "</font>" : "")
                    + (row.meaning ? " · <font color=\"" + desktop.foreground + "\">" + KeyNotation.escapeHtml(row.meaning) + "</font>" : "")
                    + (row.strongs ? "  " + KeyNotation.escapeHtml(row.strongs) : "") + (row.parsingFull ? " · " + KeyNotation.escapeHtml(row.parsingFull) : "") }
        })
        compareRow = at
        peekCard.currentRow = at
    }
    // The highlighted word, studied: what the lexicon says of it, then the verses with it as the version read has them.
    readonly property int wordVerseLimit: 200
    function openWordStudy() {
        const row = wordRows[compareRow]
        if (!row || !row.strongs) { rejected(row ? "No Strong's number for this word" : ""); return }
        const word = study.lexeme(row.strongs)
        const verses = Array.from(study.wordVerses(row.strongs, wordVerseLimit))
        const rows = [{ title: row.strongs + " · " + (word.lemma || row.text) + (word.transliteration ? " (" + word.transliteration + ")" : "") + (word.meaning ? " · " + word.meaning : ""),
            text: word.definition || (word.meaning ? word.meaning : "No definition in the brief lexicon"), muted: false, scope: null }]
        for (const verse of verses) {
            const scope = { versionId: bible.versionId, book: verse.book, chapter: verse.chapter, start: verse.verse, endBook: verse.book, endChapter: verse.chapter, end: verse.verse }
            const passage = bible.readScope(scope)
            rows.push(passage.error ? { title: bible.passageReference(verse.book, verse.chapter, verse.verse), text: "Not in " + bible.versionAbbreviation, muted: true, scope: null }
                : { title: passage.reference, text: passage.plain, muted: false, scope: Object.assign({ reference: passage.reference }, scope) })
        }
        wordStudy = { rows: rows, back: compareRow, reference: peekCard.title }
        peekKind = "wordVerses"
        peekCard.title = (word.lemma || row.text) + " · " + (word.verses > verses.length ? "the first " + verses.length + " of " : "") + (word.verses === 1 ? "1 verse" : word.verses + " verses")
        peekCard.rows = rows.map(function(entry) { return { title: entry.title, text: entry.text, muted: entry.muted } })
        compareRow = 0
        peekCard.currentRow = 0
    }
    function closeWordStudy() {
        if (!wordStudy) return
        const back = wordStudy.back
        wordStudy = null
        showWordRows(bible.passageReference(bible.book, bible.chapter, charMode && charCursor ? charCursor.verse : bible.cursorVerse), back)
    }
    function openWordVerse() {
        const row = wordStudy ? wordStudy.rows[compareRow] : null
        if (!row || !row.scope) { rejected(row && compareRow > 0 ? "Not in " + bible.versionAbbreviation : ""); return }
        peekCard.close()
        if (charMode) endCharMode()
        const from = beginJump()
        if (openLocation(Object.assign({ position: 0 }, row.scope))) endJump(from)
    }
    function copyWord() {
        if (peekKind === "wordVerses") {
            const row = wordStudy ? wordStudy.rows[compareRow] : null
            if (!row) return
            peekCard.close()
            if (row.scope) copyScope(row.scope); else copyText(row.title + "\n\n" + row.text, "Word")
            return
        }
        const row = wordRows[compareRow]
        if (!row) return
        peekCard.close()
        copyText(row.text + " (" + row.transliteration + ")" + (row.gloss ? " \u2014 " + row.gloss : "") + (row.strongs ? " · " + row.strongs + " " + row.lemma + (row.meaning ? ", " + row.meaning : "") : ""), "Word")
    }
    function openDesk() {
        if (!bible.ready || bible.busy) return
        clearCount()
        if (deskEditor.text === loadedDeskText) loadSavedDesk()
        const shown = notesDrawer.shown
        marginMode = "desk"
        notesDrawer.focusEditor = true
        notesDrawer.open()
        if (shown) focusDesk()
        Qt.callLater(app.keepSelectionInView)
    }
    // Marks in the Margin: opened afresh (not turned to from itself), it
    // starts unfiltered at the first row here.
    function openMarks() {
        if (!bible.ready) return
        clearCount()
        const shown = notesDrawer.shown, fresh = !marksOpen
        marginMode = "marks"
        notesDrawer.focusEditor = true
        if (fresh) {
            clearSavedQuery()
            refreshMarks()
            collectionList.currentIndex = initialSavedRow()
        }
        notesDrawer.open()
        if (shown) focusSavedList()
        Qt.callLater(app.keepSelectionInView)
    }
    // See also in the Margin (TagsPanel roots it first).
    function openRelatedPanel() {
        const shown = notesDrawer.shown
        marginMode = "related"
        notesDrawer.focusEditor = true
        notesDrawer.open()
        if (shown) tagsUi.focusResults()
    }
    function focusDesk() {
        if (deskPreview) deskPreviewText.forceActiveFocus()
        else { deskEditor.forceActiveFocus(); deskEditor.cursorPosition = deskEditor.length }
    }
    function loadSavedDesk() {
        syncingDesk = true
        loadedDeskText = bible.deskPage
        if (deskEditor.text !== bible.deskPage) deskEditor.text = bible.deskPage
        deskConflict = false
        syncingDesk = false
    }
    // A new page (another window's, or this one's own save) replaces the
    // editor's text unless it holds a draft; a draft the page changed under
    // is a conflict.
    function syncDesk() {
        if (deskEditor.text === loadedDeskText) loadSavedDesk()
        else if (deskEditor.text === bible.deskPage) { loadedDeskText = bible.deskPage; deskConflict = false }
        else if (bible.deskPage !== loadedDeskText) deskConflict = true
    }
    function flushDesk() {
        deskSaveTimer.stop()
        if (deskEditor.text === loadedDeskText) return true
        if (deskConflict) return false
        attempting("save the Desk")
        if (bible.setDeskPage(deskEditor.text, loadedDeskText)) { attempt = ""; loadedDeskText = deskEditor.text; return true }
        syncDesk()
        return false
    }
    readonly property bool canKeepDeskDraft: deskConflict && !bible.busy
    function keepDeskDraft() {
        if (!canKeepDeskDraft) { rejected(); return }
        loadedDeskText = bible.deskPage
        deskConflict = false
        flushDesk()
    }
    function useSavedDesk() { if (deskConflict) loadSavedDesk(); else rejected() }
    function toggleDeskPreview() {
        if (!deskOpen) { rejected(); return }
        if (deskPreview) {
            deskPreview = false
            deskEditor.forceActiveFocus()
        } else if (flushDesk()) {
            deskPreview = true
            deskPreviewText.forceActiveFocus()
        }
    }
    // alt enter in the Desk: a passage link opens in the reader, a web address in the browser.
    function openDeskLinkAtCursor() {
        if (deskLinkAtCursor) return followPassageLink(deskLinkAtCursor.reference)
        if (deskUrlAtCursor.length) { desktop.openExternal(deskUrlAtCursor); return true }
        sounds.play("boundary")
        return false
    }
    // The Desk editor's own keys: tab and shift tab turn the Margin (an
    // editor takes them before a window shortcut can), alt enter follows the
    // link at the cursor, ctrl s and ctrl shift S settle another window's change.
    // The keys a note's, the Desk's, and a mark's in-place editor share. True
    // when the key was one of them.
    function editorKey(editor, event, ink) {
        // ctrl y redoes typing, as ctrl shift Z does (the redo key in most
        // editors; Qt gives it only on Windows).
        if (event.key === Qt.Key_Y && event.modifiers === Qt.ControlModifier) {
            if (editor.canRedo) editor.redo()
            event.accepted = true
            return true
        }
        // ctrl z right after Clean up formatting: the caret back where it was
        // (Qt's undo alone leaves it at the page's top).
        if (event.key === Qt.Key_Z && event.modifiers === Qt.ControlModifier && ink && ink.caretBeforeTidy() >= 0) {
            const caret = ink.caretBeforeTidy()
            editor.undo()
            editor.cursorPosition = Math.min(caret, editor.length)
            event.accepted = true
            return true
        }
        // ↓ on the last line goes to its end and ↑ on the first to its start,
        // shift selecting to there, as editors do where a line has no line
        // past it (a [[ suggestion's arrows choose it instead).
        const down = event.key === Qt.Key_Down, up = event.key === Qt.Key_Up
        const plain = (event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier)) === Qt.NoModifier
        if ((down || up) && plain && !(editor === noteEditor && linkSuggesting && linkSuggestions.length)) {
            const edge = down ? editor.length : 0
            if (editor.cursorPosition === edge || editor.positionToRectangle(editor.cursorPosition).y !== editor.positionToRectangle(edge).y) return false
            if (event.modifiers & Qt.ShiftModifier) editor.moveCursorSelection(edge, TextEdit.SelectCharacters)
            else editor.cursorPosition = edge
            event.accepted = true
            return true
        }
        return false
    }
    function deskKey(event) {
        if (editorKey(deskEditor, event, deskInk)) return
        const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
        if (event.key === Qt.Key_Tab && event.modifiers === Qt.NoModifier) stepMargin(1)
        else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && event.modifiers === Qt.ShiftModifier)) stepMargin(-1)
        else if (event.key === Qt.Key_S && (event.modifiers === Qt.ControlModifier || event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier))) {
            if (event.modifiers & Qt.ShiftModifier) useSavedDesk(); else keepDeskDraft()
        } else if (event.key === Qt.Key_D && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier)) {
            requestCleanDesk()
        } else if (enter && event.modifiers === Qt.AltModifier) openDeskLinkAtCursor()
        else return
        event.accepted = true
    }
    // In Write mode, while the keyboard is in the Margin, the page keeps it.
    function keepDeskEditorFocus() {
        if (!deskOpen || deskPreview || !marginKeys || dialogOpen || modalOpen || bible.busy || deskEditor.activeFocus) return
        const item = activeFocusItem
        if (!item || item === notesDrawer.contentItem.parent || focusWithin(notesDrawer.contentItem)) deskEditor.forceActiveFocus()
    }
    // Adds a passage's quotation to the Desk, in every window; an open Desk
    // shows its end.
    function addToDesk(scope) {
        if (bible.busy || !scope) { rejected(unavailableReason("toggleDesk")); return false }
        if (!flushNote()) return false
        const reference = bible.appendToDesk(scope)
        if (!reference.length) { sounds.play("error"); return false }
        notify(reference + " added to the Desk", true)
        sounds.play("chime")
        if (deskOpen) Qt.callLater(function() {
            if (!deskEditor.activeFocus) deskEditor.cursorPosition = deskEditor.length
            const view = (app.deskPreview ? deskPreviewScroll : deskEditorScroll).contentItem as Flickable
            view.contentY = Math.max(0, view.contentHeight - view.height)
        })
        return true
    }
    // Words that are not a passage's (a commentary's entry), quoted on the Desk under their source.
    function addQuoteToDesk(text, source) {
        if (bible.busy || !flushNote()) return false
        if (!bible.appendQuoteToDesk(text, source)) { sounds.play("error"); return false }
        notify(source + " added to the Desk", true)
        sounds.play("chime")
        return true
    }
    // Clean Desk empties the page in every window, after confirming (u undoes it).
    function requestCleanDesk() {
        if (bible.busy || !flushNote()) return
        if (!bible.deskPage.length) { notify("The Desk is already clean", true); return }
        cleanDeskConfirmation.open()
    }
    function confirmCleanDesk() {
        if (bible.busy || !flushNote()) return
        if (!bible.cleanDesk()) return
        cleanDeskConfirmation.close()
        sounds.play("remove")
        notify("Cleaned the Desk · " + keyText("undo") + " brings it back", true)
    }
    function addPassageToDesk() {
        if (!hasSelection) { rejected(unavailableReason("toggleDesk")); return }
        const scope = actionScope()
        if (addToDesk(bible.tagScope())) completeRangeAction(scope, false)
    }
    // History. Each window keeps an in-memory jump stack (never saved): every
    // jump records instantly; verse and chapter steps do not. [ and ] travel it
    // like a browser; - swaps with the previous jump. The shared, persistent
    // History list only records a location once it is kept for historyDwellMs.
    property var jumpStack: []
    property int jumpIndex: -1
    // Where this window was before its latest jump or travel: - returns there.
    property int jumpPrevious: -1
    property int historyDwellMs: 5000
    property string dwellChapterKey: ""
    property bool dwellPending: false
    readonly property var locationKeys: ["versionId", "book", "chapter", "start", "endBook", "endChapter", "end"]
    function sameLocation(a, b) {
        return !!a && !!b && locationKeys.every(function(key) { return a[key] === b[key] })
    }
    function locationNow() {
        if (!bible.ready) return null
        // A long chapter's rows still coming are made now: savePosition saves
        // nothing over them, and the place left would be the chapter's top.
        if (!restoringPosition && verseHost.item && verseHost.item.building) { verseHost.item.finish(); layOutReader() }
        savePosition()
        const location = bible.currentLocation()
        return location && location.versionId ? location : null
    }
    function beginJump() { return locationNow() }
    function endJump(from) {
        const to = bible.ready ? bible.currentLocation() : null
        if (!from || !to || !to.versionId || sameLocation(from, to)) return
        let stack = jumpStack.slice(0, jumpIndex + 1)
        if (stack.length) stack[stack.length - 1] = from
        else stack.push(from)
        stack.push(to)
        if (stack.length > 200) stack = stack.slice(stack.length - 200)
        jumpStack = stack
        jumpIndex = stack.length - 1
        jumpPrevious = jumpIndex - 1
        restartDwell()
    }
    function restartDwell() {
        dwellChapterKey = bible.ready ? bible.versionId + ":" + bible.book + ":" + bible.chapter : ""
        dwellPending = bible.ready
        if (bible.ready && bible.historyEnabled) historyDwellTimer.restart()
        else historyDwellTimer.stop()
    }
    function recordVisit() {
        if (!bible.ready || !bible.historyEnabled || bible.busy) return
        dwellPending = false
        savePosition()
        bible.recordHistory()
    }
    // Opens a saved location (jump stack or History row) with its scroll position.
    function openLocation(location) {
        if (!location || !flushNote()) return false
        if (!bible.openLocation(location)) {
            sounds.play("error")
            notify(bible.error || "That passage is no longer available", true)
            return false
        }
        clearTextSelection()
        selectionAnchor = bible.crossChapterSelection ? 0 : bible.selectedStart
        syncNote()
        restorePosition(false)
        readerFocus()
        pulseDestination()
        restartDwell()
        return true
    }
    function travelJump(target) {
        if (target < 0 || target >= jumpStack.length || target === jumpIndex) return false
        if (!flushNote()) return false
        const stack = jumpStack.slice()
        const here = locationNow()
        if (here) stack[jumpIndex] = here
        if (!openLocation(stack[target])) return false
        jumpStack = stack
        jumpPrevious = jumpIndex
        jumpIndex = target
        return true
    }
    function historyStep(delta) {
        const target = Math.max(0, Math.min(jumpStack.length - 1, jumpIndex + delta))
        if (!jumpStack.length || target === jumpIndex) {
            notify(delta < 0 ? "No earlier jump" : "No later jump", true)
            return
        }
        travelJump(target)
    }
    // Swaps with the location before the latest jump or [ ] step; repeating flips back.
    function historySwap() {
        if (jumpPrevious < 0 || jumpPrevious >= jumpStack.length || jumpPrevious === jumpIndex) { notify("No previous jump", true); return }
        travelJump(jumpPrevious)
    }
    // The jump stack position as a History row: the newest saved visit of the
    // current stack location.
    readonly property int historyCurrentId: {
        const here = jumpIndex >= 0 ? jumpStack[jumpIndex] : null
        const rows = Array.from(bible.history)
        const current = here ? rows.find(function(row) { return app.sameLocation(row, here) }) : null
        return current ? current.id : -1
    }
    function historyEntry(id) { return Array.from(bible.history).find(function(entry) { return entry.id === id }) }
    function openHistoryItem(id) {
        if (bible.busy) return
        const entry = historyEntry(id)
        if (!entry || !flushNote()) return
        if (!entry.available) { rejected(entry.versionAbbreviation + " is not installed"); return }
        const from = beginJump()
        if (!openLocation(entry)) return
        endJump(from)
        passagePalette.navigated = true
        passagePalette.close()
        readerFocus()
    }
    function copyHistoryItem(id, plainText) {
        if (bible.busy) return
        const entry = historyEntry(id)
        if (!entry) return
        const scope = historyScope(entry)
        if (!scope) { rejected(entry.versionAbbreviation + " is not installed"); return }
        if (bible.copyScope(scope, !!plainText).length > 0) {
            notify(entry.reference + " · " + entry.versionAbbreviation + (plainText ? " copied as plain text" : " copied"), true)
            sounds.play("chime")
        } else sounds.play("error")
    }
    function historyScope(entry) {
        if (!entry || entry.start) return entry
        return entry.available && entry.firstVerse ? Object.assign({}, entry, { start: entry.firstVerse, end: entry.lastVerse }) : null
    }
    function addHistoryToDesk(id) {
        if (bible.busy) return
        const entry = historyEntry(id)
        const scope = historyScope(entry)
        if (!scope || !entry.available) { rejected(entry.versionAbbreviation + " is not installed"); return }
        addToDesk(scope)
    }
    function removeHistoryItem(id) {
        if (bible.busy) return
        if (!historyEntry(id)) return
        // The palette's History keeps its place: the row below moves up.
        const row = paletteResults.currentIndex
        if (bible.removeHistoryItem(id)) {
            sounds.play("remove")
            if (passagePalette.visible) Qt.callLater(function() {
                paletteResults.currentIndex = Math.max(0, Math.min(paletteResults.count - 1, row))
                referenceInput.forceActiveFocus()
            })
        }
    }
    function requestClearHistory() {
        if (bible.busy) return
        if (!bible.history.length && !bible.recentQueries.length) { notify("History is already empty", true); return }
        clearHistoryConfirmation.open()
    }
    function confirmClearHistory() {
        if (bible.busy) return
        const count = bible.history.length
        if (bible.clearHistory()) {
            clearHistoryConfirmation.close()
            sounds.play("remove")
            notify("Cleared History · " + count + (count === 1 ? " passage removed" : " passages removed"), true)
        }
    }
    function toggleHistoryEnabled() {
        const enable = !bible.historyEnabled
        if (!enable && paletteHistory) resetBooks()
        if (!bible.setHistoryEnabled(enable)) { sounds.play("error"); return }
        restartDwell()
        notify(enable ? "History enabled" : "History disabled · cleared", true)
        sounds.play("tick")
    }
    // Today, Yesterday, Earlier by local calendar day.
    function historyGroup(visitedAt) {
        const visited = new Date(visitedAt)
        const today = new Date(); today.setHours(0, 0, 0, 0)
        const day = new Date(visited); day.setHours(0, 0, 0, 0)
        const days = Math.round((today - day) / 86400000)
        return days <= 0 ? "Today" : days === 1 ? "Yesterday" : "Earlier"
    }
    function historyTime(visitedAt) {
        const visited = new Date(visitedAt)
        return historyGroup(visitedAt) === "Earlier"
            ? visited.toLocaleDateString(Qt.locale(), "MMM d") + " · " + visited.toLocaleTimeString(Qt.locale(), Locale.ShortFormat)
            : visited.toLocaleTimeString(Qt.locale(), Locale.ShortFormat)
    }
    readonly property var historyRows: Array.from(bible.history).map(function(entry) {
        return Object.assign({ group: app.historyGroup(entry.visitedAt) }, entry)
    })
    // A History row's menu (recent passages and the palette's History).
    function historyRowMenu(entry) {
        const ready = !bible.busy
        const id = entry.id
        const scope = historyScope(entry)
        return RowMenu.entries(app, { busy: bible.busy, keys: false, scope: scope,
            open: function() { app.openHistoryItem(id) }, canOpen: entry.available, canCopy: entry.available && !!scope,
            copy: function() { app.copyHistoryItem(id) }, copyPlain: function() { app.copyHistoryItem(id, true) },
            desk: function() { app.addHistoryToDesk(id) }, canDesk: entry.available && !!scope,
            extras: [{ id: "remove", text: "Remove from History", shortcut: KeyNotation.format("Delete"), enabled: ready, run: function() { app.removeHistoryItem(id) } }] })
    }
    // The reading position is the chapter read's own, chapters shown beside it aside.
    function chapterTravel() { return Math.max(0, reading.contentHeight - contextHeight() - reading.height) }
    function contextHeight() {
        let height = 0
        for (const repeater of [contextBeforeRepeater, contextAfterRepeater])
            for (let i = 0; i < repeater.count; ++i) { const item = repeater.itemAt(i); if (item) height += item.height }
        return height
    }
    function savePosition() {
        // (Not over a long chapter's rows still being made: its height is not yet its own.)
        if (!restoringPosition && bible.ready && !(verseHost.item && verseHost.item.building)) {
            const travel = chapterTravel()
            bible.readingPosition = travel > 0 ? Math.max(0, Math.min(1, (readerTargetY() - chapterTopY()) / travel)) : 0
        }
    }
    // Programmatic scrolls to a verse slide (ease-out, ~75 ms) and retarget
    // mid-flight, so held keys never lag; instant with animations disabled.
    readonly property int slideMs: reduceMotion ? 0 : 75
    NumberAnimation { id: readerSlide; objectName: "readerSlide"; target: reading; property: "contentY"; duration: app.slideMs; easing.type: Easing.OutCubic }
    function clampReaderY(y) { return Math.max(0, Math.min(Math.max(0, reading.contentHeight - reading.height), y)) }
    function readerTargetY() { return readerSlide.running ? readerSlide.to : reading.contentY }
    // The reader's top moved down by `delta` (a bar above it came, or went:
    // less than 0): scroll as far, so the text stays where it is on screen.
    function keepReaderText(delta) {
        const sliding = readerSlide.running, to = readerSlide.to + delta
        readerSlide.stop()
        reading.contentY = Math.max(0, reading.contentY + delta)
        if (sliding) slideReader(to)
    }
    function setReaderY(y) { readerSlide.stop(); reading.contentY = clampReaderY(y) }
    function slideReader(y) {
        readerScroll.stop()
        const target = clampReaderY(y)
        if (readerSlide.running) {
            if (Math.abs(readerSlide.to - target) < 0.5) return
            readerSlide.stop()
        }
        if (!slideMs || Math.abs(target - reading.contentY) < 1) { reading.contentY = target; return }
        readerSlide.from = reading.contentY
        readerSlide.to = target
        readerSlide.start()
    }
    function scrollBy(amount) {
        clearCount()
        setReaderY(readerTargetY() + amount)
    }
    function scrollToVerse(number, alignTop) { placeVerse(number, alignTop, false) }
    // instant: restoring a freshly opened chapter, where there is nothing to slide from.
    function placeVerse(number, alignTop, instant) {
        let index = Array.from(bible.verses).findIndex(function(verse) { return verse.number === number })
        let row = rowItem(index) as VerseItem
        let block = blockLoader.item as BlockReader
        // A verse whose row is not made yet (a long chapter's, still growing): its now.
        if (!row && !block && index >= 0 && verseHost.item) { verseHost.item.makeTo(index); layOutReader(); row = rowItem(index) as VerseItem }
        if (!row && !block) return
        if (index === 0 && !contextBeforeRepeater.count) { if (instant) setReaderY(0); else slideReader(0); return }
        let rect = block ? block.verseRect(number) : null
        let y = rect ? blockLoader.mapToItem(readerColumn, 0, rect.y).y : row.mapToItem(readerColumn, 0, 0).y + row.textOffset
        let textHeight = rect ? rect.height : row.textHeight
        // Below chapters shown beside it, the first verse keeps its chapter's title in view.
        if (index === 0) { textHeight += y - chapterTitle.y; y = chapterTitle.y }
        // The view below a mode's key header (topSafety) is what it reveals in.
        let available = Math.max(1, reading.height - floatingSafety - topSafety)
        let margin = Math.min(3 * readerLineHeight, Math.max(12 * readerScale, (available - textHeight) / 2))
        // A very long verse cannot fit. Keep its beginning and a useful context
        // margin visible rather than jumping to its end on every movement.
        if (textHeight > available - 24 * readerScale)
            margin = Math.min(3 * readerLineHeight, available * 0.2)
        let extent = Math.min(textHeight, Math.max(1, available - 2 * margin))
        let top = readerTargetY() + topSafety
        // Focus mode is a typewriter: the cursor verse stays 40% down.
        if (focusLayout) top = y - 0.4 * reading.height + topSafety
        else if (alignTop || y < top + margin) top = y - margin
        else if (y + extent > top + available - margin) top = y + extent - available + margin
        if (instant) setReaderY(top - topSafety)
        else slideReader(top - topSafety)
    }
    // The reader's width changed (a panel docked or closed, the window
    // resized) and its text may have reflowed: a selection still wholly in
    // view stays where it is; one out of it comes back to the middle (its
    // start near the top when it is taller than the view). Focus mode keeps
    // its cursor verse 40% down.
    function keepSelectionInView() {
        if (!hasSelection || restoringPosition) return
        if (focusLayout) { scrollToVerse(bible.cursorVerse, true); return }
        layOutReader()
        const first = measureVerse(bible.selectedStart), last = measureVerse(bible.selectedEnd)
        if (!first || !last) return
        const top = readerTargetY() + topSafety, available = Math.max(1, reading.height - floatingSafety - topSafety)
        if (first.top >= top && last.bottom <= top + available) return
        const height = last.bottom - first.top, margin = Math.min(3 * readerLineHeight, available * 0.2)
        slideReader((height > available - 2 * margin ? first.top - margin : first.top - (available - height) / 2) - topSafety)
    }
    function alignCurrentVerse(alignment) {
        positionTimer.stop()
        restoringPosition = false
        layOutReader()
        const index = Array.from(bible.verses).findIndex(function(verse) { return verse.number === bible.cursorVerse })
        if (index >= 0 && !rowItem(index) && verseHost.item && !continuousReader) { verseHost.item.makeTo(index); layOutReader() }
        const row = rowItem(index) as VerseItem
        const block = blockLoader.item as BlockReader
        if (!row && !block) return
        const rect = block ? block.verseRect(bible.cursorVerse) : null
        const y = block ? blockLoader.mapToItem(readerColumn, 0, rect.y).y
            : row.mapToItem(readerColumn, 0, row.textOffset).y
        const height = block ? rect.height : row.textHeight
        const available = Math.max(1, reading.height - floatingSafety - topSafety)
        const offset = alignment === "top" ? 0 : alignment === "bottom" ? available - height : (available - height) / 2
        slideReader(y - Math.max(0, offset) - topSafety)
        savePosition()
    }
    // Navigation slides only within the chapter already on screen; other
    // restores (new chapter, layout, version) are instant.
    property string shownChapterKey: ""
    property bool restoreSlides: false
    function restorePosition(jumpToSelection) { beginRestore(jumpToSelection, false) }
    function beginRestore(jumpToSelection, slide) {
        const key = bible.versionId + ":" + bible.book + ":" + bible.chapter
        restoreSlides = !!slide && key === shownChapterKey
        shownChapterKey = key
        restoringPosition = true
        positionJumpToSelection = !!jumpToSelection
        positionTimer.restart()
        // Placed before the next frame, its layout settled first (the timer is
        // its token, stopped by what cancels it): a frame showing the new
        // chapter at the old one's scroll would come before the place.
        Qt.callLater(app.runRestore)
    }
    function runRestore() { if (positionTimer.running) { positionTimer.stop(); settleReaderLayout(); finishRestore() } }
    // Marks: every mark (highlight, note, tags) on an exact range, in every
    // version, one row each in passage order (bible.marks()). Read when the
    // panel opens and again after changes, but never while a row's note is
    // being written in place: rebuilding the rows would drop the editor.
    property var marksRows: []
    function refreshMarks() {
        if (markEditKey.length) return
        // The current mark stays current; when it went, the row that took its place.
        const current = collectionList.model[collectionList.currentIndex]
        const key = current ? rangeKey(current) : "", index = collectionList.currentIndex
        marksRows = Array.from(bible.marks())
        const kept = key.length ? collectionList.model.findIndex(function(entry) { return app.rangeKey(entry) === key }) : -1
        collectionList.currentIndex = kept >= 0 ? kept : collectionList.count ? Math.max(0, Math.min(index, collectionList.count - 1)) : -1
    }
    function rangeKey(scope) { return [scope.versionId, scope.book, scope.chapter, scope.start, scope.endBook, scope.endChapter, scope.end].join(":") }
    // The reader's range ("here" rows): the selection, else nothing.
    function verseKey(book, chapter, verse) { return (book * 1000 + chapter) * 1000 + verse }
    function savedHere(entry) {
        if (!entry || !hasSelection || entry.versionId !== bible.versionId) return false
        const scope = bible.tagScope()
        if (!scope || !scope.start) return false
        return verseKey(entry.book, entry.chapter, entry.start) <= verseKey(scope.endBook, scope.endChapter, scope.end)
            && verseKey(scope.book, scope.chapter, scope.start) <= verseKey(entry.endBook, entry.endChapter, entry.end)
    }
    readonly property var savedHereKey: [bible.versionId, bible.selectionReference, bible.selectedStart, bible.selectedEnd, bible.passage]
    // Opening Marks starts at the first row here, else the first row.
    function initialSavedRow() {
        const rows = collectionList.model || []
        const here = rows.findIndex(function(entry) { return app.savedHere(entry) })
        return here >= 0 ? here : rows.length ? 0 : -1
    }
    // The filter: every word must match. "#gr" matches a row with a tag
    // starting "gr"; other words match the reference, version, note, tags,
    // or verse text, ignoring case.
    property string savedQuery: ""
    // Typing replaces the field's text binding, so clear both.
    function clearSavedQuery() { savedQuery = ""; savedSearch.text = "" }
    function savedMatches(entry, query) {
        const text = [entry.reference, entry.versionAbbreviation || "", entry.note || "", tagsPlainText(entry.tags), entry.excerpt || ""]
            .join("\n").toLowerCase()
        const tags = Array.from(entry.tags || []).map(function(tag) { return tag.name.toLowerCase() })
        return query.toLowerCase().split(/\s+/).filter(function(word) { return word.length > 0 }).every(function(word) {
            if (word.length > 1 && word[0] === "#") return tags.some(function(name) { return name.startsWith(word.slice(1)) })
            return text.indexOf(word) >= 0
        })
    }
    // Marks' quiet line: how many there are and of what kinds, or, filtered,
    // how many show ("3 of 14 marks").
    function marksSummary(shown) {
        const rows = marksRows
        const count = function(n, one, many) { return n + " " + (n === 1 ? one : many) }
        if (!rows.length) return "No marks yet"
        if (savedQuery.trim().length) return shown + " of " + count(rows.length, "mark", "marks")
        const parts = [count(rows.length, "mark", "marks")]
        const highlights = rows.filter(function(row) { return !!row.highlight }).length
        const notes = rows.filter(function(row) { return (row.note || "").length > 0 }).length
        const tagged = rows.filter(function(row) { return Array.from(row.tags || []).length > 0 }).length
        if (highlights) parts.push(count(highlights, "highlight", "highlights"))
        if (notes) parts.push(count(notes, "note", "notes"))
        if (tagged) parts.push(tagged + " tagged")
        return parts.join(" · ")
    }
    // Marks' "⋯": what is done with all of them at once.
    function openMarksMore(button) {
        const p = button.mapToItem(null, 0, button.height)
        const ready = bible.ready && !bible.busy
        const run = function(command) { return function() { if (app.dismissMarks()) app.runCommand(command) } }
        contextMenu.show("marksMore", [
            { id: "export", text: "Export as Markdown…", enabled: ready, run: run("export") },
            { id: "backup", text: "Back up…", enabled: ready, run: run("backup") },
            { id: "restore", text: "Restore a backup…", enabled: ready, run: run("restore") }
        ], p.x, p.y)
    }
    // The rows shown, each under its book (`group`: the list's section).
    function filteredMarks() {
        const query = savedQuery.trim()
        return marksRows.filter(function(entry) { return app.savedMatches(entry, query) }).map(function(entry) {
            return Object.assign({}, entry, { group: app.markGroup(entry) })
        })
    }
    // A mark's book as its version names it: the start of its reference, before the chapter.
    function markGroup(entry) {
        const match = /^(.*?)\s+\d+(?::|$|[^\d])/.exec(String(entry.reference || ""))
        return match ? match[1] : bookName(entry.book) || String(entry.reference || "")
    }
    // Its place within the book ("3:16–18"); the whole reference for a one-chapter book.
    function markPlace(entry) {
        const group = entry.group || "", reference = String(entry.reference || "")
        return group.length && reference.startsWith(group + " ") ? reference.slice(group.length + 1) : reference
    }
    // When a mark was last written: the time today, the day this year, else the day and year.
    function markDate(entry) {
        const stamp = entry.updated || entry.created || ""
        const date = stamp ? new Date(stamp.indexOf("T") < 0 ? stamp.replace(" ", "T") : stamp) : null
        if (!date || isNaN(date.getTime())) return ""
        const now = new Date()
        if (date.toDateString() === now.toDateString()) return Qt.formatTime(date, "h:mm AP")
        return Qt.formatDate(date, date.getFullYear() === now.getFullYear() ? "MMM d" : "MMM d, yyyy")
    }
    // A row's tag, clicked: show only that tag's marks.
    function filterMarksByTag(name) {
        savedQuery = "#" + name.replace(/\s+/g, " ").split(" ")[0]
        savedSearch.text = savedQuery
        collectionList.currentIndex = collectionList.count ? 0 : -1
        focusSavedList()
    }
    // The filter field appears once Marks holds more than ten rows, and stays
    // while it has a query.
    readonly property bool savedSearchVisible: marksRows.length > 10 || savedQuery.length > 0
    function focusSavedSearch() { if (savedSearchVisible) savedSearch.forceActiveFocus() }
    function focusSavedList() {
        moveSaved(0)
    }
    // esc in Marks: a note written in place is done, the filter gives the
    // keyboard to the list, and the list closes Marks.
    function escapeSaved() {
        if (markEditKey.length) finishMarkNote(true)
        else if (savedSearch.activeFocus) focusSavedList()
        else closePanel()
    }
    // Leaving Marks for a dialog finishes a note written in place; a draft
    // that cannot be saved keeps it.
    function dismissMarks() { return !markEditKey.length || finishMarkNote(false) }
    function moveSaved(delta) {
        if (collectionList.count > 0) {
            collectionList.currentIndex = Math.max(0, Math.min(collectionList.count - 1, collectionList.currentIndex + delta))
            collectionList.positionViewAtIndex(collectionList.currentIndex, ListView.Contain)
        }
        if (collectionList.currentItem) collectionList.currentItem.focus = false
        collectionList.forceActiveFocus()
    }
    // A row opens its passage in the reader; Marks stays open beside it.
    function openSaved(entry) {
        if (!entry) { sounds.play("error"); return }
        if (!flushNote()) return
        const from = beginJump()
        if (!bible.openTaggedPassage(entry)) return
        endJump(from)
        syncNote()
        Qt.callLater(function() { app.scrollToVerse(bible.cursorVerse, true) })
        pulseDestination()
    }
    // delete / backspace: the row's mark goes at once (highlight, note, and
    // tags); u undoes it.
    function deleteSaved() {
        const row = collectionList.currentIndex
        const entry = focusedSavedEntry()
        if (!entry || bible.busy) return
        if (!deleteScope(entry, false)) return
        collectionList.currentIndex = Math.min(row, collectionList.count - 1)
        deleteFocusTimer.restart()
    }
    // Writing a row's note in place (w): the row opens an editor that saves
    // as you type (like Notes), compared with the text it started from so a
    // change from another window is never overwritten; esc closes it.
    // The draft lives here, not in the row: a row scrolled out of view goes.
    property string markEditKey: ""
    property var markEditScope: null
    property string markEditText: ""
    property string markEditBaseline: ""
    property bool markEditConflict: false
    Timer { id: markSaveTimer; interval: Math.max(1, app.noteSaveDelay); onTriggered: app.flushMarkNote() }
    function editMarkNote(entry) {
        if (!entry || bible.busy) { rejected(); return }
        if (markEditKey === rangeKey(entry)) { focusMarkEditor(); return }
        if (!flushNote()) return
        markEditScope = tagsUi.snapshot(entry)
        markEditText = markEditBaseline = entry.note || ""
        markEditConflict = false
        markEditKey = rangeKey(entry)
        Qt.callLater(focusMarkEditor)
    }
    function markEditor() {
        const rows = collectionList.contentItem.children
        for (let i = 0; i < rows.length; ++i) if (rows[i].editing) return rows[i].editor
        return null
    }
    function focusMarkEditor() {
        const editor = markEditor()
        if (!editor) return
        editor.forceActiveFocus()
        editor.cursorPosition = editor.length
    }
    // Saves a pending in-place draft; false keeps it (and whatever asked to
    // move on) where it is.
    function flushMarkNote() {
        markSaveTimer.stop()
        if (!markEditKey.length || markEditConflict) return !markEditConflict
        if (markEditText === markEditBaseline) return true
        const text = markEditText
        attempting("save your note")
        if (!bible.setScopeNote(markEditScope, text, markEditBaseline)) {
            if (bible.error.indexOf("another window") >= 0) { markEditConflict = true; bible.clearError() }
            return false
        }
        attempt = ""
        markEditBaseline = text
        return true
    }
    function finishMarkNote(refocus) {
        if (!flushMarkNote()) { rejected("Not saved · " + KeyNotation.format("Ctrl+S") + " keeps your draft, " + KeyNotation.format("Ctrl+Shift+S") + " the saved text"); return false }
        const key = markEditKey
        markEditKey = ""
        markEditScope = null
        bible.closeUndoGroup()
        refreshMarks()
        if (refocus) {
            const row = collectionList.model.findIndex(function(entry) { return app.rangeKey(entry) === key })
            if (row >= 0) collectionList.currentIndex = row
            focusSavedList()
        }
        return true
    }
    function keepMarkDraft() {
        if (!markEditConflict) { rejected(); return }
        markEditBaseline = bible.savedNote(markEditScope)
        markEditConflict = false
        flushMarkNote()
    }
    function useSavedMarkNote() {
        if (!markEditConflict) { rejected(); return }
        markEditText = markEditBaseline = bible.savedNote(markEditScope)
        const editor = markEditor()
        if (editor) editor.text = markEditText
        markEditConflict = false
    }
    function savedScopeExists(scope) {
        return !!scope && !!scope.versionId
            && (scope.versionId === bible.versionId ? Array.from(bible.collection) : marksRows).some(function(entry) {
                return ["versionId", "book", "chapter", "start", "endBook", "endChapter", "end"].every(function(key) {
                    return entry[key] === scope[key]
                })
            })
    }
    function openNoteScope(scope) {
        if (!scope || !flushNote()) return
        const from = beginJump()
        if (!bible.openTaggedPassage(scope)) return
        endJump(from)
        syncNote()
        openNotes(true)
        Qt.callLater(function() { app.scrollToVerse(bible.cursorVerse, true) })
        pulseDestination()
    }
    // gi: the note last written in this version, open to write on at its end.
    function goToLastNote() {
        const note = bible.lastNote()
        if (!note.reference) { rejected(note.reason); return }
        if (sidePanel !== "notes" && !leaveSidePanel("notes")) return
        openNoteScope(note)
    }
    function openVersions(removing) {
        if (bible.busy || !flushNote()) return false
        clearCount()
        versionDialog.removing = !!removing
        versionDialog.step = 0
        versionDialog.chosen = null
        versionDialog.removeAnnotations = false
        versionSearch.text = ""
        versionResults.currentIndex = 0
        versionDialog.open()
        return true
    }
    // The installed versions this window does not read.
    function besideCandidates() { return Array.from(bible.versions).filter(function(entry) { return !entry.active }) }
    // shift C: the one other version opens beside this window at once; with
    // more, the Compare card asks which (with the selection's text in each).
    function openBesideVersions() {
        const others = besideCandidates()
        // (The one other version, beside already: closed again.)
        if (others.length === 1 && columnsShown.includes(others[0].id)) { closeColumn(others[0].id); return }
        if (others.length === 1) { openBeside(others[0].id); return }
        if (bible.busy || !flushNote()) return
        clearCount()
        openCompareCard(true)
    }
    // The version in a window beside this one, the two following each other.
    function openVersionBeside(entry) {
        if (!entry || entry.active) { rejected(entry ? "Already reading " + (entry.abbreviation || entry.name) + " here" : ""); return }
        versionDialog.close()
        openBeside(entry.id)
    }
    // Versions rows (choosing a version): Switch · Re-import · Details & Attribution · Remove…
    function openVersionMenu(index, sceneX, sceneY) {
        const entry = versionResults.model[index]
        if (!entry || versionDialog.removing || versionDialog.step !== 0) return
        versionResults.currentIndex = index
        versionResults.forceActiveFocus()
        const ready = !bible.busy
        const details = catalogEntry(entry.id)
        contextMenu.show("version", [
            { id: "switch", text: entry.active ? "Current version" : "Switch to " + (entry.abbreviation || entry.name), shortcut: KeyNotation.format("Return"),
                enabled: ready && !entry.active, run: function() { app.switchVersion(entry.id) } },
            entry.active ? null : { id: "beside", text: "Open beside", shortcut: menuKey("versionBeside"), enabled: ready && bible.ready,
                run: function() { app.openVersionBeside(entry) } },
            wantsReimport(entry) ? { id: "reimport", text: "Re-import", shortcut: menuKey("reimportVersion"), enabled: ready && !catalog.busy,
                run: function() { app.reimportVersion(entry) } } : null,
            { id: "details", text: "Details & Attribution", enabled: !!details,
                run: function() { catalogDetails.entry = details; catalogDetails.open() } },
            menuDivider,
            { id: "removeVersion", text: "Remove…", enabled: ready, run: function() {
                versionDialog.removing = true; versionDialog.chosen = entry; versionDialog.removeAnnotations = false
                versionDialog.step = 1; versionResults.currentIndex = 0; versionResults.forceActiveFocus() } }
        ].filter(function(item) { return !!item }), sceneX, sceneY)
    }
    // The footer's version button: Switch version… · Open beside (the one
    // other version by name, or … to choose) · Stop following.
    function openVersionButtonMenu(sceneX, sceneY) {
        const others = besideCandidates()
        contextMenu.show("versionButton", [menuAction("switch", "Switch version…", "switchVersion"),
            menuAction("beside", others.length === 1 ? "Open " + (others[0].abbreviation || others[0].name) + " beside" : "Open beside…", "openBeside"),
            following ? menuAction("unfollow", "Stop following " + followPartner, "unfollow") : null
        ].filter(function(item) { return !!item }), sceneX, sceneY)
    }
    function versionEntries() {
        if (versionDialog.step === 1) return [
            { name: "Keep annotations", hint: "Reconnect when this version is reimported", remove: false },
            { name: "Remove annotations too", hint: "Delete this version's notes, highlights, and tags", remove: true }
        ]
        const query = versionSearch.text.trim().toLowerCase()
        return Array.from(bible.versions).filter(function(entry) {
            return !query || (entry.abbreviation + " " + entry.name).toLowerCase().includes(query)
        })
    }
    function moveVersion(delta) {
        versionResults.currentIndex = versionResults.count ? Math.max(0, Math.min(versionResults.count - 1, versionResults.currentIndex + delta)) : -1
        if (versionResults.count) versionResults.positionViewAtIndex(versionResults.currentIndex, ListView.Contain)
    }
    // The highlighted Versions row, when AO's catalog lists another revision of it.
    function reimportableVersion() {
        const entry = versionResults.model[versionResults.currentIndex]
        return !versionDialog.removing && versionDialog.step === 0 && wantsReimport(entry) ? entry : null
    }
    function versionKey(event) {
        if (event.key === Qt.Key_I && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier)) {
            event.accepted = true
            const entry = reimportableVersion()
            if (entry && !bible.busy && !catalog.busy) reimportVersion(entry)
            else rejected(entry ? "Wait for the current import to finish" : "AO Lab lists no other revision of this version")
            return
        }
        if (event.key === Qt.Key_I && event.modifiers === Qt.ControlModifier) {
            event.accepted = true
            if (!versionDialog.removing && versionDialog.step === 0) addVersionFromPicker()
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            event.accepted = true
            if (event.modifiers === Qt.NoModifier) acceptVersion()
            else if (event.modifiers === Qt.ControlModifier && !versionDialog.removing && versionDialog.step === 0)
                openVersionBeside(versionResults.model[versionResults.currentIndex])
            return
        }
        // Backspace (never while typing in the search) steps back a page.
        if (event.key === Qt.Key_Backspace && event.modifiers === Qt.NoModifier && !textInputActive()) {
            event.accepted = true
            if (versionDialog.step > 0 && !bible.busy) backVersion()
            else rejected()
            return
        }
        // The removal summary scrolls by key; arrows still move between Cancel and Confirm.
        if (versionDialog.step === 2 && ![Qt.Key_Up, Qt.Key_Down, Qt.Key_Left, Qt.Key_Right].includes(event.key)
                && scrollKey(versionSummaryScroll.contentItem as Flickable, event)) return
        if (event.modifiers !== Qt.NoModifier) return
        // In the search field, home and end move the caret, not the list.
        if (versionSearch.activeFocus && (event.key === Qt.Key_Home || event.key === Qt.Key_End)) return
        const keys = [Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End, Qt.Key_PageUp, Qt.Key_PageDown]
        if (versionDialog.step === 2) keys.push(Qt.Key_Left, Qt.Key_Right)
        if (!keys.includes(event.key)) return
        event.accepted = true
        if (versionDialog.step === 2) {
            if (versionCancel.activeFocus) versionNext.forceActiveFocus()
            else versionCancel.forceActiveFocus()
            return
        }
        const page = Math.max(1, Math.floor(versionResults.height / (64 * scale)))
        moveVersion(event.key === Qt.Key_Home ? -versionResults.count : event.key === Qt.Key_End ? versionResults.count
            : event.key === Qt.Key_PageUp ? -page : event.key === Qt.Key_PageDown ? page : event.key === Qt.Key_Up ? -1 : 1)
    }
    function acceptVersion() {
        if (bible.busy) { sounds.play("error"); return }
        if (versionAdd.activeFocus) { addVersionFromPicker(); return }
        if (versionCancel.activeFocus) { versionDialog.close(); return }
        if (versionBack.activeFocus) { backVersion(); return }
        if (versionDialog.step === 2) { confirmRemoveVersion(); return }
        const entry = versionResults.model[versionResults.currentIndex]
        if (!entry) { sounds.play("error"); return }
        if (!versionDialog.removing) { switchVersion(entry.id); return }
        if (versionDialog.step === 0) versionDialog.chosen = entry
        else versionDialog.removeAnnotations = !!entry.remove
        versionDialog.step++
        versionResults.currentIndex = 0
        if (versionDialog.step === 2) versionCancel.forceActiveFocus()
        else versionResults.forceActiveFocus()
    }
    function backVersion() {
        if (bible.busy || versionDialog.step === 0) return
        versionDialog.step--
        versionResults.currentIndex = versionDialog.step === 1 && versionDialog.removeAnnotations ? 1 : 0
        if (versionDialog.step === 0) versionSearch.forceActiveFocus()
        else versionResults.forceActiveFocus()
    }
    function addVersionFromPicker() {
        if (versionDialog.removing || versionDialog.step !== 0 || bible.busy || !flushNote()) return
        versionDialog.addPending = true
        versionDialog.close()
    }
    function switchVersion(id) {
        if (bible.busy || !flushNote()) return
        const selected = hasSelection
        const from = beginJump()
        attempting("switch to " + versionShortName(id))
        if (!bible.switchVersion(id)) return
        endJump(from)
        clearTextSelection()
        selectionAnchor = 0
        syncNote()
        restorePosition(hasSelection)
        versionDialog.close()
        notify(selected && !hasSelection ? bible.status : "Switched to " + bible.versionAbbreviation, true)
    }
    function confirmRemoveVersion() {
        if (!versionDialog.removing || versionDialog.step !== 2 || !versionDialog.chosen || bible.busy || !flushNote()) return
        attempting("remove " + (versionDialog.chosen.abbreviation || versionDialog.chosen.name))
        if (!bible.removeVersion(versionDialog.chosen.id, versionDialog.removeAnnotations)) return
        clearTextSelection()
        selectionAnchor = 0
        syncNote()
        if (bible.ready) restorePosition(hasSelection)
        else dismissNotesDrawer()
        versionDialog.close()
    }
    // One action catalog supplies shortcuts, searchable keybindings, and commands.
    // Context-only gestures are explanatory rows, never executable guesses.
    // Plain data literals only: bin/shortcuts parses this array for the README.
    // `sequences` are Qt key sequences (display text is generated by KeyNotation.js);
    // `aliases` also work but stay out of the in-app list; `group` orders docs.
    readonly property var actions: [
        { id: "previousVerse", group: "Navigate", title: "Previous verse", sequences: ["K", "Up"] },
        { id: "nextVerse", group: "Navigate", title: "Next verse", sequences: ["J", "Down"] },
        { id: "countMotion", group: "Navigate", title: "Repeat a verse motion by a count", sequences: ["4, J"], explanation: true },
        { id: "goToVerse", group: "Navigate", title: "Go to verse number", sequences: ["2, 0, G, G"], aliases: ["2, 0, Shift+G"], aliasReason: "Vim's go-to-line.", explanation: true },
        { id: "first", group: "Navigate", title: "Select chapter beginning", sequences: ["G, G", "Home"] },
        { id: "last", group: "Navigate", title: "Select chapter end", sequences: ["Shift+G", "End"] },
        { id: "previousFive", group: "Navigate", title: "Previous 5 verses", sequences: ["Ctrl+U"] },
        { id: "nextFive", group: "Navigate", title: "Next 5 verses", sequences: ["Ctrl+D"] },
        { id: "previousTen", group: "Navigate", title: "Previous 10 verses", sequences: ["Ctrl+B", "PgUp"] },
        { id: "nextTen", group: "Navigate", title: "Next 10 verses", sequences: ["Ctrl+F", "PgDown"] },
        { id: "centerVerse", group: "Navigate", title: "Center current verse", sequences: ["Z, Z"], command: true },
        { id: "topVerse", group: "Navigate", title: "Scroll current verse to top", sequences: ["Z, T"], command: true },
        { id: "bottomVerse", group: "Navigate", title: "Scroll current verse to bottom", sequences: ["Z, B"], command: true },
        { id: "previousChapter", group: "Navigate", title: "Previous chapter", sequences: ["H", "Left"] },
        { id: "nextChapter", group: "Navigate", title: "Next chapter", sequences: ["L", "Right"] },
        { id: "previousBook", group: "Navigate", title: "Previous book", sequences: ["G, Shift+B"], command: true },
        { id: "nextBook", group: "Navigate", title: "Next book", sequences: ["G, B"], command: true },
        { id: "chapterList", group: "Navigate", title: "This book's chapters", sequences: ["G, C"], command: true, keywords: "contents" },
        { id: "previousHeading", group: "Navigate", title: "Previous heading or chapter top", sequences: ["{"] },
        { id: "nextHeading", group: "Navigate", title: "Next section heading", sequences: ["}"] },
        { id: "previousMark", group: "Navigate", title: "Previous mark (highlight, note, or tag)", sequences: ["G, Shift+M"], command: true },
        { id: "nextMark", group: "Navigate", title: "Next mark (highlight, note, or tag)", sequences: ["G, M"], command: true },
        { id: "previousNote", group: "Navigate", title: "Previous note", sequences: ["G, Shift+N"], command: true },
        { id: "nextNote", group: "Navigate", title: "Next note", sequences: ["G, N"], command: true },
        { id: "previousTagged", group: "Navigate", title: "Previous tagged passage", sequences: ["G, Shift+T"], command: true },
        { id: "nextTagged", group: "Navigate", title: "Next tagged passage", sequences: ["G, T"], command: true },
        { id: "historyBack", group: "History", title: "Back to the previous jump", sequences: ["["] },
        { id: "historyForward", group: "History", title: "Forward to the next jump", sequences: ["]"] },
        { id: "historySwap", group: "History", title: "Swap with the previous jump", sequences: ["-"] },
        // One ribbon for every window and version; it stays until placed again,
        // or removed (then nothing places it until shift R).
        { id: "placeRibbon", group: "History", title: "Place the ribbon here", sequences: ["Shift+R"], command: true, keywords: "bookmark" },
        { id: "ribbon", group: "History", title: "Back to the ribbon", sequences: ["R"], command: true, keywords: "bookmark" },
        { id: "removeRibbon", group: "History", title: "Remove the ribbon", sequences: ["Ctrl+Shift+R"], command: true, keywords: "bookmark" },
        { id: "mouseBack", group: "History", title: "Back a jump, back to the palette's books, or close the open panel", sequences: ["BackClick"], explanation: true },
        { id: "mouseForward", group: "History", title: "Forward to the next jump", sequences: ["ForwardClick"], explanation: true },
        { id: "selectVerse", group: "Select", title: "Select verse", sequences: ["Click"], explanation: true },
        { id: "selectRange", group: "Select", title: "Select a range", sequences: ["Shift+Click"], explanation: true },
        { id: "visual", group: "Select", title: "Toggle verse selection", sequences: ["Shift+V"] },
        { id: "characterVisual", group: "Select", title: "Select characters (Vim charwise visual)", sequences: ["V"] },
        { id: "mouseCharacters", group: "Select", title: "Select the characters dragged over, or the word double clicked", sequences: ["Drag", "DoubleClick"], explanation: true },
        // Bound by character selection itself (charKey).
        { id: "charMove", group: "Select", title: "Characters: left, right (across verses)", sequences: ["H", "L"], scope: "characters", explanation: true },
        { id: "charWords", group: "Select", title: "Characters: by word", sequences: ["W", "B", "E", "G, E"], scope: "characters", explanation: true },
        { id: "charBigWords", group: "Select", title: "Characters: by WORD (no spaces)", sequences: ["Shift+W", "Shift+B", "Shift+E"], scope: "characters", explanation: true },
        { id: "charSentences", group: "Select", title: "Characters: by sentence", sequences: ["(", ")"], scope: "characters", explanation: true },
        { id: "charLines", group: "Select", title: "Characters: by line", sequences: ["J", "K"], scope: "characters", explanation: true },
        { id: "charLineEdges", group: "Select", title: "Characters: line start, first ink, end", sequences: ["0", "^", "$"], scope: "characters", explanation: true },
        { id: "charEdges", group: "Select", title: "Characters: chapter start, end", sequences: ["G, G", "Shift+G"], scope: "characters", explanation: true },
        { id: "charObjects", group: "Select", title: "Characters: word, sentence objects", sequences: ["I, W", "A, W", "I, S", "A, S"], scope: "characters", explanation: true },
        { id: "charCopy", group: "Select", title: "Characters: copy quotation", sequences: ["Y", "Ctrl+C"], scope: "characters", explanation: true },
        { id: "charCopyPlain", group: "Select", title: "Characters: copy plain text", sequences: ["Shift+Y", "Ctrl+Shift+C"], scope: "characters", explanation: true },
        { id: "charExit", group: "Select", title: "Characters: leave", sequences: ["Escape"], scope: "characters", explanation: true },
        { id: "extendNext", group: "Select", title: "Extend to next verse", sequences: ["Shift+J", "Shift+Down"] },
        { id: "extendPrevious", group: "Select", title: "Extend to previous verse", sequences: ["Shift+K", "Shift+Up"] },
        // Visual mode, any range of verses, or characters (charKey runs it there too).
        { id: "swapEnds", group: "Select", title: "Swap the selection's ends", sequences: ["O"], command: true },
        // The smallest highlight, note, or tag range around the selection; again, the next larger.
        { id: "selectMark", group: "Select", title: "Select the whole mark around the selection", sequences: ["M"], command: true },
        { id: "reselect", group: "Select", title: "Select the earlier range of verses again", sequences: ["G, V"], command: true },
        { id: "chapterFind", group: "Search", title: "Find in chapter", sequences: ["/"], command: true, keywords: "search text" },
        { id: "nextMatch", group: "Search", title: "Next search match", sequences: ["N"] },
        { id: "previousMatch", group: "Search", title: "Previous search match", sequences: ["Shift+N"] },
        { id: "bibleSearch", group: "Search", title: "Search Bible", sequences: ["Ctrl+/"], scope: "palette", command: true, keywords: "find text words" },
        { id: "searchScope", group: "Search", title: "Bible search: every version or the one you read", sequences: ["Alt+A"], scope: "search", command: true },
        // Bound by the palette's input itself.
        { id: "searchBookJump", group: "Search", title: "Bible search: next book, previous book", sequences: ["Ctrl+Down", "Ctrl+Up"], scope: "search", explanation: true },
        { id: "highlight", group: "Annotate", title: "Highlight selection", sequences: ["X"], command: true, keywords: "mark color yellow green cyan red" },
        { id: "notes", group: "Annotate", title: "Write a note", sequences: ["W"], scope: "notes", command: true, keywords: "annotate comment" },
        { id: "lastNote", group: "Annotate", title: "Write on in the note last written", sequences: ["G, I"], command: true },
        { id: "tags", group: "Annotate", title: "Tag passage", sequences: ["T"], command: true, keywords: "label category bookmark" },
        { id: "toggleDesk", group: "Annotate", title: "Add to Desk", sequences: ["D"], command: true, keywords: "quote collect study" },
        // Also on the Desk page while typing (deskKey); it asks first, and u undoes it.
        { id: "cleanDesk", group: "Annotate", title: "Clean Desk", sequences: ["Ctrl+Shift+D"], scope: "global", command: true, keywords: "clear empty erase" },
        // This window's own changes to marks, notes, and tags (bible.undo()).
        { id: "undo", group: "Annotate", title: "Undo a mark, note, or tag change", sequences: ["U", "Ctrl+Z"], command: true },
        { id: "redo", group: "Annotate", title: "Redo the change undone", sequences: ["Ctrl+Shift+Z", "Ctrl+R"], command: true },
        { id: "manageTags", group: "Annotate", title: "Manage tags", sequences: ["Ctrl+T"], command: true, keywords: "rename delete merge labels" },
        // Bound by the tag picker's Manage tags page itself.
        { id: "manageRename", group: "Annotate", title: "Manage tags: rename the chosen tag", sequences: ["Return"], scope: "tags", explanation: true },
        { id: "manageDelete", group: "Annotate", title: "Manage tags: delete a tag", sequences: ["Delete"], scope: "tags", explanation: true },
        { id: "manageMerge", group: "Annotate", title: "Manage tags: choose a tag to merge into", sequences: ["Ctrl+M"], scope: "tags", explanation: true },
        { id: "manageBack", group: "Annotate", title: "Manage tags: back to the picker (empty filter)", sequences: ["Backspace"], scope: "tags", explanation: true },
        // Bound by the note editor itself.
        { id: "noteLinkSuggest", group: "Annotate", title: "Suggest a passage to link (in a note)", sequences: ["[, ["], scope: "noteEditor" },
        { id: "noteLinkAccept", group: "Annotate", title: "Link the suggested passage (in a note)", sequences: ["Return", "], ]"], scope: "noteEditor", explanation: true },
        { id: "openNoteLink", group: "Annotate", title: "Open the passage or web link at the cursor (in a note or the Desk)", sequences: ["Alt+Return"], scope: "noteEditor" },
        { id: "noteLinkClick", group: "Annotate", title: "Open the passage or web link clicked (in a note or the Desk)", sequences: ["Ctrl+Click"], scope: "noteEditor", explanation: true },
        { id: "notePreview", group: "Annotate", title: "Switch a note or the Desk between Write and Preview", sequences: ["Alt+V"], scope: "noteEditor" },
        { id: "noteTidy", group: "Annotate", title: "Clean up formatting (in a note or the Desk)", sequences: ["Alt+F"], scope: "noteEditor", command: true, keywords: "format markdown tidy" },
        { id: "noteKeepDraft", group: "Annotate", title: "Note or Desk changed in another window: save my draft", sequences: ["Ctrl+S"], scope: "noteEditor" },
        { id: "noteUseSaved", group: "Annotate", title: "Note or Desk changed in another window: use the saved text", sequences: ["Ctrl+Shift+S"], scope: "noteEditor" },
        { id: "noteLinkedFrom", group: "Annotate", title: "From a note to its Linked from list (esc returns)", sequences: ["Ctrl+Down"], scope: "noteEditor" },
        { id: "noteLeave", group: "Annotate", title: "Close a note or the Desk, the draft saved (its link suggestions first)", sequences: ["Escape"], scope: "noteEditor", explanation: true },
        { id: "noteTypingUndo", group: "Annotate", title: "Undo, redo typing (in a note or the Desk)", sequences: ["Ctrl+Z", "Ctrl+Shift+Z", "Ctrl+Y"], scope: "noteEditor", explanation: true },
        { id: "copy", group: "Copy", title: "Copy passage as quotation", sequences: ["Y"], command: true, keywords: "clipboard quote" },
        { id: "copyText", group: "Copy", title: "Copy selected text as quotation (else the passage)", sequences: ["Ctrl+C"] },
        { id: "middleCopy", group: "Copy", title: "Copy passage as quotation", sequences: ["MiddleClick"], explanation: true },
        { id: "copyPlain", group: "Copy", title: "Copy passage as plain text", sequences: ["Shift+Y"], command: true, keywords: "clipboard" },
        { id: "copyReference", group: "Copy", title: "Copy only the passage's reference", sequences: ["G, Y"], command: true, keywords: "clipboard citation" },
        { id: "copyTextPlain", group: "Copy", title: "Copy selected text as plain text (else the passage)", sequences: ["Ctrl+Shift+C"] },
        { id: "contextMenu", group: "Copy", title: "Open context menu", sequences: ["Menu", "Shift+F10"] },
        { id: "clickMenu", group: "Copy", title: "Open context menu", sequences: ["RightClick"], explanation: true },
        // (w's bigger variant: the panel, where w writes.)
        { id: "notesPanel", group: "Panels", title: "Notes panel", sequences: ["Shift+W"], scope: "notes", command: true, keywords: "note margin write" },
        { id: "annotations", group: "Panels", title: "Marks panel", sequences: ["Shift+M"], command: true, keywords: "highlights notes tags bookmarks list" },
        // The Desk shows in the Margin, in place of the note (w turns back).
        { id: "desk", group: "Panels", title: "Open Desk", sequences: ["Shift+D"], command: true, keywords: "study page scratch" },
        // The See also panel (once Study); id kept for compatibility.
        { id: "related", group: "Panels", title: "See also panel", sequences: ["Shift+S"], command: true, keywords: "cross references study parallel" },
        // The keyboard between the reader and the open side panel, which stays
        // open (esc in a panel closes it). Works while typing in the panel too.
        { id: "switchPane", group: "Panels", title: "Keyboard to the open side panel, or back to the text", sequences: ["Ctrl+W"], aliases: ["F6"], aliasReason: "the desktop's key for moving between a window's panes.", command: true },
        { id: "tabs", group: "Panels", title: "Next tab, previous tab", sequences: ["Tab", "Shift+Tab"], explanation: true },
        // A popover (PeekCard), read in place; its own keys step and act.
        { id: "peek", group: "Panels", title: "Peek at the verse's footnotes", sequences: ["I"], command: true, keywords: "footnotes translator" },
        { id: "commentary", group: "Panels", title: "Commentary panel", sequences: ["Shift+I"], command: true, keywords: "commentaries notes matthew henry study exposition" },
        { id: "commentaryNext", group: "Panels", title: "Commentary: next entry", sequences: ["J", "Down"], scope: "commentary", explanation: true },
        { id: "commentaryPrevious", group: "Panels", title: "Commentary: previous entry", sequences: ["K", "Up"], scope: "commentary", explanation: true },
        { id: "commentaryFirst", group: "Panels", title: "Commentary: first entry", sequences: ["G, G", "Home"], scope: "commentary", explanation: true },
        { id: "commentaryLast", group: "Panels", title: "Commentary: last entry", sequences: ["Shift+G", "End"], scope: "commentary", explanation: true },
        { id: "commentaryHalfDown", group: "Panels", title: "Commentary: down half a page of its text", sequences: ["Ctrl+D"], scope: "commentary", explanation: true },
        { id: "commentaryHalfUp", group: "Panels", title: "Commentary: up half a page of its text", sequences: ["Ctrl+U"], scope: "commentary", explanation: true },
        { id: "commentaryPageDown", group: "Panels", title: "Commentary: down a page of its text", sequences: ["Ctrl+F", "PgDown"], scope: "commentary", explanation: true },
        { id: "commentaryPageUp", group: "Panels", title: "Commentary: up a page of its text", sequences: ["Ctrl+B", "PgUp"], scope: "commentary", explanation: true },
        { id: "commentaryStep", group: "Panels", title: "Commentary: previous, next commentary", sequences: ["H", "L"], scope: "commentary", explanation: true },
        { id: "commentarySelect", group: "Panels", title: "Commentary: select the highlighted entry's verse", sequences: ["Return"], scope: "commentary", explanation: true },
        { id: "commentaryCopy", group: "Panels", title: "Commentary: copy the highlighted entry", sequences: ["Y"], scope: "commentary", explanation: true },
        { id: "commentaryDesk", group: "Panels", title: "Commentary: add the highlighted entry to the Desk", sequences: ["D"], scope: "commentary", explanation: true },
        { id: "commentaryAdd", group: "Panels", title: "Commentary: add or remove commentaries", sequences: ["Ctrl+I"], scope: "commentary", explanation: true },
        { id: "words", group: "Panels", title: "Peek at the verse's Greek or Hebrew words", sequences: ["S"], command: true, keywords: "original languages interlinear strongs lexicon greek hebrew word study" },
        { id: "wordStudy", group: "Panels", title: "Words: the highlighted word's definition and verses", sequences: ["Return"], scope: "words", explanation: true },
        { id: "wordBack", group: "Panels", title: "Words: back from a word to the verse's words", sequences: ["Backspace"], scope: "words", explanation: true },
        { id: "wordCopy", group: "Panels", title: "Words: copy the highlighted word or verse", sequences: ["Y"], scope: "words", explanation: true },
        { id: "studyInstall", group: "Palettes and windows", title: "Commentaries and words: install the highlighted one, or stop its download", sequences: ["Return"], scope: "studyLibrary", explanation: true },
        { id: "studyRemove", group: "Palettes and windows", title: "Commentaries and words: remove the highlighted one", sequences: ["Delete"], scope: "studyLibrary", explanation: true },
        { id: "books", group: "Palettes and windows", title: "Navigate to a passage", sequences: ["Ctrl+K"], scope: "palette", command: true, keywords: "go to open jump reference" },
        { id: "history", group: "Palettes and windows", title: "History", sequences: ["Ctrl+H"], scope: "palette", command: true, keywords: "recent visited" },
        { id: "commands", group: "Palettes and windows", title: "Open commands", sequences: ["Ctrl+Space"], aliases: ["Ctrl+Shift+P"], aliasReason: "the command palette key in VS Code and its kin.", scope: "palette" },
        { id: "resume", group: "Palettes and windows", title: "Resume last palette", sequences: ["Space"] },
        { id: "settings", group: "Palettes and windows", title: "Settings", sequences: ["Ctrl+,"], scope: "global", command: true, keywords: "reading preferences options configure" },
        { id: "switchVersion", group: "Palettes and windows", title: "Switch version", sequences: ["Ctrl+V"], scope: "global", command: true, keywords: "translation change bible" },
        // A window beside this one reading another version (WindowManager links
        // the two): the one other version at once, else the Compare card to choose
        // one in; o in Compare and ctrl enter in Versions open the highlighted one.
        { id: "openBeside", group: "Palettes and windows", title: "Open a version beside this one", sequences: ["Shift+C"], command: true, keywords: "parallel side split translation window column" },
        { id: "closeColumns", group: "Commands only", title: "Close the versions beside", command: true, keywords: "parallel column side split" },
        { id: "studyLibrary", group: "Commands only", title: "Add or remove commentaries and the original languages", command: true, keywords: "commentary install download greek hebrew interlinear words lexicon" },
        // The selection's text in each version, in a peek under it (PeekCard):
        // enter reads the highlighted one here, o beside, y copies it.
        { id: "compare", group: "Panels", title: "Compare the selection across versions", sequences: ["C"], command: true, keywords: "translations parallel" },
        // Bound by the Compare card itself (peekKey).
        { id: "compareBeside", group: "Panels", title: "Compare: open the highlighted version beside", sequences: ["O"], scope: "compare", explanation: true },
        { id: "compareWindow", group: "Panels", title: "Open beside: the highlighted version in a window, following this one", sequences: ["Shift+Return"], scope: "compare", explanation: true },
        { id: "compareClose", group: "Panels", title: "Open beside: close the highlighted version's column", sequences: ["Delete"], scope: "compare", explanation: true },
        { id: "help", group: "Palettes and windows", title: "Keybindings", sequences: ["?"], aliases: ["F1"], aliasReason: "the help key in most desktop apps.", scope: "global", command: true, keywords: "shortcuts keys keyboard" },
        { id: "newWindow", group: "Palettes and windows", title: "New window", sequences: ["Ctrl+N"], scope: "global", command: true, keywords: "open" },
        // Bound by the Versions dialog itself.
        { id: "addVersion", group: "Palettes and windows", title: "Add version from Versions", sequences: ["Ctrl+I"], scope: "versions", explanation: true },
        { id: "versionBeside", group: "Palettes and windows", title: "Open the highlighted version beside this window (Versions)", sequences: ["Ctrl+Return"], scope: "versions", explanation: true },
        // Bound by the Add version guide itself.
        { id: "guideInstall", group: "Palettes and windows", title: "Add version: install the highlighted version", sequences: ["Return"], scope: "importGuide", explanation: true },
        { id: "guideDetails", group: "Palettes and windows", title: "Add version: its Details & Attribution", sequences: ["Shift+Return"], scope: "importGuide", explanation: true },
        { id: "guideImport", group: "Palettes and windows", title: "Add version: import from a file", sequences: ["Ctrl+I"], scope: "importGuide", explanation: true },
        { id: "refreshCatalog", group: "Palettes and windows", title: "Refresh the AO catalog (Add version)", sequences: ["Ctrl+R"], scope: "importGuide", explanation: true },
        { id: "versionBackKey", group: "Palettes and windows", title: "Back a step in Remove version (Versions)", sequences: ["Backspace"], scope: "versions", explanation: true },
        { id: "reimportVersion", group: "Palettes and windows", title: "Re-import the highlighted version (Versions)", sequences: ["Ctrl+Shift+I"], scope: "versions", explanation: true },
        { id: "focus", group: "Reading", title: "Focus mode", sequences: ["F"], setting: "focusMode", command: true, keywords: "zen distraction dim typewriter" },
        // Verse numbers: before each verse, in the gutter (of Paragraph and Block; Verse always stands them there), or off.
        { id: "numbers", group: "Reading", title: "Verse numbers", sequences: ["Alt+N"], command: true, keywords: "hide show gutter margin side inline place" },
        { id: "defaultNumbers", group: "Reading", title: "Default verse numbers (In the text)", sequences: ["Alt+Shift+N"], command: true, keywords: "reset show" },
        { id: "headings", group: "Reading", title: "Show headings", sequences: ["Alt+H"], setting: "showHeadings", command: true, keywords: "hide section titles" },
        { id: "chapterOutline", group: "Reading", title: "Chapter outline", sequences: ["Alt+O"], setting: "chapterOutline", command: true, keywords: "sections sidebar contents" },
        // alt w: w writes a note; alt w shows notes in the margin.
        { id: "marginNotes", group: "Reading", title: "Show notes in margin", sequences: ["Alt+W"], setting: "marginNotes", command: true, keywords: "sidebar annotations" },
        { id: "wordsOfJesus", group: "Reading", title: "Highlight words of Jesus", sequences: ["Alt+J"], setting: "wordsOfJesus", command: true, keywords: "red letter christ" },
        { id: "readingMode", group: "Reading", title: "Layout", sequences: ["Alt+L"], command: true, keywords: "paragraph verse block view" },
        // Paragraph, where a version marks no paragraphs read as Verse.
        { id: "defaultLayout", group: "Reading", title: "Default layout (Paragraph)", sequences: ["Alt+Shift+L"], command: true, keywords: "reset view" },
        // How much shows at once: the chapter read, its whole book, or the whole Bible.
        { id: "readingSpan", group: "Reading", title: "Span", sequences: ["Alt+B"], command: true, keywords: "whole book bible continuous scroll chapters" },
        { id: "defaultSpan", group: "Reading", title: "Default span (Chapter)", sequences: ["Alt+Shift+B"], command: true, keywords: "reset one chapter" },
        // How the verse the cursor is on shows: a soft tint, a line under it, or the full ink to itself.
        { id: "cursorStyle", group: "Reading", title: "Cursor verse", sequences: ["Alt+C"], command: true, keywords: "tint underline ink current verse selection look" },
        { id: "defaultCursor", group: "Reading", title: "Default cursor verse (Tint)", sequences: ["Alt+Shift+C"], command: true, keywords: "reset current verse" },
        { id: "soundEffects", group: "Reading", title: "Sound effects", sequences: ["Alt+S"], scope: "global", command: true, keywords: "audio mute volume" },
        { id: "reduceMotion", group: "Reading", title: "Animations", sequences: ["Alt+M"], scope: "global", command: true, keywords: "motion transitions" },
        { id: "larger", group: "Reading", title: "Larger text", sequences: ["Ctrl+="], aliases: ["Ctrl++"], aliasReason: "the zoom-in key in most apps (shift = on many layouts).", command: true, keywords: "font size zoom bigger" },
        { id: "smaller", group: "Reading", title: "Smaller text", sequences: ["Ctrl+-"], command: true, keywords: "font size zoom" },
        { id: "resetText", group: "Reading", title: "Reset text size", sequences: ["Ctrl+0"], command: true, keywords: "font size zoom default" },
        { id: "lineMore", group: "Reading", title: "Increase line height", sequences: ["Ctrl+Alt+="], command: true, keywords: "spacing leading" },
        { id: "lineLess", group: "Reading", title: "Decrease line height", sequences: ["Ctrl+Alt+-"], command: true, keywords: "spacing leading" },
        { id: "lineReset", group: "Reading", title: "Reset line height", sequences: ["Ctrl+Alt+0"], command: true, keywords: "spacing leading default" },
        { id: "dismiss", group: "Reading", title: "Dismiss current panel or selection", sequences: ["Escape"], explanation: true },
        // List panels (Annotations, Desk, History, Study) bind these themselves.
        { id: "listNext", group: "Lists", title: "Next item", sequences: ["J", "Down"], scope: "list", explanation: true },
        { id: "listPrevious", group: "Lists", title: "Previous item", sequences: ["K", "Up"], scope: "list", explanation: true },
        { id: "listFirst", group: "Lists", title: "First item", sequences: ["G, G", "Home"], scope: "list", explanation: true },
        { id: "listLast", group: "Lists", title: "Last item", sequences: ["Shift+G", "End"], scope: "list", explanation: true },
        { id: "listHalfDown", group: "Lists", title: "Down 5 items", sequences: ["Ctrl+D"], scope: "list", explanation: true },
        { id: "listHalfUp", group: "Lists", title: "Up 5 items", sequences: ["Ctrl+U"], scope: "list", explanation: true },
        { id: "listPageDown", group: "Lists", title: "Down 10 items", sequences: ["Ctrl+F", "PgDown"], scope: "list", explanation: true },
        { id: "listPageUp", group: "Lists", title: "Up 10 items", sequences: ["Ctrl+B", "PgUp"], scope: "list", explanation: true },
        { id: "listOpen", group: "Lists", title: "Open item", sequences: ["Return"], scope: "list", explanation: true },
        { id: "listCopy", group: "Lists", title: "Copy item as quotation", sequences: ["Y"], scope: "list", explanation: true },
        { id: "listCopyPlain", group: "Lists", title: "Copy item as plain text", sequences: ["Shift+Y"], scope: "list", explanation: true },
        { id: "listDesk", group: "Lists", title: "Add item to Desk", sequences: ["D"], scope: "list", explanation: true },
        { id: "listRemove", group: "Lists", title: "Remove item", sequences: ["Delete", "Backspace"], scope: "list", explanation: true },
        { id: "listTag", group: "Lists", title: "Edit the item's tags (Marks, See also)", sequences: ["T"], scope: "list", explanation: true },
        { id: "listNote", group: "Lists", title: "Write the item's note in place (Marks)", sequences: ["W"], scope: "list", explanation: true },
        { id: "listSearch", group: "Lists", title: "Filter the list, #name for a tag (Marks with more than 10 items, See also)", sequences: ["/"], scope: "list", explanation: true },
        // Bound by the History panel; the command itself is Commands-only.
        { id: "historyRemoveKeys", group: "Palettes and windows", title: "History: remove a passage", sequences: ["Del"], scope: "history", explanation: true },
        { id: "historyClearKeys", group: "Palettes and windows", title: "History: clear it", sequences: ["Shift+Del"], scope: "history", explanation: true },
        { id: "import", group: "Commands only", title: "Add version", scope: "global", command: true, keywords: "install download translation bible catalog" },
        { id: "removeVersion", group: "Commands only", title: "Remove version", scope: "global", command: true, keywords: "delete uninstall translation" },
        { id: "export", group: "Commands only", title: "Export your marks as Markdown", command: true, keywords: "save notes highlights tags file" },
        { id: "backup", group: "Commands only", title: "Back up your marks", command: true, keywords: "save export json" },
        { id: "restore", group: "Commands only", title: "Restore a backup of your marks", command: true, keywords: "import load" },
        { id: "clearHistory", group: "Commands only", title: "Clear History", command: true, keywords: "erase forget" },
        { id: "unfollow", group: "Commands only", title: "Stop following the window beside", command: true, keywords: "sync scroll beside" },
        { id: "toggleHistory", group: "Commands only", title: "Disable / Enable History", command: true, keywords: "privacy recent" },
        { id: "about", group: "Commands only", title: "About & Attribution", scope: "global", command: true, keywords: "license credits copyright" }
    ]
    // Explanations are gestures; desk/list rows are bound by their panels.
    function globallyBound(action) { return !!action.sequences && !action.explanation && !["list", "versions", "noteEditor", "characters", "tags", "importGuide"].includes(action.scope) }
    function actionById(id) { return actions.find(function(entry) { return entry.id === id }) }
    function actionKeys(action) {
        if (typeof action === "string") action = actionById(action)
        return action && action.sequences ? Array.from(action.sequences) : []
    }
    // Generated key notation (KeyNotation.js): plain for tooltips and menus, rich for lists.
    function keyText(action) { return KeyNotation.formatList(actionKeys(action)) }
    readonly property string escapeText: KeyNotation.format("Escape")
    // The Desk header's quiet line: how many passages its page quotes (the
    // lines d writes after each quotation, "> — John 3:16 (NET)") and how many words it has.
    function deskSummary(text) {
        if (!text.trim().length) return "Empty · " + keyText("toggleDesk") + " adds the passage you read"
        const passages = (text.match(/^> \u2014 .+ \(.+\)[ \t]*$/gm) || []).length
        const words = text.split(/\s+/).filter(function(word) { return /[0-9A-Za-z\u00C0-\u1FFF\u2070-\uFFFF]/.test(word) }).length
        const parts = passages ? [passages + (passages === 1 ? " passage" : " passages")] : []
        parts.push(words + (words === 1 ? " word" : " words"))
        return parts.join(" · ")
    }
    function keyRich(action) { return KeyNotation.richList(actionKeys(action), desktop.foreground, desktop.muted) }
    function formatKeys(sequences) { return KeyNotation.formatList(sequences) }
    // A focused button owns enter and space: they activate it, never a window
    // shortcut (space would otherwise resume the last palette).
    function buttonShortcutOverride(event) {
        const plain = (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier
        if (plain && [Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter].includes(event.key)) event.accepted = true
    }
    // Plain enter presses a focused button (modified enter passes through).
    function buttonEnter(button, event) {
        if ((event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier) { event.accepted = false; return }
        button.keyActivated = true
        button.clicked()
    }
    // After a mouse click on a button that held the keyboard (reached by tab),
    // the keyboard returns to the reader, the open panel, or the note editor.
    function buttonClicked(button) {
        const byKey = button.keyActivated
        button.keyActivated = false
        if (!byKey && button.activeFocus) restorePanelFocus()
        // Pressed by key, a button that hides itself (Dismiss, Save my draft,
        // Retry…) would strand the keyboard on the scope above it: hand it on.
        if (byKey) Qt.callLater(function() {
            if (button.visible) return
            const focus = app.activeFocusItem
            let lost = !focus || !focus.visible
            for (let at = button; at && !lost; at = at.parent) if (at === focus) lost = true
            if (!lost) return
            const target = button.focusTarget
            if (target && target.visible && target.enabled) target.forceActiveFocus()
            else app.restorePanelFocus()
        })
    }
    // Clickable hint rows (HintRow): [keys, label, run, enabled] per part. A
    // part runs what its key would, and is clickable only while that works
    // with the current focus. Navigation parts have no run.
    // ← steps back to the book list only where the palette's keys take it
    // (in the input: nothing selected and the caret at the start, or browsing).
    readonly property bool paletteLeftGoesBack: !paletteTextMode && (paletteBook > 0 || paletteHistory)
        && (!referenceInput.activeFocus || (referenceInput.selectedText.length === 0
            && (!referenceInput.text.length || referenceInput.cursorPosition === 0 || paletteArrowUsed)))
    // The list's cursor is on a book with chapters to choose from.
    readonly property bool paletteBookAtCursor: { const entry = !paletteTextMode && !paletteHistory && paletteBook === 0 ? paletteResults.model[paletteResults.currentIndex] : null
        return !!entry && !!entry.book && !entry.chapter && !entry.recent && !entry.action }
    function paletteHintParts() {
        if (paletteHistory && !paletteTextMode && !referenceInput.text.trim().startsWith(">")) {
            const entry = paletteResults.model[paletteResults.currentIndex]
            const ready = !!entry && !bible.busy
            return [["Return", "open", app.acceptPalette, ready],
                [actionKeys("historyClearKeys")[0], "clear", app.requestClearHistory, bible.history.length > 0 && !bible.busy],
                ["Backspace", "back", app.backToBooks], moreHint]
        }
        // The keys of the mode shown; tab / shift tab cycle Passage → Search → Command.
        return [["Return", "select", app.acceptPalette, !!paletteDestination.entry || paletteResolution.valid],
            paletteTextMode && bible.versions.length > 1 ? [actionKeys("searchScope")[0], bible.searchAllVersions ? bible.versionAbbreviation + " only" : "all versions", app.toggleSearchScope] : null,
            paletteTextMode && paletteSearchCurrent && bible.searchBooks.length > 1 ? [["Ctrl+Up", "Ctrl+Down"], "books", function() { app.jumpSearchBook(1) }] : null,
            paletteChapterGrid ? ["Backspace", "books", app.backToBooks] : paletteLeftGoesBack ? ["Left", "back", app.backToBooks]
                : paletteBookAtCursor ? ["Right", "chapters", function() { app.activatePaletteEntry(paletteResults.model[paletteResults.currentIndex]) }] : null,
            bible.ready ? ["Tab", "mode", function() { app.cyclePaletteMode(1) }] : null,
            paletteTextMode ? moreHint : null]
    }
    function versionHintParts() {
        const ready = !bible.busy
        const back = ["Backspace", "back", app.backVersion, ready]
        if (versionDialog.step === 2) return [[["Left", "Right"], "choose"], ["Return", "select", app.acceptVersion, ready], back]
        const select = ["Return", "select", app.acceptVersion, ready && versionResults.currentIndex >= 0 && versionResults.count > 0]
        const reimport = reimportableVersion()
        const entry = versionResults.model[versionResults.currentIndex]
        const besideReady = ready && bible.ready && !!entry && !entry.active
        if (!versionDialog.removing) return [select,
            bible.versions.length > 1 ? [actionKeys("versionBeside")[0], "beside",
                function() { app.openVersionBeside(versionResults.model[versionResults.currentIndex]) }, besideReady] : null,
            [actionKeys("addVersion")[0], "add", app.addVersionFromPicker, ready],
            reimport ? [actionKeys("reimportVersion")[0], "re-import", function() { app.reimportVersion(app.reimportableVersion()) }, ready && !catalog.busy] : null,
            moreHint]
        return [select, versionDialog.step > 0 ? back : null]
    }
    function savedHintParts() {
        if (!marginKeys) return panelAwayHints
        if (markEditKey.length) return markEditConflict
            ? [[actionKeys("noteKeepDraft")[0], "save my draft", app.keepMarkDraft], [actionKeys("noteUseSaved")[0], "use saved text", app.useSavedMarkNote]]
            : [["Escape", "done", function() { app.finishMarkNote(true) }]]
        const entry = focusedSavedEntry()
        const ready = !!entry && !bible.busy
        return [["Return", "open", function() { app.openSaved(app.focusedSavedEntry()) }, ready],
            ["W", "note", function() { app.editMarkNote(app.focusedSavedEntry()) }, ready],
            ["T", "tags", function() { app.openPassageTags(tagsUi.snapshot(app.focusedSavedEntry())) }, ready],
            ["Y", "copy", function() { app.copyScope(app.focusedSavedEntry()) }, ready], moreHint]
    }
    // Confirmations: arrows move between Cancel and Confirm; enter presses the focused one.
    function confirmationHintParts(cancel, confirm, dialog) {
        return [[["Left", "Right"], "choose"], ["Return", "select", function() { (confirm.activeFocus ? confirm : cancel).clicked() },
            !bible.busy && (cancel.activeFocus || (confirm.activeFocus && confirm.enabled))]]
    }
    function hintRow(parts) { return KeyNotation.hint(parts, desktop.foreground, desktop.muted) }
    function hintPlain(parts) { return KeyNotation.hintPlain(parts) }
    function actionHint(action) {
        const keys = keyText(action)
        if (action.id === "readingMode") return readingModeName(bible.readingMode) + (keys ? " · " + keys : "")
        if (action.id === "readingSpan") return readingModeName(bible.readingSpan) + (keys ? " · " + keys : "")
        if (action.id === "cursorStyle") return readingModeName(bible.cursorStyle) + (keys ? " · " + keys : "")
        if (action.id === "numbers") return verseNumbersName(verseNumbersState) + (keys ? " · " + keys : "")
        if (action.setting) return (bible[action.setting] ? "On" : "Off") + (keys ? " · " + keys : "")
        return keys
    }
    // Commands whose palette title describes the action it would take now.
    function actionTitle(action) {
        if (action.id === "soundEffects") return sounds.enabled ? "Disable sound effects" : "Enable sound effects"
        if (action.id === "searchScope") return bible.searchAllVersions ? "Search " + bible.versionAbbreviation + " only" : "Search every version"
        if (action.id === "reduceMotion") return sounds.reduceMotion ? "Enable animations" : "Disable animations"
        if (action.id === "toggleHistory") return bible.historyEnabled ? "Disable History" : "Enable History"
        if (action.id === "undo" && bible.canUndo) return "Undo " + bible.undoLabel
        if (action.id === "redo" && bible.canRedo) return "Redo " + bible.redoLabel
        if (action.id === "placeRibbon" && bible.ribbon.versionId) return "Move the ribbon here"
        if (action.id === "ribbon" && bible.ribbon.versionId) return "Back to the ribbon · " + bible.ribbon.reference
        if (action.id === "removeRibbon" && bible.ribbon.versionId) return "Remove the ribbon from " + bible.ribbon.reference
        return action.title
    }
    function readingModeName(mode) { return mode.charAt(0).toUpperCase() + mode.slice(1) }
    // Verse numbers: "text" (before each verse), "gutter", or "off".
    readonly property string verseNumbersState: !bible.showVerseNumbers ? "off" : bible.verseNumberPlace === "gutter" ? "gutter" : "text"
    function verseNumbersName(state) { return state === "off" ? "Off" : state === "gutter" ? "In the gutter" : "In the text" }
    function setVerseNumbersState(state) {
        if (state !== "off") bible.setVerseNumberPlace(state === "gutter" ? "gutter" : "text")
        bible.setShowVerseNumbers(state !== "off")
    }
    // Settings' sample of the reader: the cursor verse and the one after it
    // (the first two, with none), as the layout, the number, and the cursor
    // settings leave them.
    readonly property string settingsSampleHtml: {
        const verses = Array.from(bible.verses || [])
        if (!verses.length) return ""
        let at = verses.findIndex(function(verse) { return verse.number === bible.cursorVerse })
        if (at < 0) at = 0
        if (at > verses.length - 2) at = Math.max(0, verses.length - 2)
        const numbers = verseNumbersState, style = bible.cursorStyle, separate = bible.readingMode === "verse"
        function ink(color, text) { return '<span style="color:' + color + '">' + text + "</span>" }
        return verses.slice(at, at + 2).map(function(verse, index) {
            const current = index === 0
            const number = numbers === "off" ? "" : numbers === "gutter" || separate
                ? ink(current ? desktop.accent : desktop.muted, "<small>" + verse.number + "</small>") + "&nbsp;&nbsp;"
                : "<sup>" + ink(current ? desktop.accent : desktop.muted, verse.number) + "</sup>&nbsp;"
            let text = KeyNotation.escapeHtml(String(verse.text || "").replace(/\s*\n\s*/g, " "))
            if (current && style === "tint") text = '<span style="background-color:' + Qt.tint(desktop.background, cursorTint) + '">' + text + "</span>"
            else if (current && style === "underline") text = "<u>" + text + "</u>"
            else if (!current && style === "ink") text = ink(desktop.muted, text)
            return number + text
        }).join(separate ? "<br>" : " ")
    }
    // Settings' Text rows: what each shows now (its title, value, the action
    // whose key it names, a line of help, and whether it can step back and on).
    function textSetting(name) {
        switch (name) {
        case "layout": return { title: "Layout", value: readingModeName(bible.readingMode), action: "readingMode", back: true, on: true,
            help: "How the text flows: Paragraph (the default), Verse (a verse a line), or Block." }
        case "span": return { title: "Span", value: readingModeName(bible.readingSpan), action: "readingSpan", back: true, on: true,
            help: "How much shows at once: the chapter read (the default), its whole book, or the whole Bible." }
        case "fontSize": return { title: "Text size", value: String(bible.fontSize), action: "larger", back: bible.fontSize > 8, on: bible.fontSize < 40,
            help: "The size of the Bible text, 8 to 40 (18 is the default; " + keyText("resetText") + " returns to it)." }
        case "lineHeight": return { title: "Line height", value: bible.lineHeight.toFixed(1), action: "lineMore", back: bible.lineHeight > 1, on: bible.lineHeight < 3,
            help: "The room between lines, 1.0 to 3.0 (1.5 is the default; " + keyText("lineReset") + " returns to it)." }
        case "cursor": return { title: "Cursor verse", value: readingModeName(bible.cursorStyle), action: "cursorStyle", back: true, on: true,
            help: "How the verse the cursor is on shows: a soft tint (the default), a line under it, or the full ink to itself." }
        default: return { title: "Verse numbers", value: verseNumbersName(verseNumbersState), action: "numbers", back: true, on: true,
            help: "Where verse numbers stand: before each verse (the default), in the gutter, or nowhere." }
        }
    }
    function stepTextSetting(name, delta) {
        switch (name) {
        case "layout": bible.setReadingMode(stepChoice(["paragraph", "verse", "block"], bible.readingMode, delta)); break
        case "span": bible.setReadingSpan(stepChoice(["chapter", "book", "bible"], bible.readingSpan, delta)); break
        case "fontSize": setTextSize(bible.fontSize + delta); break
        case "lineHeight": runCommand(delta > 0 ? "lineMore" : "lineLess"); break
        case "cursor": bible.setCursorStyle(stepChoice(["tint", "underline", "ink"], bible.cursorStyle, delta)); break
        default: setVerseNumbersState(stepChoice(["text", "gutter", "off"], verseNumbersState, delta))
        }
    }
    // The step from one of a setting's values to the next (or back), round.
    function stepChoice(values, current, delta) { return values[(values.indexOf(current) + delta + values.length) % values.length] }
    function shortcutEnabled(action) {
        if (action.explanation || bible.busy) return false
        // A reader key whose action cannot run now still fires, so runCommand
        // sounds the error instead of swallowing the key silently.
        return shortcutContext(action) && (actionAvailable(action) || readerKeys)
    }
    function shortcutContext(action) {
        // Text size and line height type nothing, so they work from anywhere:
        // panels, the palette, modals, find, and text fields included.
        if (textSizeActions.includes(action.id)) return !errorDialog.visible
        if (findPromptOpen) return false
        // ctrl w (F6) moves the keyboard from wherever it is in the reader or
        // the side panel, while typing too; never over a modal.
        if (action.id === "switchPane") return !modalOpen && bible.ready && (sidePanel.length > 0 || readerKeys)
        // Inside the tag picker ctrl t switches between the picker and Manage.
        // (During a confirmation it sounds the error: togglePage rejects it.)
        if (action.id === "manageTags" && tagsUi.pickerVisible) return !errorDialog.visible
        // Character selection owns the reader's keys (charKey); window keys
        // (palettes, dialogs) still work and end it as they take the keyboard.
        if (charMode && readerBase && action.scope !== "global" && action.scope !== "palette") return false
        // Bible search's own toggle (alt a) acts only on a search in the
        // palette; Commands runs it anywhere.
        if (action.scope === "search") return passagePalette.visible && paletteTextMode && !contextMenu.visible
        if (zPending && action.sequences.some(function(sequence) { return ["Z", "T", "B"].includes(sequence) })) return false
        // After a lone g only its own keys act (the g Instantiator); window keys still do.
        if (gPending && action.scope !== "global" && action.scope !== "palette") return false
        // In the Notes editor, the palette and dialog launchers (Ctrl, F-keys)
        // still work, saving the note first (runKey); its plain keys type.
        if (noteEditorTyping() && noteEditorLaunchActions.includes(action.id))
            return bible.ready && !modalOpen && !linkSuggesting
        // Typing owns every key, Ctrl and Alt included (ctrl v pastes); only the
        // palette's own mode keys still switch modes from its input.
        if (textInputActive() && !(action.scope === "palette" && passagePalette.visible)) return false
        // With the keyboard in Marks, w writes the current row's note in place (Marks binds it).
        if (marksOpen && marginKeys && action.id === "notes") return false
        if (sidePanel.length && panelActions.includes(action.id)) return panelSwitchKeys
        if (sidePanel.length && panelLeavingActions.includes(action.id)) return panelSwitchKeys
        // Undo works where changes are made: the reader and its side panels.
        if (sidePanel.length && undoActions.includes(action.id)) return panelSwitchKeys
        // ctrl t opens Manage tags over a side panel (Marks binds it itself).
        if (sidePanel.length && action.id === "manageTags") return panelSwitchKeys && !(marksOpen && marginKeys)
        if (settingsDialog.opened && !errorDialog.visible
                && (action.setting || ["readingMode", "defaultLayout", "readingSpan", "defaultSpan", "cursorStyle", "defaultCursor", "numbers", "defaultNumbers", "larger", "smaller", "resetText", "lineLess", "lineMore", "lineReset",
                "soundEffects", "reduceMotion", "toggleHistory"].includes(action.id))) return true
        // visible, not opened: the palette accepts keys during its fade-in.
        if (action.scope === "palette") return !modalOpen || passagePalette.visible
        if (action.scope === "global") return !modalOpen && (bible.ready || ["newWindow", "help", "about", "soundEffects", "reduceMotion", "import", "switchVersion", "removeVersion", "settings"].includes(action.id))
        if (action.scope === "notes") return bible.ready && !modalOpen && !textInputActive()
        return readerKeys
    }
    readonly property var textSizeActions: ["larger", "smaller", "resetText", "lineLess", "lineMore", "lineReset"]
    readonly property var undoActions: ["undo", "redo"]
    // Launchers that work while typing a note: the palettes and dialogs on Ctrl
    // or F-keys (help's ? types; its F1 alias launches). Ctrl v stays paste, so
    // Switch version is not here; ctrl n and the Alt toggles stay the editor's.
    readonly property var noteEditorLaunchActions: ["books", "history", "bibleSearch", "commands", "settings", "help", "manageTags"]
    // Typing in the Margin: a note, or the Desk's page.
    function noteEditorTyping() { return (notesOpen && !!noteEditor && noteEditor.activeFocus) || (deskOpen && !!deskEditor && deskEditor.activeFocus) }
    function actionAvailable(action) {
        if (typeof action === "string") action = actions.find(function(entry) { return entry.id === action })
        if (!action || action.explanation || bible.busy) return false
        if (action.id === "copyText" || action.id === "copyTextPlain") return bible.ready
        if (action.id === "related") return bible.ready && bible.verses.length > 0
        if (["highlight", "tags", "toggleDesk", "selectMark"].includes(action.id)) return hasSelection
        if (action.id === "swapEnds") return hasSelection && (bible.selectedStart !== bible.selectedEnd || bible.crossChapterSelection)
        if (action.id === "compare") return hasSelection && bible.versions.length > 1
        if (action.id === "openBeside") return bible.ready && bible.versions.length > 1
        if (action.id === "closeColumns") return bible.ready && columnsWanted.length > 0
        if (action.id === "switchPane") return bible.ready && sidePanel.length > 0
        if (action.id === "unfollow") return following
        if (action.id === "peek") return hasSelection && chapterFootnotes.some(function(note) { return note.verse === bible.cursorVerse })
        if (action.id === "words") return hasSelection
        if (action.id === "undo") return bible.canUndo
        if (action.id === "redo") return bible.canRedo
        if (action.id === "ribbon" || action.id === "removeRibbon") return bible.ready && !!bible.ribbon.versionId
        if (action.id === "reselect") return bible.ready && !!earlierRange
        // Notes editor keys, run from Keybindings: they act in an open Notes panel.
        if (["openNoteLink", "notePreview", "noteTidy"].includes(action.id) && deskOpen) return true
        if (["noteLinkSuggest", "openNoteLink", "notePreview", "noteTidy"].includes(action.id)) return notesOpen && hasSelection
        if (action.id === "noteKeepDraft") return deskOpen ? canKeepDeskDraft : notesOpen && canKeepDraft
        if (action.id === "noteUseSaved") return deskOpen ? deskConflict : notesOpen && noteConflict
        if (action.id === "noteLinkedFrom") return notesOpen && hasSelection && linkedFrom.length > 0
        return bible.ready || !!action.setting
            || ["books", "commands", "newWindow", "help", "about", "soundEffects", "reduceMotion", "import", "switchVersion", "removeVersion", "settings", "readingMode", "defaultLayout", "readingSpan", "defaultSpan", "cursorStyle", "defaultCursor", "numbers", "defaultNumbers", "larger", "smaller", "resetText", "lineLess", "lineMore", "lineReset"].includes(action.id)
    }
    function scopeTitle(action) {
        if (action.scope === "list") return "List panels · Marks, Desk, History, See also"
        if (action.scope === "history") return "History in the palette only"
        if (action.scope === "search") return "Bible search in the palette · " + keyText("bibleSearch")
        if (action.scope === "versions") return "Versions dialog"
        if (action.scope === "compare") return "Compare · " + keyText("compare")
        if (action.scope === "commentary") return "Commentary · " + keyText("commentary")
        if (action.scope === "words") return "Words · " + keyText("words")
        if (action.scope === "studyLibrary") return "Commentaries and words"
        if (action.scope === "notes") return "Reader or notes preview"
        if (action.scope === "noteEditor") return "Writing a note or on the Desk"
        if (action.scope === "characters") return "Character selection · " + keyText("characterVisual")
        if (action.scope === "importGuide") return "Add version guide"
        if (action.scope === "tags") return "Tag picker and Manage tags · " + keyText("manageTags")
        if (action.id === "tabs") return "Side panels, the palette, and Settings"
        if (action.explanation) return "Reader gesture"
        if (textSizeActions.includes(action.id)) return "Anywhere in this window, also while typing"
        if (noteEditorLaunchActions.includes(action.id)) return "This window, also while typing" + (action.id === "help" ? " as " + KeyNotation.format("F1") : "")
        if (action.scope === "global") return "This window, except while typing"
        if (action.scope === "palette") return "This window · passage and command search"
        if (undoActions.includes(action.id)) return "Reader and side panels, except while typing"
        return "Reader"
    }
    // Keybindings come group by group (each under its sticky header), in the
    // order the groups first appear in the catalog.
    readonly property var keybindingGroups: {
        const groups = []
        for (const action of actions) if (!groups.includes(action.group)) groups.push(action.group)
        return groups
    }
    // Keybindings opened from a panel, a dialog, or a selection mode leads
    // with the keys of where it was opened, under that place's name:
    // { title, scope } (a catalog scope's keys) or { title, group } (a group's).
    property var helpContext: null
    // What had the keyboard in the dialog Keybindings opened over.
    property Item helpReturn: null
    function helpContextHere() {
        if (tagsUi.pickerVisible) return { title: "Tags", scope: "tags" }
        if (importGuide.visible) return { title: "Add version", scope: "importGuide" }
        if (versionDialog.visible) return { title: "Versions", scope: "versions" }
        if (peekCard.visible && peekKind === "compare") return { title: "Compare", scope: "compare" }
        if (peekCard.visible && (peekKind === "words" || peekKind === "wordVerses")) return { title: "Words", scope: "words" }
        if (studyDialog.visible) return { title: "Commentaries and words", scope: "studyLibrary" }
        if (passagePalette.visible) return paletteHistory && !paletteTextMode ? { title: "History", scope: "history" }
            : paletteTextMode ? { title: "Bible search", scope: "search" } : null
        if (modalOpen) return null
        if (charMode) return { title: "Selecting characters", scope: "characters" }
        if (marginOpen && marginKeys) {
            if (marksOpen || relatedOpen) return { title: marksOpen ? "Marks" : "See also", scope: "list" }
            if (commentaryOpen) return { title: "Commentary", scope: "commentary" }
            return { title: notesOpen ? "Notes" : "The Desk", scope: "noteEditor" }
        }
        if (verseMode || rangeSelected) return { title: "Selecting verses", group: "Select" }
        return null
    }
    function inHelpContext(binding) {
        const context = helpContext
        return !!context && (context.scope ? binding.scope === context.scope : binding.group === context.group && !binding.scope)
    }
    // ? (F1 while typing), or a hint row's "more": over a dialog too, which
    // has the keyboard again when Keybindings closes.
    function openHelpHere() {
        if (helpDialog.visible) return
        helpContext = helpContextHere()
        helpReturn = modalOpen ? activeFocusItem : null
        helpDialog.open()
    }
    // A hint row's last part, where the place has more keys than the row shows.
    readonly property var moreHint: [textInputActive() ? "F1" : actionKeys("help")[0], "more", openHelpHere]
    function filteredKeybindings() {
        let query = keybindingSearch.text.trim().toLowerCase()
        const lead = function(binding) { return inHelpContext(binding) ? 0 : 1 }
        // The engine's sort is not stable: keep the catalog's order within a group.
        return actions.slice().sort(function(a, b) { return lead(a) - lead(b) || keybindingGroups.indexOf(a.group) - keybindingGroups.indexOf(b.group) || actions.indexOf(a) - actions.indexOf(b) })
            .map(function(binding) { return inHelpContext(binding) ? Object.assign({}, binding, { group: helpContext.title }) : binding })
            .filter(function(binding) {
            if (!binding.sequences) return false
            // Single-letter searches match a key, rather than every action containing it.
            const keys = binding.sequences.map(function(sequence) { return KeyNotation.format(sequence) })
            return !query || (query.length === 1
                ? keys.some(function(key) { return key.toLowerCase() === query })
                : (binding.title + " " + keys.join(" · ") + " " + binding.sequences.join(" ").replace(/\+/g, " ")).toLowerCase().indexOf(query) >= 0)
        })
    }
    function paletteEntries() {
        if (paletteTextMode) {
            // An empty search lists recent queries (History) to search again.
            if (!paletteTextQuery.length) return Array.from(bible.recentQueries).slice(0, 5).map(function(query) {
                return { title: query, hint: "Recent search", recentQuery: query }
            })
            if (!paletteSearchCurrent) return []
            // Bible order, version by version; each book's first result
            // carries its heading and count (and, searching every version,
            // its version's abbreviation).
            const books = {}
            for (const entry of Array.from(bible.searchBooks)) books[entry.versionId + ":" + entry.book] = entry
            const rows = Array.from(bible.searchResults)
            return rows.map(function(row, index) {
                if (index > 0 && rows[index - 1].book === row.book && rows[index - 1].versionId === row.versionId) return row
                const book = books[row.versionId + ":" + row.book]
                return Object.assign({ firstOfGroup: true, group: book ? (bible.searchAllVersions && bible.versions.length > 1 ? book.versionAbbreviation + " · " : "")
                    + book.name + " · " + book.count : "" }, row)
            })
        }
        let query = referenceInput.text.trim().toLowerCase()
        if (query.startsWith(">")) {
            query = query.substring(1).trim()
            return commandEntries(query)
        }
        if (paletteHistory) return historyPaletteEntries(query)
        if (paletteBook > 0) {
            let book = Array.from(bible.books).find(function(b) { return b.id === paletteBook })
            let result = []
            if (book) for (let i of book.chapterNumbers) {
                if (!query || String(i).indexOf(query) === 0)
                    result.push({ title: paletteBookName + " " + i, hint: "Chapter " + i, book: paletteBook, chapter: i })
            }
            return result
        }
        // Typed numbers: the shared fuzzy parser's ranked candidates (jn316, ps23, …).
        if (/\d/.test(query.replace(/^[1-3]\s*/, ""))) return Array.from(bible.referenceCandidates(referenceInput.text.trim())).map(function(candidate) {
            return { title: candidate.reference, hint: candidate.start ? "Passage" : "Chapter", candidate: true, reference: candidate.reference, note: candidate.note || "" }
        })
        // Resolve exact canonical/source aliases without changing the displayed source name.
        const resolved = query && !/\d\s*$/.test(query) ? bible.resolveReference(query) : null
        const books = Array.from(bible.books).filter(function(b) {
            return !query || b.name.toLowerCase().indexOf(query) >= 0
                || b.code.toLowerCase().indexOf(query) >= 0 || b.abbreviation.toLowerCase().indexOf(query) >= 0
                || (resolved && resolved.valid && resolved.reference === bible.passageReference(b.id, b.chapterNumbers[0]))
        })
        return paletteBookRows(books, !query)
    }
    // The rows of books, after the passages to continue (with nothing typed).
    function paletteBookRows(books, recent) {
        // A rule between the Testaments: under the book before the New's first (Matthew, as a rule).
        const firstNew = books.findIndex(function(b) { return b.id >= 40 && b.id <= 66 })
        // A book of one chapter opens it (Jude), with no grid to choose it from.
        return (recent ? recentPassages() : []).concat(books.map(function(b, i) {
            const one = b.chapterNumbers.length === 1
            return { title: b.name, hint: one ? "1 chapter" : b.chapters + " chapters", meta: String(b.chapters), book: b.id, chapter: one ? b.chapterNumbers[0] : 0,
                oneChapter: one, beforeNew: i === firstNew - 1, firstOfGroup: i === 0, group: i === 0 ? "Books" : "" }
        }))
    }
    // Beside the passages' list, what the cursor's row would open: a
    // passage's text, or a book's chapters (a click opens one).
    // Search's books, at the left of its lines.
    readonly property bool searchBooksShown: paletteTextMode && paletteSearchCurrent && paletteTextQuery.length > 0
        && bible.searchBooks.length > 0 && palettePaneBeside
    function searchBookFirst(book) {
        const rows = paletteResults.model
        for (let i = 0; i < rows.length; ++i) {
            if (rows[i].book !== book.book || rows[i].versionId !== book.versionId) continue
            paletteResults.currentIndex = i
            paletteResults.positionViewAtIndex(i, ListView.Beginning)
            return
        }
        rejected(book.name + " is after the results shown · Show more")
    }
    readonly property bool paletteShortRows: !paletteTextMode && !referenceInput.text.trim().startsWith(">")
    readonly property bool palettePaneBeside: passagePalette.width >= 560 * scale
    // (Under the list in a narrow window, where there is the height for both.)
    readonly property bool palettePane: bible.ready && paletteShortRows
        && (palettePaneBeside || paletteChapterGrid || passagePalette.height >= 520 * scale)
    readonly property var palettePreviewEntry: palettePane && !paletteChapterGrid && passagePalette.visible && paletteResults.currentIndex >= 0
        ? paletteResults.model[paletteResults.currentIndex] || null : null
    onPalettePreviewEntryChanged: palettePreviewTimer.restart()
    property var palettePreview: null
    Timer { id: palettePreviewTimer; objectName: "palettePreviewTimer"; interval: 60; onTriggered: app.readPalettePreview() }
    function readPalettePreview() {
        // (Kept while a book's grid has the pane: back in the list, it is there at once.)
        if (paletteChapterGrid) return
        const entry = palettePreviewEntry
        let out = null
        if (entry && entry.book && !entry.chapter) {
            const book = bookEntry(entry.book)
            if (book) out = { title: book.name, book: book.id, chapters: Array.from(book.chapterNumbers) }
        } else if (entry) {
            const passage = entry.ribbon ? bible.readScope(bible.ribbonLocation())
                : entry.recent ? bible.readScope(entry.recent)
                : entry.candidate ? bible.readPassage(entry.reference)
                : entry.book && entry.chapter ? bible.readScope({ book: entry.book, chapter: entry.chapter }) : null
            if (passage && !passage.error) out = { title: passage.reference, html: Array.from(passage.verses).slice(0, 12).map(function(verse) {
                return "<font color=\"" + desktop.muted + "\"><sup>" + verse.verse + "</sup></font> " + KeyNotation.escapeHtml(String(verse.text || "").replace(/\s+/g, " "))
            }).join(" ") }
        }
        palettePreview = out
    }
    // Commands. Typed words each match a command's title or its keywords
    // ("vers add", "font"), titles first. With nothing typed: the commands
    // run lately, then every command under its group's heading, the groups
    // in the order they are reached for.
    readonly property var commandGroups: ["Annotate", "Panels", "Palettes and windows", "Reading", "Copy", "Search", "Select", "History", "Navigate", "Commands only"]
    function commandGroupTitle(group) { return group === "Commands only" ? "Library and more" : group }
    property var recentCommands: []
    Settings {
        id: commandMemory
        location: StandardPaths.writableLocation(StandardPaths.AppConfigLocation) + "/discovery.ini"
        category: "commands"
    }
    // Read as Commands opens: another window may have run some since.
    function loadRecentCommands() {
        commandMemory.sync()
        recentCommands = String(commandMemory.value("recent", "")).split(",").filter(function(id) { return id.length > 0 })
    }
    function rememberCommand(id) {
        loadRecentCommands()
        recentCommands = [id].concat(recentCommands.filter(function(other) { return other !== id })).slice(0, 5)
        commandMemory.setValue("recent", recentCommands.join(","))
    }
    function commandEntries(query) {
        const commands = actions.filter(function(c) { return c.command })
        const row = function(c, group) { return { title: actionTitle(c), hint: actionHint(c), action: c.id, group: group } }
        const words = query.split(/\s+/).filter(function(word) { return word.length > 0 })
        if (words.length) {
            const within = function(text) { return words.every(function(word) { return text.indexOf(word) >= 0 }) }
            const titled = commands.filter(function(c) { return within(actionTitle(c).toLowerCase()) })
            return titled.concat(commands.filter(function(c) {
                return !titled.includes(c) && within((actionTitle(c) + " " + (c.keywords || "")).toLowerCase())
            })).map(function(c) { return row(c, "") })
        }
        const rows = recentCommands.map(function(id) { return commands.find(function(c) { return c.id === id }) })
            .filter(function(c) { return !!c }).map(function(c) { return row(c, "Recent") })
        for (const group of commandGroups)
            for (const c of commands) if (c.group === group) rows.push(row(c, commandGroupTitle(group)))
        rows.forEach(function(entry, index) { entry.firstOfGroup = index === 0 || rows[index - 1].group !== entry.group })
        return rows
    }
    // "Continue" at the ribbon, up to five History passages, never the one
    // being read, then "All History". The last row carries a rule that
    // separates the group from the books.
    readonly property int paletteRecentLimit: 5
    function recentPassages() {
        // Read notifying properties so the palette model follows the reader.
        const here = bible.ready && (bible.passage + bible.selectionReference + bible.versionId).length ? bible.currentLocation() : null
        const recents = Array.from(bible.history).filter(function(entry) {
            if (!entry.available || !here) return !!entry.available
            const sameChapter = entry.versionId === here.versionId && entry.book === here.book && entry.chapter === here.chapter
            return !app.sameLocation(entry, here) && !(sameChapter && (!entry.start || !here.start))
        }).slice(0, paletteRecentLimit).map(function(entry) {
            return { title: entry.reference, hint: "Recent · " + entry.versionAbbreviation, meta: entry.versionAbbreviation, recent: entry }
        })
        // Then all of History, a step away; the rule follows the group.
        const all = bible.historyEnabled && bible.history.length
            ? [{ title: "All History", hint: bible.history.length + (bible.history.length === 1 ? " passage" : " passages"), allHistory: true }] : []
        // The ribbon comes first, away from it.
        const ribbon = bible.ribbon.versionId && !ribbonHere
            ? [{ title: "Continue · " + bible.ribbon.reference, hint: "Ribbon · " + keyText("ribbon"), label: bible.ribbon.reference,
                 meta: keyText("ribbon"), ribbon: true, firstOfGroup: true, group: "Continue" }] : []
        // (Each group under its name: a row says only what the name does not.)
        const later = recents.concat(all)
        if (later.length) { later[0].firstOfGroup = true; later[0].group = "Recent" }
        const group = ribbon.concat(later)
        if (group.length) group[group.length - 1].lastRecent = true
        return group
    }
    // Every History passage, newest first, under Today / Yesterday / Earlier;
    // a typed query narrows them by reference or version.
    function historyPaletteEntries(query) {
        const rows = historyRows.filter(function(entry) {
            return !query || (entry.reference + " " + entry.versionAbbreviation).toLowerCase().indexOf(query) >= 0
        })
        return rows.map(function(entry, index) {
            return { title: entry.reference, recent: entry, history: true, group: entry.group,
                firstOfGroup: index === 0 || rows[index - 1].group !== entry.group,
                hint: historyTime(entry.visitedAt) + " · " + entry.versionAbbreviation + (entry.id === app.historyCurrentId ? " · here" : "") }
        })
    }
    function showPaletteHistory() {
        if (!bible.historyEnabled) { rejected("History is disabled · enable it in Commands"); return }
        paletteBook = 0
        paletteBookName = ""
        paletteHistory = true
        referenceInput.text = ""
        paletteArrowUsed = false
        paletteResults.currentIndex = 0
        paletteResults.positionViewAtBeginning()
        referenceInput.forceActiveFocus()
    }
    // ctrl h: the palette's History.
    function openHistoryPalette() {
        if (!bible.historyEnabled) { rejected("History is disabled · enable it in Commands"); return }
        if (!passagePalette.visible || paletteTextMode || referenceInput.text.trim().startsWith(">")) openPalette(false)
        if (passagePalette.visible) showPaletteHistory()
    }
    function openRecentPassage(entry) {
        if (!flushNote()) return
        const from = beginJump()
        if (!openLocation(entry)) return
        endJump(from)
        passagePalette.navigated = true
        passagePalette.close()
        readerFocus()
    }
    // The ribbon (shift R places it, r returns): one reading place for every
    // window, opened in this version where it has the passage.
    readonly property bool ribbonHere: bible.ready && !!bible.ribbon.versionId
        && bible.ribbon.book === bible.book && bible.ribbon.chapter === bible.chapter
    function placeRibbon() {
        savePosition()
        const moved = !!bible.ribbon.versionId
        const shown = ribbonHere
        if (!bible.placeRibbon()) { sounds.play("error"); return }
        notify("Ribbon " + (moved ? "moved to " : "placed at ") + bible.ribbon.reference, true)
        sounds.play("chime")
        ribbonDrop.stop()
        if (reduceMotion) { ribbonTab.drop = 0; return }
        // Shown already, it lifts out first; otherwise it drops in from above.
        ribbonLift.duration = shown ? 90 : 0
        ribbonDrop.start()
    }
    SequentialAnimation {
        id: ribbonDrop
        objectName: "ribbonDrop"
        NumberAnimation { id: ribbonLift; target: ribbonTab; property: "drop"; to: -ribbonTab.height - 2; easing.type: Easing.InQuad }
        NumberAnimation { target: ribbonTab; property: "drop"; to: 0; duration: 260; easing.type: Easing.OutBack; easing.overshoot: 2 }
    }
    // Every window loses it at once; shift R places it again.
    function removeRibbon() {
        const reference = bible.ribbon.reference
        if (!bible.removeRibbon()) { sounds.play("error"); return }
        notify("Ribbon removed from " + reference + " · " + keyText("placeRibbon") + " places it again", true)
        sounds.play("remove")
    }
    // The footer's way back to the ribbon: back, move it here, or remove it.
    // On the ribbon itself (its tab, in its chapter) only removing it applies.
    function openRibbonMenu(sceneX, sceneY, onRibbon) {
        const remove = menuAction("removeRibbon", "Remove the ribbon", "removeRibbon")
        contextMenu.show("ribbon", onRibbon ? [remove] : [menuAction("ribbon", "Back to the ribbon", "ribbon"),
            menuAction("placeRibbon", "Move the ribbon here", "placeRibbon"), menuDivider, remove], sceneX, sceneY)
    }
    function openRibbon() {
        if (!flushNote()) return false
        const location = bible.ribbonLocation()
        if (!location.versionId) { rejected("The ribbon's passage is in no installed version"); return false }
        const from = beginJump()
        if (!openLocation(location)) return false
        endJump(from)
        return true
    }
    function ribbonRowMenu() {
        const location = bible.ribbonLocation()
        const scope = location.start ? location : null
        return RowMenu.entries(app, { busy: bible.busy, keys: false, scope: scope, canCopy: !!scope, canDesk: !!scope,
            open: function() { app.activatePaletteEntry({ ribbon: true }) },
            extras: [{ id: "remove", text: "Remove the ribbon", shortcut: KeyNotation.format("Delete"), enabled: !bible.busy, run: app.removeRibbon }] })
    }
    // delete in the palette: Continue takes the ribbon away, a recent or
    // History passage leaves History.
    function paletteRemovable(entry) { return !!entry && (!!entry.ribbon || !!entry.recent) }
    function removePaletteEntry(entry) {
        if (entry && entry.ribbon) runCommand("removeRibbon")
        else if (entry && entry.recent) removeHistoryItem(entry.recent.id)
        else rejected()
    }
    function activatePaletteEntry(entry) {
        if (!entry) return
        if (paletteTextMode) {
            if (entry.recentQuery) {
                referenceInput.text = "/ " + entry.recentQuery
                referenceInput.cursorPosition = referenceInput.text.length
                referenceInput.forceActiveFocus()
            } else acceptBibleResult(entry)
            return
        }
        if (entry.allHistory) { showPaletteHistory(); return }
        if (entry.recent) { openRecentPassage(entry.recent); return }
        if (entry.ribbon) {
            if (openRibbon()) { passagePalette.navigated = true; passagePalette.close(); readerFocus() }
            return
        }
        // A candidate already reads a joined verse as the one holding it: its note says so.
        if (entry.candidate) { if (goToReference(entry.reference, true) && entry.note) notify(entry.note, true); return }
        if (entry.action) {
            if (!actionAvailable(entry.action)) { rejected(unavailableReason(entry.action)); return }
            if (!flushNote()) return
            rememberCommand(entry.action)
            if (["books", "history", "bibleSearch", "commands", "resume"].includes(entry.action)) {
                // (The typed text found this command. It is not text for the mode that the command opens.)
                referenceInput.text = "> "
                runCommand(entry.action)
                return
            }
            passagePalette.pendingAction = entry.action
            passagePalette.close()
        } else if (entry.chapter) openChapter(entry.book, entry.chapter)
        else {
            // Changing the book rebuilds the results model; snapshot the entry first.
            let book = entry.book
            let name = entry.title
            paletteBookName = name
            paletteBook = book
            referenceInput.text = ""
            paletteArrowUsed = false
            paletteChapters.currentIndex = 0
            paletteChapters.positionViewAtBeginning()
            referenceInput.forceActiveFocus()
        }
    }
    function acceptPalette() {
        if (paletteBack.activeFocus) { backToBooks(); return }
        let destination = paletteDestination
        if (destination.entry) activatePaletteEntry(destination.entry)
        else if (paletteResolution.valid) goToReference(destination.reference, true)
        else rejected(paletteResolution.error || "Type a passage, like John 3:16")
    }
    // Back from a book's chapters to the books, that book chosen (from
    // History, its row).
    function backToBooks() {
        const book = paletteBook, history = paletteHistory
        resetBooks()
        const row = Array.from(paletteResults.model).findIndex(function(entry) {
            return history ? !!entry.allHistory : entry.book === book && (!entry.chapter || entry.oneChapter) && !entry.recent })
        if (row > 0) {
            paletteArrowUsed = true
            paletteResults.currentIndex = row
            paletteResults.positionViewAtIndex(row, ListView.Contain)
        }
        referenceInput.forceActiveFocus()
    }
    function resetBooks() {
        paletteHistory = false
        paletteBook = 0
        paletteBookName = ""
        referenceInput.text = ""
        paletteArrowUsed = false
        paletteResults.currentIndex = 0
        referenceInput.forceActiveFocus()
    }
    // ctrl ↓ / ctrl ↑: the next book's first result, or this book's first
    // (then the previous book's), loading pages as needed.
    function jumpSearchBook(direction) {
        const books = Array.from(bible.searchBooks)
        if (!paletteTextMode || !paletteSearchCurrent || bible.searchBusy || !books.length) { rejected(); return }
        const current = paletteResults.model[paletteResults.currentIndex]
        const at = current ? books.findIndex(function(entry) { return entry.book === current.book && entry.versionId === current.versionId }) : -1
        const target = direction > 0 ? at + 1
            : at >= 0 && paletteResults.currentIndex > books[at].index ? at : at - 1
        if (target < 0 || target >= books.length) { sounds.play("boundary"); return }
        const index = books[target].index
        while (bible.searchResults.length <= index && bible.searchResults.length < bible.searchResultCount) bible.loadMoreSearchResults()
        paletteArrowUsed = true
        paletteResults.currentIndex = index
        paletteResults.positionViewAtIndex(index, ListView.Beginning)
        referenceInput.forceActiveFocus()
    }
    // Bible search loads results a page at a time: moving past the last loaded
    // row (↓, pgdn, end) loads the next page and continues into it.
    readonly property bool paletteMoreResults: paletteTextMode && paletteSearchCurrent && !bible.searchBusy
        && paletteResults.count > 0 && paletteResults.count < bible.searchResultCount
    function loadMorePalette(target) {
        if (!paletteMoreResults) { sounds.play("boundary"); return false }
        const row = target === undefined ? paletteResults.count : target
        bible.loadMoreSearchResults()
        paletteResults.currentIndex = Math.max(0, Math.min(paletteResults.count - 1, row))
        paletteResults.positionViewAtIndex(paletteResults.currentIndex, ListView.Contain)
        paletteArrowUsed = true
        return true
    }
    // Pages through the results; end jumps to the last row (once browsing the
    // list), then on into the next loaded page; home to the first.
    function paletteListKey(event) {
        if (event.modifiers !== Qt.NoModifier) return false
        const rows = Math.max(1, Math.floor(paletteList.height / (44 * scale)))
        const page = paletteChapterGrid ? rows * paletteColumns : rows
        if (event.key === Qt.Key_PageDown) movePalette(page)
        else if (event.key === Qt.Key_PageUp) movePalette(-page)
        else if (event.key === Qt.Key_End && paletteArrowUsed) {
            if (paletteList.currentIndex >= paletteList.count - 1) loadMorePalette()
            else movePalette(paletteList.count - 1 - paletteList.currentIndex)
        } else if (event.key === Qt.Key_Home && paletteArrowUsed) movePalette(-paletteList.currentIndex)
        else return false
        event.accepted = true
        return true
    }
    // ↑ ↓ move a row: in the chapter grid, a row of paletteColumns.
    function paletteRow(direction) { movePalette(direction * (paletteChapterGrid ? paletteColumns : 1)) }
    function movePalette(delta) {
        paletteArrowUsed = true
        const view = paletteList
        // Above the first row (the grid's first row too) is Back.
        if (delta < 0 && paletteBack.visible && (view.currentIndex <= 0
                || (paletteChapterGrid && delta === -paletteColumns && view.currentIndex < paletteColumns))) {
            view.currentIndex = -1
            paletteBack.forceActiveFocus()
            return
        }
        // (Beside the list there is no Back: the first row of chapters is the top.)
        if (paletteChapterGrid && delta === -paletteColumns && view.currentIndex < paletteColumns) { sounds.play("boundary"); return }
        if (delta > 0 && view.currentIndex + delta > view.count - 1 && paletteMoreResults) {
            loadMorePalette(view.currentIndex + delta)
            referenceInput.forceActiveFocus()
            return
        }
        // A grid row past the last stops at the last chapter.
        view.currentIndex = Math.max(0, Math.min(view.count - 1, view.currentIndex + delta))
        view.positionViewAtIndex(view.currentIndex, ListView.Contain)
        referenceInput.forceActiveFocus()
    }
    // A catalog key. The Margin is not modal: palettes and dialogs open over
    // its panels and return to them, and the reading toggles act with it open.
    function runKey(action) {
        selectionBarWanted = false
        // From a note or the Desk page a launcher saves the draft first and
        // opens beside the Margin, which stays; closing it returns to the
        // page. A draft that cannot be saved keeps its error, and nothing opens.
        if (noteEditorTyping() && noteEditorLaunchActions.includes(action)) {
            if (!actionAvailable(action)) { rejected(unavailableReason(action)); return }
            if (!flushNote()) { rejected("The note could not be saved"); return }
        }
        runCommand(action)
    }
    function runCommand(action) {
        if (!actionAvailable(action)) { rejected(unavailableReason(action)); return }
        if (action === "first" || action === "last") { countedVerse(action === "last"); return }
        const counted = verseCount.length > 0
        const count = Math.max(1, Math.min(999999, Number(verseCount) || 1))
        clearCount()
        // Text size never touches a Notes draft, so typing in Notes keeps going.
        if (!textSizeActions.includes(action) && !flushNote()) return
        // A palette, dialog, or reading toggle first closes the open side panel.
        const catalogAction = actions.find(function(entry) { return entry.id === action })
        const previousSetting = catalogAction.setting ? bible[catalogAction.setting] : null
        const previousLineHeight = bible.lineHeight
        const previousReaderSize = readerSize
        switch (action) {
        case "contextMenu": openPassageMenuAtCursor(); break
        case "newWindow": if (!modalOpen) newWindowRequested(); break
        case "books": showPaletteMode("passage"); break
        case "bibleSearch": showPaletteMode("search"); break
        case "searchScope": toggleSearchScope(); break
        case "chapterFind": beginChapterFind(); break
        case "centerVerse": alignCurrentVerse("center"); break
        case "topVerse": alignCurrentVerse("top"); break
        case "bottomVerse": alignCurrentVerse("bottom"); break
        case "nextMatch": navigateSearch(1, count); break
        case "previousMatch": navigateSearch(-1, count); break
        case "commands": showPaletteMode("commands"); break
        case "resume": openPalette(false, true); break
        case "previousChapter": chapterStep(-count); break
        case "nextChapter": chapterStep(count); break
        case "previousBook": bookStep(-1); break
        case "nextBook": bookStep(1); break
        case "chapterList": openChapterList(); break
        case "previousMark": goToNearMark(-1, ""); break
        case "nextMark": goToNearMark(1, ""); break
        case "previousNote": goToNearMark(-1, "note"); break
        case "nextNote": goToNearMark(1, "note"); break
        case "previousTagged": goToNearMark(-1, "tag"); break
        case "nextTagged": goToNearMark(1, "tag"); break
        case "reselect": reselect(); break
        case "lastNote": goToLastNote(); break
        case "copyReference": copyReference(); break
        case "previousVerse": moveVerse(-count, verseMode); if (count > 1) pulseCursor(); break
        case "nextVerse": moveVerse(count, verseMode); if (count > 1) pulseCursor(); break
        case "previousFive": moveVerse(-5 * count, verseMode, true); break
        case "nextFive": moveVerse(5 * count, verseMode, true); break
        case "previousTen": moveVerse(-10 * count, verseMode, true); break
        case "nextTen": moveVerse(10 * count, verseMode, true); break
        case "visual": setVisualMode(!verseMode); break
        case "extendPrevious": extendVerse(-count); break
        case "extendNext": extendVerse(count); break
        case "copyText": if (freeSelectedText.length) copySelectedText(false); else copyPassage(false); break
        case "copyTextPlain": if (freeSelectedText.length) copySelectedText(true); else copyPassage(true); break
        case "characterVisual": beginCharMode(); break
        case "noteLinkSuggest": startNoteLink(); break
        case "openNoteLink": if (deskOpen) openDeskLinkAtCursor(); else openNoteLinkAtCursor(); break
        case "notePreview": if (deskOpen) toggleDeskPreview(); else toggleNotePreview(); break
        case "noteTidy": tidyPage(); break
        case "noteKeepDraft": if (deskOpen) { keepDeskDraft(); deskEditor.forceActiveFocus() } else { keepNoteDraft(); noteEditor.forceActiveFocus() } break
        case "noteUseSaved": if (deskOpen) { useSavedDesk(); deskEditor.forceActiveFocus() } else { useSavedNote(); noteEditor.forceActiveFocus() } break
        case "noteLinkedFrom": if (linkedList.activeFocus) noteEditor.forceActiveFocus(); else focusLinkedFrom(); break
        case "larger": setTextSize(readerSize + 1); break
        case "smaller": setTextSize(readerSize - 1); break
        case "resetText": setTextSize(18); break
        case "numbers": {
            const previousNumbers = verseNumbersState
            setVerseNumbersState(stepChoice(["text", "gutter", "off"], verseNumbersState, 1))
            if (verseNumbersState !== previousNumbers) notify("Verse numbers " + verseNumbersName(verseNumbersState).toLowerCase(), true)
            break
        }
        case "defaultNumbers":
            setVerseNumbersState("text")
            if (verseNumbersState === "text") notify("Verse numbers in the text, the default", true)
            break
        case "headings": bible.setShowHeadings(!bible.showHeadings); break
        case "wordsOfJesus":
            // A version without \wj marks: say so; the setting stays as it is.
            if (!bible.hasWordsOfJesus) {
                notify("Words of Jesus are not marked in " + (bible.versionAbbreviation || "this version"), true)
                sounds.play("error")
                break
            }
            bible.setWordsOfJesus(!bible.wordsOfJesus)
            break
        case "chapterOutline": bible.setChapterOutline(!bible.chapterOutline); break
        case "marginNotes": bible.setMarginNotes(!bible.marginNotes); break
        case "previousHeading": headingStep(-1, count); break
        case "nextHeading": headingStep(1, count); break
        case "readingMode": {
            const modes = ["paragraph", "verse", "block"]
            const previousMode = bible.readingMode
            bible.setReadingMode(modes[(modes.indexOf(bible.readingMode) + 1) % modes.length])
            if (bible.readingMode !== previousMode) notify("Layout " + readingModeName(bible.readingMode), true)
            break
        }
        case "defaultLayout":
            bible.setReadingMode("paragraph")
            notify("Layout Paragraph, the default", true)
            break
        case "readingSpan": {
            const spans = ["chapter", "book", "bible"]
            const previousSpan = bible.readingSpan
            bible.setReadingSpan(spans[(spans.indexOf(bible.readingSpan) + 1) % spans.length])
            if (bible.readingSpan !== previousSpan) notify("Span " + readingModeName(bible.readingSpan), true)
            break
        }
        case "defaultSpan":
            bible.setReadingSpan("chapter")
            notify("Span Chapter, the default", true)
            break
        case "cursorStyle": {
            const styles = ["tint", "underline", "ink"]
            const previousStyle = bible.cursorStyle
            bible.setCursorStyle(styles[(styles.indexOf(bible.cursorStyle) + 1) % styles.length])
            if (bible.cursorStyle !== previousStyle) notify("Cursor verse " + readingModeName(bible.cursorStyle), true)
            break
        }
        case "defaultCursor":
            bible.setCursorStyle("tint")
            notify("Cursor verse Tint, the default", true)
            break
        case "focus": bible.setFocusMode(!bible.focusMode); break
        case "lineLess": bible.setLineHeight(Math.round((bible.lineHeight - 0.1) * 10) / 10); break
        case "lineMore": bible.setLineHeight(Math.round((bible.lineHeight + 0.1) * 10) / 10); break
        case "lineReset": bible.setLineHeight(1.5); break
        case "settings": settingsDialog.open(); break
        case "annotations": case "notes": case "desk": turnMargin(action); break
        case "notesPanel": turnMargin("notes"); break
        case "toggleDesk": addPassageToDesk(); break
        case "cleanDesk": requestCleanDesk(); break
        case "highlight": highlightPassage(counted ? count : 0); break
        case "undo": undoChange(true); break
        case "redo": undoChange(false); break
        case "tags": openPassageTags(); break
        case "manageTags": if (tagsUi.pickerVisible) tagsUi.togglePage(); else openManageTags(); break
        case "related": turnMargin(action); break
        case "history": openHistoryPalette(); break
        case "historyBack": historyStep(-count); break
        case "historyForward": historyStep(count); break
        case "historySwap": historySwap(); break
        case "switchPane": switchPane(); break
        case "placeRibbon": placeRibbon(); break
        case "ribbon": openRibbon(); break
        case "removeRibbon": removeRibbon(); break
        case "selectMark": selectMarkAround(); break
        case "swapEnds": swapEnds(); break
        case "clearHistory": requestClearHistory(); break
        case "unfollow": unfollowRequested(); notify("Stopped following the window beside", true); break
        case "toggleHistory": toggleHistoryEnabled(); break
        case "copy": if (bible.ready) copyPassage(); break
        case "copyPlain": if (bible.ready) copyPassage(true); break
        case "export": exportDialog.open(); break
        case "backup": backupScope.open(); break
        case "restore": restoreDialog.open(); break
        case "import": importGuide.open(); break
        case "switchVersion": openVersions(false); break
        case "openBeside": openBesideVersions(); break
        case "closeColumns": closeColumns(); break
        case "compare": openCompareCard(); break
        case "peek": peekVerseFootnotes(); break
        case "words": peekWords(); break
        case "commentary": turnMargin(action); break
        case "studyLibrary": openStudyLibrary(); break
        case "removeVersion": openVersions(true); break
        case "help": openHelpHere(); break
        case "about": aboutDialog.open(); break
        case "soundEffects":
            sounds.enabled = !sounds.enabled
            notify("Sound effects " + (sounds.enabled ? "on" : "off"), true)
            sounds.play("tick")
            break
        case "reduceMotion":
            sounds.reduceMotion = !sounds.reduceMotion
            notify(sounds.reduceMotion ? "Animations off" : desktop.animations ? "Animations on"
                : "Animations on · they follow Hyprland's, which are off", true)
            sounds.play("tick")
            break
        }
        if (catalogAction.setting && bible[catalogAction.setting] !== previousSetting)
            notify(catalogAction.title + " " + (bible[catalogAction.setting] ? "on" : "off"), true)
        if (["lineLess", "lineMore", "lineReset"].includes(action) && bible.lineHeight !== previousLineHeight)
            notify("Line height " + bible.lineHeight.toFixed(1), true)
        if (["larger", "smaller", "resetText"].includes(action) && readerSize !== previousReaderSize)
            notify("Text size " + readerSize, true)
    }
    function moveKeybinding(delta) {
        keybindingResults.currentIndex = Math.max(0, Math.min(keybindingResults.count - 1, keybindingResults.currentIndex + delta))
        keybindingResults.positionViewAtIndex(keybindingResults.currentIndex, ListView.Contain)
        clearKeybindingHeader()
    }
    function keybindingEdge(last) {
        let row = last ? keybindingResults.count - 1 : 0
        keybindingResults.currentIndex = keybindingResults.count ? row : -1
        if (keybindingResults.count) keybindingResults.positionViewAtIndex(row, ListView.Contain)
        clearKeybindingHeader()
    }
    // The sticky group header covers the list's top: a current row under it
    // scrolls down clear of it.
    function clearKeybindingHeader() {
        const view = keybindingResults, item = view.currentItem
        if (!item) return
        const covered = view.contentY + keybindingHeaderHeight - item.y
        if (covered > 0 && view.currentIndex > 0) view.contentY = Math.max(view.originY, view.contentY - covered)
    }
    readonly property real keybindingHeaderHeight: 26 * scale
    // The Keybindings card's essentials: the keys to start with, each
    // clickable where it acts (moves are shown, not clickable).
    function essentialParts() {
        const label = { nextVerse: "verses", nextChapter: "chapters", books: "go to", bibleSearch: "search", notes: "note",
            highlight: "highlight", tags: "tag", toggleDesk: "Desk", copy: "copy", visual: "select verses", focus: "focus", commands: "commands" }
        const keys = function(id) { return actionKeys(id)[0] }
        return [[[keys("nextVerse"), keys("previousVerse")], label.nextVerse], [[keys("previousChapter"), keys("nextChapter")], label.nextChapter]]
            .concat(["books", "bibleSearch", "notes", "highlight", "tags", "toggleDesk", "copy", "visual", "focus", "commands"].map(function(id) {
                return [keys(id), label[id], function() { app.activateKeybinding(app.actionById(id)) }, actionAvailable(id)]
            }))
    }
    function pageKeybindings(direction) {
        if (!keybindingResults.count) return
        keybindingResults.forceLayout()
        const view = keybindingResults
        const current = view.currentItem
        const offset = current ? Math.max(0, Math.min(view.height, current.y + current.height / 2 - view.contentY)) : 0
        const top = Math.max(view.originY, Math.min(view.originY + Math.max(0, view.contentHeight - view.height),
            view.contentY + direction * view.height))
        const target = top + offset
        // Lay out the destination page first: its rows may not exist yet.
        view.contentY = top
        view.forceLayout()
        let row = -1
        let distance = Infinity
        let fallback = view.currentIndex
        let shown = 0
        for (let i = 0; i < view.count; ++i) {
            const item = view.itemAtIndex(i)
            if (!item) continue
            // Without a fully visible row, keep the one most visible on the page.
            const visible = Math.min(item.y + item.height, top + view.height) - Math.max(item.y, top)
            if (visible > shown) { shown = visible; fallback = i }
            // A row overhanging the page by a fraction of a pixel still fits.
            if (item.y < top - 1 || item.y + item.height > top + view.height + 1) continue
            const gap = Math.abs(item.y + item.height / 2 - target)
            if (gap < distance) { distance = gap; row = i }
        }
        if (row < 0) row = fallback
        // A page reaching the first (last) row takes it, at the list's very
        // top (end), so pgdn then pgup returns to the top whatever the row
        // heights. Rows not yet made have estimated places: a page clamped to
        // the estimated end can stop short of the real one.
        const edge = view.itemAtIndex(direction < 0 ? 0 : view.count - 1)
        if (edge && edge.y < top + view.height && edge.y + edge.height > top) {
            view.currentIndex = direction < 0 ? 0 : view.count - 1
            if (direction < 0) view.positionViewAtBeginning(); else view.positionViewAtEnd()
            return
        }
        view.currentIndex = row
        view.contentY = top
    }
    function activateKeybinding(action) {
        if (!action || !actionAvailable(action)) { rejected(unavailableReason(action)); return }
        if (!flushNote()) return
        helpDialog.pendingAction = action.id
        helpDialog.close()
    }

    // The shown section's controls in order (tab's order), its tab first, the
    // ones that take the keyboard now: ↑ ↓ and j k step through them,
    // stopping at the ends.
    function settingsTab() { return settingsTabs.children[settingsDialog.section] || null }
    function settingsControls() {
        const list = [settingsTab()]
        if (settingsDialog.section === 0) {
            for (let i = 0; i < textSettings.count; ++i) list.push(textSettings.itemAt(i))
        } else if (settingsDialog.section === 1) {
            for (let i = 0; i < settingSwitches.count; ++i) list.push(settingSwitches.itemAt(i))
        } else {
            for (const child of settingsApp.children) if (child instanceof Switch) list.push(child)
            for (let i = 0; i < settingsFiles.count; ++i) list.push(settingsFiles.itemAt(i))
            list.push(settingsAbout)
        }
        return list.filter(function(control) { return !!control && control.visible && control.enabled })
    }
    function moveSetting(delta) {
        const controls = settingsControls()
        const at = controls.findIndex(function(control) { return control.activeFocus })
        const next = at < 0 ? (delta > 0 ? 0 : controls.length - 1) : at + delta
        if (next < 0 || next >= controls.length) { sounds.play("boundary"); return }
        controls[next].forceActiveFocus(delta > 0 ? Qt.TabFocusReason : Qt.BacktabFocusReason)
    }
    // The section's first control, under its tab.
    function focusFirstSetting() {
        const controls = settingsControls()
        const first = controls[Math.min(1, controls.length - 1)]
        if (first) first.forceActiveFocus()
    }
    // The layout icons (Aa's and Settings' Layout choices), drawn on a 24×24
    // canvas path already begun.
    function paintLayoutGlyph(ctx, mode) {
        if (mode === "verse") {
            // Verse: separate short rows, each with a small number tick.
            for (const y of [5, 12, 19]) {
                ctx.moveTo(3, y - 1.5); ctx.lineTo(3, y + 1.5)
                ctx.moveTo(8, y); ctx.lineTo(y === 12 ? 17 : 21, y)
            }
        } else if (mode === "paragraph") {
            // Paragraph: two text blocks, each first line indented.
            ctx.moveTo(8, 3); ctx.lineTo(21, 3)
            ctx.moveTo(3, 7); ctx.lineTo(21, 7)
            ctx.moveTo(3, 11); ctx.lineTo(14, 11)
            ctx.moveTo(8, 17); ctx.lineTo(21, 17)
            ctx.moveTo(3, 21); ctx.lineTo(17, 21)
        } else if (mode === "block") {
            // Block: one solid run of lines.
            for (const y of [4, 8.5, 13, 17.5]) { ctx.moveTo(3, y); ctx.lineTo(21, y) }
            ctx.moveTo(3, 22); ctx.lineTo(12, 22)
        }
    }
    // Controls in their own files, bound to this window and the live theme
    // under the same names, so a use here needs neither.
    component QuietButton: Shared.QuietButton { controller: app; theme: desktop }
    component FineRule: Rule { theme: desktop }
    // Lists reserve the scrollbar's width while it shows, so rows (and their
    // right-hand labels, such as "here") never sit under it.
    function scrollGutter(list) {
        const bar = list ? list.ScrollBar.vertical : null
        return bar && bar.visible ? bar.width : 0
    }
    component OverlayScrollbar: Shared.OverlayScrollbar { controller: app; theme: desktop }
    component OverlayScrollView: Shared.OverlayScrollView { controller: app; theme: desktop }
    component KeyScrollView: Shared.KeyScrollView { controller: app; theme: desktop }
    component SettingSwitch: Shared.SettingSwitch { controller: app; theme: desktop; backend: bible }
    component SquareSlider: Shared.SquareSlider { controller: app; theme: desktop }
    component ContextChapter: Shared.ContextChapter { controller: app; theme: desktop }
    component ChapterHeader: Shared.ChapterHeader { controller: app; theme: desktop }
    component ReaderColumn: Shared.ReaderColumn {}
    component DifferMarks: Shared.DifferMarks {}
    component CommentaryPanel: Shared.CommentaryPanel {}
    component VerseTint: Shared.VerseTint { controller: app; theme: desktop }
    component VerseHighlights: Shared.VerseHighlights { controller: app }
    component SelectionMarks: Shared.SelectionMarks { ink: desktop.accent; dot: app.underlineDot; dotTop: app.underlineTop }
    component FootnoteMarks: Shared.FootnoteMarks { controller: app; theme: desktop }
    // Write mode's ink for a note or the Desk, in the theme's colors: a
    // quote's between the text's and the muted marks'.
    component WriteInk: MarkdownHighlighter {
        quiet: desktop.muted
        faint: app.tint(desktop.muted, 0.6)
        soft: Qt.rgba((desktop.foreground.r + desktop.muted.r) / 2, (desktop.foreground.g + desktop.muted.g) / 2, (desktop.foreground.b + desktop.muted.b) / 2, 1)
        accent: desktop.accent
        codeFill: app.codeFill
    }
    // A step beside a Settings slider: − or + runs its action. Not a
    // tab stop: the slider's arrows and the actions' keys do the same by key.
    component SliderStep: QuietButton {
        property string command
        property string name
        compact: true
        focusPolicy: Qt.NoFocus
        keys: app.keyText(command)
        tip: (glyph === "minus" ? "Decrease" : "Increase") + " · " + keys
        Accessible.name: (glyph === "minus" ? "Decrease " : "Increase ") + name
        onClicked: app.runCommand(command)
    }
    component FloatingButton: Shared.FloatingButton { controller: app; theme: desktop }
    component RangeMarker: Shared.RangeMarker { controller: app; theme: desktop; backend: bible; rangeMenu: verseTagMenu }
    component SectionLabel: SectionTitle { theme: desktop; uiScale: app.scale }
    component SidePanelHeader: Shared.SidePanelHeader { controller: app; theme: desktop }
    component RowMore: Shared.RowMore { controller: app; theme: desktop }
    component EmptyState: Shared.EmptyState { theme: desktop; uiScale: app.scale; ink: app.highlightInk; inkAlpha: app.highlightAlpha }
    component ModeHeader: Shared.ModeHeader { controller: app; theme: desktop }
    component SidePanel: Shared.SidePanel { controller: app; theme: desktop }
    component ModalCard: Shared.ModalCard { controller: app; theme: desktop }
    // The esc keycap at the end of a modal's footer line (a click closes it).
    component EscCap: KeyCap {
        id: escCap
        signal clicked()
        theme: desktop
        key: app.escapeText
        pixelSize: 11 * app.scale
        opacity: escCapMouse.containsMouse ? 1 : 0.75
        MouseArea {
            id: escCapMouse
            anchors.fill: parent
            anchors.margins: -6 * app.scale
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: escCap.clicked()
        }
    }
    // A modal's title: one quiet line, clear of the card's esc keycap.
    readonly property real modalTitleSize: 15 * scale
    readonly property real modalTitleRoom: 40 * scale
    component RowGround: Shared.RowGround { theme: desktop; uiScale: app.scale; keys: app.marginKeys }
    // One setting on one line: what it is, its value between the two steps
    // (‹ › through choices, − + through numbers), and its key. ← → (h l) and
    // a click on a step change it; enter and space step on.
    component SettingRow: Item {
        id: settingRow
        property string title: ""
        property string value: ""
        property string keys: ""
        property string help: ""
        property bool numeric: false
        property bool canStepBack: true
        property bool canStepOn: true
        signal step(int delta)
        function stepBy(delta) {
            if (delta < 0 ? !canStepBack : !canStepOn) { sounds.play("boundary"); return }
            step(delta)
        }
        implicitHeight: Math.round(30 * app.scale)
        height: implicitHeight
        activeFocusOnTab: true
        Accessible.role: Accessible.SpinBox
        Accessible.name: title
        Accessible.description: value
        Keys.onPressed: function(event) {
            if ((event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier) return
            const delta = [Qt.Key_Left, Qt.Key_H, Qt.Key_Minus].includes(event.key) ? -1
                : [Qt.Key_Right, Qt.Key_L, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_Plus, Qt.Key_Equal].includes(event.key) ? 1 : 0
            if (!delta) return
            event.accepted = true
            stepBy(delta)
        }
        Keys.onShortcutOverride: function(event) {
            if ((event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier && [Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter].includes(event.key)) event.accepted = true
        }
        Rectangle {
            objectName: settingRow.objectName + "Ground"
            anchors.fill: parent
            color: settingRow.activeFocus ? app.tint(desktop.accent, 0.16) : rowMouse.containsMouse ? app.tint(desktop.foreground, 0.05) : "transparent"
            radius: Math.min(desktop.cornerRadius, height / 2)
        }
        MouseArea { id: rowMouse; anchors.fill: parent; hoverEnabled: true; onPressed: settingRow.forceActiveFocus(Qt.MouseFocusReason) }
        Label {
            objectName: settingRow.objectName + "Title"
            x: 10 * app.scale
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, settingValue.x - x - 8 * app.scale)
            text: settingRow.title
            elide: Text.ElideRight
            color: desktop.foreground
            font.pixelSize: 13 * app.scale
        }
        // Fixed widths: the values stand in one line down the list, whatever the keys beside them.
        Item {
            id: settingValue
            x: parent.width - width - settingKeys.width - 10 * app.scale
            width: Math.round(184 * app.scale)
            height: parent.height
            Repeater {
                model: [-1, 1]
                delegate: Label {
                    id: stepLabel
                    required property int modelData
                    readonly property bool on: modelData < 0 ? settingRow.canStepBack : settingRow.canStepOn
                    objectName: settingRow.objectName + (modelData < 0 ? "Back" : "On")
                    x: modelData < 0 ? 0 : settingValue.width - width
                    width: Math.round(26 * app.scale); height: settingValue.height
                    horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                    text: settingRow.numeric ? (modelData < 0 ? "\u2212" : "+") : (modelData < 0 ? "\u2039" : "\u203a")
                    color: !on ? app.tint(desktop.muted, 0.45) : stepMouse.containsMouse ? desktop.accent : desktop.muted
                    font.pixelSize: 14 * app.scale
                    Accessible.role: Accessible.Button
                    Accessible.name: settingRow.title + (modelData < 0 ? ", back" : ", on")
                    Accessible.onPressAction: settingRow.stepBy(modelData)
                    MouseArea {
                        id: stepMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: stepLabel.on ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: { settingRow.forceActiveFocus(Qt.MouseFocusReason); settingRow.stepBy(stepLabel.modelData) }
                    }
                }
            }
            Label {
                objectName: settingRow.objectName + "Value"
                anchors.centerIn: parent
                width: parent.width - Math.round(56 * app.scale)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: settingRow.value
                color: desktop.accent
                font.pixelSize: 13 * app.scale
            }
        }
        Row {
            id: settingKeys
            objectName: settingRow.objectName + "Keys"
            x: parent.width - width - 10 * app.scale
            width: Math.round(96 * app.scale)
            height: parent.height
            layoutDirection: Qt.RightToLeft
            spacing: Math.round(4 * app.scale)
            Repeater {
                model: settingRow.keys.length ? settingRow.keys.split(" ").reverse() : []
                delegate: Shared.KeyCap { required property string modelData; theme: desktop; pixelSize: 11 * app.scale; key: modelData; y: Math.round((settingKeys.height - height) / 2) }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.rightMargin: app.notesDock
        spacing: 0
        Rectangle {
            objectName: "errorBanner"
            Layout.fillWidth: true
            implicitHeight: errorRow.implicitHeight + 20
            radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
            visible: bible.error.length > 0 && !bible.focusMode
            color: app.tint(desktop.error, 0.12)
            RowLayout {
                id: errorRow
                anchors.fill: parent
                anchors.margins: 10
                anchors.leftMargin: 24
                spacing: 16
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2 * app.scale
                    Label { objectName: "errorTitle"; text: app.errorTitle; textFormat: Text.PlainText; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 13 * app.scale; font.weight: Font.DemiBold }
                    Label { objectName: "errorMessage"; text: bible.error; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 13 * app.scale; Accessible.role: Accessible.AlertMessage }
                }
                QuietButton { objectName: "errorDismiss"; text: "Dismiss"; compact: true; focusTarget: readerSurface; keys: KeyNotation.format("Escape"); tip: "Dismiss · " + keys; onClicked: bible.clearError() }
            }
        }
        Item {
            id: workspace
            Layout.fillWidth: true
            Layout.fillHeight: true

            Item {
                id: readerSurface
                objectName: "readerSurface"
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                focus: true
                visible: bible.ready
                Keys.onPressed: function(event) {
                    if (app.charMode && app.readerBase) { event.accepted = app.charKey(event); return }
                    // Unbound reader keys also end a pending count. Text editors
                    // and modal content have their own focus trees.
                    if (app.readerKeys && event.key !== Qt.Key_Shift && event.key !== Qt.Key_Control && event.key !== Qt.Key_Alt) app.clearCount()
                }

                // Previous / next chapter, beside the text column, shown while
                // the pointer is near (the end of the chapter names both, with
                // their keys).
                Repeater {
                    model: [{ id: "previousChapter", glyph: "chevron-left", name: "chapterPreviousButton", delta: -1 },
                            { id: "nextChapter", glyph: "chevron-right", name: "chapterNextButton", delta: 1 }]
                    delegate: Item {
                        id: chapterNav
                        required property var modelData
                        readonly property bool before: modelData.delta < 0
                        objectName: modelData.name + "Zone"
                        z: 5
                        width: app.chapterNavReserve
                        height: Math.max(app.chapterNavSize * 3, 120 * app.controlScale)
                        readonly property real edge: readerSurface.width - width - app.chapterNavScrollbar
                        // Outside what stands beside the column: the outline, the margin notes.
                        readonly property real blockLeft: app.outlineShown ? Math.min(readerColumn.x, app.marginSpace.outline.x + app.marginDrift) : readerColumn.x
                        readonly property real blockRight: Math.max(readerColumn.x + readerColumn.width,
                            app.marginSpace.notes.visible ? app.marginSpace.notes.x + app.marginSpace.notes.width + app.marginDrift : 0)
                        x: before ? Math.max(0, Math.min(edge, blockLeft - width)) : Math.max(0, Math.min(edge, blockRight))
                        y: (readerSurface.height - app.floatingSafety - height) / 2 + app.chapterNavShift
                        // Gone at the Bible's first and last chapters.
                        visible: bible.ready && !!chapterButton.destination && !app.findPromptOpen
                        // Hidden until the pointer is here.
                        readonly property bool revealed: zone.containsMouse || chapterButton.hovered
                        onRevealedChanged: if (revealed) guard.restart()
                        Timer { id: guard; interval: 300 }
                        MouseArea {
                            id: zone
                            anchors.fill: parent
                            acceptedButtons: Qt.NoButton
                            hoverEnabled: true
                            onWheel: function(wheel) { wheel.accepted = false }
                        }
                        FloatingButton {
                            id: chapterButton
                            objectName: chapterNav.modelData.name
                            glyph: chapterNav.modelData.glyph
                            persistent: true
                            focusPolicy: Qt.NoFocus
                            x: chapterNav.before ? app.chapterNavEdge : chapterNav.width - width - app.chapterNavEdge
                            anchors.verticalCenter: parent.verticalCenter
                            width: app.chapterNavSize
                            height: app.chapterNavSize
                            available: chapterNav.revealed && !bible.busy && !app.modalOpen
                            opacity: chapterNav.revealed ? 1 : 0
                            // The destination passage and its key.
                            readonly property var destination: chapterNav.before ? app.chapterNeighbors.previous : app.chapterNeighbors.next
                            label: destination ? destination.title : ""
                            keys: app.keyText(chapterNav.modelData.id)
                            onClicked: { app.chapterStep(chapterNav.modelData.delta); app.readerFocus() }
                            MouseArea {
                                anchors.fill: parent
                                z: 10
                                visible: guard.running
                                acceptedButtons: Qt.AllButtons
                            }
                        }
                    }
                }
                Flickable {
                    id: reading
                    objectName: "reading"
                    anchors.fill: parent
                    anchors.bottomMargin: app.textPopoverReserve
                    clip: true
                    contentWidth: width
                    contentHeight: readerColumn.height
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    onWidthChanged: {
                        // A dock change glides (glideFromDock); any other resize jumps.
                        if (isNaN(app.dockSlideFrom)) app.settleMargins()
                        else Qt.callLater(app.endDockGlide)
                        if (app.hasSelection) Qt.callLater(app.keepSelectionInView)
                    }
                    onContentYChanged: {
                        positionSaveTimer.restart(); app.queueFollow(); restTimer.restart()
                        if (app.columnsActive) app.updateReadingLine()
                        if (app.bookWindow && !(Math.abs(contentY - app.extendedAt) < height / 4)) Qt.callLater(app.extendBook)
                    }
                    onMovementStarted: readerSlide.stop()
                    // The wheel and the touchpad scroll it here, rather than as a Flickable does.
                    KineticScroll {
                        id: readerScroll
                        objectName: "readerScroll"
                        notch: 3 * app.readerLineHeight
                        animated: !app.reduceMotion
                        moreBefore: !!app.bookWindow && app.bookWindow.first > app.bookWindow.low
                        moreAfter: !!app.bookWindow && app.bookWindow.last < app.bookWindow.high
                        onStarted: readerSlide.stop()
                    }
                    // ctrl + wheel and a pinch change the Text size, as ctrl = and ctrl - do.
                    WheelHandler {
                        objectName: "readerZoomWheel"
                        acceptedModifiers: Qt.ControlModifier
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(event) {
                            app.zoomSteps += event.angleDelta.y / 120
                            const steps = app.zoomSteps > 0 ? Math.floor(app.zoomSteps) : Math.ceil(app.zoomSteps)
                            if (!steps) return
                            app.zoomSteps -= steps
                            for (let i = 0; i < Math.abs(steps); ++i) app.runCommand(steps > 0 ? "larger" : "smaller")
                        }
                    }
                    PinchHandler {
                        objectName: "readerPinch"
                        target: null
                        property real startScale: 1
                        property int startSize: 18
                        onActiveChanged: if (active) { startScale = activeScale; startSize = app.readerSize }
                        onActiveScaleChanged: if (active) app.setTextSize(Math.max(8, Math.min(40, Math.round(startSize * activeScale / startScale))))
                    }
                    ScrollBar.vertical: OverlayScrollbar {
                        id: readerScrollbar
                        objectName: "readerScrollbar"
                        parent: readerSurface
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.topMargin: 12 * app.readerScale
                        anchors.bottomMargin: app.floatingSafety + 12 * app.readerScale
                        visible: !app.focusLayout && size < 1 && !app.wholeBible
                        enabled: visible
                    }
                    // The whole Bible's: where the view is in all of it, by
                    // its verses (the text loaded is a few chapters of it);
                    // dragged, or its track clicked, the reader goes there.
                    OverlayScrollbar {
                        id: bibleScrollbar
                        objectName: "bibleScrollbar"
                        parent: readerSurface
                        orientation: Qt.Vertical
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.topMargin: 12 * app.readerScale
                        anchors.bottomMargin: app.floatingSafety + 12 * app.readerScale
                        visible: app.wholeBible && !app.focusLayout
                        enabled: visible
                        size: minimumSize
                        onPositionChanged: if (pressed) app.biblePlaceDragged()
                        onPressedChanged: if (!pressed) app.biblePlaceChosen()
                    }

                    // Right click on the reader's empty places (gutters, headings,
                    // the chapter title, below the text, through the outline): the
                    // passage menu at the pointer, for the current selection (else
                    // the cursor verse). Under the text, whose rows take their own.
                    MouseArea {
                        objectName: "readerBackgroundMenu"
                        width: reading.width
                        height: Math.max(reading.contentHeight, reading.height)
                        acceptedButtons: Qt.RightButton
                        onClicked: function(mouse) {
                            const p = mapToItem(null, mouse.x, mouse.y)
                            app.openPassageMenuAt(p.x, p.y)
                        }
                    }
                    Column {
                        id: readerColumn
                        objectName: "readerColumn"
                        // Centered, but clear of the chapter buttons and the footer's stacked columns;
                        // margin notes may shift it left (app.marginSpace).
                        width: app.readerColumnWidth
                        x: app.columnTargetX + app.marginSlideOffset
                        transform: Translate { y: app.columnHold }
                        onHeightChanged: {
                            app.scheduleMargins()
                            if (app.columnsActive) Qt.callLater(app.updateReadingLine)
                            if (app.selectionBarWanted) Qt.callLater(app.placeSelectionBar)
                            if (app.bookWindow) Qt.callLater(app.extendBook)
                        }
                        onWidthChanged: { app.scheduleMargins(); if (app.selectionBarWanted) Qt.callLater(app.placeSelectionBar) }
                        topPadding: 48 * app.readerScale
                        bottomPadding: app.floatingSafety + 3 * app.readerLineHeight
                        spacing: 0

                        // The chapters a selection reaches into, above and below this one.
                        Repeater {
                            id: contextBeforeRepeater
                            model: contextBeforeModel
                            delegate: ContextChapter {
                                required property string key
                                readonly property var entry: app.contextData[key] || ({})
                                objectName: "contextChapter:" + title
                                width: readerColumn.width
                                book: entry.book || 0; chapterNumber: entry.chapter || 0; title: entry.title || ""
                                rows: entry.rows || []; first: entry.first || 0; last: entry.last || 0
                                parked: !!entry.parked; parkedHeight: entry.height || 0
                                before: true
                            }
                        }
                        ChapterHeader {
                            id: chapterTitle
                            objectName: "chapterTitle"
                            transform: Translate { y: app.titleHold }
                            opacity: app.focusDimmedOpacity
                            width: parent.width
                            book: bible.book; chapterNumber: bible.chapter; title: bible.passage
                            // A link: a click opens the Passage palette at this book's chapter list.
                            link: bible.ready
                            tip: bible.focusMode ? "" : "Choose another chapter · " + app.menuKey("chapterList")
                            onActivated: app.openChapterList()
                        }
                        // The Verse layout: the chapter read's view (a VerseView of the
                        // chapter views, see showChapterRead).
                        Item {
                            id: verseHost
                            objectName: "verseHost"
                            property VerseView item: null
                            visible: !app.continuousReader
                            width: parent.width
                            height: item ? item.height : 0
                        }
                        // Paragraph and Block: the chapter read's view (a BlockReader of
                        // the chapter views, see showChapterRead).
                        Item {
                            id: blockLoader
                            objectName: "blockLoader"
                            property BlockReader item: null
                            visible: app.continuousReader
                            x: app.verseGutter
                            width: parent.width - x - 9
                            height: item ? item.height : 0
                        }
                        // The ribbon: a small accent bookmark in the gutter, on the
                        // first line of its verse; a click returns to its place (r).
                        Canvas {
                            id: ribbonTab
                            objectName: "ribbonTab"
                            // Where its verse's first line is (-1: not laid out now): measured
                            // once the text is laid out, and again as its layout changes.
                            property real at: -1
                            readonly property var placeKey: [app.ribbonHere, bible.ribbon.start, bible.ribbon.chapter, bible.ribbon.book,
                                readerColumn.height, blockLoader.height, app.rowsFirst, app.rowsEnd, app.readerScale, bible.lineHeight, bible.readingMode]
                            onPlaceKeyChanged: ribbonPlace.restart()
                            Timer { id: ribbonPlace; interval: 0; onTriggered: ribbonTab.place() }
                            Connections {
                                target: blockLoader.item
                                function onBuilt() { ribbonPlace.restart() }
                                function onLayoutRefreshed() { ribbonPlace.restart() }
                            }
                            Connections { target: bible; function onVersesChanged() { ribbonPlace.restart() } }
                            function place() {
                                if (!app.ribbonHere || !bible.verses.length) { at = -1; return }
                                const block = blockLoader.item as BlockReader
                                if (block && block.building) return
                                const extent = app.measureVerse(bible.ribbon.start || bible.verses[0].number)
                                at = extent ? extent.top : -1
                            }
                            visible: app.ribbonHere && at >= 0
                            // Placing it (shift R) lifts it away and drops it
                            // back in with a little settle (ribbonDrop).
                            property real drop: 0
                            opacity: app.focusDimmedOpacity * Math.max(0, Math.min(1, 1 + drop / (height + 2)))
                            width: Math.round(8 * app.readerScale)
                            height: Math.round(1.15 * app.readerSize * app.readerScale)
                            // (The column is a positioner: the ribbon is beside it, in its parent, at its verse.)
                            parent: readerColumn.parent
                            x: readerColumn.x + Math.round(4 * app.readerScale)
                            y: readerColumn.y + app.columnHold + at + Math.max(0, (app.readerLineHeight - height) / 2) + drop
                            z: 3
                            readonly property color fill: desktop.accent
                            onFillChanged: requestPaint()
                            onWidthChanged: requestPaint()
                            onHeightChanged: requestPaint()
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.fillStyle = fill
                                ctx.beginPath()
                                ctx.moveTo(0, 0); ctx.lineTo(width, 0); ctx.lineTo(width, height)
                                ctx.lineTo(width / 2, height - width / 2); ctx.lineTo(0, height)
                                ctx.closePath()
                                ctx.fill()
                            }
                            MouseArea {
                                id: ribbonTabMouse
                                objectName: "ribbonTabMouse"
                                anchors.fill: parent
                                anchors.margins: -6 * app.readerScale
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: function(mouse) {
                                    if (mouse.button === Qt.RightButton) {
                                        const p = ribbonTabMouse.mapToItem(null, mouse.x, mouse.y)
                                        app.openRibbonMenu(p.x, p.y, true)
                                    } else app.runCommand("ribbon")
                                }
                            }
                            AppToolTip {
                                theme: desktop
                                uiScale: app.scale
                                visible: ribbonTabMouse.containsMouse
                                text: "Ribbon · " + (bible.ribbon.reference || "") + " · " + app.keyText("ribbon")
                            }
                        }
                        Label {
                            visible: bible.verses.length === 0 && !bible.busy
                            text: "This chapter has no text. Open another passage or add this version again."
                            color: desktop.muted
                            width: parent.width
                            wrapMode: Text.Wrap
                            padding: 24
                        }
                        Repeater {
                            id: contextAfterRepeater
                            model: contextAfterModel
                            delegate: ContextChapter {
                                required property string key
                                readonly property var entry: app.contextData[key] || ({})
                                objectName: "contextChapter:" + title
                                width: readerColumn.width
                                book: entry.book || 0; chapterNumber: entry.chapter || 0; title: entry.title || ""
                                rows: entry.rows || []; first: entry.first || 0; last: entry.last || 0
                                parked: !!entry.parked; parkedHeight: entry.height || 0
                                before: false
                            }
                        }
                        // Where the chapter ends: the chapters before and after
                        // it, each with its key (the whole book or Bible reads on).
                        Item {
                            id: chapterEnd
                            objectName: "chapterEnd"
                            visible: bible.ready && bible.verses.length > 0 && bible.readingSpan === "chapter" && !app.focusLayout
                                && (!!app.chapterNeighbors.previous || !!app.chapterNeighbors.next)
                            x: app.verseGutter
                            width: readerColumn.width - x - 9
                            height: visible ? Math.round(app.readerBodySize * 3.2) : 0
                            Rectangle {
                                y: Math.round(app.readerBodySize * 1.2)
                                width: parent.width
                                height: 1
                                color: desktop.border
                            }
                            Repeater {
                                model: [{ id: "previousChapter", name: "chapterEndPrevious", delta: -1 }, { id: "nextChapter", name: "chapterEndNext", delta: 1 }]
                                delegate: Item {
                                    id: endLink
                                    required property var modelData
                                    readonly property bool before: modelData.delta < 0
                                    readonly property var destination: before ? app.chapterNeighbors.previous : app.chapterNeighbors.next
                                    objectName: modelData.name
                                    visible: !!destination
                                    width: endRow.width
                                    height: endRow.height
                                    x: before ? 0 : chapterEnd.width - width
                                    y: Math.round(app.readerBodySize * 1.9)
                                    Row {
                                        id: endRow
                                        spacing: Math.round(8 * app.scale)
                                        layoutDirection: endLink.before ? Qt.LeftToRight : Qt.RightToLeft
                                        Shared.KeyCap { theme: desktop; pixelSize: 12 * app.scale; key: KeyNotation.format(app.actionKeys(endLink.modelData.id)[0] || "") }
                                        Text {
                                            text: endLink.destination ? endLink.destination.title : ""
                                            textFormat: Text.PlainText
                                            color: endMouse.containsMouse ? desktop.accent : endLink.before ? desktop.muted : desktop.foreground
                                            font.family: desktop.fontFamily
                                            font.pixelSize: 13 * app.scale
                                        }
                                    }
                                    Accessible.role: Accessible.Button
                                    Accessible.name: (before ? "Previous chapter, " : "Next chapter, ") + (destination ? destination.title : "")
                                    Accessible.onPressAction: app.chapterStep(modelData.delta)
                                    MouseArea {
                                        id: endMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        enabled: !bible.busy
                                        onClicked: { app.chapterStep(endLink.modelData.delta); app.readerFocus() }
                                    }
                                }
                            }
                        }
                    }
                    // Margin notes scroll with the text, beside their passages.
                    Item {
                        id: marginLayer
                        objectName: "marginLayer"
                        transform: Translate { y: app.columnHold }
                        x: app.marginDrift
                        width: reading.width
                        height: readerColumn.height
                        visible: app.marginSpace.notes.visible
                        opacity: app.marginNotesLevel * app.marginFocusLevel
                        Repeater {
                            id: marginRepeater
                            model: app.marginNoteEntries
                            onCountChanged: app.scheduleMargins()
                            delegate: Item {
                                id: marginNote
                                required property var modelData
                                required property int index
                                readonly property var place: app.marginPlacement(modelData.key)
                                readonly property int naturalLines: measure.lineCount
                                onNaturalLinesChanged: app.scheduleMargins()
                                objectName: "marginNote:" + modelData.reference
                                visible: !!place && !place.hidden
                                x: app.marginSpace.notes.x
                                y: place ? place.y : 0
                                width: app.marginSpace.notes.width
                                height: place ? place.height : 0
                                Accessible.role: Accessible.Button
                                Accessible.name: "Note on " + modelData.reference + ": " + modelData.note
                                Accessible.onPressAction: app.openMarginNote(modelData)
                                Text {
                                    id: measure
                                    visible: false
                                    width: parent.width
                                    text: noteText.text
                                    textFormat: Text.StyledText
                                    wrapMode: Text.Wrap
                                    font: noteText.font
                                    lineHeightMode: Text.FixedHeight
                                    lineHeight: app.marginNoteLineHeight
                                }
                                MouseArea {
                                    id: marginNoteMouse
                                    objectName: "marginNoteMouse:" + marginNote.modelData.reference
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    // Right click: the same menu as a note marker (Open, Move here, Delete note, Copy, Desk).
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: function(mouse) {
                                        if (mouse.button === Qt.RightButton) {
                                            const p = mapToItem(null, mouse.x, mouse.y)
                                            app.openMarginNoteMenu(marginNote.modelData, p.x, p.y)
                                        } else app.openMarginNote(marginNote.modelData)
                                    }
                                }
                                Text {
                                    id: noteText
                                    objectName: "marginNoteText:" + marginNote.modelData.reference
                                    width: parent.width
                                    text: app.marginNoteHtml(marginNote.modelData.note)
                                    textFormat: Text.StyledText
                                    wrapMode: Text.Wrap
                                    maximumLineCount: marginNote.place ? marginNote.place.lines : 1
                                    elide: Text.ElideRight
                                    lineHeightMode: Text.FixedHeight
                                    lineHeight: app.marginNoteLineHeight
                                    font.family: desktop.fontFamily
                                    font.italic: true
                                    font.pixelSize: app.marginNotePixelSize
                                    color: desktop.foreground
                                    linkColor: desktop.accent
                                    onLinkActivated: function(link) { app.followMarginLink(link) }
                                }
                                AppToolTip {
                                    theme: desktop
                                    uiScale: app.scale
                                    visible: marginNoteMouse.containsMouse && !noteText.hoveredLink
                                    text: "Open the note on " + marginNote.modelData.reference
                                }
                                // "{" before the note, "}" after the passage text, and an
                                // arrow between their tips (HandDrawn.js, seeded per note).
                                // The column's text never runs under it: gliding into place
                                // beside margins that wait there, the column uncovers it.
                                Item {
                                    id: connectorClip
                                    readonly property real cover: Math.min(app.marginCover, connector.width)
                                    clip: cover > 0
                                    x: connector.spanLeft - marginNote.x + cover
                                    y: connector.spanTop - marginNote.y
                                    width: connector.width - cover
                                    height: connector.height
                                    Canvas {
                                        id: connector
                                        objectName: "marginConnector:" + marginNote.modelData.reference
                                        readonly property real k: app.readerScale
                                        readonly property real spanLeft: app.marginTextRight + 3 * k
                                        readonly property real spanRight: marginNote.x - 5 * k
                                        readonly property real spanTop: marginNote.place ? Math.min(marginNote.place.y, marginNote.place.passageTop) - 4 * k : 0
                                        readonly property real spanBottom: marginNote.place ? Math.max(marginNote.place.y + marginNote.place.height, marginNote.place.passageBottom) + 4 * k : 0
                                        property color ink: desktop.accent
                                        // Scene geometry for tests: tips in marginLayer coordinates.
                                        property var geometry: null
                                        x: -connectorClip.cover
                                        width: Math.max(1, spanRight - spanLeft)
                                        height: Math.max(1, spanBottom - spanTop)
                                        readonly property var paintKey: [marginNote.place, width, height, spanLeft, spanTop, bible.versionId]
                                        onPaintKeyChanged: requestPaint()
                                        onInkChanged: requestPaint()
                                        onPaint: {
                                            const ctx = getContext("2d")
                                            ctx.reset()
                                            const place = marginNote.place
                                            if (!place) return
                                            const s = HandDrawn.seed("marginNote", bible.versionId, marginNote.modelData.key)
                                            const brace = app.marginBraceWidth
                                            const noteMid = (place.y + place.y + place.height) / 2 + place.tips.note - spanTop
                                            const passageMid = (place.passageTop + place.passageBottom) / 2 + place.tips.passage - spanTop
                                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.85)
                                            const close = HandDrawn.wavyBrace(ctx, 0, place.passageTop - spanTop, place.passageBottom - spanTop, passageMid,
                                                brace, 1, HandDrawn.seed(s, "passage"), k)
                                            const open = HandDrawn.wavyBrace(ctx, width - brace, place.y - spanTop, place.y + place.height - spanTop, noteMid,
                                                brace, -1, HandDrawn.seed(s, "note"), k)
                                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.7)
                                            HandDrawn.wavyArrow(ctx, open.tip.x - 2 * k, open.tip.y, close.tip.x + 2.5 * k, close.tip.y,
                                                HandDrawn.seed(s, "arrow"), k)
                                            geometry = { noteTip: { x: open.tip.x + spanLeft, y: open.tip.y + spanTop }, passageTip: { x: close.tip.x + spanLeft, y: close.tip.y + spanTop },
                                                arrowEnd: { x: close.tip.x + 2.5 * k + spanLeft, y: close.tip.y + spanTop } }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                // The versions read beside, each in a column to the right of the
                // one read, over the reader (which scrolls under them: the
                // wheel and the touchpad reach it through them).
                Repeater {
                    id: columnRepeater
                    model: columnModel
                    delegate: ReaderColumn {
                        required property int index
                        required property string version
                        objectName: "besideColumn:" + index
                        controller: app; theme: desktop; primary: app.tagBackend
                        versionId: version
                        readonly property real textLeft: app.columnsX + app.verseGutter + (index + 1) * (app.columnTextWidth + app.columnGutter)
                        x: textLeft - app.columnGutter / 2
                        width: index === app.columnsShown.length - 1 ? reading.width - x : app.columnTextWidth + app.columnGutter
                        height: reading.height
                        textX: app.columnGutter / 2
                        textWidth: app.columnTextWidth
                        line: app.readingLine
                        differs: app.besideDiffers[versionId] || []
                    }
                }
                // The version read, named over its own column as the ones beside are.
                Rectangle {
                    objectName: "columnLabelStrip"
                    visible: app.columnsActive
                    x: reading.x
                    y: reading.y
                    width: columnRepeater.count && columnRepeater.itemAt(0) ? columnRepeater.itemAt(0).x - x : reading.width
                    height: app.columnLabelHeight
                    color: desktop.background
                    opacity: app.focusDimmedOpacity
                    Text {
                        objectName: "columnLabel"
                        x: app.columnsX + app.verseGutter - parent.x
                        anchors.verticalCenter: parent.verticalCenter
                        text: bible.versionAbbreviation + " · reading"
                        textFormat: Text.PlainText
                        color: desktop.accent
                        font.family: desktop.fontFamily
                        font.pixelSize: 11 * app.scale
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 0.8 * app.scale
                    }
                }
                DifferMarks {
                    objectName: "differMarks"
                    body: app.primaryDifferRanges.length ? app.primaryDifferRanges[0].body : null
                    ranges: app.primaryDifferRanges.map(function(range) { return [range.start, range.end] })
                    ink: desktop.accent
                    uiScale: app.readerScale
                    tinted: app.cursorStyle === "underline"
                }
                // The mouse selection's bar, scrolling with the text above the
                // selection's first line (below it at the top). Its actions are
                // buttons the bar's full height, edge to edge. Over the versions
                // beside, which are over the reader: a column's text would show
                // through a bar in the reader's own content.
                Item {
                    objectName: "selectionBarViewport"
                    anchors.fill: reading
                    clip: true
                    Rectangle {
                        id: selectionBar
                        objectName: "selectionBar"
                        visible: app.selectionBarShown
                        readonly property real gap: 6 * app.readerScale
                        width: selectionBarHints.implicitWidth + 2 * border.width
                        height: selectionBarHints.implicitHeight + 2 * border.width
                        // Within the text it acts on, where it fits: left of the versions beside.
                        x: Math.max(0, Math.min((app.columnsActive ? app.columnsX + app.verseGutter + app.columnTextWidth + app.columnGutter / 2 : reading.width) - width, app.selectionBarX))
                        y: (app.selectionBarY - height - gap < reading.contentY + app.topSafety ? app.selectionBarY + app.readerLineHeight + gap : app.selectionBarY - height - gap) - reading.contentY
                        color: desktop.background
                        border.color: desktop.border
                        border.width: 1
                        radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
                        HintRow {
                            id: selectionBarHints
                            objectName: "selectionBarHints"
                            x: parent.border.width; y: parent.border.width
                            theme: desktop
                            // Only while shown: hidden, it would remake its buttons on every verse step.
                            parts: app.selectionBarShown ? app.selectionBarParts() : []
                            pixelSize: 12 * app.scale
                            partHeight: 30 * app.scale
                            partPadding: 10 * app.scale
                        }
                    }
                }
                ChapterOutline {
                    id: chapterOutline
                    objectName: "chapterOutline"
                    visible: app.outlineShown
                    x: app.marginSpace.outline.x + app.marginDrift - (1 - app.outlineLevel) * 24 * app.readerScale
                    opacity: app.marginFocusLevel * app.outlineLevel
                    y: 48 * app.readerScale
                    width: app.marginSpace.outline.width
                    height: Math.max(0, reading.height - app.floatingSafety - y - 12 * app.readerScale)
                    headings: app.outlineHeadings
                    title: app.bookName(app.bookWindow ? app.outlineBook : bible.book)
                    chapters: app.bookWindow ? 0 : bible.chapterCount
                    chapter: bible.chapter
                    chapterTip: "Open this chapter"
                    onChapterActivated: function(number) { if (number !== bible.chapter) app.openChapter(bible.book, number) }
                    page: app.bookWindow ? (app.bookOrder[app.outlineBook] || 0) + 1 : 0
                    current: app.outlineCurrent
                    theme: desktop
                    uiScale: app.readerScale
                    slideMs: 2 * app.slideMs
                    onActivated: function(entry) { app.outlineJump(entry) }
                    onActivatedTop: app.outlineTop()
                    scrollKey: app.scrollKey
                    onLeave: app.readerFocus()
                    onBoundary: sounds.play("boundary")
                    onStepHeading: function(direction) { app.runCommand(direction > 0 ? "nextHeading" : "previousHeading") }
                    titleTip: app.bookWindow ? "Jump to the book's first chapter" : "Jump to the chapter top · " + app.menuKey("previousHeading")
                    entryTip: "Jump to this section · " + app.menuKey("previousHeading") + " " + app.menuKey("nextHeading")
                }
                // A continuous fade keeps floating controls legible without a
                // footer surface, divider, or shortening the reading viewport.
                Rectangle {
                    id: readingBottomFade
                    objectName: "readingBottomFade"
                    // In focus mode only while the footer is revealed.
                    readonly property bool shown: !bible.focusMode || !app.footerQuiet
                    visible: opacity > 0
                    opacity: shown ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: app.fadeMs } }
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: Math.max(72 * app.systemScale, app.footerHeight + 2 * app.footerMargin) + 24 * app.scale
                    // Fully opaque from just above the footer's top row, so reader
                    // text never shows through the footer controls.
                    readonly property real opaqueFrom: Math.min(0.6, Math.max(0.05,
                        (height - app.footerHeight - app.footerMargin - 8 * app.controlScale) / Math.max(1, height)))
                    gradient: Gradient {
                        GradientStop { position: 0; color: app.tint(desktop.background, 0) }
                        GradientStop { position: readingBottomFade.opaqueFrom; color: desktop.background }
                        GradientStop { position: 1; color: desktop.background }
                    }
                }
                // While a side panel has the keyboard the text recedes to 90%,
                // as the panel does while the text has it (SidePanel): a veil
                // of the background rather than the surface's own opacity,
                // which would let the text show through the bottom fade.
                Rectangle {
                    objectName: "readerDim"
                    anchors.fill: parent
                    z: 6 // Over the chapter arrows.
                    color: desktop.background
                    opacity: app.marginOpen && app.marginKeys ? 0.1 : 0
                    visible: opacity > 0
                    Behavior on opacity { NumberAnimation { duration: app.fadeMs } }
                }
            }

            OverlayScrollView {
                id: setupScroll
                objectName: "setupScroll"
                anchors.fill: parent
                visible: !bible.ready && !bible.busy
                // The setup screen starts on Add version (unless a dialog has the keyboard).
                onVisibleChanged: if (visible) Qt.callLater(app.focusSetup)
                Component.onCompleted: if (visible) Qt.callLater(app.focusSetup)
                contentWidth: availableWidth
                contentHeight: setupContent.implicitHeight + 64
                clip: true
            ColumnLayout {
                id: setupContent
                x: (setupScroll.availableWidth - width) / 2
                y: Math.max(32, (setupScroll.availableHeight - implicitHeight) / 2)
                width: Math.min(470 * app.scale, setupScroll.availableWidth - 80)
                spacing: 20
                Label { objectName: "setupTitle"; text: desktop.appName; font.pixelSize: 20 * app.scale; font.weight: Font.Medium; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true }
                Label {
                    objectName: "setupDescription"
                    text: (setupVersions.count ? "Choose a version to begin." : "Add a version to begin.")
                        + "\nRead offline, highlight and tag passages, and keep your notes alongside the text."
                    color: desktop.muted
                    font.pixelSize: 13 * app.scale
                    wrapMode: Text.Wrap
                    lineHeight: 1.4
                    Layout.fillWidth: true
                }
                // The versions to begin with, each a key or a click away
                // (↑ ↓ choose, enter installs); the whole catalog is a step further.
                ListView {
                    id: setupVersions
                    objectName: "setupVersions"
                    visible: count > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: contentHeight
                    interactive: false
                    activeFocusOnTab: true
                    // One box, a hairline between its rows.
                    Rectangle {
                        anchors.fill: parent
                        z: 2
                        color: "transparent"
                        border.color: desktop.border
                        radius: Math.min(desktop.cornerRadius, 8 * app.scale)
                    }
                    model: Array.from(catalog.entries).filter(function(entry) { return entry.suggested > 0 })
                        .sort(function(a, b) { return a.suggested - b.suggested })
                    onCountChanged: currentIndex = count ? Math.max(0, Math.min(currentIndex, count - 1)) : -1
                    function install(entry) {
                        if (!entry || bible.busy || catalog.busy) { app.rejected(); return }
                        app.installVersion(entry.id)
                    }
                    function step(delta) {
                        const next = currentIndex + delta
                        if (next < 0) { sounds.play("boundary"); return }
                        if (next >= count) { setupImport.forceActiveFocus(); return }
                        currentIndex = next
                    }
                    Keys.onPressed: function(event) {
                        if ((event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier) return
                        if (event.key === Qt.Key_Down || event.key === Qt.Key_J) step(1)
                        else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) step(-1)
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) install(model[currentIndex])
                        else return
                        event.accepted = true
                    }
                    Accessible.role: Accessible.List
                    Accessible.name: "Versions to begin with"
                    delegate: ItemDelegate {
                        id: setupVersion
                        required property var modelData
                        required property int index
                        objectName: "setupVersion:" + modelData.id
                        readonly property bool downloading: catalog.busy && app.downloadId === modelData.id
                        width: setupVersions.width
                        padding: 10 * app.scale
                        leftPadding: 14 * app.scale; rightPadding: 14 * app.scale
                        focusPolicy: Qt.NoFocus
                        highlighted: setupVersions.activeFocus && ListView.isCurrentItem
                        onClicked: { setupVersions.currentIndex = index; setupVersions.forceActiveFocus(); setupVersions.install(modelData) }
                        Accessible.name: "Install " + modelData.name
                        // One line a version: its abbreviation, its name, and in a few words what it is.
                        contentItem: RowLayout {
                            spacing: 10 * app.scale
                            Label {
                                text: setupVersion.modelData.abbreviation; textFormat: Text.PlainText
                                color: setupVersion.highlighted ? desktop.accent : desktop.foreground
                                font.pixelSize: 13 * app.scale; font.weight: Font.Medium
                                Layout.preferredWidth: Math.round(46 * app.scale)
                            }
                            Label { text: setupVersion.modelData.name; textFormat: Text.PlainText; color: desktop.foreground; font.pixelSize: 14 * app.scale }
                            Label {
                                text: setupVersion.modelData.blurb ? "· " + setupVersion.modelData.blurb : ""; textFormat: Text.PlainText
                                color: desktop.muted; font.pixelSize: 12 * app.scale; elide: Text.ElideRight; Layout.fillWidth: true
                            }
                            // (What enter does here, as a keycap on the row it acts on; a download's progress.)
                            Label {
                                objectName: "setupVersionState:" + setupVersion.modelData.id
                                text: !setupVersion.downloading ? "Install" : catalog.progress > 0 ? Math.round(catalog.progress * 100) + "%" : "Downloading…"
                                visible: setupVersion.downloading
                                color: desktop.accent; font.pixelSize: 12 * app.scale
                            }
                            KeyCap {
                                visible: setupVersion.highlighted && !setupVersion.downloading
                                theme: desktop; key: KeyNotation.format("Return"); pixelSize: 11 * app.scale
                            }
                        }
                        background: Rectangle {
                            color: setupVersion.highlighted ? app.tint(desktop.accent, 0.11) : setupVersion.hovered ? app.tint(desktop.foreground, 0.04) : "transparent"
                            Rectangle { visible: setupVersion.index > 0; width: parent.width; height: 1; color: desktop.border }
                        }
                    }
                }
                // A download from this screen: what went wrong, and Cancel or Retry (as in Add version).
                ColumnLayout {
                    objectName: "setupDownload"
                    visible: !importGuide.visible && app.downloadId.length > 0 && (catalog.busy || setupDownloadError.text.length > 0)
                    Layout.fillWidth: true
                    spacing: 8 * app.scale
                    Label {
                        id: setupDownloadError
                        objectName: "setupDownloadError"
                        text: catalog.error || app.downloadMessage
                        visible: text.length > 0
                        textFormat: Text.PlainText; color: desktop.error; font.pixelSize: 13 * app.scale
                        horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; Layout.fillWidth: true
                        Accessible.role: Accessible.AlertMessage
                    }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        QuietButton { objectName: "setupDownloadCancel"; text: "Cancel"; compact: true; focusTarget: setupVersions; onClicked: app.cancelDownload() }
                        QuietButton {
                            objectName: "setupDownloadRetry"; text: "Retry"; compact: true; focusTarget: setupVersions
                            visible: !catalog.busy; enabled: !bible.busy
                            onClicked: { if (app.pendingDownload.toString().length) app.importDownloaded(); else app.installVersion(app.downloadId) }
                        }
                    }
                }
                RowLayout {
                    Layout.topMargin: 6
                    spacing: 8 * app.scale
                    QuietButton {
                        id: setupImport; objectName: "setupImport"
                        text: setupVersions.count ? "Browse all versions" : "Add version"
                        emphasized: !setupVersions.count
                        onClicked: app.runCommand("import")
                        Keys.onUpPressed: function(event) { if (setupVersions.count) setupVersions.forceActiveFocus(); else event.accepted = false }
                    }
                    QuietButton {
                        objectName: "setupImportFile"
                        text: "Import from a file…"
                        visible: setupVersions.count > 0
                        enabled: !bible.busy && !catalog.busy
                        tip: "Import a version from a file on this computer"
                        onClicked: { if (app.flushNote()) importDialog.open() }
                    }
                }
                HintRow {
                    objectName: "setupHints"
                    visible: setupVersions.activeFocus
                    theme: desktop
                    pixelSize: 11 * app.scale
                    Layout.fillWidth: true
                    parts: [["Return", "install", function() { setupVersions.install(setupVersions.model[setupVersions.currentIndex]) }, !bible.busy && !catalog.busy]]
                }
                Label { objectName: "setupPrivacy"; text: "All your Bible versions, highlights, tags, and notes stay on this device."; color: desktop.muted; font.pixelSize: 12 * app.scale; wrapMode: Text.Wrap; Layout.fillWidth: true }
                QuietButton { objectName: "setupAbout"; text: "About & Attribution"; compact: true; onClicked: aboutDialog.open() }
            }
            }

        }
    }

    Drawer {
        id: notesDrawer
        objectName: "notesDrawer"
        property bool focusEditor: false
        width: app.notesWidth
        height: app.height
        edge: Qt.RightEdge
        // Beside the text, never over it: the reader stays clickable, and its
        // keys work whenever the keyboard is outside Notes (marginKeys).
        modal: false
        dim: false
        // Qt hands the keyboard back to a popup that wants focus as another
        // closes: Notes wants it only while it has it.
        focus: app.marginKeys
        interactive: false
        padding: 0
        // Auto-close cannot veto a failed save. All dismissals use closeNotes().
        closePolicy: Popup.NoAutoClose
        // Slide plus a short fade. A closing drawer no longer counts as open
        // (`shown`), so reader keys and a reopen work during its exit animation.
        property bool closing: false
        readonly property bool shown: visible && !closing
        // Enter: the full slide and a fade, ease-out; exit, subtler: a short
        // slide and a quicker fade, ease-in (app.panelEnterMs / panelExitMs).
        enter: Transition {
            NumberAnimation { property: "position"; to: 1; duration: app.panelEnterMs; easing.type: Easing.OutCubic }
            NumberAnimation { property: "opacity"; to: 1; duration: app.panelEnterMs; easing.type: Easing.OutQuad }
        }
        exit: Transition {
            NumberAnimation { property: "position"; to: app.panelExitPosition; duration: app.panelExitMs; easing.type: Easing.InCubic }
            NumberAnimation { property: "opacity"; to: 0; duration: app.panelExitMs; easing.type: Easing.InQuad }
        }
        // While closing, a drawer must not keep its Escape grab: the next Escape
        // belongs to the reader (or range editor) immediately.
        onAboutToShow: { const reopening = visible; closing = false; if (reopening) focusContent() }
        // Its note's saves since opening are one undo step; the next session
        // starts another. A mark's note written in place is done.
        onAboutToHide: { closing = true; bible.closeUndoGroup(); if (app.markEditKey.length) app.finishMarkNote(false); app.restorePanelFocus() }
        // Keyboard focus is available as soon as the drawer starts fading in.
        // Opened only to show a note (focusEditor false), it leaves the
        // keyboard where it is.
        function focusContent() {
            if (app.modalOpen || !focusEditor) return
            if (app.marginMode === "desk") app.focusDesk()
            else if (app.marginMode === "marks") app.focusSavedList()
            else if (app.marginMode === "related") tagsUi.focusResults()
            else if (app.marginMode === "commentary") commentaryUi.focusList()
            else if (app.hasSelection) app.focusNoteEnd()
            else notesPanel.forceActiveFocus()
        }
        onVisibleChanged: if (visible && !closing) focusContent()
        background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.background; border.color: desktop.border }
        onClosed: { closing = false; position = 0; app.marginKeys = false; app.editingPanelClosed(); app.restorePanelFocus() }
        contentItem: Item {
            objectName: "marginContent"
            SidePanel {
                id: notesPanel
                objectName: "notesPanel"
                mode: "notes"
                Keys.onEscapePressed: function(event) { app.closePanel(); event.accepted = true }
                // A press on the panel's chrome brings the keyboard to the editor (Write mode).
                PointHandler {
                    objectName: "notesChromePress"
                    onActiveChanged: if (!active && app.notesWriting) { app.marginKeys = true; noteRefocusTimer.restart() }
                }
                OverlayScrollView {
                    id: notesScroll
                    objectName: "notesScroll"
                    anchors.fill: parent
                    Connections {
                        target: app
                        enabled: notesDrawer.visible
                        function onActiveFocusItemChanged() { app.revealFocus(notesScroll.contentItem as Flickable) }
                    }
                    contentWidth: availableWidth
                    contentHeight: notesContent.height + 2 * notesPanel.inset
                    clip: true
                ColumnLayout {
                    id: notesContent
                    x: notesPanel.inset
                    y: notesPanel.inset
                    width: notesScroll.availableWidth - 2 * notesPanel.inset
                    // Grows past the panel (and scrolls) when a long Linked from list needs it.
                    height: Math.max(notesPanel.height - 2 * notesPanel.inset, (app.noteConflict ? 700 : 440) * app.scale, implicitHeight)
                    spacing: notesPanel.gap
                    SidePanelHeader {
                        objectName: "notesHeader"
                        Layout.fillWidth: true
                        title: "Notes"
                        subtitle: tagsUi.passageSubtitle
                        titleName: "notesTitle"; subtitleName: "notesPassage"; closeName: "notesClose"
                        closeTip: "Close Notes · " + app.escapeText
                        onCloseRequested: app.closeNotes()
                    }
                    FineRule { Layout.fillWidth: true }
                    ColumnLayout {
                        visible: app.noteConflict
                        Layout.fillWidth: true
                        Label {
                            objectName: "noteConflictMessage"
                            text: "This note changed in another window. Your unsaved draft is preserved. Review the saved text before replacing it."
                            color: desktop.accent; font.pixelSize: 12 * app.scale
                            Layout.fillWidth: true; wrapMode: Text.Wrap
                            Accessible.role: Accessible.AlertMessage
                        }
                        Label {
                            objectName: "noteConflictSaved"
                            text: app.noteScopeMatches ? "Saved text: " + (bible.noteText || "(empty note)")
                                : "Draft belongs to " + app.loadedVersionId + " · " + app.loadedNoteReference
                            textFormat: Text.PlainText
                            color: desktop.muted; font.pixelSize: 12 * app.scale
                            Layout.fillWidth: true; wrapMode: Text.Wrap
                            maximumLineCount: 4; elide: Text.ElideRight
                        }
                        RowLayout {
                            QuietButton {
                                id: noteRetry
                                objectName: "noteRetry"
                                text: "Save my draft"; tip: "Replace the saved note with your draft · " + app.keyText("noteKeepDraft")
                                focusTarget: noteEditor
                                enabled: app.noteScopeMatches && app.hasSelection && !bible.busy
                                onClicked: app.retryNote()
                            }
                            QuietButton {
                                id: noteUseSaved
                                objectName: "noteUseSaved"
                                text: "Use saved text"
                                tip: "Replace your draft with the saved note · " + app.keyText("noteUseSaved")
                                focusTarget: noteEditor
                                onClicked: app.loadSavedNote()
                            }
                        }
                    }
                    RowLayout {
                        visible: app.hasSelection
                        spacing: 4
                        QuietButton { objectName: "writeButton"; text: "Write"; compact: true; emphasized: !app.notePreview; keys: app.keyText("notePreview"); tip: "Write · " + keys; onClicked: { app.notePreview = false; noteEditor.forceActiveFocus() } }
                        QuietButton { objectName: "previewButton"; text: "Preview"; compact: true; emphasized: app.notePreview; keys: app.keyText("notePreview"); tip: "Preview · " + keys; onClicked: { if (app.flushNote()) { app.notePreview = true; notePreviewText.forceActiveFocus() } } }
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        // The editor keeps a usable height however long Linked from grows.
                        Layout.minimumHeight: 160 * app.scale
                        Layout.preferredHeight: 160 * app.scale
                        OverlayScrollView {
                            id: noteEditorScroll
                            objectName: "noteEditorScroll"
                            anchors.fill: parent
                            visible: app.hasSelection && !app.notePreview
                            clip: true
                            contentWidth: availableWidth
                            TextArea {
                                id: noteEditor
                                ContextMenu.menu: null
                                ContextMenu.onRequested: function(position) { app.openTextMenu(noteEditor, position) }
                                objectName: "noteEditor"
                                width: parent.width
                                color: desktop.foreground
                                selectionColor: desktop.selection
                                selectedTextColor: desktop.foreground
                                font.family: desktop.fontFamily
                                font.pixelSize: 15 * app.scale
                                wrapMode: TextEdit.Wrap
                                selectByMouse: true
                                enabled: app.hasSelection && !bible.busy
                                padding: 2
                                background: Item {}
                                onActiveFocusChanged: {
                                    if (activeFocus) Qt.callLater(function() {
                                        let top = noteEditor.mapToItem(notesContent, 0, 0).y + 22
                                        let viewport = notesScroll.contentItem
                                        if (top + 120 * app.scale > viewport.contentY + notesScroll.availableHeight)
                                            viewport.contentY = Math.max(0, Math.min(top - 12, notesScroll.contentHeight - notesScroll.availableHeight))
                                    })
                                }
                                onTextChanged: {
                                    if (!app.syncingNote) {
                                        if (app.noteSaveDelay > 0) noteSaveTimer.restart()
                                        else app.flushNote()
                                    }
                                    app.updateLinkSuggestions()
                                }
                                onCursorPositionChanged: app.updateLinkSuggestions()
                                Keys.onPressed: function(event) {
                                    if (app.editorKey(noteEditor, event, noteInk)) return
                                    const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                    // tab and shift tab turn the Margin (tab accepts a [[ suggestion
                                    // instead, below): an editor takes them before a window shortcut can.
                                    if (event.key === Qt.Key_Tab && event.modifiers === Qt.NoModifier && !(app.linkSuggesting && app.linkSuggestions.length)) {
                                        event.accepted = true
                                        app.stepMargin(1)
                                        return
                                    }
                                    if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && event.modifiers === Qt.ShiftModifier)) {
                                        event.accepted = true
                                        app.stepMargin(-1)
                                        return
                                    }
                                    // The second ] of "]]" closes the link on the suggestion, as enter does.
                                    if (event.text === "]" && app.linkSuggesting && app.linkSuggestions.length && noteEditor.selectedText.length === 0
                                            && noteEditor.getText(noteEditor.cursorPosition - 1, noteEditor.cursorPosition) === "]") {
                                        event.accepted = app.acceptLinkSuggestion()
                                        return
                                    }
                                    // ctrl ↓: the Linked from list (esc comes back).
                                    if (event.key === Qt.Key_Down && event.modifiers === Qt.ControlModifier && app.linkedFrom.length) {
                                        event.accepted = true
                                        app.focusLinkedFrom()
                                        return
                                    }
                                    // A conflict with another window: ctrl s keeps this draft, ctrl shift S takes the saved text.
                                    if (event.key === Qt.Key_S && (event.modifiers === Qt.ControlModifier || event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier))) {
                                        event.accepted = true
                                        if (event.modifiers & Qt.ShiftModifier) app.useSavedNote(); else app.keepNoteDraft()
                                        return
                                    }
                                    if (enter && event.modifiers === Qt.AltModifier) {
                                        event.accepted = true
                                        app.openNoteLinkAtCursor()
                                        return
                                    }
                                    if (!app.linkSuggesting || event.modifiers !== Qt.NoModifier || !app.linkSuggestions.length) return
                                    if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                                        app.moveLinkSuggestion(event.key === Qt.Key_Down ? 1 : -1); event.accepted = true
                                    } else if (enter || event.key === Qt.Key_Tab) event.accepted = app.acceptLinkSuggestion()
                                }
                                // Specific key handlers run before onPressed.
                                Keys.onEscapePressed: function(event) {
                                    if (app.linkSuggesting) app.dismissLinkSuggestions()
                                    else app.closePanel()
                                    event.accepted = true
                                }
                                Accessible.name: "Markdown note for " + bible.selectionReference
                                WriteInk { id: noteInk; objectName: "noteInk"; textDocument: noteEditor.textDocument; links: app.noteLinks }
                                // ctrl click: open the passage (or web) link clicked, as alt enter does at the cursor.
                                TapHandler {
                                    objectName: "noteEditorLinkClick"
                                    acceptedButtons: Qt.LeftButton
                                    acceptedModifiers: Qt.ControlModifier
                                    onTapped: function(point) {
                                        noteEditor.cursorPosition = noteEditor.positionAt(point.position.x, point.position.y)
                                        if (app.noteLinkAtCursor || app.noteUrlAtCursor.length) app.openNoteLinkAtCursor()
                                    }
                                }
                            }
                        }
                        OverlayScrollView {
                            id: notePreviewScroll
                            objectName: "notePreviewScroll"
                            anchors.fill: parent
                            visible: app.hasSelection && app.notePreview
                            clip: true
                            contentWidth: availableWidth
                            TextArea {
                                id: notePreviewText
                                ContextMenu.menu: null
                                ContextMenu.onRequested: function(position) { app.openTextMenu(notePreviewText, position) }
                                objectName: "notePreview"
                                width: parent.width
                                // Focusable for reading by key: the scroll keys move the preview.
                                activeFocusOnTab: true
                                Keys.onPressed: function(event) { app.scrollKey(notePreviewScroll.contentItem as Flickable, event) }
                                text: noteEditor.text.length ? app.previewMarkdown(noteEditor.text) : "*Your note preview will appear here.*"
                                textFormat: TextEdit.MarkdownText
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                color: noteEditor.text.length ? desktop.foreground : desktop.muted
                                font.pixelSize: 15 * app.scale
                                padding: 2
                                background: Item {}
                                onLinkActivated: function(link) { app.activateNoteLink(link) }
                                Accessible.name: "Note preview"
                                QuoteBars { objectName: "noteQuoteBars"; target: notePreviewText; color: app.quoteBarColor; quoteFill: app.tint(desktop.foreground, 0.04); linkColor: desktop.accent; codeFill: app.codeFill; cornerRadius: desktop.cornerRadius; uiScale: app.scale }
                            }
                        }
                        Label {
                            anchors.top: parent.top
                            width: parent.width
                            visible: !app.hasSelection
                            text: "Select a verse number to start a note.\n\n" + KeyNotation.format("Shift+Click") + " another number to gather a range. Your notes are saved automatically as you write."
                            color: desktop.muted
                            font.pixelSize: 14 * app.scale
                            lineHeight: 1.5
                            wrapMode: Text.Wrap
                        }
                    }
                    HintRow {
                        objectName: "notesHints"
                        // (A change from another window names two long choices.)
                        wrap: app.noteConflict
                        visible: !app.marginKeys || noteEditor.activeFocus || notePreviewText.activeFocus
                        theme: desktop
                        parts: !app.marginKeys ? app.panelAwayHints
                            : app.linkSuggesting ? [["Return", "insert", function() { app.acceptLinkSuggestion() }, app.linkSuggestions.length > 0],
                                ["Escape", "dismiss", app.dismissLinkSuggestions]]
                            : notePreviewText.activeFocus ? [[app.actionKeys("notePreview")[0], "write", app.toggleNotePreview], app.moreHint]
                            : app.noteConflict ? [[app.actionKeys("noteKeepDraft")[0], "save my draft", app.keepNoteDraft, app.canKeepDraft],
                                [app.actionKeys("noteUseSaved")[0], "use saved text", app.useSavedNote]]
                            : [app.noteLinkAtCursor || app.noteUrlAtCursor.length ? ["Alt+Return", "open link", app.openNoteLinkAtCursor] : null,
                                [app.actionKeys("notePreview")[0], "preview", app.toggleNotePreview],
                                app.linkedFrom.length ? [app.actionKeys("noteLinkedFrom")[0], "linked from", app.focusLinkedFrom] : null,
                                app.moreHint]
                        pixelSize: 11 * app.scale
                        Layout.fillWidth: true
                    }
                    ColumnLayout {
                        id: linkedList
                        objectName: "linkedFrom"
                        // Reached by ctrl ↓ from the note: j k move, enter opens,
                        // y / shift Y copy, d Desk, esc (or ctrl ↑, tab) returns to the note.
                        property int currentIndex: 0
                        visible: app.linkedFrom.length > 0
                        onActiveFocusChanged: app.linkedFirstPending = false
                        Layout.fillWidth: true
                        spacing: 2
                        Keys.onShortcutOverride: function(event) { if (app.linkedKey(event, false)) event.accepted = true }
                        Keys.onPressed: function(event) { app.linkedKey(event, true) }
                        SectionLabel { text: "LINKED FROM"; Layout.fillWidth: true }
                        Repeater {
                            id: linkedRepeater
                            model: app.linkedFrom
                            delegate: ItemDelegate {
                                id: linkedRow
                                required property var modelData
                                required property int index
                                objectName: "linkedFromRow" + index
                                readonly property bool current: linkedList.activeFocus && linkedList.currentIndex === index
                                Layout.fillWidth: true
                                padding: 6 * app.scale
                                focusPolicy: Qt.NoFocus
                                onClicked: app.openLinkedNote(modelData)
                                TapHandler {
                                    acceptedButtons: Qt.RightButton
                                    onTapped: function(eventPoint) { app.openLinkedMenu(linkedRow.index, eventPoint.scenePosition.x, eventPoint.scenePosition.y) }
                                }
                                contentItem: ColumnLayout {
                                    spacing: 2
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8 * app.scale
                                        Label { text: linkedRow.modelData.reference; textFormat: Text.PlainText; color: desktop.foreground; font.pixelSize: 13 * app.scale; Layout.fillWidth: true; elide: Text.ElideRight }
                                        RowMore {
                                            objectName: "linkedFromMore" + linkedRow.index
                                            shown: linkedRow.hovered || linkedRow.current
                                            onMenuRequested: function(sceneX, sceneY) { app.openLinkedMenu(linkedRow.index, sceneX, sceneY) }
                                        }
                                    }
                                    Label { text: linkedRow.modelData.excerpt; textFormat: Text.PlainText; color: desktop.muted; font.pixelSize: 12 * app.scale; Layout.fillWidth: true; elide: Text.ElideRight }
                                }
                                // The cursor row has the accent rule, as every list in the Margin.
                                background: RowGround {
                                    objectName: "linkedFromRowBackground" + linkedRow.index
                                    current: linkedRow.current
                                    hovered: linkedRow.hovered
                                    keys: true
                                }
                                Accessible.name: "Linked from " + modelData.reference
                            }
                        }
                        HintRow {
                            objectName: "linkedHints"
                            visible: linkedList.activeFocus
                            theme: desktop
                            readonly property var row: app.linkedFrom[linkedList.currentIndex] || null
                            parts: [["Return", "open", function() { app.openLinkedNote(app.linkedFrom[linkedList.currentIndex]) }, !!row],
                                ["Y", "copy", function() { app.copyScope(app.linkedFrom[linkedList.currentIndex]) }, !!row],
                                ["D", "Desk", function() { app.addToDesk(app.linkedFrom[linkedList.currentIndex]) }, !!row],
                                ["Escape", "back to the note", function() { noteEditor.forceActiveFocus() }]]
                            pixelSize: 11 * app.scale
                            Layout.fillWidth: true
                        }
                    }
                    // Said only while something is not saved: notes save as they are written.
                    Label {
                        objectName: "noteStatus"
                        text: app.noteConflict ? "Not saved · resolve the other window's change above"
                            : app.hasSelection && noteEditor.text !== bible.noteText ? "Not saved · your draft is still in the editor" : ""
                        visible: text.length > 0
                        color: desktop.muted; font.pixelSize: 11 * app.scale; wrapMode: Text.Wrap; Layout.fillWidth: true
                    }
                }
                }
                Rectangle {
                    id: linkPopup
                    objectName: "noteLinkPopup"
                    visible: app.linkSuggesting
                    z: 20
                    readonly property point at: {
                        const caret = noteEditor.cursorRectangle
                        // Re-evaluated as either view scrolls.
                        const scrolled = [noteEditorScroll.contentItem.contentY, notesScroll.contentItem.contentY]
                        return scrolled && noteEditor.mapToItem(notesPanel, caret.x, caret.y + caret.height)
                    }
                    width: Math.min(320 * app.scale, notesPanel.width - 16)
                    height: linkColumn.implicitHeight + 12
                    x: Math.max(8, Math.min(notesPanel.width - width - 8, at.x))
                    y: Math.min(at.y + 4, notesPanel.height - height - 8)
                    color: desktop.surface
                    border.color: desktop.border
                    radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
                    Column {
                        id: linkColumn
                        x: 6; y: 6
                        width: parent.width - 12
                        Label {
                            visible: !app.linkSuggestions.length
                            width: parent.width
                            padding: 6 * app.scale
                            text: app.linkQuery.trim().length ? "No matching passage" : "Type a passage · jn316, ps23, 1co13"
                            color: desktop.muted
                            font.pixelSize: 12 * app.scale
                        }
                        Repeater {
                            model: app.linkSuggestions
                            delegate: Rectangle {
                                id: suggestion
                                required property var modelData
                                required property int index
                                objectName: "noteLinkSuggestion" + index
                                width: linkColumn.width
                                readonly property bool current: index === app.linkSuggestionIndex
                                height: suggestionLabel.implicitHeight + 10 * app.scale + (suggestionWords.visible ? suggestionWords.implicitHeight + 2 * app.scale : 0)
                                radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
                                color: current ? app.tint(desktop.accent, 0.11) : "transparent"
                                Label {
                                    id: suggestionLabel
                                    y: 5 * app.scale
                                    x: 6 * app.scale
                                    text: suggestion.modelData.reference
                                    textFormat: Text.PlainText
                                    color: desktop.foreground
                                    font.pixelSize: 13 * app.scale
                                }
                                // The first words of the passage the cursor is on: which one it is, before it is linked.
                                Label {
                                    id: suggestionWords
                                    objectName: "noteLinkSuggestionWords" + suggestion.index
                                    visible: suggestion.current && text.length > 0
                                    x: 6 * app.scale
                                    y: suggestionLabel.y + suggestionLabel.implicitHeight + 2 * app.scale
                                    width: parent.width - 2 * x
                                    text: {
                                        if (!suggestion.current) return ""
                                        const passage = bible.readPassage(suggestion.modelData.reference)
                                        return passage.error ? "" : String(passage.plain || "").replace(/\s+/g, " ").slice(0, 160)
                                    }
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: desktop.muted
                                    font.pixelSize: 12 * app.scale
                                }
                                // A pointer that moves over the row chooses it (its tint), like ↑ ↓; a click inserts it.
                                MouseArea {
                                    id: suggestionMouse
                                    objectName: "noteLinkSuggestionMouse" + suggestion.index
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onPositionChanged: function(mouse) { app.hoverLinkSuggestion(suggestion.index, suggestionMouse.mapToItem(null, mouse.x, mouse.y)) }
                                    onClicked: app.acceptLinkSuggestion(suggestion.index)
                                }
                            }
                        }
                    }
                }
            }
            // The Desk in the Margin: its page, written and previewed like a note.
            SidePanel {
                id: deskPanel
                objectName: "deskPanel"
                mode: "desk"
                Keys.onEscapePressed: function(event) { app.closePanel(); event.accepted = true }
                // A press on the panel's chrome brings the keyboard to the page (Write mode).
                PointHandler {
                    objectName: "deskChromePress"
                    onActiveChanged: if (!active && app.deskOpen && !app.deskPreview) { app.marginKeys = true; Qt.callLater(app.keepDeskEditorFocus) }
                }
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: deskPanel.inset
                    spacing: deskPanel.gap
                    SidePanelHeader {
                        objectName: "deskHeader"
                        Layout.fillWidth: true
                        title: "Desk"
                        subtitle: app.deskSummary(deskEditor.text)
                        titleName: "deskTitle"; subtitleName: "deskSummary"; closeName: "deskClose"
                        closeTip: "Close the Desk · " + app.escapeText
                        onCloseRequested: app.closeNotes()
                        QuietButton {
                            objectName: "deskClean"
                            text: "Clean…"; compact: true
                            enabled: bible.deskPage.length > 0 && !bible.busy
                            keys: app.keyText("cleanDesk")
                            tip: "Clean Desk · " + keys
                            onClicked: app.requestCleanDesk()
                        }
                    }
                    FineRule { Layout.fillWidth: true }
                    ColumnLayout {
                        visible: app.deskConflict
                        Layout.fillWidth: true
                        Label {
                            objectName: "deskConflictMessage"
                            text: "The Desk changed in another window. Your unsaved draft is preserved. Review the saved page before replacing it."
                            color: desktop.accent; font.pixelSize: 12 * app.scale
                            Layout.fillWidth: true; wrapMode: Text.Wrap
                            Accessible.role: Accessible.AlertMessage
                        }
                        RowLayout {
                            QuietButton {
                                objectName: "deskKeepDraft"
                                text: "Save my draft"; tip: "Replace the saved page with your draft · " + app.keyText("noteKeepDraft")
                                focusTarget: deskEditor
                                enabled: app.canKeepDeskDraft
                                onClicked: app.keepDeskDraft()
                            }
                            QuietButton {
                                objectName: "deskUseSaved"
                                text: "Use saved text"; tip: "Replace your draft with the saved page · " + app.keyText("noteUseSaved")
                                focusTarget: deskEditor
                                onClicked: app.useSavedDesk()
                            }
                        }
                    }
                    RowLayout {
                        spacing: 4
                        QuietButton { objectName: "deskWriteButton"; text: "Write"; compact: true; emphasized: !app.deskPreview; keys: app.keyText("notePreview"); tip: "Write · " + keys; onClicked: { app.deskPreview = false; deskEditor.forceActiveFocus() } }
                        QuietButton { objectName: "deskPreviewButton"; text: "Preview"; compact: true; emphasized: app.deskPreview; keys: app.keyText("notePreview"); tip: "Preview · " + keys; onClicked: { if (app.flushDesk()) { app.deskPreview = true; deskPreviewText.forceActiveFocus() } } }
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        OverlayScrollView {
                            id: deskEditorScroll
                            objectName: "deskEditorScroll"
                            anchors.fill: parent
                            visible: !app.deskPreview
                            clip: true
                            contentWidth: availableWidth
                            TextArea {
                                id: deskEditor
                                // It never widens the view whose width it follows (a
                                // binding loop in Qt 6.12).
                                implicitWidth: 0
                                ContextMenu.menu: null
                                ContextMenu.onRequested: function(position) { app.openTextMenu(deskEditor, position) }
                                objectName: "deskEditor"
                                width: parent.width
                                color: desktop.foreground
                                selectionColor: desktop.selection
                                selectedTextColor: desktop.foreground
                                font.family: desktop.fontFamily
                                font.pixelSize: 15 * app.scale
                                wrapMode: TextEdit.Wrap
                                selectByMouse: true
                                enabled: !bible.busy
                                padding: 2
                                background: Item {}
                                onTextChanged: if (!app.syncingDesk) { if (app.noteSaveDelay > 0) deskSaveTimer.restart(); else app.flushDesk() }
                                Keys.onPressed: function(event) { app.deskKey(event) }
                                Keys.onEscapePressed: function(event) { app.closePanel(); event.accepted = true }
                                Accessible.name: "The Desk, in Markdown"
                                WriteInk { id: deskInk; objectName: "deskInk"; textDocument: deskEditor.textDocument; links: app.deskLinks }
                                // ctrl click: open the passage (or web) link clicked, as alt enter does at the cursor.
                                TapHandler {
                                    objectName: "deskEditorLinkClick"
                                    acceptedButtons: Qt.LeftButton
                                    acceptedModifiers: Qt.ControlModifier
                                    onTapped: function(point) {
                                        deskEditor.cursorPosition = deskEditor.positionAt(point.position.x, point.position.y)
                                        if (app.deskLinkAtCursor || app.deskUrlAtCursor.length) app.openDeskLinkAtCursor()
                                    }
                                }
                            }
                        }
                        OverlayScrollView {
                            id: deskPreviewScroll
                            objectName: "deskPreviewScroll"
                            anchors.fill: parent
                            visible: app.deskPreview
                            clip: true
                            contentWidth: availableWidth
                            TextArea {
                                id: deskPreviewText
                                ContextMenu.menu: null
                                ContextMenu.onRequested: function(position) { app.openTextMenu(deskPreviewText, position) }
                                objectName: "deskPreview"
                                width: parent.width
                                // Focusable for reading by key: the scroll keys move the preview.
                                activeFocusOnTab: true
                                Keys.onPressed: function(event) { app.scrollKey(deskPreviewScroll.contentItem as Flickable, event) }
                                text: deskEditor.text.length ? app.previewMarkdown(deskEditor.text) : ""
                                textFormat: TextEdit.MarkdownText
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                color: desktop.foreground
                                font.pixelSize: 15 * app.scale
                                padding: 2
                                background: Item {}
                                onLinkActivated: function(link) { app.activateNoteLink(link) }
                                Accessible.name: "Desk preview"
                                QuoteBars { objectName: "deskQuoteBars"; target: deskPreviewText; color: app.quoteBarColor; quoteFill: app.tint(desktop.foreground, 0.04); linkColor: desktop.accent; codeFill: app.codeFill; cornerRadius: desktop.cornerRadius; uiScale: app.scale }
                            }
                        }
                        // The empty page, written on or previewed: what goes on it.
                        EmptyState {
                            objectName: "deskEmpty"
                            x: 12; y: 14 * app.scale
                            width: parent.width - 24
                            visible: deskEditor.text.length === 0
                            title: "Nothing on the Desk yet"
                            keys: [[app.keyText("toggleDesk"), "quote the passage here"]]
                            sample: "“For God so loved the world…” — John 3:16"
                            caption: "A quotation will look like this. Or write anything."
                            text: "Nothing on the Desk yet. Press " + app.keyText("toggleDesk") + " on a passage to quote it here, or write anything."
                        }
                    }
                    HintRow {
                        objectName: "deskHints"
                        wrap: app.deskConflict
                        visible: !app.marginKeys || deskEditor.activeFocus || deskPreviewText.activeFocus
                        theme: desktop
                        parts: !app.marginKeys ? app.panelAwayHints
                            : deskPreviewText.activeFocus ? [[app.actionKeys("notePreview")[0], "write", app.toggleDeskPreview], app.moreHint]
                            : app.deskConflict ? [[app.actionKeys("noteKeepDraft")[0], "save my draft", app.keepDeskDraft, app.canKeepDeskDraft],
                                [app.actionKeys("noteUseSaved")[0], "use saved text", app.useSavedDesk]]
                            : [app.deskLinkAtCursor || app.deskUrlAtCursor.length ? ["Alt+Return", "open link", app.openDeskLinkAtCursor] : null,
                                [app.actionKeys("notePreview")[0], "preview", app.toggleDeskPreview], app.moreHint]
                        pixelSize: 11 * app.scale
                        Layout.fillWidth: true
                    }
                    Label {
                        objectName: "deskStatus"
                        // Said only while something is not saved: the page saves as it is written.
                        text: app.deskConflict ? "Not saved · resolve the other window's change above"
                            : deskEditor.text === bible.deskPage ? "" : "Not saved · your draft is still on the page"
                        visible: text.length > 0
                        color: desktop.muted; font.pixelSize: 11 * app.scale; wrapMode: Text.Wrap; Layout.fillWidth: true
                    }
                }
            }
            // Marks in the Margin: every mark, one row per passage, filtered by words or #tag.
            SidePanel {
                id: marksPanel
                objectName: "marksPanel"
                mode: "marks"
                // A press on the panel brings the keyboard to its list (or its field).
                PointHandler {
                    objectName: "marksChromePress"
                    onActiveChanged: if (!active && app.marksOpen && !app.marginKeys) { app.marginKeys = true; Qt.callLater(app.restorePanelFocus) }
                }
                // Changes anywhere (this window, another, any version) reread the marks once.
                Connections {
                    target: bible
                    enabled: app.marksOpen
                    function onMarksChanged() { Qt.callLater(app.refreshMarks) }
                    function onCollectionChanged() { Qt.callLater(app.refreshMarks) }
                    function onTagsChanged() { Qt.callLater(app.refreshMarks) }
                    function onVersionsChanged() { Qt.callLater(app.refreshMarks) }
                    function onVersionChanged() { Qt.callLater(app.refreshMarks) }
                }
                ColumnLayout {
                    objectName: "savedContent"
                    anchors.fill: parent
                    anchors.margins: marksPanel.inset
                    Shortcut {
                        sequence: "Escape"
                        enabled: app.marksOpen && app.marginKeys && !contextMenu.visible && !tagsUi.visibleModal
                        onActivated: app.escapeSaved()
                    }
                    Shortcut { sequence: "/"; enabled: app.marksKeys && app.savedSearchVisible; onActivated: app.focusSavedSearch() }
                    Shortcut { sequences: ["J", "Down"]; enabled: app.marksKeys; onActivated: app.moveSaved(1) }
                    Shortcut { sequences: ["K", "Up"]; enabled: app.marksKeys; onActivated: app.moveSaved(-1) }
                    ListMotionKeys { objectName: "savedMotionKeys"; active: app.marksKeys; count: collectionList.count; onMove: function(delta) { app.moveSaved(delta) } }
                    // enter opens the current row from anywhere in the drawer (a focused button takes its own enter).
                    Shortcut { sequences: ["Return", "Enter"]; enabled: app.marksKeys && collectionList.currentIndex >= 0; onActivated: app.openSaved(collectionList.model[collectionList.currentIndex]) }
                    Shortcut { sequences: ["Delete", "Backspace"]; enabled: app.marksKeys && !bible.busy; onActivated: app.deleteSaved() }
                    // Shared list keys: y quotation, shift Y plain text, d Desk.
                    Shortcut { sequence: "Y"; enabled: app.marksKeys; onActivated: app.copyScope(app.focusedSavedEntry()) }
                    Shortcut { sequence: "Shift+Y"; enabled: app.marksKeys; onActivated: app.copyScope(app.focusedSavedEntry(), true) }
                    Shortcut { sequence: "D"; enabled: app.marksKeys; onActivated: app.addToDesk(app.focusedSavedEntry()) }
                    // In place: w writes the row's note in the row; t edits its tags over the drawer; ctrl t manages tags.
                    Shortcut { objectName: "savedNoteKey"; sequence: "W"; enabled: app.marksKeys && !bible.busy && !!app.focusedSavedEntry(); onActivated: app.editMarkNote(app.focusedSavedEntry()) }
                    Shortcut {
                        objectName: "savedTagKey"
                        sequence: "T"
                        enabled: app.marksKeys && !bible.busy && !!app.focusedSavedEntry()
                        onActivated: app.openPassageTags(tagsUi.snapshot(app.focusedSavedEntry()))
                    }
                    Shortcut { sequences: app.actionKeys("manageTags"); enabled: app.marksKeys && !bible.busy; onActivated: tagsUi.openManage() }
                    // A note changed in another window while written here: keep the draft or take the saved text.
                    Shortcut { sequences: app.actionKeys("noteKeepDraft"); enabled: app.marksOpen && app.markEditConflict; onActivated: app.keepMarkDraft() }
                    Shortcut { sequences: app.actionKeys("noteUseSaved"); enabled: app.marksOpen && app.markEditConflict; onActivated: app.useSavedMarkNote() }
                    Shortcut {
                        sequences: ["Menu", "Shift+F10"]
                        enabled: app.marksKeys && collectionList.currentIndex >= 0
                        onActivated: { const p = app.sceneRowPoint(collectionList.currentItem); app.openSavedMenu(collectionList.currentIndex, p.x, p.y) }
                    }
                    spacing: marksPanel.height < 350 * app.scale ? Math.round(6 * app.scale) : marksPanel.gap
                    SidePanelHeader {
                        objectName: "savedHeader"
                        Layout.fillWidth: true
                        title: "Marks"
                        subtitle: app.marksSummary(collectionList.count)
                        titleName: "savedTitle"; subtitleName: "savedSummary"; closeName: "savedClose"
                        closeTip: "Close Marks · " + app.escapeText
                        onCloseRequested: app.closeNotes()
                        QuietButton {
                            id: savedMore
                            objectName: "savedMore"
                            glyph: "more"; compact: true
                            tip: "Export, back up, or restore your marks"
                            Accessible.name: "Export, back up, or restore your marks"
                            enabled: !bible.busy
                            onClicked: app.openMarksMore(savedMore)
                        }
                    }
                    FineRule { Layout.fillWidth: true }
                    TextField {
                        id: savedSearch
                        ContextMenu.menu: null
                        ContextMenu.onRequested: function(position) { app.openTextMenu(savedSearch, position) }
                        objectName: "savedSearch"
                        Layout.fillWidth: true
                        visible: app.savedSearchVisible
                        implicitHeight: 36 * app.controlScale
                        font.pixelSize: 14 * app.controlScale
                        color: desktop.foreground
                        placeholderText: "Filter marks… #name for a tag"
                        placeholderTextColor: desktop.muted
                        selectByMouse: true
                        leftPadding: 10 * app.controlScale; rightPadding: 10 * app.controlScale
                        text: app.savedQuery
                        onTextEdited: {
                            app.savedQuery = text
                            collectionList.currentIndex = collectionList.count ? 0 : -1
                            // Clearing a short list's query hides the field: keep the keyboard in the list.
                            if (!app.savedSearchVisible) Qt.callLater(app.focusSavedList)
                        }
                        background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.surface; border.color: savedSearch.activeFocus ? desktop.accent : desktop.border }
                        Keys.onDownPressed: app.focusSavedList()
                        Keys.onReturnPressed: app.focusSavedList()
                        Keys.onEnterPressed: app.focusSavedList()
                        Accessible.name: "Filter marks"
                    }
                    ListView {
                        id: collectionList
                        KineticScroll { animated: !app.reduceMotion }
                        objectName: "collectionList"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 2 * app.scale
                        model: app.filteredMarks()
                        onModelChanged: currentIndex = count > 0 ? Math.max(0, Math.min(currentIndex, count - 1)) : -1
                        // Under their books, in the reader's order.
                        section.property: "group"
                        section.delegate: Item {
                            id: markSection
                            required property string section
                            objectName: "savedGroup:" + section
                            width: collectionList.width - app.scrollGutter(collectionList)
                            height: Math.round(30 * app.scale)
                            Label {
                                x: 12 * app.scale
                                anchors.bottom: parent.bottom; anchors.bottomMargin: 5 * app.scale
                                text: markSection.section + " \u00b7 " + Array.from(collectionList.model).filter(function(row) { return row.group === markSection.section }).length
                                textFormat: Text.PlainText
                                color: desktop.muted
                                font.pixelSize: 10 * app.scale
                                font.capitalization: Font.AllUppercase
                                font.letterSpacing: 1.4 * app.scale
                            }
                        }
                        ScrollBar.vertical: OverlayScrollbar { id: savedScrollbar; objectName: "savedScrollbar" }
                        // The row sits in a plain item: the list's current item takes the
                        // list's focus, and rows themselves never do (like Desk and History).
                        delegate: Item {
                            id: savedBlock
                            required property var modelData
                            required property int index
                            readonly property bool editing: savedEntry.editing
                            readonly property var editor: savedEntry.editor
                            width: collectionList.width - app.scrollGutter(collectionList)
                            height: savedEntry.height
                            SavedEntry {
                                id: savedEntry
                                modelData: savedBlock.modelData
                                index: savedBlock.index
                                objectName: "savedEntry" + (modelData.active ? "" : modelData.versionAbbreviation + ":") + modelData.reference
                                // Like Desk and History rows: the list keeps the keyboard (tab
                                // never stops on a row); the current row is the list's.
                                focusPolicy: Qt.NoFocus
                                width: collectionList.width - app.scrollGutter(collectionList)
                                padding: 6 * app.scale
                                leftPadding: 10 * app.scale; rightPadding: 10 * app.scale
                                height: savedContent.implicitHeight + topPadding + bottomPadding
                                clip: true
                                highlighted: collectionList.currentIndex === index
                                onClicked: { collectionList.currentIndex = index; app.openSaved(modelData) }
                                TapHandler {
                                    acceptedButtons: Qt.RightButton
                                    onTapped: function(eventPoint) { app.openSavedMenu(savedEntry.index, eventPoint.scenePosition.x, eventPoint.scenePosition.y) }
                                }
                                readonly property bool editing: app.markEditKey.length > 0 && app.markEditKey === app.rangeKey(modelData)
                                property alias editor: markEditor
                                // The reader's range (equal or overlapping) is "here".
                                readonly property bool here: { app.savedHereKey; return app.savedHere(modelData) }
                                contentItem: RowLayout {
                                    spacing: 8 * app.scale
                                    // What kind of mark: a highlighter's bar, a pencil, a hash.
                                    Row {
                                        objectName: "savedKinds" + savedEntry.modelData.reference
                                        Layout.alignment: Qt.AlignTop
                                        Layout.topMargin: 3 * app.scale
                                        Layout.preferredWidth: Math.round(46 * app.scale)
                                        layoutDirection: Qt.RightToLeft
                                        spacing: 3 * app.scale
                                        AnnotationGlyph {
                                            objectName: "savedTagGlyph" + savedEntry.modelData.reference
                                            visible: Array.from(savedEntry.modelData.tags || []).length > 0
                                            kind: "tag"; ink: desktop.accent
                                            width: Math.round(12 * app.scale); height: width
                                        }
                                        AnnotationGlyph {
                                            objectName: "savedNoteGlyph" + savedEntry.modelData.reference
                                            visible: (savedEntry.modelData.note || "").length > 0
                                            kind: "note"; ink: desktop.accent
                                            width: Math.round(12 * app.scale); height: width
                                        }
                                        Rectangle {
                                            objectName: "savedHighlight" + savedEntry.modelData.reference
                                            visible: !!savedEntry.modelData.highlight
                                            y: Math.round(5 * app.scale)
                                            width: Math.round(14 * app.scale); height: Math.round(5 * app.scale)
                                            readonly property color ink: app.highlightInkFor(Number(savedEntry.modelData.highlight) || 1)
                                            color: Qt.rgba(ink.r, ink.g, ink.b, Math.min(1, 2 * app.highlightAlpha))
                                        }
                                    }
                                ColumnLayout {
                                    id: savedContent
                                    objectName: "savedEntryContent" + savedEntry.modelData.reference
                                    Layout.fillWidth: true
                                    spacing: 4 * app.scale
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8 * app.scale
                                        Label {
                                            id: savedReference
                                            objectName: "savedReference" + savedEntry.modelData.reference
                                            // Its place in the book its group names.
                                            text: app.markPlace(savedEntry.modelData); textFormat: Text.PlainText; color: desktop.foreground
                                            font.pixelSize: 14 * app.scale; font.weight: Font.Medium
                                            Accessible.name: savedEntry.modelData.reference
                                        }
                                        // Tags: click one to show only its marks.
                                        Flow {
                                            objectName: "savedTags" + savedEntry.modelData.reference
                                            Layout.fillWidth: true
                                            spacing: 8 * app.scale
                                            Repeater {
                                                model: Array.from(savedEntry.modelData.tags || [])
                                                delegate: Label {
                                                    required property var modelData
                                                    objectName: "savedTag:" + modelData.name
                                                    text: "#" + modelData.name
                                                    textFormat: Text.PlainText
                                                    color: desktop.accent
                                                    font.pixelSize: 12 * app.scale
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: app.filterMarksByTag(parent.modelData.name)
                                                    }
                                                }
                                            }
                                        }
                                        // Marks kept in another version say which.
                                        Label {
                                            objectName: "savedVersion" + savedEntry.modelData.reference
                                            visible: !savedEntry.modelData.active
                                            text: "from " + savedEntry.modelData.versionAbbreviation
                                            textFormat: Text.PlainText
                                            color: desktop.muted
                                            font.pixelSize: 11 * app.scale
                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                        }
                                        Label {
                                            objectName: "savedHere" + savedEntry.modelData.reference
                                            visible: savedEntry.here
                                            text: "here"
                                            color: desktop.accent
                                            font.pixelSize: 11 * app.scale
                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                        }
                                        // The date and the "⋯" share the row's end: one shows, never both.
                                        Item {
                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                            implicitWidth: Math.max(savedDate.implicitWidth, rowMore.implicitWidth)
                                            implicitHeight: rowMore.implicitHeight
                                            Label {
                                                id: savedDate
                                                objectName: "savedDate" + savedEntry.modelData.reference
                                                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                                text: app.markDate(savedEntry.modelData)
                                                visible: text.length > 0 && !rowMore.shown
                                                textFormat: Text.PlainText
                                                color: app.tint(desktop.muted, 0.75)
                                                font.pixelSize: 11 * app.scale
                                            }
                                            RowMore {
                                                id: rowMore
                                                objectName: "savedMore" + savedEntry.modelData.reference
                                                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                                shown: (savedEntry.hovered || savedEntry.highlighted) && !savedEntry.editing
                                                onMenuRequested: function(sceneX, sceneY) { app.openSavedMenu(savedEntry.index, sceneX, sceneY) }
                                            }
                                        }
                                    }
                                    Label { objectName: "savedNoteText" + savedEntry.modelData.reference; text: savedEntry.editing ? "" : savedEntry.modelData.note.replace(/\s+/g, " "); textFormat: Text.PlainText; visible: text.length > 0; color: savedEntry.highlighted ? desktop.foreground : desktop.muted; font.italic: true; font.pixelSize: 12 * app.scale; maximumLineCount: savedEntry.highlighted ? 3 : 1; elide: Text.ElideRight; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                    Label { objectName: "savedExcerpt" + savedEntry.modelData.reference; text: savedEntry.editing || savedEntry.modelData.note.length ? "" : app.leftToRightText(savedEntry.modelData.excerpt || ""); textFormat: Text.PlainText; visible: text.length > 0; color: savedEntry.highlighted ? desktop.foreground : desktop.muted; font.pixelSize: 12 * app.scale; maximumLineCount: 1; elide: Text.ElideRight; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                    // The note, written in place (w); saves as you type, esc is done.
                                    TextArea {
                                        id: markEditor
                                        // Its placeholder must not widen it: in a Flickable
                                        // whose width it follows, that is a binding loop (Qt 6.12).
                                        implicitWidth: 0
                                        objectName: savedEntry.editing ? "markEditor" : ""
                                        visible: savedEntry.editing
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: visible ? Math.max(96 * app.scale, contentHeight + topPadding + bottomPadding) : 0
                                        wrapMode: TextEdit.Wrap
                                        textFormat: TextEdit.PlainText
                                        font.pixelSize: 14 * app.scale
                                        color: desktop.foreground
                                        placeholderText: "Write a note…"
                                        placeholderTextColor: desktop.muted
                                        selectByMouse: true
                                        ContextMenu.menu: null
                                        ContextMenu.onRequested: function(position) { app.openTextMenu(markEditor, position) }
                                        Keys.onPressed: function(event) {
                                            if (app.editorKey(markEditor, event, null)) return
                                            // tab and shift tab turn the Margin, the note saved: an editor
                                            // takes them before a window shortcut can.
                                            const back = event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && event.modifiers === Qt.ShiftModifier)
                                            if (!back && !(event.key === Qt.Key_Tab && event.modifiers === Qt.NoModifier)) return
                                            event.accepted = true
                                            app.stepMargin(back ? -1 : 1)
                                        }
                                        // Made for the row being written on only.
                                        Loader { active: savedEntry.editing; sourceComponent: WriteInk { textDocument: markEditor.textDocument } }
                                        onVisibleChanged: if (visible) text = app.markEditText
                                        onTextChanged: if (savedEntry.editing && text !== app.markEditText) {
                                            app.markEditText = text
                                            if (app.noteSaveDelay > 0) markSaveTimer.restart(); else app.flushMarkNote()
                                        }
                                        background: Rectangle {
                                            radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
                                            color: desktop.surface
                                            border.color: app.markEditConflict ? desktop.error : markEditor.activeFocus ? desktop.accent : desktop.border
                                        }
                                        Accessible.name: "Note on " + savedEntry.modelData.reference
                                    }
                                    Label {
                                        objectName: savedEntry.editing ? "markEditConflict" : ""
                                        visible: savedEntry.editing && app.markEditConflict
                                        text: "This note changed in another window. " + KeyNotation.format("Ctrl+S") + " saves your draft over it, " + KeyNotation.format("Ctrl+Shift+S") + " takes the saved text."
                                        color: desktop.error
                                        font.pixelSize: 12 * app.scale
                                        wrapMode: Text.Wrap
                                        Layout.fillWidth: true
                                    }
                                }
                                }
                                background: RowGround { current: savedEntry.highlighted; hovered: savedEntry.hovered }
                            }
                        }
                        EmptyState {
                            objectName: "savedEmpty"
                            x: 12; y: guide ? Math.min(14 * app.scale, Math.max(0, (parent.height - height * scale) / 2)) : (parent.height - height) / 2
                            width: parent.width - 24
                            // (A short panel at a large text size: the guide is made smaller to fit.)
                            scale: guide ? Math.min(1, parent.height / Math.max(1, implicitHeight)) : 1
                            transformOrigin: Item.TopLeft
                            stroke: app.marksRows.length === 0
                            title: "No marks yet"
                            keys: app.marksRows.length ? [] : [[app.keyText("highlight"), "highlight the verse"],
                                [app.keyText("notes"), "write a note"], [app.keyText("tags"), "tag it"]]
                            sample: "3:16  For God so loved the world…"
                            caption: "A mark will look like this."
                            text: app.marksRows.length ? "No matching marks."
                                : "No marks yet. Highlight with " + app.keyText("highlight") + ", write a note with " + app.keyText("notes")
                                    + ", or tag with " + app.keyText("tags") + "."
                            visible: collectionList.count === 0
                        }
                    }
                    // Marks' keys (dropped when the drawer is too short for its list).
                    HintRow {
                        objectName: "savedHints"
                        visible: marksPanel.height >= 420 * app.scale
                        theme: desktop
                        parts: app.savedHintParts()
                        pixelSize: 11 * app.scale
                        Layout.fillWidth: true
                    }
                }
            }
            SidePanel {
                id: commentaryPanel
                objectName: "commentaryPanel"
                mode: "commentary"
                Keys.onEscapePressed: function(event) { app.closePanel(); event.accepted = true }
                // A press on the panel's chrome brings the keyboard to it.
                PointHandler {
                    objectName: "commentaryChromePress"
                    onActiveChanged: if (!active && app.commentaryOpen && !app.marginKeys) { app.marginKeys = true; Qt.callLater(app.restorePanelFocus) }
                }
                CommentaryPanel {
                    id: commentaryUi
                    objectName: "commentaryUi"
                    anchors.fill: parent
                    anchors.margins: commentaryPanel.inset
                    spacing: commentaryPanel.gap
                    controller: app; theme: desktop; backend: app.tagBackend; library: app.study
                    onMenuRequested: function(index, sceneX, sceneY) { app.openCommentaryMenu(index, sceneX, sceneY) }
                    onBoundary: sounds.play("boundary")
                }
            }
            // See also in the Margin: TagsPanel lays its list out here (relatedHost).
            SidePanel {
                id: relatedPanel
                objectName: "relatedPanel"
                mode: "related"
                PointHandler {
                    objectName: "relatedChromePress"
                    onActiveChanged: if (!active && app.relatedOpen && !app.marginKeys) { app.marginKeys = true; Qt.callLater(app.restorePanelFocus) }
                }
            }
        }
    }

    // Footer: focus, Aa, the mode, and ? on the left; search, passage, and
    // version in the center; the Margin's panels on the right, in their tabs'
    // order: Notes, Marks, See also, Commentary, and Desk. Buttons in a group sit edge to edge (no gaps). The center stays
    // centered. When cramped, both side groups stack into columns rising from
    // their bottom corners (the corner button stays where it was) and the
    // reader text keeps clear of them; the footer stays one row tall. Really
    // cramped, the columns fold: the right into "…", which lists the left's
    // too, but for the mode. The reader keeps the footer row inside
    // floatingSafety.
    // Focus mode keeps the footer but shows only the focus button. The pointer
    // on the footer reveals the rest at once, where they always sit (their
    // clicks wait 300 ms, so a click aimed at the focus button or the text is
    // not caught by a button that just appeared); keyboard focus entering the
    // footer reveals it too.
    property bool footerHoverRevealed: false
    readonly property bool footerFocused: !!activeFocusItem && activeFocusItem.footerButton === true
    readonly property bool footerQuiet: bible.focusMode && !footerHoverRevealed && !footerFocused
    readonly property bool footerGuard: footerGuardTimer.running
    Timer { id: footerGuardTimer; interval: 300 }
    // Hiding waits briefly: moving between the zone and a button (or two
    // buttons) passes through a frame where neither reports the pointer.
    Timer { id: footerHideTimer; objectName: "footerHideTimer"; interval: 200; onTriggered: app.footerHoverRevealed = false }
    // The pointer is on the footer: its zone, or a (revealed) button over it.
    function footerHovered() {
        let hovered = footerZone.containsMouse
        for (const group of [leftActions, locationControls, floatingActions])
            for (const child of group.children) if (child.footerButton === true && child.hovered) hovered = true
        return hovered
    }
    function updateFooterHover() {
        const hovered = footerHovered()
        if (hovered || footerHoverHeld) wakeFooter()
        if (hovered) footerHideTimer.stop()
        if (hovered && bible.focusMode && !footerHoverRevealed) { footerHoverRevealed = true; footerGuardTimer.restart() }
        else if (!hovered) { if (footerHoverRevealed && !footerHideTimer.running) footerHideTimer.restart() }
    }
    function footerFocusChanged() { if (footerFocused) footerGuardTimer.stop() }
    readonly property real footerMargin: 16 * controlScale
    // Clearance between reader text and a stacked column.
    readonly property real footerGap: 4 * controlScale
    readonly property real footerButton: 40 * controlScale
    readonly property real footerGroupGap: 24 * controlScale
    readonly property int footerRightCount: bible.ready ? 5 : 0
    // The left group: focus, Aa, the mode, and Keybindings (Keybindings alone
    // before a version is installed).
    readonly property int footerLeftCount: bible.ready ? 4 : 1
    readonly property real footerLeftFull: footerLeftCount * footerButton
    readonly property real footerRightFull: footerRightCount * footerButton
    // The folds read a long reference's width, not the passage shown, so
    // nothing in the footer or the reader moves as the passage's name
    // changes length (a longer one elides).
    TextMetrics { id: footerPassageMeasure; font: passageControl.font; text: "2 Thessalonians 3:16–18" }
    readonly property real footerCenterFull: searchControl.implicitWidth
        + Math.ceil(footerPassageMeasure.advanceWidth + passageControl.leftPadding + passageControl.rightPadding) + 1
        + (bible.ready ? versionControl.implicitWidth : 0)
    readonly property real footerAvailable: stageWidth - 2 * footerMargin
    readonly property bool footerStacked: footerCenterFull + 2 * Math.max(footerLeftFull, footerRightFull) + 2 * footerGroupGap > footerAvailable
    // Stacked, each side keeps one button's width beside the center.
    readonly property real footerSideReserve: footerButton + footerGroupGap
    readonly property real footerPassageMin: 96 * controlScale
    readonly property real footerCenterMin: searchControl.implicitWidth + footerPassageMin + (bible.ready ? versionControl.implicitWidth : 0)
    // The passage elides first; the columns fold only when it would drop
    // below footerPassageMin between them, or where a window is too short
    // for them under the chapter buttons (at their lowest, focus mode's).
    readonly property bool footerCollapsed: footerStacked && bible.ready
        && (footerCenterMin + 2 * footerSideReserve > footerAvailable
            || height - footerMargin - Math.max(footerLeftFull, footerRightFull) < (height + chapterNavSize) / 2 + footerGap)
    // Folded, the left group keeps the mode (and, in focus mode, its button).
    readonly property bool footerShowsHelp: !footerCollapsed
    readonly property bool footerShowsText: bible.ready && !footerCollapsed
    readonly property bool footerShowsFocus: bible.ready && (!footerCollapsed || focusLayout)
    readonly property real footerHeight: footerButton
    // Room the reader text leaves at each edge for a stacked column.
    readonly property real footerSideInset: footerStacked && !footerCollapsed && bible.ready && !focusLayout
        ? footerButton + footerMargin + 2 * footerGap : 0
    // The ribbon and its chapter ("Mark 5") after the passage, away from it, only where it fits
    // without folding anything else (r and the palette still reach it).
    readonly property bool footerShowsRibbon: bible.ready && !!bible.ribbon.versionId && !ribbonHere && !footerStacked
        && footerCenterFull + ribbonControl.implicitWidth + 2 * Math.max(footerLeftFull, footerRightFull) + 2 * footerGroupGap <= footerAvailable
    function footerPanelEntries() {
        const ready = bible.ready && !bible.busy
        return [
            footerShowsFocus ? null : { id: "focus", text: "Focus mode", shortcut: menuKey("focus"), enabled: ready, run: function() { app.runCommand("focus") } },
            footerShowsText ? null : { id: "text", text: "Text and layout (Aa)", enabled: ready, run: function() { app.toggleTextPopover() } },
            footerShowsHelp ? null : { id: "help", text: "Keybindings", shortcut: menuKey("help"), enabled: ready, run: function() { app.runCommand("help") } },
            { id: "notes", text: "Notes", shortcut: menuKey("notes"), enabled: ready, run: function() { app.openMarginPanel("notes") } },
            { id: "annotations", text: "Marks", shortcut: menuKey("annotations"), enabled: ready, run: function() { app.openMarginPanel("annotations") } },
            { id: "related", text: "See also", shortcut: menuKey("related"), enabled: ready && hasSelection, run: function() { app.openMarginPanel("related") } },
            { id: "commentary", text: "Commentary", shortcut: menuKey("commentary"), enabled: ready, run: function() { app.openMarginPanel("commentary") } },
            { id: "desk", text: "Desk", shortcut: menuKey("desk"), enabled: ready, run: function() { app.openMarginPanel("desk") } }
        ].filter(function(entry) { return !!entry })
    }
    // At rest (some seconds of reading with the pointer still), the footer
    // steps back to a third of its strength; the pointer moving, a mode, a
    // pending key, a toast, or the keyboard on one of its buttons brings it
    // back at once. Verse steps do not: reading leaves it at rest.
    readonly property bool modeTakesFooter: ["pending", "characters", "visual"].includes(headerMode) && !findPromptOpen
    property bool footerAwake: true
    readonly property bool footerHeld: headerMode.length > 0 || findPromptOpen || toastFrame.shown || modalOpen || footerHasFocus() || footerHoverHeld
        || !bible.ready || bible.focusMode
    readonly property real footerRestOpacity: footerAwake || footerHeld ? 1 : 0.38
    function footerHasFocus() { const item = app.activeFocusItem; return !!item && item.footerButton === true }
    // (While the pointer rests on one of its buttons, it stays.)
    property bool footerHoverHeld: false
    function wakeFooter() { footerAwake = true; footerRestTimer.restart(); footerHoverHeld = footerHovered() }
    Timer { id: footerRestTimer; objectName: "footerRestTimer"; interval: 4000; running: true; onTriggered: app.footerAwake = false }
    // Under the footer's buttons: the pointer moving along the window's
    // foot wakes it (clicks and the wheel pass to the text beneath).
    MouseArea {
        objectName: "footerWakeZone"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.rightMargin: app.chromeDock
        anchors.bottom: parent.bottom
        height: app.footerHeight + 2 * app.footerMargin
        visible: bible.ready && !bible.focusMode
        acceptedButtons: Qt.NoButton
        hoverEnabled: true
        onPositionChanged: app.wakeFooter()
        onWheel: function(wheel) { wheel.accepted = false }
    }
    // Hover only (no buttons): clicks fall through to the text beneath.
    MouseArea {
        id: footerZone
        objectName: "footerZone"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.rightMargin: app.chromeDock
        anchors.bottom: parent.bottom
        height: app.footerHeight + 2 * app.footerMargin
        visible: bible.ready && bible.focusMode && !app.findPromptOpen
        acceptedButtons: Qt.NoButton
        hoverEnabled: true
        onContainsMouseChanged: app.updateFooterHover()
        // The wheel scrolls the reader beneath.
        onWheel: function(wheel) { wheel.accepted = false }
    }
    // Focus, text and layout (Aa), the mode, then Keybindings: one row, or a
    // column when cramped, the first in the corner and the rest above it, so
    // the corner button stays put (as the right group's does).
    Item {
        id: leftActions
        objectName: "leftActions"
        visible: !app.modeTakesFooter
        opacity: app.footerRestOpacity
        Behavior on opacity { NumberAnimation { duration: app.fadeMs } }
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: app.footerMargin
        readonly property var shown: [app.footerShowsFocus, app.footerShowsText, bible.ready, app.footerShowsHelp]
        // How many of the buttons before this one show: its place along the row, or up the column.
        function place(slot) { return shown.slice(0, slot).filter(Boolean).length }
        readonly property int count: place(shown.length)
        width: app.footerButton * (app.footerStacked ? Math.min(1, count) : count)
        height: app.footerButton * (app.footerStacked ? count : Math.min(1, count))
        FloatingButton {
            id: focusControl
            objectName: "focusControl"
            x: app.footerStacked ? 0 : leftActions.place(0) * width
            y: leftActions.height - (app.footerStacked ? leftActions.place(0) + 1 : 1) * height
            glyph: "focus"
            // The one footer button focus mode always shows.
            persistent: true
            selected: bible.focusMode
            visible: app.footerShowsFocus
            available: !bible.busy && !app.modalOpen && app.actionAvailable("focus")
            label: bible.focusMode ? "Focus mode · leave" : "Focus mode"
            keys: app.keyText("focus")
            onClicked: { app.runCommand("focus"); app.readerFocus() }
        }
        FloatingButton {
            id: textControl
            objectName: "textControl"
            x: app.footerStacked ? 0 : leftActions.place(1) * width
            y: leftActions.height - (app.footerStacked ? leftActions.place(1) + 1 : 1) * height
            glyph: "text"
            selected: textPopover.visible
            visible: app.footerShowsText
            available: !bible.busy && !app.modalOpen
            label: "Text size and layout"
            onClicked: app.toggleTextPopover()
        }
        FloatingButton {
            id: modeControl
            objectName: "modeControl"
            x: app.footerStacked ? 0 : leftActions.place(2) * width
            y: leftActions.height - (app.footerStacked ? leftActions.place(2) + 1 : 1) * height
            glyph: app.charMode ? "characters" : app.verseMode ? "visual" : "normal"
            selected: app.verseMode || app.charMode
            visible: bible.ready
            available: !bible.busy && !app.modalOpen
            label: app.charMode ? "Character selection · leave" : app.verseMode ? "Verse selection · leave" : "Verse selection"
            keys: app.charMode ? KeyNotation.format("Escape") : app.keyText("visual")
            onClicked: {
                if (app.charMode) app.endCharMode()
                else app.setVisualMode(!app.verseMode)
                app.readerFocus()
            }
        }
        FloatingButton {
            objectName: "helpControl"
            x: app.footerStacked ? 0 : leftActions.place(3) * width
            y: leftActions.height - (app.footerStacked ? leftActions.place(3) + 1 : 1) * height
            glyph: "help"
            label: "Keybindings"
            keys: app.keyText("help")
            visible: app.footerShowsHelp
            available: !bible.busy && !app.modalOpen
            onClicked: app.openHelpHere()
        }
    }
    // A mode's keys (ModeHeader), one at a time, the most pressing, in the
    // footer's row, so nothing covers the text and nothing moves. A
    // keyboard mode (a pending key, characters, verses) takes the whole row
    // while it lasts: its chip, the passage, its keys; the footer's buttons
    // come back when it ends. What lasts (a range, as an opened passage
    // leaves one; find's matches; Follow) keeps to the room between the
    // left buttons and the passage.
    Item {
        id: modeHeaders
        objectName: "modeHeaders"
        anchors.bottom: parent.bottom
        anchors.bottomMargin: app.footerMargin
        x: app.modeTakesFooter ? app.footerMargin : leftActions.x + leftActions.width + app.footerGroupGap / 2
        // (A keyboard mode's line shows at once, with a toast: its keys then end before the toast, at the row's middle.)
        readonly property real lead: app.headerMode === "visual" ? visualStatus.leadWidth : app.headerMode === "characters" ? characterStatus.leadWidth : pendingStatus.leadWidth
        width: Math.max(0, (app.modeTakesFooter ? (toastFrame.visible && !toastFrame.raised ? toastFrame.x - app.footerGroupGap : app.stageWidth - app.footerMargin)
            : locationControls.x - app.footerGroupGap / 2) - x)
        height: app.footerHeight
        visible: app.headerMode.length > 0 && !app.findPromptOpen
        opacity: app.modeTakesFooter ? 1 : 1 - toastFrame.opacity
        ModeHeader {
            id: pendingStatus
            objectName: "pendingStatus"
            reference: bible.selectionReference || bible.passage
            names: "pending"
            width: parent.width
            visible: app.headerMode === "pending"
            title: app.zPending ? "z" : app.gPending ? app.verseCount + "g" : app.charMode && app.charPending.length ? app.charPending : app.verseCount
            parts: visible ? app.whichKeyParts() : []
        }
        ModeHeader {
            id: characterStatus
            objectName: "characterStatus"
            leaveTip: "Leave character selection · " + KeyNotation.format("Escape")
            onLeave: { app.endCharMode(); app.readerFocus() }
            reference: bible.selectionReference || bible.passage
            names: "character"
            width: parent.width
            visible: app.headerMode === "characters"
            title: "Characters" + (app.charPending.length ? " · " + app.charPending : "")
                + (app.verseCount.length ? " · " + app.verseCount : "")
            parts: visible ? app.characterHintParts() : []
        }
        ModeHeader {
            id: visualStatus
            objectName: "visualStatus"
            leaveTip: "Leave verse selection · " + app.keyText("visual")
            onLeave: { app.setVisualMode(false); app.readerFocus() }
            reference: bible.selectionReference || bible.passage
            names: "visual"
            width: parent.width
            visible: app.headerMode === "visual"
            title: "Verses" + (app.verseCount.length ? " · " + app.verseCount : "")
            parts: visible ? app.visualHintParts() : []
        }
        ModeHeader {
            id: rangeStatus
            objectName: "rangeStatus"
            names: "range"
            width: parent.width
            visible: app.headerMode === "range"
            title: "Range"
            parts: visible ? app.rangeHintParts() : []
        }
        ModeHeader {
            id: findStatus
            objectName: "findStatus"
            names: "find"
            width: parent.width
            visible: app.headerMode === "find"
            title: "/" + app.acceptedSearchQuery
            parts: visible ? app.findHintParts() : []
        }
        ModeHeader {
            id: followStatus
            objectName: "followStatus"
            names: "follow"
            width: parent.width
            visible: app.headerMode === "follow"
            title: "Following " + app.followPartner
            parts: visible ? app.followHintParts() : []
        }
    }
    Row {
        id: locationControls
        objectName: "locationControls"
        anchors.bottom: parent.bottom
        anchors.bottomMargin: app.footerMargin
        x: (app.width - app.chromeDock) / 2 - width / 2
        readonly property real availableWidth: Math.max(0, app.stageWidth - 2 * (Math.max(leftActions.width, floatingActions.width) + app.footerMargin + app.footerGroupGap))
        readonly property real fixedWidth: searchControl.width + (ribbonControl.visible ? ribbonControl.width : 0)
            + (versionControl.visible ? versionControl.width : 0)
        width: Math.min(fixedWidth + passageControl.implicitWidth, availableWidth)
        visible: !app.findPromptOpen && !app.modeTakesFooter
        // (A toast speaks from here for its moment; under it the buttons still take a click.)
        opacity: (1 - toastFrame.opacity) * footerRest.level
        QtObject { id: footerRest; property real level: app.footerRestOpacity; Behavior on level { NumberAnimation { duration: app.fadeMs } } }
        FloatingButton {
            id: searchControl
            objectName: "searchControl"
            glyph: "search"
            label: "Search Bible"
            keys: app.keyText("bibleSearch")
            available: bible.ready && !bible.busy && !app.modalOpen
            onClicked: app.showPaletteMode("search")
        }
        FloatingButton {
            id: passageControl
            objectName: "passageControl"
            width: Math.max(0, locationControls.width - locationControls.fixedWidth)
            text: bible.ready ? (bible.selectionReference || bible.passage) : "Open a passage"
            // A click on the chapter lists the book's chapters; on the rest, the passage palette.
            readonly property var crumb: app.passageCrumb(text)
            label: (app.hasSelection ? bible.selectionReference : bible.passage) + " · Open passage"
            keys: app.keyText("books")
            available: !bible.busy && !app.modalOpen
            TextMetrics { id: crumbBook; font: passageControl.font; text: passageControl.crumb.bookText }
            TextMetrics { id: crumbChapter; font: passageControl.font; text: passageControl.crumb.chapterText }
            TextMetrics { id: crumbAll; font: passageControl.font; text: passageControl.crumb.plain }
            // Which part the last press was on: "book", "chapter", or "" (the verse, or the keyboard).
            function pressedPart() {
                if (!crumb.plain.length || !pressed && !hovered) return ""
                const x = pressX - (width - crumbAll.advanceWidth) / 2
                return x < 0 || x > crumbAll.advanceWidth ? "" : x < crumbBook.advanceWidth ? "book" : x < crumbChapter.advanceWidth ? "chapter" : ""
            }
            onClicked: {
                if (pressedPart() === "chapter") app.runCommand("chapterList")
                else app.openPalette(false)
            }
        }
        FloatingButton {
            id: ribbonControl
            objectName: "ribbonControl"
            text: bible.ribbon.chapterReference || ""
            leading: "ribbon"
            label: "Back to the ribbon · " + (bible.ribbon.reference || "")
            keys: app.keyText("ribbon")
            visible: app.footerShowsRibbon
            available: !bible.busy && !app.modalOpen
            onClicked: app.runCommand("ribbon")
            // A right click: back, move it here, or remove it.
            TapHandler {
                acceptedButtons: Qt.RightButton
                onTapped: function(eventPoint) { app.openRibbonMenu(eventPoint.scenePosition.x, eventPoint.scenePosition.y) }
            }
        }
        FloatingButton {
            id: versionControl
            objectName: "versionControl"
            width: Math.min(implicitWidth, locationControls.availableWidth * 0.4)
            text: bible.versionAbbreviation + (app.following ? " ⇄ " + app.followPartner : "")
            label: bible.edition + (app.following ? ", following " + app.followPartner : "") + " · Switch version"
            keys: app.keyText("switchVersion")
            visible: bible.ready
            available: !bible.busy && !app.modalOpen
            onClicked: app.openVersions(false)
            // A right click: the version, a version beside, or no longer following.
            TapHandler {
                acceptedButtons: Qt.RightButton
                onTapped: function(eventPoint) { app.openVersionButtonMenu(eventPoint.scenePosition.x, eventPoint.scenePosition.y) }
            }
        }
    }
    Grid {
        id: floatingActions
        objectName: "floatingActions"
        visible: !app.modeTakesFooter
        opacity: app.footerRestOpacity
        Behavior on opacity { NumberAnimation { duration: app.fadeMs } }
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: app.footerMargin
        anchors.rightMargin: app.footerMargin + app.chromeDock
        spacing: 0
        // One row, or a column bottom-aligned in the corner when cramped.
        columns: app.footerStacked ? 1 : 7
        readonly property bool expanded: bible.ready && !app.footerCollapsed
        FloatingButton {
            objectName: "notesControl"
            visible: floatingActions.expanded
            glyph: "notes"
            selected: app.notesOpen
            label: "Notes"
            keys: app.keyText("notes")
            available: bible.ready && !bible.busy && !app.modalOpen
            onClicked: app.openMarginPanel("notes")
        }
        FloatingButton {
            objectName: "savedControl"
            visible: floatingActions.expanded
            glyph: "marks"
            selected: app.marksOpen
            label: "Marks"
            keys: app.keyText("annotations")
            available: bible.ready && !bible.busy && !app.modalOpen
            onClicked: app.openMarginPanel("annotations")
        }
        FloatingButton {
            objectName: "relatedControl"
            glyph: "study"
            selected: app.relatedOpen
            visible: floatingActions.expanded
            available: bible.ready && !bible.busy && !app.modalOpen
            label: "See also"
            keys: app.keyText("related")
            onClicked: app.openMarginPanel("related")
        }
        FloatingButton {
            objectName: "commentaryControl"
            glyph: "commentary"
            selected: app.commentaryOpen
            visible: floatingActions.expanded
            available: bible.ready && !bible.busy && !app.modalOpen
            label: "Commentary"
            keys: app.keyText("commentary")
            onClicked: app.openMarginPanel("commentary")
        }
        FloatingButton {
            objectName: "deskControl"
            visible: floatingActions.expanded
            glyph: "desk"
            selected: app.deskOpen
            label: "Desk"
            keys: app.keyText("desk")
            available: bible.ready && !bible.busy && !app.modalOpen
            onClicked: app.openMarginPanel("desk")
        }
        FloatingButton {
            id: footerMore
            objectName: "footerMore"
            visible: bible.ready && app.footerCollapsed
            glyph: "more"
            label: "Panels"
            available: bible.ready && !bible.busy && !app.modalOpen
            onClicked: {
                const p = footerMore.mapToItem(null, 0, 0)
                const entries = app.footerPanelEntries()
                contextMenu.show("footer", entries, p.x, p.y - entries.length * 30 * app.scale - 8 * app.scale)
            }
        }
    }

    // Aa: text size, line height, and layout at hand, docked above the left
    // footer group (beside it while it is a column). The keyboard stays in
    // the reader (these all have keys), and it never covers the text: while
    // it is open the reader's view ends above it (textPopoverReserve). Aa,
    // esc, a click outside it, focus mode, or any panel or dialog closes it.
    function toggleTextPopover() {
        if (textPopover.visible) { textPopover.close(); return }
        if (modalOpen || !bible.ready) { rejected(); return }
        textPopover.open()
    }
    readonly property real textPopoverReserve: textPopover.visible ? Math.max(0, height - textPopover.y + 6 * scale) : 0
    onModalOpenChanged: if (modalOpen && textPopover.visible) textPopover.close()
    onFocusLayoutChanged: if (focusLayout && textPopover.visible) textPopover.close()
    // A click anywhere outside Aa only closes it, as for menus; a right-click
    // falls through, opening its menu there, and so does a click on Aa's own
    // button, which closes it as a button does. The wheel still scrolls the
    // text beneath.
    MouseArea {
        id: textPopoverOutside
        objectName: "textPopoverOutside"
        parent: Overlay.overlay
        anchors.fill: parent
        z: textPopover.z - 0.5
        visible: textPopover.visible
        acceptedButtons: Qt.AllButtons
        onPressed: function(mouse) {
            const onAa = textControl.contains(textControl.mapFromItem(textPopoverOutside, mouse.x, mouse.y))
            if (!onAa) textPopover.close()
            mouse.accepted = !onAa && mouse.button !== Qt.RightButton
        }
    }
    Popup {
        id: textPopover
        objectName: "textPopover"
        parent: Overlay.overlay
        // Over the side panels (popups too), so a click on one is outside Aa.
        z: 900
        modal: false
        dim: false
        focus: false
        closePolicy: Popup.NoAutoClose
        enter: null
        exit: null
        padding: 12 * app.scale
        x: app.footerMargin + (leftActions.height > app.footerButton ? app.footerButton + 6 * app.scale : 0)
        y: app.height - app.footerMargin - app.footerButton - 6 * app.scale - height
        onAboutToHide: menuGhost.release(textPopover, textControl.mapToItem(null, textControl.width / 2, 0))
        background: Rectangle {
            color: desktop.background
            border.color: desktop.border
            radius: Math.min(desktop.cornerRadius, 12 * app.scale)
        }
        contentItem: ColumnLayout {
            spacing: 8 * app.scale
            Accessible.role: Accessible.Pane
            Accessible.name: "Text size, line height, and layout"
            Repeater {
                // [title, smaller, larger, value]
                model: [["Text size", "smaller", "larger"], ["Line height", "lineLess", "lineMore"]]
                delegate: RowLayout {
                    id: stepRow
                    required property var modelData
                    required property int index
                    spacing: 2 * app.scale
                    Label { text: stepRow.modelData[0]; color: desktop.foreground; font.pixelSize: 13 * app.scale; Layout.fillWidth: true; Layout.minimumWidth: 96 * app.scale }
                    QuietButton {
                        objectName: "textPopover:" + stepRow.modelData[1]
                        glyph: "minus"; compact: true
                        keys: app.keyText(stepRow.modelData[1]); tip: "Decrease · " + keys
                        Accessible.name: "Decrease " + stepRow.modelData[0].toLowerCase()
                        enabled: app.actionAvailable(stepRow.modelData[1])
                        onClicked: app.runCommand(stepRow.modelData[1])
                    }
                    Label {
                        objectName: "textPopover:value" + stepRow.index
                        text: stepRow.index === 0 ? app.readerSize : bible.lineHeight.toFixed(1)
                        color: desktop.accent; font.pixelSize: 14 * app.scale
                        horizontalAlignment: Text.AlignHCenter
                        Layout.preferredWidth: 36 * app.scale
                    }
                    QuietButton {
                        objectName: "textPopover:" + stepRow.modelData[2]
                        glyph: "plus"; compact: true
                        keys: app.keyText(stepRow.modelData[2]); tip: "Increase · " + keys
                        Accessible.name: "Increase " + stepRow.modelData[0].toLowerCase()
                        enabled: app.actionAvailable(stepRow.modelData[2])
                        onClicked: app.runCommand(stepRow.modelData[2])
                    }
                }
            }
            RowLayout {
                spacing: 4 * app.scale
                Repeater {
                    model: ["paragraph", "verse", "block"]
                    delegate: QuietButton {
                        id: popoverLayout
                        required property string modelData
                        objectName: "textPopover:" + modelData
                        text: app.readingModeName(modelData)
                        checkable: true
                        autoExclusive: true
                        checked: bible.readingMode === modelData
                        emphasized: checked
                        compact: true
                        Layout.fillWidth: true
                        Layout.minimumWidth: implicitWidth
                        keys: app.keyText("readingMode")
                        tip: app.readingModeName(modelData) + " layout"
                        Accessible.name: text + " layout"
                        leftPadding: 10 + 16 * app.scale + 6 * app.scale
                        implicitWidth: contentItem.implicitWidth + leftPadding + rightPadding
                        onClicked: bible.setReadingMode(modelData)
                        Canvas {
                            objectName: "textPopoverIcon:" + popoverLayout.modelData
                            width: 16 * app.scale
                            height: width
                            x: 10
                            y: (popoverLayout.height - height) / 2
                            property color ink: popoverLayout.emphasized ? desktop.accent : desktop.foreground
                            onInkChanged: requestPaint()
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.scale(width / 24, height / 24)
                                ctx.strokeStyle = ink
                                ctx.lineWidth = 1.8
                                ctx.lineCap = "square"
                                ctx.beginPath()
                                app.paintLayoutGlyph(ctx, popoverLayout.modelData)
                                ctx.stroke()
                            }
                        }
                    }
                }
            }
            FineRule { Layout.fillWidth: true }
            QuietButton {
                objectName: "textPopover:settings"
                text: "Settings…"; compact: true
                keys: app.keyText("settings"); tip: "All settings · " + keys
                Layout.alignment: Qt.AlignRight
                onClicked: { textPopover.close(); app.runCommand("settings") }
            }
        }
    }
    // While the find prompt is open, a click in the reader accepts the current
    // match and closes the prompt (or cancels when nothing matches); the click
    // itself selects nothing.
    MouseArea {
        objectName: "findClickCatcher"
        anchors.fill: parent
        visible: app.findPromptOpen
        acceptedButtons: Qt.AllButtons
        onPressed: app.acceptFindByClick()
        onWheel: function(wheel) { wheel.accepted = false }
    }
    ChapterFind {
        id: chapterFind
        objectName: "chapterFind"
        fadeDuration: app.reduceMotion ? 0 : 85
        anchors.bottom: parent.bottom
        anchors.bottomMargin: app.footerMargin + (app.footerHeight - height) / 2
        width: Math.max(160 * app.scale, Math.min(640 * app.scale, locationControls.availableWidth))
        x: (app.width - app.chromeDock) / 2 - width / 2
        theme: desktop
        uiScale: app.scale
        matchIndex: app.searchMatchIndex
        matchCount: app.searchMatches.length
        error: app.searchError
        onPreview: function(query) { app.previewChapterFind(query) }
        onAccepted: function(query) { app.acceptChapterFind(query) }
        onCanceled: app.cancelChapterFind()
        onRejected: sounds.play("error")
        onTextMenu: function(field, position) { app.openTextMenu(field, position) }
    }
    ModalCard {
        id: versionDialog
        objectName: "versionDialog"
        property bool removing: false
        property int step: 0
        property var chosen: null
        property bool removeAnnotations: false
        property bool addPending: false
        readonly property real uiScale: Math.min(app.scale, Math.max(1, (app.height - 48) / 270))
        height: Math.min(540 * app.scale, app.height - 48)
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { versionSearch.forceActiveFocus() }
        onClosed: {
            const add = addPending
            addPending = false
            chosen = null
            if (add) Qt.callLater(function() { app.runCommand("import") })
            else app.restorePanelFocus()
        }
        contentItem: ColumnLayout {
            spacing: 12 * versionDialog.uiScale
            Keys.onPressed: function(event) { app.versionKey(event) }
            Label {
                objectName: "versionTitle"
                text: !versionDialog.removing ? "Versions"
                    : versionDialog.step === 0 ? "Remove version"
                    : versionDialog.step === 1 ? "Remove annotations too?" : "Confirm removal"
                color: desktop.foreground; font.pixelSize: 15 * versionDialog.uiScale; font.weight: Font.Medium
                Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom; wrapMode: Text.Wrap
            }
            RowLayout {
                visible: versionDialog.step === 0
                Layout.fillWidth: true
                spacing: 8 * versionDialog.uiScale
                TextField {
                    id: versionSearch
                    ContextMenu.menu: null
                    ContextMenu.onRequested: function(position) { app.openTextMenu(versionSearch, position) }
                    objectName: "versionSearch"
                    enabled: !bible.busy
                    Layout.fillWidth: true
                    implicitHeight: Math.round(42 * versionDialog.uiScale)
                    placeholderText: "Search versions…"
                    font.pixelSize: 15 * versionDialog.uiScale
                    selectByMouse: true
                    padding: 10 * versionDialog.uiScale
                    background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.surface; border.color: versionSearch.activeFocus ? desktop.accent : desktop.border }
                    onTextChanged: { versionResults.currentIndex = 0; versionResults.positionViewAtBeginning() }
                    Keys.onPressed: function(event) { app.versionKey(event) }
                    KeyNavigation.tab: versionAdd.visible ? versionAdd : versionResults
                    Accessible.name: "Search installed versions"
                }
                QuietButton {
                    id: versionAdd
                    objectName: "versionAdd"
                    glyph: "plus"
                    glyphSize: 18 * versionDialog.uiScale
                    keys: app.keyText("addVersion")
                    tip: "Add version · " + keys
                    Accessible.name: "Add version"
                    visible: !versionDialog.removing
                    enabled: !bible.busy
                    Layout.preferredWidth: versionSearch.implicitHeight
                    Layout.preferredHeight: versionSearch.implicitHeight
                    onClicked: app.addVersionFromPicker()
                    Keys.onPressed: function(event) { app.versionKey(event) }
                    KeyNavigation.tab: versionResults
                }
            }
            ListView {
                id: versionResults
                KineticScroll { animated: !app.reduceMotion }
                objectName: "versionResults"
                visible: versionDialog.step < 2
                enabled: !bible.busy
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 3 * versionDialog.uiScale
                model: app.versionEntries()
                onModelChanged: currentIndex = count ? Math.max(0, Math.min(currentIndex, count - 1)) : -1
                Keys.onPressed: function(event) { app.versionKey(event) }
                ScrollBar.vertical: OverlayScrollbar { objectName: "versionScrollbar" }
                delegate: ItemDelegate {
                    id: versionEntry
                    required property var modelData
                    required property int index
                    objectName: "versionEntry" + index
                    width: versionResults.width - app.scrollGutter(versionResults)
                    height: versionEntryContent.implicitHeight + 20 * versionDialog.uiScale
                    highlighted: ListView.isCurrentItem
                    onClicked: { versionResults.currentIndex = index; versionResults.forceActiveFocus(); app.acceptVersion() }
                    Keys.onPressed: function(event) { app.versionKey(event) }
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        onTapped: function(eventPoint) { app.openVersionMenu(versionEntry.index, eventPoint.scenePosition.x, eventPoint.scenePosition.y) }
                    }
                    background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: versionEntry.highlighted ? app.tint(desktop.accent, 0.11) : versionEntry.hovered ? desktop.surface : "transparent" }
                    // One band a row: the abbreviation, the name, then what it is now.
                    contentItem: RowLayout {
                        id: versionEntryContent
                        spacing: 10 * versionDialog.uiScale
                        Label {
                            objectName: "versionAbbreviation" + versionEntry.index
                            text: versionEntry.modelData.abbreviation || ""
                            textFormat: Text.PlainText; elide: Text.ElideRight
                            color: versionEntry.highlighted ? desktop.accent : desktop.foreground
                            font.pixelSize: 13 * versionDialog.uiScale; font.weight: Font.Medium
                            Layout.preferredWidth: Math.round(52 * versionDialog.uiScale)
                        }
                        Label {
                            text: versionEntry.modelData.name
                            textFormat: Text.PlainText
                            color: desktop.foreground; font.pixelSize: 14 * versionDialog.uiScale
                            Layout.fillWidth: true; wrapMode: Text.Wrap
                        }
                        Label {
                            objectName: "versionStatus" + versionEntry.index
                            text: versionEntry.modelData.hint || [versionEntry.modelData.active ? "reading" : "",
                                app.wantsReimport(versionEntry.modelData) ? "update" : ""].filter(function(part) { return part.length }).join(" · ")
                            textFormat: Text.PlainText
                            color: !versionEntry.modelData.hint && versionEntry.modelData.active ? desktop.accent : desktop.muted
                            font.pixelSize: 11 * versionDialog.uiScale
                            horizontalAlignment: Text.AlignRight
                            Layout.maximumWidth: versionEntry.width * 0.5; wrapMode: Text.Wrap
                        }
                        RowMore {
                            objectName: "versionMore" + versionEntry.index
                            visible: !versionDialog.removing && versionDialog.step === 0
                            shown: versionEntry.hovered || versionEntry.highlighted
                            onMenuRequested: function(sceneX, sceneY) { app.openVersionMenu(versionEntry.index, sceneX, sceneY) }
                        }
                    }
                }
                Label {
                    objectName: "versionEmpty"
                    anchors.centerIn: parent
                    width: parent.width
                    text: bible.busy ? "Please wait…" : bible.versions.length ? "No matching versions" : "No versions installed. Add version to begin."
                    visible: versionResults.count === 0 || bible.busy
                    color: desktop.muted; font.pixelSize: 13 * versionDialog.uiScale
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                }
            }
            OverlayScrollView {
                id: versionSummaryScroll
                objectName: "versionSummaryScroll"
                visible: versionDialog.step === 2
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true
                Label {
                    objectName: "versionSummary"
                    width: versionSummaryScroll.availableWidth
                    text: versionDialog.chosen ? "Remove " + versionDialog.chosen.name + " (" + versionDialog.chosen.abbreviation + ") from this library?\n\n"
                        + (versionDialog.removeAnnotations ? "Delete its notes, highlights, and tags. This cannot be undone."
                            : "Keep its notes, highlights, and tags. They will reconnect when the same version is reimported.")
                        + "\n\n" + (bible.versions.length === 1 ? "The library will be empty. You can add a version again at any time." : "Other installed versions remain available.")
                        + " Your settings and source JSON files are kept." : ""
                    textFormat: Text.PlainText
                    color: desktop.foreground; font.pixelSize: 14 * versionDialog.uiScale; wrapMode: Text.Wrap
                }
            }
            Label {
                objectName: "versionError"
                text: bible.error
                visible: text.length > 0
                color: desktop.error; font.pixelSize: 12 * versionDialog.uiScale
                Layout.fillWidth: true; wrapMode: Text.Wrap
            }
            FineRule { Layout.fillWidth: true }
            // One footer line: the list's keys, then the current row's action.
            RowLayout {
                Layout.fillWidth: true
                spacing: 4 * versionDialog.uiScale
                HintRow {
                    objectName: "versionHints"
                    theme: desktop
                    parts: app.versionHintParts()
                    pixelSize: 11 * versionDialog.uiScale
                    Layout.fillWidth: true
                }
                QuietButton {
                    id: versionBack
                    objectName: "versionBack"
                    font.pixelSize: 13 * versionDialog.uiScale
                    implicitHeight: 38 * versionDialog.uiScale
                    text: "Back"
                    visible: versionDialog.step > 0
                    enabled: !bible.busy
                    onClicked: app.backVersion()
                    Keys.onPressed: function(event) { app.versionKey(event) }
                }
                QuietButton {
                    id: versionCancel
                    objectName: "versionCancel"
                    font.pixelSize: 13 * versionDialog.uiScale
                    implicitHeight: 38 * versionDialog.uiScale
                    text: "Cancel"
                    onClicked: versionDialog.close()
                    Keys.onPressed: function(event) { app.versionKey(event) }
                }
                QuietButton {
                    id: versionNext
                    objectName: "versionNext"
                    font.pixelSize: 13 * versionDialog.uiScale
                    implicitHeight: 38 * versionDialog.uiScale
                    text: versionDialog.step === 2 ? "Confirm" : versionDialog.removing ? "Next" : "Switch"
                    keys: KeyNotation.format("Return")
                    emphasized: true
                    enabled: !bible.busy && (versionDialog.step === 2 || versionResults.count > 0)
                    onClicked: { versionNext.forceActiveFocus(); app.acceptVersion() }
                    Keys.onPressed: function(event) { app.versionKey(event) }
                }
            }
        }
    }

    ModalCard {
        id: passagePalette
        objectName: "passagePalette"
        escCap: false
        property string pendingAction: ""
        property bool navigated: false
        closePolicy: Popup.CloseOnPressOutside
        width: Math.min(720 * app.scale, app.width - 48)
        height: Math.min(560 * app.scale, app.height - 48)
        padding: 16
        Shortcut { sequence: "Tab"; enabled: passagePalette.visible && !contextMenu.visible; onActivated: app.cyclePaletteMode(1) }
        Shortcut { sequence: "Shift+Tab"; enabled: passagePalette.visible && !contextMenu.visible; onActivated: app.cyclePaletteMode(-1) }
        Shortcut {
            sequences: ["Menu", "Shift+F10"]
            enabled: passagePalette.visible && !contextMenu.visible && paletteResults.currentIndex >= 0 && !!app.paletteRowMenu(paletteResults.model[paletteResults.currentIndex])
            onActivated: { const p = app.sceneRowPoint(paletteResults.currentItem); app.openSearchMenu(paletteResults.currentIndex, p.x, p.y) }
        }
        // Fades in with input focus already live (ModalCard); closes at once.
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { app.loadRecentCommands(); referenceInput.forceActiveFocus() }
        onAboutToHide: {
            if (!app.paletteCleared) app.rememberPalette()
            // A search that found something is a recent search, a result opened or not
            // (kept as the palette closes, so not each word on the way to it).
            if (app.paletteTextMode && app.paletteSearchCurrent && app.submittedSearchQuery.length && bible.searchResultCount > 0)
                bible.recordQuery(app.submittedSearchQuery)
        }
        onClosed: {
            let action = pendingAction
            pendingAction = ""
            if (action) Qt.callLater(function() { app.runCommand(action) })
            else if (navigated) app.readerFocus()
            else app.restorePanelFocus()
            navigated = false
        }
        contentItem: ColumnLayout {
            spacing: 12
            Keys.onEscapePressed: app.escapePalette()
            Keys.onLeftPressed: function(event) {
                event.accepted = !app.paletteTextMode && (app.paletteBook > 0 || app.paletteHistory) && event.modifiers === Qt.NoModifier
                if (event.accepted) app.backToBooks()
            }
            Item {
                Layout.fillWidth: true
                implicitHeight: referenceInput.implicitHeight
                TextField {
                    id: referenceInput
                    ContextMenu.menu: null
                    ContextMenu.onRequested: function(position) { app.openTextMenu(referenceInput, position) }
                    objectName: "referenceInput"
                    anchors.fill: parent
                    implicitHeight: 38 * app.scale
                    font.pixelSize: 15 * app.scale
                    color: desktop.foreground
                    placeholderText: app.paletteBook ? app.paletteBookName + " — chapter, or chapter:verse" : "John 3:16–18, / text, or > command"
                    placeholderTextColor: desktop.muted
                    selectByMouse: true
                    leftPadding: 14
                    rightPadding: 14
                    background: Rectangle { color: desktop.surface; radius: Math.min(desktop.cornerRadius, width / 2, height / 2); border.color: referenceInput.activeFocus ? app.tint(desktop.accent, 0.65) : desktop.border }
                    onTextChanged: {
                        app.paletteCleared = false; app.paletteArrowUsed = false
                        app.scheduleBibleSearch(); paletteResults.currentIndex = 0; paletteChapters.currentIndex = 0
                    }
                    Keys.onPressed: function(event) {
                        if (app.paletteListKey(event)) return
                        const mode = event.modifiers === Qt.ControlModifier
                            ? ({ [Qt.Key_K]: "books", [Qt.Key_H]: "history", [Qt.Key_Slash]: "bibleSearch", [Qt.Key_Space]: "commands" })[event.key] : undefined
                        if (mode) { event.accepted = true; app.runCommand(mode); return }
                        if ((event.text === "/" || event.text === ">")
                                && (!text.length || selectedText === text)) {
                            text = event.text + " "; cursorPosition = text.length
                            event.accepted = true
                        } else if (event.key === Qt.Key_Backspace && event.modifiers === Qt.NoModifier
                                && (text === "/ " || text === "> ") && cursorPosition === 2 && !selectedText.length) {
                            text = ""; event.accepted = true
                        } else if (event.key === Qt.Key_Backspace && event.modifiers === Qt.NoModifier
                                && !text.length && (app.paletteBook > 0 || app.paletteHistory)) {
                            // Backspace with nothing typed steps back from a book's chapters or History.
                            app.backToBooks(); event.accepted = true
                        } else if (event.key === Qt.Key_Delete && event.modifiers === Qt.NoModifier && !app.paletteHistory
                                && !app.paletteTextMode && !text.length && app.paletteRemovable(paletteResults.model[paletteResults.currentIndex])) {
                            // On Continue or a recent passage, with nothing typed.
                            event.accepted = true
                            app.removePaletteEntry(paletteResults.model[paletteResults.currentIndex])
                        } else if (event.key === Qt.Key_Delete && app.paletteHistory && !app.paletteTextMode
                                && (event.modifiers === Qt.ShiftModifier || (event.modifiers === Qt.NoModifier
                                    && cursorPosition === text.length && !selectedText.length))) {
                            // In History, delete (where it deletes no text) removes the
                            // chosen passage; shift delete clears History.
                            event.accepted = true
                            const entry = paletteResults.model[paletteResults.currentIndex]
                            if (event.modifiers === Qt.ShiftModifier) app.requestClearHistory()
                            else app.removePaletteEntry(entry)
                        }
                    }
                    // Dim only the recognized prefix, retaining native input,
                    // cursor movement, selection, and horizontal scrolling.
                    Item {
                        parent: referenceInput.parent
                        z: 10
                        // Paint above the native glyph node, clipped to the
                        // padded input viewport as the text scrolls horizontally.
                        anchors.fill: referenceInput
                        anchors.leftMargin: referenceInput.leftPadding
                        anchors.rightMargin: referenceInput.rightPadding
                        clip: true
                        Rectangle {
                            objectName: "palettePrefix"
                            readonly property rect prefixRect: {
                                const text = referenceInput.text
                                const cursor = referenceInput.cursorRectangle
                                return referenceInput.positionToRectangle(0)
                            }
                            x: prefixRect.x
                            y: prefixRect.y + referenceInput.topPadding
                            width: {
                                const text = referenceInput.text
                                const cursor = referenceInput.cursorRectangle
                                return referenceInput.positionToRectangle(1).x - referenceInput.positionToRectangle(0).x
                            }
                            height: prefixRect.height
                            color: desktop.surface
                            visible: (referenceInput.text.startsWith("/") || referenceInput.text.startsWith(">"))
                                && referenceInput.selectionStart === referenceInput.selectionEnd
                            Text {
                                text: referenceInput.text.charAt(0)
                                font: referenceInput.font
                                color: desktop.muted
                            }
                        }
                    }
                    onAccepted: app.acceptPalette()
                    // ctrl ↓ / ctrl ↑ jump between the books of Bible search results.
                    Keys.onDownPressed: function(event) { if (app.paletteTextMode && event.modifiers === Qt.ControlModifier) app.jumpSearchBook(1); else app.paletteRow(1) }
                    Keys.onUpPressed: function(event) { if (app.paletteTextMode && event.modifiers === Qt.ControlModifier) app.jumpSearchBook(-1); else app.paletteRow(-1) }

                    // ← and → move through the chapter grid (← from the first
                    // chapter back to the books); in the book list → opens a
                    // book's chapters and ← steps back. A typed query keeps them
                    // for its caret until the arrows take over.
                    Keys.onLeftPressed: function(event) {
                        // (In History, typed text keeps the arrow for its caret.)
                        event.accepted = !app.paletteTextMode && event.modifiers === Qt.NoModifier && (app.paletteBook > 0 || (app.paletteHistory && !text.length))
                            && selectedText.length === 0 && (!text.length || cursorPosition === 0 || app.paletteArrowUsed)
                        if (!event.accepted) return
                        // (Beside the list, ← from the first column is back in the list.)
                        if (app.paletteChapterGrid && (app.paletteGridInPane ? paletteChapters.currentIndex % app.paletteColumns > 0 : paletteChapters.currentIndex > 0)) app.movePalette(-1)
                        else app.backToBooks()
                    }
                    Keys.onRightPressed: function(event) {
                        let entry = app.paletteList.model[app.paletteList.currentIndex]
                        let browsing = (!text.trim() || /^[1-3]?\s*[A-Za-z ]+$/.test(text.trim()) || (app.paletteBook > 0 && /^\d+$/.test(text.trim())) || text.trim().startsWith(">"))
                            && (app.paletteArrowUsed || (cursorPosition === text.length && selectedText.length === 0))
                        event.accepted = !app.paletteTextMode && event.modifiers === Qt.NoModifier && browsing && !!entry
                        if (!event.accepted) return
                        if (app.paletteChapterGrid) app.movePalette(1)
                        else app.activatePaletteEntry(entry)
                    }
                    Keys.onEscapePressed: app.escapePalette()
                    Accessible.name: "Passage reference, / Bible search, or > command"
                }
            }
            PanelTabs {
                Layout.fillWidth: true
                labels: ["Passage", "Search", "Command"]
                names: ["paletteBooks", "paletteSearch", "paletteCommands"]
                theme: desktop
                uiScale: app.scale
                uniform: true
                enabledTabs: [bible.ready, bible.ready, true]
                currentIndex: referenceInput.text.startsWith(">") ? 2 : app.paletteTextMode ? 1 : 0
                onActivated: index => app.setPaletteMode(["passage", "search", "commands"][index])
            }
            Label {
                objectName: "referencePreview"
                visible: !app.paletteTextMode && !referenceInput.text.trim().startsWith(">") && (referenceInput.text.trim().length > 0 || (app.paletteBook > 0 && !app.paletteGridInPane) || app.paletteHistory)
                text: paletteBack.activeFocus ? "Browse all books" : app.paletteResolution.valid ? app.paletteResolution.reference : app.paletteResolution.error
                color: app.paletteResolution.valid ? desktop.accent : desktop.muted
                wrapMode: Text.Wrap
                Layout.fillWidth: true
                font.pixelSize: 12 * app.scale
            }
            QuietButton {
                id: paletteBack
                objectName: "paletteBack"
                text: "← All books"
                compact: true
                visible: !app.paletteTextMode && ((app.paletteBook > 0 && !app.paletteGridInPane) || app.paletteHistory)
                emphasized: activeFocus
                onClicked: app.backToBooks()
                Keys.onDownPressed: { app.paletteList.currentIndex = -1; app.movePalette(1) }
                // Nothing above Back.
                Keys.onUpPressed: app.rejected()
            }
            GridLayout {
                id: paletteBody
                Layout.fillWidth: true
                Layout.fillHeight: true
                columns: app.palettePaneBeside || app.searchBooksShown ? 2 : 1
                columnSpacing: 12 * app.scale
                rowSpacing: 8 * app.scale
            // Search: the books with matches; a click goes to a book's first line.
            ListView {
                id: searchBooksList
                objectName: "searchBooksList"
                visible: app.searchBooksShown
                Layout.fillHeight: true
                Layout.preferredWidth: Math.round(150 * app.scale)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: app.searchBooksShown ? bible.searchBooks : []
                KineticScroll { animated: !app.reduceMotion }
                // The book of the line the cursor is on.
                readonly property string currentBook: { const entry = app.paletteTextMode && paletteResults.currentIndex >= 0 ? paletteResults.model[paletteResults.currentIndex] : null
                    return entry && entry.text !== undefined ? entry.versionId + ":" + entry.book : "" }
                onCurrentBookChanged: { const at = Array.from(bible.searchBooks).findIndex(function(entry) { return entry.versionId + ":" + entry.book === currentBook })
                    if (at >= 0) positionViewAtIndex(at, ListView.Contain) }
                delegate: Item {
                    id: searchBook
                    required property var modelData
                    required property int index
                    readonly property bool isCurrent: modelData.versionId + ":" + modelData.book === searchBooksList.currentBook
                    objectName: "searchBook:" + index
                    width: searchBooksList.width
                    height: Math.round(28 * app.scale)
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name + ", " + modelData.count + (modelData.count === 1 ? " result" : " results")
                    Accessible.onPressAction: app.searchBookFirst(modelData)
                    RowGround { anchors.fill: parent; current: searchBook.isCurrent; hovered: searchBookMouse.containsMouse; keys: true }
                    Text {
                        x: 10 * app.scale
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - searchBookCount.width - 14 * app.scale
                        text: (bible.searchAllVersions && bible.versions.length > 1 ? searchBook.modelData.versionAbbreviation + " · " : "") + searchBook.modelData.name
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        color: searchBook.isCurrent ? desktop.foreground : desktop.muted
                        font.family: desktop.fontFamily; font.pixelSize: 13 * app.scale
                    }
                    Text {
                        id: searchBookCount
                        anchors.right: parent.right; anchors.rightMargin: 6 * app.scale
                        anchors.verticalCenter: parent.verticalCenter
                        text: searchBook.modelData.count
                        textFormat: Text.PlainText
                        color: searchBook.isCurrent ? desktop.accent : app.tint(desktop.muted, 0.7)
                        font.family: desktop.fontFamily; font.pixelSize: 11 * app.scale
                    }
                    MouseArea {
                        id: searchBookMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: app.searchBookFirst(searchBook.modelData)
                    }
                }
            }
            ColumnLayout {
                visible: !app.paletteChapterGrid || app.paletteGridInPane
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 8 * app.scale
            ListView {
                id: paletteResults
                KineticScroll { animated: !app.reduceMotion }
                objectName: "paletteResults"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 40
                Layout.preferredHeight: Math.min(340 * app.scale, app.height * 0.43)
                clip: true
                model: app.paletteGridInPane ? app.paletteBookRows(Array.from(bible.books), true) : app.paletteChapterGrid ? [] : app.paletteEntries()
                currentIndex: 0
                spacing: 3
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: OverlayScrollbar { objectName: "paletteScrollbar" }
                Keys.onUpPressed: app.movePalette(-1)
                Keys.onDownPressed: app.movePalette(1)
                Keys.onReturnPressed: app.acceptPalette()
                Keys.onEnterPressed: app.acceptPalette()
                delegate: ItemDelegate {
                    id: paletteEntry
                    required property var modelData
                    required property int index
                    // Clear of the overlay scrollbar while it shows.
                    width: paletteResults.width - app.scrollGutter(paletteResults)
                    // History's day (Today, Yesterday, Earlier) heads its first row.
                    readonly property real groupHeight: paletteEntry.modelData.firstOfGroup ? 24 * app.scale : 0
                    // A search result is a concordance line: its match in a column down the list.
                    readonly property bool concordance: app.paletteTextMode && modelData.text !== undefined
                    height: (concordance ? 30 : app.paletteShortRows ? 36 : 44) * app.scale + groupHeight
                    topInset: groupHeight
                    topPadding: groupHeight + verticalPadding
                    // A short row is little higher than its "⋯", which the style's padding would push below the row's middle.
                    Binding { target: paletteEntry; property: "verticalPadding"; value: Math.round((paletteEntry.concordance ? 4 : 7) * app.scale); when: paletteEntry.concordance || app.paletteShortRows }
                    highlighted: ListView.isCurrentItem
                    Label {
                        objectName: "paletteGroup" + paletteEntry.index
                        visible: paletteEntry.groupHeight > 0
                        text: paletteEntry.modelData.group || ""
                        x: 12 * app.scale
                        y: paletteEntry.groupHeight - height - 3 * app.scale
                        color: app.paletteShortRows ? app.tint(desktop.muted, 0.8) : desktop.muted
                        font.pixelSize: (app.paletteShortRows ? 10.5 : 12) * app.scale; font.weight: Font.Medium
                        font.capitalization: app.paletteShortRows ? Font.AllUppercase : Font.MixedCase
                        font.letterSpacing: app.paletteShortRows ? 0.8 * app.scale : 0
                    }
                    // Unavailable rows read muted and stay clickable: a click sounds the error.
                    readonly property bool available: !modelData.action || app.actionAvailable(modelData.action)
                    onClicked: { if (available) app.activatePaletteEntry(modelData); else app.rejected(app.unavailableReason(modelData.action)) }
                    // The rows with a menu: recent searches and passages, the ribbon, and search results.
                    readonly property bool hasMenu: !!modelData.recentQuery || !!modelData.recent || !!modelData.ribbon || app.paletteTextMode
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        enabled: paletteEntry.hasMenu
                        onTapped: function(eventPoint) { app.openSearchMenu(paletteEntry.index, eventPoint.scenePosition.x, eventPoint.scenePosition.y) }
                    }
                    contentItem: ColumnLayout {
                        id: searchResultContent
                        spacing: 6 * app.scale
                        RowLayout {
                            Layout.fillWidth: true
                            Label { visible: !paletteEntry.concordance; text: (app.paletteShortRows && paletteEntry.modelData.label) || paletteEntry.modelData.title || ((paletteEntry.modelData.reference || "") + " · " + (paletteEntry.modelData.versionAbbreviation || "")); textFormat: Text.PlainText; color: paletteEntry.available ? desktop.foreground : desktop.muted; Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 14 * app.scale }
                            Item {
                                id: searchLine
                                objectName: "searchLine" + paletteEntry.index
                                visible: paletteEntry.concordance
                                Layout.fillWidth: true
                                implicitHeight: lineMatch.implicitHeight
                                readonly property var segment: visible ? Array.from(paletteEntry.modelData.displaySegments || [])[0] || null : null
                                // (A line break is one character, as the space that stands for it.)
                                readonly property string words: visible ? String(paletteEntry.modelData.text || "").replace(/\n/g, " ") : ""
                                readonly property string before: segment ? words.slice(0, segment.start) : ""
                                readonly property real referenceWidth: Math.round(Math.max(width * 0.27, 112 * app.scale))
                                readonly property real matchX: referenceWidth + Math.round((width - referenceWidth) * (segment ? 0.4 : 0))
                                readonly property color quiet: paletteEntry.highlighted ? desktop.foreground : desktop.muted
                                Text {
                                    id: lineReference
                                    anchors.baseline: lineMatch.baseline
                                    width: searchLine.referenceWidth - 10 * app.scale
                                    text: (paletteEntry.modelData.reference || "") + (bible.searchAllVersions && bible.versions.length > 1 ? " · " + (paletteEntry.modelData.versionAbbreviation || "") : "")
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    color: paletteEntry.highlighted ? desktop.foreground : desktop.muted
                                    font.family: desktop.fontFamily; font.pixelSize: 12 * app.scale
                                }
                                Text {
                                    objectName: "searchLineBefore" + paletteEntry.index
                                    x: searchLine.referenceWidth
                                    width: Math.max(0, searchLine.matchX - x - (/\s$/.test(searchLine.before) ? 4 * app.scale : 0))
                                    text: searchLine.before.replace(/\s+$/, "")
                                    textFormat: Text.PlainText; elide: Text.ElideLeft; horizontalAlignment: Text.AlignRight
                                    color: searchLine.quiet
                                    font.family: desktop.fontFamily; font.pixelSize: 13 * app.scale
                                }
                                Text {
                                    id: lineMatch
                                    objectName: "searchLineMatch" + paletteEntry.index
                                    x: searchLine.matchX
                                    text: searchLine.segment ? searchLine.words.substr(searchLine.segment.start, searchLine.segment.length) : ""
                                    textFormat: Text.PlainText
                                    color: desktop.accent
                                    font.family: desktop.fontFamily; font.pixelSize: 13 * app.scale; font.weight: Font.DemiBold
                                }
                                Text {
                                    objectName: "searchLineAfter" + paletteEntry.index
                                    x: lineMatch.x + lineMatch.width
                                    width: Math.max(0, parent.width - x)
                                    text: searchLine.segment ? searchLine.words.slice(searchLine.segment.start + searchLine.segment.length) : searchLine.words
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    color: searchLine.quiet
                                    font.family: desktop.fontFamily; font.pixelSize: 13 * app.scale
                                }
                            }
                            Label { visible: !paletteEntry.concordance && !paletteEntry.modelData.action; objectName: paletteEntry.modelData.action ? "" : "paletteHint"; text: (app.paletteShortRows && paletteEntry.modelData.meta) || paletteEntry.modelData.hint || ""; color: desktop.muted; font.pixelSize: 11 * app.scale }
                            // A command: its setting's state, then its keys as keycaps.
                            Row {
                                id: commandHint
                                objectName: "paletteHint" + (paletteEntry.modelData.action || "")
                                visible: !!paletteEntry.modelData.action
                                // (The same as text: what the row says of the command.)
                                readonly property string text: visible ? paletteEntry.modelData.hint || "" : ""
                                readonly property string keys: visible ? app.keyText(paletteEntry.modelData.action) : ""
                                readonly property string state: keys.length && text.endsWith(keys) ? text.slice(0, text.length - keys.length).replace(/ · $/, "") : text
                                spacing: 3 * app.scale
                                Label {
                                    visible: commandHint.state.length > 0
                                    text: commandHint.state
                                    textFormat: Text.PlainText
                                    color: desktop.muted
                                    font.pixelSize: 11 * app.scale
                                    rightPadding: commandHint.keys.length ? 5 * app.scale : 0
                                    y: Math.round((commandHint.height - height) / 2)
                                }
                                Repeater {
                                    model: {
                                        const caps = []
                                        if (commandHint.keys.length) for (const sequence of app.actionKeys(paletteEntry.modelData.action)) {
                                            if (caps.length) caps.push("")
                                            for (const cap of KeyNotation.format(sequence).split(" ")) caps.push(cap)
                                        }
                                        return caps
                                    }
                                    delegate: Item {
                                        id: commandCap
                                        required property string modelData
                                        implicitWidth: modelData.length ? commandCapKey.implicitWidth : 5 * app.scale
                                        implicitHeight: commandCapKey.implicitHeight
                                        y: Math.round((commandHint.height - height) / 2)
                                        KeyCap { id: commandCapKey; visible: commandCap.modelData.length > 0; theme: desktop; key: commandCap.modelData; pixelSize: 11 * app.scale }
                                    }
                                }
                            }
                            RowMore {
                                id: paletteMore
                                objectName: "paletteMore" + paletteEntry.index
                                visible: paletteEntry.hasMenu
                                shown: paletteEntry.hovered || paletteEntry.highlighted
                                onMenuRequested: function(sceneX, sceneY) { app.openSearchMenu(paletteEntry.index, sceneX, sceneY) }
                            }
                            // In the place a "⋯" takes, so what precedes either ends on one line down the list.
                            Item {
                                visible: !app.paletteTextMode && (!!paletteEntry.modelData.allHistory
                                    || (!!paletteEntry.modelData.book && !paletteEntry.modelData.chapter))
                                implicitWidth: paletteMore.implicitWidth
                                implicitHeight: paletteMore.implicitHeight
                                Label {
                                    objectName: "paletteChevron" + paletteEntry.index
                                    anchors.centerIn: parent
                                    text: "›"
                                    color: desktop.muted
                                }
                            }
                        }
                    }
                    background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: paletteEntry.highlighted ? app.tint(desktop.accent, 0.11) : paletteEntry.hovered ? desktop.surface : "transparent" }
                    // A thin rule below the recent passages, before the books.
                    FineRule {
                        objectName: "paletteRecentRule"
                        visible: !!paletteEntry.modelData.lastRecent && paletteEntry.index < paletteResults.count - 1
                        parent: paletteEntry
                        x: 0; width: paletteEntry.width
                        y: paletteEntry.height + Math.floor(paletteResults.spacing / 2)
                    }
                    // And one between the Testaments' books, unlabelled.
                    FineRule {
                        objectName: "paletteTestamentRule"
                        visible: !!paletteEntry.modelData.beforeNew && paletteEntry.index < paletteResults.count - 1
                        parent: paletteEntry
                        x: 0; width: paletteEntry.width
                        y: paletteEntry.height + Math.floor(paletteResults.spacing / 2)
                    }
                }
                Label {
                    anchors.centerIn: parent
                    width: parent.width - 32
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: app.paletteTextMode ? (!app.paletteTextQuery.length ? 'Search words, "an exact phrase", or /a regular expression/'
                        : !app.paletteSearchCurrent || bible.searchBusy ? "Searching…"
                        : bible.searchError || "No matching verses")
                        : referenceInput.text.startsWith(">") ? "No matching commands" : "Add version to browse passages."
                    visible: paletteResults.count === 0 && (app.paletteTextMode || referenceInput.text.startsWith(">") || !bible.ready)
                    color: desktop.muted
                    font.pixelSize: 13 * app.scale
                }
            }
            // The whole verse of the line the cursor is on, its matches marked.
            Rectangle {
                id: searchVerse
                objectName: "searchVerse"
                readonly property var entry: app.paletteTextMode && paletteResults.currentIndex >= 0 ? paletteResults.model[paletteResults.currentIndex] || null : null
                visible: !!entry && entry.text !== undefined
                Layout.fillWidth: true
                Layout.preferredHeight: Math.round(92 * app.scale)
                color: desktop.background
                radius: Math.min(desktop.cornerRadius, 8 * app.scale)
                clip: true
                Item {
                    anchors.fill: parent
                    anchors.margins: 12 * app.scale
                    clip: true
                    SearchHighlights {
                        anchors.fill: resultText
                        body: resultText; sourceText: resultText.text; theme: desktop; markScale: app.scale
                        outlined: true
                        segments: searchVerse.visible ? searchVerse.entry.displaySegments || [] : []
                    }
                    TextEdit {
                        id: resultText
                        objectName: "searchResultText" + paletteResults.currentIndex
                        width: parent.width; height: contentHeight
                        text: searchVerse.visible ? searchVerse.entry.text || "" : ""
                        textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
                        horizontalAlignment: TextEdit.AlignLeft
                        readOnly: true; selectByMouse: false; activeFocusOnPress: false
                        enabled: false
                        color: desktop.foreground; font.family: desktop.fontFamily; font.pixelSize: 13 * app.scale
                    }
                }
            }
            }
            Rectangle {
                id: palettePreviewPane
                objectName: "palettePreview"
                visible: app.palettePane
                Layout.fillHeight: app.palettePaneBeside || app.paletteChapterGrid
                Layout.fillWidth: !app.palettePaneBeside
                Layout.preferredWidth: app.palettePaneBeside ? Math.round((passagePalette.availableWidth - paletteBody.columnSpacing) * 0.52) : -1
                Layout.preferredHeight: app.palettePaneBeside || app.paletteChapterGrid ? -1 : Math.round(96 * app.scale)
                color: desktop.background
                radius: Math.min(desktop.cornerRadius, 8 * app.scale)
                clip: true
                // A book's chapters with the keyboard: a grid of numbers, the reader's chapter in the accent.
                Item {
                    anchors.fill: parent
                    anchors.margins: 12 * app.scale
                    visible: app.paletteChapterGrid
                    Label {
                        id: paletteGridTitle
                        objectName: "paletteGridTitle"
                        width: parent.width
                        text: app.paletteBookName
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: desktop.accent
                        font.pixelSize: 11 * app.scale
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 0.8 * app.scale
                    }
                    GridView {
                        id: paletteChapters
                        KineticScroll { animated: !app.reduceMotion }
                        objectName: "paletteChapters"
                        anchors.top: paletteGridTitle.bottom; anchors.topMargin: 6 * app.scale
                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                        clip: true
                        model: app.paletteChapterGrid ? app.paletteEntries() : []
                        currentIndex: 0
                        // (The cells stand where the preview of the book showed them.)
                        cellWidth: Math.floor(width / app.paletteColumns)
                        cellHeight: Math.round(28 * app.scale)
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: OverlayScrollbar { objectName: "paletteChaptersScrollbar" }
                        Keys.onReturnPressed: app.acceptPalette()
                        Keys.onEnterPressed: app.acceptPalette()
                        // (The preview's cell again, piece for piece, so no number moves as the keyboard comes in.)
                        delegate: Item {
                            id: chapterCell
                            required property var modelData
                            required property int index
                            objectName: "paletteChapter" + modelData.chapter
                            width: paletteChapters.cellWidth
                            height: paletteChapters.cellHeight
                            readonly property bool highlighted: GridView.isCurrentItem
                            readonly property bool here: modelData.book === bible.book && modelData.chapter === bible.chapter
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.title
                            Accessible.onPressAction: app.activatePaletteEntry(modelData)
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                visible: chapterCell.highlighted || chapterCellMouse.containsMouse
                                color: chapterCell.highlighted ? app.tint(desktop.accent, 0.22) : desktop.surface
                                radius: Math.min(desktop.cornerRadius, height / 2)
                            }
                            Text {
                                anchors.centerIn: parent
                                text: chapterCell.modelData.chapter
                                textFormat: Text.PlainText
                                font.family: desktop.fontFamily
                                font.pixelSize: 12 * app.scale
                                color: chapterCell.here ? desktop.accent : desktop.foreground
                            }
                            MouseArea {
                                id: chapterCellMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: app.activatePaletteEntry(chapterCell.modelData)
                            }
                        }
                    }
                }
                Flickable {
                    id: palettePreviewFlick
                    visible: !app.paletteChapterGrid
                    anchors.fill: parent
                    anchors.margins: 12 * app.scale
                    contentWidth: width
                    contentHeight: palettePreviewColumn.height
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    KineticScroll { animated: !app.reduceMotion }
                    Column {
                        id: palettePreviewColumn
                        width: palettePreviewFlick.width
                        spacing: 6 * app.scale
                        Label {
                            objectName: "palettePreviewTitle"
                            width: parent.width
                            text: app.palettePreview ? app.palettePreview.title : ""
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: desktop.accent
                            font.pixelSize: 11 * app.scale
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 0.8 * app.scale
                        }
                        Text {
                            objectName: "palettePreviewText"
                            visible: !!app.palettePreview && !app.palettePreview.chapters
                            width: parent.width
                            text: visible ? app.palettePreview.html : ""
                            textFormat: Text.StyledText
                            wrapMode: Text.Wrap
                            color: desktop.foreground
                            font.family: desktop.fontFamily
                            font.pixelSize: 13 * app.scale
                            lineHeight: 1.35
                        }
                        Grid {
                            id: palettePreviewChapters
                            objectName: "palettePreviewChapters"
                            visible: !!app.palettePreview && !!app.palettePreview.chapters
                            columns: app.paletteColumnsFor(parent.width)
                            readonly property real cell: Math.floor(parent.width / columns)
                            Repeater {
                                model: palettePreviewChapters.visible ? app.palettePreview.chapters : []
                                delegate: Item {
                                    id: previewChapter
                                    required property var modelData
                                    readonly property bool here: app.palettePreview.book === bible.book && modelData === bible.chapter
                                    objectName: "palettePreviewChapter:" + modelData
                                    width: palettePreviewChapters.cell
                                    height: Math.round(28 * app.scale)
                                    Accessible.role: Accessible.Button
                                    Accessible.name: app.palettePreview.title + " " + modelData
                                    Accessible.onPressAction: previewChapterMouse.clicked(null)
                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 1
                                        visible: previewChapterMouse.containsMouse
                                        color: desktop.surface
                                        radius: Math.min(desktop.cornerRadius, height / 2)
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        text: previewChapter.modelData
                                        textFormat: Text.PlainText
                                        font.family: desktop.fontFamily
                                        font.pixelSize: 12 * app.scale
                                        color: previewChapter.here ? desktop.accent : previewChapterMouse.containsMouse ? desktop.foreground : desktop.muted
                                    }
                                    MouseArea {
                                        id: previewChapterMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: app.activatePaletteEntry({ title: app.palettePreview.title + " " + previewChapter.modelData,
                                            book: app.palettePreview.book, chapter: previewChapter.modelData })
                                    }
                                }
                            }
                        }
                    }
                }
            }
            }
            RowLayout {
                visible: app.paletteTextMode && app.paletteSearchCurrent && !bible.searchBusy && paletteResults.count > 0
                Layout.fillWidth: true
                Label {
                    objectName: "searchResultCount"
                    text: paletteResults.count + " of " + bible.searchResultCount + " results · "
                        + bible.searchBooks.length + (bible.searchBooks.length === 1 ? " book" : " books")
                        + (app.searchedVersions > 1 ? " in " + app.searchedVersions + " versions" : "")
                    color: desktop.muted; font.pixelSize: 12 * app.scale; Layout.fillWidth: true
                }
                QuietButton { objectName: "searchLoadMore"; text: "Show more"; compact: true; visible: paletteResults.count < bible.searchResultCount; onClicked: bible.loadMoreSearchResults() }
            }
            FineRule { Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                HintRow {
                    objectName: "paletteHints"
                    theme: desktop
                    parts: app.paletteHintParts()
                    pixelSize: 11 * app.scale
                    Layout.fillWidth: true
                }
            }
        }
    }

    ModalCard {
        id: cleanDeskConfirmation
        objectName: "cleanDeskConfirmation"
        // Outside clicks cancel, like esc; they never reach what is underneath.
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { cleanDeskCancel.forceActiveFocus() }
        onClosed: app.restorePanelFocus()
        Shortcut {
            sequences: ["Left", "Up", "Right", "Down"]
            enabled: cleanDeskConfirmation.opened && !errorDialog.visible
            onActivated: {
                if (cleanDeskCancel.activeFocus) cleanDeskConfirm.forceActiveFocus()
                else cleanDeskCancel.forceActiveFocus()
            }
        }
        contentItem: ColumnLayout {
            spacing: 18 * app.scale
            Label { text: "Clean the Desk?"; color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium; Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom; wrapMode: Text.Wrap }
            Label {
                objectName: "cleanDeskExplanation"
                text: "Everything on the Desk goes, in every window: its quotations and what you wrote around them. Your notes, highlights, and tags are kept, and "
                    + app.keyText("undo") + " brings the page back."
                color: desktop.foreground; font.pixelSize: 14 * app.scale; Layout.fillWidth: true; wrapMode: Text.Wrap
            }
            Label { text: bible.error; visible: text.length > 0; color: desktop.error; Layout.fillWidth: true; wrapMode: Text.Wrap }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                QuietButton { id: cleanDeskCancel; objectName: "cleanDeskCancel"; text: "Cancel"; onClicked: cleanDeskConfirmation.close() }
                QuietButton { id: cleanDeskConfirm; objectName: "cleanDeskConfirm"; text: "Clean Desk"; emphasized: true; onClicked: app.confirmCleanDesk() }
            }
            HintRow {
                objectName: "cleanDeskHints"
                theme: desktop
                parts: app.confirmationHintParts(cleanDeskCancel, cleanDeskConfirm, cleanDeskConfirmation)
                pixelSize: 11 * app.scale
                Layout.fillWidth: true
            }
        }
    }

    // Commentaries and the original languages' words: what AO Lab offers,
    // searched as Add version is, each installed (enter) and removed
    // (delete) here.
    ModalCard {
        id: studyDialog
        objectName: "studyDialog"
        // (A height of its own: the card stays put as the search narrows its list.)
        height: Math.min(650 * app.scale, app.height - 48)
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) studyFilter.forceActiveFocus()
        onClosed: { app.study.clearError(); app.restorePanelFocus() }
        contentItem: ColumnLayout {
            spacing: 14 * app.scale
            // Its keys work from anywhere in it, not just the search field.
            Keys.onPressed: function(event) { app.studyKey(event) }
            Label { objectName: "studyDialogTitle"; text: "Commentaries and words"; color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium; Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom; wrapMode: Text.Wrap }
            Label {
                text: "From AO Lab, which serves a chapter a file: one takes a minute or so to download, and then stays on this device."
                color: desktop.muted; font.pixelSize: 13 * app.scale; Layout.fillWidth: true; wrapMode: Text.Wrap
            }
            TextField {
                id: studyFilter
                ContextMenu.menu: null
                ContextMenu.onRequested: function(position) { app.openTextMenu(studyFilter, position) }
                objectName: "studyLibrarySearch"
                Layout.fillWidth: true
                implicitHeight: 42 * app.scale
                font.pixelSize: 15 * app.scale
                selectByMouse: true
                padding: 10 * app.scale
                background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.surface; border.color: studyFilter.activeFocus ? desktop.accent : desktop.border }
                placeholderText: "Search commentaries and words…"
                Accessible.name: "Search commentaries and words"
                onTextChanged: { studyList.currentIndex = 0; studyList.positionViewAtBeginning() }
                Keys.onPressed: function(event) { app.studyKey(event) }
            }
            ListView {
                id: studyList
                objectName: "studyLibraryList"
                KineticScroll { animated: !app.reduceMotion }
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: count > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // A row for each one shown, by its place: the entries change
                // as one is installed, and the row chosen stays the one chosen.
                model: app.studyShown.length
                keyNavigationEnabled: false
                ScrollBar.vertical: OverlayScrollbar {}
                onCurrentIndexChanged: app.studyChosen = (app.studyShown[currentIndex] || { id: "" }).id
                delegate: Item {
                    id: studyRow
                    required property int index
                    readonly property var modelData: app.studyShown[index] || ({ id: "", name: "" })
                    readonly property bool chosen: index === studyList.currentIndex
                    readonly property bool installing: app.study.installing === modelData.id && modelData.id.length > 0
                    // Each group under its name: what is on this device, then what is offered.
                    readonly property bool firstOfGroup: index === 0 || !!(app.studyShown[index - 1] || {}).installed !== !!modelData.installed
                    readonly property real groupHeight: firstOfGroup ? Math.round(24 * app.scale) : 0
                    objectName: "studyRow:" + modelData.id
                    width: studyList.width
                    implicitHeight: groupHeight + studyRowText.implicitHeight + 16 * app.scale
                    SectionLabel {
                        objectName: "studyRowGroup:" + studyRow.modelData.id
                        visible: studyRow.firstOfGroup
                        x: 12 * app.scale
                        y: studyRow.groupHeight - height - 4 * app.scale
                        text: (studyRow.modelData.installed ? "ON THIS DEVICE" : "AVAILABLE") + " · "
                            + app.studyShown.filter(function(entry) { return !!entry.installed === !!studyRow.modelData.installed }).length
                    }
                    Rectangle {
                        y: studyRow.groupHeight
                        width: parent.width
                        height: parent.height - y
                        radius: Math.min(desktop.cornerRadius, 8 * app.scale)
                        color: studyRow.chosen ? app.tint(desktop.accent, 0.11) : studyRowMouse.containsMouse ? app.tint(desktop.foreground, 0.04) : "transparent"
                    }
                    MouseArea {
                        id: studyRowMouse
                        y: studyRow.groupHeight
                        width: parent.width
                        height: parent.height - y
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: function(mouse) {
                            studyList.currentIndex = studyRow.index
                            studyFilter.forceActiveFocus()
                            if (mouse.button === Qt.RightButton) { const at = mapToItem(null, mouse.x, mouse.y + y); app.openStudyRowMenu(studyRow.index, at.x, at.y) }
                        }
                        onDoubleClicked: function(mouse) { if (mouse.button === Qt.LeftButton) app.actOnStudyRow(studyRow.index) }
                    }
                    Column {
                        id: studyRowText
                        x: 12 * app.scale
                        y: studyRow.groupHeight + 8 * app.scale
                        width: parent.width - 24 * app.scale - studyRowMore.width - studyRowState.width - 16 * app.scale
                        spacing: 3 * app.scale
                        // Its name, then in a few words what it is.
                        Text {
                            objectName: "studyRowName:" + studyRow.modelData.id
                            width: parent.width
                            text: studyRow.modelData.name
                            textFormat: Text.PlainText
                            color: desktop.foreground
                            font.family: desktop.fontFamily
                            font.pixelSize: 14 * app.scale
                            wrapMode: Text.Wrap
                        }
                        Text {
                            visible: text.length > 0
                            width: parent.width
                            text: studyRow.modelData.blurb || ""
                            textFormat: Text.PlainText
                            color: desktop.muted
                            font.family: desktop.fontFamily
                            font.pixelSize: 12 * app.scale
                            wrapMode: Text.Wrap
                        }
                        // (Its terms, on the row chosen.)
                        Text {
                            objectName: "studyRowRights:" + studyRow.modelData.id
                            visible: studyRow.chosen
                            width: parent.width
                            text: app.studyRights(studyRow.modelData)
                            textFormat: Text.PlainText
                            color: app.tint(desktop.muted, 0.75)
                            font.family: desktop.fontFamily
                            font.pixelSize: 11 * app.scale
                            wrapMode: Text.Wrap
                        }
                        // A download's progress, a thin bar in its row.
                        Rectangle {
                            objectName: "studyRowProgress:" + studyRow.modelData.id
                            visible: studyRow.installing
                            width: parent.width
                            height: Math.max(2, Math.round(2 * app.scale))
                            color: desktop.border
                            Rectangle { width: parent.width * Math.max(0, Math.min(1, app.study.progress)); height: parent.height; color: desktop.accent }
                        }
                    }
                    Text {
                        id: studyRowState
                        objectName: "studyRowState:" + studyRow.modelData.id
                        anchors.right: studyRowMore.left
                        anchors.rightMargin: 8 * app.scale
                        y: studyRow.groupHeight + 9 * app.scale
                        text: app.studyState(studyRow.modelData)
                        textFormat: Text.PlainText
                        color: studyRow.installing || studyRow.modelData.installed ? desktop.accent : desktop.muted
                        font.family: desktop.fontFamily
                        font.pixelSize: 12 * app.scale
                    }
                    RowMore {
                        id: studyRowMore
                        objectName: "studyRowMore:" + studyRow.modelData.id
                        anchors.right: parent.right
                        anchors.rightMargin: 6 * app.scale
                        y: studyRow.groupHeight + 5 * app.scale
                        shown: studyRowMouse.containsMouse || studyRow.chosen
                        onMenuRequested: function(sceneX, sceneY) { app.openStudyRowMenu(studyRow.index, sceneX, sceneY) }
                    }
                }
            }
            // With nothing found, it says so under the search, the card's height kept.
            Label {
                objectName: "studyLibraryEmpty"
                visible: studyList.count === 0
                text: "No matching commentaries"
                color: desktop.muted; Layout.fillWidth: true; wrapMode: Text.Wrap
            }
            Item { visible: studyList.count === 0; Layout.fillHeight: true }
            Label {
                objectName: "studyDialogError"
                text: app.study.error; visible: text.length > 0
                color: desktop.error; font.pixelSize: 13 * app.scale; Layout.fillWidth: true; wrapMode: Text.Wrap
                Accessible.role: Accessible.AlertMessage
            }
            HintRow {
                objectName: "studyDialogHints"
                theme: desktop
                parts: app.studyHintParts()
                pixelSize: 11 * app.scale
                Layout.fillWidth: true
            }
        }
    }
    ModalCard {
        id: clearHistoryConfirmation
        objectName: "clearHistoryConfirmation"
        // Outside clicks cancel, like esc; they never reach what is underneath.
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { clearHistoryCancel.forceActiveFocus() }
        onClosed: {
            // From the palette's History: back to its input.
            if (passagePalette.visible) referenceInput.forceActiveFocus()
            else app.restorePanelFocus()
        }
        Shortcut {
            sequences: ["Left", "Up", "Right", "Down"]
            enabled: clearHistoryConfirmation.opened && !errorDialog.visible
            onActivated: {
                if (clearHistoryCancel.activeFocus) clearHistoryConfirm.forceActiveFocus()
                else clearHistoryCancel.forceActiveFocus()
            }
        }
        contentItem: ColumnLayout {
            spacing: 18 * app.scale
            Label { text: "Clear History?"; color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium; Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom; wrapMode: Text.Wrap }
            Label {
                objectName: "clearHistoryExplanation"
                text: "Remove all " + bible.history.length + (bible.history.length === 1 ? " passage" : " passages") + " and your recent searches from History in every window. Back and forward in each window still work."
                color: desktop.foreground; font.pixelSize: 14 * app.scale; Layout.fillWidth: true; wrapMode: Text.Wrap
            }
            Label { text: bible.error; visible: text.length > 0; color: desktop.error; Layout.fillWidth: true; wrapMode: Text.Wrap }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                QuietButton { id: clearHistoryCancel; objectName: "clearHistoryCancel"; text: "Cancel"; onClicked: clearHistoryConfirmation.close() }
                QuietButton { id: clearHistoryConfirm; objectName: "clearHistoryConfirm"; text: "Clear History"; emphasized: true; onClicked: app.confirmClearHistory() }
            }
            HintRow {
                objectName: "clearHistoryHints"
                theme: desktop
                parts: app.confirmationHintParts(clearHistoryCancel, clearHistoryConfirm, clearHistoryConfirmation)
                pixelSize: 11 * app.scale
                Layout.fillWidth: true
            }
        }
    }

    ModalCard {
        id: helpDialog
        objectName: "helpDialog"
        escCap: false
        property string pendingAction: ""
        height: Math.min(660 * app.scale, app.height - 48)
        // Focus at once, while the modal is still fading in.
        // Over any dialog it is opened from (the tag picker's card included).
        z: 20
        onVisibleChanged: if (visible) { keybindingSearch.text = ""; keybindingSearch.forceActiveFocus(); app.dismissKeyStrip() }
        onClosed: {
            let action = pendingAction
            const back = app.helpReturn
            pendingAction = ""
            app.helpReturn = null
            app.helpContext = null
            if (action) Qt.callLater(function() { app.runCommand(action) })
            else if (back && back.visible) back.forceActiveFocus()
            else app.restorePanelFocus()
        }
        // F1 in a dialog (? too, where it would not type): its keys, first.
        Shortcut {
            sequences: ["F1"]
            enabled: app.modalOpen && !helpDialog.visible && !contextMenu.visible && !bible.busy
            onActivated: app.openHelpHere()
        }
        Shortcut {
            sequences: ["?"]
            enabled: app.modalOpen && !helpDialog.visible && !contextMenu.visible && !bible.busy && !app.textInputActive()
            onActivated: app.openHelpHere()
        }
        contentItem: ColumnLayout {
            spacing: 12 * app.scale
            Keys.onPressed: function(event) {
                if (event.modifiers !== Qt.NoModifier) return
                if ([Qt.Key_Home, Qt.Key_End, Qt.Key_PageUp, Qt.Key_PageDown].includes(event.key)) {
                    if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown)
                        app.pageKeybindings(event.key === Qt.Key_PageDown ? 1 : -1)
                    else app.keybindingEdge(event.key === Qt.Key_End)
                    event.accepted = true
                }
            }
            RowLayout {
            TextField {
                id: keybindingSearch
                ContextMenu.menu: null
                ContextMenu.onRequested: function(position) { app.openTextMenu(keybindingSearch, position) }
                objectName: "keybindingSearch"
                Layout.fillWidth: true
                implicitHeight: 42 * app.scale
                placeholderText: "Search keybindings…"
                font.pixelSize: 15 * app.scale
                selectByMouse: true
                padding: 10 * app.scale
                background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.surface; border.color: keybindingSearch.activeFocus ? desktop.accent : desktop.border }
                onTextChanged: { keybindingResults.currentIndex = 0; keybindingResults.positionViewAtBeginning() }
                Keys.onUpPressed: app.moveKeybinding(-1)
                Keys.onDownPressed: app.moveKeybinding(1)
                // home / end move the caret in a typed search (with nothing typed,
                // where there is no caret to move, the list's first / last row);
                // pgup / pgdn page the list.
                Keys.onPressed: function(event) {
                    if (event.modifiers !== Qt.NoModifier) return
                    if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
                        app.pageKeybindings(event.key === Qt.Key_PageDown ? 1 : -1)
                        event.accepted = true
                    } else if (!text.length && (event.key === Qt.Key_Home || event.key === Qt.Key_End)) {
                        app.keybindingEdge(event.key === Qt.Key_End)
                        event.accepted = true
                    }
                }
                onAccepted: app.activateKeybinding(keybindingResults.model[keybindingResults.currentIndex])
                Keys.onEscapePressed: helpDialog.close()
                Accessible.name: "Search keybindings by action or key"
            }
            }
            ColumnLayout {
                objectName: "keybindingEssentials"
                // Where the list keeps room to scroll: short windows show the list alone.
                visible: !keybindingSearch.text.length && !app.helpContext && helpDialog.height >= 520 * app.scale
                Layout.fillWidth: true
                spacing: 6 * app.scale
                SectionLabel { text: "ESSENTIALS"; Layout.fillWidth: true }
                // A tile each: its keys as keycaps over what they do (a click does it).
                Grid {
                    id: essentialTiles
                    objectName: "essentialHints"
                    readonly property var parts: app.essentialParts()
                    readonly property string plainText: KeyNotation.hintPlain(parts)
                    Layout.fillWidth: true
                    columns: 4
                    spacing: 6 * app.scale
                    Repeater {
                        model: essentialTiles.parts.length
                        delegate: Rectangle {
                            id: essentialTile
                            required property int index
                            readonly property var part: essentialTiles.parts[index]
                            readonly property bool clickable: !!part[2] && part[3] !== false
                            objectName: "essentialHintsPart:" + part[1]
                            width: Math.floor((essentialTiles.width - 3 * essentialTiles.spacing) / 4)
                            height: Math.round(46 * app.scale)
                            color: essentialMouse.containsMouse && clickable ? desktop.surface : desktop.background
                            radius: Math.min(desktop.cornerRadius, 6 * app.scale)
                            Accessible.role: Accessible.Button
                            Accessible.name: part[1] + " · " + KeyNotation.formatList([].concat(part[0]))
                            Accessible.onPressAction: if (clickable) part[2]()
                            Row {
                                x: 8 * app.scale; y: 7 * app.scale
                                spacing: 3 * app.scale
                                Repeater {
                                    model: [].concat(essentialTile.part[0]).map(function(sequence) { return KeyNotation.format(sequence) }).join(" ").split(" ")
                                    delegate: KeyCap { required property string modelData; theme: desktop; key: modelData; pixelSize: 11 * app.scale }
                                }
                            }
                            Text {
                                x: 8 * app.scale
                                anchors.bottom: parent.bottom; anchors.bottomMargin: 6 * app.scale
                                width: parent.width - 2 * x
                                text: essentialTile.part[1]
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                color: essentialTile.part[3] === false ? app.tint(desktop.muted, 0.6) : desktop.muted
                                font.family: desktop.fontFamily; font.pixelSize: 11 * app.scale
                            }
                            MouseArea {
                                id: essentialMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: essentialTile.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: if (essentialTile.clickable) essentialTile.part[2](); else if (essentialTile.part[2]) app.rejected()
                            }
                        }
                    }
                }
                FineRule { Layout.fillWidth: true }
            }
            ListView {
                id: keybindingResults
                KineticScroll { animated: !app.reduceMotion }
                objectName: "keybindingResults"
                section.property: "group"
                section.labelPositioning: ViewSection.InlineLabels | ViewSection.CurrentLabelAtStart
                section.delegate: Rectangle {
                    required property string section
                    objectName: "keybindingGroup:" + section
                    width: keybindingResults.width - app.scrollGutter(keybindingResults)
                    height: app.keybindingHeaderHeight
                    // Opaque, so rows pass under it while it sticks.
                    color: desktop.background
                    z: 2
                    SectionLabel { anchors.verticalCenter: parent.verticalCenter; x: 8 * app.scale; text: parent.section.toUpperCase() }
                }
                // This small catalog is fully laid out for geometric paging of wrapped rows.
                cacheBuffer: Math.max(0, contentHeight)
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 3 * app.scale
                model: app.filteredKeybindings()
                currentIndex: 0
                Keys.onUpPressed: app.moveKeybinding(-1)
                Keys.onDownPressed: app.moveKeybinding(1)
                Keys.onReturnPressed: app.activateKeybinding(model[currentIndex])
                Keys.onEnterPressed: app.activateKeybinding(model[currentIndex])
                ScrollBar.vertical: OverlayScrollbar { id: keybindingScrollbar; objectName: "keybindingScrollbar" }
                delegate: ItemDelegate {
                    id: keybindingRow
                    hoverEnabled: true
                    required property var modelData
                    objectName: "keybinding" + modelData.title
                    // Clear of the scrollbar while it shows.
                    width: keybindingResults.width - app.scrollGutter(keybindingResults)
                    height: keybindingContent.implicitHeight + 20 * app.scale
                    // Unavailable rows read muted; a click sounds the error (activateKeybinding).
                    readonly property bool available: app.actionAvailable(modelData)
                    AppToolTip { theme: desktop; uiScale: app.scale; visible: keybindingRow.hovered; text: app.scopeTitle(keybindingRow.modelData) }
                    highlighted: ListView.isCurrentItem
                    onClicked: app.activateKeybinding(modelData)
                    Keys.onReturnPressed: clicked()
                    Keys.onEnterPressed: clicked()
                    background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: keybindingRow.highlighted ? app.tint(desktop.accent, 0.11) : keybindingRow.hovered ? desktop.surface : "transparent" }
                    contentItem: RowLayout {
                    id: keybindingContent
                    spacing: 12 * app.scale
                    Label {
                        text: keybindingRow.modelData.title; color: keybindingRow.available ? desktop.foreground : desktop.muted
                        font.pixelSize: 13 * app.scale; Layout.fillWidth: true
                        Layout.preferredWidth: keybindingRow.width * 0.48; wrapMode: Text.Wrap
                    }
                    // Its keys as keycaps, each other way to press it after a gap.
                    Flow {
                        objectName: "keybindingHint" + keybindingRow.modelData.id
                        // (The same keys as text: what a search of the list reads.)
                        readonly property string text: app.keyRich(keybindingRow.modelData)
                        Layout.fillWidth: true; Layout.preferredWidth: keybindingRow.width * 0.48
                        layoutDirection: Qt.RightToLeft
                        spacing: 3 * app.scale
                        Repeater {
                            model: {
                                const caps = []
                                for (const sequence of app.actionKeys(keybindingRow.modelData)) {
                                    if (caps.length) caps.push("")
                                    for (const cap of KeyNotation.format(sequence).split(" ")) caps.push(cap)
                                }
                                return caps.reverse()
                            }
                            delegate: Item {
                                id: rowCap
                                required property string modelData
                                implicitWidth: modelData.length ? rowCapKey.implicitWidth : 5 * app.scale
                                implicitHeight: rowCapKey.implicitHeight
                                KeyCap { id: rowCapKey; visible: rowCap.modelData.length > 0; theme: desktop; key: rowCap.modelData; pixelSize: 11 * app.scale }
                            }
                        }
                    }
                    }
                }
                Label {
                    objectName: "keybindingEmpty"
                    anchors.centerIn: parent
                    width: parent.width
                    text: "No matching keybindings"
                    visible: keybindingResults.count === 0
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                    color: desktop.muted; font.pixelSize: 13 * app.scale
                }
            }
            FineRule { objectName: "keybindingFooterRule"; Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                spacing: 12 * app.scale
                HintRow {
                    objectName: "keybindingHints"
                    theme: desktop
                    readonly property var current: keybindingResults.model[keybindingResults.currentIndex]
                    parts: [["Return", "select", () => app.activateKeybinding(current), !!current && app.actionAvailable(current)]]
                    pixelSize: 11 * app.scale
                    Layout.fillWidth: true
                }
                EscCap { objectName: "keybindingEsc"; onClicked: helpDialog.close() }
            }
        }
    }

    ModalCard {
        id: settingsDialog
        objectName: "settingsDialog"
        escCap: false
        // Its sections, a tab each: Text (layout, size, line height), Show
        // (what the page shows), App (sound, animations, History, your
        // marks' files, About). It opens on the one last looked at.
        property int section: 0
        readonly property var sections: ["Text", "Show", "App"]
        // Export, Back up, Restore, and About open once it has closed.
        property string pendingAction: ""
        function leaveFor(action) { pendingAction = action; close() }
        function showSection(index, byKey) {
            section = Math.max(0, Math.min(sections.length - 1, index))
            settingsScroll.contentItem.contentY = 0
            if (byKey) Qt.callLater(function() { const tab = app.settingsTab(); if (tab) tab.forceActiveFocus(Qt.TabFocusReason) })
        }
        width: Math.min(480 * app.scale, app.width - 48)
        height: Math.min(settingsContent.implicitHeight + 48, app.height - 48)
        // Focus at once, while the modal is still fading in.
        // Focus starts at the top of the section: its first control, scrolled into view.
        onVisibleChanged: if (visible) { settingsScroll.contentItem.contentY = 0; app.focusFirstSetting() }
        onClosed: {
            const action = pendingAction
            pendingAction = ""
            if (action) Qt.callLater(function() { app.runCommand(action) })
            else app.restorePanelFocus()
        }
        // tab / shift tab: the next section, the one before, round.
        Shortcut { sequence: "Tab"; enabled: settingsDialog.visible && !helpDialog.visible; onActivated: settingsDialog.showSection((settingsDialog.section + 1) % settingsDialog.sections.length, true) }
        Shortcut { sequence: "Shift+Tab"; enabled: settingsDialog.visible && !helpDialog.visible; onActivated: settingsDialog.showSection((settingsDialog.section + settingsDialog.sections.length - 1) % settingsDialog.sections.length, true) }
        contentItem: KeyScrollView {
            id: settingsScroll
            objectName: "settingsScroll"
            contentWidth: availableWidth
            clip: true
        ColumnLayout {
            id: settingsContent
            // Its rows' focus rings (1 px borders, at fractional places where
            // the text size scales the dialog) stay clear of the view's clip
            // edges, which would otherwise cut off a ring's outer pixel.
            readonly property real ringRoom: 2
            x: ringRoom
            width: settingsScroll.availableWidth - 2 * ringRoom
            spacing: 12 * app.scale
            // ↑ ↓ (j k) step through the section's settings, from its tab
            // down; on a tab, ← → (h l) turn to the section beside.
            // The page keys still scroll the dialog (KeyScrollView).
            Keys.onPressed: function(event) {
                if (event.modifiers !== Qt.NoModifier) return
                const step = [Qt.Key_Down, Qt.Key_J].includes(event.key) ? 1 : [Qt.Key_Up, Qt.Key_K].includes(event.key) ? -1 : 0
                const turn = [Qt.Key_Right, Qt.Key_L].includes(event.key) ? 1 : [Qt.Key_Left, Qt.Key_H].includes(event.key) ? -1 : 0
                const tab = app.settingsTab()
                if (turn && tab && tab.activeFocus) {
                    event.accepted = true
                    const next = settingsDialog.section + turn
                    if (next < 0 || next >= settingsDialog.sections.length) { sounds.play("boundary"); return }
                    settingsDialog.showSection(next, true)
                } else if (step) {
                    event.accepted = true
                    app.moveSetting(step)
                }
            }
            // The title and the sections share the first line.
            RowLayout {
                Layout.fillWidth: true
                spacing: 16 * app.scale
                Label { objectName: "settingsTitle"; text: "Settings"; color: desktop.foreground; font.pixelSize: 15 * app.scale; Layout.fillWidth: true }
            PanelTabs {
                id: settingsTabs
                objectName: "settingsTabs"
                Layout.preferredWidth: Math.round(230 * app.scale)
                labels: settingsDialog.sections
                names: ["settingsTab:text", "settingsTab:show", "settingsTab:app"]
                theme: desktop
                uiScale: app.scale
                uniform: true
                currentIndex: settingsDialog.section
                onActivated: function(index) { settingsDialog.showSection(index, false) }
            }
            }
            // The sections share one place, as tall as the tallest, so the
            // dialog keeps its size from tab to tab.
            Item {
                Layout.fillWidth: true
                implicitHeight: Math.max(settingsText.implicitHeight, settingsShow.implicitHeight, settingsApp.implicitHeight)
                ColumnLayout {
                    id: settingsText
                    objectName: "settingsText"
                    width: parent.width
                    visible: settingsDialog.section === 0
                    spacing: 8 * app.scale
                    // A sample of the reader as the settings below leave it: the
                    // verse the cursor is on and the one after, on the page's colour.
                    Rectangle {
                        objectName: "settingsSample"
                        Layout.fillWidth: true
                        implicitHeight: Math.min(sampleText.implicitHeight, 4.4 * app.readerBodySize * bible.lineHeight) + 16 * app.scale
                        color: desktop.background
                        clip: true
                        Text {
                            id: sampleText
                            objectName: "settingsSampleText"
                            x: 10 * app.scale; y: 8 * app.scale
                            width: parent.width - 2 * x
                            text: app.settingsSampleHtml
                            textFormat: Text.RichText
                            wrapMode: Text.Wrap
                            color: desktop.foreground
                            font.family: desktop.fontFamily
                            font.pixelSize: app.readerBodySize
                            lineHeight: bible.lineHeight
                        }
                    }
                    Column {
                        Layout.fillWidth: true
                        Repeater {
                            id: textSettings
                            // (A fixed list: a row reads its own value, so a change makes no row again.)
                            model: ["layout", "span", "fontSize", "lineHeight", "cursor", "numbers"]
                            delegate: SettingRow {
                                required property string modelData
                                readonly property var setting: app.textSetting(modelData)
                                objectName: "setting:" + modelData
                                width: parent ? parent.width : 0
                                title: setting.title
                                value: setting.value
                                keys: KeyNotation.format(app.actionKeys(setting.action)[0] || "")
                                help: setting.help
                                numeric: modelData === "fontSize" || modelData === "lineHeight"
                                canStepBack: setting.back; canStepOn: setting.on
                                onStep: function(delta) { app.stepTextSetting(modelData, delta) }
                            }
                        }
                    }
                    Label {
                        objectName: "settingHelp"
                        Layout.fillWidth: true
                        Layout.leftMargin: 10 * app.scale; Layout.rightMargin: 10 * app.scale
                        // (Two lines' room, so the dialog keeps its height from row to row.)
                        Layout.preferredHeight: 3.2 * font.pixelSize
                        text: { for (let i = 0; i < textSettings.count; ++i) { const row = textSettings.itemAt(i); if (row && row.activeFocus) return row.help } return "" }
                        color: desktop.muted; font.pixelSize: 11 * app.scale
                        wrapMode: Text.Wrap
                        maximumLineCount: 2; elide: Text.ElideRight
                    }
                }
                ColumnLayout {
                    id: settingsShow
                    objectName: "settingsShow"
                    width: parent.width
                    visible: settingsDialog.section === 1
                    spacing: 12 * app.scale
                    Repeater {
                        id: settingSwitches
                        // Words of Jesus last: its "not marked in this version" note ends the section.
                        model: ["headings", "chapterOutline", "marginNotes", "wordsOfJesus"].map(function(id) { return app.actionById(id) })
                        delegate: SettingSwitch {
                            required property var modelData
                            catalogAction: modelData
                            Layout.fillWidth: true
                        }
                    }
                }
                ColumnLayout {
                    id: settingsApp
                    objectName: "settingsApp"
                    width: parent.width
                    visible: settingsDialog.section === 2
                    spacing: 12 * app.scale
                    SettingSwitch { id: soundSwitch; catalogAction: app.actionById("soundEffects"); text: "Sound effects"; value: sounds.enabled; Layout.fillWidth: true }
                    SettingSwitch { catalogAction: app.actionById("reduceMotion"); text: "Animations"; value: !sounds.reduceMotion; Layout.fillWidth: true }
                    SettingSwitch {
                        catalogAction: app.actionById("toggleHistory"); text: "History"; value: bible.historyEnabled
                        caption: "The passages you jumped to, in " + app.keyText("history") + ". Turning it off clears it."
                        Layout.fillWidth: true
                    }
                    FineRule { objectName: "settingsMarksRule"; Layout.fillWidth: true }
                    SectionLabel { text: "YOUR MARKS"; Layout.fillWidth: true }
                    Repeater {
                        id: settingsFiles
                        // [command, label]
                        model: [["export", "Export as Markdown…"], ["backup", "Back up…"], ["restore", "Restore a backup…"]]
                        delegate: QuietButton {
                            required property var modelData
                            objectName: "settings:" + modelData[0]
                            text: modelData[1]; compact: true
                            enabled: bible.ready && !bible.busy
                            Layout.alignment: Qt.AlignLeft
                            onClicked: settingsDialog.leaveFor(modelData[0])
                        }
                    }
                    FineRule { Layout.fillWidth: true }
                    QuietButton {
                        id: settingsAbout
                        objectName: "settings:about"
                        text: "About & Attribution"; compact: true
                        Layout.alignment: Qt.AlignLeft
                        onClicked: settingsDialog.leaveFor("about")
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 12 * app.scale
                HintRow {
                    objectName: "settingsHints"
                    theme: desktop
                    pixelSize: 11 * app.scale
                    Layout.fillWidth: true
                    parts: [[["H", "L"], settingsDialog.section === 0 ? "change" : "section"], ["Tab", "section"], app.moreHint]
                }
                EscCap { objectName: "settingsEsc"; onClicked: settingsDialog.close() }
            }
        }
        }
    }

    ModalCard {
        id: aboutDialog
        objectName: "aboutDialog"
        onClosed: app.restorePanelFocus()
        onVisibleChanged: if (visible) { aboutScroll.contentItem.contentY = 0; aboutScroll.forceActiveFocus() }
        contentItem: ColumnLayout {
            spacing: 12 * app.scale
            KeyScrollView {
                id: aboutScroll
                objectName: "aboutScroll"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(aboutContent.implicitHeight, app.height - 150)
                contentWidth: availableWidth
                clip: true
                ColumnLayout {
                    id: aboutContent
                    width: aboutScroll.availableWidth
                    spacing: 16
                    // The app, its version, and its license on the title's line.
                    RowLayout {
                        Layout.rightMargin: app.modalTitleRoom
                        spacing: 8 * app.scale
                        Label { text: desktop.appName; color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium }
                        Label { objectName: "aboutVersion"; text: desktop.version + " · MIT license"; color: desktop.muted; font.pixelSize: 12 * app.scale; Layout.fillWidth: true }
                    }
                    Label { text: "An offline Bible reader with local highlights, tags, and Markdown notes."; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 14 * app.scale; lineHeight: 1.4 }
                    // What it shows, where each comes from, and under what terms.
                    GridLayout {
                        id: aboutTable
                        objectName: "aboutTable"
                        Layout.fillWidth: true
                        columns: 3
                        columnSpacing: 16 * app.scale
                        rowSpacing: 6 * app.scale
                        readonly property var rows: [["What", "Source", "License"]].concat(
                            bible.ready ? [[bible.versionAbbreviation || bible.edition, "AO Lab", "its own terms, below"]] : []).concat([
                            ["Cross-references", "OpenBible.info", "CC BY 4.0"],
                            ["Greek and Hebrew", "Berean interlinear", "public domain"],
                            ["Lexicon", "STEPBible · Tyndale House", "CC BY 4.0"]])
                        Repeater {
                            model: aboutTable.rows.length * 3
                            delegate: Label {
                                required property int index
                                readonly property int column: index % 3
                                readonly property bool head: index < 3
                                // (A row going, as a version is removed, reads as nothing.)
                                text: (aboutTable.rows[Math.floor(index / 3)] || [])[column] || ""
                                textFormat: Text.PlainText
                                color: head ? app.tint(desktop.muted, 0.75) : column === 0 ? desktop.foreground : column === 1 ? desktop.accent : desktop.muted
                                font.pixelSize: (head ? 11 : 13) * app.scale
                                wrapMode: Text.Wrap
                                Layout.fillWidth: column > 0
                                Layout.alignment: Qt.AlignTop
                            }
                        }
                    }
                    FineRule { Layout.fillWidth: true }
                    Label { objectName: "aboutEdition"; text: bible.ready ? bible.edition : "No version installed"; textFormat: Text.PlainText; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 14 * app.scale }
                    Label { objectName: "aboutCopyright"; text: bible.versionCopyright; textFormat: Text.PlainText; visible: text.length > 0; color: desktop.muted; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 12 * app.scale; lineHeight: 1.4 }
                    Label { objectName: "aboutSources"; text: "Install versions from AO Lab or import standard AO complete JSON. Bible text is stored locally. No connection is needed to read, highlight, tag, or write notes after import."; color: desktop.muted; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 12 * app.scale }
                    QuietButton {
                        readonly property var entry: Array.from(catalog.entries).find(function(version) { return version.id === bible.versionId })
                        text: "Version details & permissions ↗"; visible: !!entry; compact: true
                        onClicked: desktop.openExternal(entry.detailsUrl)
                    }
                    Label { objectName: "aboutCrossReferences"; text: "Cross-references beyond a version's own: \u201cCross references\u201d by OpenBible.info (openbible.info/labs/cross-references), licensed CC BY 4.0 (creativecommons.org/licenses/by/4.0), converted for " + desktop.appName + ": entries without positive votes dropped, duplicates merged. Community-ranked; they follow the version's own in See also."; color: desktop.muted; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 12 * app.scale }
                    Label { objectName: "aboutStudy"; text: "Commentaries, and the Greek and Hebrew words of each verse (the Berean Standard Bible's interlinear tables, in the public domain), come from AO Lab when you add them; Commentaries and words lists each one's rights. The brief lexicon they are read with: the Translators Brief lexicons of Extended Strongs, data created by STEPBible.org based on work at Tyndale House Cambridge (STEPBible.github.io/STEPBible-Data), licensed CC BY 4.0 (creativecommons.org/licenses/by/4.0), converted for " + desktop.appName + ": one entry a Strong's number, markup removed, the Hebrew definitions left out."; color: desktop.muted; wrapMode: Text.Wrap; Layout.fillWidth: true; font.pixelSize: 12 * app.scale }
                    Label { text: "All text and all marks stay on this device. No account."; color: desktop.muted; font.pixelSize: 12 * app.scale; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    QuietButton { text: "Open local data folder ↗"; compact: true; onClicked: desktop.openExternal("file://" + bible.dataDirectory()) }
                }
            }
            HintRow {
                objectName: "aboutHints"
                Layout.fillWidth: true
                theme: desktop
                pixelSize: 11 * app.scale
                parts: [[["J", "K"], "scroll"]]
            }
        }
    }

    ModalCard {
        id: importGuide
        objectName: "importGuide"
        property bool choosePending: false
        // The highlighted catalog row: ↑ ↓ from the search field choose, enter
        // installs it, shift enter shows its Details & Attribution.
        property int catalogIndex: 0
        // Where the catalog comes from, what installs, and Refresh: shown for the asking.
        property bool aboutShown: false
        // The versions installed since it opened: they stay in its list, marked so.
        property var kept: []
        readonly property var catalogEntry: catalogResults.model[catalogIndex] || null
        function moveCatalog(delta) {
            if (!catalogResults.count) { sounds.play("boundary"); return }
            const next = Math.max(0, Math.min(catalogResults.count - 1, catalogIndex + delta))
            if (next === catalogIndex) sounds.play("boundary")
            catalogIndex = next
            catalogResults.positionViewAtIndex(catalogIndex, ListView.Contain)
        }
        function installCurrent() {
            if (!catalogEntry || bible.busy || catalog.busy) { app.rejected(); return }
            if (catalogEntry.compatibilityReason) { app.rejected(catalogEntry.compatibilityReason); return }
            app.installVersion(catalogEntry.id)
        }
        function showCurrentDetails() {
            if (!catalogEntry) { app.rejected(); return }
            catalogDetails.entry = catalogEntry
            catalogDetails.open()
        }
        function chooseZip() {
            if (bible.busy || catalog.busy || !app.flushNote()) { app.rejected(); return }
            choosePending = true
            close()
        }
        function guideKey(event) {
            const mods = event.modifiers & ~Qt.KeypadModifier
            const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            if (mods === Qt.NoModifier && event.key === Qt.Key_Down) moveCatalog(1)
            else if (mods === Qt.NoModifier && event.key === Qt.Key_Up) moveCatalog(-1)
            else if (mods === Qt.NoModifier && enter) installCurrent()
            else if (mods === Qt.ShiftModifier && enter) showCurrentDetails()
            else if (mods === Qt.ControlModifier && event.key === Qt.Key_I) chooseZip()
            else if (mods === Qt.ControlModifier && event.key === Qt.Key_R) refreshCatalog()
            else return false
            event.accepted = true
            return true
        }
        function refreshCatalog() {
            if (bible.busy || catalog.busy) { app.rejected("Wait for the current library operation."); return }
            app.downloadId = ""
            catalog.refresh()
        }
        readonly property real uiScale: Math.min(app.scale, Math.max(1, (app.height - 48) / 360))
        height: Math.min(650 * app.scale, app.height - 48)
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { catalogSearch.text = ""; catalogIndex = 0; aboutShown = false; kept = []; catalogSearch.forceActiveFocus() }
        onClosed: {
            // Closing ends an attempt, alert and all; a download still running
            // goes on, its outcome shown when the guide opens again.
            if (!catalog.busy) app.dismissDownload()
            const choose = choosePending
            choosePending = false
            if (choose) Qt.callLater(function() {
                if (!app.closingWindow && !bible.busy && !catalog.busy && app.flushNote()) importDialog.open()
                else app.restorePanelFocus()
            })
            else app.restorePanelFocus()
        }
        contentItem: ColumnLayout {
            spacing: 12 * importGuide.uiScale
            // The guide's keys work from anywhere in it (buttons, rows), not
            // just the search field: ↑ ↓ choose, enter installs, shift enter
            // details, ctrl i imports a ZIP (keys a focused control leaves alone).
            Keys.onShortcutOverride: function(event) {
                if ((event.modifiers & ~Qt.KeypadModifier) === Qt.ControlModifier && event.key === Qt.Key_I) event.accepted = true
            }
            Keys.onPressed: function(event) { importGuide.guideKey(event) }
            Label {
                objectName: "importTitle"
                text: "Add version"
                color: desktop.foreground; font.pixelSize: 15 * importGuide.uiScale; font.weight: Font.Medium
                Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom; wrapMode: Text.Wrap
            }
            // The search, then a file of this computer's (as Versions has Add version beside its search).
            RowLayout {
                Layout.fillWidth: true
                spacing: 8 * importGuide.uiScale
            TextField {
                id: catalogSearch
                ContextMenu.menu: null
                ContextMenu.onRequested: function(position) { app.openTextMenu(catalogSearch, position) }
                objectName: "catalogSearch"
                Layout.fillWidth: true
                implicitHeight: 42 * importGuide.uiScale
                font.pixelSize: 15 * importGuide.uiScale
                selectByMouse: true
                padding: 10 * importGuide.uiScale
                background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.surface; border.color: catalogSearch.activeFocus ? desktop.accent : desktop.border }
                placeholderText: "Search versions…"
                Accessible.name: "Search versions"
                onTextChanged: importGuide.catalogIndex = 0
                // ctrl i imports a ZIP even while the Versions dialog lies below.
                Keys.onShortcutOverride: function(event) {
                    if ((event.modifiers & ~Qt.KeypadModifier) === Qt.ControlModifier && event.key === Qt.Key_I) event.accepted = true
                }
                // ↑ ↓ choose a version, enter installs, shift enter shows details,
                // ctrl i imports a ZIP; paging keys scroll the guide.
                Keys.onPressed: function(event) {
                    if (importGuide.guideKey(event)) return
                    const paging = [Qt.Key_PageUp, Qt.Key_PageDown].includes(event.key)
                        || (event.modifiers === Qt.ControlModifier && [Qt.Key_D, Qt.Key_U].includes(event.key))
                    if (paging) app.scrollKey(catalogResults, event)
                }
            }
                QuietButton {
                    id: importChoose
                    objectName: "importChoose"
                    text: "Import from a file…"
                    font.pixelSize: 13 * importGuide.uiScale
                    Layout.preferredHeight: catalogSearch.implicitHeight
                    enabled: !bible.busy && !catalog.busy
                    tip: "Import a version from a file on this computer · " + KeyNotation.format("Ctrl+I")
                    onClicked: importGuide.chooseZip()
                }
            }
            // Language and coverage, side by side.
            RowLayout {
                Layout.fillWidth: true
                spacing: 8 * importGuide.uiScale
                ComboBox {
                    id: catalogLanguage
                    objectName: "catalogLanguage"
                    Accessible.name: "Catalog language"
                    textRole: "name"; valueRole: "id"
                    model: {
                        const languages = { eng: "English" }
                        Array.from(catalog.entries).forEach(function(e) { languages[e.language] = e.languageEnglishName || e.languageName || e.language })
                        return [{id: "eng", name: "English"}, {id: "", name: "All languages"}].concat(Object.keys(languages).filter(function(id) { return id !== "eng" }).sort(function(a,b) { return languages[a].localeCompare(languages[b]) }).map(function(id) { return {id: id, name: languages[id]} }))
                    }
                    onCurrentIndexChanged: importGuide.catalogIndex = 0
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                }
                ComboBox {
                    id: catalogCoverage
                    objectName: "catalogCoverage"
                    Accessible.name: "Catalog coverage"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    textRole: "name"; valueRole: "id"
                    model: [{id: "", name: "All coverage"}, {id: "portion", name: "Portions (fewer than 27 books)"}, {id: "apocrypha", name: "Includes apocrypha"}]
                    onCurrentIndexChanged: importGuide.catalogIndex = 0
                }
            }
                    ListView {
                        id: catalogResults
                        KineticScroll { animated: !app.reduceMotion }
                        objectName: "catalogResults"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 3 * importGuide.uiScale
                        reuseItems: true
                        // Versions already installed are not offered (Versions re-imports
                        // them), save one downloading again, which shows its progress,
                        // and those installed since the guide opened.
                        // The versions to begin with come first, under their own heading;
                        // where none is left to offer, the list has no headings.
                        model: {
                            const query = catalogSearch.text.trim().toLowerCase()
                            const installed = Array.from(bible.versions).map(function(version) { return version.id })
                            const offered = Array.from(catalog.entries).filter(function(entry) {
                                // (One it is at work on, or has installed, shows whatever the language and coverage chosen.)
                                const own = entry.id === app.downloadId || entry.id === app.importingCatalogId || importGuide.kept.includes(entry.id)
                                return (own || (!installed.includes(entry.id)
                                        && (!catalogLanguage.currentValue || entry.language === catalogLanguage.currentValue)
                                        && (!catalogCoverage.currentValue || (catalogCoverage.currentValue === "apocrypha" ? entry.numberOfApocryphalBooks > 0 : entry.coverage === catalogCoverage.currentValue))))
                                    && (!query || (entry.name + " " + entry.englishName + " " + entry.id + " " + entry.abbreviation).toLowerCase().includes(query))
                            })
                            const suggested = offered.filter(function(entry) { return entry.suggested > 0 })
                                .sort(function(a, b) { return a.suggested - b.suggested })
                            if (!suggested.length) return offered
                            return suggested.map(function(entry) { return Object.assign({}, entry, { group: "Suggested" }) })
                                .concat(offered.filter(function(entry) { return !(entry.suggested > 0) })
                                    .map(function(entry) { return Object.assign({}, entry, { group: "All versions" }) }))
                        }
                        section.property: "group"
                        section.delegate: Item {
                            required property string section
                            objectName: "catalogGroup:" + section
                            width: catalogResults.width
                            height: section.length ? catalogGroupLabel.implicitHeight + 6 * importGuide.uiScale : 0
                            SectionLabel { id: catalogGroupLabel; visible: parent.section.length > 0; x: Math.round(12 * importGuide.uiScale); text: parent.section.toUpperCase() }
                        }
                        // One band a row, as in Versions: the abbreviation, the name, then what it is in (or what it is doing).
                        delegate: Item {
                            id: catalogRow
                            required property var modelData
                            required property int index
                            readonly property bool current: index === importGuide.catalogIndex
                            readonly property bool downloading: catalog.busy && app.downloadId === modelData.id
                            // Downloaded, it is read into the library: the same bar goes on.
                            readonly property bool importing: bible.busy && app.importingCatalogId === modelData.id
                            readonly property real progress: Math.max(0, Math.min(1, importing ? bible.importProgress : catalog.progress))
                            objectName: "catalogRow:" + modelData.id
                            width: catalogResults.width
                            implicitHeight: catalogRowContent.implicitHeight + Math.round(20 * importGuide.uiScale)
                            Rectangle {
                                objectName: "catalogRowTint:" + catalogRow.modelData.id
                                anchors.fill: parent
                                // Current: the accent tint; hovered: the surface tint.
                                visible: catalogRow.current || catalogRowMouse.containsMouse
                                color: catalogRow.current ? app.tint(desktop.accent, 0.11) : desktop.surface
                                radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
                            }
                            MouseArea {
                                id: catalogRowMouse
                                objectName: "catalogRowMouse:" + catalogRow.modelData.id
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: importGuide.catalogIndex = catalogRow.index
                                onDoubleClicked: { importGuide.catalogIndex = catalogRow.index; importGuide.installCurrent() }
                            }
                            RowLayout {
                                id: catalogRowContent
                                x: Math.round(12 * importGuide.uiScale); y: Math.round(10 * importGuide.uiScale)
                                width: parent.width - 2 * x
                                spacing: 10 * importGuide.uiScale
                                Label {
                                    text: catalogRow.modelData.abbreviation
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    color: catalogRow.current ? desktop.accent : desktop.foreground
                                    font.pixelSize: 13 * importGuide.uiScale; font.weight: Font.Medium
                                    Layout.preferredWidth: Math.round(52 * importGuide.uiScale)
                                    Layout.alignment: Qt.AlignTop
                                }
                                Label { text: catalogRow.modelData.name; textFormat: Text.PlainText; color: desktop.foreground; font.pixelSize: 14 * importGuide.uiScale; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                Label {
                                    objectName: "catalogInstalled:" + catalogRow.modelData.id
                                    visible: app.installedVersion(catalogRow.modelData.id) && !catalogStatus.visible
                                    text: "installed"; color: desktop.accent; font.pixelSize: 11 * importGuide.uiScale
                                    Layout.alignment: Qt.AlignTop
                                }
                                Label {
                                    id: catalogStatus
                                    objectName: "catalogStatus:" + catalogRow.modelData.id
                                    visible: catalogRow.downloading || catalogRow.importing
                                    text: (catalogRow.importing ? "Installing… " : "Downloading… ") + (catalogRow.progress > 0 ? Math.round(catalogRow.progress * 100) + "%" : "")
                                    color: desktop.foreground; font.pixelSize: 11 * importGuide.uiScale
                                    Layout.alignment: Qt.AlignTop
                                }
                                Label {
                                    objectName: "catalogFacts:" + catalogRow.modelData.id
                                    visible: !catalogStatus.visible && !app.installedVersion(catalogRow.modelData.id)
                                    text: catalogRow.modelData.compatibilityReason || (catalogRow.modelData.languageEnglishName || catalogRow.modelData.language)
                                    textFormat: Text.PlainText; color: desktop.muted; font.pixelSize: 11 * importGuide.uiScale
                                    horizontalAlignment: Text.AlignRight; wrapMode: Text.Wrap
                                    Layout.maximumWidth: catalogRow.width * 0.4; Layout.alignment: Qt.AlignTop
                                }
                            }
                            // The download's progress, then the import's: a thin bar along the row's foot.
                            ProgressBar {
                                objectName: "catalogProgress:" + catalogRow.modelData.id
                                visible: catalogRow.downloading || catalogRow.importing
                                x: catalogRowContent.x; width: catalogRowContent.width
                                anchors.bottom: parent.bottom; anchors.bottomMargin: Math.round(3 * importGuide.uiScale)
                                height: Math.max(2, Math.round(2 * importGuide.uiScale))
                                from: 0; to: 1; value: catalogRow.progress; indeterminate: catalogRow.progress <= 0
                            }
                        }
                    }
            Label {
                        objectName: "catalogEmpty"
                        visible: catalogResults.count === 0
                        text: catalogSearch.text.trim().length || !catalog.entries.length ? "No matching versions" : "Every version in the catalog is installed"
                        color: desktop.muted; Layout.fillWidth: true; wrapMode: Text.Wrap
                    }
            Label { objectName: "catalogError"; text: catalog.error || app.downloadMessage || bible.error; visible: text.length > 0; textFormat: Text.PlainText; color: desktop.error; Layout.fillWidth: true; wrapMode: Text.Wrap; Accessible.role: Accessible.AlertMessage }
            RowLayout {
                visible: catalog.busy || ((catalog.error.length > 0 || app.downloadMessage.length > 0) && app.downloadId.length > 0)
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                QuietButton { objectName: "catalogCancel"; text: "Cancel"; focusTarget: catalogSearch; onClicked: app.cancelDownload() }
                QuietButton { objectName: "catalogRetry"; text: "Retry"; focusTarget: catalogSearch; visible: !catalog.busy; enabled: !bible.busy; onClicked: { if (app.pendingDownload.toString().length) app.importDownloaded(); else app.installVersion(app.downloadId) } }
            }
            // What the cursor's version is, in a line or two, and what the catalog is.
            RowLayout {
                Layout.fillWidth: true
                spacing: 10 * importGuide.uiScale
                Label {
                    id: catalogDescription
                    objectName: "catalogDescription"
                    text: importGuide.catalogEntry ? importGuide.catalogEntry.blurb || importGuide.catalogEntry.description || "" : ""
                    textFormat: Text.PlainText; color: desktop.muted; font.pixelSize: 12 * importGuide.uiScale
                    wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                    Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                    // (Two lines' room always, so the list does not move with the cursor.)
                    Layout.preferredHeight: Math.ceil(2 * descriptionMetrics.lineSpacing)
                    FontMetrics { id: descriptionMetrics; font: catalogDescription.font }
                }
                QuietButton {
                    objectName: "catalogAboutToggle"
                    text: "About this catalog"
                    font.pixelSize: 12 * importGuide.uiScale
                    compact: true
                    emphasized: importGuide.aboutShown
                    focusTarget: catalogSearch
                    Layout.alignment: Qt.AlignTop
                    onClicked: importGuide.aboutShown = !importGuide.aboutShown
                }
            }
            // About this catalog: where it comes from, what installs, and Refresh.
            ColumnLayout {
                objectName: "catalogAbout"
                visible: importGuide.aboutShown
                Layout.fillWidth: true
                spacing: 8 * importGuide.uiScale
                FineRule { Layout.fillWidth: true }
                Label {
                    objectName: "importSupported"
                    text: "These versions come from AO Lab's catalog, kept with " + desktop.appName + " so it lists them offline. English versions install once their books and numbering check out; other languages are listed, but not yet supported."
                    color: desktop.muted; font.pixelSize: 13 * importGuide.uiScale; wrapMode: Text.Wrap; Layout.fillWidth: true
                }
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Refresh to list what AO Lab has added since."; color: desktop.muted; font.pixelSize: 13 * importGuide.uiScale; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    QuietButton {
                        objectName: "catalogRefresh"; text: "Refresh"; compact: true
                        font.pixelSize: 13 * importGuide.uiScale
                        keys: KeyNotation.format("Ctrl+R"); tip: "Refresh the catalog from AO Lab · " + keys
                        enabled: !bible.busy && !catalog.busy; focusTarget: catalogSearch
                        onClicked: importGuide.refreshCatalog()
                    }
                }
            }
            FineRule { Layout.fillWidth: true }
            // One footer line, as in Versions: the list's keys, then the current row's action.
            RowLayout {
                Layout.fillWidth: true
                spacing: 4 * importGuide.uiScale
                HintRow {
                    objectName: "importGuideHints"
                    Layout.fillWidth: true
                    theme: desktop
                    pixelSize: 11 * importGuide.uiScale
                    parts: [["Return", "install", function() { importGuide.installCurrent() }, !!importGuide.catalogEntry && !bible.busy && !catalog.busy],
                        ["Shift+Return", "details", function() { importGuide.showCurrentDetails() }, !!importGuide.catalogEntry],
                        ["Ctrl+I", "import a file…", function() { importGuide.chooseZip() }, !bible.busy && !catalog.busy],
                        ["Ctrl+R", "refresh", function() { importGuide.refreshCatalog() }, !bible.busy && !catalog.busy]]
                }
                QuietButton {
                    id: catalogInstall
                    objectName: "catalogInstall"
                    font.pixelSize: 13 * importGuide.uiScale
                    implicitHeight: 38 * importGuide.uiScale
                    text: "Install"
                    keys: KeyNotation.format("Return")
                    emphasized: true
                    focusTarget: catalogSearch
                    enabled: !!importGuide.catalogEntry && !bible.busy && !catalog.busy
                    onClicked: importGuide.installCurrent()
                }
            }
        }
    }

    ModalCard {
        id: catalogDetails
        objectName: "catalogDetails"
        property var entry: null
        onClosed: { if (importGuide.visible) catalogSearch.forceActiveFocus(); else if (versionDialog.visible) versionResults.forceActiveFocus(); else app.restorePanelFocus() }
        onVisibleChanged: if (visible) { detailsScroll.contentItem.contentY = 0; detailsScroll.forceActiveFocus() }
        contentItem: ColumnLayout {
            spacing: 12 * app.scale
            KeyScrollView {
                id: detailsScroll
                objectName: "detailsScroll"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(detailsContent.implicitHeight, app.height - 150)
                contentWidth: availableWidth
                clip: true
                ColumnLayout {
                    id: detailsContent
                    width: detailsScroll.availableWidth
                    spacing: 16 * app.scale
                    Label { text: "Details & Attribution"; color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium; wrapMode: Text.Wrap; Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom }
                    Label { text: catalogDetails.entry ? catalogDetails.entry.name : ""; textFormat: Text.PlainText; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Label { objectName: "catalogCopyright"; text: catalogDetails.entry ? catalogDetails.entry.copyright : ""; textFormat: Text.PlainText; color: desktop.muted; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    QuietButton { objectName: "catalogProvider"; text: "Version permissions ↗"; visible: !!catalogDetails.entry && !!catalogDetails.entry.detailsUrl; compact: true; onClicked: desktop.openExternal(catalogDetails.entry.detailsUrl) }
                    QuietButton { text: "Close"; Layout.alignment: Qt.AlignRight; onClicked: catalogDetails.close() }
                }
            }
            HintRow {
                objectName: "detailsHints"
                Layout.fillWidth: true
                theme: desktop
                pixelSize: 11 * app.scale
                parts: [[["J", "K"], "scroll"]]
            }
        }
    }

    FileDialog {
        id: importDialog
        objectName: "importDialog"
        title: "Add version"
        fileMode: FileDialog.OpenFile
        nameFilters: ["AO complete JSON (*.json)"]
        onAccepted: app.importChosen(selectedFile)
        onVisibleChanged: { if (!visible) app.restorePanelFocus() }
    }
    FolderDialog {
        id: exportDialog
        objectName: "exportDialog"
        title: "Export your marks as Markdown — choose a folder"
        onAccepted: { if (!app.flushNote()) return; app.attempting("export your marks"); if (bible.exportNotes(selectedFolder)) app.notify("Exported your marks as Markdown", true) }
        onVisibleChanged: { if (!visible) app.restorePanelFocus() }
    }
    ModalCard {
        id: backupScope
        objectName: "backupScope"
        property bool choosePending: false
        height: Math.min(470 * app.scale, app.height - 48)
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { backupScopeScroll.contentItem.contentY = 0; backupChoose.forceActiveFocus() }
        onClosed: {
            const choose = choosePending
            choosePending = false
            if (choose) Qt.callLater(function() {
                if (app.actionAvailable("backup") && app.flushNote()) backupDialog.open()
                else app.restorePanelFocus()
            })
            else app.restorePanelFocus()
        }
        contentItem: ColumnLayout {
            spacing: 12 * app.scale
            // ← → move between Cancel and Choose file…; the scroll keys scroll.
            Keys.onPressed: function(event) {
                if ((event.key === Qt.Key_Left || event.key === Qt.Key_Right) && event.modifiers === Qt.NoModifier) {
                    if (backupCancel.activeFocus && backupChoose.enabled) backupChoose.forceActiveFocus(); else backupCancel.forceActiveFocus()
                    event.accepted = true
                    return
                }
                app.scrollKey(backupScopeScroll.contentItem as Flickable, event)
            }
            Label {
                text: "Back up your marks"
                color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium
                Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom; wrapMode: Text.Wrap
            }
            OverlayScrollView {
                id: backupScopeScroll
                objectName: "backupScopeScroll"
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true
                Label {
                    objectName: "backupScopeExplanation"
                    width: backupScopeScroll.availableWidth
                    text: "This backup holds the highlights, notes, and tags of every installed version, with the Desk and each version's reading place.\n\n"
                        + "Marks kept for a removed version are not included: reimport it first.\n\n"
                        + "Bible text, source JSON files, History, the ribbon, and preferences are not included."
                    textFormat: Text.PlainText; color: desktop.foreground
                    font.pixelSize: 14 * app.scale; wrapMode: Text.Wrap
                }
            }
            FineRule { Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                QuietButton {
                    id: backupCancel
                    objectName: "backupCancel"
                    text: "Cancel"
                    onClicked: backupScope.close()
                }
                QuietButton {
                    id: backupChoose
                    objectName: "backupChoose"
                    text: "Choose file…"
                    emphasized: true
                    enabled: app.actionAvailable("backup")
                    onClicked: { if (!app.flushNote()) return; backupScope.choosePending = true; backupScope.close() }
                }
            }
            HintRow {
                objectName: "backupScopeHints"
                theme: desktop
                parts: [app.confirmationHintParts(backupCancel, backupChoose, backupScope)[0], [["J", "K"], "scroll"]]
                    .concat(app.confirmationHintParts(backupCancel, backupChoose, backupScope).slice(1))
                pixelSize: 11 * app.scale
                Layout.fillWidth: true
            }
        }
    }
    FileDialog {
        id: backupDialog
        objectName: "backupDialog"
        title: "Back up your marks"
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: ["JSON backup (*.json)"]
        onAccepted: { if (!app.flushNote()) return; app.attempting("back up your marks"); if (bible.exportBackup(selectedFile)) app.notify("Backup saved", true) }
        onVisibleChanged: { if (!visible) app.restorePanelFocus() }
    }
    FileDialog {
        id: restoreDialog
        objectName: "restoreDialog"
        title: "Restore a backup of your marks"
        fileMode: FileDialog.OpenFile
        nameFilters: ["JSON backup (*.json)"]
        onAccepted: app.requestRestore(selectedFile)
        // Cancelled: the keyboard returns to the panel or reader it came from.
        onRejected: app.restorePanelFocus()
        onVisibleChanged: if (!visible) app.restorePanelFocus()
    }

    ModalCard {
        id: restoreConfirmation
        objectName: "restoreConfirmation"
        property url backupFile
        // Outside clicks cancel, like esc; they never reach what is underneath.
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { restoreCancel.forceActiveFocus() }
        Shortcut {
            sequences: ["Left", "Up", "Right", "Down"]
            enabled: restoreConfirmation.opened && !errorDialog.visible
            onActivated: {
                if (restoreCancel.activeFocus) restoreConfirm.forceActiveFocus()
                else restoreCancel.forceActiveFocus()
            }
        }
        onClosed: { backupFile = ""; app.restorePanelFocus() }
        contentItem: ColumnLayout {
            spacing: 18
            Label {
                text: "Restore this backup?"
                color: desktop.foreground
                font.pixelSize: app.modalTitleSize; font.weight: Font.Medium
                Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom
                wrapMode: Text.Wrap
            }
            Label {
                objectName: "restoreBackupPath"
                text: restoreConfirmation.backupFile.toString()
                textFormat: Text.PlainText
                color: desktop.muted
                font.pixelSize: 12 * app.scale
                Layout.fillWidth: true
                wrapMode: Text.WrapAnywhere
            }
            Label {
                objectName: "restoreScopeExplanation"
                text: "This replaces the highlights, notes, tags, Desk passages, and reading place of each version in the backup; other versions are untouched. A backup from an earlier " + desktop.appName + " holds one version, and restores into it while you read it (" + bible.versionAbbreviation + " now). Your Bible text and preferences stay as they are."
                color: desktop.foreground
                font.pixelSize: 14 * app.scale
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
            Label {
                visible: bible.error.length > 0
                text: bible.error
                color: desktop.error
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                QuietButton {
                    id: restoreCancel
                    objectName: "restoreCancel"
                    text: "Cancel"
                    onClicked: restoreConfirmation.close()
                }
                QuietButton {
                    id: restoreConfirm
                    objectName: "restoreConfirm"
                    text: "Restore"
                    emphasized: true
                    onClicked: app.confirmRestore()
                }
            }
            HintRow {
                objectName: "restoreHints"
                theme: desktop
                parts: app.confirmationHintParts(restoreCancel, restoreConfirm, restoreConfirmation)
                pixelSize: 11 * app.scale
                Layout.fillWidth: true
            }
        }
    }

    // Once, the keys to start with: a strip above the footer, centered beside
    // docked Notes (what can follow a waiting key shows in the key header).
    function introParts() {
        return [[["J", "K"], "verses"], [["H", "L"], "chapters"], [actionKeys("books")[0], "go to", function() { app.runCommand("books") }],
            [actionKeys("notes")[0], "note", function() { app.runCommand("notes") }],
            [actionKeys("help")[0], "all keys", function() { app.dismissKeyStrip(); app.runCommand("help") }]]
    }
    Rectangle {
        id: keyStrip
        objectName: "keyStrip"
        parent: Overlay.overlay
        visible: app.keyStripShown && bible.ready && !app.modalOpen && !app.findPromptOpen
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.horizontalCenterOffset: -app.chromeDock / 2
        anchors.bottom: parent.bottom
        anchors.bottomMargin: app.footerMargin + app.footerHeight + 12 * app.controlScale
        width: Math.min(560 * app.scale, app.stageWidth - 48)
        height: keyStripRow.implicitHeight + 16 * app.scale
        radius: Math.min(desktop.cornerRadius, height / 2)
        color: desktop.surface
        border.color: desktop.border
        RowLayout {
            id: keyStripRow
            anchors.verticalCenter: parent.verticalCenter
            x: 16 * app.scale
            width: parent.width - 2 * x
            spacing: 12 * app.scale
            HintRow {
                objectName: "keyStripHints"
                theme: desktop
                parts: keyStrip.visible ? app.introParts() : []
                pixelSize: 12 * app.scale
                Layout.fillWidth: true
            }
            QuietButton {
                objectName: "keyStripClose"
                glyph: "close-down"; compact: true
                keys: KeyNotation.format("Escape"); tip: "Close · " + keys
                Accessible.name: "Close the key strip"
                onClicked: app.dismissKeyStrip()
            }
        }
    }
    ModalCard {
        id: errorDialog
        objectName: "errorDialog"
        property string message: ""
        // Focus at once, while the modal is still fading in.
        onVisibleChanged: if (visible) { errorDismiss.forceActiveFocus() }
        onClosed: app.restorePanelFocus()
        contentItem: ColumnLayout {
            spacing: 16 * app.scale
            Label { objectName: "focusedErrorTitle"; text: app.errorTitle; textFormat: Text.PlainText; color: desktop.foreground; font.pixelSize: app.modalTitleSize; font.weight: Font.Medium; wrapMode: Text.Wrap; Layout.fillWidth: true; Layout.rightMargin: app.modalTitleRoom }
            Label { objectName: "focusedErrorMessage"; text: errorDialog.message; textFormat: Text.PlainText; color: desktop.foreground; wrapMode: Text.Wrap; Layout.fillWidth: true; Accessible.role: Accessible.AlertMessage }
            QuietButton { id: errorDismiss; objectName: "errorDialogDismiss"; text: "Dismiss"; Layout.alignment: Qt.AlignRight; onClicked: errorDialog.close() }
            HintRow {
                objectName: "errorDialogHints"
                theme: desktop
                parts: [["Return", "dismiss", function() { errorDialog.close() }]]
                pixelSize: 11 * app.scale
                Layout.fillWidth: true
            }
        }
    }

    Popup {
        id: busyPopup
        objectName: "busyPopup"
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(410 * app.scale, app.width - 64)
        padding: 28
        modal: true
        closePolicy: Popup.NoAutoClose
        // A version installing from the catalog covers nothing: Add version's
        // row shows it, and with that closed the version read stays readable
        // until the new one takes its place. (With neither, as on a first
        // run, this is all there is to see.)
        visible: bible.busy && !(app.importingCatalogId.length > 0 && (importGuide.visible || bible.ready))
        background: Rectangle { radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.background; border.color: desktop.border }
        Overlay.modal: Rectangle { color: app.tint(desktop.background, 0.78) }
        contentItem: ColumnLayout {
            spacing: 20
            BusyIndicator { running: bible.busy; Layout.alignment: Qt.AlignHCenter; implicitWidth: 36; implicitHeight: 36 }
            Label { text: "Preparing your library"; color: desktop.foreground; font.pixelSize: 21 * app.scale; font.weight: Font.Medium; Layout.alignment: Qt.AlignHCenter }
            Label { text: bible.status || "Adding a version to your library…"; color: desktop.muted; font.pixelSize: 13 * app.scale; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; Layout.fillWidth: true }
            ProgressBar {
                id: importProgressBar
                Layout.fillWidth: true
                from: 0
                to: 1
                value: Math.max(0, Math.min(1, bible.importProgress))
                indeterminate: bible.importProgress <= 0
                background: Rectangle { implicitHeight: 3; radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.surface }
                contentItem: Item { implicitHeight: 3; Rectangle { width: importProgressBar.indeterminate ? parent.width * 0.15 : parent.width * importProgressBar.visualPosition; height: parent.height; radius: Math.min(desktop.cornerRadius, width / 2, height / 2); color: desktop.accent } }
            }
            Label { text: "Everything stays on this device."; color: desktop.muted; font.pixelSize: 11 * app.scale; Layout.alignment: Qt.AlignHCenter }
        }
    }

    // A toast speaks from the footer's centre, where the passage stands
    // (it steps aside for the moment), so it covers no text: a change in
    // the accent, with the key that undoes it; a key that cannot act, in
    // the theme's red after a cross. A longer one grows upward, on the
    // page's own colour.
    Rectangle {
        parent: Overlay.overlay
        // At the footer's middle; over the footer where the middle has no room for it
        // (a narrow window: beside a mode's chip and passage, or between the footer's side buttons).
        x: Math.round((parent.width - app.chromeDock - width) / 2)
        readonly property bool raised: app.modeTakesFooter ? x < modeHeaders.x + modeHeaders.lead + 220 * app.scale // (Room for some of the line's keys.)
            : (leftActions.visible && x < leftActions.x + leftActions.width + app.footerGroupGap / 2)
                || (floatingActions.visible && x + width > floatingActions.x - app.footerGroupGap / 2)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: app.footerMargin + (raised ? app.footerHeight + Math.round(6 * app.scale) : 0)
        // (The text's room comes from the window, never from this frame: no layout loop.)
        readonly property real room: Math.max(60, app.stageWidth - 2 * Math.max(24, app.footerSideInset) - 36)
        width: toastRow.width + 36
        height: Math.max(app.footerHeight, toast.height + 16)
        radius: Math.min(desktop.cornerRadius, width / 2, height / 2)
        // (Over the text it floats, as a menu does: the surface inside a hairline.)
        color: raised ? desktop.surface : desktop.background
        border.width: raised ? 1 : 0
        border.color: desktop.border
        // Toasts fade in and out (paint-only).
        id: toastFrame
        objectName: "toastFrame"
        readonly property bool shown: toastTimer.running && (!bible.focusMode || app.toastInFocus)
        opacity: shown ? 1 : 0
        visible: shown || opacity > 0
        Behavior on opacity { NumberAnimation { duration: app.fadeMs; easing.type: Easing.OutQuad } }
        Row {
            id: toastRow
            anchors.centerIn: parent
            spacing: Math.round(10 * app.scale)
            Label {
                objectName: "toastRefusal"
                visible: app.toastRefused
                anchors.verticalCenter: parent.verticalCenter
                text: "\u2715"
                color: toast.color
                font.pixelSize: 13 * app.scale
            }
            Label {
                id: toast; objectName: "toast"
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, toastFrame.room - (toastUndo.visible ? toastUndo.width + toastRow.spacing : 0) - (app.toastRefused ? 24 * app.scale : 0))
                wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
                color: app.toastRefused ? app.refusalInk : desktop.accent
                font.pixelSize: 13 * app.scale; Accessible.role: Accessible.AlertMessage
            }
            Row {
                id: toastUndo
                objectName: "toastUndo"
                visible: app.toastUndoable && !app.toastRefused
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(5 * app.scale)
                Shared.KeyCap { theme: desktop; pixelSize: 12 * app.scale; key: KeyNotation.format(app.actionKeys("undo")[0] || "U") }
                Label { text: "undo"; color: desktop.muted; font.pixelSize: 12 * app.scale; anchors.verticalCenter: parent.verticalCenter }
            }
        }
    }
    Timer { id: toastTimer; objectName: "toastTimer"; interval: 2000 }
    Timer { id: countTimer; interval: 2000; onTriggered: app.clearCount() }
    Timer { id: positionSaveTimer; interval: 350; onTriggered: app.savePosition() }
    Timer { id: historyDwellTimer; objectName: "historyDwellTimer"; interval: app.historyDwellMs; onTriggered: app.recordVisit() }
    Timer { id: readingModeRestoreTimer; interval: 0; onTriggered: app.restorePosition(app.hasSelection) }
    Timer {
        id: deleteFocusTimer
        interval: 0
        onTriggered: {
            if (app.marksOpen && app.marginKeys) app.moveSaved(0)
            else app.restorePanelFocus()
        }
    }
    Timer {
        id: positionTimer
        interval: 80
        onTriggered: app.finishRestore()
    }
    function finishRestore() {
        const reveal = revealIdentity === selectionIdentity && !focusLayout
        revealIdentity = ""
        if (positionJumpToSelection && bible.selectedStart > 0) placeVerse(reveal ? bible.selectedStart : bible.cursorVerse, true, !restoreSlides)
        else {
            // A place as a share of the chapter's height wants all of its rows
            // (a long chapter's still coming: made now; one made ahead has them).
            if (verseHost.item && verseHost.item.building && bible.readingPosition > 0) { verseHost.item.finish(); layOutReader() }
            setReaderY(chapterTopY() + chapterTravel() * Math.max(0, Math.min(1, bible.readingPosition)))
        }
        restoringPosition = false
        followRestored()
    }
    // Follow: what this window reads (the passage, and the verse at the top
    // with how far into it), sent to the window beside as it changes, at most
    // once a frame (Qt.callLater gathers a frame's changes), so the window
    // beside scrolls along with this one; and the window beside's, taken
    // without sending it back (followApplying).
    property bool growingRows: false
    function queueFollow() { if (following && !followApplying && !growingRows) Qt.callLater(app.emitFollow) }
    // Nothing is sent while this window restores or places a moved selection
    // (emitFollow): the place it ends at is (a j that scrolls nothing too).
    onRestoringPositionChanged: if (!restoringPosition) { queueFollow(); if (bookWindow) Qt.callLater(app.extendBook) }
    Connections {
        target: bible
        enabled: app.following
        function onSelectionChanged() { app.queueFollow() }
    }
    property bool followApplying: false
    // A followed move to another chapter waits for this window's restore to
    // lay it out; this window's own move meanwhile (another selection) drops it.
    property var pendingFollow: null
    property string pendingFollowIdentity: ""
    // Where the verse at index i of verseRows begins (readerColumn's y).
    // Following reads a few of these every frame: the numbers come from
    // verseRows, never from converting bible.verses' rows.
    function verseStartAt(i) {
        const block = blockLoader.item as BlockReader
        if (block) return blockLoader.mapToItem(readerColumn, 0, block.verseRect(verseRows[i]).y).y
        const row = rowItem(i) as VerseItem
        return row ? verseHost.y + row.y + row.textOffset : NaN
    }
    // Its top and the next verse's (the column's end after the last).
    function verseSpanAt(i) {
        // (The last row made, of a long chapter still making them: to the column's end.)
        const next = i + 1 < verseRows.length ? verseStartAt(i + 1) : NaN
        return { top: verseStartAt(i), bottom: isNaN(next) ? readerColumn.height : next }
    }
    // The verse at the top of the view and how far into it (0 to 1) the view
    // begins, as it is now (mid-slide too: the window beside slides along);
    // above the first verse (the chapter title), how far above it.
    function followTop() { return verseAtLine(reading.contentY) }
    // The same at any line of the text (readerColumn's y); `first`: where
    // the first verse begins.
    function verseAtLine(top) {
        const count = verseRows.length
        if (!count) return { verse: 0, fraction: 0, above: 0, first: 0 }
        // (Among the rows made, in a long chapter still making them.)
        const lowest = continuousReader ? 0 : Math.min(rowsFirst, count - 1), highest = continuousReader ? count - 1 : Math.max(lowest, Math.min(rowsEnd, count) - 1)
        const first = verseStartAt(lowest)
        if (!(first <= top)) return { verse: verseRows[lowest], fraction: 0, above: isNaN(first) ? 0 : first - top, first: isNaN(first) ? 0 : first }
        // The last verse that begins at or above the top: verses begin in order.
        let low = lowest, high = highest
        while (low < high) {
            const middle = Math.ceil((low + high) / 2)
            if (verseStartAt(middle) <= top) low = middle
            else high = middle - 1
        }
        const span = verseSpanAt(low)
        return { verse: verseRows[low], fraction: Math.max(0, Math.min(1, (top - span.top) / Math.max(1, span.bottom - span.top))), above: 0, first: first }
    }
    function followLocation() {
        const top = followTop()
        return { book: bible.book, chapter: bible.chapter, scope: hasSelection ? bible.tagScope() : null,
                 topVerse: top.verse, topFraction: top.fraction, topAbove: top.above }
    }
    function emitFollow() {
        if (!following || followApplying || restoringPosition || !bible.ready || bible.busy) return
        followMoved(followLocation())
    }
    function followTo(location) {
        if (!location || !bible.ready || bible.busy) return
        const scope = location.scope ? Object.assign({}, location.scope, { versionId: bible.versionId })
            : { versionId: bible.versionId, book: location.book, chapter: location.chapter, start: 0, endBook: location.book, endChapter: location.chapter, end: 0 }
        const here = hasSelection ? bible.tagScope() : null
        const sameChapter = location.book === bible.book && location.chapter === bible.chapter
        const same = sameChapter
            && (scope.start === 0 ? !here : !!here && ["book", "chapter", "start", "endBook", "endChapter", "end"].every(function(key) { return here[key] === scope[key] }))
        followApplying = true
        Qt.callLater(function() { app.followApplying = false })
        if (same) {
            // Mid-restore (a window just opened, or a version just loaded): its restore applies it.
            if (restoringPosition) { pendingFollow = location; pendingFollowIdentity = selectionIdentity; return }
            applyFollowScroll(location)
            return
        }
        if (!flushNote()) return
        // Another selection in the chapter shown: only the selection moves,
        // at once, and the scroll with it; no restore, frame after frame.
        if (sameChapter && !restoringPosition && followSelect(scope)) {
            syncNote()
            applyFollowScroll(location)
            return
        }
        // Where this version lacks the verses: their chapter; lacking that, nothing moves.
        if (!bible.restoreSelection(scope, false, -1)
                && !bible.restoreSelection({ versionId: bible.versionId, book: location.book, chapter: location.chapter, start: 0, end: 0 }, false, -1)) {
            bible.clearError()
            notify("Not in " + bible.versionAbbreviation, true)
            return
        }
        pendingFollow = location
        pendingFollowIdentity = selectionIdentity
        syncNote()
    }
    // A followed selection (scope) in the chapter shown: its verses, or none
    // where this version lacks them. False for one reaching into another
    // chapter, which restores instead.
    function followSelect(scope) {
        if (scope.start !== 0 && (scope.book !== bible.book || scope.chapter !== bible.chapter
                || scope.endBook !== bible.book || scope.endChapter !== bible.chapter)) return false
        if (scope.start === 0 || !verseRows.includes(scope.start) || !verseRows.includes(scope.end)) {
            if (hasSelection) bible.clearSelection()
            return true
        }
        selectionAnchor = scope.start
        bible.selectVerses(scope.start, scope.end)
        return true
    }
    // After a followed move's chapter is laid out: its scroll, unless this
    // window has moved on since (then the window beside follows it instead).
    function followRestored() {
        const location = pendingFollow
        pendingFollow = null
        if (!location || selectionIdentity !== pendingFollowIdentity) { queueFollow(); return }
        followApplying = true
        applyFollowScroll(location)
        Qt.callLater(function() { app.followApplying = false })
    }
    function applyFollowScroll(location) {
        const index = location.topVerse ? verseRows.indexOf(location.topVerse) : -1
        if (index < 0) return
        const span = verseSpanAt(index)
        if (isNaN(span.top)) return
        const target = clampReaderY(location.topAbove > 0 ? span.top - location.topAbove
            : span.top + location.topFraction * Math.max(0, span.bottom - span.top))
        if (Math.abs(target - reading.contentY) >= 1) setReaderY(target)
    }
    // A version beside the one read: in a column of this window while it
    // has room for one more, else (or asked for: inWindow) in a window
    // beside this one, the two following each other.
    function openBeside(versionId, inWindow) {
        if (!bible.ready || bible.busy || !flushNote()) { rejected(); return }
        const name = versionShortName(versionId)
        if (!inWindow && columnsShown.includes(versionId)) { rejected(name + " is already beside"); return }
        if (!inWindow && columnFits) {
            setColumns(columnIds.filter(function(id) { return id !== versionId }).concat([versionId]))
            notify("Opened " + name + " beside", true)
            return
        }
        closeColumn(versionId, true)
        besideRequested(versionId)
    }
    Connections {
        target: catalog
        function onDownloadFinished(file) {
            if (app.closingWindow || !app.downloadId.length) return
            app.pendingDownload = file
            app.importDownloaded()
        }
    }
    Connections {
        target: bible
        function onVersionChanged() {
            app.swapColumn()
            if (app.paletteTextMode) app.scheduleBibleSearch()
        }
        function onSearchChanged() { Qt.callLater(app.restoreSearchPalette) }
        function onErrorChanged() {
            if (bible.error.length) {
                app.errorTitle = app.attempt.length ? "Couldn't " + app.attempt : "Something went wrong"
                sounds.play("error")
            }
            Qt.callLater(app.showFocusedError)
        }
        function onBusyChanged() {
            if (!bible.busy) {
                if (app.importingCatalogId.length && bible.ready && !bible.error.length && bible.versionId === app.importingCatalogId) {
                    app.notify((app.replacingCatalogVersion ? "Reimported " : "Installed ") + bible.versionAbbreviation, true)
                    if (importGuide.visible) importGuide.kept = importGuide.kept.concat([app.importingCatalogId])
                }
                app.importingCatalogId = ""
                Qt.callLater(app.forgetAttempt)
                Qt.callLater(app.showFocusedError)
            }
        }
        function onVersesChanged() {
            // New marks (an undo while selecting characters) keep a character
            // selection; another chapter ends it (onNavigationChanged).
            app.relayoutTextSelection()
            if (app.selectionBarWanted) Qt.callLater(app.placeSelectionBar)
            app.draggingText = false
            app.dragAnchorRow = -1
        }
        // Open Notes follows the selection, however it moves.
        function onSelectionChanged() {
            if (app.notesOpen && !noteEditor.activeFocus) Qt.callLater(app.syncNote)
            app.updateContextChapters()
            app.trackRange()
        }
        // Marks changed (here or in another window): chapters shown beside show them.
        function onCollectionChanged() { Qt.callLater(app.refreshContextMarks) }
        function onDeskChanged() { app.syncDesk() }
        function onNavigationChanged() {
            app.selectionBarWanted = false
            app.clearTextSelection()
            app.draggingText = false
            app.dragAnchorRow = -1
            app.clearCount()
            if (!app.movingSelection) {
                app.verseMode = false
                app.selectionAnchor = bible.crossChapterSelection ? 0 : bible.selectedStart
                app.beginRestore(true, true)
            }
            app.syncNote()
            // Reading another chapter (h, l, or any jump) restarts the History
            // dwell; verse steps inside one chapter keep it running.
            if (bible.versionId + ":" + bible.book + ":" + bible.chapter !== app.dwellChapterKey) app.restartDwell()
        }
        function onHistoryChanged() {
            if (!bible.historyEnabled) { historyDwellTimer.stop(); if (paletteHistory) resetBooks() }
            else if (app.dwellPending && !historyDwellTimer.running) historyDwellTimer.restart()
        }
    }
    Component.onCompleted: {
        syncVerseRows()
        focusLayout = bible.focusMode; marginFocusLevel = focusLayout ? 0 : 1; marginNotesOn = bible.marginNotes; outlineOn = bible.chapterOutline
        columnVersion = bible.versionId; columnIds = Array.from(bible.savedColumns())
        readerInitialized = true; syncNote(); loadSavedDesk(); updateContextChapters(); trackRange(); restorePosition(); restartDwell(); scheduleMargins()
    }
    onClosing: function(close) {
        close.accepted = flushNote()
        // Scrolled to another chapter of the span, closed before resting there: that one is read.
        if (close.accepted) followReading(true)
        // A long chapter's rows still coming: all of them, to save where it is in it.
        if (verseHost.item && verseHost.item.building) { verseHost.item.finish(); layOutReader() }
        savePosition()
        if (close.accepted) { closingWindow = true; cancelDownload() }
    }

    Instantiator {
        model: app.actions.filter(function(action) { return app.globallyBound(action) && !action.sequences.some(function(sequence) { return sequence.startsWith("Z, ") || sequence.startsWith("G, ") }) })
        delegate: Shortcut {
            required property var modelData
            // Application context reaches the notes drawer's popup focus scope;
            // only the active reader window may register its catalog shortcuts.
            context: Qt.ApplicationShortcut
            // End stays a plain chapter edge (its own Shortcut); shift G also takes a count (20G).
            sequences: modelData.id === "last" ? ["Shift+G"] : modelData.sequences.concat(modelData.aliases || [])
            enabled: app.active && app.shortcutEnabled(modelData)
            // Verse motions repeat on our own timer, without the platform delay.
            autoRepeat: !app.heldKeys[modelData.id]
            // Checked again on activation: the enabled binding can lag a focus
            // change inside a popup (Notes), and typing must keep its keys.
            onActivated: { if (!app.shortcutEnabled(modelData)) return; app.runKey(modelData.id); app.beginHold(modelData.id) }
        }
    }
    Instantiator {
        model: 10
        delegate: Shortcut {
            required property int index
            sequence: String(index)
            enabled: app.readerKeys && !app.gPending
            onActivated: app.countDigit(String(index))
        }
    }
    Shortcut { sequence: "Z"; enabled: app.active && app.readerKeys && !app.zPending && !app.gPending; onActivated: { app.clearCount(); app.zPending = true; countTimer.restart() } }
    Instantiator {
        model: app.actions.filter(function(action) { return app.globallyBound(action) && action.sequences.some(function(sequence) { return sequence.startsWith("Z, ") }) })
        delegate: Shortcut {
            required property var modelData
            sequence: modelData.sequences.find(function(sequence) { return sequence.startsWith("Z, ") }).slice(3)
            enabled: app.active && app.zPending && app.actionAvailable(modelData) && app.readerKeys
            onActivated: app.runCommand(modelData.id)
        }
    }
    // g keeps a count (20gg); its keys fire even where their action cannot
    // run, so runCommand says why.
    Shortcut { objectName: "gPrefix"; sequence: "G"; enabled: app.active && app.readerKeys && !app.gPending && !app.zPending; onActivated: { app.gPending = true; countTimer.restart() } }
    Instantiator {
        model: app.actions.filter(function(action) { return app.globallyBound(action) && action.sequences.some(function(sequence) { return sequence.startsWith("G, ") }) })
        delegate: Shortcut {
            required property var modelData
            sequence: modelData.sequences.find(function(sequence) { return sequence.startsWith("G, ") }).slice(3)
            enabled: app.active && app.gPending && app.readerKeys
            onActivated: { app.gPending = false; app.runKey(modelData.id) }
        }
    }
    // alt v in the Margin (a note's editor, preview, Linked from; the Desk's);
    // the drawer is a popup, so the application context reaches it in the
    // active window only.
    Shortcut {
        objectName: "notePreviewShortcut"
        context: Qt.ApplicationShortcut
        sequences: app.actionKeys("notePreview")
        // Without a selection there is no note: the key sounds the error.
        enabled: app.active && app.marginOpen && app.focusWithin(notesDrawer.contentItem) && !app.modalOpen
        onActivated: if (app.deskOpen) app.toggleDeskPreview(); else app.toggleNotePreview()
    }
    // alt f in a note or on the Desk, written or previewed.
    Shortcut {
        objectName: "noteTidyShortcut"
        context: Qt.ApplicationShortcut
        sequences: app.actionKeys("noteTidy")
        enabled: app.active && (app.notesOpen || app.deskOpen) && app.focusWithin(notesDrawer.contentItem) && !app.modalOpen
        onActivated: app.runCommand("noteTidy")
    }
    // tab / shift tab with the keyboard in the Margin: its next panel, the one before.
    Shortcut { sequence: "Tab"; enabled: app.active && app.marginOpen && app.marginKeys && !app.modalOpen; onActivated: app.stepMargin(1) }
    Shortcut { sequence: "Shift+Tab"; enabled: app.active && app.marginOpen && app.marginKeys && !app.modalOpen; onActivated: app.stepMargin(-1) }
    Shortcut { sequence: "Home"; enabled: app.readerKeys && !app.gPending; onActivated: app.chapterEdge(false) }
    Shortcut { sequence: "End"; enabled: app.readerKeys && !app.gPending; onActivated: app.chapterEdge(true) }
    Shortcut {
        sequence: "Escape"
        enabled: app.readerKeys
        onActivated: {
            // A lone g waits for its key: esc takes back only the g (and its count).
            if (app.gPending) { app.clearCount(); return }
            if (textPopover.visible) { textPopover.close(); return }
            if (app.keyStripShown) { app.dismissKeyStrip(); return }
            if (app.selectionBarShown) { app.selectionBarWanted = false; return }
            if (app.marginOpen) {
                // Open Notes closes before the reading state it follows (search,
                // selection) changes; a text selection or a count goes first.
                // (The editor's esc only brought the keyboard here.)
                if (app.freeSelectedText.length) { app.clearTextSelection(); app.readerFocus() }
                else if (app.verseCount.length) app.clearCount()
                else if (app.closeNotes()) app.readerFocus()
                return
            }
            if (app.acceptedSearchQuery.length) { app.clearSearch(); app.readerFocus(); return }
            if (app.freeSelectedText.length) { app.clearTextSelection(); app.readerFocus(); return }
            if (app.verseCount.length) { app.clearCount(); return }
            // Visual mode or a multi-verse range collapses to the cursor before
            // Escape leaves focus mode; a single-verse selection does not block it.
            const range = app.verseMode || (app.hasSelection && bible.selectedStart !== bible.selectedEnd)
            // With nothing else to dismiss, the last esc clears the error banner.
            if (!range && !bible.focusMode && bible.error.length) { bible.clearError(); app.readerFocus(); return }
            if (range || !bible.focusMode) {
                if (!app.flushNote()) return
                if (app.verseMode || app.hasSelection) app.setVisualMode(false)
                app.readerFocus()
                return
            }
            app.runCommand("focus"); app.readerFocus()
        }
    }
}
