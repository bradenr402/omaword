pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
// qmllint disable import
import OmaWord.Reader 1.0
// qmllint enable import

// One themed context menu for every target. Entries are plain objects:
// { id, text, shortcut, enabled, run } or { separator: true } between groups.
// An entry with `choices` is a row of swatches to pick from (a highlighter's
// colors): each { id, text, key, ink or glyph, enabled, current, run }, with
// `choice` the one the row's cursor starts on (← → move it; enter picks it).
// Actions run after the menu closes and focus returns to where it was.
Popup {
    id: menu
    required property var theme
    property real uiScale: theme.textScale > 0 ? theme.textScale : 1
    property string target: ""
    property var entries: []
    // What the menu acts on ("John 3:16 · NET"): a quiet line over the
    // entries, never chosen; none where empty.
    property string header: ""
    readonly property real headerHeight: header.length ? Math.round(24 * uiScale) : 0
    property int currentIndex: -1
    // In a row of choices, the one its cursor is on.
    property int choiceIndex: 0
    function choicesAt(index) { const entry = entries[index]; return entry && entry.choices ? entry.choices : [] }
    function moveChoice(delta) {
        const choices = choicesAt(currentIndex)
        for (let at = choiceIndex + delta; at >= 0 && at < choices.length; at += delta)
            if (choices[at].enabled !== false) { choiceIndex = at; return }
    }
    function triggerChoice(index, choice) {
        const picked = choicesAt(index)[choice]
        if (!enabledAt(index) || !picked) return
        if (picked.enabled === false) { rejected(); return }
        pendingRun = { id: entries[index].id + ":" + picked.id, run: picked.run }
        close()
    }
    property Item restoreFocusItem: null
    property var pendingRun: null
    // Data-only view of the entries for tests and accessibility.
    readonly property var layout: entries.map(function(entry) {
        return entry.separator ? { separator: true }
            : { id: entry.id, text: entry.text, shortcut: entry.shortcut || "", enabled: entry.enabled !== false }
    })
    signal triggered(string id)
    // A click on a disabled row: the owner sounds the error.
    signal rejected()

    parent: Overlay.overlay
    // Above drawers and dialogs that may be declared later in the window.
    z: 1000
    // Not modal: the owner's outside catcher (`pressedOutside`) decides what a
    // press outside the menu does. It must not be declared inside this popup:
    // an overlay child owned by a popup makes Qt treat the closed menu as the
    // top popup and block every window shortcut.
    modal: false
    dim: false
    focus: true
    // Whole pixels everywhere so the current row's highlight sits exactly as
    // far from the left border as from the right one at every scale.
    padding: Math.round(4 * uiScale)
    closePolicy: Popup.CloseOnEscape
    // Outside the menu a left (or middle) press only closes it, acting on
    // nothing underneath. A right press closes it and falls through (returns
    // false), so the target under the pointer opens its own menu there.
    function pressedOutside(button) {
        close()
        return button !== Qt.RightButton
    }
    // The menu appears at once and closes at once, so actions and focus
    // restoration never wait on animation; its exit motion is a ghost (the
    // owner's ExitGhost) shrinking toward `origin`, the pointer or anchor
    // point it opened at.
    enter: null
    exit: null
    property point origin: Qt.point(0, 0)
    width: rowWidth + leftPadding + rightPadding
    readonly property real rowWidth: {
        let widest = 180 * uiScale
        for (const entry of entries) {
            if (entry.separator) continue
            // (Each key is a keycap: its padding, and the gap to the next.)
            const caps = entry.shortcut ? entry.shortcut.split(" ").length : 0
            widest = Math.max(widest, metrics.advanceWidth(entry.text) + metrics.advanceWidth(entry.shortcut || "") + (52 + 10 * caps) * uiScale)
        }
        if (header.length) widest = Math.max(widest, headerMetrics.advanceWidth(header.toUpperCase()) + header.length * 1.2 * uiScale + 24 * uiScale)
        return Math.ceil(widest)
    }
    FontMetrics { id: metrics; font.family: menu.theme.fontFamily; font.pixelSize: 13 * menu.uiScale }
    FontMetrics { id: headerMetrics; font.family: menu.theme.fontFamily; font.pixelSize: 10 * menu.uiScale }

    function enabledAt(index) {
        const entry = entries[index]
        return !!entry && !entry.separator && entry.enabled !== false
    }
    // Opens at a scene point, kept inside the window.
    // show, under a line saying what the menu acts on.
    property string pendingHeader: ""
    function showTitled(kind, items, sceneX, sceneY, title) { pendingHeader = title || ""; show(kind, items, sceneX, sceneY) }
    function show(kind, items, sceneX, sceneY) {
        target = kind
        header = pendingHeader
        pendingHeader = ""
        entries = items
        origin = Qt.point(sceneX, sceneY)
        restoreFocusItem = (menu.parent as Item)?.Window.activeFocusItem ?? null
        pendingRun = null
        currentIndex = -1
        for (let i = 0; i < entries.length; ++i) if (enabledAt(i)) { currentIndex = i; break }
        const area = parent as Item
        const full = entries.reduce(function(sum, entry) { return sum + rowHeight(entry) }, topPadding + bottomPadding + headerHeight)
        // Taller than the window: the menu scrolls inside it.
        const height = area ? Math.min(full, area.height) : full
        x = Math.round(Math.max(0, Math.min(sceneX, (area ? area.width : sceneX + width) - width)))
        y = Math.round(Math.max(0, Math.min(sceneY, (area ? area.height : sceneY + height) - height)))
        open()
        scroller.contentY = 0
        revealCurrent()
    }
    function rowHeight(entry) { return (entry && entry.separator ? 9 : 30) * uiScale }
    // Keeps the current row inside the visible part of a scrolling menu.
    function revealCurrent() {
        if (currentIndex < 0) return
        let top = 0
        for (let i = 0; i < currentIndex; ++i) top += rowHeight(entries[i])
        const bottom = top + rowHeight(entries[currentIndex])
        if (top < scroller.contentY) scroller.contentY = top
        else if (bottom > scroller.contentY + scroller.height) scroller.contentY = bottom - scroller.height
    }
    onCurrentIndexChanged: { const entry = entries[currentIndex]; if (entry && entry.choices) choiceIndex = entry.choice || 0; revealCurrent() }
    height: Math.min(implicitHeight, (parent as Item) ? (parent as Item).height : implicitHeight)
    function move(delta) {
        if (!entries.length) return
        let index = currentIndex
        for (let step = 0; step < entries.length; ++step) {
            index = (index + delta + entries.length) % entries.length
            if (enabledAt(index)) { currentIndex = index; return }
        }
    }
    function trigger(index) {
        if (!enabledAt(index)) return
        if (entries[index].choices) { triggerChoice(index, choiceIndex); return }
        pendingRun = entries[index]
        close()
    }
    function triggerId(id) {
        trigger(entries.findIndex(function(entry) { return entry.id === id }))
    }
    onClosed: {
        const entry = pendingRun
        pendingRun = null
        if (restoreFocusItem && restoreFocusItem.visible) restoreFocusItem.forceActiveFocus()
        restoreFocusItem = null
        if (entry) {
            triggered(entry.id)
            if (entry.run) entry.run()
        }
    }

    background: Rectangle {
        objectName: "contextMenuBackground"
        color: menu.theme.surface
        border.color: menu.theme.border
        border.width: 1
        radius: Math.min(menu.theme.cornerRadius || 0, width / 2, height / 2)
    }
    contentItem: Item {
        implicitWidth: scroller.implicitWidth
        implicitHeight: scroller.implicitHeight + menu.headerHeight
        Text {
            objectName: "contextMenuHeader"
            visible: menu.header.length > 0
            x: 10 * menu.uiScale
            width: parent.width - 2 * x
            height: menu.headerHeight
            verticalAlignment: Text.AlignVCenter
            text: menu.header
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: menu.theme.fontFamily
            font.pixelSize: 10 * menu.uiScale
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.2 * menu.uiScale
            color: menu.theme.muted
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    Flickable {
        id: scroller
        objectName: "contextMenuContent"
        focus: true
        clip: true
        y: menu.headerHeight
        width: parent.width
        height: parent.height - y
        implicitWidth: column.width
        implicitHeight: column.height
        contentWidth: column.width
        contentHeight: column.height
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        KineticScroll { animated: !!menu.theme.animations }
        ScrollBar.vertical: ScrollBar {
            id: menuBar
            objectName: "contextMenuScrollbar"
            // The app's overlay scrollbar: a thin thumb over the rows' right edge.
            implicitWidth: 18 * menu.uiScale
            policy: ScrollBar.AlwaysOn
            visible: size < 1
            hoverEnabled: true
            padding: 0
            contentItem: Item {
                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 4 * menu.uiScale
                    height: parent.height
                    width: menuBar.hovered || menuBar.pressed ? 10 * menu.uiScale : 4 * menu.uiScale
                    color: menu.theme.muted
                    radius: Math.min(menu.theme.cornerRadius || 0, width / 2, height / 2)
                    opacity: 0.6
                }
            }
            background: Item {}
        }
        Keys.onPressed: function(event) {
            const plain = (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier
            if (!plain && !(event.key === Qt.Key_F10 && event.modifiers === Qt.ShiftModifier)
                    && event.key !== Qt.Key_Backtab) { event.accepted = true; return }
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) menu.move(-1)
            else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) menu.move(1)
            else if (event.key === Qt.Key_Left && menu.choicesAt(menu.currentIndex).length) menu.moveChoice(-1)
            else if (event.key === Qt.Key_Right && menu.choicesAt(menu.currentIndex).length) menu.moveChoice(1)
            else if (event.key === Qt.Key_Home) { menu.currentIndex = -1; menu.move(1) }
            else if (event.key === Qt.Key_End) { menu.currentIndex = menu.entries.length; menu.move(-1) }
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) menu.trigger(menu.currentIndex)
            else if (event.key === Qt.Key_Escape || event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && event.modifiers & Qt.ShiftModifier)) menu.close()
            // Swallow everything else so reader shortcuts never act behind the menu.
            event.accepted = true
        }
        Column {
            id: column
            objectName: "contextMenuColumn"
            Repeater {
                model: menu.entries.length
                delegate: Item {
                    id: row
                    required property int index
                    readonly property var entry: menu.entries[index] || ({})
                    readonly property bool separator: !!entry.separator
                    readonly property bool active: menu.enabledAt(index)
                    objectName: separator ? "contextMenuDivider" + index : "contextMenuItem:" + entry.id
                    width: menu.rowWidth
                    height: separator ? 9 * menu.uiScale : 30 * menu.uiScale
                    Accessible.role: separator ? Accessible.Separator : Accessible.MenuItem
                    Accessible.name: separator ? "" : entry.text
                    Rectangle {
                        objectName: "contextMenuRule" + row.index
                        visible: row.separator
                        anchors.verticalCenter: parent.verticalCenter
                        x: 6 * menu.uiScale
                        width: parent.width - 12 * menu.uiScale
                        height: 1
                        color: menu.theme.border
                    }
                    Rectangle {
                        objectName: "contextMenuHighlight" + row.index
                        visible: !row.separator && row.active && menu.currentIndex === row.index
                        anchors.fill: parent
                        color: Qt.rgba(menu.theme.accent.r, menu.theme.accent.g, menu.theme.accent.b, 0.16)
                        radius: Math.min(menu.theme.cornerRadius || 0, width / 2, height / 2)
                    }
                    Text {
                        objectName: "contextMenuLabel:" + row.entry.id
                        visible: !row.separator && !row.entry.choices
                        anchors.left: parent.left; anchors.leftMargin: 10 * menu.uiScale
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.entry.text || ""
                        textFormat: Text.PlainText
                        font: metrics.font
                        color: row.active ? menu.theme.foreground : menu.theme.muted
                    }
                    Row {
                        id: shortcut
                        objectName: "contextMenuShortcut:" + row.entry.id
                        // (Tests read the keys as text, and the keycaps' ink.)
                        readonly property string text: row.entry.shortcut || ""
                        readonly property color color: menu.theme.foreground
                        visible: !row.separator && text.length > 0
                        anchors.right: parent.right; anchors.rightMargin: 10 * menu.uiScale
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Math.round(4 * menu.uiScale)
                        opacity: row.active ? 1 : 0.55
                        Repeater {
                            model: shortcut.text.length ? shortcut.text.split(" ") : []
                            delegate: Loader {
                                id: token
                                required property string modelData
                                y: Math.round((shortcut.height - height) / 2)
                                sourceComponent: modelData === "·" ? dot : cap
                                Component { id: cap; KeyCap { theme: menu.theme; pixelSize: 12 * menu.uiScale; key: token.modelData } }
                                Component { id: dot; Text { text: "·"; color: menu.theme.muted; font.family: menu.theme.fontFamily; font.pixelSize: 12 * menu.uiScale } }
                            }
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: !row.separator
                        hoverEnabled: true
                        cursorShape: row.active ? Qt.PointingHandCursor : Qt.ArrowCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        // Follow real pointer motion, not a cursor resting where the menu appears.
                        onPositionChanged: if (row.active) menu.currentIndex = row.index
                        onClicked: {
                            // (Beside a row's choices: the one the row starts on, as enter there.)
                            if (row.active && row.entry.choices) menu.choiceIndex = row.entry.choice || 0
                            if (row.active) menu.trigger(row.index)
                            else menu.rejected()
                        }
                    }
                    // The row's choices as swatches: a click picks one.
                    Row {
                        objectName: "contextMenuChoices:" + row.entry.id
                        visible: !!row.entry.choices
                        x: Math.round(5 * menu.uiScale)
                        height: parent.height
                        opacity: row.active ? 1 : 0.55
                        Repeater {
                            model: row.entry.choices ? row.entry.choices.length : 0
                            delegate: Item {
                                id: swatch
                                required property int index
                                readonly property var choice: row.entry.choices[index] || ({})
                                readonly property bool on: row.active && choice.enabled !== false
                                readonly property bool cursor: on && menu.currentIndex === row.index && menu.choiceIndex === index
                                objectName: "contextMenuChoice:" + row.entry.id + ":" + choice.id
                                width: Math.round(24 * menu.uiScale); height: row.height
                                Accessible.role: Accessible.Button
                                Accessible.name: choice.text || ""
                                Accessible.onPressAction: menu.triggerChoice(row.index, index)
                                // The cursor's box, as a focus outline.
                                Rectangle {
                                    objectName: "contextMenuChoiceCursor:" + swatch.choice.id
                                    anchors.centerIn: parent
                                    width: Math.round(22 * menu.uiScale); height: width
                                    visible: swatch.cursor
                                    color: "transparent"
                                    border.width: 1; border.color: menu.theme.accent
                                    radius: Math.min((menu.theme.cornerRadius || 0) / 2, width / 2)
                                }
                                // (The selection's own color wears a ring.)
                                Rectangle {
                                    anchors.centerIn: parent
                                    visible: !!swatch.choice.ink
                                    width: Math.round((swatch.choice.current ? 14 : 12) * menu.uiScale); height: width; radius: width / 2
                                    color: swatch.choice.ink || "transparent"
                                    opacity: swatch.on ? 1 : 0.4
                                    border.width: swatch.choice.current ? Math.max(1, Math.round(1.5 * menu.uiScale)) : 0
                                    border.color: menu.theme.foreground
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: !swatch.choice.ink
                                    text: swatch.choice.glyph || ""
                                    textFormat: Text.PlainText
                                    font.family: menu.theme.fontFamily; font.pixelSize: 12 * menu.uiScale
                                    color: swatch.on ? menu.theme.foreground : Qt.rgba(menu.theme.muted.r, menu.theme.muted.g, menu.theme.muted.b, 0.5)
                                }
                                MouseArea {
                                    id: swatchMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: swatch.on ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onPositionChanged: if (swatch.on) { menu.currentIndex = row.index; menu.choiceIndex = swatch.index }
                                    onClicked: menu.triggerChoice(row.index, swatch.index)
                                }
                                AppToolTip {
                                    theme: menu.theme; uiScale: menu.uiScale; z: menu.z + 1
                                    visible: swatchMouse.containsMouse && text.length > 0
                                    text: (swatch.choice.text || "") + (swatch.choice.key ? " · " + swatch.choice.key : "")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    }
}
