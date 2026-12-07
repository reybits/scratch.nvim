# Neovim Scratch Buffer

A Neovim plugin that keeps notes and small issues in one floating window,
a keystroke away from whatever you are working on.

Notes come in three scopes: temporary (in-memory), local (per-project) and
global (shared across projects); `S-Tab` cycles them. Issues are one markdown
file each, carrying a few metadata fields, shown as a sortable list in the
same window and opened in place of a note.

Everything the window shows is an ordinary buffer, and everything with a file
behind it is an ordinary file buffer — so `:w`, undo, `C-o`/`C-i` and the
cursor position behave exactly as they do anywhere else in Neovim.

![A note in the scratch window](.github/screenshots/notes.png)

*A temporary note. The footer names the keys the current buffer answers to.*

![The issue list](.github/screenshots/issues.png)

*The issue list, ordered by priority. The active order marks its own column,
and a closed issue keeps a checkbox-style mark.*

## Features

- Floating scratch window with markdown and Treesitter highlighting.
- **Temporary notes** — in-memory, never written to disk.
- **Local notes** — persisted per-project (`.scratch/note.md` at the git root).
- **Global notes** — persisted across projects (`stdpath("data")/scratch.nvim/note.md`).
- Cycle between note types with `S-Tab`.
- A note is an ordinary markdown file buffer, so writing, undo, reloading and
  the cursor position are Neovim's own. Its file appears the first time there
  is something to write, so a note you never touched leaves nothing on disk.
- **Issues** — one markdown file per issue, local to a project or global,
  listed in the same window and opened as ordinary file buffers. Every project
  has a list of its own, remembering the row you left it on.
- Type, priority and status are changed straight from the list; the list is
  ordered by any of its columns, and priority is colour-coded.
- Any number of tags per issue, or none — they say what it belongs to, and
  stand in front of its description in the list.
- Nothing of the plugin's own ends up in the buffer list, and a file that
  belongs to neither notes nor issues is never left inside the window.
- Notes and issues are written whenever they leave the screen, so nothing is
  lost by jumping away or closing the window. Closing it also lets those
  buffers go, and they come back from their files where you left them.
- Configurable window size, border, title, and behavior.

## Breaking changes

### 0.2.0 — one directory per scope

A note and the issues of the same scope now live side by side, so each scope
is a single directory instead of a file next to a directory:

| | before | after |
|---|---|---|
| local note | `<git root>/.scratch.md` | `<git root>/.scratch/note.md` |
| local issues | `<git root>/.scratch/issues/` | unchanged |
| global note | `stdpath("data")/scratch.nvim/global.md` | `stdpath("data")/scratch.nvim/note.md` |
| global issues | `stdpath("data")/scratch.nvim/issues/` | unchanged |

`local_notes_file` is gone; `local_dir` names the per-project directory
instead, and it holds both the note and the issues.

**Move your notes once.** The plugin does not do it for you: it simply looks
in the new place, and an old file is left where it is.

```bash
# in each project that has one
mkdir -p .scratch && mv .scratch.md .scratch/note.md

# once, for the global note
cd "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/scratch.nvim" && mv global.md note.md
```

One line covers everything in `.gitignore` now:

```gitignore
/.scratch/
```

## Installation

### [Lazy](https://github.com/folke/lazy.nvim)

```lua
{
    "reybits/scratch.nvim",
    lazy = true,
    keys = {
        { "<leader>ts", "<cmd>ScratchToggle<cr>", desc = "Toggle Scratch Buffer" },
        { "<leader>ti", "<cmd>ScratchIssues<cr>", desc = "Toggle Scratch Issues" },
        { "<leader>tt", "<cmd>ScratchTask<cr>", desc = "New Scratch Task" },
    },
    cmd = {
        "ScratchToggle",
        "ScratchIssues",
        "ScratchTask",
    },
    opts = {},
}
```

## Configuration

Default options:

```lua
opts = {
    title = "Scratch",
    border = "rounded",
    width = 0.6,
    height = 0.6,

    -- enable per-project notes
    local_notes = true,

    -- enable global notes
    global_notes = true,

    -- per-project directory holding the note and the issues
    local_dir = ".scratch",

    -- close the window when the focus leaves it
    close_on_leave = true,

    -- window-local options (vim.wo)
    win_opts = {
        wrap = true,
        linebreak = true,
        cursorline = true,
    },
}
```

