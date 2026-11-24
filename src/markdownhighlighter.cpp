#include "markdownhighlighter.h"
#include "brand.h"
#include "markdowntidy.h"

#include <QCoreApplication>
#include <QQmlEngine>
#include <QRegularExpression>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextDocument>

static void registerMarkdownHighlighter()
{
    static const auto module = (Brand::name() + QStringLiteral(".Reader")).toUtf8();
    qmlRegisterType<MarkdownHighlighter>(module.constData(), 1, 0, "MarkdownHighlighter");
}
Q_COREAPP_STARTUP_FUNCTION(registerMarkdownHighlighter)

namespace {
// A block's state: prose, or inside a fence, which only a fence of its own
// character at least as long closes (so both ride along).
const int Prose = 0;
int insideFence(int length, bool tildes) { return 1 + (length - 3) * 2 + (tildes ? 1 : 0); }
void blank(QString &mask, int start, int length)
{
    for (int i = start; i < start + length; ++i) mask[i] = QLatin1Char(' ');
}
}

MarkdownHighlighter::MarkdownHighlighter(QObject *parent) : QSyntaxHighlighter(parent)
{
    m_strong.setFontWeight(QFont::Bold);
    m_emphasis.setFontItalic(true);
    m_struck.setFontStrikeOut(true);
    m_quote.setFontItalic(true);
    m_link.setFontUnderline(true);
    m_repaint.setSingleShot(true);
    m_repaint.setInterval(0);
    connect(&m_repaint, &QTimer::timeout, this, &QSyntaxHighlighter::rehighlight);
}

void MarkdownHighlighter::setTextDocument(QQuickTextDocument *target)
{
    if (target == m_target) return;
    m_target = target;
    setDocument(target ? target->textDocument() : nullptr);
    emit textDocumentChanged();
}

void MarkdownHighlighter::setInk(QColor &ink, const QColor &color)
{
    if (ink == color) return;
    ink = color;
    m_markup.setForeground(m_quiet);
    m_address.setForeground(m_faint);
    m_quote.setForeground(m_soft);
    m_link.setForeground(m_accent);
    m_bullet.setForeground(m_accent);
    m_code.setBackground(m_codeFill);
    m_repaint.start();
    emit inkChanged();
}

void MarkdownHighlighter::setLinks(const QVariantList &links)
{
    if (links == m_links) return;
    m_links = links;
    m_repaint.start();
    emit linksChanged();
}

int MarkdownHighlighter::tidy(int caret)
{
    QTextDocument *page = document();
    if (!page) return -1;
    const QString before = page->toPlainText(), after = MarkdownTidy::tidy(before);
    if (after == before) return -1;
    // Only what differs is replaced.
    const int shorter = std::min(before.size(), after.size());
    int same = 0, tail = 0;
    while (same < shorter && before.at(same) == after.at(same)) ++same;
    while (tail < shorter - same && before.at(before.size() - 1 - tail) == after.at(after.size() - 1 - tail)) ++tail;
    // The caret goes where its place in the text went: found by a mark set
    // there and tidied with the text, or, where the mark changed how the
    // text was written, by how far it stood from the text's ends.
    caret = std::clamp(caret, 0, int(before.size()));
    const QChar mark(0xE001);
    int moved = MarkdownTidy::tidy(before.left(caret) + mark + before.mid(caret)).indexOf(mark);
    if (moved < 0 || moved > after.size() || before.contains(mark)) moved = caret <= same ? caret : caret >= before.size() - tail ? after.size() - (before.size() - caret)
        : std::min<int>(caret, after.size() - tail);
    QTextCursor cursor(page);
    cursor.beginEditBlock();
    cursor.setPosition(same);
    cursor.setPosition(before.size() - tail, QTextCursor::KeepAnchor);
    cursor.insertText(after.mid(same, after.size() - same - tail));
    cursor.endEditBlock();
    m_tidyRevision = page->revision();
    m_tidyCaret = caret;
    return std::clamp(moved, 0, int(after.size()));
}

int MarkdownHighlighter::caretBeforeTidy() const
{
    return document() && document()->revision() == m_tidyRevision ? m_tidyCaret : -1;
}

// A format laid over what the line already has: a heading stays bold under
// emphasis, a quote keeps its slant under a link.
void MarkdownHighlighter::mix(int start, int length, const QTextCharFormat &extra)
{
    for (int i = start; i < start + length; ++i) {
        QTextCharFormat merged = format(i);
        merged.merge(extra);
        setFormat(i, 1, merged);
    }
}

