#pragma once

#include <QString>

// A note's or the Desk's Markdown set evenly, its meaning kept: one blank
// line between blocks and around headings, rules, tables, and fenced code;
// a heading as "## Title"; a list's bullets as "-" and its numbers counted
// on from its first; a quote's marks as "> "; a rule as "---"; a table's
// columns padded to line up; no space left at a line's end but the two that
// break a line, and at most one line end at the page's end. What is inside a fence, indented as code, or within a line
// (emphasis, links, the words themselves) is left as typed. Tidying what is
// tidy changes nothing.
namespace MarkdownTidy {
QString tidy(const QString &text);
}
