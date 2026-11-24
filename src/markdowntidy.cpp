#include "markdowntidy.h"

#include <QHash>
#include <QList>
#include <QRegularExpression>
#include <QStringList>

namespace {
enum Kind { Blank, Paragraph, Heading, Rule, Item, Quote, Code, Fence, Row };
struct Line {
    QString text;
    Kind kind = Paragraph;
    // Stands apart: a blank line before it, after it.
    bool before = false, after = false;
    // Inside a fence: as typed, its blank lines too.
    bool raw = false;
};

QString trimmedRight(const QString &text)
{
    int end = text.size();
    while (end > 0 && (text.at(end - 1) == QLatin1Char(' ') || text.at(end - 1) == QLatin1Char('\t'))) --end;
    return text.left(end);
}
int indentOf(const QString &text)
{
    int width = 0;
    for (const QChar c : text) {
        if (c == QLatin1Char(' ')) ++width;
        else if (c == QLatin1Char('\t')) width += 4 - width % 4;
        else break;
    }
    return width;
}

const QRegularExpression &ruleLine()
{
    static const QRegularExpression rule(QStringLiteral("^ {0,3}([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$"));
    return rule;
}
const QRegularExpression &itemLine()
{
    static const QRegularExpression item(QStringLiteral("^([ \\t]*)([-+*]|(\\d{1,9})([.)]))(?:[ \\t]+(.*))?$"));
    return item;
}

// A line's own marks set evenly: a heading's, a rule's, a list item's.
// `numbers` holds each ordered list's last number by its indent; none inside
// a quote, where a list keeps the numbers it has.
QString even(const QString &line, bool listed, QHash<int, int> *numbers, Kind *kind)
{
    *kind = Paragraph;
    const int indent = indentOf(line);
    if (indent <= 3) {
        static const QRegularExpression heading(QStringLiteral("^ {0,3}(#{1,6})(?:[ \\t]+(.*))?$"));
        if (const auto match = heading.match(line); match.hasMatch()) {
            *kind = Heading;
            // Without the hashes some close a heading with.
            static const QRegularExpression closing(QStringLiteral("(?:^|[ \\t]+)#+$"));
            const QString title = match.captured(2).trimmed().remove(closing).trimmed();
            return title.isEmpty() ? match.captured(1) : match.captured(1) + QLatin1Char(' ') + title;
        }
        if (ruleLine().match(line).hasMatch()) {
            *kind = Rule;
            return QStringLiteral("---");
        }
    }
    // Four spaces in is code, unless a list above makes it a nested item.
    if (indent > 3 && !listed) {
        *kind = Code;
        return line;
    }
    if (const auto match = itemLine().match(line); match.hasMatch()) {
        *kind = Item;
        QString marker = QStringLiteral("-");
        if (!match.captured(3).isEmpty()) {
            int number = match.captured(3).toInt();
            if (numbers) {
                numbers->removeIf([indent](const std::pair<const int &, int &> &list) { return list.first > indent; });
                if (numbers->contains(indent)) number = numbers->value(indent) + 1;
                numbers->insert(indent, number);
            }
            marker = QString::number(number) + match.captured(4);
        } else if (numbers) {
            numbers->removeIf([indent](const std::pair<const int &, int &> &list) { return list.first >= indent; });
        }
        QString content = match.captured(5).trimmed();
        static const QRegularExpression task(QStringLiteral("^\\[([ xX])\\](?:[ \\t]+|$)"));
        if (const auto box = task.match(content); box.hasMatch())
            content = (box.captured(1) == QLatin1String(" ") ? QStringLiteral("[ ]") : QStringLiteral("[x]"))
                + (content.size() > box.capturedLength() ? QLatin1Char(' ') + content.mid(box.capturedLength()).trimmed() : QString());
        return match.captured(1) + marker + (content.isEmpty() ? QString() : QLatin1Char(' ') + content);
    }
    if (indent > 3) *kind = Code;
    return line;
}

// A table row's cells: split at each "|" that is neither escaped nor in code.
QStringList cells(const QString &row)
{
    QString text = row.trimmed();
    if (text.startsWith(QLatin1Char('|'))) text.remove(0, 1);
    QStringList found;
    QString cell;
    int code = 0;
    for (int i = 0; i < text.size(); ++i) {
        const QChar c = text.at(i);
        if (c == QLatin1Char('\\') && i + 1 < text.size()) {
            cell += c;
            cell += text.at(++i);
        } else if (c == QLatin1Char('`')) {
            int run = 1;
            while (i + run < text.size() && text.at(i + run) == QLatin1Char('`')) ++run;
            if (!code) code = run;
            else if (code == run) code = 0;
            cell += text.mid(i, run);
            i += run - 1;
        } else if (c == QLatin1Char('|') && !code) {
            found << cell.trimmed();
            cell.clear();
        } else cell += c;
    }
    if (!cell.trimmed().isEmpty() || !text.endsWith(QLatin1Char('|'))) found << cell.trimmed();
    return found;
}

// A table from its header on, its columns padded to their widest cell.
QStringList table(const QStringList &rows)
{
    QList<QStringList> grid;
    for (const QString &row : rows) grid << cells(row);
    int columns = 0;
    for (const auto &row : std::as_const(grid)) columns = std::max<int>(columns, row.size());
    QList<int> widths(columns, 3);
    for (int r = 0; r < grid.size(); ++r) {
        while (grid[r].size() < columns) grid[r] << QString();
        if (r == 1) continue;
        for (int c = 0; c < columns; ++c) widths[c] = std::max<int>(widths[c], grid[r][c].size());
    }
    QStringList out;
    for (int r = 0; r < grid.size(); ++r) {
        QString line = QStringLiteral("|");
        for (int c = 0; c < columns; ++c) {
            QString cell = grid[r][c];
            if (r == 1) {
                const bool left = cell.startsWith(QLatin1Char(':')), right = cell.endsWith(QLatin1Char(':')) && cell.size() > 1;
                cell = (left ? QStringLiteral(":") : QStringLiteral("-")) + QString(widths[c] - 2, QLatin1Char('-'))
                    + (right ? QStringLiteral(":") : QStringLiteral("-"));
            }
            line += QLatin1Char(' ') + cell.leftJustified(widths[c], QLatin1Char(' ')) + QStringLiteral(" |");
        }
        out << line;
    }
    return out;
}
}

