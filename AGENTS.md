# AGENTS.md — emacs-gitlab-modes

## Purpose

`gitlab-modes` gives Emacs a GitLab client for merge requests, work
items and CI pipelines.  One buffer shows one object or one
collection.  A detail buffer renders a `magit-section` tree, a list
buffer derives from `list-mode`, and a display buffer refreshes
through `auto-revert-mode` and never blocks Emacs.

The package reads GitLab with the `glab` command line program.  Emacs
31.1 or later.  License: AGPL-3.0-or-later.

Read `README.org` for the overview, the install steps, the essential
keys and the concepts.  Each source file carries a `;;; Commentary`
block that states the design of its own layer and the user-facing
behavior of its options, keys and commands.

## Layout

- `gitlab-modes.el`: entry library.  Requires every other layer, so
  `(use-package gitlab-modes)` reaches the whole package.
- `gitlab-error.el`: condition tree and the `gitlab` customization
  group.
- `gitlab-cli.el`: glab transport, arguments, project spelling, JSON
  decode, stream.
- `gitlab-model.el`: domain structs, constructors, raw JSON field
  helpers and derived domain facts.
- `gitlab-data.el`: data entry points per resource, list cache, write
  entry points.
- `gitlab-git.el`: local Git reads, the project context and the Magit
  views.
- `gitlab-mode.el`: display layer, both base modes, the list row
  structs, the refresh pipeline, point keeping, faces, buttons, text
  links, imenu, navigation and bookmarks.
- `gitlab-merge-request.el`, `gitlab-work-item.el`, `gitlab-pipeline.el`:
  resource families.  Each one carries a list mode, a detail mode, the
  parent view of a detail buffer and the keys.
- `gitlab-read.el`: completion of IDs, projects and groups, and the
  `list-collection` declarations shared by the display and list commands.
- `gitlab-export.el`: JSON export of the current display buffer.
- `gitlab-evil.el`: optional evil key layer.
- `gitlab-buffer-url.el`: optional buffer URL provider.
- `ol-gitlab.el`: optional Org link types.
- `gitlab-xref.el`: optional xref backend.
- `test/`: `*-test.el` suites, `mock-glab`, the helper library and
  `fixtures/`.
- `flake.nix`: the `nagy.emacs` configuration of `github:nagy/common`,
  which supplies `melpaBuild`, the ERT run in the package's check phase,
  the lint gate and the dev shell.  It restates nothing about the
  package: name, version, description, licence, homepage and
  maintainers come from the header of `gitlab-modes.el`, and the glab
  store path from the `;; NIX-EMACS-PROGRAM:` annotation above
  `gitlab-program`.

## Build and test

- `nix flake check`: the gate.  Run it before a commit.  It builds
  `checks.gitlab-modes` (the package, whose `doCheck` runs
  `test/*-test.el`), `checks.lint` (package-lint and checkdoc over the
  package and its tests) and `checks.treefmt`, and `checks.default`
  carries the same package.
- `nix build`: the package only; its check phase still runs the ERT
  suite.
- `nix develop -c emacs`: fast loop.  The shell carries evil,
  buffer-url, magit, magit-section, glab and git, so a fixture keeps
  its portable `#!/usr/bin/env bash` line and the suite still runs.
- `nix fmt`: nixfmt through treefmt.  Never run nixfmt directly.

## Architecture

One call chain, one direction:

    glab process -> gitlab-cli -> gitlab-data -> gitlab-mode
                               |-> gitlab-model
                 -> resource family -> gitlab-modes

### Transport

`gitlab-cli` owns the process, the argument list, the project spelling
and the JSON decode.  It owns no cache and no display state.

### Model

`gitlab-model` owns the domain structs and their constructors, the raw
JSON field helpers and the derived domain facts: status and
transitional/settled state, merge request draft/conflict/head facts,
pipeline job order and lookup, work item type and the raw answers.
Constructors normalize JSON once at the data seam and keep the original
alist in a `raw` slot, so unknown fields, field order and export stay
intact.  The model holds no buffer, mode, face or process code and
loads below both the data and display layers.

### Data

`gitlab-data` owns one entry point per resource, the list cache and the
write entry points.  Its reads return model objects or lists of them.
It opens no buffer, reads no buffer-local variable and loads no mode
library.  A consumer that requires it gets the data alone.

