#include "markdowntidy.h"

#include <QList>
#include <QRegularExpression>
#include <QStringList>
#include <list>
#include <memory>
#include <vector>

// Prettier's Markdown, which is what a reader's editor is likely to write:
// the page is read into its blocks as CommonMark reads them (with GitHub's
// tables and footnotes), then written out the one way Prettier writes each.
// Where the two would differ the reference is `prettier --parser markdown`
// (3.9), whose output tests/data/markdown-formatted.md is.
namespace {

// Ends a line whose trailing spaces are meant (a hard break's, raw HTML's):
// every other line loses them as it is written.
const QChar Keep(0xE000);

// ---------------------------------------------------------------- lines

// What is left of a line once its containers' marks are read, and the
// column it starts at (a tab runs to the next multiple of four).
struct Rest {
    QString text;
    int column = 0;
};

bool isBlank(const QString &text)
{
    for (const QChar c : text)
        if (c != QLatin1Char(' ') && c != QLatin1Char('\t')) return false;
    return true;
}

int indentOf(const Rest &rest)
{
    int column = rest.column;
    for (const QChar c : rest.text) {
        if (c == QLatin1Char(' ')) ++column;
        else if (c == QLatin1Char('\t')) column += 4 - column % 4;
        else break;
    }
    return column - rest.column;
}

// Takes up to `columns` of leading space off; a tab cut through leaves the
// spaces that remain of it.
void skipColumns(Rest &rest, int columns)
{
    int taken = 0, at = 0;
    while (taken < columns && at < rest.text.size()) {
        const QChar c = rest.text.at(at);
        if (c == QLatin1Char(' ')) {
            ++taken;
            ++at;
        } else if (c == QLatin1Char('\t')) {
            const int width = 4 - (rest.column + taken) % 4;
            if (taken + width > columns) {
                const int left = taken + width - columns;
                rest.text = QString(left, QLatin1Char(' ')) + rest.text.mid(at + 1);
                rest.column += columns;
                return;
            }
            taken += width;
            ++at;
        } else break;
    }
    rest.text.remove(0, at);
    rest.column += taken;
}

QString trimmedRight(const QString &text)
{
    int end = text.size();
    while (end > 0 && (text.at(end - 1) == QLatin1Char(' ') || text.at(end - 1) == QLatin1Char('\t'))) --end;
    return text.left(end);
}

QString trimmedLeft(const QString &text)
{
    int start = 0;
    while (start < text.size() && (text.at(start) == QLatin1Char(' ') || text.at(start) == QLatin1Char('\t'))) ++start;
    return text.mid(start);
}

// ---------------------------------------------------------------- blocks

struct Node {
    enum Type { Root, Quote, List, Item, Footnote, Paragraph, Heading, Setext, Rule, Fence, Indented, Html, Table, Definition };
    Type type = Root;
    Node *parent = nullptr;
    std::vector<std::unique_ptr<Node>> children;
    bool open = true;
    // A blank line came before it.
    bool blankBefore = false;
    // A leaf's lines, its containers' marks taken off.
    QStringList lines;
    // A list: numbered, and its bullet or the mark after its numbers.
    bool ordered = false;
    QChar mark;
    // An item: its number, the spaces before its marker and after it, the
    // column its content starts at, its task box (0 open, 1 done), a blank
    // line between its blocks, and one after it before the next item.
    int number = 0, lead = 0, spaces = 1, content = 2, task = -1;
    bool spread = false, blankAfter = false;
    // A heading's level and, where it is underlined, the line under it.
    int level = 0;
    QString underline;
    // A fence: its character, length, indent, and what follows it.
    QChar fence;
    int fenceLength = 0, fenceIndent = 0;
    QString info;
    // Blank lines an indented code block may yet go on past.
    int pending = 0;
    // Raw HTML: which of CommonMark's seven kinds, by how it ends.
    int html = 0;
    // A footnote's or a definition's label, and a definition's address and title.
    QString label, url, title;

