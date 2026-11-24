#pragma once

#include <QString>

// A note's or the Desk's Markdown written the way Prettier writes it (the
// formatter most editors run, so a note reads the same cleaned up here or
// there). The page is read into its blocks as CommonMark reads them, with
// GitHub's tables and footnotes, then each is written the one way:
//
// - a blank line between blocks, and no more than one; a list's items stay
//   together or apart as they were typed;
// - "## Title" for a heading; "-" for a list's bullets and "1." for its
//   numbers, counted on from the first (a list numbered 1, 1, 1 stays so),
//   two lists back to back taking "*" and "1)" in turn so they stay two;
//   "> " for a quote's marks; "---" for a rule; fences of backticks;
// - "_emphasis_" (or "*" within a word) and "**strong**";
// - a table's columns padded to line up;
// - no space at a line's end but the two that break a line, and one line
//   end at the page's end.
//
// The words, their escapes, and code are left as typed (Prettier formats
// the code inside a fence it knows the language of; this does not).
// Tidying what is tidy changes nothing.
namespace MarkdownTidy {
QString tidy(const QString &text);
}
