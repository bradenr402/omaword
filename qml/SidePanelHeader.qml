import QtQuick
import QtQuick.Layouts
import "KeyNotation.js" as KeyNotation

// A side panel's header, the same in every panel of the Margin: the Margin's
// panels as tabs (this panel's selected, a click turning the Margin to
// another) with the close button, then a quiet line saying what the panel
// holds beside the panel's own buttons (the header's children).
ColumnLayout {
    id: header
    // The reader window (Main) it belongs to, and the live theme.
    required property var controller
    required property var theme
    // This panel's tab.
    property string title: ""
    property string subtitle: ""
    // Tests address the parts by name (titleName is this panel's tab).
    property string titleName: ""
    property string subtitleName: ""
    property string closeName: ""
    // The close button's tooltip.
    property string closeTip: ""
    default property alias actions: buttons.data
    // A control the quiet line begins with, before the subtitle (Commentary's
    // choice of commentary), while `leadShown`.
    property alias lead: leadSlot.data
    property bool leadShown: false
    signal closeRequested()
    // The Margin's panels, as the footer's buttons order them: the action
    // that opens each, and its tab.
    readonly property var panels: [["notes", "Notes"], ["annotations", "Marks"], ["related", "See also"], ["commentary", "Commentary"], ["desk", "Desk"]]
    spacing: 6 * controller.scale
    RowLayout {
        Layout.fillWidth: true
        spacing: 8 * header.controller.scale
        PanelTabs {
            objectName: header.objectName.length ? header.objectName + "Tabs" : ""
            Layout.fillWidth: true
            theme: header.theme
            uiScale: header.controller.controlScale
            labels: header.panels.map(function(panel) { return panel[1] })
            names: header.panels.map(function(panel) {
                return panel[1] === header.title ? header.titleName : header.objectName + "Tab:" + panel[0]
            })
            // The letter that opens a panel with shift, where it has one.
            keys: header.panels.map(function(panel) {
                // (Notes has two keys: w, and with shift, the panel's.)
                const key = /^shift ([A-Z])$/.exec(header.controller.keyText(panel[0] === "notes" ? "notesPanel" : panel[0]).split(KeyNotation.separator)[0])
                return key ? key[1] : ""
            })
            tips: header.panels.map(function(panel) { return panel[1] + " · " + header.controller.keyText(panel[0]) })
            currentIndex: header.panels.findIndex(function(panel) { return panel[1] === header.title })
            // Each has its key; a click never takes the keyboard from the panel.
            focusable: false
            onActivated: function(index) { header.controller.openMarginPanel(header.panels[index][0]) }
        }
        // Clicks beside a docked panel reach the text, so it closes here by mouse:
        // a chevron into the right edge, where the panel goes.
        QuietButton {
            objectName: header.closeName
            controller: header.controller
            theme: header.theme
            glyph: "close"
            compact: true
            keys: KeyNotation.format("Escape")
            tip: header.closeTip
            Accessible.name: "Close " + header.title
            onClicked: header.closeRequested()
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 8 * header.controller.scale
        RowLayout { id: leadSlot; visible: header.leadShown; spacing: 0 }
        Text {
            objectName: header.subtitleName
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: header.subtitle
            textFormat: Text.PlainText
            color: header.theme.muted
            font.family: header.theme.fontFamily
            font.pixelSize: 13 * header.controller.scale
            elide: Text.ElideRight
            maximumLineCount: 1
        }
        RowLayout {
            id: buttons
            spacing: 4 * header.controller.scale
        }
    }
}
