import QtQuick

// A list row's "⋯": the row's menu (its right-click's) for a click, on the
// row under the pointer and on the current one. It keeps its place while
// hidden, so a row's text never moves, and never takes the keyboard (the
// menu key opens the same menu).
QuietButton {
    id: more
    // Its row is under the pointer, or the list's current one.
    property bool shown: false
    // Where the menu opens: under the button, in the scene.
    signal menuRequested(real sceneX, real sceneY)
    glyph: "more"
    compact: true
    padding: 0
    implicitHeight: 22 * controller.scale
    implicitWidth: 28 * controller.scale
    focusPolicy: Qt.NoFocus
    opacity: shown || hovered ? 1 : 0
    enabled: shown || hovered
    tip: "More actions"
    Accessible.name: "More actions"
    onClicked: { const at = mapToItem(null, 0, height); menuRequested(at.x, at.y) }
}
