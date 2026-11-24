# Headings

Text right under a heading, with trailing spaces.  
##No space, so not a heading

## Closed with hashes

### Extra spaces inside

#### With _italic_, **bold**, `code`, and a [link](https://example.org)

Setext level one
================

Setext level two
----------------

Two lines of text
over a setext underline
---

Paragraphs
==========

A paragraph on one line.
A second line straight after, no blank line between.
A line ending in two spaces  
breaks here, and one ending in a backslash\
breaks here too.

Three blank lines came before this paragraph.
A line that starts with a tab.

# Emphasis

_italic_ and _italic_, **bold** and **bold**, _**both**_ and _**both**_.
**bold with _italic_ inside**, _italic with **bold** inside_, **bold with _italic_ inside**.
Inside words: un*frigging*believable, snake_case_name, 2*3*4, file__name__here.
~~struck~~, ~~struck with _italic_~~, and <u>underlined</u>.
Escaped: \*not italic\*, \_nor this\_, \# not a heading, 1\. not a list.
Stars alone * and under_scores alone _ and a trailing star*.
`code with *stars* and _underscores_`, ``code with a ` backtick``, and `  padded  `.

- not italic* and _not italic * and ** not bold_*.
  _italic
  across lines_ and **bold
  across lines**.

# Lists

Text right before a list:

- star one
- star two, extra spaces
- star three

* plus one
* plus two

- dash one
  -dash without a space
- dash two

1. paren one
2. paren two
3. paren ten

1) one
1) one again
1) and again

1) three
1) seven
1) nine
   Text right after a list, no blank line.

1) zero
1) one

- loose one

- loose two
- loose three

- parent
  - child, two spaces
    - grandchild, four spaces
  - child again
- parent again
  - child, four spaces

* parent with star
  - child with a tab

1. ordered parent
   - bullet child
   - another
2. second
   1. ordered child
   2. another
      continuation of another
3. third
   still third (lazy)

4. two
   still two
5. three

   a second paragraph in three

6. four

   > a quote in four

   ```sh
   echo "code in four"
   ```

- [ ] to do
- [x] done
- [x] done, capital
- [ ] extra spaces
- [] not a task

* [ ] star task

- item, then a rule

---

- item, then code

      indented code in the list

# Quotes

> no space
> one space
> three spaces
>
> > nested
> > nested, no spaces
> > back to one
> > lazy line, no mark
>
> # A heading in a quote
>
> - a list in a quote
> - second item
>
> ```
> code in a quote
> ```
>
> **bold** and _italic_ in a quote

> A quotation as the Desk writes one,
> on two lines of made-up words.
> — John 1:5 (NET)
> A comment typed right under the quotation.

> first quote

> second quote, after a blank line

# Code

Inline `code`, and a fence:

```js
const answer = 42;
if (answer) {
  console.log("*not italic*");
}
```

```text
code is left as typed:
  its indentation,


    its blank lines, and *its marks*
```

````
tildes, with ``` inside
````

````markdown
```
a fence in a fence
```
````

```
unclosed fence at a paragraph end?
```

    indented code block
      with deeper indent

Text between.

    tab-indented code

# Rules

---

---

---

---

---

Text

---

Text

# Links

A [link](https://example.org), a [link with a title](https://example.org "Title"),
an <https://example.org/auto>, a bare https://example.org/bare_url_here, and <mail@example.org>.
A [reference link][ref], a [collapsed one][], a [shortcut], and [_emphasis_ in a `link`](https://example.org/a_b_c).
An ![image](https://example.org/image.png "Image title") and a [linked ![image](a.png)](https://example.org).
[link with (parens)](<https://example.org/a_(b)>) and [spaces](<https://example.org/a b>).
Passages: John 3:16, 1 John 4:7-12, Ps 23, and [[jn 1:1.

[ref]: https://example.org/reference "Reference Title"
[collapsed one]: https://example.org/collapsed
[Shortcut]: https://example.org/shortcut "Single quoted"

# Tables

| Name                        | Value |                Notes |
| --------------------------- | :---: | -------------------: |
| one                         |   1   |                first |
| **two**                     |  `2`  | _second_ row, longer |
| three \| pipe               |   3   |
| Text right after the table. |

| Left        | Right |
| :---------- | ----: |
| a           |     b |
| longer cell |     c |

| Lonely |
| ------ |
| cell   |

# HTML and entities

<details>
<summary>Summary</summary>

Hidden _text_.

</details>

Inline <kbd>ctrl</kbd> + <kbd>k</kbd>, a <br> break, and <!-- a comment -->.
Entities: &amp; &copy; &#169; &nbsp; AT&T, 5 < 6 > 4.

# Odds and ends

Footnote reference[^1] and another[^note].

[^1]: The first footnote.

[^note]:
    A named footnote
    with a second line.

Term
: Not a definition list in CommonMark.

Line with trailing backslash\
Final paragraph, followed by several blank lines.
