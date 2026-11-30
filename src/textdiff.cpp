#include "textdiff.h"

#include <QStringList>
#include <QVector>
#include <algorithm>

namespace TextDiff {
namespace {
struct Word { QString key; Span span; };
// A text's words: each run without a space, less the punctuation around it,
// case folded and with a typographic apostrophe as a plain one. Punctuation
// alone (a dash between spaces) is no word.
QList<Word> words(const QString &text)
{
    QList<Word> list;
    for (int i = 0; i < text.size(); ) {
        while (i < text.size() && text[i].isSpace()) ++i;
        int end = i;
        while (end < text.size() && !text[end].isSpace()) ++end;
        int first = i, last = end;
        while (first < last && !text[first].isLetterOrNumber()) ++first;
        while (last > first && !text[last - 1].isLetterOrNumber()) --last;
        if (last > first)
            list.append({text.mid(first, last - first).toCaseFolded().replace(QChar(0x2019), QChar('\'')), {first, last - first}});
        i = end;
    }
    return list;
}
}

bool differing(const QString &base, const QString &text, QList<Span> *spans, int limit)
{
    spans->clear();
    const auto a = words(base), b = words(text);
    if (a.size() > limit || b.size() > limit) return false;
    // The words both open and close with are shared; the table is the rest's.
    int head = 0;
    while (head < a.size() && head < b.size() && a[head].key == b[head].key) ++head;
    int tail = 0;
    while (tail < a.size() - head && tail < b.size() - head && a[a.size() - 1 - tail].key == b[b.size() - 1 - tail].key) ++tail;
    const int n = int(a.size()) - head - tail, m = int(b.size()) - head - tail;
    // longest[i][j]: the most words a's from i and b's from j share in order.
    const auto at = [&](int i, int j) { return size_t(i) * size_t(m + 1) + size_t(j); };
    QVector<quint16> longest(qsizetype(size_t(n + 1) * size_t(m + 1)), 0);
    for (int i = n - 1; i >= 0; --i)
        for (int j = m - 1; j >= 0; --j)
            longest[at(i, j)] = a[head + i].key == b[head + j].key ? longest[at(i + 1, j + 1)] + 1
                                                                 : std::max(longest[at(i + 1, j)], longest[at(i, j + 1)]);
    for (int i = 0, j = 0; j < m; ) {
        if (i < n && a[head + i].key == b[head + j].key) { ++i; ++j; }
        else if (i < n && longest[at(i + 1, j)] >= longest[at(i, j + 1)]) ++i;
        else spans->append(b[head + j++].span);
    }
    return true;
}
}