Set `local_notes = false` or `global_notes = false` to disable a note type.
When only one type is enabled, the type label and switch keymaps are hidden.

`win_opts` accepts any `vim.wo` option and applies to every buffer the window
shows, the issue list included, which is why `cursorline` is on by default —
a list is hard to read without the current row standing out. For example:

```lua
opts = {
    win_opts = {
        wrap = true,
        linebreak = true,
        cursorline = true,
        number = true,
    },
}
```

## Usage

### Commands

- `:ScratchToggle` — Show the note in the scratch window, or close the window
  if the note is already in front.
- `:ScratchIssues` — Same for the issue list. Either command swaps the window
  to what it names, so `:ScratchIssues` on an open note shows the list rather
  than closing anything.
- `:ScratchTask [title]` — Create an issue in the current project and open it.
  With `!` the issue goes to the global scope instead. Nothing is asked for:
  an issue that has no name yet opens on its empty heading, which is where you
  write one.

### Keymaps (inside the scratch window)

| Key       | Action                        |
|-----------|-------------------------------|
| `q`       | Close the scratch window      |
| `R`       | Reset (clear) the current note|
| `S-Tab`   | Switch to next note type      |
| `?`       | Show every key of this buffer |

### Keymaps (inside the issue list)

| Key       | Action                        |
|-----------|-------------------------------|
| `q`       | Close the scratch window      |
| `CR`      | Open the issue under the cursor|
| `A`       | New issue, opened on its heading|
| `D`       | Delete the issue under the cursor, after confirming|
| `S-Tab`   | Switch between local and global|
| `T`       | Cycle type: bug, feature, refactor, task|
| `P`       | Cycle priority: low, normal, high, critical|
| `S`       | Close, or reopen after confirming|
| `t` / `p` | Narrow to the type / priority of the issue under the cursor|
| `#`       | Narrow to each tag of the issue under the cursor in turn|
| `s`       | Show open, then closed, then both|
| `>` / `<` | Next / previous sort order    |
| `?`       | Show every key of this buffer |

The footer names only what it has room for, starting with `?` — it is cut to
the width of the window, so the key that leads to the rest is the one that
must survive the cut.

`?` draws the full list over the window **without taking the focus**: taking
it would leave the window behind, and with `close_on_leave` that is the window
closing itself. The next key you press takes the list away and then does what
it always does, so `?` then `#` narrows by tag in two keystrokes. Pressing `?`
again simply closes it.

Each buffer declares its keys once, and the footer, the help and the keymaps
are that one declaration read three ways.

`Tab` is deliberately left alone: it is the same keycode as `C-i`, and mapping
it would break jumping forward through the jumplist.

Notes and issues alike are ordinary file buffers, so `:w`, undo, `C-o`/`C-i`
and the cursor position behave as they do anywhere else — the plugin keeps no
positions of its own. Its buffers stay out of the buffer list, and everything
it owns follows one rule: **a buffer is written when it stops being visible** —
left with `C-o`, swapped out of the window, or closed with it — plus a final
write when nvim quits. Buffers that have a file live no longer than the window:
closing it writes them and lets them go, so they neither pile up nor stand
between you and `:q`, and reopening reads them back where you were. The
temporary note is the exception, because it exists nowhere but in its buffer:
it stays for the session, undo history and all.

Two Neovim instances sharing a note behave the way two instances sharing any
file do — the one that writes second is told the file changed underneath it.

A jump can also land on a file that has nothing to do with notes or issues
(`gF` from an issue into the code, `C-o` further back, `gd`). Such a file is
never left inside the floating window: it is handed to a normal window, and
the scratch window closes.

### Lua API

- `require('scratch').toggle()` — Toggle the scratch window.
- `require('scratch').close()` — Close the scratch window.
- `require('scratch').reset()` — Clear the current note buffer.
- `require('scratch').next_type()` — Switch to the next note type.
- `require('scratch').prev_type()` — Switch to the previous note type.
- `require('scratch').issues()` — Toggle the issue list.
- `require('scratch').task(scope, title)` — Create an issue in `"local"` or
  `"global"` scope.
