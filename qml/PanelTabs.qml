import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// One row of quiet tabs, shared by every tabbed panel (the Margin's panels,
// the palette's Passage/Search/Command modes, Settings' sections) so they size, space, and mark
// the selected and focused tab the same way: accent label over an accent
// underline when selected, an accent outline only for keyboard focus. (The
// tint is left to the row a list's cursor is on.)
RowLayout {
    id: root
    required property var labels        // tab titles
    required property var theme         // desktop palette (foreground, accent, …)
    property int currentIndex: -1
    property real uiScale: 1
    // Per-tab objectNames (tests); defaults to namePrefix + index.
    property string namePrefix: "tab"
    property var names: []
    // Per-tab key letters, shown dim before the label ("M Marks": the letter
    // that opens the panel with shift); none where empty.
    property var keys: []
    // The letters show only where every tab still fits with them at a
    // readable size (a narrow Margin keeps the whole names instead).
    readonly property bool keysShown: {
        const count = labels.length
        if (!count || !Array.from(keys).some(function(key) { return !!key })) return false
        tabMetrics.font
        const text = Array.from(labels).reduce(function(sum, label, index) { return sum + tabMetrics.advanceWidth(keys[index] ? keys[index] + " " + label : label) }, 0)
        return 14 * uiScale * (width - spacing * (count - 1) - (16 * uiScale + 2) * count) / Math.max(1, text) >= 12 * uiScale
    }
    function shown(index) { return keysShown && keys[index] ? keys[index] + " " + labels[index] : labels[index] }
    // Per-tab tooltips (a tab's key); none where empty.
    property var tips: []
    // Per-tab enabled flags; missing entries are enabled.
    property var enabledTabs: []
    // Tabs take keyboard focus (Return activates) unless the panel drives them by keys.
    property bool focusable: true
    // Equal-width cells instead of natural label widths.
    property bool uniform: false
    signal activated(int index)

    spacing: 4 * uiScale
    uniformCellSizes: uniform
    // One row takes priority over unbounded text scaling: natural label
    // widths, with the same bounded font for all tabs.
    // Smaller still (never under 10) where the labels would not all fit the
    // row at that size (five panels in the Margin's narrow sheet); each tab
    // then asks for its label's width at the size shown, so none is cut short.
    FontMetrics { id: tabMetrics; font.family: root.theme.fontFamily; font.pixelSize: 14 * root.uiScale }
    readonly property real fitSize: {
        const count = labels.length
        if (!count) return 14 * uiScale
        tabMetrics.font // (A function call alone would not follow the font.)
        const text = Array.from(labels).reduce(function(sum, label, index) { return sum + tabMetrics.advanceWidth(root.shown(index)) }, 0)
        // (A whole size: a font's letters are no narrower at a fraction less.)
        // (16: a tab's side padding, as the Basic style's Button has it.)
        return Math.floor(14 * uiScale * (width - spacing * (count - 1) - (16 * uiScale + 2) * count) / Math.max(1, text))
    }
    FontMetrics { id: shownMetrics; font.family: root.theme.fontFamily; font.pixelSize: root.labelSize }
    function shownWidth(label) { shownMetrics.font; return Math.ceil(shownMetrics.advanceWidth(label)) + 2 }
    readonly property real labelSize: Math.max(10, Math.min(Math.max(12, Math.min(14 * uiScale, width / (7 * Math.max(1, labels.length) + 1))), fitSize))

    Repeater {
        model: root.labels
        delegate: Button {
            id: tab
            required property string modelData
            required property int index
            readonly property bool emphasized: root.currentIndex === index // selected
            objectName: root.names[index] || root.namePrefix + index
            text: modelData
            enabled: root.enabledTabs[index] !== false
            checkable: false
            focusPolicy: root.focusable ? Qt.StrongFocus : Qt.NoFocus
            hoverEnabled: true
            implicitHeight: 32 * root.uiScale
            // Measured at the largest label size so the row's implicit width
            // never depends on its own width (no layout feedback loop).
            implicitWidth: Math.max(implicitHeight, natural.advanceWidth + 2 * padding)
            TextMetrics { id: natural; text: root.shown(tab.index); font.family: root.theme.fontFamily; font.pixelSize: 14 * root.uiScale }
            padding: 6 * root.uiScale
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: root.uniform ? 1 : Math.min(implicitWidth, root.shownWidth(root.shown(tab.index)) + leftPadding + rightPadding)
            font.family: root.theme.fontFamily
            font.pixelSize: root.labelSize
            contentItem: Text {
                id: label
                text: root.keysShown && root.keys[tab.index] ? '<font color="' + root.theme.muted + '">' + root.keys[tab.index] + "</font> " + tab.text : tab.text
                textFormat: root.keysShown && root.keys[tab.index] ? Text.StyledText : Text.PlainText
                font: tab.font
                color: !tab.enabled ? Qt.rgba(root.theme.muted.r, root.theme.muted.g, root.theme.muted.b, 0.55)
                    : tab.emphasized ? root.theme.accent : root.theme.foreground
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
            }
            background: Rectangle {
                radius: Math.min(root.theme.cornerRadius, width / 2, height / 2)
                color: tab.down ? Qt.rgba(root.theme.accent.r, root.theme.accent.g, root.theme.accent.b, 0.16)
                    : tab.hovered ? Qt.rgba(root.theme.foreground.r, root.theme.foreground.g, root.theme.foreground.b, 0.06) : "transparent"
                border.width: tab.activeFocus ? 1 : 0
                border.color: root.theme.accent
                Rectangle {
                    objectName: tab.objectName + "Underline"
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: Math.max(2, Math.round(2 * root.uiScale))
                    color: tab.emphasized ? root.theme.accent : "transparent"
                }
            }
            onClicked: root.activated(index)
            // A focused tab owns enter and space (never a window shortcut).
            Keys.onShortcutOverride: function(event) { if ((event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier && [Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter].includes(event.key)) event.accepted = true }
            Keys.onReturnPressed: clicked()
            Keys.onEnterPressed: clicked()
            AppToolTip { theme: root.theme; uiScale: root.uiScale; visible: tab.hovered && text.length > 0; text: root.tips[tab.index] || "" }
            Accessible.role: Accessible.PageTab
            Accessible.name: text
        }
    }
}
