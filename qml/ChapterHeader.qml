pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "TypeScale.js" as TypeScale

// A chapter's header, centered over its text: the book's name, the version's
// own description of the book where it has one ("The Gospel According to
// St. John"), and the chapter. In the whole book, a chapter after the first
// has only its chapter: the book is named once, where it begins. With
// versions read beside (columns), each column's names its version above.
Item {
    id: header
    // The reader window (Main) and the live theme.
    required property var controller
    required property var theme
    required property int book
    required property int chapterNumber
    // The chapter as a reference ("John 3"; a one-chapter book's is its name).
    required property string title
    // A link (the chapter read's): the name takes the accent under the
    // pointer, and a click is `activated`.
    property bool link: false
    property string tip: ""
    signal activated()

    // The version's abbreviation, over the header (columns); a link where a
    // click is `versionActivated`, with a scene point under it for a menu.
    property string version: ""
    property bool versionLink: false
    property string versionTip: ""
    signal versionActivated(real sceneX, real sceneY)
    // The book as the version shown names it (the one read's, unless given).
    property var entry: controller.bookEntry(book)
    readonly property string name: entry ? entry.name : title
    readonly property string description: entry ? entry.title || "" : ""
    readonly property bool begins: !!entry && Array.from(entry.chapterNumbers)[0] === chapterNumber
    readonly property bool showsBook: !controller.bookWindow || begins || !entry
    readonly property bool showsChapter: title !== name
    readonly property real bodySize: controller.readerBodySize
    implicitHeight: block.height

    Column {
        id: block
        // Over the text, which starts at the gutter (and ends as the flowing layouts' does).
        x: header.controller.verseGutter
        width: header.width - x - 9
        bottomPadding: TypeScale.size(header.bodySize, TypeScale.titleBelow)
        Label {
            id: versionLabel
            objectName: header.objectName + "Version"
            visible: header.version.length > 0
            text: header.version
            textFormat: Text.PlainText
            color: versionMouse.containsMouse ? header.theme.accent : header.theme.muted
            readonly property real size: TypeScale.size(header.bodySize, TypeScale.chapterLabel)
            font.pixelSize: size
            font.weight: Font.DemiBold
            font.letterSpacing: 0.16 * size
            leftPadding: 0.16 * size
            bottomPadding: TypeScale.size(header.bodySize, TypeScale.descriptionAbove)
            width: block.width
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            MouseArea {
                id: versionMouse
                objectName: header.objectName + "VersionMouse"
                visible: header.versionLink
                x: (parent.width - width) / 2
                width: Math.min(parent.width, parent.contentWidth + 16 * header.controller.scale)
                height: parent.height
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: { const at = mapToItem(null, 0, height); header.versionActivated(at.x, at.y) }
            }
        }
        Label {
            id: nameLabel
            objectName: header.objectName + "Name"
            visible: header.showsBook
            text: header.name
            textFormat: Text.PlainText
            color: mouse.containsMouse ? header.theme.accent : header.theme.foreground
            font.pixelSize: TypeScale.size(header.bodySize, TypeScale.title)
            font.letterSpacing: -0.9 * header.controller.fontScale
            width: block.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
        }
        Label {
            id: descriptionLabel
            objectName: header.objectName + "Description"
            visible: header.showsBook && text.length > 0
            text: header.description
            textFormat: Text.PlainText
            color: header.theme.muted
            font.pixelSize: TypeScale.size(header.bodySize, TypeScale.description)
            font.italic: true
            topPadding: TypeScale.size(header.bodySize, TypeScale.descriptionAbove)
            width: block.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
        }
        Label {
            id: chapterLabel
            objectName: header.objectName + "Chapter"
            visible: header.showsChapter
            // A psalm is no chapter.
            text: (header.entry && header.entry.code === "PSA" ? "Psalm " : "Chapter ") + header.chapterNumber
            color: header.theme.accent
            readonly property real size: TypeScale.size(header.bodySize, TypeScale.chapterLabel)
            font.pixelSize: size
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 0.16 * size
            // The spacing after the last letter, evened out: it stays centered.
            leftPadding: 0.16 * size
            topPadding: header.showsBook ? TypeScale.size(header.bodySize, TypeScale.chapterLabelAbove) : 0
            width: block.width
            horizontalAlignment: Text.AlignHCenter
        }
    }
    // Over what the header shows, not the room beside it.
    MouseArea {
        id: mouse
        objectName: header.objectName + "Mouse"
        visible: header.link
        readonly property real span: Math.min(block.width, Math.max(nameLabel.visible ? nameLabel.contentWidth : 0,
            descriptionLabel.visible ? descriptionLabel.contentWidth : 0, chapterLabel.visible ? chapterLabel.contentWidth : 0))
        x: block.x + (block.width - span) / 2
        y: versionLabel.visible ? versionLabel.height : 0
        width: span
        height: block.height - block.bottomPadding - y
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: header.activated()
    }
    AppToolTip {
        theme: header.theme
        uiScale: header.controller.scale
        visible: mouse.containsMouse && header.tip.length > 0
        text: header.tip
    }
    AppToolTip {
        theme: header.theme
        uiScale: header.controller.scale
        visible: versionMouse.containsMouse && header.versionTip.length > 0
        text: header.versionTip
    }
}
