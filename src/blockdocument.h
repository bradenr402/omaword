#pragma once

#include <QColor>
#include <QHash>
#include <QObject>
#include <QPointer>
#include <QQuickTextDocument>
#include <QTextBlockFormat>
#include <QTextCharFormat>
#include <QTextCursor>
#include <QVariantList>
#include <QClipboard>
#include <optional>
#include "searchdocument.h"

// All offsets refer to the actual TextEdit QTextDocument, in UTF-16 units.
// Decoration cells occupy real layout positions; selectionText removes only
// those recorded positions, preserving the original Unicode content.
class BlockDocument : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList spans READ spans NOTIFY spansChanged)
public:
    // noteMarks false (margin notes shown) builds without note cells, so the
    // reflow happens once per toggle and no blank cells remain in the text.
    explicit BlockDocument(QObject *parent = nullptr);
    QVariantList spans() const { return m_spans; }
    // spacing (pixels, from the reader's type scale): headingAbove,
    // headingBelow, headingSize, and poetryIndent (Paragraph layout's poetry
    // lines); and the theme's inks for what steps back: headingInk, numberInk.
    Q_INVOKABLE void build(QQuickTextDocument *target, const QVariantList &verses,
                          bool numbers, bool headings, double lineHeight,
                          const QString &mode = QStringLiteral("block"),
                          bool annotationsVisible = false, double decorationSize = 0,
                          bool noteMarks = true, const QVariantMap &spacing = {});
    // The same build a few verses at a time (a view made ahead): beginBuild
    // clears the document; each buildMore adds verses for about `budgetMs`
    // (all, when negative), as one edit, so only they are laid out, and says
    // whether the build is done (spans and geometry then change).
    Q_INVOKABLE bool beginBuild(QQuickTextDocument *target, const QVariantList &verses,
                                bool numbers, bool headings, double lineHeight,
                                const QString &mode = QStringLiteral("block"),
                                bool annotationsVisible = false, double decorationSize = 0,
                                bool noteMarks = true, const QVariantMap &spacing = {});
    Q_INVOKABLE bool buildMore(int budgetMs);
    // Plain clipboard text for actual TextEdit selection offsets (either order).
    // start/end include decorations; textStart/textEnd delimit original verse text.
    Q_INVOKABLE QString selectionText(int start, int end) const;
    // Track the native TextEdit selection for clipboard and PRIMARY filtering.
    Q_INVOKABLE void trackSelection(int start, int end);
    Q_INVOKABLE void copySelection(int start, int end, bool primary = false) const;
    // Paint bounds plus reserved cellWidth/cellHeight and canonical scope.
    // textTop/textBottom are document ink coordinates; bracketTop is relative
    // to y, bracketHeight excludes proportional line leading. paintWidth excludes
    // the reserved textGap; bracketX is its logical origin, mirrored when rtl.
    Q_INVOKABLE QVariantList inlineDecorations() const;
    Q_INVOKABLE int verseAt(int position) const;
    Q_INVOKABLE int verseAtPoint(double x, double y) const;
    Q_INVOKABLE int positionFor(int verse) const;
    Q_INVOKABLE QVariantList rectangles(int start, int end) const;
    // The number of `verse` in `ink` (the cursor verse's, in the accent; in
    // Focus mode the only one seen), every other in its built ink. An
    // invalid ink marks none.
    Q_INVOKABLE void markNumber(int verse, const QColor &ink);
    Q_INVOKABLE QVariantList searchRectangles(const QVariantList &segments) const;
    Q_INVOKABLE QRectF searchRect(const QVariantMap &segment) const;
    // Character selection over source text: a verse's source [start, start +
    // length) → [documentStart, documentEnd] (empty when unmapped); and a
    // document position → {verse, offset} (forward: the first source unit at or
    // after it; else the exclusive end of the units before it), {} when none.
    Q_INVOKABLE QVariantList documentRange(int verse, int start, int length) const;
    Q_INVOKABLE QVariantMap sourceAt(int position, bool forward) const;
    // One entry per logical annotation intersecting this chapter. Geometry is
    // in document coordinates, including reserved inline decoration cells.
    // Membership comes from per-verse noteRanges/tagRanges in source order.
    // The remaining arguments retain the reader call signature, not ordering data.
    Q_INVOKABLE QVariantList annotations(const QVariantList &verses, const QVariantList &collection,
                                         int book, int chapter) const;
signals:
    void spansChanged();
    void geometryChanged();
private:
    void filterClipboard(QClipboard::Mode mode);
    // A build under way: its verses and options, and how far it has come.
    struct Build {
        QVariantList verses;
        int next = 0;
        bool numbers = false, headings = false, annotationsVisible = false, noteMarks = true;
        bool poetry = false, dense = false;
        // The verse built last ended on a poem line.
        bool poemEnd = false;
        QString mode;
        QVariantMap spacing;
        double indentUnit = 0, em = 0, cellHeight = 0;
        QTextBlockFormat paragraph;
        QTextCharFormat separator, joiner;
        QMap<QString, QPair<int, int>> extents;
        // The ranges that go on past the last verse shown (no closing cell).
        QHash<QString, bool> openEnded;
        QTextCursor cursor;
    };
    std::optional<Build> m_build;
    void buildVerse(int verseIndex);
    QString m_cellName;
    int m_selectionStart = 0;
    int m_selectionEnd = 0;
    bool m_filteringClipboard = false;
    bool m_building = false;
    bool m_recoloring = false;
    int m_markedNumber = 0;
    QColor m_numberInk;
    QPointer<QTextDocument> m_document;
    QVariantList m_spans;
    QVariantList m_decorations;
    QList<QPair<int, int>> m_decorationSegments;
    QHash<int, SourcePositionMap> m_sourceMaps;
};