QString MarkdownTidy::tidy(const QString &source)
{
    QString text = source;
    text.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
    text.replace(QLatin1Char('\r'), QLatin1Char('\n'));
    const QStringList lines = text.split(QLatin1Char('\n'));
    static const QRegularExpression opening(QStringLiteral("^ {0,3}(?:(`{3,})[^`]*|(~{3,}).*)$"));
    static const QRegularExpression closing(QStringLiteral("^ {0,3}(`{3,}|~{3,})\\s*$"));
    static const QRegularExpression quote(QStringLiteral("^ {0,3}((?:>[ \\t]?)+)(.*)$"));
    static const QRegularExpression underline(QStringLiteral("^ {0,3}(=+|-+)[ \\t]*$"));
    static const QRegularExpression delimiter(QStringLiteral("^\\s*\\|?\\s*:?-+:?\\s*(?:\\|\\s*:?-+:?\\s*)*\\|?\\s*$"));

    // Two spaces at a line's end break the line: kept where a line follows.
    const auto breaks = [&lines](int i) {
        return lines.at(i).endsWith(QStringLiteral("  ")) && i + 1 < lines.size() && !lines.at(i + 1).trimmed().isEmpty();
    };
    QList<Line> set;
    QHash<int, int> numbers;
    bool listed = false;
    QChar fence;
    int fenceLength = 0;
    for (int i = 0; i < lines.size(); ++i) {
        const QString &typed = lines.at(i);
        // Inside a fence: as typed, to the fence that closes it.
        if (fenceLength) {
            const auto close = closing.match(typed);
            const bool closes = close.hasMatch() && close.capturedLength(1) >= fenceLength && close.captured(1).at(0) == fence;
            set.append({closes ? trimmedRight(typed) : typed, Fence, false, closes, true});
            if (closes) fenceLength = 0;
            continue;
        }
        QString line = trimmedRight(typed);
        if (line.isEmpty()) {
            set.append({QString(), Blank});
            continue;
        }
        if (const auto open = opening.match(line); open.hasMatch() && (indentOf(line) <= 3)) {
            fence = open.capturedLength(2) > 0 ? QLatin1Char('~') : QLatin1Char('`');
            fenceLength = std::max(open.capturedLength(1), open.capturedLength(2));
            set.append({line, Fence, true, false, true});
            numbers.clear();
            listed = false;
            continue;
        }
        // A quote: each level's mark and a space, then the line set evenly.
        if (const auto marks = quote.match(line); marks.hasMatch()) {
            const int depth = marks.captured(1).count(QLatin1Char('>'));
            Kind inner;
            const QString body = even(marks.captured(2), false, nullptr, &inner);
            QString prefix;
            for (int level = 0; level < depth; ++level) prefix += QStringLiteral("> ");
            set.append({body.isEmpty() ? trimmedRight(prefix) : prefix + body + (breaks(i) && inner != Heading && inner != Rule ? QStringLiteral("  ") : QString()), Quote});
            numbers.clear();
            listed = false;
            continue;
        }
        const Kind above = set.isEmpty() ? Blank : set.last().kind;
        // "Title" over "===" or "---" is a heading: written as one. Under
        // more lines than one the line stays, as the heading's mark it is.
        if (const auto under = underline.match(line); under.hasMatch() && above == Paragraph && !listed) {
            const bool alone = set.size() < 2 || set.at(set.size() - 2).kind != Paragraph;
            if (alone) {
                set.last() = {(under.captured(1).at(0) == QLatin1Char('=') ? QStringLiteral("# ") : QStringLiteral("## ")) + set.last().text.trimmed(),
                              Heading, true, true};
                continue;
            }
            set.append({line, Paragraph});
            continue;
        }
        // A table: its header, the row of dashes under it, and its rows.
        if (!listed && indentOf(line) <= 3 && line.contains(QLatin1Char('|')) && i + 1 < lines.size()
                && lines.at(i + 1).contains(QLatin1Char('-')) && delimiter.match(lines.at(i + 1)).hasMatch()
                && cells(line).size() == cells(lines.at(i + 1)).size()) {
            QStringList rows{line, lines.at(i + 1)};
            int next = i + 2;
            while (next < lines.size() && !lines.at(next).trimmed().isEmpty() && lines.at(next).contains(QLatin1Char('|'))) rows << lines.at(next++);
            const QStringList padded = table(rows);
            for (int row = 0; row < padded.size(); ++row) set.append({padded.at(row), Row, row == 0, row == padded.size() - 1});
            i = next - 1;
            numbers.clear();
            continue;
        }
        Kind kind;
        QString evened = even(line, listed, &numbers, &kind);
        if (kind == Item) listed = true;
        else if (indentOf(line) < 2) {
            listed = false;
            numbers.clear();
        }
        if (kind != Heading && kind != Rule && breaks(i)) evened += QStringLiteral("  ");
        set.append({evened, kind, kind == Heading || kind == Rule, kind == Heading || kind == Rule});
    }

    // One blank line between blocks, and around those that stand apart.
    QStringList out;
    bool apart = false;
    for (const Line &line : std::as_const(set)) {
        const bool blank = line.kind == Blank && !line.raw;
        if (blank) {
            if (!out.isEmpty() && !out.last().isEmpty()) out << QString();
            apart = false;
            continue;
        }
        if ((line.before || apart) && !out.isEmpty() && !out.last().isEmpty()) out << QString();
        out << line.text;
        apart = line.after;
    }
    while (!out.isEmpty() && out.last().isEmpty()) out.removeLast();
    // A page that ends its last line keeps that one line end (the Desk's quotations do).
    return out.join(QLatin1Char('\n')) + (!out.isEmpty() && text.endsWith(QLatin1Char('\n')) ? QStringLiteral("\n") : QString());
}
