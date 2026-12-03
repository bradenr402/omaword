# OmaWord

[![Built for Omarchy: App](https://raw.githubusercontent.com/tcballard/omarchy-badges/75975e5b5bf75e7ede3764bcd2950046f7abfe2c/badges/v1/omarchy-app.svg)](https://github.com/tcballard/omarchy-badges)

A minimal, keyboard-first Bible reader built with Qt Quick and C++ that follows your Omarchy theme, system font, and desktop corners. Read offline, highlight and tag passages, and keep Markdown notes alongside the text.

![OmaWord reading John 1, with a highlighted passage, the verse read carrying a note, and the ribbon on Proverbs 6](screenshots/reader.jpg)

<p>
  <img src="screenshots/notes.jpg" alt="Notes beside the text: a note in Markdown being written on John 1:6" width="49%">
  <img src="screenshots/desk.jpg" alt="The Desk: a Markdown study page beside Proverbs 6, where the ribbon is" width="49%">
  <img src="screenshots/marks.jpg" alt="Marks in a light theme: every highlight, tag, and note, in groups by book" width="49%">
  <img src="screenshots/beside.jpg" alt="Genesis 1 in three versions beside each other, each column named at its top" width="49%">
  <img src="screenshots/palette.jpg" alt="The passage palette over the reader: the ribbon, recent passages, and books, with a preview of the passage at the cursor" width="49%">
  <img src="screenshots/search.jpg" alt="A search of the Bible for a word: the books with matches at the left, each result one line, and the complete verse below" width="49%">
  <img src="screenshots/words.jpg" alt="The Greek words of Acts 2:38 over the reader, each as written, as said, and as translated" width="49%">
  <img src="screenshots/focus.jpg" alt="Focus mode on Acts 2: the verse read at full strength, the rest of the chapter dimmed, and nothing else on screen" width="49%">
</p>
<p align="center">
  <img src="screenshots/lookup.jpg" alt="The lookup window showing John 3:16 over the desktop" width="49%">
</p>

Screenshots show the [NET](https://netbible.org) Bible®, quoted by permission (see [Credits](#credits)); the versions beside it are the Berean Standard Bible and the World English Bible, both in the public domain.

## Install

OmaWord is built for [Omarchy](https://omarchy.org) and assumes its Hyprland session, theme, and fonts.

```sh
sudo pacman -S --needed base-devel qt6-declarative libpipewire
git clone https://github.com/bradenr402/omaword.git
cd omaword
bin/build
bin/install
```

Launch **OmaWord** from the application launcher, or run `omaword`. Choose one of the versions it suggests (NET, KJV, ASV, BSB, WEB), or browse the rest of AO Lab's English Bibles in **Add version**, where you can also import AO standard complete JSON; after that, everything works offline. The searchable catalog is bundled; manual refreshes persist across restarts and updates. Other languages are discoverable but not yet supported.

To update, `git pull`, run `bin/build` and `bin/install` again, and launch OmaWord: the new build takes the running one's place and opens its readers again (if the previous build opens instead, close every OmaWord window).

## Shortcuts

- `j` `k` step through verses, `h` `l` through chapters, and `ctrl k` goes to any passage (`jn316` works).
- `shift V` selects verses and `v` characters (so does a drag), Vim style; `x` highlights (`2x` in green, `3x` cyan, `4x` red, and `1x` yellow again), `w` writes a note, `t` tags, `y` copies, and `u` undoes.
- `/` finds in the chapter, `ctrl /` searches the Bible, and `ctrl space` runs any command.
- `shift W` opens Notes, `shift M` lists your marks, `shift S` shows cross-references, `shift I` a commentary, and `d` adds the passage to the Desk, a study page (`shift D`); `tab` steps through the side panel's tabs.
- `s` shows the verse's Greek or Hebrew words, and `enter` there studies one: its meaning, and every verse with it.
- `shift R` places your ribbon and `r` returns to it; `[` and `]` step back and forward through the passages you jumped to.
- `f` dims all but the current verse, `alt b` shows the whole book, then the whole Bible, `alt c` changes how the cursor verse is shown, and `ctrl ,` opens Settings.
- `?` lists every key, searchable, the keys of the panel or dialog you opened it from first (`F1` while typing); `enter` there performs it.

<details>
<summary>Every key</summary>

<!-- shortcuts:start -->

Press `?` in the app for the full, searchable list; `enter` there performs the selected action.
Generated from the action catalog by `bin/shortcuts`; alternatives are separated by ·.

### Navigate

- `k` · `↑`: Previous verse
- `j` · `↓`: Next verse
- `4j`: Repeat a verse motion by a count
- `20gg`: Go to verse number
- `gg` · `home`: Select chapter beginning
- `shift G` · `end`: Select chapter end
- `ctrl u`: Previous 5 verses
- `ctrl d`: Next 5 verses
- `ctrl b` · `pgup`: Previous 10 verses
- `ctrl f` · `pgdn`: Next 10 verses
- `zz`: Center current verse
- `zt`: Scroll current verse to top
- `zb`: Scroll current verse to bottom
- `h` · `←`: Previous chapter
- `l` · `→`: Next chapter
- `gB`: Previous book
- `gb`: Next book
- `gc`: This book's chapters
- `{`: Previous heading or chapter top
- `}`: Next section heading
- `gM`: Previous mark (highlight, note, or tag)
- `gm`: Next mark (highlight, note, or tag)
- `gN`: Previous note
- `gn`: Next note
- `gT`: Previous tagged passage
- `gt`: Next tagged passage

### History

- `[`: Back to the previous jump
- `]` · `mouse forward`: Forward to the next jump
- `-`: Swap with the previous jump
- `shift R`: Place the ribbon here
- `r`: Back to the ribbon
- `ctrl shift R`: Remove the ribbon
- `mouse back`: Back a jump, back to the palette's books, or close the open panel

### Select

- `click`: Select verse
- `shift click`: Select a range
- `shift V`: Toggle verse selection
- `v`: Select characters (Vim charwise visual)
- `drag` · `double click`: Select the characters dragged over, or the word double clicked
- `h` · `l`: Characters: left, right (across verses)
- `w` · `b` · `e` · `ge`: Characters: by word
- `shift W` · `shift B` · `shift E`: Characters: by WORD (no spaces)
- `(` · `)`: Characters: by sentence
- `j` · `k`: Characters: by line
- `0` · `^` · `$`: Characters: line start, first ink, end
- `gg` · `shift G`: Characters: chapter start, end
- `iw` · `aw` · `is` · `as`: Characters: word, sentence objects
- `y` · `ctrl c`: Characters: copy quotation
- `shift Y` · `ctrl shift C`: Characters: copy plain text
- `esc`: Characters: leave
- `shift J` · `shift ↓`: Extend to next verse
- `shift K` · `shift ↑`: Extend to previous verse
- `o`: Swap the selection's ends
- `m`: Select the whole mark around the selection
- `gv`: Select the earlier range of verses again

### Search

- `/`: Find in chapter
- `n`: Next search match
- `shift N`: Previous search match
- `ctrl /`: Search Bible
- `alt a`: Bible search: every version or the one you read
- `ctrl ↓` · `ctrl ↑`: Bible search: next book, previous book

### Annotate

- `x`: Highlight selection
- `w`: Write a note
- `gi`: Write on in the note last written
- `t`: Tag passage
- `d`: Add to Desk
- `ctrl shift D`: Clean Desk
- `u` · `ctrl z`: Undo a mark, note, or tag change
- `ctrl shift Z` · `ctrl r`: Redo the change undone
- `ctrl t`: Manage tags
- `enter`: Manage tags: rename the chosen tag
- `delete`: Manage tags: delete a tag
- `ctrl m`: Manage tags: choose a tag to merge into
- `backspace`: Manage tags: back to the picker (empty filter)
- `[[`: Suggest a passage to link (in a note)
- `enter` · `]]`: Link the suggested passage (in a note)
- `alt enter`: Open the passage or web link at the cursor (in a note or the Desk)
- `ctrl click`: Open the passage or web link clicked (in a note or the Desk)
- `alt v`: Switch a note or the Desk between Write and Preview
- `alt f`: Clean up formatting (in a note or the Desk)
- `ctrl s`: Note or Desk changed in another window: save my draft
- `ctrl shift S`: Note or Desk changed in another window: use the saved text
- `ctrl ↓`: From a note to its Linked from list (esc returns)
- `esc`: Close a note or the Desk, the draft saved (its link suggestions first)
- `ctrl z` · `ctrl shift Z` · `ctrl y`: Undo, redo typing (in a note or the Desk)

### Copy

- `y` · `middle click`: Copy passage as quotation
- `ctrl c`: Copy selected text as quotation (else the passage)
- `shift Y`: Copy passage as plain text
- `gy`: Copy only the passage's reference
- `ctrl shift C`: Copy selected text as plain text (else the passage)
- `menu` · `shift F10` · `right click`: Open context menu

### Panels

- `shift W`: Notes panel
- `shift M`: Marks panel
- `shift D`: Open Desk
- `shift S`: See also panel
- `ctrl w`: Keyboard to the open side panel, or back to the text
- `tab` · `shift tab`: Next tab, previous tab
- `i`: Peek at the verse's footnotes
- `shift I`: Commentary panel
- `j` · `↓`: Commentary: next entry
- `k` · `↑`: Commentary: previous entry
- `gg` · `home`: Commentary: first entry
- `shift G` · `end`: Commentary: last entry
- `ctrl d`: Commentary: down half a page of its text
- `ctrl u`: Commentary: up half a page of its text
- `ctrl f` · `pgdn`: Commentary: down a page of its text
- `ctrl b` · `pgup`: Commentary: up a page of its text
- `h` · `l`: Commentary: previous, next commentary
- `enter`: Commentary: select the highlighted entry's verse
- `y`: Commentary: copy the highlighted entry
- `d`: Commentary: add the highlighted entry to the Desk
- `ctrl i`: Commentary: add or remove commentaries
- `s`: Peek at the verse's Greek or Hebrew words
- `enter`: Words: the highlighted word's definition and verses
- `backspace`: Words: back from a word to the verse's words
- `y`: Words: copy the highlighted word or verse
- `c`: Compare the selection across versions
- `o`: Compare: open the highlighted version beside
- `shift enter`: Open beside: the highlighted version in a window, following this one
- `delete`: Open beside: close the highlighted version's column

### Palettes and windows

- `enter`: Commentaries and words: install the highlighted one, or stop its download
- `delete`: Commentaries and words: remove the highlighted one
- `ctrl k`: Navigate to a passage
- `ctrl h`: History
- `ctrl space`: Open commands
- `space`: Resume last palette
- `ctrl ,`: Settings
- `ctrl v`: Switch version
- `shift C`: Open a version beside this one
- `?`: Keybindings
- `ctrl n`: New window
- `ctrl i`: Add version from Versions
- `ctrl enter`: Open the highlighted version beside this window (Versions)
- `enter`: Add version: install the highlighted version
- `shift enter`: Add version: its Details & Attribution
- `ctrl i`: Add version: import from a file
- `ctrl r`: Refresh the AO catalog (Add version)
- `backspace`: Back a step in Remove version (Versions)
- `ctrl shift I`: Re-import the highlighted version (Versions)
- `delete`: History: remove a passage
- `shift delete`: History: clear it

### Reading

- `f`: Focus mode
- `alt n`: Verse numbers
- `alt shift N`: Default verse numbers (In the text)
- `alt h`: Show headings
- `alt o`: Chapter outline
- `alt w`: Show notes in margin
- `alt j`: Highlight words of Jesus
- `alt l`: Layout
- `alt shift L`: Default layout (Paragraph)
- `alt b`: Span
- `alt shift B`: Default span (Chapter)
- `alt c`: Cursor verse
- `alt shift C`: Default cursor verse (Tint)
- `alt s`: Sound effects
- `alt m`: Animations
- `ctrl =`: Larger text
- `ctrl -`: Smaller text
- `ctrl 0`: Reset text size
- `ctrl alt =`: Increase line height
- `ctrl alt -`: Decrease line height
- `ctrl alt 0`: Reset line height
- `esc`: Dismiss current panel or selection

### Lists

- `j` · `↓`: Next item
- `k` · `↑`: Previous item
- `gg` · `home`: First item
- `shift G` · `end`: Last item
- `ctrl d`: Down 5 items
- `ctrl u`: Up 5 items
- `ctrl f` · `pgdn`: Down 10 items
- `ctrl b` · `pgup`: Up 10 items
- `enter`: Open item
- `y`: Copy item as quotation
- `shift Y`: Copy item as plain text
- `d`: Add item to Desk
- `delete` · `backspace`: Remove item
- `t`: Edit the item's tags (Marks, See also)
- `w`: Write the item's note in place (Marks)
- `/`: Filter the list, #name for a tag (Marks with more than 10 items, See also)

### Commands only

- Close the versions beside
- Add or remove commentaries and the original languages
- Add version
- Remove version
- Export your marks as Markdown
- Back up your marks
- Restore a backup of your marks
- Clear History
- Stop following the window beside
- Disable / Enable History
- About & Attribution

### Aliases

These also work, but stay out of the in-app list:

- `20G` (Go to verse number): Vim's go-to-line.
- `F6` (Keyboard to the open side panel, or back to the text): the desktop's key for moving between a window's panes.
- `ctrl shift P` (Open commands): the command palette key in VS Code and its kin.
- `F1` (Keybindings): the help key in most desktop apps.
- `ctrl +` (Larger text): the zoom-in key in most apps (shift = on many layouts).

<!-- shortcuts:end -->

</details>

Read in the Paragraph, Verse, or Block layout; **Aa** in the footer sets the text size and line height. Wide windows can add a chapter outline on the left and your notes in the right margin.

Bible search (`ctrl /`) finds the verses holding all your words, and "an exact phrase" even across verses; `alt a` searches every version you installed. A query in slashes (`/lov(e|ed) the/`) is a regular expression, as every find in the chapter (`/`) is. Case works as in Neovim, words and all: lowercase ignores it, a capital matches it, and `\c` / `\C` force either.

Notes are Markdown with passage links: `[[` suggests a passage, and `alt v` previews the note (an image shows as a link to it, so nothing loads from the web). **Marks** gathers every highlight, note, and tag; **See also** follows your reading with cross-references, parallel passages, and the passages you tagged alike. `c` compares a passage across your versions, the words each says otherwise standing out (`enter` there switches to one), and `shift C` opens another version beside yours: in a column of the same window while it has room for one (as many as fit), else in a window of its own, the versions scrolling together.

**Commentary** reads a commentary beside the text, following your reading, and `s` gives a verse's words in Greek or Hebrew with a brief lexicon. Neither comes with OmaWord: **Add…** there (or "Add or remove commentaries" in Commands) downloads Matthew Henry, Jamieson-Fausset-Brown, the Tyndale Open Study Notes, and others from AO Lab, and the Berean Standard Bible's interlinear, to keep on this device.

The **Desk** is one Markdown page shared by every window: `d` quotes the passage you read on it, with a link back, and you write around the quotations.

Bible versions, commentaries, marks, the Desk, and History stay on this device, in `~/.local/share/omaword/`. Marks' **⋯** menu and Settings back up your marks, restore them, and export them as Markdown.

## From a terminal

```sh
omaword "John 3:16"              # a new window at a passage
omaword open jn316 --here        # the window you were reading, at a passage
omaword lookup                   # look up a passage in a small window
omaword read ps23                # read a passage as the reader lays it out
omaword quote ps23 -t KJV        # print a passage as a quotation
omaword quote rom828 --all       # in every version you installed
omaword refs jn316               # its cross-references and passages tagged alike
omaword commentary jn316         # what an installed commentary says on it
omaword words jn316              # its Greek or Hebrew words (words find G0025: a word's verses)
omaword search "living water"    # search the version you read
omaword search grace --in nt     # only the New Testament (or ot, apocrypha, a book)
omaword link jn316               # print an omaword: link to a passage
omaword books outline John       # a book's section headings
omaword marks --tag grace        # your marks, as Marks filters them
omaword desk > study.md          # the Desk's Markdown
omaword versions install BSB     # a version from AO Lab (omaword catalog lists them)
```

Commands other than `open` and `lookup` run in the terminal without opening a window, and only `versions install`, `remove`, and `import` (and `commentaries` and `words install` and `remove`) change anything; a running OmaWord follows. `omaword skill install` teaches your coding agents (Claude Code, OpenCode) to read, quote, and search with these commands. Links like `omaword:John%203:16` (or `omaword:jn316?translation=KJV`) open where you were reading, from `xdg-open` or a browser. `omaword help` lists every command and `man omaword` has the manual; `bin/install` adds bash completion, and `omaword completion zsh` (or `fish`) prints the others.

`omaword lookup` suits a key binding; in Omarchy, add one, and a rule to float and center the window (it can be resized), to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + B", "Look up a passage", "omaword lookup")
o.window({ class = "^omaword$", title = "^Look up · OmaWord$" }, { float = true, center = true, no_anim = true })
```

## Requirements

- Omarchy (Hyprland on Arch Linux)
- `base-devel` (C++17 compiler, `make`, `pkg-config`) and `qmake6`, provided by `qt6-base`
- Qt 6: `qt6-base`, `qt6-declarative`, and `qt6-wayland`
- `fontconfig` and `libpipewire` (sound effects)

Omarchy already provides most of these; the install command above adds the rest.

## Credits

Bible text has its own copyright and attribution, shown in About & Attribution. The screenshots quote the NET Bible, under its own permission rather than the MIT license:

> Scripture quoted by permission. Quotations designated (NET) are from the NET Bible® copyright ©1996, 2019 by Biblical Studies Press, L.L.C. http://netbible.com All rights reserved.

Cross-references come from each version's source and from "Cross references" by [OpenBible.info](https://www.openbible.info/labs/cross-references/), licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) and converted for OmaWord (entries without positive votes dropped, duplicates merged); that data, `resources/crossrefs.bin`, stays under CC BY 4.0. The brief Greek and Hebrew lexicon is the Translators Brief lexicons of Extended Strongs, data created by [STEPBible.org](https://github.com/STEPBible/STEPBible-Data) based on work at Tyndale House Cambridge, licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) and converted for OmaWord (one entry a Strong's number, markup removed, the Hebrew definitions left out); `resources/lexicon.bin` stays under CC BY 4.0 too. Commentaries and the Berean Standard Bible's interlinear are downloaded from [AO Lab](https://helloao.org) when you add them, each under its own terms. The application code is [MIT licensed](LICENSE).

Found a problem or have an idea? [Open a GitHub issue](https://github.com/bradenr402/omaword/issues), or a pull request. Agent contributions are welcome. See [ARCHITECTURE.md](ARCHITECTURE.md), [tests/README.md](tests/README.md), and [AGENTS.md](AGENTS.md) for development.
