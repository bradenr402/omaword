#pragma once

#include <QColor>
#include <QObject>
#include <QPointer>
#include <QQuickTextDocument>
#include <QTimer>
#include <QVariantList>

class QTextCursor;
class QTextDocument;

// A Markdown TextEdit's preview layout (TextEdit.MarkdownText). Qt indents
// block quotes 40 px on both sides and draws nothing else, indents lists
// 40 px a level, and puts no space between paragraphs. This narrows quotes
// to `indent` per level on the left only, lists to `listIndent` a level
// (further where a list's widest marker, "10.", needs the room: Qt draws
// markers right-aligned a space before the text, and one past the left edge
// is cut off), puts `gap` (QuoteBars: a line of the text) above each paragraph, list, quote, heading, and code
// block (not between a paragraph's lines, a list's items, or a code block's
// lines), gives a heading's size and weight to all of it (Qt's import leaves
// them off its links, emphasis, and code), draws an image glyph at each mark
// (U+2063) previewMarkdown leaves where it made an image a link, and reports where each quote level's bar goes ({x, y, height,
// level} in document coordinates) for QuoteBars.qml. Qt keeps no trace of
// where a quote starts or which blocks a line break split, so the text
// (Main.previewMarkdown) marks them with zero-width spaces (U+200B): one
// opening a quote's first block, one closing a block whose paragraph goes
// on in the next. They are read into each block's user state and removed.
// Links take `linkColor` (the theme's), not the palette's Qt gives them, and
// inline code stands on `codeFill` (Qt's import only sets it in the system's
// fixed-width face, which is no different where the text is in one). A code
// block stands apart from what is around it, another code block too (the
// text marks each one's first line with a zero-width space: Qt keeps no
// trace of where one ends and the next begins), set in by `codePad`, and
// `codeBlocks` reports where each lies ({x, y, width, height}) for the fill
// QuoteBars draws behind it. A quote or code in a list item stands under the
// item's words, a rule is drawn in `ruleColor`, and a footnote's label,
// which the text sets between invisible marks (U+2064), is raised.
class MarkdownQuotes : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QQuickTextDocument *document READ document WRITE setDocument NOTIFY documentChanged)
    Q_PROPERTY(qreal indent READ indent WRITE setIndent NOTIFY indentChanged)
    Q_PROPERTY(qreal listIndent READ listIndent WRITE setListIndent NOTIFY listIndentChanged)
    Q_PROPERTY(qreal gap READ gap WRITE setGap NOTIFY gapChanged)
    Q_PROPERTY(QColor linkColor READ linkColor WRITE setLinkColor NOTIFY linkColorChanged)
    Q_PROPERTY(QColor codeFill READ codeFill WRITE setCodeFill NOTIFY codeFillChanged)
    Q_PROPERTY(QColor ruleColor READ ruleColor WRITE setRuleColor NOTIFY ruleColorChanged)
    Q_PROPERTY(qreal codePad READ codePad WRITE setCodePad NOTIFY codePadChanged)
    Q_PROPERTY(QVariantList codeBlocks READ codeBlocks NOTIFY codeBlocksChanged)
    Q_PROPERTY(QVariantList bars READ bars NOTIFY barsChanged)
public:
    explicit MarkdownQuotes(QObject *parent = nullptr);
    QQuickTextDocument *document() const { return m_target; }
    void setDocument(QQuickTextDocument *target);
    qreal indent() const { return m_indent; }
    void setIndent(qreal indent);
    qreal listIndent() const { return m_listIndent; }
    void setListIndent(qreal indent);
    qreal gap() const { return m_gap; }
    void setGap(qreal gap);
    QColor linkColor() const { return m_linkColor; }
    void setLinkColor(const QColor &color);
    QColor codeFill() const { return m_codeFill; }
    void setCodeFill(const QColor &color);
    QColor ruleColor() const { return m_ruleColor; }
    void setRuleColor(const QColor &color);
    qreal codePad() const { return m_codePad; }
    void setCodePad(qreal pad);
    QVariantList codeBlocks() const { return m_codeBlocks; }
    QVariantList bars() const { return m_bars; }
signals:
    void documentChanged();
    void indentChanged();
    void listIndentChanged();
    void gapChanged();
    void linkColorChanged();
    void codeFillChanged();
    void ruleColorChanged();
    void codePadChanged();
    void codeBlocksChanged();
    void barsChanged();
private:
    void narrow();
    void colorLinks(QTextCursor &cursor);
    void fillCode(QTextCursor &cursor);
    void measure();
    // The room a list's markers take before its text: the widest one and a space.
    static qreal markerRoom(const class QTextList *list);
    QPointer<QQuickTextDocument> m_target;
    QPointer<QTextDocument> m_document;
    qreal m_indent = 14;
    qreal m_listIndent = 24;
    qreal m_gap = 9;
    QColor m_linkColor;
    QColor m_codeFill;
    QColor m_ruleColor;
    qreal m_codePad = 8;
    QVariantList m_codeBlocks;
    bool m_narrowing = false;
    QVariantList m_bars;
    // Coalesces layout changes into one measurement per event loop pass.
    QTimer m_measure;
    QTimer m_narrow;
};