- `require('scratch').open_issue(path)` — Show an issue file in the window.

`reset()` clears the note that is **on screen**, and `next_type()` /
`prev_type()` step away from it — the plugin always works with the buffer the
window holds, never with a remembered selection.

## Issues

Every issue is one markdown file, kept beside the note of the same scope:
`.scratch/issues/` at the git root, or `stdpath("data")/scratch.nvim/issues/`
for the global scope. The file name is the creation time in UTC,
`2026-12-07T15-51-56Z.md`, so the store needs no counter; a second issue made
in the same second gets `-2` after the `Z`. Names without the `Z` come from
before and are read as local time, so nothing has to be renamed and nothing
that refers to an issue by its name breaks. The list orders issues by the
moment and shows it in local time; a bare listing of the directory is not a
reliable order, since the two kinds of names run on different clocks.

```markdown
---
type: bug
priority: high
status: open
tags: parser,io
---

# Parser drops the last line of a file

src/parser.c:412

Free-form markdown below the title.
```

- `type` — `bug`, `feature`, `refactor` or `task`
- `priority` — `low`, `normal`, `high` or `critical`
- `status` — `open` or `done`
- `tags` — any number of them, comma-separated, or none at all
- `closed` — when the issue was closed, in UTC, written by `S` right after
  `status`

Tags say what an issue belongs to — a module, a subsystem, a platform — and
are written by hand in the card, since their values are yours rather than a
fixed set. They open the description in the list, dimmed:

```text
    Type     Priority   Created     Description
  x BUG      HIGH       2026-09-11  [age, gui] guiText: no size without one
    TASK     NORMAL     2026-09-11  pugixml 1.16
```

The list is not ordered by them: a tag names a group, and an issue can be in
several at once, so ordering by "the first one alphabetically" would say less
than it seems. Ordering by description follows the description, not the tags
standing in front of it.

`closed` is the store's to write. `S` stamps the moment an issue is closed, in
UTC, as `closed: 2026-12-07T15:51:56Z`, and takes the line away when the issue
is reopened. Reopening asks first and names the time, since a stray `S` on a
closed issue would otherwise lose it for good: the next `S` stamps a new one.
Closing an issue that is already closed keeps its date, and the date counts
only while the status is `done`, so one left behind on an issue reopened by
hand is ignored.

The list shows the date in local time. A time is UTC when it ends in `Z` and
local when it does not, so a date written by hand needs no zone: `2026-12-07`,
`2026-12-07 14:30` and `2026-12-07T14:30:05` are all read as local time.
Anything else in the field is not taken for a date.

The card shows the time in local time too. Off the cursor line,
`closed: 2026-12-07T15:51:56Z` is drawn over as `closed: 2026-12-07 16:51:56`
(in Berlin), the way an inline markdown preview draws; on the cursor line the
value shows as written, and that is what you edit. The file always keeps UTC,
so a preview that renders the text elsewhere, such as one in a browser, shows
the stored value. Only cards opened from the list are drawn over, and only
times in UTC.

### Narrowing the list

Upper case changes a field of an issue, lower case narrows the list by it:
`S` closes an issue, `s` asks to see closed ones. `t`, `p` and `#` take what
the issue under the cursor carries — its type, its priority, each of its tags
in turn — and press again to widen back. With no issue under the cursor — an
empty list, the header row — the same keys widen instead, so a filter that
leaves nothing on screen, or one carried into a scope where nothing matches,
can always be taken off. Tags answer to `#` rather than to a letter: `g` is the
door to `gg`, `gj` and the rest, and the list needs its way back to the first
row more than it needs a mnemonic. The value you want is nearly always
in front of you, and a list narrowed to something absent would show nothing.

Filters add up: tag `gui` together with type `bug` asks for the bugs of that
subsystem. Which ones are in effect is read off the list itself, the way the
sort order marks its column:

```text
    Type     Priority   <Created>   Description          nothing narrowed
  x (BUG)    Priority   <Created>   [gui] Description    closed bugs tagged gui
  * Type     Priority   <Created>   Description          open and closed alike
```