### Display

`gitlab-mode` owns both base modes, the Magit section tree, the list
row structs and the asynchronous refresh pipeline.  It also owns the
point record, the faces, the buttons, the text links, the navigation
and the bookmark records.  The `gitlab-detail-map` generic turns a
domain struct into an ordered detail map of list-mode values, and
each resource family implements the method for its own struct.
`gitlab--date-value` returns a `list-time` value for an ISO timestamp,
and the table, detail and field renderers format through
`list-format-time`; a stamped timestamp keeps the properties that the
formatter returns.
`gitlab-detail-mode` derives from `list-detail-mode`; the work item
detail mode renders its map through `list-detail-render`, while merge
request and pipeline keep their custom section inserters.  A resource
family adds a mode body, a fetch function, a row type, an inserter
hook or detail renderer and a buffer namer.

### Collections

`gitlab-read.el` declares one `list-collection` from
`list-mode-collection` per object kind.  The declaration holds the
cached rows, label, annotation, number sort, raw ID resolution and
display visit of the kind, plus the table opener that a resource family
supplies.  A kind's display command reads one row through
`list-collection-display`, and its list commands open the table through
`list-collection-display-list` with a context plist of the scope,
arguments and repository.  The concurrency rule of `list-mode` stays:
completion rows are synchronous from the cache, while the table opener
starts the asynchronous list refresh.

### List rows

A list mode derives from `list-mode`, which owns the print, the
column fit and refit, the sort of every level, the expansion of a row,
the placeholder line of a running fetch and the point keeping by key
path.  A mode declares `list-mode-columns` and `list-mode-default-sort-key`,
calls `list-mode-init`, and installs its rows from the fetch callback
through `list-mode-set-rows`.  Nothing in this package sets
`tabulated-list-format` or `tabulated-list-entries` by hand.

A row type includes `gitlab-list-row`, which holds the resource kind,
the plain identifier that `c` and a bookmark carry, the model object
and the number of an ID column.  The type answers `list-row-cells` and,
when its row expands, `list-row-children`; `list-row-visit` opens the
object of a detail buffer by default, and a child row that opens
something else overrides it.  A row that reports instead of naming an
object is a `gitlab-list-note-row`, so a report is a row like any
other and never an empty answer, which would demote the parent to a
leaf.

A child row keys on a cons of its parent and itself, because a commit
or a job can appear under two parents.  `gitlab-list--row-id` answers
the plain identifier of a key.  A row whose answer comes from a
request answers `:pending` from `list-row-children` and installs the
answer through `list-mode-set-children`; the answer lives in the
buffer, keyed by object ID, because a refresh replaces the row object
that started the fetch.  The child rows sort by the column of the
table, so a level never separates from its parent.

### Optional layers

`gitlab-evil`, `gitlab-buffer-url`, `ol-gitlab` and `gitlab-xref` stay
out of the entry library.  Each one registers itself at its own load.

## Rules

- Load direction runs down only.  `gitlab-cli` requires neither
  `gitlab-data`, `gitlab-model` nor `gitlab-mode`; `gitlab-model`
  requires no data or mode library; and `gitlab-data` requires no mode
  library.
- A mode never builds a glab command and never reads `gitlab-program`.
  Every read uses a data entry point, so the planned `api` backend
  stays a transport swap.
- Every read carries a synchronous and an asynchronous form.  A prompt
  and a test use the synchronous one, a display buffer the
  asynchronous one.  A fetch function returns its process object, so
  `gitlab--kill-pending` cancels it.
- Transport and raw slots keep JSON as an alist with symbol keys.
  Constructors read it with `gitlab-data-field` and merge a missing
  key with `gitlab-data-set-field`; the data entry points return model
  structs.  `:false` is JSON false, nil is JSON null.  Keep the
  original alist in the `raw` slot so export and unknown fields
  survive.
- A write uses `gitlab--write` or `gitlab--write-async` with PARSE
  `text`.  It names its own CONTEXT and asks `yes-or-no-p` when the
  target sits outside the current detail buffer.