void MarkdownHighlighter::highlightBlock(const QString &text)
{
    // Inside a fence every line is code, as typed, to the fence that closes it.
    if (const int before = previousBlockState(); before > Prose) {
        static const QRegularExpression closing(QStringLiteral("^ {0,3}(`{3,}|~{3,})\\s*$"));
        const auto fence = closing.match(text);
        const bool closes = fence.hasMatch() && fence.capturedLength(1) >= (before - 1) / 2 + 3
            && (fence.captured(1).at(0) == QLatin1Char('~')) == ((before - 1) % 2 == 1);
        setCurrentBlockState(closes ? Prose : before);
        setFormat(0, text.size(), m_code);
        if (closes) mix(0, text.size(), m_markup);
        return;
    }
    // A backtick fence's info string holds no backtick: "```code```" is inline code.
    static const QRegularExpression opening(QStringLiteral("^ {0,3}(?:(`{3,})[^`]*|(~{3,}).*)$"));
    if (const auto fence = opening.match(text); fence.hasMatch()) {
        const bool tildes = fence.capturedLength(2) > 0;
        setCurrentBlockState(insideFence(tildes ? fence.capturedLength(2) : fence.capturedLength(1), tildes));
        setFormat(0, text.size(), m_code);
        mix(0, text.size(), m_markup);
        return;
    }
    setCurrentBlockState(Prose);
    if (text.isEmpty()) return;

    QString mask = text;
    QList<bool> code(text.size(), false);
    int from = 0;
    // A quote's marks, then the quote, read as any line is.
    static const QRegularExpression quote(QStringLiteral("^ {0,3}(?:> ?)+"));
    if (const auto marks = quote.match(text); marks.hasMatch()) {
        from = marks.capturedLength();
        setFormat(from, text.size() - from, m_quote);
        setFormat(0, from, m_markup);
        blank(mask, 0, from);
    }
    const QString body = text.mid(from);
    // "***" and "- - -" draw a rule: neither emphasis nor a list.
    static const QRegularExpression rule(QStringLiteral("^ {0,3}([-*_])(?: *\\1){2,} *$"));
    if (rule.match(body).hasMatch()) {
        setFormat(from, body.size(), m_markup);
        return;
    }
    static const QRegularExpression heading(QStringLiteral("^ {0,3}(#{1,6})(?=[ \\t]|$)"));
    static const QRegularExpression item(QStringLiteral("^[ \\t]*(?:[-+*]|\\d{1,9}[.)])(?:[ \\t]+\\[[ xX]\\])?(?=[ \\t]|$)"));
    if (const auto hashes = heading.match(body); hashes.hasMatch()) {
        mix(from + hashes.capturedLength(), body.size() - hashes.capturedLength(), m_strong);
        mix(from, hashes.capturedLength(), m_markup);
        blank(mask, from, hashes.capturedLength());
    } else if (const auto marker = item.match(body); marker.hasMatch()) {
        mix(from, marker.capturedLength(), m_bullet);
        blank(mask, from, marker.capturedLength());
    }
    inlineMarks(mask, from, code);

    // The passages the note links to, where they fall in this line.
    const int start = currentBlock().position();
    for (const auto &value : std::as_const(m_links)) {
        const auto link = value.toMap();
        const int first = std::max(0, link.value(QStringLiteral("start")).toInt() - start);
        const int last = std::min<int>(text.size(), link.value(QStringLiteral("start")).toInt() + link.value(QStringLiteral("length")).toInt() - start);
        for (int i = first; i < last; ++i)
            if (!code[i]) mix(i, 1, m_link);
    }
}

