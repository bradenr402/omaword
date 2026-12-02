.pragma library

// One type scale for the reader page, in steps of the body text (Text size ×
// system scale): every size and the page's spacing are multiples of it, in
// every layout, so they grow and shrink together.
var title = 2.2          // the book's name in a chapter header
var description = 0.9    // the version's description of the book under it, italic
var descriptionAbove = 0.3
var chapterLabel = 0.62  // "CHAPTER 3", letterspaced capitals
var chapterLabelAbove = 1
var titleBelow = 1.33    // space under a chapter header
var heading = 0.8        // section headings: letterspaced small capitals, muted
var note = 0.8           // margin notes
var number = 0.56        // verse numbers in the Verse layout
var mark = 0.55          // footnote marks
var headingAbove = 1     // space above a section heading
var headingBelow = 0.67  // and below it
var poetryIndent = 1.25  // per poetry level; wrapped lines hang one more
// The column's measure, in widths of the digit zero (CSS "ch").
var measure = 66

function size(body, step) { return Math.max(1, Math.round(body * step)) }