- A region reader of a detail buffer or a job log takes its end from
  `gitlab--selection-end`, never from `region-end` alone: the evil
  layer names the end of a linewise visual selection, whose region
  stops at the beginning of its last line.  A list reader takes its
  rows from `list-mode-region-rows`, which handles that far end on its
  own.
- A command that acts on one object takes it from
  `gitlab--object-at-point`.  A command that acts on a list row reads
  the row with `gitlab-list--row-at-point` and its answer with
  `gitlab-list--data-at-point`, and it opens through `list-row-visit`
  so a child row opens what it names.  The precedence is the text property at
  point, the identity of the display buffer, the web URL at point.  A
  target of another kind signals a user error.
- One context spelling names one project: `PATH` on
  `gitlab-cli-default-host`, `PATH@HOST` on another instance.  Buffer
  names, `list-buffers-directory`, bookmarks, Org links and xref
  identifiers all use it.  Do not add a second spelling.
- A display buffer carries `gitlab--identity`, a list of its mode, its
  object ID and its context.  Buffer lookup uses
  `gitlab--identity-buffer`, never a buffer name.
- Every display path calls `gitlab--use-project-directory` with the
  value of its caller and leaves `buffer-modified-p` nil.
- A detail render keeps point by the identity of a line, never by a
  buffer position.  `gitlab--render` records before the render and
  restores after it, so a renderer moves point freely.  A list buffer
  keeps point through the key path of its row, which `list-mode`
  restores by itself.
- A renderer paints with `gitlab--propertize`.  Do not call
  `propertize` with `face` alone and do not call `font-lock-ensure`:
  both lose the paint of a Magit section buffer.
- Every face inherits a standard face and lives in `gitlab-mode.el`.  A
  new status face goes into `gitlab-status-faces`.
- An error signals a condition that derives from `gitlab-error`.  An
  asynchronous error callback receives a condition list, not a string.
- The cache serves prompts only.  A display buffer fetches fresh data
  on every refresh.
- The display command and list commands of a kind share one
  `list-collection` from `list-mode-collection`; it owns the cached rows,
  labels, annotations, number sort, raw ID resolution, visit and table
  opener.  Do not hand-write a completion table or table opener beside
  it.
- `GLAB_NO_PROMPT=1` stays in the process environment, and a write that
  glab would confirm passes `--yes`.  A job trace stream keeps no
  timeout, a request keeps `gitlab-cli-timeout`.
- Never silence a byte-compilation warning.  Fix the warning.
- Magit stays optional: the Git views call Magit functions, declare
  them with `declare-function`, and build no diff, commit or log
  buffer of their own.  Evil stays optional: `Package-Requires` names
  neither evil nor Magit.
- A dependency goes to the `nagy.emacs` option that matches its role:
  `packageRequires` for what `Package-Requires` declares
  (magit-section), `buildRequires` for a layer the build and the suite
  compile but no user installs (evil, buffer-url), `checkInputs` for a
  program or setup hook the check phase needs (git, a writable home),
  `devShell.extraPackages` for an optional provider only a human loads
  (Magit).
- Metadata belongs in the header of `gitlab-modes.el`, not in
  `flake.nix`.  Keep `Version:`, the `;;; gitlab-modes.el --- <summary>`
  line, `URL:`, `Author:`, `Maintainer:` and the SPDX line accurate:
  the build reads them and stops evaluation when one it needs is
  missing or maps to no nixpkgs maintainer.
- A program name held by a defcustom is pinned with the annotation,
  never with a `substituteInPlace` in `flake.nix`.  Write the defcustom
  directly under the annotation, and spell the marker in no other `.el`
  file: the build reads every line of every `.el` under `src` and stops
  on the first other occurrence.

## Conventions

- Prefix a public symbol with `gitlab-` and an internal one with
  `gitlab--`.  `ol-gitlab.el` uses `gitlab-org-`.
- A helper that reads only its arguments declares `(declare (pure t)
  (side-effect-free t))`.  One that also reads a defcustom, a defconst
  or a buffer-local value declares `(declare (side-effect-free t))`
  alone.  One that touches a buffer, a process or a file declares
  nothing.
- Declare a function of another file with `declare-function` when the
  file does not require it.
- Only `gitlab-modes.el` carries a `Package-Requires` header.  A copy in
  a secondary file has no effect once the package installs, and the lint
  gate reports it as an error.