void MarkdownHighlighter::inlineMarks(QString &mask, int from, QList<bool> &code)
{
    // A backslash takes a mark's meaning from it.
    static const QRegularExpression escape(QStringLiteral("\\\\[!-/:-@\\[-`{-~]"));
    for (auto it = escape.globalMatch(mask, from); it.hasNext();) {
        const auto match = it.next();
        mix(match.capturedStart(), 1, m_markup);
        blank(mask, match.capturedStart(), 2);
    }
    // Code: a run of backticks to the next run as long. Nothing inside is read.
    for (int at = mask.indexOf(QLatin1Char('`'), from); at >= 0;) {
        int ticks = 1;
        while (at + ticks < mask.size() && mask.at(at + ticks) == QLatin1Char('`')) ++ticks;
        int close = -1;
        for (int next = mask.indexOf(QLatin1Char('`'), at + ticks); next >= 0;) {
            int run = 1;
            while (next + run < mask.size() && mask.at(next + run) == QLatin1Char('`')) ++run;
            if (run == ticks) { close = next; break; }
            next = mask.indexOf(QLatin1Char('`'), next + run);
        }
        if (close < 0) {
            at = mask.indexOf(QLatin1Char('`'), at + ticks);
            continue;
        }
        const int end = close + ticks;
        mix(at, end - at, m_code);
        mix(at, ticks, m_markup);
        mix(close, ticks, m_markup);
        for (int i = at; i < end; ++i) code[i] = true;
        blank(mask, at, end - at);
        at = mask.indexOf(QLatin1Char('`'), end);
    }
    // A link or an image: its text in the link's ink, its brackets quiet,
    // and its address, which is not read as the text is, fainter still.
    static const QRegularExpression link(QStringLiteral("(!?\\[)([^\\]\\[]*)(\\]\\()([^()\\s]*(?:\\s+\"[^\"]*\")?)(\\))"));
    for (auto it = link.globalMatch(mask, from); it.hasNext();) {
        const auto match = it.next();
        mix(match.capturedStart(2), match.capturedLength(2), m_link);
        mix(match.capturedStart(4), match.capturedLength(4), m_address);
        for (const int mark : {1, 3, 5}) mix(match.capturedStart(mark), match.capturedLength(mark), m_markup);
        blank(mask, match.capturedStart(1), match.capturedLength(1));
        blank(mask, match.capturedStart(3), match.capturedEnd(5) - match.capturedStart(3));
    }
    // A web address as typed (an underscore in one is no emphasis).
    static const QRegularExpression address(QStringLiteral("https?://[^\\s<>\"'\\]\\[()]+"));
    for (auto it = address.globalMatch(mask, from); it.hasNext();) {
        const auto match = it.next();
        mix(match.capturedStart(), match.capturedLength(), m_link);
        blank(mask, match.capturedStart(), match.capturedLength());
    }
    // Emphasis, the longest marks first, each blanked once read so a shorter
    // rule finds what is nested in it or around it.
    struct Emphasis { QRegularExpression pattern; bool strong, slanted, struck; };
    static const QList<Emphasis> rules = {
        {QRegularExpression(QStringLiteral("(\\*\\*\\*)(?=\\S)(.+?)(?<=\\S)\\1")), true, true, false},
        {QRegularExpression(QStringLiteral("(?<![\\w_])(___)(?=\\S)(.+?)(?<=\\S)\\1(?![\\w_])")), true, true, false},
        {QRegularExpression(QStringLiteral("(\\*\\*)(?=\\S)(.+?)(?<=\\S)\\1")), true, false, false},
        {QRegularExpression(QStringLiteral("(?<![\\w_])(__)(?=\\S)(.+?)(?<=\\S)\\1(?![\\w_])")), true, false, false},
        {QRegularExpression(QStringLiteral("(~~)(?=\\S)(.+?)(?<=\\S)\\1")), false, false, true},
        {QRegularExpression(QStringLiteral("(\\*)(?=[^\\s*])(.*?)(?<=[^\\s*])\\1")), false, true, false},
        {QRegularExpression(QStringLiteral("(?<![\\w_])(_)(?=[^\\s_])(.*?)(?<=[^\\s_])\\1(?![\\w_])")), false, true, false},
    };
    for (const auto &rule : rules) {
        for (auto it = rule.pattern.globalMatch(mask, from); it.hasNext();) {
            const auto match = it.next();
            const int marks = match.capturedLength(1), end = match.capturedEnd();
            for (int i = match.capturedStart(2); i < match.capturedEnd(2); ++i) {
                if (rule.struck) mix(i, 1, m_struck);
                if (code[i]) continue;
                if (rule.strong) mix(i, 1, m_strong);
                if (rule.slanted) mix(i, 1, m_emphasis);
            }
            mix(match.capturedStart(), marks, m_markup);
            mix(end - marks, marks, m_markup);
            blank(mask, match.capturedStart(), marks);
            blank(mask, end - marks, marks);
        }
    }
}
