#include "blockdocument.h"
#include "brand.h"

#include <QAbstractTextDocumentLayout>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QQmlEngine>
#include <QQuickItem>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextFragment>
#include <QTextLayout>
#include <QTextImageFormat>
#include <QImage>
#include <QFontMetricsF>
#include <QSet>
#include <QGuiApplication>
#include <QMimeData>
#include <QScopedValueRollback>
#include <QTextDocumentFragment>
#include <QUuid>
#include <algorithm>

static void registerBlockDocument()
{
    static const auto module = (Brand::name() + QStringLiteral(".Reader")).toUtf8();
    qmlRegisterType<BlockDocument>(module.constData(), 1, 0, "BlockDocument");
}
Q_COREAPP_STARTUP_FUNCTION(registerBlockDocument)

BlockDocument::BlockDocument(QObject *parent)
    : QObject(parent), m_cellName("omaword:inline-cell/" + QUuid::createUuid().toString(QUuid::WithoutBraces))
{
    connect(QGuiApplication::clipboard(), &QClipboard::changed, this, &BlockDocument::filterClipboard);
}

void BlockDocument::trackSelection(int start, int end)
{
    if (m_building) return;
    if (m_selectionStart == qMin(start, end) && m_selectionEnd == qMax(start, end)) return;
    m_selectionStart = qMin(start, end);
    m_selectionEnd = qMax(start, end);
    // Keyboard selections also publish PRIMARY on platforms supporting it.
    // Native publication can occur before or after TextEdit's selection signals;
    // the changed handler handles a subsequent native write as well.
    if (start != end && QGuiApplication::clipboard()->supportsSelection()) copySelection(start, end, true);
}

void BlockDocument::copySelection(int start, int end, bool primary) const
{
    if (!m_document || start == end) return;
    auto clipboard = QGuiApplication::clipboard();
    if (primary && !clipboard->supportsSelection()) return;
    clipboard->setText(selectionText(start, end), primary ? QClipboard::Selection : QClipboard::Clipboard);
}

void BlockDocument::filterClipboard(QClipboard::Mode mode)
{
    if (m_filteringClipboard || m_building || !m_document || m_selectionStart == m_selectionEnd
        || m_selectionEnd >= m_document->characterCount() || mode == QClipboard::FindBuffer) return;
    bool decorated = false;
    for (const auto &segment : m_decorationSegments)
        if (segment.first < m_selectionEnd && segment.second > m_selectionStart) { decorated = true; break; }
    if (!decorated) return;
    auto clipboard = QGuiApplication::clipboard();
    const auto mime = clipboard->mimeData(mode);
    if (!mime || !mime->hasText()) return;
    QTextCursor cursor(m_document);
    cursor.setPosition(m_selectionStart);
    cursor.setPosition(m_selectionEnd, QTextCursor::KeepAnchor);
    // Restrict interception to this reader's exact native serialization. The
    // resource is unique per reader; plain-only exports must match its raw text.
    if (mime->text() != cursor.selection().toPlainText()) return;
    if (mime->hasHtml() && !mime->html().contains(m_cellName)
        && mime->html() != cursor.selection().toHtml()) return;
    const QString filtered = selectionText(m_selectionStart, m_selectionEnd);
    QScopedValueRollback<bool> guard(m_filteringClipboard, true);
    clipboard->setText(filtered, mode); // Also removes the image-bearing HTML MIME.
}

void BlockDocument::build(QQuickTextDocument *target, const QVariantList &verses,
                          bool numbers, bool headings, double lineHeight, const QString &mode,
                          bool annotationsVisible, double decorationSize, bool noteMarks,
                          const QVariantMap &spacing)
{
    // One edit: the document (and the TextEdit showing it) lays out once,
    // not after every insertion.
    if (beginBuild(target, verses, numbers, headings, lineHeight, mode, annotationsVisible, decorationSize, noteMarks, spacing))
        buildMore(-1);
}

