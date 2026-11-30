---
name: omaword
description: Read, quote, and search the Bible, and read the user's own highlights, notes, tags, and study page, through OmaWord's command line. Use when the user asks what a passage says, wants a verse quoted or compared across versions, searches Scripture for words or a phrase, asks for cross-references, wants a passage opened in OmaWord, or asks about their marks, notes, tags, Desk, ribbon, or reading history. Triggers: Bible, Scripture, verse, passage, chapter, John 3:16, KJV, NET, BSB, cross-reference, omaword.
---

# OmaWord

OmaWord is the user's Bible reader. Its command line, `omaword`, reads the
versions they installed and their own marks without opening a window. Prefer
it to quoting Scripture from memory: it gives the exact words of the version
they read.

## Rules

- Quote Scripture from `omaword`, never from memory, and name the version.
- Read only. Never write to `~/.local/share/omaword/`, and never stop or
  restart OmaWord: the user may be reading in it.
- `omaword open` and `omaword lookup` show a window. Use them when the user
  asks to see a passage, not to read one yourself.
- Install, remove, or import a version only when the user asks you to.
- `omaword help` and `omaword help <command>` list every option; this page
  names the ones worth knowing.

## Passages

References are full or compact: `"John 3:16"`, `jn316`, `ps23` (a whole
chapter), `"Genesis 1:1-2:3"`. Most commands take several. `-t KJV` reads
another installed version, and `omaword versions list` names them (`*` marks
the one the user reads).

## Read

```sh
omaword quote jn316                    # a quotation, with its reference
omaword quote jn316 --plain            # the text alone
omaword quote rom828 --all             # in every installed version
omaword read ps23 --footnotes          # as the reader lays it out
omaword books list                     # the version's books
omaword books outline John             # a book's section headings
```

## Find

```sh
omaword search living water            # verses holding every word
omaword search '"the word became flesh"' --all
omaword search '/lov(e|ed) the world/' # a regular expression
omaword search shepherd --in ot --in John --limit 0
omaword refs jn316 --quote             # cross-references, tagged alike
```

## The user's own study

```sh
omaword marks list                     # highlights, notes, and tags
omaword marks list --tag grace --all   # with a tag, in every version
omaword marks list shepherd --notes    # notes mentioning a word
omaword marks show "Romans 8"          # the marks on a passage, notes whole
omaword tags list                      # their tags, with counts
omaword desk show                      # the Desk, their Markdown study page
omaword ribbon show                    # the reading place they keep
omaword history list                   # the passages they visited
```

## Show the user

```sh
omaword open "Romans 8" --here         # in the window they were reading
omaword link jn316                     # an omaword: link, for notes and docs
```

## Output

- `--json` prints structured output on `read`, `quote`, `refs`, `search`,
  `books`, `marks`, `tags`, `history`, `ribbon`, and `versions`.
- The exit status is 0 on success, 1 when nothing matches or the passage or
  version is unknown, and 2 for a usage error. Errors go to standard error.
- When no version is installed, say so: the user adds one in OmaWord.