- A dependency that package-lint cannot resolve from ELPA, and
  therefore reports as not installable, needs a stub entry in
  `lint.extraEval` in `flake.nix`.  magit-section is the case here.
- An interactive entry point carries a `;;;###autoload` cookie.
- A display mode passes `:interactive nil`.  A command that works in
  one mode names it in the `interactive` form, as
  `(interactive nil gitlab-detail-mode)`.  A command that resolves its
  target from `gitlab--object-at-point` names no mode.
  `gitlab-mode-command-modes` asserts the list.
- One hook per buffer kind lists its inserters in display order.  Add
  no second option that orders sections.
- Register a new field in the field list of the display layer
  (`gitlab-date-fields`, `gitlab-id-fields`, `gitlab-author-fields`,
  `gitlab-label-fields`, `gitlab-branch-fields`, `gitlab-tag-fields`)
  instead of testing a key name inside a renderer.
- A list column lives in the `gitlab-*-list-format` vector of its
  resource, never in a mode body.  An ID column takes
  `gitlab-list--number-sort`.
- Bind an evil key with `evil-define-minor-mode-key`.  A key that evil
  already owns becomes a `[remap EVIL-COMMAND]` vector.
- Write a function docstring in the imperative.  Write a variable
  docstring as a noun phrase.  Start a flag docstring with `When
  non-nil, ...`.  checkdoc enforces the form.
- Keep `README.org` an entrypoint.  A full description of an option,
  a key or a behavior lives in the `;;; Commentary` of the file that
  owns it, and the README points there.

## Testing

- One `test/<unit>-test.el` per source unit.  A new unit adds a file,
  and the flake globs the tree.
- The suite runs offline.  `test/mock-glab` answers from
  `test/fixtures`, and no test opens a network connection.
- `test/mock-glab` keeps its `#!/usr/bin/env bash` line: it has to run
  from a checkout, and the shared check phase patches the shebang of
  the copied test tree, because a build sandbox has no `/usr/bin/env`.
  An interpreter the shell does not carry would need a `checkInputs`
  entry.
- A new command and a changed behavior ship an ERT test.
  `gitlab-test-with-root` renders a section tree without the fetch
  pipeline.
- A list test installs its rows through `list-mode-set-rows` and reads
  them through `list-row-key` and `list-row-cells`.  It never sets
  `tabulated-list-entries` and never prints by hand: the library owns
  both, and a hand print drops the row properties that a command at
  point reads.
- `test/gitlab-test-helper.el` holds the shared helpers.

## Dependencies

| package | required | why |
|---|---|---|
| Emacs 31.1 | required | `hash-table-contains-p`, plus the section and table APIs in use |
| `magit-section` | required | the detail modes derive from `magit-section-mode` |
| `list-mode` | required | the list modes derive from it; it owns the print, the sort, the expansion, the column fit and the point keeping |
| `glab` | required | the transport shells out to it, and the build bakes in its store path |
| evil | optional | `gitlab-evil.el` and its suite only, never in `Package-Requires` |
| buffer-url | optional | `gitlab-buffer-url.el` and its suite only, never in `Package-Requires` |
| Magit | optional | the commit, changes and log views |
| Org | optional | `ol-gitlab.el` |

## Open work

- Keep the work in git-bug.  `git-bug bug` lists the issues of this
  repository, and an issue carries the design of a larger change.
- Add a native `api` transport.  The design sits in git-bug issue
  `cabdead`.
- List the job rows in the imenu of a pipeline buffer.  The design sits
  in git-bug issue `01e1ede`.
- Add list filters for state, scope, labels and author.
- Show merge request discussions one discussion at a time, not as one
  flat notes list.
- Add the pipeline actions retry, cancel and play.
- Add a detail buffer for a job with its metadata beside the log.

## Workflow

- Write the commit subject in the imperative, and name the file with a
  `file:` prefix when one file carries the change.  Put the reason in
  the body.
- Keep a generated file out of git.  `*.elc`, `*.eln`, `result*` and
  the ELPA directory stay ignored.
- Bump no version by hand.  The `Version:` header of
  `gitlab-modes.el` holds the next release number, and the build
  appends `-unstable-<date of the last commit>` to it.