bool BlockDocument::beginBuild(QQuickTextDocument *target, const QVariantList &verses,
                               bool numbers, bool headings, double lineHeight, const QString &mode,
                               bool annotationsVisible, double decorationSize, bool noteMarks,
                               const QVariantMap &spacing)
{
    m_build.reset();
    if (!target || !target->textDocument()) return false;
    QScopedValueRollback<bool> building(m_building, true);
    if (m_document != target->textDocument()) {
        if (m_document) {
            disconnect(m_document, nullptr, this, nullptr);
            disconnect(m_document->documentLayout(), nullptr, this, nullptr);
        }
        m_document = target->textDocument();
        // (A number's ink alone changing moves nothing: markNumber.)
        connect(m_document, &QTextDocument::contentsChanged, this, [this] { if (!m_recoloring) emit geometryChanged(); });
        connect(m_document->documentLayout(), &QAbstractTextDocumentLayout::documentSizeChanged,
                this, &BlockDocument::geometryChanged);
        // TextEdit also requests geometry on font/width changes, including
        // reflows that keep the same size. Do not use layout::update here: it
        // fires for caret/selection repaints as well as actual layout changes.
        // A chapter is long: its TextEdit (the document's parent) makes the
        // nodes of the lines its viewport (the reader) shows, as a TextEdit
        // given long text as a whole does, rather than every line's.
        if (auto edit = qobject_cast<QQuickItem *>(target->parent()))
            edit->setFlag(QQuickItem::ItemObservesViewport);
    }
    m_selectionStart = m_selectionEnd = 0;
    m_document->clear();
    m_document->setDocumentMargin(0);
    SearchGeometry::forceLeftToRight(m_document);
    m_spans.clear();
    m_markedNumber = 0;
    m_numberInk = spacing.value("numberInk").value<QColor>();
    m_decorations.clear();
    m_decorationSegments.clear();
    m_sourceMaps.clear();
    // Qt Quick lays out image objects with their explicit dimensions. Painting
    // is done by the reader over these transparent cells, never over verse text.
    QImage cell(1, 1, QImage::Format_ARGB32_Premultiplied);
    cell.fill(Qt::transparent);
    m_document->addResource(QTextDocument::ImageResource, QUrl(m_cellName), cell);
    Build b;
    b.verses = verses; b.numbers = numbers; b.headings = headings; b.mode = mode;
    b.annotationsVisible = annotationsVisible; b.noteMarks = noteMarks; b.spacing = spacing;
    const QFontMetricsF bodyMetrics(m_document->defaultFont());
    b.em = decorationSize > 0 ? decorationSize : bodyMetrics.height();
    // Qt's baseline image box includes the font descent. Reserve the font
    // height plus two pixels, not an extra em of ascent.
    b.cellHeight = bodyMetrics.height() + 2;
    // Paragraph layout sets poetry lines as indented blocks, as does Verse
    // (a version read beside, in the Verse layout: each verse begins a
    // line); Block stays dense, running a poem's lines on as prose.
    b.poetry = mode == QStringLiteral("paragraph") || mode == QStringLiteral("verse");
    b.dense = mode == QStringLiteral("block");
    b.indentUnit = b.poetry ? spacing.value("poetryIndent").toDouble() : 0;
    b.paragraph.setLineHeight(lineHeight * 100, QTextBlockFormat::ProportionalHeight);
    // Hebrew-first paragraphs and headings stay in an LTR paragraph.
    b.paragraph.setLayoutDirection(Qt::LeftToRight);
    b.paragraph.setAlignment(Qt::AlignLeft | Qt::AlignAbsolute);
    b.cursor = QTextCursor(m_document);
    b.cursor.setBlockFormat(b.paragraph);
    // Keep the original separator (and native copy offsets), but permanently
    // reserve room for a two-pixel accent plus three pixels of breathing room.
    // Highlight/cursor/selection state must never participate in text layout.
    b.separator.setFontLetterSpacingType(QFont::AbsoluteSpacing);
    b.separator.setFontLetterSpacing(5);
    // Invisible word joiners must not select a taller fallback font, which
    // would enlarge every annotated line despite the image fitting its ascent.
    QFont joinerFont = m_document->defaultFont();
    joinerFont.setStyleStrategy(QFont::NoFontMerging);
    b.joiner.setFont(joinerFont);
    // Derive nesting from source-order membership, not reference spelling or
    // numeric book IDs (which need not follow the edition's book order).
    for (int i = 0; annotationsVisible && i < verses.size(); ++i) {
        const auto verse = verses[i].toMap();
        for (const QString &kind : {QStringLiteral("note"), QStringLiteral("tag")}) {
            for (const auto &entry : verse.value(kind + "Ranges").toList()) {
                const auto range = entry.toMap();
                const QString key = kind + ':' + range.value("reference").toString();
                if (!b.extents.contains(key)) b.extents[key] = {i, i};
                b.extents[key].second = i;
                b.openEnded[key] = range.value("continuesAfter").toBool();
            }
        }
    }
    m_build = b;
    return true;
}

bool BlockDocument::buildMore(int budgetMs)
{
    if (!m_build) return true;
    if (!m_document) { m_build.reset(); return true; }
    QScopedValueRollback<bool> building(m_building, true);
    QElapsedTimer clock;
    clock.start();
    auto &b = *m_build;
    b.cursor.beginEditBlock();
    while (b.next < b.verses.size()) {
        buildVerse(b.next++);
        if (budgetMs >= 0 && clock.elapsed() >= budgetMs) break;
    }
    b.cursor.endEditBlock();
    if (b.next < b.verses.size()) return false;
    m_build.reset();
    emit spansChanged();
    emit geometryChanged();
    return true;
}

