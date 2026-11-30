#pragma once

#include <QList>
#include <QString>

// How one version's wording of a passage differs from another's, word by word
// (Compare marks the words a version does not share with the one you read).
namespace TextDiff {
struct Span {
    int start = 0, length = 0;
    bool operator==(const Span &o) const { return start == o.start && length == o.length; }
};
// The words of `text` that are not `base`'s, as UTF-16 spans of `text`: the
// ones outside the longest run of words the two share in order, compared
// without case or the punctuation around a word. False, with nothing, when
// either has more than `limit` words: the comparison grows with their product.
bool differing(const QString &base, const QString &text, QList<Span> *spans, int limit = 1500);
}