    bool container() const { return type == Root || type == Quote || type == List || type == Item || type == Footnote; }
    bool loose() const { return spread || blankAfter; }
    Node *openChild() const { return !children.empty() && children.back()->open ? children.back().get() : nullptr; }
};

const QRegularExpression &ruleLine()
{
    static const QRegularExpression rule(QStringLiteral("^([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$"));
    return rule;
}
const QRegularExpression &itemStart()
{
    static const QRegularExpression item(QStringLiteral("^([-+*]|(\\d{1,9})([.)]))(?=[ \\t]|$)"));
    return item;
}
const QRegularExpression &fenceStart()
{
    static const QRegularExpression fence(QStringLiteral("^(?:(`{3,})([^`]*)|(~{3,})(.*))$"));
    return fence;
}
const QRegularExpression &headingStart()
{
    static const QRegularExpression heading(QStringLiteral("^(#{1,6})(?:[ \\t]+(.*))?$"));
    return heading;
}
const QRegularExpression &footnoteStart()
{
    static const QRegularExpression footnote(QStringLiteral("^\\[\\^([^\\]\\s]+)\\]:[ \\t]*"));
    return footnote;
}
const QRegularExpression &delimiterRow()
{
    static const QRegularExpression row(QStringLiteral("^\\|?[ \\t]*:?-+:?[ \\t]*(?:\\|[ \\t]*:?-+:?[ \\t]*)*\\|?[ \\t]*$"));
    return row;
}

// Which kind of raw HTML a line opens (CommonMark's seven), or none.
int htmlStart(const QString &text)
{
    static const QRegularExpression verbatim(QStringLiteral("^<(?:script|pre|style|textarea)(?:[ \\t>]|$)"), QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression declaration(QStringLiteral("^<![A-Za-z]"));
    static const QRegularExpression block(QStringLiteral(
        "^</?(?:address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|"
        "footer|form|frame|frameset|h[1-6]|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|param|search|"
        "section|summary|table|tbody|td|tfoot|th|thead|title|tr|track|ul)(?:[ \\t]|/?>|$)"), QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression tag(QStringLiteral(
        "^(?:<[A-Za-z][A-Za-z0-9-]*(?:[ \\t]+[A-Za-z_:][A-Za-z0-9_.:-]*(?:[ \\t]*=[ \\t]*(?:[^ \\t\"'=<>`]+|'[^']*'|\"[^\"]*\"))?)*[ \\t]*/?>|</[A-Za-z][A-Za-z0-9-]*[ \\t]*>)[ \\t]*$"));
    if (!text.startsWith(QLatin1Char('<'))) return 0;
    if (verbatim.match(text).hasMatch()) return 1;
    if (text.startsWith(QStringLiteral("<!--"))) return 2;
    if (text.startsWith(QStringLiteral("<?"))) return 3;
    if (text.startsWith(QStringLiteral("<![CDATA["))) return 5;
    if (declaration.match(text).hasMatch()) return 4;
    if (block.match(text).hasMatch()) return 6;
    if (tag.match(text).hasMatch()) return 7;
    return 0;
}
bool htmlEnds(int kind, const QString &line)
{
    static const QRegularExpression verbatim(QStringLiteral("</(?:script|pre|style|textarea)>"), QRegularExpression::CaseInsensitiveOption);
    switch (kind) {
    case 1: return verbatim.match(line).hasMatch();
    case 2: return line.contains(QStringLiteral("-->"));
    case 3: return line.contains(QStringLiteral("?>"));
    case 4: return line.contains(QLatin1Char('>'));
    case 5: return line.contains(QStringLiteral("]]>"));
    default: return false;
    }
}

// A table row's cells: split at each "|" that is not escaped.
QStringList cells(const QString &row)
{
    QString text = row.trimmed();
    if (text.startsWith(QLatin1Char('|'))) text.remove(0, 1);
    QStringList found;
    QString cell;
    for (int i = 0; i < text.size(); ++i) {
        const QChar c = text.at(i);
        if (c == QLatin1Char('\\') && i + 1 < text.size()) {
            cell += c;
            cell += text.at(++i);
        } else if (c == QLatin1Char('|')) {
            found << cell.trimmed();
            cell.clear();
        } else cell += c;
    }
    if (!cell.trimmed().isEmpty() || !text.endsWith(QLatin1Char('|'))) found << cell.trimmed();
    return found;
}

class Parser
{
public:
    Parser() : m_root(new Node) {}
    void line(const QString &text);
    Node *finish()
    {
        close(m_root.get());
        return m_root.get();
    }

private:
    Node *add(Node *&container, Node::Type type);
    void close(Node *node);
    void definitions(Node *paragraph);
    std::unique_ptr<Node> m_root;
    // The line before this one was blank, where it stood.
    bool m_blank = false;
};

Node *Parser::add(Node *&container, Node::Type type)
{
    if (Node *child = container->openChild()) close(child);
    // A list holds items only: anything else ends it.
    while (container->type == Node::List && type != Node::Item) {
        close(container);
        container = container->parent;
    }
    if ((container->type == Node::Item || container->type == Node::Footnote) && !container->children.empty() && m_blank) container->spread = true;
    auto node = std::make_unique<Node>();
    node->type = type;
    node->parent = container;
    node->blankBefore = m_blank;
    container->children.push_back(std::move(node));
    return container->children.back().get();
}

void Parser::close(Node *node)
{
    if (!node->open) return;
    // Only its last block can be open still (and closing a paragraph may change the blocks).
    if (Node *child = node->openChild()) close(child);
    node->open = false;
    if (node->type == Node::Paragraph) definitions(node);
}

// The link definitions a paragraph opens with are blocks of their own.
void Parser::definitions(Node *paragraph)
{
    static const QRegularExpression definition(QStringLiteral(
        "^[ \\t]*\\[((?:[^\\]\\[\\\\]|\\\\.)+)\\]:[ \\t]*\\n?[ \\t]*(<[^<>\\n]*>|[^\\s<][^\\s]*)"
        "(?:(?:[ \\t]+|[ \\t]*\\n[ \\t]*)(\"(?:[^\"\\\\]|\\\\.)*\"|'(?:[^'\\\\]|\\\\.)*'|\\((?:[^()\\\\]|\\\\.)*\\)))?[ \\t]*(?:\\n|$)"));
    QString text = paragraph->lines.join(QLatin1Char('\n'));
    Node *parent = paragraph->parent;
    int at = 0;
    while (at < int(parent->children.size()) && parent->children[at].get() != paragraph) ++at;
    bool first = true;
    for (auto match = definition.match(text); match.hasMatch() && !match.captured(1).startsWith(QLatin1Char('^')); match = definition.match(text)) {
        auto node = std::make_unique<Node>();
        node->type = Node::Definition;
        node->parent = parent;
        node->open = false;
        node->blankBefore = first && paragraph->blankBefore;
        node->label = match.captured(1);
        node->url = match.captured(2);
        if (node->url.startsWith(QLatin1Char('<'))) node->url = node->url.mid(1, node->url.size() - 2);
        if (!match.captured(3).isEmpty()) node->title = match.captured(3).mid(1, match.captured(3).size() - 2);
        parent->children.insert(parent->children.begin() + at++, std::move(node));
        text.remove(0, match.capturedLength());
        first = false;
    }
    if (first) return;
    if (text.trimmed().isEmpty()) parent->children.erase(parent->children.begin() + at);
    else {
        paragraph->lines = text.split(QLatin1Char('\n'));
        paragraph->blankBefore = false;
    }
}

void Parser::line(const QString &text)
{
    Rest rest{text, 0};
    Node *container = m_root.get();
    // The open containers this line goes on in.
    while (Node *child = container->openChild()) {
        if (!child->container()) break;
        if (child->type == Node::Quote) {
            const int indent = indentOf(rest);
            Rest marked = rest;
            skipColumns(marked, indent);
            if (indent > 3 || !marked.text.startsWith(QLatin1Char('>'))) break;
            marked.text.remove(0, 1);
            ++marked.column;
            if (indentOf(marked) > 0) skipColumns(marked, 1);
            rest = marked;
        } else if (child->type == Node::Item) {
            if (isBlank(rest.text)) {
                // An item that began empty ends at a blank line.
                if (child->children.empty()) break;
            } else if (indentOf(rest) >= child->content) skipColumns(rest, child->content);
            else break;
        } else if (child->type == Node::Footnote) {
            if (!isBlank(rest.text)) {
                if (indentOf(rest) < 4) break;
                skipColumns(rest, 4);
            }
        }
        container = child;
    }
    Node *tip = container;
    while (Node *child = tip->openChild()) tip = child;
    const bool blank = isBlank(rest.text);
    const bool matched = tip == container || (tip->parent == container && !tip->container());

    // A leaf that takes its lines as they come.
    if (matched && tip != container) {
        if (tip->type == Node::Fence) {
            static const QRegularExpression closing(QStringLiteral("^(`{3,}|~{3,})[ \\t]*$"));
            Rest inner = rest;
            const int indent = indentOf(inner);
            skipColumns(inner, indent);
            const auto fence = closing.match(inner.text);
            if (indent <= 3 && fence.hasMatch() && fence.captured(1).at(0) == tip->fence && fence.capturedLength(1) >= tip->fenceLength) tip->open = false;
            else {
                skipColumns(rest, std::min(indent, tip->fenceIndent));
                tip->lines << rest.text;
            }
            m_blank = false;
            return;
        }
        if (tip->type == Node::Html) {
            if (blank && tip->html >= 6) tip->open = false;
            else {
                tip->lines << rest.text;
                if (htmlEnds(tip->html, rest.text)) tip->open = false;
                m_blank = false;
                return;
            }
        } else if (tip->type == Node::Indented) {
            if (blank) {
                ++tip->pending;
                m_blank = true;
                return;
            }
            if (indentOf(rest) >= 4) {
                for (; tip->pending > 0; --tip->pending) tip->lines << QString();
                skipColumns(rest, 4);
                tip->lines << rest.text;
                m_blank = false;
                return;
            }
            close(tip);
        }
    }

    Node *paragraph = tip->type == Node::Paragraph && tip->open ? tip : nullptr;
    Node *table = matched && tip->type == Node::Table && tip->open ? tip : nullptr;
    while (!blank) {
        const int indent = indentOf(rest);
        const bool interrupts = paragraph && paragraph->parent == container;
        if (indent >= 4) {
            if (paragraph || table) break;
            Node *code = add(container, Node::Indented);
            skipColumns(rest, 4);
            code->lines << rest.text;
            m_blank = false;
            return;
        }
        Rest inner = rest;
        skipColumns(inner, indent);
        const QString &t = inner.text;
        if (t.startsWith(QLatin1Char('>'))) {
            container = add(container, Node::Quote);
            inner.text.remove(0, 1);
            ++inner.column;
            if (indentOf(inner) > 0) skipColumns(inner, 1);
            rest = inner;
            paragraph = table = nullptr;
            if (isBlank(rest.text)) {
                m_blank = false;
                return;
            }
            continue;
        }
        if (const auto heading = headingStart().match(t); heading.hasMatch()) {
            Node *node = add(container, Node::Heading);
            node->level = heading.capturedLength(1);
            static const QRegularExpression closing(QStringLiteral("(?:^|[ \\t]+)#+[ \\t]*$"));
            node->lines << heading.captured(2).trimmed().remove(closing).trimmed();
            node->open = false;
            m_blank = false;
            return;
        }
        if (const auto fence = fenceStart().match(t); fence.hasMatch()) {
            Node *node = add(container, Node::Fence);
            const bool tildes = fence.capturedLength(3) > 0;
            node->fence = tildes ? QLatin1Char('~') : QLatin1Char('`');
            node->fenceLength = tildes ? fence.capturedLength(3) : fence.capturedLength(1);
            node->fenceIndent = indent;
            node->info = (tildes ? fence.captured(4) : fence.captured(2)).trimmed();
            m_blank = false;
            return;
        }
        if (const int kind = htmlStart(t); kind && !(kind == 7 && interrupts)) {
            Node *node = add(container, Node::Html);
            node->html = kind;
            node->lines << rest.text;
            if (htmlEnds(kind, t)) node->open = false;
            m_blank = false;
            return;
        }
        static const QRegularExpression underline(QStringLiteral("^(=+|-+)[ \\t]*$"));
        if (interrupts && underline.match(t).hasMatch()) {
            paragraph->type = Node::Setext;
            paragraph->level = t.startsWith(QLatin1Char('=')) ? 1 : 2;
            paragraph->underline = t.trimmed();
            paragraph->open = false;
            m_blank = false;
            return;
        }
        if (ruleLine().match(t).hasMatch()) {
            add(container, Node::Rule)->open = false;
            m_blank = false;
            return;
        }
        if (const auto marker = itemStart().match(t); marker.hasMatch()) {
            const bool ordered = !marker.captured(2).isEmpty();
            Rest after = inner;
            after.text.remove(0, marker.capturedLength());
            after.column += marker.capturedLength();
            const bool empty = isBlank(after.text);
            // A paragraph gives way to a list only for an item with words, numbered 1 if numbered.
            if (!(interrupts && (empty || (ordered && marker.captured(2).toInt() != 1)))) {
                const QChar mark = ordered ? marker.captured(3).at(0) : marker.captured(1).at(0);
                Node *list = container->type == Node::List ? container : container->openChild();
                if (list && (list->type != Node::List || list->ordered != ordered || list->mark != mark)) list = nullptr;
                if (!list) {
                    list = add(container, Node::List);
                    list->ordered = ordered;
                    list->mark = mark;
                } else if (!list->children.empty()) {
                    Node *last = list->children.back().get();
                    close(last);
                    last->blankAfter = m_blank;
                }
                container = list;
                Node *item = add(container, Node::Item);
                item->number = marker.captured(2).toInt();
                item->lead = indent;
                int spaces = empty ? 1 : indentOf(after);
                item->spaces = spaces > 4 ? 1 : spaces;
                if (!empty) skipColumns(after, item->spaces);
                item->content = indent + marker.capturedLength() + item->spaces;
                static const QRegularExpression task(QStringLiteral("^\\[([ xX])\\][ \\t]+(?=\\S)"));
                if (const auto box = task.match(after.text); box.hasMatch()) {
                    item->task = box.captured(1) == QLatin1String(" ") ? 0 : 1;
                    after.text.remove(0, box.capturedLength());
                    after.column += box.capturedLength();
                }
                container = item;
                rest = after;
                paragraph = table = nullptr;
                if (empty) {
                    m_blank = false;
                    return;
                }
                continue;
            }
        }
        if (const auto footnote = footnoteStart().match(t); footnote.hasMatch()) {
            container = add(container, Node::Footnote);
            container->label = footnote.captured(1);
            inner.text.remove(0, footnote.capturedLength());
            rest = inner;
            paragraph = table = nullptr;
            if (isBlank(rest.text)) {
                m_blank = false;
                return;
            }
            continue;
        }
        // A table: the row of dashes under a line with as many cells.
        if (interrupts && t.contains(QLatin1Char('-')) && delimiterRow().match(t).hasMatch()
                && (t.contains(QLatin1Char('|')) || paragraph->lines.last().contains(QLatin1Char('|')))
                && cells(paragraph->lines.last()).size() == cells(t).size()) {
            const QString header = paragraph->lines.takeLast();
            Node *node = paragraph;
            if (!paragraph->lines.isEmpty()) {
                const bool before = m_blank;
                m_blank = false;
                node = add(container, Node::Table);
                m_blank = before;
            } else node->type = Node::Table;
            node->lines = {header, t};
            m_blank = false;
            return;
        }
        break;
    }

    if (table) {
        // A table goes on to a blank line or another block.
        if (!blank && (table->parent == container)) {
            table->lines << rest.text;
            m_blank = false;
            return;
        }
        close(table);
    }
    if (blank) {
        // Ends a paragraph and whatever this line did not go on in; a list and its item wait for more.
        if (Node *child = container->openChild()) close(child);
        m_blank = true;
        return;
    }
    if (paragraph) {
        paragraph->lines << rest.text;
        m_blank = false;
        return;
    }
    add(container, Node::Paragraph)->lines << rest.text;
    m_blank = false;
}

// ---------------------------------------------------------------- inline

struct Inline {
    enum Type { Text, Space, Newline, Break, Code, Raw, Link, Emphasis, Strong, Struck, Delimiter };
    Type type = Text;
    // Text and Raw as written; a code span's content; a link's opening mark.
    QString text;
    // What a link or an image ends with, from "]" on.
    QString tail;
    bool image = false;
    std::list<Inline> children;
    // A run of * or _: how long it is and was, and what it may do.
    QChar mark;
    int count = 0, run = 0;
    bool opens = false, closes = false;
};

bool isSpace(QChar c) { return c == QLatin1Char(' ') || c == QLatin1Char('\t') || c == QLatin1Char('\n') || c.isSpace(); }
bool isMark(QChar c) { return c.isPunct() || c.isSymbol(); }
bool asciiMark(QChar c) { return c.unicode() < 128 && (c.isPunct() || c.isSymbol()); }

std::list<Inline> tokens(const QString &raw, QChar before, QChar after);

// The address and title of "(…)" after a link's text, as Prettier writes
// them; where it ends, or -1.
int destination(const QString &raw, int at, bool image, QString *out)
{
    const int size = raw.size();
    auto skip = [&] { while (at < size && isSpace(raw.at(at))) ++at; };
    ++at;
    skip();
    QString url;
    if (at < size && raw.at(at) == QLatin1Char('<')) {
        const int end = raw.indexOf(QLatin1Char('>'), at);
        if (end < 0 || raw.mid(at, end - at).contains(QLatin1Char('\n'))) return -1;
        url = raw.mid(at + 1, end - at - 1);
        at = end + 1;
    } else {
        int depth = 0;
        const int start = at;
        for (; at < size; ++at) {
            const QChar c = raw.at(at);
            if (c == QLatin1Char('\\') && at + 1 < size && asciiMark(raw.at(at + 1))) ++at;
            else if (isSpace(c)) break;
            else if (c == QLatin1Char('(')) ++depth;
            else if (c == QLatin1Char(')')) {
                if (!depth) break;
                --depth;
            }
        }
        if (depth) return -1;
        url = raw.mid(start, at - start);
    }
    const int spaced = at;
    skip();
    QString title;
    bool titled = false;
    if (at < size && at > spaced && (raw.at(at) == QLatin1Char('"') || raw.at(at) == QLatin1Char('\'') || raw.at(at) == QLatin1Char('('))) {
        const QChar close = raw.at(at) == QLatin1Char('(') ? QLatin1Char(')') : raw.at(at);
        int end = at + 1;
        for (; end < size && raw.at(end) != close; ++end)
            if (raw.at(end) == QLatin1Char('\\') && end + 1 < size) ++end;
        if (end >= size) return -1;
        title = raw.mid(at + 1, end - at - 1);
        titled = true;
        at = end + 1;
        skip();
    }
    if (at >= size || raw.at(at) != QLatin1Char(')')) return -1;
    static const QRegularExpression unsafe(QStringLiteral("[ )]"));
    const bool bracketed = url.isEmpty() || (image ? url.contains(QLatin1Char(' ')) : url.contains(unsafe));
    *out = QStringLiteral("](") + (bracketed ? QLatin1Char('<') + url + QLatin1Char('>') : url);
    if (titled && !title.isEmpty()) {
        static const QRegularExpression escaped(QStringLiteral("\\\\(?=[\"')])"));
        title.remove(escaped);
        if (title.contains(QLatin1Char('"')) && title.contains(QLatin1Char('\'')) && !title.contains(QLatin1Char(')'))) *out += QStringLiteral(" (") + title + QLatin1Char(')');
        else {
            const QChar quote = title.count(QLatin1Char('"')) > title.count(QLatin1Char('\'')) ? QLatin1Char('\'') : QLatin1Char('"');
            *out += QStringLiteral(" ") + quote + title.replace(quote, QStringLiteral("\\") + quote) + quote;
        }
    }
    *out += QLatin1Char(')');
    return at + 1;
}

// A code span as Prettier writes it: the fewest backticks its content
// allows, and the space CommonMark would otherwise take from it.
QString codeSpan(QString value)
{
    const auto spaceAt = [&](int i) { return value.at(i) == QLatin1Char(' ') || value.at(i) == QLatin1Char('\n'); };
    if (value.size() > 2 && spaceAt(0) && spaceAt(value.size() - 1) && !value.trimmed().isEmpty()) value = value.mid(1, value.size() - 2);
    QList<int> runs;
    for (int i = 0; i < value.size();) {
        if (value.at(i) != QLatin1Char('`')) {
            ++i;
            continue;
        }
        int run = 0;
        while (i < value.size() && value.at(i) == QLatin1Char('`')) ++run, ++i;
        runs << run;
    }
    int count = 1;
    while (runs.contains(count)) ++count;
    const bool padded = value.startsWith(QLatin1Char('`')) || value.endsWith(QLatin1Char('`'))
        || (value.startsWith(QLatin1Char(' ')) && value.endsWith(QLatin1Char(' ')) && !value.trimmed().isEmpty());
    const QString ticks(count, QLatin1Char('`')), pad = padded ? QStringLiteral(" ") : QString();
    return ticks + pad + value + pad + ticks;
}

// Pairs the runs of * and _ as CommonMark does, each pair holding what lies between.
void pair(std::list<Inline> &line)
{
    for (auto closer = line.begin(); closer != line.end();) {
        if (closer->type != Inline::Delimiter || !closer->closes || !closer->count) {
            ++closer;
            continue;
        }
        auto opener = closer;
        bool found = false;
        while (opener != line.begin()) {
            --opener;
            if (opener->type != Inline::Delimiter || opener->mark != closer->mark || !opener->opens || !opener->count) continue;
            // A run that both opens and closes pairs only where the two lengths are not a multiple of three together.
            if ((opener->closes || closer->opens) && (opener->run + closer->run) % 3 == 0 && !(opener->run % 3 == 0 && closer->run % 3 == 0)) continue;
            found = true;
            break;
        }
        if (!found) {
            ++closer;
            continue;
        }
        const int used = opener->count >= 2 && closer->count >= 2 ? 2 : 1;
        Inline node;
        node.type = used == 2 ? Inline::Strong : Inline::Emphasis;
        node.children.splice(node.children.end(), line, std::next(opener), closer);
        opener->count -= used;
        closer->count -= used;
        line.insert(closer, std::move(node));
        if (!opener->count) line.erase(opener);
        if (!closer->count) closer = line.erase(closer);
    }
}

std::list<Inline> tokens(const QString &raw, QChar before, QChar after)
{
    static const QRegularExpression angle(QStringLiteral(
        "\\G<(?:[A-Za-z][A-Za-z0-9+.-]{1,31}:[^\\s<>]*|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?"
        "|/?[A-Za-z][A-Za-z0-9-]*(?:\\s+[^<>]*?)?\\s*/?|!--[\\s\\S]*?--|\\?[\\s\\S]*?\\?|![A-Za-z][^>]*)>"));
    static const QRegularExpression address(QStringLiteral("\\Ghttps?://[^\\s<]+"));
    std::list<Inline> line;
    QString text;
    const auto flush = [&] {
        if (text.isEmpty()) return;
        Inline word;
        word.text = text;
        line.push_back(word);
        text.clear();
    };
    const int size = raw.size();
    for (int i = 0; i < size;) {
        const QChar c = raw.at(i);
        if (c == QLatin1Char('\\') && i + 1 < size && asciiMark(raw.at(i + 1))) {
            text += raw.mid(i, 2);
            i += 2;
        } else if (c == QLatin1Char('`')) {
            int run = 1;
            while (i + run < size && raw.at(i + run) == QLatin1Char('`')) ++run;
            int close = -1;
            for (int next = raw.indexOf(QLatin1Char('`'), i + run); next >= 0;) {
                int length = 1;
                while (next + length < size && raw.at(next + length) == QLatin1Char('`')) ++length;
                if (length == run) {
                    close = next;
                    break;
                }
                next = raw.indexOf(QLatin1Char('`'), next + length);
            }
            if (close < 0) {
                text += raw.mid(i, run);
                i += run;
                continue;
            }
            flush();
            Inline code;
            code.type = Inline::Code;
            code.text = raw.mid(i + run, close - i - run);
            line.push_back(code);
            i = close + run;
        } else if (c == QLatin1Char('h') && (i == 0 || !raw.at(i - 1).isLetterOrNumber()) && address.match(raw, i).hasMatch()) {
            // A web address as typed is a link, not words: its * and _ are its own.
            QString url = address.match(raw, i).captured();
            static const QRegularExpression trailing(QStringLiteral("[?!.,:*_~'\"]+$"));
            url.remove(trailing);
            while (url.endsWith(QLatin1Char(')')) && url.count(QLatin1Char(')')) > url.count(QLatin1Char('('))) url.chop(1);
            flush();
            Inline link;
            link.type = Inline::Raw;
            link.text = url;
            line.push_back(link);
            i += url.size();
        } else if (c == QLatin1Char('<')) {
            const auto match = angle.match(raw, i);
            if (!match.hasMatch()) {
                text += c;
                ++i;
                continue;
            }
            flush();
            Inline html;
            html.type = Inline::Raw;
            html.text = match.captured();
            line.push_back(html);
            i = match.capturedEnd();
        } else if (c == QLatin1Char('[') || (c == QLatin1Char('!') && i + 1 < size && raw.at(i + 1) == QLatin1Char('['))) {
            const bool image = c == QLatin1Char('!');
            const int open = i + (image ? 1 : 0);
            // The "]" that closes it, past what is nested, escaped, or code.
            int close = -1, depth = 0;
            for (int at = open + 1; at < size; ++at) {
                const QChar d = raw.at(at);
                if (d == QLatin1Char('\\')) ++at;
                else if (d == QLatin1Char('`')) {
                    int run = 1;
                    while (at + run < size && raw.at(at + run) == QLatin1Char('`')) ++run;
                    const int end = raw.indexOf(QString(run, QLatin1Char('`')), at + run);
                    at = end < 0 ? at + run - 1 : end + run - 1;
                } else if (d == QLatin1Char('[')) ++depth;
                else if (d == QLatin1Char(']')) {
                    if (!depth) {
                        close = at;
                        break;
                    }
                    --depth;
                }
            }
            Inline link;
            link.type = Inline::Link;
            link.image = image;
            int end = -1;
            if (close >= 0 && close + 1 < size && raw.at(close + 1) == QLatin1Char('(')) end = destination(raw, close + 1, image, &link.tail);
            if (end < 0 && close >= 0 && close + 1 < size && raw.at(close + 1) == QLatin1Char('[') && raw.mid(open, 2) != QLatin1String("[^")) {
                // A reference: its label stays as written.
                const int label = raw.indexOf(QLatin1Char(']'), close + 2);
                if (label >= 0 && !raw.mid(close + 2, label - close - 2).contains(QLatin1Char('['))) {
                    link.tail = raw.mid(close, label - close + 1);
                    end = label + 1;
                }
            }
            const QString inner = close >= 0 ? raw.mid(open + 1, close - open - 1) : QString();
            if (end >= 0 && !image) {
                link.children = tokens(inner, QLatin1Char('['), QLatin1Char(']'));
                // A link holds no link: the inner one is the link.
                for (const Inline &child : link.children)
                    if (child.type == Inline::Link && !child.image) end = -1;
            }
            if (end < 0) {
                text += raw.mid(i, open - i + 1);
                i = open + 1;
                continue;
            }
            flush();
            link.text = image ? QStringLiteral("![") + inner : QStringLiteral("[");
            line.push_back(std::move(link));
            i = end;
        } else if (c == QLatin1Char('~') && raw.mid(i, 2) == QLatin1String("~~") && raw.mid(i, 3) != QLatin1String("~~~")
                   && i + 2 < size && !isSpace(raw.at(i + 2))) {
            // Struck text: from "~~" to the next "~~" that ends a word.
            int close = raw.indexOf(QStringLiteral("~~"), i + 3);
            while (close >= 0 && isSpace(raw.at(close - 1))) close = raw.indexOf(QStringLiteral("~~"), close + 1);
            if (close < 0) {
                text += raw.mid(i, 2);
                i += 2;
                continue;
            }
            flush();
            Inline struck;
            struck.type = Inline::Struck;
            struck.children = tokens(raw.mid(i + 2, close - i - 2), QLatin1Char('~'), QLatin1Char('~'));
            line.push_back(std::move(struck));
            i = close + 2;
        } else if (c == QLatin1Char('*') || c == QLatin1Char('_')) {
            int run = 1;
            while (i + run < size && raw.at(i + run) == c) ++run;
            const QChar prev = i > 0 ? raw.at(i - 1) : before, next = i + run < size ? raw.at(i + run) : after;
            const bool left = !isSpace(next) && (!isMark(next) || isSpace(prev) || isMark(prev));
            const bool right = !isSpace(prev) && (!isMark(prev) || isSpace(next) || isMark(next));
            flush();
            Inline delimiter;
            delimiter.type = Inline::Delimiter;
            delimiter.mark = c;
            delimiter.count = delimiter.run = run;
            delimiter.opens = c == QLatin1Char('*') ? left : left && (!right || isMark(prev));
            delimiter.closes = c == QLatin1Char('*') ? right : right && (!left || isMark(next));
            line.push_back(delimiter);
            i += run;
        } else if (c == QLatin1Char(' ') || c == QLatin1Char('\t') || c == QLatin1Char('\n')) {
            int end = i;
            while (end < size && (raw.at(end) == QLatin1Char(' ') || raw.at(end) == QLatin1Char('\t') || raw.at(end) == QLatin1Char('\n'))) ++end;
            const QString gap = raw.mid(i, end - i);
            flush();
            Inline space;
            const int feed = gap.indexOf(QLatin1Char('\n'));
            space.type = feed < 0 ? Inline::Space : feed >= 2 && gap.left(feed).count(QLatin1Char(' ')) == feed ? Inline::Break : Inline::Newline;
            line.push_back(space);
            i = end;
        } else {
            text += c;
            ++i;
        }
    }
    flush();
    pair(line);
    return line;
}

QString written(const std::list<Inline> &line, bool emphasized)
{
    // A word, read where it stands against emphasis: one that ends (or begins) in no mark.
    const auto wordy = [](const Inline &node, bool last) {
        if (node.type != Inline::Text || node.text.isEmpty()) return false;
        const QChar c = last ? node.text.at(node.text.size() - 1) : node.text.at(0);
        return !c.isPunct();
    };
    static const QRegularExpression marker(QStringLiteral("^(?:>.*|[*+-]|#{1,6}|\\d+[).])$"));
    QString out;
    for (auto it = line.begin(); it != line.end(); ++it) {
        const auto next = std::next(it);
        switch (it->type) {
        case Inline::Text:
            // A line of "=" under words would make them a heading: where it is only a line, it says so.
            if (it != line.begin() && std::prev(it)->type == Inline::Newline && it->text.count(QLatin1Char('=')) == it->text.size()
                    && (next == line.end() || next->type == Inline::Newline) && !out.endsWith(QStringLiteral("\\\n"))) out += QLatin1Char('\\');
            out += it->text;
            break;
        case Inline::Raw: out += it->text; break;
        case Inline::Delimiter: out += QString(it->count, it->mark); break;
        case Inline::Space: out += QLatin1Char(' '); break;
        // A line that would begin as a block's mark does is kept on the line before
        // (but after a backslash, which breaks the line).
        case Inline::Newline:
            out += next != line.end() && !out.endsWith(QLatin1Char('\\')) && ((next->type == Inline::Text && marker.match(next->text).hasMatch())
                || (next->type == Inline::Delimiter && next->count == 1 && next->mark == QLatin1Char('*'))) ? QLatin1Char(' ') : QLatin1Char('\n');
            break;
        case Inline::Break: out += QStringLiteral("  ") + Keep + QLatin1Char('\n'); break;
        case Inline::Code: out += codeSpan(it->text); break;
        case Inline::Link: out += it->text + (it->image ? QString() : written(it->children, emphasized)) + it->tail; break;
        case Inline::Strong: out += QStringLiteral("**") + written(it->children, emphasized) + QStringLiteral("**"); break;
        case Inline::Struck: out += QStringLiteral("~~") + written(it->children, emphasized) + QStringLiteral("~~"); break;
        case Inline::Emphasis: {
            // "_" reads as emphasis only between words' edges: "*" within a word, and within emphasis.
            const bool star = emphasized || (it != line.begin() && wordy(*std::prev(it), true)) || (next != line.end() && wordy(*next, false));
            const QChar mark = star ? QLatin1Char('*') : QLatin1Char('_');
            out += mark + written(it->children, true) + mark;
            break;
        }
        }
    }
    return out;
}

// A paragraph's (or a heading's, a cell's) words as Prettier writes them.
QString inlined(const QStringList &lines)
{
    QStringList kept;
    for (int i = 0; i < lines.size(); ++i) kept << (i + 1 < lines.size() ? trimmedLeft(lines.at(i)) : trimmedLeft(lines.at(i)).trimmed());
    QString raw = kept.join(QLatin1Char('\n'));
    while (raw.endsWith(QLatin1Char('\n')) || raw.endsWith(QLatin1Char(' '))) raw.chop(1);
    return written(tokens(raw, QLatin1Char(' '), QLatin1Char(' ')), false);
}

// ---------------------------------------------------------------- writing

// How wide a cell's text stands in a fixed-width face.
int widthOf(const QString &text)
{
    int width = 0;
    const auto points = text.toUcs4();
    for (const char32_t c : points) {
        const auto category = QChar::category(c);
        if (category == QChar::Mark_NonSpacing || category == QChar::Mark_Enclosing || category == QChar::Other_Format) continue;
        const bool wide = (c >= 0x1100 && c <= 0x115F) || (c >= 0x2E80 && c <= 0xA4CF) || (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0xF900 && c <= 0xFAFF)
            || (c >= 0xFE30 && c <= 0xFE4F) || (c >= 0xFF00 && c <= 0xFF60) || (c >= 0xFFE0 && c <= 0xFFE6) || (c >= 0x1F300 && c <= 0x1FAFF)
            || (c >= 0x20000 && c <= 0x3FFFD);
        width += wide ? 2 : 1;
    }
    return width;
}

QStringList tableLines(const Node &table)
{
    QList<QStringList> grid;
    for (int row = 0; row < table.lines.size(); ++row) {
        QStringList found = cells(table.lines.at(row));
        if (row != 1)
            for (QString &cell : found) cell = inlined({cell});
        grid << found;
    }
    const QStringList aligns = grid.at(1);
    const int columns = aligns.size();
    // A row may have more cells than the header: they are kept, in columns of their own.
    QList<int> widths;
    for (int row = 0; row < grid.size(); ++row) {
        if (row == 1) continue;
        for (int column = 0; column < grid[row].size(); ++column) {
            if (column >= widths.size()) widths << 3;
            widths[column] = std::max(widths[column], widthOf(grid[row][column]));
        }
    }
    const auto align = [&](int column) {
        const QString mark = column < columns ? aligns.at(column) : QString();
        const bool left = mark.startsWith(QLatin1Char(':')), right = mark.endsWith(QLatin1Char(':'));
        return left && right ? 'c' : right ? 'r' : left ? 'l' : ' ';
    };
    QStringList out;
    for (int row = 0; row < grid.size(); ++row) {
        QStringList parts;
        for (int column = 0; column < (row == 1 ? columns : int(grid[row].size())); ++column) {
            const char side = align(column);
            if (row == 1) {
                parts << (side == 'c' || side == 'l' ? QStringLiteral(":") : QStringLiteral("-")) + QString(widths[column] - 2, QLatin1Char('-'))
                    + (side == 'c' || side == 'r' ? QStringLiteral(":") : QStringLiteral("-"));
                continue;
            }
            const QString &cell = grid[row][column];
            const int room = widths[column] - widthOf(cell);
            const int lead = side == 'r' ? room : side == 'c' ? room / 2 : 0;
            parts << QString(lead, QLatin1Char(' ')) + cell + QString(room - lead, QLatin1Char(' '));
        }
        out << QStringLiteral("| ") + parts.join(QStringLiteral(" | ")) + QStringLiteral(" |");
    }
    return out;
}

QStringList blocks(const Node &parent);

QStringList listLines(const Node &list, int sibling)
{
    const auto &items = list.children;
    const int start = items.front()->number;
    // Numbered 1, 1, 1 (or 0, 1, 1), a list stays so: it reads the same, and a line added changes one line.
    const int second = items.size() > 1 ? items[1]->number : -1;
    const bool same = list.ordered && items.size() > 1 && (start == 0 && items.size() > 2 ? second == 1 && items[2]->number == 1 : second == 1);
    // A list whose text stands on a tab stop keeps the room after its marker that puts it there.
    const auto column = [](const Node &item) { return item.children.empty() ? -1 : item.content; };
    bool aligned = false;
    if (list.ordered) {
        const Node &first = *items.front();
        const int firstColumn = column(first);
        if (first.spaces > 1) aligned = true;
        else if (firstColumn < 0) aligned = false;
        else if (items.size() == 1) aligned = firstColumn % 2 == 0;
        else if (firstColumn != column(*items[1])) aligned = false;
        else aligned = firstColumn % 2 == 0 || items[1]->spaces > 1;
    }
    QStringList out;
    for (int i = 0; i < int(items.size()); ++i) {
        const Node &item = *items[i];
        QString prefix = list.ordered ? QString::number(i == 0 ? start : same ? 1 : start + i) + (sibling % 2 ? QStringLiteral(") ") : QStringLiteral(". "))
            : sibling % 2 ? QStringLiteral("* ") : QStringLiteral("- ");
        if (aligned && prefix.size() % 2) prefix += QLatin1Char(' ');
        if (i > 0 && items[i - 1]->loose()) out << QString();
        const QString task = item.task == 1 ? QStringLiteral("[x] ") : item.task == 0 ? QStringLiteral("[ ] ") : QString();
        const QString indent(prefix.size(), QLatin1Char(' '));
        // Its first block's further lines stand under its words, past a task's box.
        const int firstLines = item.children.empty() || item.children.front()->type == Node::List ? 0
            : item.children.front()->type == Node::Paragraph ? inlined(item.children.front()->lines).count(QLatin1Char('\n')) + 1 : 0;
        const QStringList body = blocks(item);
        if (body.isEmpty()) out << prefix + task;
        for (int row = 0; row < body.size(); ++row) {
            if (row == 0) out << prefix + task + body.at(row);
            else if (body.at(row).isEmpty()) out << QString();
            else out << indent + (row < firstLines ? QString(task.size(), QLatin1Char(' ')) : QString()) + body.at(row);
        }
    }
    return out;
}

QStringList blockLines(const Node &node, int sibling)
{
    QStringList out;
    switch (node.type) {
    case Node::Paragraph: return inlined(node.lines).split(QLatin1Char('\n'));
    case Node::Heading: {
        const QString title = inlined(node.lines);
        return {QString(node.level, QLatin1Char('#')) + (title.isEmpty() ? QString() : QLatin1Char(' ') + title)};
    }
    case Node::Setext: return inlined(node.lines).split(QLatin1Char('\n')) << node.underline;
    case Node::Rule: return {QStringLiteral("---")};
    case Node::Fence: {
        // Backticks, more than any run of them inside; tildes stay where the
        // words after the fence hold a backtick, which a backtick fence cannot.
        const QChar mark = node.info.contains(QLatin1Char('`')) ? QLatin1Char('~') : QLatin1Char('`');
        int longest = 0;
        for (const QString &line : node.lines) {
            int run = 0;
            for (const QChar c : line) {
                run = c == mark ? run + 1 : 0;
                longest = std::max(longest, run);
            }
        }
        const QString fence(std::max(3, longest + 1), mark);
        static const QRegularExpression gap(QStringLiteral("[ \\t]+"));
        const int space = node.info.indexOf(gap);
        out << fence + (space < 0 ? node.info : node.info.left(space) + QLatin1Char(' ') + node.info.mid(space).trimmed());
        for (const QString &line : node.lines) out << line;
        if (node.lines.isEmpty()) out << QString();
        return out << fence;
    }
    case Node::Indented:
        for (const QString &line : node.lines) out << (isBlank(line) ? QString() : QStringLiteral("    ") + line);
        return out;
    case Node::Html:
        // As written, the space at its lines' ends too, but its last line's.
        for (const QString &line : node.lines) out << line + Keep;
        if (!out.isEmpty()) out.last().chop(1);
        return out;
    case Node::Table: return tableLines(node);
    case Node::Definition: {
        QString line = QLatin1Char('[') + node.label + QStringLiteral("]: ") + (node.url.contains(QLatin1Char(' ')) ? QLatin1Char('<') + node.url + QLatin1Char('>') : node.url);
        if (!node.title.isEmpty()) {
            QString title = node.title;
            static const QRegularExpression escaped(QStringLiteral("\\\\(?=[\"')])"));
            title.remove(escaped);
            const QChar quote = title.count(QLatin1Char('"')) > title.count(QLatin1Char('\'')) ? QLatin1Char('\'') : QLatin1Char('"');
            line += QStringLiteral(" ") + quote + title.replace(quote, QStringLiteral("\\") + quote) + quote;
        }
        return {line};
    }
    case Node::Quote:
        for (const QString &line : blocks(node)) out << QStringLiteral("> ") + line;
        if (out.isEmpty()) out << QStringLiteral(">");
        return out;
    case Node::List: return listLines(node, sibling);
    case Node::Footnote: {
        const QStringList body = blocks(node);
        const QString label = QStringLiteral("[^") + node.label + QStringLiteral("]:");
        // Its first block goes on the label's line where it is one line long.
        const int firstLines = node.children.empty() ? 0 : blockLines(*node.children.front(), 0).size();
        if (firstLines == 1) out << label + QLatin1Char(' ') + body.first();
        else out << label;
        for (int row = firstLines == 1 ? 1 : 0; row < body.size(); ++row) out << (body.at(row).isEmpty() ? QString() : QStringLiteral("    ") + body.at(row));
        return out;
    }
    case Node::Root:
    case Node::Item: break;
    }
    return blocks(node);
}

// A container's blocks, a blank line between them but where Prettier sets none.
QStringList blocks(const Node &parent)
{
    QStringList out;
    const Node *before = nullptr;
    int sibling = -1;
    for (const auto &child : parent.children) {
        const Node &node = *child;
        // Lists back to back take turns with their marker, so they stay two.
        sibling = node.type == Node::List && before && before->type == Node::List && before->ordered == node.ordered ? sibling + 1 : 0;
        if (before) {
            int gap = 1;
            if (parent.type == Node::Item && (!parent.loose() || (node.type == Node::List && !node.blankBefore))) gap = 0;
            if (node.type == Node::Html && (before->type == Node::Html || before->type == Node::Paragraph) && !node.blankBefore) gap = 0;
            if (node.type == Node::Definition && before->type == Node::Definition) gap = 0;
            if (gap && before->type == Node::List && node.type == Node::Indented) gap = 2;
            for (; gap > 0; --gap) out << QString();
        }
        out += blockLines(node, sibling);
        before = &node;
    }
    return out;
}
}

// The lines written, as the page.
static QString finished(const QStringList &written)
{
    QStringList out;
    for (QString line : written) {
        // A hard break's two spaces stay; any other line ends at its last character.
        if (line.endsWith(Keep)) line.chop(1);
        else line = trimmedRight(line);
        out << line;
    }
    while (!out.isEmpty() && out.last().isEmpty()) out.removeLast();
    // The page ends its last line, and has nothing after it.
    return out.isEmpty() ? QString() : out.join(QLatin1Char('\n')) + QLatin1Char('\n');
}

QString MarkdownTidy::tidy(const QString &source)
{
    QString text = source;
    text.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
    text.replace(QLatin1Char('\r'), QLatin1Char('\n'));
    Parser parser;
    QStringList lines = text.split(QLatin1Char('\n'));
    // The page's last line end begins no line.
    if (lines.size() > 1 && lines.last().isEmpty()) lines.removeLast();
    // Front matter, between "---" lines at the page's top, is not Markdown: it stays as written.
    QStringList out;
    if (lines.first() == QLatin1String("---")) {
        const int end = lines.indexOf(QStringLiteral("---"), 1);
        if (end > 0) {
            for (int i = 0; i <= end; ++i) out << lines.takeFirst() + Keep;
            out << QString();
        }
    }
    for (const QString &line : std::as_const(lines)) parser.line(line);
    QStringList body = blocks(*parser.finish());
    if (body.isEmpty() && !out.isEmpty()) out.removeLast();
    out += body;
    return finished(out);
}