The first column carries the status: blank for open, `x` for closed, `*` for
both. Closed issues are otherwise unreachable — the default view drops them,
and nothing else brings them back.

Only these fields and the first `#` heading are read; everything else in the
file is left alone. Missing fields fall back to `task`, `normal` and `open`,
so a file written by hand still shows up in the list. An issue with no heading
yet is listed as `(untitled)` with the time it was made, so two of them are
still told apart. Fields can be changed from the list with `T`, `P` and `S`,
which rewrite that one frontmatter line and leave the rest of the file alone,
or by editing the file by hand.

Such a change repaints only its own row. The filter is applied when the list
is built, not while you are working in it, so closing an issue leaves it in
place with its mark, and it disappears the next time the list is entered — a
key never lands on a different issue than the one under the cursor.

The same goes the other way: an issue deleted outside Neovim keeps its row
until the list is rebuilt. `CR`, `D`, `T`, `P` and `S` on such a row rebuild
the list instead of acting on a file that is no longer there, and the row
goes.

The list shows open issues, newest first, with a checkbox-style mark for
closed ones. Sorting and filtering are properties of the view and never
rewrite the files. Each issue directory has a list of its own — the local
issues of one project are never those of another — so reopening a list puts
you back on the row you left; it starts on the first issue only the first
time.

`>` and `<` walk the sort orders in the order the columns appear: `type` (bugs
first), `priority` (critical first), `created`, `updated`, `closed` (the most
recently closed first), `title`. The order in effect is shown in the header
itself, wrapped in the same angle brackets as the keys that move it:

```text
    Type     <Priority> Created     Description
  x TASK     NORMAL     2026-09-05  Update the build image
```

The date column shows whichever date the list is ordered by, so `<Updated>`
carries the last change, `<Created>` the creation time and `<Closed>` the local
day an issue was closed. Under `<Closed>` an open issue, or one closed without
a date, shows none and goes after the dated ones. Every order falls
back to the creation date among equals, so rows keep a stable position instead
of shuffling on each repaint, and the cursor follows its issue through the
reordering rather than staying on the same row.

`updated` is the file's mtime, which git does not preserve: in a fresh clone
every file carries the time of the clone, and `checkout` stamps the files it
touches. For issues kept out of version control it is exact.

### Highlighting

The list carries one colour axis, and it is priority: the type is already
legible as a word, while `HIGH` and `LOW` read alike until they differ in
colour. Everything unimportant is dimmed rather than coloured, so there is one
thing to follow instead of two competing ones.

| Group | Applies to | Links to by default |
|---|---|---|
| `ScratchIssuesHeader` | the column header | bold |
| `ScratchIssueCritical` | priority `critical` | `DiagnosticError` |
| `ScratchIssueHigh` | priority `high` | `DiagnosticWarn` |
| `ScratchIssueLow` | priority `low` | `Comment` |
| `ScratchIssueDate` | the date column | `Comment` |
| `ScratchIssueDone` | a closed issue, whole row | `Comment` |
| `ScratchIssueTags` | the tags before a description | `Comment` |

Priority `normal` is deliberately left plain. All groups are defined with
`default = true`, so any definition of your own wins:

```lua
vim.api.nvim_set_hl(0, "ScratchIssuesHeader", { link = "Title" })
vim.api.nvim_set_hl(0, "ScratchIssueCritical", { fg = "#ff5555", bold = true })
```

A path with a line number, like `src/parser.c:412`, is what `gF` already
understands, so it doubles as a jump back into the code.

`:ScratchTask` reads the line under the cursor: if it is a todo comment, its
keyword sets the type (`BUG`, `FIXME`, `ISSUE` give `bug`; `HACK` gives
`refactor`; `TODO`, `PERF` give `task`) and its text seeds the title. The
location of the cursor is written into the body. The scoped form `BUG(ref):` is recognised as well; note
that [todo-comments.nvim](https://github.com/folke/todo-comments.nvim) does not
highlight that form with its default `search.pattern` and `highlight.pattern`.

## License

[MIT License](LICENSE)

## Contributing

Contributions are welcome! Feel free to open issues or submit pull requests.