void BlockDocument::buildVerse(int verseIndex)
{
    auto &b = *m_build;
    QTextCursor &cursor = b.cursor;
    const QTextBlockFormat &paragraph = b.paragraph;
    const QTextCharFormat &separator = b.separator, &joiner = b.joiner;
    const QTextCharFormat normal;
    const QUrl cellUrl(m_cellName);
    const bool numbers = b.numbers, headings = b.headings, annotationsVisible = b.annotationsVisible, noteMarks = b.noteMarks;
    const bool poetry = b.poetry, dense = b.dense;
    const double indentUnit = b.indentUnit, em = b.em;
    const QString &mode = b.mode;
    const QVariantMap &spacing = b.spacing;
    const auto &extents = b.extents;
    const auto &value = b.verses[verseIndex];
    const auto verse = value.toMap();
    const auto levels = verse.value("indents").toList();
    const bool indented = poetry && std::any_of(levels.cbegin(), levels.cend(), [](const QVariant &level) { return level.toInt() > 0; });
    // Paragraph layout gives each poem line one of its own: a verse whose
    // first line is one, or that follows one, starts a line (copies too).
    const bool poemStart = indented && levels.value(0).toInt() > 0;
    int line = 0;
    const auto lineFormat = [&](int index) {
        return indented ? SearchGeometry::poetryFormat(paragraph, levels.value(qMin(index, int(levels.size()) - 1)).toInt(), indentUnit)
                        : paragraph;
    };
    const QString heading = verse.value("heading").toString();
    if (headings && !heading.isEmpty()) {
        if (cursor.position()) cursor.insertBlock(paragraph, normal);
        QTextBlockFormat section = paragraph;
        section.setTopMargin(spacing.value("headingAbove", 18).toDouble());
        section.setBottomMargin(spacing.value("headingBelow", 12).toDouble());
        cursor.setBlockFormat(section);
        // Small capitals in the muted ink: a heading is the editors', not Scripture.
        QTextCharFormat title;
        QFont titleFont = m_document->defaultFont();
        if (const double size = spacing.value("headingSize").toDouble(); size > 0) titleFont.setPixelSize(qMax(1, qRound(size)));
        titleFont.setCapitalization(QFont::AllUppercase);
        titleFont.setLetterSpacing(QFont::PercentageSpacing, 112);
        title.setFont(titleFont);
        if (const auto ink = spacing.value("headingInk").value<QColor>(); ink.isValid()) title.setForeground(ink);
        cursor.insertText(heading, title);
        cursor.insertBlock(lineFormat(0), normal);
    } else if (cursor.position()) {
        if (mode == QStringLiteral("verse")) {
            // A verse a line, as far below the one before as the Verse layout's rows stand apart.
            QTextBlockFormat first = lineFormat(0);
            first.setTopMargin(spacing.value("verseGap").toDouble());
            cursor.insertBlock(first, normal);
        } else if (mode == QStringLiteral("paragraph") && (verse.value("paragraphStart").toBool() || poemStart || b.poemEnd))
            cursor.insertBlock(lineFormat(0), normal);
        else cursor.insertText(" ", separator);
    } else cursor.setBlockFormat(lineFormat(0));
    const int start = cursor.position();
    int numberEnd = start;
    if (numbers) {
        // The number steps back (the muted ink) and stays close to its
        // verse: the no-break space after it keeps its position (copies and
        // offsets count it) at a fraction of its width.
        QTextCharFormat number;
        number.setVerticalAlignment(QTextCharFormat::AlignSuperScript);
        if (const auto ink = spacing.value("numberInk").value<QColor>(); ink.isValid()) number.setForeground(ink);
        cursor.insertText(verse.value("number").toString(), number);
        numberEnd = cursor.position();
        QTextCharFormat gap;
        gap.setFontLetterSpacingType(QFont::AbsoluteSpacing);
        gap.setFontLetterSpacing(-0.7 * QFontMetricsF(m_document->defaultFont()).horizontalAdvance(QChar(0x00a0)));
        cursor.insertText(QString(QChar(0x00a0)), gap);
    }
    auto decorate = [&](bool opening) {
        if (!annotationsVisible) return;
        QVariantList entries;
        for (const QString &kind : {QStringLiteral("note"), QStringLiteral("tag")}) {
            if (kind == QStringLiteral("note") && !noteMarks) continue;
            QSet<QString> seen;
            for (const auto &entry : verse.value(kind + "Ranges").toList()) {
                auto range = entry.toMap();
                const auto reference = range.value("reference").toString();
                if (seen.contains(reference)) continue;
                seen.insert(reference);
                const bool before = range.value("continuesBefore").toBool();
                const bool after = range.value("continuesAfter").toBool();
                if (opening ? (before && verseIndex != 0) : after) continue;
                range["kind"] = kind;
                range["scope"] = range.value("scope", entry);
                range["continuesBefore"] = before;
                range["edge"] = opening ? (before ? "continuation" : "open") : "close";
                entries.append(range);
            }
        }
        std::sort(entries.begin(), entries.end(), [&](const QVariant &a, const QVariant &b) {
            const auto x = a.toMap(), y = b.toMap();
            const QString xKey = x.value("kind").toString() + ':' + x.value("reference").toString();
            const QString yKey = y.value("kind").toString() + ':' + y.value("reference").toString();
            const auto xExtent = extents.value(xKey), yExtent = extents.value(yKey);
            const int xEdge = opening ? xExtent.second : xExtent.first;
            const int yEdge = opening ? yExtent.second : yExtent.first;
            if (xEdge != yEdge) return xEdge > yEdge; // Outer opens first; inner closes first.
            return opening ? xKey < yKey : xKey > yKey; // Equal ranges close in reverse order.
        });
        // A note and its tags on one passage share a corner pair: the note's
        // cells have the corners, the tags' only their glyph.
        const auto twinOf = [&](int note, int tag) {
            const auto x = entries.value(note).toMap(), y = entries.value(tag).toMap();
            return !x.isEmpty() && !y.isEmpty() && x.value("kind") == QStringLiteral("note") && y.value("kind") == QStringLiteral("tag")
                && x.value("reference") == y.value("reference");
        };
        for (int i = 0; !opening && i + 1 < entries.size(); ++i)
            if (twinOf(i + 1, i)) { entries.swapItemsAt(i, i + 1); ++i; }
        const int corner = qMax(2, qRound(em * 0.3)), glyph = qMax(2, qRound(em * 0.5)), glyphGap = qMax(1, qRound(em * 0.15));
        for (int i = 0; i < entries.size(); ++i) {
            auto marker = entries[i].toMap();
            const int segmentStart = cursor.position();
            if (!opening) cursor.insertText(QString(QChar(0x2060)), joiner);
            marker["position"] = cursor.position();
            marker["verse"] = verse.value("number");
            const bool twin = twinOf(i - 1, i);
            // The glyph follows the closing corner, as a superscript; a range
            // that ends past what is shown has it before its opening one.
            const bool hasGlyph = !opening
                || b.openEnded.value(marker.value("kind").toString() + ':' + marker.value("reference").toString());
            const int cornerWidth = twin ? 0 : corner;
            const int lead = twin && hasGlyph ? glyphGap : 0;
            marker["corner"] = !twin;
            marker["glyph"] = hasGlyph;
            marker["cornerWidth"] = cornerWidth;
            marker["glyphWidth"] = hasGlyph ? glyph : 0;
            // (Logical offsets in the painted part: the glyph is outside the corner.)
            marker["cornerX"] = opening && hasGlyph ? lead + glyph : 0;
            marker["glyphX"] = opening ? lead : cornerWidth + lead;
            marker["paintWidth"] = cornerWidth + (hasGlyph ? lead + glyph : 0);
            // Reserve breathing room inside the image, not as text or as
            // extra height. Joiners and clipboard offsets stay identical.
            marker["textGap"] = twin ? (marker.value("paintWidth").toInt() ? 0 : 1) : qMax(1, qRound(em * 0.12));
            marker["cellWidth"] = marker.value("paintWidth").toInt() + marker.value("textGap").toInt();
            // The font height plus two pixels (see beginBuild).
            marker["cellHeight"] = b.cellHeight;
            QTextImageFormat format;
            format.setFont(m_document->defaultFont());
            format.setName(cellUrl.toString());
            format.setWidth(marker.value("cellWidth").toDouble());
            format.setHeight(marker.value("cellHeight").toDouble());
            format.setVerticalAlignment(QTextCharFormat::AlignBaseline);
            cursor.insertImage(format);
            if (opening) cursor.insertText(QString(QChar(0x2060)), joiner);
            m_decorationSegments.append({segmentStart, cursor.position()});
            m_decorations.append(marker);
        }
    };
    decorate(true);
    const int textStart = cursor.position();
    QTextDocument source;
    const auto html = verse.value("html").toString();
    if (html.isEmpty()) source.setPlainText(verse.value("text").toString());
    else source.setHtml(html); // Already escaped by the AO importer.
    // Flatten source paragraph wrappers, preserving internal poetry breaks
    // and inline formats. Source verse-boundary paragraphs are handled above.
    // A line break inside a poetry verse starts the next line's block
    // (one position, like the separator it replaces). In Block it is a
    // space (one position too): kept as a break, each verse would start
    // mid-line, after the last line of the one before.
    const auto lineBreak = [&](const QTextCharFormat &format) {
        if (indented) cursor.insertBlock(lineFormat(++line), format);
        else cursor.insertText(QString(dense ? QChar(' ') : QChar::LineSeparator), format);
    };
    for (auto block = source.begin(); block.isValid(); block = block.next()) {
        if (block != source.begin()) lineBreak(normal);
        for (auto it = block.begin(); !it.atEnd(); ++it) {
            const auto fragment = it.fragment();
            if (!fragment.isValid()) continue;
            const auto parts = fragment.text().split(QChar::LineSeparator);
            for (int i = 0; i < parts.size(); ++i) {
                if (i) lineBreak(fragment.charFormat());
                if (!parts[i].isEmpty()) cursor.insertText(parts[i], fragment.charFormat());
            }
        }
    }
    int textEnd = cursor.position();
    // Footnote markers: transparent cells at their anchors inside the
    // verse (word joiner + image), painted by the reader. They are
    // decoration segments, so copy and search offsets skip them.
    const QString plain = verse.value("text").toString();
    const auto notes = annotationsVisible ? verse.value("footnotes").toList() : QVariantList();
    if (!notes.isEmpty()) {
        QTextCursor rendered(m_document);
        rendered.setPosition(textStart);
        rendered.setPosition(textEnd, QTextCursor::KeepAnchor);
        SourcePositionMap anchors;
        anchors.build(plain, rendered.selectedText(), textStart);
        QVector<QPair<int, QVariantMap>> cells;
        for (const auto &value : notes) {
            const auto note = value.toMap();
            const int offset = note.value("offset").toInt();
            const int position = offset >= plain.size() ? textEnd : offset <= 0 ? textStart : anchors.range(offset, 1).first;
            if (position >= textStart && position <= textEnd) cells.append({position, note});
        }
        std::stable_sort(cells.begin(), cells.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
        int shift = 0;
        for (const auto &cell : cells) {
            QTextCursor at(m_document);
            at.setPosition(cell.first + shift);
            const int segmentStart = at.position();
            at.insertText(QString(QChar(0x2060)), joiner);
            QVariantMap marker{{"kind", "footnote"}, {"edge", "footnote"}, {"verse", verse.value("number")},
                {"seq", cell.second.value("seq")}, {"caller", cell.second.value("caller")}, {"text", cell.second.value("text")},
                {"reference", QString("%1.%2").arg(verse.value("number").toInt()).arg(cell.second.value("seq").toInt())}};
            marker["position"] = at.position();
            marker["paintWidth"] = qMax(1, qRound(em * 0.5));
            marker["textGap"] = 0;
            marker["cellWidth"] = marker.value("paintWidth");
            marker["cellHeight"] = b.cellHeight;
            QTextImageFormat format;
            format.setFont(m_document->defaultFont());
            format.setName(cellUrl.toString());
            format.setWidth(marker.value("cellWidth").toDouble());
            format.setHeight(marker.value("cellHeight").toDouble());
            format.setVerticalAlignment(QTextCharFormat::AlignBaseline);
            at.insertImage(format);
            shift += at.position() - segmentStart;
            m_decorationSegments.append({segmentStart, at.position()});
            m_decorations.append(marker);
        }
        cursor.setPosition(textEnd + shift);
        textEnd = cursor.position();
    }
    QTextCursor content(m_document);
    content.setPosition(textStart);
    content.setPosition(textEnd, QTextCursor::KeepAnchor);
    m_sourceMaps[verse.value("number").toInt()].build(verse.value("text").toString(),
                                                   content.selectedText(), textStart);
    decorate(false);
    m_spans.append(QVariantMap{{"number",verse.value("number")}, {"start",start}, {"numberEnd",numberEnd},
                              {"textStart",textStart}, {"textEnd",textEnd}, {"end",cursor.position()}});
    b.poemEnd = indented && levels.value(levels.size() - 1).toInt() > 0;
}

QVariantList BlockDocument::searchRectangles(const QVariantList &segments) const
{
    QVariantList result;
    for (const auto &value : segments) {
        const auto segment = value.toMap();
        const auto map = m_sourceMaps.constFind(segment.value("verse").toInt());
        if (map == m_sourceMaps.cend()) continue;
        const auto range = map->range(segment.value("start").toInt(), segment.value("length").toInt());
        for (const auto &rect : SearchGeometry::rectangles(m_document, range.first, range.second)) {
            auto entry = rect.toMap();
            entry["active"] = segment.value("active").toBool();
            result.append(entry);
        }
    }
    return result;
}

QRectF BlockDocument::searchRect(const QVariantMap &segment) const
{
    return SearchGeometry::firstRect(searchRectangles({segment}));
}

QVariantList BlockDocument::documentRange(int verse, int start, int length) const
{
    const auto map = m_sourceMaps.constFind(verse);
    if (map == m_sourceMaps.cend()) return {};
    const auto range = map->range(start, length);
    if (range.first < 0) return {};
    return {range.first, range.second};
}

QVariantMap BlockDocument::sourceAt(int position, bool forward) const
{
    const int count = m_spans.size();
    for (int n = 0; n < count; ++n) {
        const int verse = m_spans.at(forward ? n : count - 1 - n).toMap().value("number").toInt();
        const auto map = m_sourceMaps.constFind(verse);
        if (map == m_sourceMaps.cend() || map->isEmpty()) continue;
        if (forward) {
            const int offset = map->sourceStart(position);
            if (offset >= 0) return {{"verse", verse}, {"offset", offset}};
        } else {
            const int offset = map->sourceEnd(position);
            if (offset > 0) return {{"verse", verse}, {"offset", offset}};
        }
    }
    return {};
}

QString BlockDocument::selectionText(int start, int end) const
{
    if (!m_document) return {};
    if (start > end) std::swap(start, end);
    start = qBound(0, start, m_document->characterCount() - 1);
    end = qBound(start, end, m_document->characterCount() - 1);
    QString result;
    auto append = [&](int a, int b) {
        if (a >= b) return;
        QTextCursor cursor(m_document);
        cursor.setPosition(a);
        cursor.setPosition(b, QTextCursor::KeepAnchor);
        result += cursor.selectedText();
    };
    for (const auto &segment : m_decorationSegments) {
        if (segment.second <= start) continue;
        if (segment.first >= end) break;
        append(start, qMin(end, segment.first));
        start = qMax(start, segment.second);
    }
    append(start, end);
    result.replace(QChar::ParagraphSeparator, '\n');
    result.replace(QChar::LineSeparator, '\n');
    return result;
}

QVariantList BlockDocument::inlineDecorations() const
{
    QVariantList result;
    if (!m_document) return result;
    // Each verse's span, read once (a long chapter has many markers).
    QHash<int, QVariantMap> spans;
    for (const auto &value : m_spans) { const auto span = value.toMap(); spans.insert(span.value("number").toInt(), span); }
    for (const auto &entry : m_decorations) {
        auto marker = entry.toMap();
        const int position = marker.value("position").toInt();
        const auto block = m_document->findBlock(position);
        const auto line = block.layout()->lineForTextPosition(position - block.position());
        if (!line.isValid()) continue;
        const auto origin = m_document->documentLayout()->blockBoundingRect(block).topLeft();
        const double a = line.cursorToX(position - block.position(), QTextLine::Leading);
        const double b = line.cursorToX(position - block.position() + 1, QTextLine::Leading);
        const double baseline = origin.y() + line.y() + line.ascent();
        // Use the original endpoint's font, not the image or superscript verse
        // number. Proportional line leading must never stretch these brackets.
        int neighbor = position;
        if (const auto span = spans.constFind(marker.value("verse").toInt()); span != spans.cend())
            neighbor = marker.value("edge") == "close"
                ? qMax(span->value("textStart").toInt(), span->value("textEnd").toInt() - 1)
                : span->value("textStart").toInt();
        QTextCursor cursor(m_document);
        cursor.setPosition(neighbor);
        cursor.movePosition(QTextCursor::NextCharacter, QTextCursor::KeepAnchor);
        const QFontMetricsF metrics(cursor.charFormat().font().resolve(m_document->defaultFont()));
        QString letters = block.text().mid(line.textStart(), line.textLength());
        letters.remove(QChar::ObjectReplacementCharacter);
        letters.remove(QChar(0x2060));
        const QRectF ink = metrics.tightBoundingRect(letters);
        const double textTop = baseline - qMax(metrics.capHeight(), -ink.top());
        const double textBottom = baseline + qMax(0.0, ink.bottom());
        const double bracketY = textTop - 1;
        const double bracketBottom = qMax(baseline + metrics.descent(), textBottom + 1);
        const double cellY = baseline - metrics.ascent();
        const double paintY = qMin(cellY, bracketY);
        marker["x"] = origin.x() + qMin(a, b);
        marker["y"] = paintY;
        marker["width"] = qAbs(b - a);
        marker["rtl"] = a > b;
        // Logical paint origin; the QML canvas mirrors it for an RTL cell.
        marker["bracketX"] = marker.value("edge") == "close" ? marker.value("textGap").toDouble() : 0.0;
        marker["height"] = bracketBottom - paintY;
        marker["textTop"] = textTop;
        marker["textBottom"] = textBottom;
        marker["bracketTop"] = bracketY - paintY;
        marker["bracketHeight"] = bracketBottom - bracketY;
        marker["baseline"] = baseline - paintY;
        result.append(marker);
    }
    return result;
}

QVariantList BlockDocument::annotations(const QVariantList &verses, const QVariantList &collection,
                                       int book, int chapter) const
{
    Q_UNUSED(collection);
    Q_UNUSED(book);
    Q_UNUSED(chapter);
    QMap<QString, QVariantMap> ranges;
    auto include = [&ranges](const QString &kind, const QString &reference, const QVariantMap &span,
                             bool before, bool after, const QVariantMap &metadata = QVariantMap{}) {
        const QString key = kind + ':' + reference;
        if (!ranges.contains(key)) {
            ranges[key] = {{"kind",kind}, {"reference",reference}, {"start",span.value("start")},
                           {"continuesBefore",before}};
            if (!metadata.isEmpty()) {
                // Document offsets use start/end; retain canonical endpoints in
                // their own frozen scope instead of overwriting them with offsets.
                ranges[key]["scope"] = metadata.value("scope", metadata);
                ranges[key]["tags"] = metadata.value("tags");
            }
        }
        ranges[key]["end"] = span.value("end");
        ranges[key]["continuesAfter"] = after;
    };
    // Each verse's row, read once (a long chapter has many verses).
    QHash<int, QVariantMap> rows;
    for (const auto &row : verses) {
        const auto verse = row.toMap();
        const int number = verse.value("number").toInt();
        if (!rows.contains(number)) rows.insert(number, verse);
    }
    for (const auto &value : m_spans) {
        const auto span = value.toMap();
        const auto found = rows.constFind(span.value("number").toInt());
        if (found == rows.cend()) continue;
        const auto &verse = *found;
        for (const auto &entry : verse.value("noteRanges").toList()) {
            const auto range = entry.toMap();
            include("note",range.value("reference").toString(),span,
                    range.value("continuesBefore").toBool(),
                    range.value("continuesAfter").toBool(),range);
        }
        for (const auto &entry : verse.value("tagRanges").toList()) {
            const auto range = entry.toMap();
            include("tag",range.value("reference").toString(),span,
                    range.value("continuesBefore").toBool(),
                    range.value("continuesAfter").toBool(),range);
        }
    }
    QVariantList result;
    for (auto range : ranges) {
        const auto rects = rectangles(range.value("start").toInt(),range.value("end").toInt());
        if (rects.isEmpty()) continue;
        const auto first = rects.first().toMap(), last = rects.last().toMap();
        range["rects"] = rects;
        range["y"] = first.value("y");
        range["height"] = last.value("y").toDouble() + last.value("height").toDouble() - first.value("y").toDouble();
        result.append(range);
    }
    std::stable_sort(result.begin(),result.end(),[](const QVariant &a, const QVariant &b) {
        return a.toMap().value("start").toInt() < b.toMap().value("start").toInt();
    });
    return result;
}

int BlockDocument::verseAt(int position) const
{
    for (const auto &value : m_spans) {
        const auto span = value.toMap();
        if (position < span.value("end").toInt()) return span.value("number").toInt();
    }
    return m_spans.isEmpty() ? 0 : m_spans.last().toMap().value("number").toInt();
}

int BlockDocument::positionFor(int verse) const
{
    for (const auto &value : m_spans) {
        const auto span = value.toMap();
        if (span.value("number").toInt() == verse) return span.value("start").toInt();
    }
    return 0;
}

int BlockDocument::verseAtPoint(double x, double y) const
{
    if (!m_document) return 0;
    // Image cells at bidi boundaries may share a caret with the neighboring
    // visual run. Their reserved box has an unambiguous logical owner.
    for (const auto &entry : inlineDecorations()) {
        const auto marker = entry.toMap();
        if (QRectF(marker.value("x").toDouble(), marker.value("y").toDouble(),
                   marker.value("width").toDouble(), marker.value("height").toDouble()).contains(x, y))
            return marker.value("verse").toInt();
    }
    const auto documentLayout = m_document->documentLayout();
    const int nearest = documentLayout->hitTest(QPointF(x,y), Qt::FuzzyHit);
    const auto block = m_document->findBlock(nearest);
    if (!block.isValid()) return verseAt(nearest);
    const auto origin = documentLayout->blockBoundingRect(block).topLeft();
    const auto layout = block.layout();
    for (int i = 0; i < layout->lineCount(); ++i) {
        const auto line = layout->lineAt(i);
        if (y < origin.y() + line.y() || y >= origin.y() + line.y() + line.height()) continue;
        // Pointer actions target the character under the pointer, not the
        // nearest insertion caret (which can be past the final glyph). Qt's
        // visual-run hit testing also handles RTL and grapheme boundaries.
        const int character = line.xToCursor(x - origin.x(), QTextLine::CursorOnCharacter);
        // Inter-verse separators belong to the following verse, as in verseAt.
        return verseAt(block.position() + character);
    }
    // Heading margins and other blank space keep the existing nearest policy.
    return verseAt(nearest);
}

QVariantList BlockDocument::rectangles(int start, int end) const
{
    QVariantList result;
    if (!m_document) return result;
    for (auto block = m_document->findBlock(start); block.isValid() && block.position() < end; block = block.next()) {
        const auto origin = m_document->documentLayout()->blockBoundingRect(block).topLeft();
        const auto layout = block.layout();
        for (int i = 0; i < layout->lineCount(); ++i) {
            const auto line = layout->lineAt(i);
            const int first = qMax(start - block.position(),line.textStart());
            const int last = qMin(end - block.position(),line.textStart() + line.textLength());
            if (first >= last) continue;
            double height = line.height();
            // Include proportional leading and heading margins whenever this
            // logical range continues, so wrapped range paint has no seams.
            if (end > block.position() + line.textStart() + line.textLength()) {
                if (i + 1 < layout->lineCount()) height = layout->lineAt(i + 1).y() - line.y();
                else if (block.next().isValid())
                    height = m_document->documentLayout()->blockBoundingRect(block.next()).top() - origin.y() - line.y();
            }
            // A logical interval can have several visual runs in bidi text.
            // Endpoint-only rectangles miss the RTL run at a verse boundary.
            // A run with no right-to-left text is one visual run: its ends
            // suffice (walking every character costs a layout query each).
            const QString text = block.text();
            const bool bidi = std::any_of(text.cbegin() + first, text.cbegin() + last, [](QChar c) {
                const auto direction = c.direction();
                return direction == QChar::DirR || direction == QChar::DirAL || direction == QChar::DirRLE
                    || direction == QChar::DirRLO || direction == QChar::DirRLI || direction == QChar::DirAN;
            });
            QList<QPair<double,double>> runs;
            if (!bidi) {
                const double a = line.cursorToX(first,QTextLine::Leading);
                const double b = line.cursorToX(last,QTextLine::Leading);
                runs.append({qMin(a,b),qMax(a,b)});
            }
            for (int p = first; bidi && p < last; p = layout->nextCursorPosition(p)) {
                const double a = line.cursorToX(p,QTextLine::Leading);
                const double b = block.text().at(p) == QChar::ObjectReplacementCharacter
                    ? line.cursorToX(p + 1, QTextLine::Leading) : line.cursorToX(p,QTextLine::Trailing);
                runs.append({qMin(a,b),qMax(a,b)});
            }
            std::sort(runs.begin(),runs.end());
            QList<QPair<double,double>> merged;
            for (const auto &run : runs) {
                if (!merged.isEmpty() && run.first <= merged.last().second + 0.1)
                    merged.last().second = qMax(merged.last().second,run.second);
                else merged.append(run);
            }
            for (const auto &run : merged)
                result.append(QVariantMap{{"x",origin.x() + run.first}, {"y",origin.y() + line.y()},
                                         {"width",run.second-run.first}, {"height",height}});
        }
    }
    return result;
}

// The number of one verse (the cursor's) in `ink`, every other in the ink it
// was built with: a change of color only, so no geometry is announced.
void BlockDocument::markNumber(int verse, const QColor &ink)
{
    if (!m_document || m_build) return;
    QScopedValueRollback<bool> recoloring(m_recoloring, true);
    const auto paint = [&](int number, const QColor &color) {
        if (number <= 0 || !color.isValid()) return;
        for (const auto &entry : std::as_const(m_spans)) {
            const auto span = entry.toMap();
            if (span.value("number").toInt() != number) continue;
            const int start = span.value("start").toInt(), end = span.value("numberEnd").toInt();
            if (end <= start || end > m_document->characterCount()) return;
            QTextCursor cursor(m_document);
            cursor.setPosition(start);
            cursor.setPosition(end, QTextCursor::KeepAnchor);
            QTextCharFormat format;
            format.setForeground(color);
            cursor.mergeCharFormat(format);
            return;
        }
    };
    if (m_markedNumber != verse) paint(m_markedNumber, m_numberInk);
    paint(verse, ink);
    m_markedNumber = ink.isValid() ? verse : 0;
}
