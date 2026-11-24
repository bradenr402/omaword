#pragma once

#include <QColor>
#include <QPointer>
#include <QQuickTextDocument>
#include <QSyntaxHighlighter>
#include <QTextCharFormat>
#include <QTimer>
#include <QVariantList>

// Write mode's ink for a note or the Desk: the Markdown as typed, every
// character in its place and at the text's size, with what it means shown in
// color, weight, and slant. The marks themselves (#, **, >, `, a link's
// brackets) recede into `quiet`, and a link's address further, into `faint`;
// a heading and strong text are
// bold, emphasis slants, struck text is struck; code stands on `codeFill`; a
// quote slants in `soft`; a list's markers, links, and the passages the note
// links to (`links`: {start, length} in the document, BibleBackend's
// passageLinks) take `accent`. A fenced block is code from its opening fence
// to its closing one, which each block's state carries to the next.
class MarkdownHighlighter : public QSyntaxHighlighter
{
    Q_OBJECT
    Q_PROPERTY(QQuickTextDocument *textDocument READ textDocument WRITE setTextDocument NOTIFY textDocumentChanged)
    Q_PROPERTY(QColor quiet READ quiet WRITE setQuiet NOTIFY inkChanged)
    Q_PROPERTY(QColor faint READ faint WRITE setFaint NOTIFY inkChanged)
    Q_PROPERTY(QColor soft READ soft WRITE setSoft NOTIFY inkChanged)
    Q_PROPERTY(QColor accent READ accent WRITE setAccent NOTIFY inkChanged)
    Q_PROPERTY(QColor codeFill READ codeFill WRITE setCodeFill NOTIFY inkChanged)
    Q_PROPERTY(QVariantList links READ links WRITE setLinks NOTIFY linksChanged)
public:
    explicit MarkdownHighlighter(QObject *parent = nullptr);
    QQuickTextDocument *textDocument() const { return m_target; }
    void setTextDocument(QQuickTextDocument *target);
    QColor quiet() const { return m_quiet; }
    void setQuiet(const QColor &color) { setInk(m_quiet, color); }
    QColor faint() const { return m_faint; }
    void setFaint(const QColor &color) { setInk(m_faint, color); }
    QColor soft() const { return m_soft; }
    void setSoft(const QColor &color) { setInk(m_soft, color); }
    QColor accent() const { return m_accent; }
    void setAccent(const QColor &color) { setInk(m_accent, color); }
    QColor codeFill() const { return m_codeFill; }
    void setCodeFill(const QColor &color) { setInk(m_codeFill, color); }
    QVariantList links() const { return m_links; }
    void setLinks(const QVariantList &links);
    // The document's Markdown written as Prettier writes it (MarkdownTidy),
    // as one step to undo: where the caret at `caret` stands afterwards, or
    // -1 where nothing changed.
    Q_INVOKABLE int tidy(int caret);
    // Where the caret stood before tidy, while undoing would undo it (else -1):
    // Qt's undo leaves the caret at the change's start, the page's top.
    Q_INVOKABLE int caretBeforeTidy() const;
signals:
    void textDocumentChanged();
    void inkChanged();
    void linksChanged();
protected:
    void highlightBlock(const QString &text) override;
private:
    void setInk(QColor &ink, const QColor &color);
    void mix(int start, int length, const QTextCharFormat &format);
    // A line's inline marks, from `from` on: `mask` is the line with what is
    // already read blanked, so no later rule reads it again.
    void inlineMarks(QString &mask, int from, QList<bool> &code);
    QPointer<QQuickTextDocument> m_target;
    QColor m_quiet, m_faint, m_soft, m_accent, m_codeFill;
    QVariantList m_links;
    // A new ink or new links repaint the text on the next pass of the event
    // loop, once: painting it tells the editor its text changed, which read
    // inside the binding that set them is a binding loop.
    QTimer m_repaint;
    int m_tidyRevision = -1, m_tidyCaret = -1;
    QTextCharFormat m_markup, m_address, m_strong, m_emphasis, m_struck, m_code, m_link, m_quote, m_bullet;
};
