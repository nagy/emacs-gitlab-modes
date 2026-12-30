;;; gitlab-mode.el --- Display layer of the GitLab modes -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy
;; Version: 0.1.0
;; Keywords: tools, convenience
;; URL: https://github.com/nagy/emacs-gitlab-modes

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.

;; You should have received a copy of the GNU Affero General Public
;; License along with this program.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; The display layer: a detail base mode and a list base mode.  The
;; detail mode derives from `magit-section-mode' and renders one
;; GitLab object as a tree of sections.  The list mode derives from
;; `list-mode' and renders a collection as a table of row structs.
;;
;; A row of a list buffer expands into child rows through
;; `list-row-children': the local commits of a merge request and the
;; jobs of a pipeline.  The library keeps the expansion state of the
;; buffer and sorts every level, so an automatic refresh keeps the
;; open rows open and a child row never separates from its parent.  A
;; child row whose answer comes from a request answers `:pending' and
;; installs its rows through `list-mode-set-children' when the answer
;; lands, so the table prints a placeholder line meanwhile.
;;
;; Both modes keep themselves current through `auto-revert-mode'.
;; The staleness test decides when a refresh is due, and the revert
;; path starts the asynchronous fetch: a detail buffer sets
;; `buffer-stale-function' and `revert-buffer-function' itself, and a
;; list buffer names `list-mode-stale-function' and
;; `list-mode-refresh-function'.  The fetch never blocks Emacs, so a
;; slow GitLab server does not freeze the editor.  A refresh requested
;; during a running fetch is served when that fetch completes.
;;
;; Unchanged data is not rendered again.  `equal' compares the two
;; decoded alists, so point, marks and the window start survive an
;; automatic refresh that found no change.
;;
;; A detail buffer is a tree of `magit-section' objects.  The root
;; section names the buffer kind, one section covers each field line,
;; and a list below the fields is a group section with one child
;; section per entry.  A mode names its inserter hook, so a user drops
;; or reorders a section through the option alone.  `magit-section'
;; folds a section by the identity of its section, so a refresh keeps
;; every fold without a line of bookkeeping here.
;;
;; A render erases the buffer, so `gitlab--render' records the section
;; of point before the render and restores it after the render.  The
;; record names the section and the distance from its start, so a
;; refresh keeps the reader even when lines above changed.  A list
;; buffer keeps point through the key path of its row, which the
;; library restores by itself, and a buffer without a section falls
;; back to the text of the line.
;;
;; Display buffers are views, not files: `default-directory' is the
;; project root of the buffer that opened the display, so project.el,
;; version control and language servers find the project.  The buffer
;; bookmarks no file, `buffer-modified-p' stays nil and the buffer asks
;; no question on kill.
;;
;; A display buffer carries a bookmark record function, so
;; `bookmark-set' names the object, the project and the field line, job
;; row or list row at point.  The record stores the same identifier text
;; that an Org link and an xref identifier use, and
;; `gitlab-bookmark-jump' rebuilds the buffer from that record.
;;
;; A detail map is the seam between a domain struct and
;; `list-detail-mode': `gitlab-detail-map' answers an ordered alist of
;; field label to text or typed value, and each resource family
;; implements one method for its domain struct.  The map keeps the
;; field order and display semantics of the current detail renderer,
;; uses `url' values for web URLs and `gitlab-detail-link' values for
;; internal object links, and keeps the GitLab text properties that
;; commands, xref and the Git views read.
;;
;; The renderers attach text properties that the navigation commands
;; read: `gitlab-field' names a field line, `gitlab-pipeline-id' opens
;; a pipeline, `gitlab-merge-request-iid' opens a merge request,
;; `gitlab-work-item-iid' opens a work item, `gitlab-job-id' opens a
;; job log, `gitlab-commit-sha' opens a commit and `gitlab-url' opens
;; the browser.  A link and a table row are
;; text buttons of the type `gitlab-object', so `button.el' carries the
;; mouse face, the tooltip and the action.  RET and mouse-2 run
;; `gitlab-open-at-point'.
;;
;; `gitlab-go-to-parent' walks up one level: a merge request, a work
;; item or a pipeline opens its list, a job log opens the pipeline
;; that holds the job.  A list buffer has no parent.  The detail and
;; job log keymaps remap `dired-jump' and `dired-up-directory' to it.
;;
;; `gitlab-next-sibling' and `gitlab-previous-sibling' walk inside one
;; collection.  The parent view holds the order of its children: a
;; pipeline buffer holds its job rows, and a list buffer holds its
;; rows.  A child buffer names its parent with
;; `gitlab--parent-identity-function', and the commands read the
;; children of the open parent buffer, so a sibling command fetches
;; no collection.  A parent buffer answers with
;; `gitlab--children-function'
;; or, for a list buffer, with the rows that it displays.  The child
;; opens a sibling with `gitlab--sibling-open-function'.  The keys are
;; `C-c C-n' and `C-c C-p', and the back and forward mouse buttons run
;; the same commands.
;;
;; Every display buffer knows its project context: the project path
;; and the instance host, in the PATH or PATH@HOST spelling of
;; `gitlab-cli-repository-normalize'.  The context names the buffer,
;; so two projects and two instances never share one buffer.  The
;; buffer-local `gitlab--identity' holds the mode, the object ID and
;; the context, and a display command finds an open buffer by that
;; identity, so a renamed buffer stays reachable.  Detail, list and job
;; log display share one preparation protocol in
;; `gitlab--prepare-buffer', which resolves the context, finds the
;; buffer, re-enters the mode, installs the directory and identity and
;; starts the resource.  A display descriptor per object kind holds its
;; text property, link prefix, detail mode, buffer namer, display
;; command, bookmark labels, description format, completion source and
;; list visit flag, so navigation, bookmarks, xref and Org links read
;; one table instead of separate kind switches.
;;
;; The faces inherit a standard face, a Magit face or a Marginalia
;; face, so a theme that styles Magit or Marginalia styles GitLab too.
;; `gitlab-id' marks an identifier field and an account name,
;; `gitlab-author' a user name,
;; `gitlab-hash' a commit hash, `gitlab-branch' a branch, `gitlab-tag'
;; a tag, `gitlab-date' a timestamp and `gitlab-label' a label.
;; `gitlab-draft' marks the title of a draft merge request,
;; `gitlab-conflict' the conflict marker and `gitlab-behind' the
;; behind marker.  `gitlab-status-faces' maps a pipeline or job status
;; and the state of a merge request or of a work item to a face, and a
;; state face paints the badge of the web interface: the word sits on
;; a filled background in bold.  The option
;; `gitlab-show-author-username' adds the account name to a user name.  A timestamp prints in UTC, so one
;; instant prints one way in a GitLab field and in a commit line.
;;
;; A reference in a detail buffer or a job log becomes a link to its
;; web page: !12 names a merge request, %12 a work item, #34 a
;; pipeline and &56 a job, and a project path in front names that
;; project.  A URL becomes a link too.  RET and mouse-2 follow both.
;; The options `gitlab-bug-reference' and `gitlab-goto-address' turn
;; the two kinds off.
;;
;; Every link and every table row is a text button.  `C-h .' describes
;; the action at point.  A left click follows a link in a detail
;; buffer; on a list row it keeps the row selection, so a double click
;; still toggles the row and mouse-2 opens it.
;;
;; A command that acts on one object reads `gitlab--object-at-point'.
;; The text property at point wins, then the identity of the display
;; buffer, then `thing-at-point' 'url.  A target of another kind
;; signals a user error, and a write outside the detail buffer of the
;; same object asks for confirmation.
;;
;; A list mode derives from `list-mode'.  RET opens the row, c copies
;; its ID, w opens its web page and o opens it in another window.  A
;; list whose rows hold a selection of their own serves the active
;; region first.  S sorts by the column at point; a numeric prefix
;; names the column and a prefix of -1 restores the order of the
;; collection.
;;
;; A list fits every column to its rows and refits them when the
;; window changes size.  A column whose label is shorter than its
;; cells declares a minimum width, or the fit shrinks it to its
;; header.  The option `list-mode-fit-columns' set to nil keeps the
;; widths of the column declaration.  `thing-at-point' 'url on a row
;; returns the web URL of its object.
;;
;; A GitLab web URL opens its own buffer through
;; `browse-url-default-handlers', so a link in a mail, a chat or a
;; note opens the merge request, the pipeline or the job log.  The
;; option `gitlab-browse-url-handler' turns the entry off.
;;
;; `gitlab-refresh-interval' sets the normal poll interval and
;; `gitlab-refresh-fast-interval' applies while a status still
;; changes.  `gitlab-refresh-visible-only' stops polling for a buffer
;; in no window.  `gitlab-refresh-finished-pipelines' stops polling a
;; pipeline whose pipeline and jobs all hold a final status.  A list
;; always polls, and a manual `revert-buffer' always fetches.
;;
;; The record of point names a field line by its field, a job row by
;; its job ID, a commit line by its SHA and any other line by its
;; text, so a refresh keeps point even when the lines above grew or
;; shrank.  A window that shows the same buffer keeps its own line.
;;
;; One hook per buffer kind lists its inserters in display order:
;; `gitlab-detail-sections-hook',
;; `gitlab-merge-request-sections-hook' and
;; `gitlab-pipeline-sections-hook'.  The work item detail buffer
;; renders its detail map through `list-detail-render' instead and has
;; no inserter hook.  A user reorders or drops a section through the
;; option alone, and a package adds an inserter of its own.  TAB folds
;; the section at point, 1 to 4 show that many levels, ^ goes to the
;; parent section and M-n and M-p move between siblings.  A fold
;; survives an automatic refresh.  Long lines wrap.
;; `magit-section-mode' strips text properties from a killed region,
;; so a copy holds the text alone and loses only the links.
;;
;; A detail buffer name holds the context in front of the sigil, as in
;; *GitLab MR group/project!12*, and a list buffer name appends it.
;; The variable `list-buffers-directory' holds the identifier of the
;; buffer, so `list-buffers' and `ibuffer' show the project in their
;; Dir column.  A JSON export buffer copies the identifier of its
;; source.
;;
;; A bookmark restores the project and directory, the field line, job
;; row or list row at point, and the list arguments and sort column.
;; A job log restarts its trace, because a trace streams and has no
;; snapshot.  A record without a project keeps the bare ID and reads
;; the project from `gitlab-repository' or from the directory of the
;; jump.
;;
;; A display buffer takes `default-directory' and
;; `gitlab-cli-directory' from the project root of the buffer that
;; opened it.  `gitlab-repository' stays buffer-local to the value of
;; the display command, so a bookmark or an xref of another project
;; keeps that project on every later refresh.
;;
;; A parent must be open for a sibling walk: a child without its
;; parent signals a user error and names the missing view.  A numeric
;; argument walks several objects, and the commands leave the buffers
;; they leave open.

;;; Code:

(require 'autorevert)
(require 'bookmark)
(require 'browse-url)
(require 'bug-reference)
(require 'button)
(require 'cl-lib)
(require 'goto-addr)
(require 'json)
(require 'list-mode)
(require 'list-mode-detail)
(require 'magit-section)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)
(require 'thingatpt)
(require 'url-parse)
(require 'gitlab-data)
(require 'gitlab-error)
(require 'gitlab-git)

(declare-function gitlab-display-merge-request "gitlab-merge-request"
                  (iid &optional repository))
(declare-function gitlab-git-show-commit "gitlab-git" (sha))
(declare-function gitlab-display-work-item "gitlab-work-item"
                  (iid &optional repository))
(declare-function gitlab-display-pipeline "gitlab-pipeline"
                  (pipeline-id &optional repository))
(declare-function gitlab-display-job-log "gitlab-pipeline"
                  (job-id &optional name pipeline-id repository))
(declare-function gitlab-job-log-mode "gitlab-pipeline" ())
(declare-function gitlab-merge-request-mode "gitlab-merge-request" ())
(declare-function gitlab-pipeline-mode "gitlab-pipeline" ())
(declare-function gitlab-merge-request-list-mode "gitlab-merge-request" ())
(declare-function gitlab-pipeline-list-mode "gitlab-pipeline" ())
(declare-function gitlab-work-item-mode "gitlab-work-item" ())
(declare-function gitlab-work-item-list-mode "gitlab-work-item" ())
(declare-function gitlab-export-json "gitlab-export" ())

;; The bookmark handler names the list buffer of each family.  These
;; variables live in the resource files, which load after this one.
(defvar gitlab-merge-request-list-buffer-name)
(defvar gitlab-pipeline-list-buffer-name)
(defvar gitlab-work-item-list-buffer-name)

;;; Object kinds

(defconst gitlab--kind-descriptors
  '((merge-request
     :property gitlab-merge-request-iid
     :prefix "mr"
     :mode gitlab-merge-request-mode
     :namer gitlab-merge-request--buffer-name
     :display gitlab-display-merge-request
     :bookmark-label "GitLab MR"
     :list-bookmark-label "GitLab Merge Requests"
     :group-bookmark-label "GitLab Group Merge Requests"
     :description "Merge request !%s"
     :completion gitlab-merge-request-list-cached
     :list-visit t)
    (work-item
     :property gitlab-work-item-iid
     :prefix "work-item"
     :mode gitlab-work-item-mode
     :namer gitlab-work-item--buffer-name
     :display gitlab-display-work-item
     :bookmark-label "GitLab Work Item"
     :list-bookmark-label "GitLab Work Items"
     :group-bookmark-label "GitLab Group Work Items"
     :description "Work item %%%s"
     :completion gitlab-work-item-list-cached
     :list-visit t)
    (pipeline
     :property gitlab-pipeline-id
     :prefix "pipeline"
     :mode gitlab-pipeline-mode
     :namer gitlab-pipeline--buffer-name
     :display gitlab-display-pipeline
     :bookmark-label "GitLab Pipeline"
     :list-bookmark-label "GitLab Pipelines"
     :description "Pipeline #%s"
     :completion gitlab-pipeline-list-cached
     :list-visit t)
    (job
     :property gitlab-job-id
     :name-property gitlab-job-name
     :prefix "job"
     :mode gitlab-job-log-mode
     :namer gitlab-pipeline--job-log-buffer-name
     :display gitlab--display-job
     :property-display gitlab-display-job-log
     :bookmark-label "GitLab Job"
     :description "Job %s"
     :start gitlab-job-log--start
     :cleanup gitlab-job-log--kill))
  "Display descriptor of each GitLab object kind.
The table names the text property, identifier prefix, detail mode,
buffer namer, display command, bookmark labels, description format,
completion source and list visit behavior of a kind.  A job also
names its job-row name property, its property display command and
its streaming start and cleanup functions.")

(defun gitlab--display-job (job-id &optional repository)
  "Display the job log of JOB-ID in REPOSITORY."
  (gitlab-display-job-log job-id nil nil repository))

(defun gitlab--kind-property (kind property &optional default)
  "Return a field of KIND named PROPERTY, or DEFAULT."
  (declare (side-effect-free t))
  (let ((descriptor (alist-get kind gitlab--kind-descriptors)))
    (if (and descriptor (plist-member descriptor property))
        (plist-get descriptor property)
      default)))

(defun gitlab--kind-by-prefix (prefix)
  "Return the object kind whose display descriptor has PREFIX."
  (declare (side-effect-free t))
  (cl-some (lambda (entry)
             (when (equal prefix (plist-get (cdr entry) :prefix))
               (car entry)))
           gitlab--kind-descriptors))

(defun gitlab--kind-of-mode (mode)
  "Return the object kind whose detail mode MODE derives from, or nil."
  (declare (side-effect-free t))
  (cl-some (lambda (entry)
             (when (provided-mode-derived-p
                    mode (plist-get (cdr entry) :mode))
               (car entry)))
           gitlab--kind-descriptors))

(defun gitlab--kind-link-type (kind &optional list-p)
  "Return the Org link type of display KIND.
With LIST-P non-nil, return the type of the collection of KIND."
  (declare (side-effect-free t))
  (when-let* ((prefix (gitlab--kind-property kind :prefix)))
    (concat "gitlab-" prefix (if list-p "-list" ""))))

;;; Web URLs

;; A web URL names one GitLab object of one project on one instance, so
;; the package answers it with its own buffer.  The entry lives in
;; `browse-url-default-handlers', the alist that Emacs and packages
;; own, and `browse-url-handlers' stays with the user.  The shape of a
;; GitLab URL carries everything that the display needs: the host, the
;; project path, the object family and the number.  No list of
;; instances is necessary.

(defconst gitlab--browse-url-regexp
  (concat "\\`https?://\\([^/?#]+\\)/"
          "\\(.+?\\)/-/\\("
          (mapconcat #'regexp-quote (gitlab-data--url-paths) "\\|")
          "\\)/"
          "\\([0-9]+\\)")
  "Regexp that matches the web URL of a GitLab object.
Group 1 is the instance host, group 2 the project path, group 3 the
object family and group 4 the number.  The object families come from
the kind descriptors.  The text behind the number stays free, so a
/diffs suffix, a query string and a note anchor still match.")

(defun gitlab-browse-url (url &rest _arguments)
  "Open the GitLab object that URL names in its own buffer.
The function serves `browse-url-default-handlers', so `browse-url',
`browse-url-at-point' and every other caller reach the detail
buffer of a merge request, a work item, a pipeline or a job log.
URL names its
own instance and project, so a link of another project or of a
private instance opens the buffer of that project.  Return nil
when URL names no known object, and ignore ARGUMENTS, because a
display buffer takes a new window flag from its own command."
  (when-let* ((object (gitlab--url-object url))
              (display (gitlab--kind-property (car object) :display)))
    (funcall display (nth 1 object) (nth 2 object))
    t))

(defconst gitlab--browse-url-handler-entry
  (cons gitlab--browse-url-regexp #'gitlab-browse-url)
  "The alist entry that `gitlab-browse-url-handler' registers.")

(defun gitlab--set-browse-url-handler (symbol value)
  "Set SYMBOL to VALUE and register or remove the URL handler.
The handler lives in `browse-url-default-handlers', the alist that
Emacs and packages own.  `browse-url-handlers' stays with the
user."
  (set-default symbol value)
  (if value
      (add-to-list 'browse-url-default-handlers
                   gitlab--browse-url-handler-entry)
    (setq browse-url-default-handlers
          (delete gitlab--browse-url-handler-entry
                  browse-url-default-handlers))))

;;; Customization

(defcustom gitlab-auto-revert t
  "Non-nil if GitLab display buffers refresh themselves.
A display buffer then enables `auto-revert-mode'.  The refresh is
asynchronous, so Emacs never waits for glab."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-refresh-interval 30
  "Minimum seconds between automatic refreshes of a display buffer.
A manual \\[revert-buffer] always fetches.  A buffer whose status
still changes uses `gitlab-refresh-fast-interval' instead."
  :type 'natnum
  :group 'gitlab)

(defcustom gitlab-refresh-fast-interval 5
  "Minimum seconds between refreshes while a status still changes.
The value never exceeds `gitlab-refresh-interval'."
  :type 'natnum
  :group 'gitlab)

(defcustom gitlab-refresh-visible-only t
  "When non-nil, only a visible buffer refreshes automatically.
A buffer in no window is not stale, so an idle Emacs does not poll
GitLab for buffers that nobody reads.  A manual
\\[revert-buffer] always fetches."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-refresh-finished-pipelines t
  "When non-nil, a finished pipeline buffer does not poll.
A pipeline with a final status and no job whose status still
changes cannot change without a user action, so the stale check
returns nil and `auto-revert-mode' sends no request.  A manual
\\[revert-buffer] always fetches, so a restarted job appears
again."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-status-faces
  '(("success" . gitlab-status-success)
    ("passed" . gitlab-status-success)
    ("merged" . gitlab-status-merged)
    ("failed" . gitlab-status-failed)
    ("error" . gitlab-status-failed)
    ("running" . gitlab-status-running)
    ("pending" . gitlab-status-pending)
    ("preparing" . gitlab-status-pending)
    ("created" . gitlab-status-pending)
    ("scheduled" . gitlab-status-pending)
    ("waiting_for_resource" . gitlab-status-pending)
    ("manual" . gitlab-status-manual)
    ("canceled" . gitlab-status-canceled)
    ("cancelled" . gitlab-status-canceled)
    ("skipped" . gitlab-status-skipped)
    ("closed" . gitlab-status-closed)
    ("opened" . gitlab-status-opened))
  "Alist of status text to face.
The comparison ignores case.  A status that the alist does not
name keeps the default face.  The state of a merge request or of a
work item takes a face that fills its background, so the word
reads as the badge of the web interface."
  :type '(alist :key-type string :value-type face)
  :group 'gitlab)

(defcustom gitlab-date-fields
  '("created_at" "updated_at" "started_at" "finished_at" "merged_at"
    "closed_at" "prepared_at" "committed_at" "authored_date"
    "committed_date" "latest_build_started_at"
    "latest_build_finished_at")
  "Field names that take `gitlab-date'.
A list column compares a space against an underscore, so one
entry serves both views."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-id-fields
  '("id" "iid" "sha" "before_sha" "project_id" "source_project_id"
    "target_project_id" "pipeline_id" "job_id" "runner_id"
    "merge_commit_sha" "squash_commit_sha")
  "Field names that take `gitlab-id'.
Every field that names one object or one commit belongs here, so
`id', `iid', `project_id', `sha' and `before_sha' look alike."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-author-fields
  '("author" "assignee" "assignees" "reviewers" "user"
    "merge_user" "merged_by")
  "Field names that take `gitlab-author'.
A field that names a user belongs here.  A field that holds an
array of users takes the same faces on every entry."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-label-fields
  '("labels")
  "Field names whose list entries take `gitlab-label'.
Every entry of such a field takes the label face on its own run."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-show-author-username nil
  "When non-nil, show the account name beside an author name.
An author then renders as `Alice (@alice)'.  A nil value renders
the name alone, as `Alice'.  A user without a name keeps the
account name either way, because no other text names it."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-branch-fields
  '("source_branch" "target_branch" "ref")
  "Field names that take `gitlab-branch'.
A field that names a branch or a ref belongs here, so the branch
fields of a merge request and the ref of a pipeline look alike."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-tag-fields
  '("ref")
  "Field names that take `gitlab-tag' for a tag.
A pipeline answers a `tag' flag beside its ref, so a ref that the
flag marks a tag takes `gitlab-tag' instead of `gitlab-branch'."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-change-functions nil
  "Hook run after a display buffer renders changed data.
Each function receives KIND, ID and DATA: the resource kind, its
identifier and the decoded answer.  A list buffer passes its
collection kind in KIND and nil in ID."
  :type 'hook
  :group 'gitlab)

(defcustom gitlab-bug-reference t
  "Non-nil if a display buffer links the identifiers in its text.
A commit subject, a note body and a job trace then turn a reference
such as !12, #34 or &56 into a link to the web page of the object,
and a reference that starts with a project path links that
project.  The sigils follow `gitlab-data-identifier-signs'.  The
link comes from `bug-reference-mode', so its own keys follow it."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-goto-address t
  "Non-nil if a display buffer links the URLs in its text.
`goto-address-mode' then turns a URL of a job trace or of a note
body into a link, so the reader opens it with the keys of that
mode."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-browse-url-handler t
  "Non-nil if Emacs opens a GitLab web URL in a GitLab buffer.
A URL such as
https://gitlab.com/group/project/-/merge_requests/12 then opens the
buffer of that merge request, and a pipeline URL and a job URL
behave the same.  The package adds its entry to
`browse-url-default-handlers'; `browse-url-handlers' stays with
the user.  Set the option through Customize or `setopt', because a
plain `setq' leaves the entry in the alist."
  :type 'boolean
  :group 'gitlab
  :set #'gitlab--set-browse-url-handler)

;;; Faces

(defface gitlab-title
  '((t :inherit bold :height 1.1))
  "Face of the title line in a GitLab detail buffer."
  :group 'gitlab)

(defface gitlab-field-name
  '((t :inherit font-lock-variable-name-face))
  "Face of a field name in a GitLab detail buffer."
  :group 'gitlab)

(defface gitlab-id
  '((t :inherit marginalia-number))
  "Face of a GitLab identifier.
The face inherits `marginalia-number' and nothing else, so a theme
that styles Marginalia numbers styles a GitLab ID too.  Marginalia
stays optional, because Emacs ignores an undefined parent face."
  :group 'gitlab)

(defface gitlab-hash
  '((t :inherit magit-hash))
  "Face of a commit hash.
The face inherits `magit-hash', so a hash looks the same as in a
Magit log.  Magit stays optional."
  :group 'gitlab)

(defface gitlab-date
  '((t :inherit org-date))
  "Face of a timestamp field.
The face inherits `org-date', so a timestamp looks the same as in an
Org buffer.  Org stays optional, because Emacs ignores an undefined
parent face."
  :group 'gitlab)

(defface gitlab-author
  '((t :inherit magit-log-author))
  "Face of an author name.
The face inherits `magit-log-author', so an author looks the same
as in a Magit log.  Magit stays optional, because Emacs ignores an
undefined parent face."
  :group 'gitlab)

(defface gitlab-branch
  '((t :inherit magit-branch-remote))
  "Face of a branch name.
The face inherits `magit-branch-remote', so a branch looks the
same as in a Magit buffer.  Magit stays optional, because Emacs
ignores an undefined parent face."
  :group 'gitlab)

(defface gitlab-draft
  '((t :inherit shadow))
  "Face of a draft merge request.
The face inherits `shadow', so a draft reads as a title that waits
for work."
  :group 'gitlab)

(defface gitlab-conflict
  '((t :inherit warning))
  "Face of the conflict marker of a merge request.
The face inherits `warning', so the marker reads as a warning
against the status text beside it."
  :group 'gitlab)

(defface gitlab-behind
  '((t :inherit warning))
  "Face of the marker of a merge request behind its target branch.
The face inherits `warning', because the target branch holds commits
that the merge request lacks."
  :group 'gitlab)

(defface gitlab-tag
  '((t :inherit magit-tag))
  "Face of a tag name.
The face inherits `magit-tag', so a tag looks the same as in a
Magit buffer.  Magit stays optional, because Emacs ignores an
undefined parent face."
  :group 'gitlab)

(defface gitlab-label
  '((t :inherit org-tag))
  "Face of a label of a merge request or of a work item.
The face inherits `org-tag', so a label reads as a tag of an Org
outline.  Org stays optional, because Emacs ignores an undefined
parent face."
  :group 'gitlab)

(defface gitlab-error
  '((t :inherit error))
  "Face of an error message."
  :group 'gitlab)

(defface gitlab-status-success
  '((t :inherit success))
  "Face of a successful status."
  :group 'gitlab)

(defface gitlab-status-failed
  '((t :inherit error))
  "Face of a failed status."
  :group 'gitlab)

(defface gitlab-status-running
  '((t :inherit warning))
  "Face of a running status."
  :group 'gitlab)

(defface gitlab-status-pending
  '((t :inherit warning))
  "Face of a pending status."
  :group 'gitlab)

(defface gitlab-status-manual
  '((t :inherit font-lock-constant-face))
  "Face of a manual job status."
  :group 'gitlab)

(defface gitlab-status-canceled
  '((t :inherit shadow))
  "Face of a canceled status."
  :group 'gitlab)

(defface gitlab-status-skipped
  '((t :inherit shadow))
  "Face of a skipped status."
  :group 'gitlab)

(defface gitlab-status-opened
  '((t :inherit bold :background "#a6e22e" :foreground "#062329"))
  "Face of an open merge request or work item.
The colors match the Open badge of the GitLab web interface: dark
bold text on a green background."
  :group 'gitlab)

(defface gitlab-status-merged
  '((t :inherit bold :background "#66d9ef" :foreground "#062329"))
  "Face of a merged merge request.
The colors match the Merged badge of the GitLab web interface:
dark bold text on a cyan background."
  :group 'gitlab)

(defface gitlab-status-closed
  '((t :inherit bold :background "#f92672" :foreground "#062329"))
  "Face of a closed merge request or work item.
The colors match the Closed badge of the GitLab web interface:
dark bold text on a red background."
  :group 'gitlab)

(defface gitlab-table-header
  '((t :inherit bold))
  "Face of a hand-written table header."
  :group 'gitlab)

;;; Buffer state

(defvar-local gitlab--id nil
  "Identifier of the object in the current display buffer.")

(defvar-local gitlab--context nil
  "Project context of the current display buffer.
The value is the project path, with @HOST when the project lives on
another instance.  `gitlab--use-project-directory' sets it.  Buffer
names and the identity lookup use it.")

(defvar-local gitlab--context-local nil
  "Non-nil if `gitlab--context' is the checkout of the buffer.
A buffer of another project reads no local commit, so the Git views
stay out of the way.")

(defvar-local gitlab--identity nil
  "Identity of the current display buffer.
A list of the major mode, the object ID and the project context.
A display command compares it, so it finds an open buffer whatever
the user renamed it to.")

(defvar-local gitlab--scope nil
  "Scope of the current list buffer.
The value is `group' for a group list, and nil for a project, the
default scope.  `gitlab--use-project-directory' sets it, and
`gitlab--context' carries the group or the project context.")

(defvar gitlab--pending-scope nil
  "Scope that the next display buffer adopts.
A list command binds this variable around the mode call, because
`define-derived-mode' kills every local variable that a caller set
first and the mode body must know the scope of the collection.")

(defvar-local gitlab--target nil
  "Position target of the current display buffer, or nil.
A cons of the symbol `field' and a field name, of `job' and a job
ID, or of `row' and a list row ID.  A bookmark jump stores it
before the first fetch, and `gitlab--apply-target' moves point
there after that render.")

(defvar gitlab--old-root nil
  "Section tree saved across a mode re-entry in `gitlab--prepare-buffer'.")

(defvar gitlab--old-detail-row nil
  "Detail row saved across a mode re-entry in `gitlab--prepare-buffer'.")

(defvar gitlab--pending-target nil
  "Position target that the next display buffer must honor.
A bookmark jump binds this variable around the display command,
because the target belongs to the new buffer and not to the
caller.  `gitlab--init-display-buffer' copies it into the
buffer-local `gitlab--target'.")

(defvar-local gitlab--kind nil
  "Kind of the object in the current display buffer.
The value is `merge-request', `pipeline' or `job'.")

(defvar-local gitlab--label "GitLab"
  "Human name of the object kind in the current buffer.")

(defvar-local gitlab--parent-function nil
  "Function that opens the parent view of the current buffer.
`gitlab-go-to-parent' calls it.  A list buffer leaves it nil,
because a collection has no parent.  The merge request mode, the
pipeline mode and the job log mode set it.")

(defvar-local gitlab--parent-identity-function nil
  "Function that returns the identity of the parent view.
`gitlab--siblings' calls it with no argument.  The value is a list
of the major mode function of the parent buffer and the parent
object ID, or nil when the buffer knows no parent.  A parent that
is a list buffer passes nil as the ID, because a collection is one
object.  The project context of the current buffer completes the
identity, so the function is the sibling of `gitlab--parent-function'.")

(defvar-local gitlab--parent-label "parent view"
  "Human name of the parent view of the current buffer.
`gitlab-next-sibling' and `gitlab-previous-sibling' name it in a
`user-error' when the parent view is not open.")

(defvar-local gitlab--children-function nil
  "Function that returns the children of the current buffer in display order.
The function takes no argument and returns a list of cons cells of
the child ID and its optional name.  A detail buffer that holds a
collection of GitLab objects sets this, for example the job rows of
a pipeline.  A list buffer does not need it: `gitlab--children'
reads the rows that the buffer displays.")

(defvar-local gitlab--sibling-open-function nil
  "Function that opens a sibling of the current buffer.
It receives the ID and the optional name of the sibling entry.
`gitlab-next-sibling' and `gitlab-previous-sibling' call it.")

(defvar-local gitlab--fetch-function nil
  "Function that fetches the data of the current detail buffer.
It receives ID, SUCCESS and ERROR and returns a process object or
nil.")

(defvar-local gitlab--render-function nil
  "Function that renders the data of the current buffer.
It receives ID and DATA.  A list buffer sets it, because a table
is not a section tree.  A detail buffer leaves it nil and renders
through `gitlab--render-default' and `gitlab--sections-hook'.")

(defvar-local gitlab--last-data nil
  "Last decoded answer rendered in the current buffer.")

(defvar-local gitlab--raw-text nil
  "Raw glab answer of the last successful fetch.
The value is the exact standard output that `gitlab--last-data' was
decoded from.  A nil value means that the data layer merged more
than one answer, so a JSON export encodes `gitlab--last-data'.")

(defvar-local gitlab--rendered nil
  "Non-nil if the current buffer holds a rendered answer.")

(defvar-local gitlab--buffer-data nil
  "Decoded answer that the section inserters of the buffer read.
`gitlab--render-default' binds this variable to the answer of the
fetch, so an inserter reads the object without an argument.")

(defvar-local gitlab--sections-hook 'gitlab-detail-sections-hook
  "Hook variable that names the inserters of the current buffer.
`gitlab--render-default' runs the entries through
`magit-run-section-hook'.  A derived mode names the hook of its own
buffer kind.")

(defvar-local gitlab--title-function nil
  "Function that returns the title line of the current detail buffer.
It receives the object ID and the decoded answer.  A nil value
gives the generic title of `gitlab--label'.")

(defvar-local gitlab--field-keys-function nil
  "Function that returns the field order of the current buffer.
It receives the decoded answer.  A nil value keeps the JSON order.")

(defvar-local gitlab--last-fetch-time nil
  "Float time of the last fetch of the current buffer.")

(defvar-local gitlab--pending nil
  "In-flight fetch of the current buffer.
The value is a process object, or t while a synchronous fetch
runs.")

(defvar-local gitlab--refresh-requested nil
  "Non-nil if a refresh arrived during a running fetch.")

(defvar-local gitlab--last-error nil
  "Last fetch error of the current buffer, or nil.")

(defvar-local gitlab--fetch-marker nil
  "Token that identifies the running fetch of the current buffer.")

(defvar-local gitlab--origin-buffer nil
  "Buffer from which the current display buffer was opened.")

(defvar-local gitlab--header-line-format nil
  "Header line format of the current detail buffer.
`gitlab--set-error' shows the error text in the header line and
`gitlab--clear-error' restores this value.  A list buffer rebuilds
its header line instead, because `list-mode' owns it.")

(defvar-local gitlab-list--fetch-function nil
  "Function that fetches the collection of the current list buffer.
It receives SUCCESS and ERROR and returns a process object or nil.")

(defvar-local gitlab-list--rows-function nil
  "Function that turns collection DATA into the rows of the table.
The answer is a list of row structs that include `list-row'.")

(defvar-local gitlab-list--region-open-function nil
  "Function that opens the active region of the current list buffer.
`gitlab-list-open' calls it with no argument while a region is
active, before it reads the row at point.  The function returns
non-nil when it opened the region itself, nil to open the row at
point, and it signals a user error when the region names no valid
selection.  A nil value, the default, ignores the region.  A mouse
click names one row, so it never calls this function.")

(defvar-local gitlab-list--arguments nil
  "Extra REST query parameters of the current list buffer.")

(defvar-local gitlab--selection-end-function nil
  "Function that returns the end of the active selection of the buffer.
`gitlab--selection-end' reads the selected lines of a detail buffer
or a job log through it.  The evil layer installs a function here,
because evil hands a remapped command a linewise selection whose
region stops at the beginning of the last selected line, and that
line counts as selected too.  A nil value, the default, reads
`region-end'.  A list buffer needs no such function: a GitLab list
reads its selection through `list-mode-region-rows', which takes
the far end of the region into account on its own.")

(defvar-local gitlab-list--kind nil
  "Kind of the collection in the current list buffer.
The value is `merge-request' or `pipeline'.  `gitlab-change-functions'
receives this value because a list buffer has no single ID.")

;;; Small helpers

(defun gitlab--use-project-directory (&optional directory repository scope)
  "Set the directory and the project context of the current buffer.
DIRECTORY defaults to `gitlab-cli-directory-of', and REPOSITORY is
the explicit project of the display, or nil to read the context of
the directory.  The function sets both `default-directory' and the
buffer-local `gitlab-cli-directory' to the project root that
project.el reports, because glab must run in the project.  A
directory that belongs to no project stays as it is.

SCOPE names the collection of a list buffer as a cons of `group'
and a group context, or nil for a project.  A group buffer keeps no
`gitlab-repository', because glab takes a group and not a project,
and its context comes from SCOPE.  The buffer keeps REPOSITORY
buffer-locally, so a later auto refresh reads the same project.  A
bookmark jump and an xref definition take the project of their
record, and a display of another project replaces the value.  Pass
the value of the caller and not the value of an earlier display in
the same buffer.

The function also sets `gitlab--context', the identity of the
buffer, and remembers a project in `gitlab-repositories'.  A group
never enters that list, because the project prompt would offer it
as a project."
  (let* ((root (gitlab-cli--project-directory
                (or directory (gitlab-cli-directory-of))))
         (group (gitlab--scope-group scope))
         (repository (and (not group)
                          (gitlab-cli-repository-normalize repository)))
         (remote (gitlab-git-remote-context root))
         (context (if group
                      group
                    (or repository
                        (and gitlab-git-context-from-git remote)))))
    (setq-local default-directory root)
    (setq-local gitlab-cli-directory root)
    (setq-local gitlab-repository repository)
    (setq-local gitlab--scope (and group 'group))
    (setq-local gitlab--context context)
    (setq-local gitlab--context-local (and context (equal context remote)))
    (unless group
      (gitlab--remember-repository context))))

(defun gitlab--selection-end ()
  "Return the end of the active selection of the current buffer.
The value is the `region-end' unless `gitlab--selection-end-function'
names another end, which the evil layer does for a linewise visual
selection.  A list buffer reads its rows through
`list-mode-region-rows' instead."
  (if gitlab--selection-end-function
      (funcall gitlab--selection-end-function)
    (region-end)))

(defun gitlab--local-checkout-p ()
  "Return non-nil when the buffer shows the local checkout.
A display buffer without a project context keeps the old behavior
and reads the local commits, because its project is the directory
the user opened it from."
  (or (null gitlab--context) gitlab--context-local))

(defun gitlab--contextual-name (name context)
  "Return NAME with CONTEXT before the closing star."
  (declare (pure t) (side-effect-free t))
  (cond
   ((null context) name)
   ((string-suffix-p "*" name)
    (concat (substring name 0 -1) " " context "*"))
   (t (concat name " " context "*"))))

(defun gitlab--identity-buffer (mode id context)
  "Return the display buffer of MODE, ID and CONTEXT, or nil.
The function reads the buffer-local `gitlab--identity' of every
buffer, so the name of a buffer does not matter and a renamed
buffer stays reachable.  An indirect buffer never answers."
  (seq-find (lambda (buffer)
              (and (not (buffer-base-buffer buffer))
                   (with-current-buffer buffer
                     (equal gitlab--identity (list mode id context)))))
            (buffer-list)))

(defun gitlab--update-list-buffers-directory ()
  "Name the current buffer in `list-buffers-directory' by identifier.
`list-buffers' then shows the project and the object in the
identifier syntax of `gitlab-data-identifier'.  A list buffer has
no object ID and shows the project path alone.  A buffer without
a project leaves the variable nil, so `list-buffers' shows the
`default-directory'.

The value comes from the buffer-local `gitlab--kind', `gitlab--id'
and `gitlab--context', never from the buffer name, so a renamed
buffer keeps its identifier.  `gitlab--use-project-directory' sets
the context, so the helper reads no Git remote again."
  (let ((kind (or gitlab--kind gitlab-list--kind)))
    (setq-local list-buffers-directory
                (and kind
                     (gitlab-data-identifier
                      kind
                      gitlab--id
                      gitlab--context)))))

(defun gitlab--transitional-p (data)
  "Return non-nil when DATA holds a status that still changes.
DATA is one model object, a raw answer or a list of them."
  (declare (side-effect-free t))
  (cond
   ((gitlab-data-alist-p data) (gitlab-object-transitional-p data))
   ((gitlab-model-object-p data) (gitlab-object-transitional-p data))
   ((listp data) (cl-some #'gitlab-object-transitional-p data))
   (t nil)))

(defun gitlab--settled-p ()
  "Return non-nil when the current buffer needs no polling.
A pipeline buffer is settled when the pipeline status is final
and every job status is final too.  A list buffer is never
settled, because a new merge request or pipeline can arrive."
  (and (eq gitlab--kind 'pipeline)
       gitlab--last-data
       (gitlab-object-settled-p
        (gitlab-pipeline-from-json gitlab--last-data))))

(defun gitlab--refresh-delay ()
  "Return seconds to wait before the next automatic refresh.
A buffer with a status that still changes polls faster, up to the
upper bound of `gitlab-refresh-interval'."
  (if (gitlab--transitional-p gitlab--last-data)
      (min gitlab-refresh-fast-interval gitlab-refresh-interval)
    gitlab-refresh-interval))

(defun gitlab--buffer-stale-p (&optional _noconfirm)
  "Return non-nil when the current display buffer needs a refresh.
This is `buffer-stale-function' of a detail buffer and the answer of
`list-mode-stale-function' in a list buffer.  An
in-flight fetch is never interrupted.  With
`gitlab-refresh-visible-only', a buffer in no window is never
stale.  With `gitlab-refresh-finished-pipelines', a settled
pipeline buffer is never stale."
  (and (not gitlab--pending)
       (or (not gitlab-refresh-visible-only)
           (get-buffer-window (current-buffer) t))
       (not (and gitlab-refresh-finished-pipelines
                 (gitlab--settled-p)))
       (or (null gitlab--last-fetch-time)
           (>= (- (float-time) gitlab--last-fetch-time)
               (gitlab--refresh-delay)))))

(defun gitlab--error-message (error)
  "Return a printable message for ERROR."
  (declare (side-effect-free t))
  (cond
   ((null error) "")
   ((stringp error) error)
   ((and (consp error) (symbolp (car error)))
    (error-message-string error))
   (t (format "%s" error))))

(defun gitlab--clear-error ()
  "Forget the last fetch error of the current buffer."
  (setq gitlab--last-error nil)
  ;; A list buffer takes its header line from the library, which
  ;; rebuilds it on every print and on every sort, so the mode builds
  ;; it again instead of restoring a snapshot of it.
  (if (derived-mode-p 'list-mode)
      (tabulated-list-init-header)
    (setq-local header-line-format gitlab--header-line-format))
  (setq-local mode-line-process nil))

(defun gitlab--set-error (error)
  "Show ERROR in the current buffer without losing old content."
  (setq gitlab--last-error error)
  (let ((message (propertize
                  (format " Error: %s" (gitlab--error-message error))
                  'face 'gitlab-error)))
    (if (derived-mode-p 'tabulated-list-mode)
        (setq-local mode-line-process (list message))
      (setq-local header-line-format message))))

(defun gitlab--kill-pending ()
  "Cancel an in-flight fetch and forget its handle.
A fetch that chains a second request stores it in the
`gitlab-cli-follow-up' property, so this function cancels both.
Clear the buffer state before deleting the processes, because a
sentinel runs synchronously and must not see the old fetch as live."
  (let ((pending gitlab--pending))
    (setq gitlab--pending nil
          gitlab--refresh-requested nil
          gitlab--fetch-marker nil)
    (dolist (process (gitlab--pending-processes pending))
      (delete-process process))))

(defun gitlab--pending-processes (pending)
  "Return PENDING and every process that it chains."
  (when (processp pending)
    (cons pending
          (gitlab--pending-processes
           (process-get pending 'gitlab-cli-follow-up)))))

(put 'gitlab--kill-pending 'permanent-local-hook t)

;;; Refresh pipeline

(defun gitlab--revert-buffer (&rest _arguments)
  "Fetch and render the current display buffer again.
Ignoring ARGUMENTS, as `revert-buffer-function' requires.  A
list buffer reverts through `list-mode-revert', which reads the
collection through `list-mode-refresh-function', and a detail
buffer fetches its object.  The fetch is asynchronous, so this
function returns immediately."
  (if (derived-mode-p 'list-mode)
      (list-mode-revert)
    (gitlab--refresh)))

(defun gitlab--refresh ()
  "Fetch fresh data for the current detail buffer.
Run `gitlab--fetch-function' with the object ID and the two
callbacks.  A refresh requested while a fetch runs is remembered
and served when that fetch completes."
  (cond
   ((or (null gitlab--id) (null gitlab--fetch-function)) nil)
   (gitlab--pending
    (setq gitlab--refresh-requested t))
   (t
    (let* ((buffer (current-buffer))
           (id gitlab--id)
           (marker (list nil))
           (settled nil))
      (setq gitlab--pending t
            gitlab--fetch-marker marker)
      (let ((handle
             (condition-case error
                 (funcall gitlab--fetch-function
                          id
                          (lambda (data)
                            (setq settled t)
                            (gitlab--refresh-done buffer marker data nil
                                                  gitlab-cli-response-text))
                          (lambda (error)
                            (setq settled t)
                            (gitlab--refresh-done buffer marker nil error)))
               (error
                (setq settled t)
                (gitlab--refresh-done buffer marker nil error)
                nil))))
        (when (and (not settled) handle)
          (setq gitlab--pending handle)))))))

(defun gitlab--refresh-done (buffer marker data error &optional raw)
  "Finish one refresh of BUFFER.
MARKER identifies the fetch, DATA is the decoded answer and
ERROR is a condition or nil.  RAW is the exact glab text that DATA
was decoded from, or nil when the data layer merged two answers.
An error keeps the old content and shows the message in the header
line or the mode line."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (eq marker gitlab--fetch-marker)
        (setq gitlab--pending nil
              gitlab--fetch-marker nil
              gitlab--last-fetch-time (float-time))
        (if error
            (gitlab--set-error error)
          (gitlab--clear-error)
          (setq gitlab--raw-text (and (stringp raw) raw))
          (let ((changed (not (and gitlab--rendered
                                   (equal data gitlab--last-data)))))
            (when changed
              (setq gitlab--last-data data
                    gitlab--rendered t)
              (gitlab--render)
              (set-buffer-modified-p nil)
              (run-hook-with-args 'gitlab-change-functions
                                  (or gitlab--kind gitlab-list--kind)
                                  gitlab--id data))))
        (when gitlab--refresh-requested
          (setq gitlab--refresh-requested nil)
          (gitlab--refresh))))))

(defun gitlab--refresh-after-write (buffer)
  "Refresh BUFFER after a write that changed the object it shows.
Drop the cached list answer of the buffer kind, because a later
prompt must not offer the state before the write, and fetch a live
buffer again.  BUFFER may be dead, because a write outlives the
buffer that sent it, and a dead buffer drops every cached list."
  (if (buffer-live-p buffer)
      (with-current-buffer buffer
        (gitlab-cache-invalidate (or gitlab--kind gitlab-list--kind))
        (gitlab--revert-buffer))
    (gitlab-cache-invalidate)))

(defun gitlab--render ()
  "Render `gitlab--last-data' in the current buffer.
Keep point on the line that it was on before the render, by the
section of a detail buffer or by the key path of a list row, and
keep the column.  A list buffer needs no record of its own, because
`list-mode' restores point by the key path of the printed line.  Every
other window that shows the buffer keeps the line of its own point
too, because the render erases the text that a window point marker
points into.  A buffer with a position target moves point to that
target instead."
  (let ((record (unless (derived-mode-p 'list-mode)
                  (gitlab--point-record)))
        (windows (gitlab--window-records)))
    (let ((inhibit-read-only t))
      (funcall (or gitlab--render-function #'gitlab--render-default)
               gitlab--id gitlab--last-data))
    (when (and (derived-mode-p 'gitlab-detail-mode)
               (null gitlab--render-function))
      ;; Show the fresh tree once, with the visibility cache off, so
      ;; the cache keeps only the sections that a reader folded.
      (let ((magit-section-cache-visibility nil))
        (magit-section-show magit-root-section)))
    (unless (gitlab--apply-target)
      (when record (gitlab--restore-point record)))
    (gitlab--restore-window-points windows)
    (gitlab--update-list-buffers-directory)))

;;; Point keeping

(defun gitlab--line-text ()
  "Return the text of the current line without properties or padding."
  (string-trim-right
   (buffer-substring-no-properties (line-beginning-position)
                                   (line-end-position))))

(defun gitlab--line-occurrence (text)
  "Return the number of lines above point that hold TEXT.
The count is the ordinal of the line of point among the equal
lines of the buffer, so a renderer that keeps one of two equal
lines keeps the right one."
  (let ((origin (line-beginning-position)))
    (save-excursion
      (goto-char (point-min))
      (let ((count 0))
        (while (< (point) origin)
          (when (equal (gitlab--line-text) text)
            (setq count (1+ count)))
          (forward-line 1))
        count))))

(defun gitlab--line-property (property)
  "Return the first value of PROPERTY on the current line, or nil.
A table row splits its cells into many runs of text, so a property
of a child row can start after the padding that the printer put in
front of the first cell."
  (declare (side-effect-free t))
  (save-excursion
    (goto-char (line-beginning-position))
    (let ((end (line-end-position))
          (value nil))
      (while (and (not value) (< (point) end))
        (setq value (get-text-property (point) property))
        (unless value (forward-char 1)))
      value)))

(defun gitlab--line-identity ()
  "Return the identity of the line of point, or nil.
The identity is a cons of a kind and a value: `row' and the key
path of a list row, or `text' and a cons of the text of the line
and its ordinal among the equal lines above it.  A detail buffer
keeps point through the section at point instead, which
`gitlab--point-record' reads.  The key path names a child row by
its own key and by the keys above it, so a render that replaces a
child row keeps the place on that child.  A line of whitespace
alone has no identity, because its text would match every blank
line."
  (or (when-let* ((path (and (derived-mode-p 'list-mode)
                             (list-mode-key-path-at-point))))
        (cons 'row path))
      (let ((text (gitlab--line-text)))
        (unless (string-empty-p text)
          (cons 'text (cons text (gitlab--line-occurrence text)))))))

(defun gitlab--point-record (&optional position)
  "Return a record of the line at POSITION, or nil.
POSITION defaults to point.  A detail buffer records the section of
the line, the number of lines from the start of that section to the
line, and the column of POSITION.  A list buffer records the
identity of its row.  A buffer without a section falls back to the
identity of the line and to the distance from it, so a buffer that
holds no tree keeps point the same way."
  (let ((position (or position (point))))
    (or (when-let* ((section (and (derived-mode-p 'gitlab-detail-mode)
                                  (magit-section-at position))))
          (list :section section
                :line (- (line-number-at-pos position)
                         (line-number-at-pos (oref section start)))
                :column (- position
                           (save-excursion
                             (goto-char position)
                             (line-beginning-position)))))
        (gitlab--identity-record position))))

(defun gitlab--identity-record (position)
  "Return a record of the line identity at POSITION, or nil.
The record holds the identity of the nearest line above that has
one, the number of lines from that line to POSITION and the column
of POSITION.  Return nil when no line of the buffer has an
identity, because then there is no place to keep."
  (let ((offset 0)
        column
        identity)
    (save-excursion
      (goto-char position)
      (setq column (- (point) (line-beginning-position)))
      (beginning-of-line)
      (let ((done nil))
        (while (not done)
          (setq identity (gitlab--line-identity))
          (cond (identity (setq done t))
                ((bobp) (setq done t))
                (t
                 (setq offset (1+ offset))
                 (forward-line -1))))))
    (when identity
      (list :identity identity :offset offset :column column))))

(defun gitlab--goto-text (line)
  "Move point to the line that LINE names.
LINE is a cons of the text of a line and its ordinal among the
equal lines above it.  Return non-nil when the function found
such a line.  When the buffer holds fewer equal lines than the
ordinal, the last one serves, because a new line can push an old
one down, and the reader stays in the same part of the buffer."
  (let ((text (car line))
        (ordinal (cdr line))
        (index 0)
        (found nil)
        (last nil))
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward (concat "^" (regexp-quote text) "[ \t]*$")
                                nil t)
        (setq last (line-beginning-position))
        (unless (or found (< index ordinal))
          (setq found last))
        (setq index (1+ index))))
    (when (or found last)
      (goto-char (or found last))
      t)))

(defun gitlab--goto-identity (identity)
  "Move point to the line that IDENTITY names.
Return non-nil when the function found that line.  It leaves
point at `point-min' when it found none."
  (pcase identity
    (`(row . ,path) (list-mode-goto-key-path path))
    (`(text . ,line) (gitlab--goto-text line))
    (_ nil)))

(defun gitlab--record-position (record)
  "Return the buffer position that RECORD names, or nil.
A record of a detail buffer names a section, so the position is the
start of the section of the same identity, moved down by the
recorded number of lines and set to the recorded column.  A record
of a list buffer or of a buffer without a section names the line
instead, and a shorter line clips the column to its end."
  (when record
    (save-excursion
      (if-let* ((section (plist-get record :section)))
          (when (magit-section-goto-successor section
                                              (plist-get record :line)
                                              (plist-get record :column))
            (point))
        (goto-char (point-min))
        (when (gitlab--goto-identity (plist-get record :identity))
          (forward-line (plist-get record :offset))
          (let ((column (plist-get record :column)))
            (unless (zerop column)
              (goto-char (min (+ (line-beginning-position) column)
                              (line-end-position)))))
          (point))))))

(defun gitlab--restore-point (record)
  "Move point to the position that RECORD describes.
A nil RECORD moves point to the start of the buffer, because no
line carried an identity before the render.  The column of point
travels with the line, so a reader stays on the same column of the
same value."
  (goto-char (or (gitlab--record-position record) (point-min))))

(defun gitlab--window-records ()
  "Return the point record of every other window that shows the buffer.
Every window but the selected one contributes one cons of the
window and its record.  The selected window needs no entry,
because its point is the point of the buffer.  A window whose line
has no identity contributes a nil record."
  (let ((buffer (current-buffer))
        (selected (selected-window))
        records)
    (dolist (window (get-buffer-window-list buffer nil t))
      (unless (eq window selected)
        (push (cons window (gitlab--point-record (window-point window)))
              records)))
    records))

(defun gitlab--restore-window-points (records)
  "Move the point of every window of RECORDS to its recorded line.
A window whose line is gone shows the start of the buffer, and a
dead window stays alone."
  (dolist (record records)
    (let ((window (car record)))
      (when (window-live-p window)
        (set-window-point window
                          (or (gitlab--record-position (cdr record))
                              (point-min)))))))

(defun gitlab--force-render ()
  "Render the last data again, even when it did not change.
The notes command uses this after it fetched comments."
  (when gitlab--rendered
    (gitlab--render)
    (set-buffer-modified-p nil)))

;;; Value rendering

(defun gitlab--field-label (key)
  "Return the display label of the JSON field KEY."
  (declare (pure t) (side-effect-free t))
  (capitalize (replace-regexp-in-string "_" " " (symbol-name key))))

(defun gitlab--json-encode (value)
  "Return VALUE as compact JSON, or its printed form on failure.
The decoder uses the keyword `:false' for JSON false and nil for
JSON null, so the encoder binds both back to their JSON form."
  (declare (side-effect-free t))
  (condition-case nil
      (let ((json-false :false)
            (json-null nil))
        (json-encode value))
    (error (format "%S" value))))

;;; Text buttons

;; A link and a table row are text buttons of the type `gitlab-object'.
;; The type carries the mouse face, the follow link rule and the
;; action, so a renderer adds no mouse face of its own and the mode
;; keymap keeps RET, TAB and mouse-2.  Button properties are plain
;; symbols here, because `define-button-type' reserves the keyword
;; `:type' and `:supertype' alone.  The type keeps no keymap, because
;; an inherited `button-map' would bind RET and TAB and shadow the
;; mode keymap of a list row.

(defun gitlab--button-push (button)
  "Open the GitLab object of BUTTON.
A list buffer opens the row of the table, and every other buffer
opens the object at point, as `gitlab-open-at-point' documents."
  (when (integer-or-marker-p button)
    (goto-char button))
  (if (derived-mode-p 'gitlab-list-mode)
      (gitlab-list-open)
    (gitlab-open-at-point)))

(defun gitlab--button-follow-mouse-1-p (_position)
  "Return non-nil when one click follows the button at POSITION.
A list buffer keeps the left click for the selection, so a double
click toggles the row and the middle button opens it."
  (not (derived-mode-p 'gitlab-list-mode)))

(define-button-type 'gitlab-object
  'action #'gitlab--button-push
  'face nil
  'mouse-face 'highlight
  'follow-link #'gitlab--button-follow-mouse-1-p
  'keymap nil)

(defun gitlab--buttonize (start end &optional help)
  "Make the text between START and END a GitLab object button.
HELP is the text of the tooltip.  The text keeps its own faces,
because the type names no face."
  (make-text-button start end
                    :type 'gitlab-object
                    'help-echo help))

(defun gitlab--button-string (text &optional help)
  "Return TEXT as a GitLab object button.
HELP is the text of the tooltip."
  (make-text-button text nil
                    :type 'gitlab-object
                    'help-echo help))

(defun gitlab--nav-string (text property value &optional help)
  "Return TEXT as a button with navigation PROPERTY set to VALUE.
HELP is the text of the tooltip, and it defaults to VALUE.  The
button carries the mouse face and the action, so a renderer names
no mouse face of its own."
  (declare (pure t) (side-effect-free t))
  (gitlab--button-string (propertize text property value)
                         (or help (format "%s" value))))

;;; Text links

;; A display buffer links the object references of its text through
;; `bug-reference-mode' and the URLs of its text through
;; `goto-address-mode'.  Both modes fontify through jit-lock and mark
;; their text with an overlay, so no renderer carries a link of its
;; own and a copy of the text stays plain.

(defun gitlab--bug-reference-regexp ()
  "Return the regexp that matches a GitLab reference in text.
Group 1 is the link region, as `bug-reference-bug-regexp'
requires, and it covers group 2 to group 4.  Group 2 holds the
optional project path, group 3 the sigil and group 4 the number.
The sigils come from `gitlab-data-identifier-signs', and the path
needs one slash, so a bare word before a sigil never reads as a
project."
  (declare (side-effect-free t))
  (let ((signs (mapconcat (lambda (entry) (regexp-quote (cdr entry)))
                          gitlab-data-identifier-signs
                          "\\|"))
        (path "[[:alnum:]_.-]+\\(?:/[[:alnum:]_.-]+\\)+"))
    (concat "\\(?1:\\(?2:" path "\\)?\\(?3:" signs "\\)\\(?4:[0-9]+\\)\\)"
            "\\b")))

(defun gitlab--bug-reference-repository (project)
  "Return PROJECT on the instance of the current buffer.
A nil PROJECT answers the project context of the buffer.  A
reference of another project keeps the instance of the buffer,
because a project path alone names no instance."
  (declare (side-effect-free t))
  (let* ((context (or gitlab--context gitlab-repository))
         (host (car (gitlab-cli-repository-split context))))
    (cond
     ((null project) context)
     (host (concat project "@" host))
     (t project))))

(defun gitlab--bug-reference-url ()
  "Return the web URL of the reference at point.
`bug-reference-url-format' names this function, so the match data
of `bug-reference-bug-regexp' carries the sigil, the number and
the optional project."
  (let* ((kind (car (rassoc (match-string-no-properties 3)
                            gitlab-data-identifier-signs)))
         (id (match-string-no-properties 4))
         (project (match-string-no-properties 2)))
    (when kind
      (gitlab-web-url kind id (gitlab--bug-reference-repository project)))))

(defun gitlab--init-text-links ()
  "Link the references and the URLs of the current buffer.
The helper sets the buffer-local `bug-reference-bug-regexp' and
`bug-reference-url-format' before it enables the mode, because
`bug-reference-mode' runs no auto setup of its own when both hold
a value already."
  (when gitlab-bug-reference
    (setq-local bug-reference-bug-regexp (gitlab--bug-reference-regexp))
    (setq-local bug-reference-url-format #'gitlab--bug-reference-url)
    (bug-reference-mode 1))
  (when gitlab-goto-address
    (goto-address-mode 1)))

(defun gitlab--format-object (object)
  "Return a readable one-line form of the decoded OBJECT."
  (declare (side-effect-free t))
  (let ((object (gitlab-object-raw object)))
    (gitlab--format-raw-object object)))

(defun gitlab--format-raw-object (object)
  "Return a readable one-line form of the raw decoded OBJECT."
  (declare (side-effect-free t))
  (let ((username (gitlab-data-field "username" object))
        (name (gitlab-data-field "name" object))
        (title (gitlab-data-field "title" object))
        (iid (gitlab-data-field "iid" object))
        (status (gitlab-data-field "status" object))
        (id (gitlab-data-field "id" object))
        (web-url (gitlab-data-field "web_url" object))
        (text (gitlab-data-field "text" object))
        (label (gitlab-data-field "label" object)))
    (cond
     ((and username name)
      (if gitlab-show-author-username
          (format "%s (@%s)" name username)
        (format "%s" name)))
     (username
      (format "@%s" username))
     ((and id status)
      (if (or (gitlab-data-field "ref" object)
              (gitlab-data-field "sha" object))
          (gitlab--nav-string (format "#%s %s" id status)
                              'gitlab-pipeline-id (gitlab-data-id-string id)
                              "Open the pipeline")
        (if web-url
            (gitlab--nav-string (format "#%s %s" id status)
                                'gitlab-url web-url
                                "Open in the browser")
          (format "#%s %s" id status))))
     ((and title iid)
      (if web-url
          (gitlab--nav-string (format "%s (!%s)" title iid)
                              'gitlab-url web-url "Open in the browser")
        (format "%s (!%s)" title iid)))
     ((and text label) text)
     (t (gitlab--json-encode object)))))

(defun gitlab--format-value (value)
  "Return VALUE as display text."
  (declare (side-effect-free t))
  (cond
   ((eq value :false) "no")
   ((eq value t) "yes")
   ((null value) "-")
   ((stringp value) (if (string-empty-p value) "-" value))
   ((numberp value) (number-to-string value))
   ((gitlab-model-object-p value) (gitlab--format-object value))
   ((gitlab-data-alist-p value) (gitlab--format-object value))
   ((listp value)
    (if value
        (mapconcat #'gitlab--format-value value ", ")
      "-"))
   (t (format "%s" value))))

(defun gitlab--format-labels (value)
  "Return the decoded label list VALUE as display text.
Every label takes the face `gitlab-label'.  A value that is no list
of labels goes through `gitlab--format-value', so nil, an empty
list and a string keep their plain text."
  (declare (side-effect-free t))
  (if (and (listp value) value (not (gitlab-data-alist-p value)))
      (mapconcat (lambda (label)
                   (gitlab--propertize (gitlab--format-value label)
                                       'gitlab-label))
                 value ", ")
    (gitlab--format-value value)))

(defun gitlab--propertize (string face)
  "Return STRING painted with FACE under both face properties.
`face' names FACE for a caller that reads a text property, and
`font-lock-face' keeps the paint.  `magit-section-mode' sets
`font-lock-defaults', so `font-lock-mode' turns on in a detail
buffer, and fontification removes a plain `face' property.  A run
that already carries a face keeps it, so a stamped timestamp
survives."
  (declare (pure t) (side-effect-free t))
  (let* ((text (copy-sequence string))
         (position 0)
         (end (length text)))
    (while (< position end)
      (let* ((next-face (or (next-single-property-change
                             position 'face text end)
                            end))
             (next-lock (or (next-single-property-change
                             position 'font-lock-face text end)
                            end))
             (next (min next-face next-lock))
             (existing (or (get-text-property position 'face text)
                           (get-text-property position 'font-lock-face text))))
        (if existing
            (progn
              (unless (get-text-property position 'face text)
                (put-text-property position next 'face existing text))
              (unless (get-text-property position 'font-lock-face text)
                (put-text-property position next 'font-lock-face existing text)))
          (put-text-property position next 'face face text)
          (put-text-property position next 'font-lock-face face text))
        (setq position next)))
    text))

(defun gitlab--format-author (value)
  "Return author VALUE as display text with the `gitlab-author' face.
The name takes `gitlab-author' and the account name takes
`gitlab-id'.  VALUE is a user object, a decoded user alist, a
plain name, or nil.  `gitlab-show-author-username' decides
whether the account name follows the name."
  (declare (side-effect-free t))
  (when (gitlab-user-p value)
    (setq value (delq nil (list (and (gitlab-user-name value)
                                    (cons 'name (gitlab-user-name value)))
                               (and (gitlab-user-username value)
                                    (cons 'username
                                          (gitlab-user-username value)))))))
  (cond
   ((gitlab-data-alist-p value)
    (let ((name (gitlab-data-field "name" value))
          (username (gitlab-data-field "username" value)))
      (cond
       ((and name username)
        (if gitlab-show-author-username
            (concat (gitlab--propertize (format "%s" name) 'gitlab-author)
                    " ("
                    (gitlab--propertize (format "@%s" username) 'gitlab-id)
                    ")")
          (gitlab--propertize (format "%s" name) 'gitlab-author)))
       (username
        (gitlab--propertize (format "@%s" username) 'gitlab-id))
       (name
        (gitlab--propertize (format "%s" name) 'gitlab-author))
       (t (gitlab--propertize (gitlab--format-object value)
                             'gitlab-author)))))
   ((and (stringp value) (not (string-empty-p value)))
    (gitlab--propertize value 'gitlab-author))
   (t (gitlab--format-value value))))

(defun gitlab--format-author-list (value)
  "Return the users of VALUE as display text with their faces.
VALUE is a decoded user object, an array of user objects, a plain
name or nil.  Every name takes `gitlab-author' and every account
name takes `gitlab-id', so a detail field looks like a list
column.  `gitlab-show-author-username' decides whether an account
name follows its name."
  (declare (side-effect-free t))
  (if (and (listp value)
           value
           (not (gitlab-data-alist-p value)))
      (mapconcat #'gitlab--format-author value ", ")
    (gitlab--format-author value)))

(defun gitlab--format-branch (value &optional tag)
  "Return branch or ref VALUE as display text with `gitlab-branch'.
TAG is the decoded `tag' flag of the object that holds VALUE, so a
ref of a tag takes `gitlab-tag'."
  (declare (pure t) (side-effect-free t))
  (if (and (stringp value) (not (string-empty-p value)))
      (gitlab--propertize value (if (gitlab--tag-flag-p tag)
                                    'gitlab-tag
                                  'gitlab-branch))
    (gitlab--format-value value)))

(defun gitlab--date-value (value)
  "Return timestamp VALUE as a `list-time' value or display text.
VALUE is the ISO 8601 text of a GitLab answer or of `git log %aI'.
A text that is no timestamp stays as it is."
  (declare (side-effect-free t))
  (if (stringp value)
      (let ((time (ignore-errors (date-to-time value))))
        (if time
            (list-time-create :time time
                              :format "%Y-%m-%d %H:%M:%S"
                              :zone t
                              :face 'gitlab-date)
          value))
    (gitlab--format-value value)))

(defun gitlab--format-date (value)
  "Return timestamp VALUE in one readable form.
VALUE is the ISO 8601 text of a GitLab answer or of `git log %aI',
which carries either a Z suffix or an offset.  Both name one
instant, so both print in the same clock.  The clock is UTC,
because a GitLab answer is UTC and the timestamp prefix of a job
trace shows UTC too.  A text that is no timestamp returns as it
is."
  (let ((date (gitlab--date-value value)))
    (if (list-time-p date)
        (list-value-text date)
      date)))

(defun gitlab--format-duration (value)
  "Return seconds VALUE as hours, minutes and seconds."
  (declare (pure t) (side-effect-free t))
  (if (numberp value)
      (let* ((total (round value))
             (hours (/ total 3600))
             (minutes (/ (% total 3600) 60))
             (seconds (% total 60)))
        (cond
         ((> hours 0) (format "%dh %dm %ds" hours minutes seconds))
         ((> minutes 0) (format "%dm %ds" minutes seconds))
         (t (format "%ds" seconds))))
    (gitlab--format-value value)))

(defun gitlab--elapsed-seconds (timestamp)
  "Return the seconds between TIMESTAMP and now, or nil.
TIMESTAMP is the ISO 8601 text of a GitLab answer, and the answer
takes no negative value."
  (declare (side-effect-free t))
  (when (and (stringp timestamp) (not (string-empty-p timestamp)))
    (let ((start (ignore-errors (float-time (date-to-time timestamp)))))
      (when start
        (max 0 (- (float-time) start))))))

(defun gitlab--status-face (status)
  "Return the face for STATUS, or nil."
  (declare (side-effect-free t))
  (when (stringp status)
    (cdr (assoc-string status gitlab-status-faces t))))

(defun gitlab--date-field-p (key)
  "Return non-nil when KEY names a date field.
A space and an underscore are the same, so one entry serves a
field name and a list column name."
  (declare (side-effect-free t))
  (gitlab--field-name-p
   (replace-regexp-in-string " " "_" (format "%s" key))
   gitlab-date-fields))

(defun gitlab--field-name-p (key names)
  "Return non-nil when KEY names a field of the list NAMES.
KEY is a symbol or a string, and the comparison ignores case."
  (declare (pure t) (side-effect-free t))
  (when (or (symbolp key) (stringp key))
    (let ((name (if (symbolp key) (symbol-name key) key)))
      (cl-some (lambda (other)
                 (string-equal-ignore-case other name))
               names))))

(defun gitlab--author-field-p (key)
  "Return non-nil when KEY names an author field."
  (declare (side-effect-free t))
  (gitlab--field-name-p key gitlab-author-fields))

(defun gitlab--tag-flag-p (value)
  "Return non-nil when VALUE is a true flag.
JSON false decodes to `:false', so a plain truth test would read a
false flag as true."
  (declare (pure t) (side-effect-free t))
  (and value (not (eq value :false))))

(defun gitlab--field-value-face (key value &optional data)
  "Return the face for the value of field KEY holding VALUE.
DATA is the object that holds KEY, when the caller has it.  A ref
that the `tag' flag of DATA marks a tag takes `gitlab-tag'."
  (declare (side-effect-free t))
  (cond
   ((and (stringp value) (gitlab--status-face value)))
   ((gitlab--status-face (symbol-name key)))
   ((gitlab--author-field-p key) 'gitlab-author)
   ((and (gitlab--field-name-p key gitlab-tag-fields)
         (gitlab--tag-flag-p (gitlab-data-field
                              "tag" (gitlab-object-raw data))))
    'gitlab-tag)
   ((gitlab--field-name-p key gitlab-branch-fields) 'gitlab-branch)
   ((gitlab--date-field-p key) 'gitlab-date)
   ((gitlab--field-name-p key gitlab-id-fields) 'gitlab-id)
   ((eq key 'title) 'gitlab-title)
   (t nil)))

(defun gitlab--format-field-value (key value &optional data)
  "Return the display text of KEY with VALUE, including navigation.
DATA is the object that holds KEY, when the caller has it."
  (declare (side-effect-free t))
  (let ((text
         (cond
          ((gitlab--author-field-p key)
           (gitlab--format-author-list value))
          ((gitlab--field-name-p key gitlab-label-fields)
           (gitlab--format-labels value))
          ((eq key 'web_url)
           (if (stringp value)
               (gitlab--nav-string value 'gitlab-url value "Open in the browser")
             (gitlab--format-value value)))
          ((and (memq key '(pipeline head_pipeline))
                (or (gitlab-data-alist-p value)
                    (gitlab-pipeline-ref-p value)))
           (let* ((pipeline (gitlab-pipeline-ref-from-json value))
                  (id (gitlab-pipeline-ref-id pipeline))
                  (status (gitlab-pipeline-ref-status pipeline)))
             (if id
                 (gitlab--nav-string
                  (format "#%s %s" id
                          (if (string-empty-p status)
                              "pipeline"
                            status))
                  'gitlab-pipeline-id id
                  "Open the pipeline")
               (gitlab--format-value value))))
          ((gitlab--date-field-p key)
           (gitlab--format-date value))
          ((memq key '(duration queued_duration))
           (gitlab--format-duration value))
          (t (gitlab--format-value value)))))
    (if-let* ((face (and (not (gitlab--author-field-p key))
                         (gitlab--field-value-face key value data))))
        (gitlab--propertize text face)
      text)))

(cl-defstruct (gitlab-detail-link
               (:constructor gitlab-detail-link-create))
  "Typed value of an internal GitLab object link in a detail map.
TEXT is the printed text with its navigation and button properties,
and ACTION is a function of no arguments that opens the object."
  text action)

(cl-defmethod list-value-text ((value gitlab-detail-link))
  "Return VALUE as its text with the link value attached."
  (let* ((text (copy-sequence (gitlab-detail-link-text value)))
         (end (length text)))
    (put-text-property 0 end 'list-value value text)
    text))

(cl-defmethod list-value-visit ((value gitlab-detail-link))
  "Open the object that VALUE names."
  (funcall (gitlab-detail-link-action value)))

(cl-defgeneric gitlab-detail-map (object)
  "Return OBJECT as an ordered detail map for `list-detail-mode'.
Keys are field labels without the colon, and the values are strings
or typed values.  A resource family implements one method for its
domain struct and keeps the field order and display semantics of its
detail buffer.")

(defun gitlab--detail-value (key value data)
  "Return the detail map value of KEY with VALUE and raw DATA.
The text keeps the display semantics of `gitlab--format-field-value'.
A web URL becomes a `url' value, and an internal object link becomes
a `gitlab-detail-link' that carries the navigation properties of the
field text."
  (declare (side-effect-free t))
  (let ((text (gitlab--format-field-value key value data)))
    (cond
     ((and (eq key 'web_url)
           (stringp value)
           (not (string-empty-p value)))
      (url-generic-parse-url value))
     ((and (stringp text)
           (> (length text) 0)
           (get-text-property 0 'gitlab-pipeline-id text))
      (let* ((id (get-text-property 0 'gitlab-pipeline-id text))
             (url (or (gitlab-object-web-url value)
                      (gitlab-object-web-url data)))
             (context (nth 2 (and url (gitlab--url-object url)))))
        (gitlab-detail-link-create
         :text text
         :action (lambda ()
                   (gitlab-display-pipeline
                    id (or context gitlab-repository))))))
     ((and (stringp text)
           (> (length text) 0)
           (get-text-property 0 'gitlab-url text))
      (let ((url (get-text-property 0 'gitlab-url text)))
        (gitlab-detail-link-create
         :text text
         :action (lambda () (browse-url url)))))
     (t text))))

(defun gitlab--detail-map-entries (object entries keys)
  "Return the ordered detail map of OBJECT from ENTRIES and KEYS.
ENTRIES is an alist of symbol keys to normalized values.  A key that
ENTRIES lacks reads its value from the raw answer of OBJECT.  KEYS
selects and orders the fields, and an empty KEYS selects no field."
  (let ((raw (gitlab-object-raw object)))
    (mapcar (lambda (key)
              (let ((pair (assq key entries)))
                (cons (gitlab--field-label key)
                      (gitlab--detail-value
                       key
                       (if pair
                           (cdr pair)
                         (gitlab-data-field key raw))
                       object))))
            keys)))

(defun gitlab--field-at-point ()
  "Return the field name at point or just before it."
  (or (get-text-property (point) 'gitlab-field)
      (and (> (point) (point-min))
           (get-text-property (1- (point)) 'gitlab-field))))

(defun gitlab--goto-field (field)
  "Move point to the first line of FIELD."
  (gitlab--goto-property 'gitlab-field field))

(defun gitlab--goto-property (property value)
  "Move point to the first line whose PROPERTY equals VALUE.
Return non-nil when the function found a line.  The renderers
attach the text properties that this helper reads, so a bookmark
can name a field line or a job row instead of a buffer position.
A list row indents its first cell, so the property can start behind
the beginning of the line, and the helper reads the whole line."
  (goto-char (point-min))
  (let ((found nil))
    (while (and (not found) (not (eobp)))
      (when (equal (gitlab--line-property property) value)
        (setq found t))
      (unless found (forward-line 1)))
    (if found
        (beginning-of-line)
      (goto-char (point-min)))
    found))

;;; Sections

;; A detail buffer is a tree of `magit-section' objects, so folding,
;; point keeping and imenu all key on a section and not on a text
;; property.  The root section names the buffer kind, so two kinds
;; never share a section identity and a fold of one buffer never
;; reaches another.  One section covers each field line, and a list
;; below the fields is a group section with one child per entry.

(defcustom gitlab-detail-sections-hook
  '(gitlab-insert-title gitlab-insert-fields)
  "Functions that insert the sections of a detail buffer.
`gitlab--render-default' runs the entries in order through
`magit-run-section-hook'.  Remove an entry to drop a section, or
move an entry to change the order of the sections.

An entry takes no arguments and inserts through
`magit-insert-section'.  It reads the decoded answer of the buffer
from `gitlab--buffer-data'."
  :type '(repeat function)
  :group 'gitlab)

(defun gitlab--insert-title (title)
  "Insert TITLE as the title section of the current buffer.
The heading carries `gitlab-title', and a blank line follows the
section, so a reader sees the title above the field table."
  (magit-insert-section (gitlab-title 'title)
    (magit-insert-heading (gitlab--propertize title 'gitlab-title)))
  (insert "\n"))

(defun gitlab-insert-title ()
  "Insert the title section of the current detail buffer.
The buffer-local `gitlab--title-function' builds the heading.  The
generic title names `gitlab--label' when that function is nil."
  (gitlab--insert-title
   (if gitlab--title-function
       (funcall gitlab--title-function gitlab--id gitlab--buffer-data)
     (format "%s %s" gitlab--label (or gitlab--id "")))))

(defun gitlab--insert-group-heading (heading)
  "Insert HEADING as the heading line of the current group section.
The heading carries `gitlab-title', and a blank line follows it, so
the rows of the group start below the name."
  (magit-insert-heading (gitlab--propertize heading 'gitlab-title))
  (insert "\n"))

(defun gitlab--insert-fields (data &optional keys)
  "Insert the field table of DATA as one section per field line.
KEYS selects and orders the fields, and nil keeps the JSON order.
The whole line carries `gitlab-field' with the JSON key, so a
command or a bookmark reaches the field from any column of it."
  (let* ((data (gitlab-object-raw data))
         (keys (or keys (mapcar #'car data)))
         (labels (mapcar (lambda (key)
                           (concat (gitlab--field-label key) ":"))
                         keys))
         (width (apply #'max 0 (mapcar #'length labels))))
    (dolist (key keys)
      (magit-insert-section (gitlab-field key)
        (let ((start (point)))
          (insert (gitlab--propertize
                   (format (format "%%-%ds " width)
                           (concat (gitlab--field-label key) ":"))
                   'gitlab-field-name))
          (insert (gitlab--format-field-value
                   key (gitlab-data-field key data) data))
          (add-text-properties start (point) (list 'gitlab-field key))
          (insert "\n"))))))

(defun gitlab-insert-fields ()
  "Insert the field table of the current detail buffer.
The buffer-local `gitlab--field-keys-function' selects and orders
the fields, and the JSON order serves when it is nil."
  (gitlab--insert-fields gitlab--buffer-data
                         (and gitlab--field-keys-function
                              (funcall gitlab--field-keys-function
                                       gitlab--buffer-data))))

(defun gitlab--render-sections (kind)
  "Render the sections of KIND in the current buffer from `gitlab--last-data'.
The root section carries KIND, so two buffer kinds never share a
section identity."
  (let ((inhibit-read-only t)
        (gitlab--buffer-data gitlab--last-data))
    (erase-buffer)
    (magit-insert-section (gitlab-detail (or kind 'detail))
      (magit-run-section-hook gitlab--sections-hook))))

(defun gitlab--render-fields (title data &optional keys)
  "Render TITLE and the field table of DATA in the current buffer.
KEYS selects and orders the fields.  The function erases the buffer
and opens the root section, so a caller without a fetch renders a
detail buffer on its own."
  (let ((inhibit-read-only t)
        (gitlab--buffer-data data))
    (erase-buffer)
    (magit-insert-section (gitlab-detail (or gitlab--kind 'detail))
      (gitlab--insert-title title)
      (gitlab--insert-fields data keys))
    (let ((magit-section-cache-visibility nil))
      (magit-section-show magit-root-section))))

(defun gitlab--render-default (_id data)
  "Render DATA as the section tree of the current detail buffer.
The buffer-local `gitlab--sections-hook' names the inserters, and
`gitlab--render' shows the fresh tree."
  (let ((gitlab--last-data (or data gitlab--last-data)))
    (gitlab--render-sections gitlab--kind)))

;;; Imenu

(defun gitlab--section-name (section)
  "Return the imenu name of SECTION.
A section with a heading answers the text of that heading, because
the heading carries the count or the status of the object.  A field
section answers the label of its JSON key.  A list-detail section
answers its key path."
  (pcase (oref section type)
    ((or 'gitlab-title 'gitlab-group)
     (string-trim
      (buffer-substring-no-properties (oref section start)
                                      (oref section content))))
    ('gitlab-field (gitlab--field-label (oref section value)))
    (_ (let ((path (oref section value)))
         (if (and (listp path) path)
             (mapconcat #'list-detail--key-text path " / ")
           (format "%s" path))))))

(defun gitlab--imenu-index ()
  "Return an imenu index of the title, the groups and the field lines.
The index walks the section tree, so a renderer adds no imenu entry
of its own.  A list-detail section joins the index through its key
path."
  (let (index)
    (magit-map-sections
     (lambda (section)
       (when (or (memq (oref section type)
                       '(gitlab-title gitlab-group gitlab-field))
                 (and (eq (oref section type) 'magit-section)
                      (listp (oref section value))
                      (oref section value)))
         (push (cons (gitlab--section-name section) (oref section start))
               index))))
    (sort index (lambda (a b) (< (cdr a) (cdr b))))))

;;; Navigation

(defun gitlab--url-object (url)
  "Return (KIND ID CONTEXT) of the GitLab object that URL names, or nil.
A URL of another family, such as a merge request page of another
project, still names its object; an unknown family answers nil."
  (when (and (stringp url)
             (string-match gitlab--browse-url-regexp url))
    (let ((host (match-string 1 url))
          (path (match-string 2 url))
          (kind (gitlab-data--kind-from-url-path (match-string 3 url)))
          (id (match-string 4 url)))
      (when kind
        (list kind
              id
              (gitlab-cli-repository-normalize
               (format "https://%s/%s" host path)))))))

(defun gitlab--identifier-object (kind text context source)
  "Return the object of KIND that TEXT names, as a list.
The answer holds KIND, ID, CONTEXT and SOURCE.  A TEXT that carries
a repository part, such as group/project!12, names that repository;
otherwise CONTEXT serves.  A list cell of a group list carries the
full identifier, so one row of another project keeps its own
project."
  (declare (pure t) (side-effect-free t))
  (when (and text (not (string-empty-p (format "%s" text))))
    (let* ((split (gitlab-data-identifier-split kind
                                                (gitlab-data-id-string text)))
           (repository (car split)))
      (list kind (cdr split)
            (if (and repository (not (string-empty-p repository)))
                repository
              context)
            source))))

(defun gitlab--kind-property-object ()
  "Return (KIND . VALUE) of the kind text property at point, or nil."
  (cl-some (lambda (entry)
             (let ((value (get-text-property
                           (point) (plist-get (cdr entry) :property))))
               (when value
                 (cons (car entry) value))))
           gitlab--kind-descriptors))

(defun gitlab--property-object ()
  "Return (KIND ID CONTEXT SOURCE) from the text property at point.
SOURCE is `property', or `url' for a web URL of the object."
  (if-let* ((object (gitlab--kind-property-object)))
      (gitlab--identifier-object
       (car object) (cdr object) gitlab--context 'property)
    (when-let* ((url (or (get-text-property (point) 'gitlab-url)
                         (let ((value (list-value-at-point)))
                           (and (url-p value)
                                (url-recreate-url value))))))
      (when-let* ((object (gitlab--url-object url)))
        (append object '(url))))))

(defun gitlab--buffer-object ()
  "Return (KIND ID CONTEXT buffer) of the display buffer, or nil."
  (when (and gitlab--kind gitlab--id)
    (list gitlab--kind gitlab--id gitlab--context 'buffer)))

(defun gitlab--point-object ()
  "Return (KIND ID CONTEXT SOURCE) of the GitLab object at point, or nil.
SOURCE is `property' for a text property, `buffer' for the display
buffer and `url' for a web URL.  A property and the buffer win over
the URL, because they name the object that the reader sees."
  (or (gitlab--property-object)
      (gitlab--buffer-object)
      (when-let* ((url (thing-at-point 'url t)))
        (when-let* ((object (gitlab--url-object url)))
          (append object '(url))))))

(defun gitlab--object-at-point (&optional kind)
  "Return (KIND ID CONTEXT SOURCE) of the GitLab object at point, or nil.
KIND, when non-nil, names the wanted kind.  A target of another
kind signals a user error, because a silent fallback would act on a
different object than point names."
  (when-let* ((object (gitlab--point-object)))
    (let ((object-kind (car object))
          (id (cdr (gitlab-data-identifier-split
                    (car object)
                    (gitlab-data-id-string (nth 1 object)))))
          (context (nth 2 object))
          (source (nth 3 object)))
      (when (and kind (not (eq object-kind kind)))
        (user-error "Point names %s, not a %s"
                    (gitlab-data-identifier object-kind id context)
                    (replace-regexp-in-string
                     "-" " " (symbol-name kind))))
      (list object-kind id context source))))

(defun gitlab--target-elsewhere-p (object)
  "Return non-nil when OBJECT is not the object of the current buffer.
A write from a list row, from a web URL or from another buffer acts
on an object that the reader does not see in a detail buffer, so the
command confirms it."
  (not (and (derived-mode-p 'gitlab-detail-mode)
            (eq (car object) gitlab--kind)
            (equal (nth 1 object) (gitlab-data-id-string gitlab--id))
            (equal (nth 2 object) gitlab--context))))

(defun gitlab--kind-mode (kind)
  "Return the detail mode function of KIND."
  (declare (side-effect-free t))
  (gitlab--kind-property kind :mode))

(defun gitlab--write-buffer (kind id context)
  "Return the buffer that a write of KIND, ID and CONTEXT refreshes.
A live detail buffer of that object wins.  The current buffer serves
next when it shows GitLab data, because a list buffer shows the
collection that holds the object.  Return nil in every other
buffer, so the write touches no foreign buffer."
  (or (gitlab--identity-buffer (gitlab--kind-mode kind) id context)
      (when (derived-mode-p 'gitlab-detail-mode 'gitlab-list-mode)
        (current-buffer))))

(defun gitlab--report-error (buffer error)
  "Report in BUFFER the ERROR, or in the echo area without a GitLab buffer."
  (if (and (buffer-live-p buffer)
           (with-current-buffer buffer
             (derived-mode-p 'gitlab-detail-mode 'gitlab-list-mode)))
      (with-current-buffer buffer
        (gitlab--set-error error))
    (message "%s" (gitlab--error-message error))))

(defun gitlab-open-at-point ()
  "Open the GitLab object at point.
Read the text properties that the renderers attach: a job opens
its log, a pipeline opens its detail buffer, a merge request or
work item opens its detail buffer, a commit opens its own view and
a web URL opens the browser."
  (interactive nil gitlab-detail-mode)
  (cond
   ((when-let* ((object (gitlab--kind-property-object)))
      (let* ((kind (car object))
             (value (cdr object))
             (name-property (gitlab--kind-property kind :name-property))
             (name (and name-property
                        (get-text-property (point) name-property)))
             (property-display (gitlab--kind-property
                                kind :property-display)))
        (if property-display
            (funcall property-display value name)
          (funcall (gitlab--kind-property kind :display) value))
        t)))
   ((get-text-property (point) 'gitlab-commit-sha)
    (gitlab-git-show-commit (get-text-property (point) 'gitlab-commit-sha)))
   ((get-text-property (point) 'gitlab-url)
    (browse-url (get-text-property (point) 'gitlab-url)))
   ((when-let* ((value (list-value-at-point)))
      (list-value-visit value)
      t))
   (t (user-error "No GitLab object at point"))))

(defun gitlab-mouse-open-at-point (event)
  "Open the GitLab object at the click EVENT."
  (interactive "e" gitlab-detail-mode)
  (mouse-set-point event)
  (gitlab-open-at-point))

(defun gitlab-mouse-visit-or-set-point (event)
  "Visit the typed value under mouse EVENT, or only set point.
A detail mode that renders no `list-detail-row' keeps plain mouse
selection, so a click on a merge request or pipeline line sets point
without asking for a row."
  (interactive "e" gitlab-detail-mode)
  (mouse-set-point event)
  (when (and list-detail-row (list-value-at-point))
    (list-detail-visit-value)))

(defun gitlab-go-to-parent ()
  "Open the view one level above the current GitLab buffer.
A merge request opens the merge request list, a pipeline opens the
pipeline list and a job log opens the pipeline that holds the job.
A list buffer is already the top level, so it signals `user-error'.
The buffer-local `gitlab--parent-function' names the command of
each kind."
  (interactive nil gitlab-detail-mode gitlab-job-log-mode)
  (if gitlab--parent-function
      (funcall gitlab--parent-function)
    (user-error "The current GitLab buffer has no parent")))

(defun gitlab--parent-buffer (&optional identity)
  "Return the open parent buffer of the current buffer, or nil.
IDENTITY defaults to the answer of
`gitlab--parent-identity-function', a list of the major mode
function and the object ID of the parent.  The lookup reads the
buffer-local identity of every buffer, so a renamed parent buffer
still answers.

A list parent carries the context of its own collection, and a
group list carries the group while a detail buffer carries the
project of one row.  The exact lookup therefore misses when the
row came from a group list, so an ID-less buffer of the same mode
serves next, but a group list alone, because its row names its own
project.  A project list of another context holds a different
collection, and its bare IIDs would name rows that the object does
not have."
  (when-let* ((identity (or identity
                           (and gitlab--parent-identity-function
                                (funcall gitlab--parent-identity-function)))))
    (or (gitlab--identity-buffer (car identity) (cadr identity)
                                 gitlab--context)
        (and (null (cadr identity))
             (seq-find (lambda (buffer)
                         (and (not (buffer-base-buffer buffer))
                              (with-current-buffer buffer
                                (and (equal (car gitlab--identity)
                                            (car identity))
                                     (null (cadr gitlab--identity))
                                     (eq gitlab--scope 'group)))))
                       (buffer-list))))))

(defun gitlab--children ()
  "Return the children of the current buffer in display order.
Every entry is a cons of the child ID and its optional name.  A
buffer with `gitlab--children-function' answers with it.  A list
buffer reads the rows that it displays, so the sort column decides
the order.  A buffer that holds no collection answers nil."
  (cond
   (gitlab--children-function (funcall gitlab--children-function))
   ((derived-mode-p 'gitlab-list-mode) (gitlab-list--children))))

(defun gitlab--siblings ()
  "Return the ordered sibling entries of the current buffer.
The function reads the children of the open parent buffer, because
that buffer holds the order of its collection.  Signal `user-error'
when the buffer names no parent, when the parent view is not open
or when the parent view holds no child."
  (unless gitlab--parent-identity-function
    (user-error "The current GitLab buffer has no parent"))
  (let ((identity (funcall gitlab--parent-identity-function)))
    (unless identity
      (user-error "No parent is known for %s" (or gitlab--id "this buffer")))
    (let ((parent (gitlab--parent-buffer identity)))
      (unless parent
        (user-error "Open the %s first" gitlab--parent-label))
      (let ((entries (with-current-buffer parent (gitlab--children))))
        (unless entries
          (user-error "The %s holds no children" gitlab--parent-label))
        entries))))

(defun gitlab--sibling-position (entries)
  "Return the position of the current object in ENTRIES, or nil.
The ID of the current buffer names the entry, so a changed sort
order keeps its meaning.  A row of a group list carries the full
identifier of its object, so the helper compares the object ID and,
whenever the row names a project, that project too."
  (let ((id (gitlab-data-id-string gitlab--id)))
    (seq-position entries id
                  (lambda (entry _id)
                    (let ((split (gitlab-data-identifier-split
                                  gitlab--kind
                                  (gitlab-data-id-string (car entry)))))
                      (and (equal (cdr split) id)
                           (or (null (car split))
                               (null gitlab--context)
                               (equal (car split) gitlab--context))))))))

(defun gitlab--move-sibling (n)
  "Open the sibling N entries after the current object.
A negative N walks back.  Signal `user-error' when the buffer has
no parent view, when the current object is not a child of that
view or when the walk leaves the collection."
  (unless gitlab--sibling-open-function
    (user-error "The current GitLab buffer has no siblings"))
  (let* ((entries (gitlab--siblings))
         (position (gitlab--sibling-position entries)))
    (unless position
      (user-error "%s is not in the %s" gitlab--id gitlab--parent-label))
    (let ((target (+ position n)))
      (unless (and (<= 0 target) (< target (length entries)))
        (user-error "No %s sibling for %s"
                    (if (> n 0) "next" "previous") gitlab--id))
      (let ((entry (nth target entries)))
        (funcall gitlab--sibling-open-function (car entry) (cdr entry))))))

(defun gitlab-next-sibling (&optional n)
  "Open the N-th next sibling of the current GitLab object.
The parent view must be open, because it holds the order of its
children.  A job log reads the jobs of its pipeline buffer, a
pipeline detail reads the rows of its pipeline list and a merge
request detail reads the rows of its merge request list.  N
defaults to 1, and a negative N walks back.

Signal `user-error' when the buffer has no parent, when the parent
view is not open, when the current object is not a child of the
parent view and when the walk leaves the collection."
  (interactive "p" gitlab-detail-mode gitlab-job-log-mode)
  (gitlab--move-sibling (or n 1)))

(defun gitlab-previous-sibling (&optional n)
  "Open the N-th previous sibling of the current GitLab object.
This is `gitlab-next-sibling' with the opposite direction, so it
reads the same parent view.  N defaults to 1, and a negative N
walks forward."
  (interactive "p" gitlab-detail-mode gitlab-job-log-mode)
  (gitlab--move-sibling (- (or n 1))))

(defun gitlab-copy-id ()
  "Copy the identifier of the GitLab object at point to the kill ring.
The object comes from the text property at point, the display
buffer or the web URL at point, so the command works in a detail
buffer and on a list row."
  (interactive)
  (let ((object (gitlab--object-at-point)))
    (unless object
      (user-error "No GitLab object at point"))
    (let ((id (gitlab-data-id-string (nth 1 object))))
      (kill-new id)
      (message "Copied %s" id))))

(defun gitlab-open-web ()
  "Open the web page of the current object in a browser."
  (interactive nil gitlab-detail-mode)
  (let ((url (or (and gitlab--last-data
                      (gitlab-object-web-url gitlab--last-data))
                 (and gitlab--id
                      (gitlab-web-url gitlab--kind gitlab--id
                                      gitlab--context)))))
    (if url
        (browse-url url)
      (user-error "No web URL for this buffer"))))

(defun gitlab-pop ()
  "Pop back to the buffer that opened the current display buffer."
  (interactive nil gitlab-detail-mode)
  (if (buffer-live-p gitlab--origin-buffer)
      (pop-to-buffer gitlab--origin-buffer)
    (user-error "The origin buffer is gone")))

;;; Detail mode

(defun gitlab--init-display-buffer (&optional list-p)
  "Wire the current buffer into the asynchronous refresh pipeline.
LIST-P prepares a list buffer, which takes its revert and its
staleness test from `list-mode'; every other buffer fetches its own
object through this layer."
  (gitlab--kill-pending)
  (gitlab--use-project-directory
   nil gitlab-repository
   (or gitlab--pending-scope
       (and gitlab--scope (cons gitlab--scope gitlab--context))))
  (setq-local bookmark-make-record-function #'gitlab--bookmark-make-record)
  (when gitlab--pending-target
    (setq-local gitlab--target gitlab--pending-target))
  (unless list-p
    (setq-local revert-buffer-function #'gitlab--revert-buffer)
    (setq-local buffer-stale-function #'gitlab--buffer-stale-p))
  (add-hook 'kill-buffer-hook #'gitlab--kill-pending nil t)
  (when gitlab-auto-revert
    (setq-local auto-revert-verbose nil)
    (auto-revert-mode 1)))

(define-derived-mode gitlab-detail-mode list-detail-mode "GitLab"
  "Display one GitLab object in the current buffer.
This is the base mode for merge request, work item and pipeline
detail buffers.  It derives from `list-detail-mode' and
`magit-section-mode', so the buffer is read-only, `q' buries it,
`TAB' folds the section at point, `n' and `p' move between sections,
`^' goes to the parent section and `1' to `4' show that many levels.

A derived mode sets `gitlab--fetch-function', then either renders
through `gitlab--sections-hook' and `gitlab--title-function' or sets
`gitlab--render-function' to print a `gitlab-detail-map' through
`list-detail-render'.  The display command sets `gitlab--id' and
calls `gitlab--refresh'.  The mode wires `auto-revert-mode' through
`buffer-stale-function' and `revert-buffer-function', so the buffer
keeps itself current without blocking Emacs."
  :group 'gitlab
  :interactive nil
  (gitlab--init-display-buffer)
  (when gitlab--old-root
    (setq-local magit-root-section gitlab--old-root))
  (when gitlab--old-detail-row
    (setq-local list-detail-row gitlab--old-detail-row))
  (gitlab--init-text-links)
  (setq-local magit-section-highlight-current t)
  (setq-local imenu-create-index-function #'gitlab--imenu-index)
  (setq-local gitlab--sections-hook 'gitlab-detail-sections-hook)
  ;; A section records its start and its end as plain integers instead
  ;; of markers: the render inserts the tree once and then only reads
  ;; it, and a marker costs a render more than it saves.
  (setq-local magit-section-inhibit-markers t)
  ;; A child count rewrites a heading after its children recorded
  ;; their positions, so the count stays in the heading text.
  (setq-local magit-section-show-child-count nil)
  ;; The parent mode truncates long lines and points
  ;; `list-buffers-directory' at the directory of the buffer.  A
  ;; description wraps, and the identifier helper names the buffer.
  (setq-local truncate-lines nil)
  (setq-local list-buffers-directory nil))

(define-key gitlab-detail-mode-map (kbd "RET") #'gitlab-open-at-point)
(define-key gitlab-detail-mode-map (kbd "o") #'gitlab-open-other-window)
(define-key gitlab-detail-mode-map (kbd "n") #'magit-section-forward)
(define-key gitlab-detail-mode-map [mouse-1]
  #'gitlab-mouse-visit-or-set-point)
(define-key gitlab-detail-mode-map [mouse-2] #'gitlab-mouse-open-at-point)
(define-key gitlab-detail-mode-map (kbd "C-c C-n") #'gitlab-next-sibling)
(define-key gitlab-detail-mode-map (kbd "C-c C-p") #'gitlab-previous-sibling)
(define-key gitlab-detail-mode-map [mouse-9] #'gitlab-next-sibling)
(define-key gitlab-detail-mode-map [mouse-8] #'gitlab-previous-sibling)
(define-key gitlab-detail-mode-map (kbd "c") #'gitlab-copy-id)
(define-key gitlab-detail-mode-map (kbd "w") #'gitlab-open-web)
(define-key gitlab-detail-mode-map (kbd "p") #'gitlab-pop)
(define-key gitlab-detail-mode-map [remap dired-jump] #'gitlab-go-to-parent)
(define-key gitlab-detail-mode-map [remap dired-up-directory]
  #'gitlab-go-to-parent)

;; The remap of a JSON major mode belongs to the display layer, not to
;; `gitlab-export'.  An autoloaded display command loads this file and
;; not the entry library, so a remap that `gitlab-export' installs at
;; its own load never appears in a package with an autoload file.  The
;; target is autoloaded, so the first key that reaches it loads the
;; export layer.  `js-json-mode' serves a buffer without
;; tree-sitter, and `json-ts-mode' serves one with it.
(define-key gitlab-detail-mode-map [remap js-json-mode] #'gitlab-export-json)
(define-key gitlab-detail-mode-map [remap json-ts-mode] #'gitlab-export-json)

;;; Display session

(cl-defun gitlab--prepare-buffer (name mode id
                                  &key repository scope setup cleanup start)
  "Prepare and return the display buffer that NAME names in MODE for ID.
NAME is a function of ID and the project context that returns the
buffer name.  REPOSITORY names the project and the instance of the
object, and defaults to `gitlab-repository'.  SCOPE names a group
collection as a cons of `group' and a group context.  SETUP runs in
the buffer before the start function.
CLEANUP runs before the mode re-enters an existing buffer and
defaults to `gitlab--kill-pending'.  START starts the fetch and
defaults to `gitlab--refresh'.  An open display buffer of the same
MODE, ID and context wins, whatever its current name is, so a
renamed buffer stays in use.  The function captures the current
buffer as the origin and the directory in which glab must run, then
does not display the buffer."
  (let* ((origin (current-buffer))
         (directory (gitlab-cli-directory-of))
         (group (gitlab--scope-group scope))
         (repository (and (not group)
                          (gitlab-cli-repository-normalize
                           (or repository gitlab-repository))))
         (context (or group repository
                      (gitlab-git-context directory)))
         (target (or (gitlab--identity-buffer mode id context)
                     (get-buffer-create
                      (generate-new-buffer-name
                       (funcall name id context))))))
    (with-current-buffer target
      (funcall (or cleanup #'gitlab--kill-pending))
      (let ((gitlab--pending-scope scope)
            (gitlab--old-root
             (and (derived-mode-p 'gitlab-detail-mode)
                  (bound-and-true-p magit-root-section)))
            (gitlab--old-detail-row
             (and (derived-mode-p 'gitlab-detail-mode)
                  (bound-and-true-p list-detail-row))))
        (funcall mode))
      (setq-local gitlab--origin-buffer origin)
      (gitlab--use-project-directory directory repository scope)
      (setq-local gitlab--id id)
      (setq-local gitlab--identity (list mode id gitlab--context))
      (when setup (funcall setup))
      (gitlab--update-list-buffers-directory)
      (funcall (or start #'gitlab--refresh)))
    target))

(defun gitlab--prepare-kind (kind id &optional repository)
  "Prepare and return the detail buffer of KIND and ID in REPOSITORY."
  (let ((mode (gitlab--kind-property kind :mode)))
    (unless mode
      (user-error "Unknown GitLab kind: %S" kind))
    (gitlab--prepare-buffer
     (gitlab--kind-property kind :namer)
     mode id
     :repository repository
     :cleanup (or (gitlab--kind-property kind :cleanup)
                  #'gitlab--kill-pending)
     :start (or (gitlab--kind-property kind :start)
                #'gitlab--refresh))))

;;; List mode

(defun gitlab-list--show (buffer mode &optional setup scope)
  "Show the list BUFFER in MODE and refresh it.
BUFFER is the name to use when no display buffer holds the
collection yet; an open display buffer of the same MODE and project
wins, whatever its current name is.  SETUP runs in the buffer
before the fetch, so a display command can set the buffer-local
arguments or the origin buffer.  SCOPE names a group collection as
a cons of `group' and a group context, or nil for a project."
  (pop-to-buffer
   (gitlab--prepare-buffer
    (lambda (_id context)
      (gitlab--contextual-name buffer context))
    mode nil
    :scope scope
    :setup setup
    :start #'gitlab-list--refresh)))

(defun gitlab-list--refresh ()
  "Fetch fresh data for the current list buffer."
  (cond
   ((null gitlab-list--fetch-function) nil)
   (gitlab--pending
    (setq gitlab--refresh-requested t))
   (t
    (let* ((buffer (current-buffer))
           (marker (list nil))
           (settled nil))
      (setq gitlab--pending t
            gitlab--fetch-marker marker)
      (let ((handle
             (condition-case error
                 (funcall gitlab-list--fetch-function
                          (lambda (data)
                            (setq settled t)
                            (gitlab--refresh-done buffer marker data nil
                                                  gitlab-cli-response-text))
                          (lambda (error)
                            (setq settled t)
                            (gitlab--refresh-done buffer marker nil error)))
               (error
                (setq settled t)
                (gitlab--refresh-done buffer marker nil error)
                nil))))
        (when (and (not settled) handle)
          (setq gitlab--pending handle)))))))

(defun gitlab-list--date-cell (value)
  "Return timestamp VALUE as a table cell with `gitlab-date'."
  (declare (pure t) (side-effect-free t))
  (gitlab--propertize (gitlab--format-date value) 'gitlab-date))

;;; Rows

(cl-defstruct (gitlab-list-row (:include list-row)
                               (:constructor gitlab-list-row-create))
  "Row of a GitLab list table.
KIND is the resource kind of the row.  ID is the plain identifier
that `c', a bookmark and an Org link carry.  DATA is the decoded
answer that the row prints and that a command at point reads, or
nil for a row that reports instead of naming an object.  NUMBER is
the value of the identity column, which that column compares."
  kind
  id
  data
  number)

(defun gitlab-list--row-id (row)
  "Return the plain identifier of the list ROW."
  (declare (side-effect-free t))
  (or (gitlab-list-row-id row)
      (let ((key (list-row-key row)))
        (if (consp key) (cdr key) key))))

(defun gitlab-list--parent-id (row)
  "Return the identifier of the parent row of ROW, or nil."
  (declare (side-effect-free t))
  (if (consp (list-row-key row)) (car (list-row-key row))))

(defun gitlab-list--visit-id (kind id)
  "Display the object of KIND named ID.
A kind without a detail buffer signals a user error, so a row that
names no GitLab object never opens something else."
  (let ((display (and (gitlab--kind-property kind :list-visit)
                      (gitlab--kind-property kind :display))))
    (if display
        (funcall display id)
      (user-error "No view for a %s" kind))))

(cl-defmethod list-row-visit ((row gitlab-list-row))
  "Display the object of ROW.
A child row that opens something other than a detail buffer
answers through a method of its own."
  (gitlab-list--visit-id (gitlab-list-row-kind row)
                         (gitlab-list--row-id row)))

(cl-defstruct (gitlab-list-note-row (:include gitlab-list-row)
                                    (:constructor gitlab-list-note-row-create))
  "Row of a list table that reports instead of naming an object.
TEXT is the message, FACE paints it and COLUMN is the index of the
column that it takes."
  text
  face
  column)

(cl-defmethod list-row-cells ((row gitlab-list-note-row) columns)
  "Return the cells of the note ROW for COLUMNS.
The message takes the column of the row, which defaults to the
first one, so a report sits where the identifier of a row starts."
  (let ((cells (make-vector (length columns) ""))
        (index (or (gitlab-list-note-row-column row) 0)))
    (when (< index (length cells))
      (aset cells index
            (gitlab--propertize (gitlab-list-note-row-text row)
                                (or (gitlab-list-note-row-face row)
                                    'gitlab-date))))
    cells))

(defun gitlab-list--number-sort (a b)
  "Compare rows A and B by the number of their identity column.
An ID column prints a sigil, so its sorter reads the number of the
row and never the cell."
  (declare (side-effect-free t))
  (< (or (gitlab-list-row-number a) 0)
     (or (gitlab-list-row-number b) 0)))

;;; Reading the table

(defun gitlab-list--row-at-point ()
  "Return the GitLab row at point, or nil.
The placeholder line of a running fetch answers nil, because it
reports a fetch and names no object."
  (let ((row (list-mode-row-at-point)))
    (and (gitlab-list-row-p row) row)))

(defun gitlab-list--data-at-point ()
  "Return the decoded data of the row at point, or nil.
The placeholder line of a running fetch and a line behind the last
row answer nil, so a caller reads no data and no error."
  (when-let* ((row (gitlab-list--row-at-point)))
    (gitlab-list-row-data row)))

(defun gitlab-list--children ()
  "Return the top-level rows of the current list buffer in display order.
A child row of an expanded row stays out, because it belongs to the
parent row and not to the collection."
  (seq-keep (lambda (pair)
              (let ((row (car pair)))
                (when (and (zerop (cdr pair))
                           (gitlab-list-row-p row))
                  (cons (gitlab-list--row-id row) nil))))
            (list-mode-visible-rows)))

(defun gitlab-list--render (_id data)
  "Render collection DATA into the current list buffer.
The row builder of the mode turns DATA into the top-level rows, and
`list-mode-set-rows' sorts them, expands the open ones and prints
them.  A collection that answers the rows already printed prints
nothing, so point, the window start and every open row survive an
automatic refresh that found no change."
  (when gitlab-list--rows-function
    (list-mode-set-rows (funcall gitlab-list--rows-function data))))

(define-derived-mode gitlab-list-mode list-mode "GitLab List"
  "Display a collection of GitLab objects in the current buffer.
This is the base mode for merge request, work item and pipeline
lists.  It derives from `list-mode', so the row print, the column
fit, the sort of every level, the expansion of a row and the point
keeping by key path come from the library.

A derived mode sets `gitlab-list--fetch-function',
`gitlab-list--rows-function', `gitlab-list--kind' and
`list-mode-columns', then calls `list-mode-init' before it fetches.
A row type answers `list-row-cells' and `list-row-children' through
a method of its own, and `list-row-visit' when it opens something
other than a detail buffer.  The mode wires `auto-revert-mode'
through `list-mode-stale-function' and the revert of the library."
  :group 'gitlab
  :interactive nil
  (gitlab--init-display-buffer 'list)
  (setq-local list-mode-refresh-function #'gitlab-list--refresh)
  (setq-local list-mode-stale-function #'gitlab--buffer-stale-p)
  (setq-local thing-at-point-provider-alist
              (cons '(url . gitlab-list--thing-at-point-url)
                    thing-at-point-provider-alist))
  (setq-local gitlab--render-function #'gitlab-list--render)
  ;; The context menu of the library repeats the keys of this layer
  ;; and offers a toggle for a row that never expands here.
  (setq-local context-menu-functions
              (remq #'list-mode-context-menu context-menu-functions))
  (setq-local truncate-lines t))

(defun gitlab-list--thing-at-point-url ()
  "Return the upstream web URL of the row at point.
The provider answers the `url' thing of the current list line
with the `web_url' field of the decoded row, so
`thing-at-point', `browse-url-at-point' and every other caller
that reads a URL work on a table row."
  (when-let* ((data (gitlab-list--data-at-point)))
    (gitlab-object-web-url data)))

(defun gitlab-list-open ()
  "Open the row at point, or the selected rows.
A list mode installs `gitlab-list--region-open-function' when a
region names a selection of its own, as the expanded commit rows
of a merge request list do."
  (interactive nil gitlab-list-mode)
  (unless (and (use-region-p)
               gitlab-list--region-open-function
               (funcall gitlab-list--region-open-function))
    (list-mode-visit-row)))

(defun gitlab-list-copy-id ()
  "Copy the ID of the row at point to the kill ring."
  (interactive nil gitlab-list-mode)
  (if-let* ((row (gitlab-list--row-at-point)))
      (let ((text (gitlab-list--row-id row)))
        (kill-new text)
        (message "Copied %s" text))
    (user-error "No row at point")))

(defun gitlab-list-open-web ()
  "Open the web page of the row at point in a browser."
  (interactive nil gitlab-list-mode)
  (let ((url (gitlab-list--thing-at-point-url)))
    (if url
        (browse-url url)
      (user-error "The row has no web URL"))))

(defun gitlab-open-other-window ()
  "Open the GitLab object at point in another window.
Do what RET does: `gitlab-list-open' in a list buffer and
`gitlab-open-at-point' in a detail buffer, so an active region of a
list buffer opens as one range.  Show the result in a window other
than the selected one, as `dired-find-file-other-window' does.  A
window that shows the buffer already is reused, else a new window
is split off.  The commit view of Magit stays the plain RET view,
because Magit owns the display of its buffers."
  (interactive)
  ;; Every display path ends in `pop-to-buffer', so one overriding
  ;; action reaches a detail buffer, a list buffer, a job log and the
  ;; plain commit view.
  (let ((display-buffer-overriding-action
         '((display-buffer-reuse-window display-buffer-pop-up-window)
           (inhibit-same-window . t))))
    (if (derived-mode-p 'gitlab-list-mode)
        (gitlab-list-open)
      (gitlab-open-at-point))))

(defun gitlab-list--id-cell (id property &optional value)
  "Return ID as a table cell with PROPERTY set and `gitlab-id'.
VALUE defaults to ID, and it names the object behind the cell when
the cell text differs from the identifier, as in a group list."
  (declare (pure t) (side-effect-free t))
  (gitlab--nav-string (gitlab--propertize id 'gitlab-id)
                      property (or value id) "Open"))

;; The commands are defined above the keymap bindings, so the
;; byte-compiler knows every key target.  mouse-2, TAB, S, { and }
;; come from `list-mode-map'.  RET and o keep the commands of this
;; layer, because a region of expanded commit rows opens as one
;; range and the library visits the row at point alone.
(define-key gitlab-list-mode-map (kbd "RET") #'gitlab-list-open)
(define-key gitlab-list-mode-map (kbd "o") #'gitlab-open-other-window)
(define-key gitlab-list-mode-map (kbd "c") #'gitlab-list-copy-id)
(define-key gitlab-list-mode-map (kbd "w") #'gitlab-list-open-web)
(define-key gitlab-list-mode-map [remap js-json-mode] #'gitlab-export-json)
(define-key gitlab-list-mode-map [remap json-ts-mode] #'gitlab-export-json)

;;; Bookmarks

(defun gitlab--bookmark-base-kind (kind)
  "Return the object kind of the list KIND, or KIND itself."
  (declare (pure t) (side-effect-free t))
  (intern (string-remove-suffix "-list" (symbol-name kind))))

(defun gitlab--bookmark-link-type (kind)
  "Return the Org link type of bookmark KIND."
  (declare (side-effect-free t))
  (let ((list-p (string-suffix-p "-list" (symbol-name kind))))
    (gitlab--kind-link-type
     (if list-p (gitlab--bookmark-base-kind kind) kind)
     list-p)))

(defun gitlab--bookmark-label (kind)
  "Return the bookmark name prefix of KIND in the current buffer.
A merge request or work item list of a group says so, because the
context alone names a group and a project the same way to a reader."
  (declare (side-effect-free t))
  (let ((list-p (string-suffix-p "-list" (symbol-name kind))))
    (if list-p
        (let* ((base (gitlab--bookmark-base-kind kind))
               (group (and (eq gitlab--scope 'group)
                           (gitlab--kind-property
                            base :group-bookmark-label))))
          (or group (gitlab--kind-property base :list-bookmark-label)))
      (gitlab--kind-property kind :bookmark-label))))

(defun gitlab--identifier-repository ()
  "Return the context of the current buffer in identifier form.
The explicit `gitlab-repository' and the context from the Git
remote serve the same purpose here, so a bookmark and an Org link
of a derived context carry the project too.  A group list carries
its group, because no project names it."
  (or gitlab--context (gitlab-git-context)))

(defun gitlab--bookmark-location (kind id)
  "Return the Org link text of KIND with ID.
A list KIND takes no ID and names the project alone, so a
collection bookmark keeps its meaning when the table changes."
  (let ((path (gitlab-data-identifier (gitlab--bookmark-base-kind kind)
                                      id
                                      (gitlab--identifier-repository)))
        (type (gitlab--bookmark-link-type kind)))
    (if path
        (concat type ":" path)
      type)))

(defun gitlab--bookmark-target ()
  "Return the position target of the current display buffer, or nil.
A list buffer returns the key path of its row, a pipeline buffer
the job row or the field line at point, and any other detail
buffer the field line at point.  A key path names the row and every
row above it, so a jump reopens the parent of a child row and lands
on the child itself."
  (cond
   ((derived-mode-p 'list-mode)
    (when-let* ((path (list-mode-key-path-at-point)))
      (cons 'row path)))
   (t
    (or (when-let* ((job (get-text-property (point) 'gitlab-job-id)))
          (cons 'job job))
        (when-let* ((section (and (bound-and-true-p list-detail-row)
                                  (magit-current-section)))
                    (path (oref section value)))
          (and (listp path)
               path
               (cons 'field path)))
        (when-let* ((field (gitlab--field-at-point)))
          (cons 'field field))))))

(defun gitlab--bookmark-make-record ()
  "Return a bookmark record for the current GitLab display buffer.
Intended for use as `bookmark-make-record-function'.  The record
names the object or the collection, the project, the directory in
which glab runs and the field line, job row or list row at point.
A list record adds the fetch arguments, the sort column and the
scope, so a filtered table and a group table come back the same."
  (let* ((list-p (derived-mode-p 'gitlab-list-mode))
         (kind (if list-p
                   (intern (format "%s-list" gitlab-list--kind))
                 gitlab--kind))
         (id (unless list-p gitlab--id))
         (location (gitlab--bookmark-location kind id))
         (target (gitlab--bookmark-target)))
    (cons (format "%s %s" (gitlab--bookmark-label kind)
                  location)
          (append
           `((kind . ,kind)
             (id . ,id)
             (handler . gitlab-bookmark-jump)
             (location . ,location)
             (repository . ,(gitlab--identifier-repository))
             (directory . ,(gitlab-cli-directory-of)))
           (when list-p
             `((arguments . ,gitlab-list--arguments)
               (sort . ,(list-mode-sort-key))
               (scope . ,gitlab--scope)))
           (when target
             (list (cons 'target target)))))))

(defun gitlab--goto-section-path (path)
  "Move point to the section whose value is the key PATH.
Return non-nil when such a section exists in the current section
tree, and leave point unchanged otherwise."
  (when (and path magit-root-section)
    (let (found)
      (magit-map-sections
       (lambda (section)
         (when (and (null found)
                    (equal (oref section value) path))
           (setq found section))))
      (when found
        (goto-char (oref found start))
        t))))

(defun gitlab--apply-target ()
  "Move point to `gitlab--target' and clear it.
A bookmark jump stores the field line, job row or list row of the
saved view there, because the first render erases the buffer and
moves point to its start.  A later refresh keeps point through the
text property that the renderer reads.  A key path expands the rows
above its target before the render, so a child row stands in the
table.  A child row whose fetch still runs keeps the target until a
render shows the row, and the jump waits on the parent row
meanwhile.  Return non-nil when a target was applied, so
`gitlab--render' leaves that position alone."
  (when gitlab--target
    (let ((target gitlab--target))
      (setq gitlab--target nil)
      (pcase target
        (`(field . ,name)
         (cond
          ((listp name) (gitlab--goto-section-path name))
          ((gitlab--goto-property 'gitlab-field name))
          (t (gitlab--goto-section-path
              (list (gitlab--field-label name))))))
        (`(job . ,id) (gitlab--goto-property 'gitlab-job-id id))
        (`(row . ,path)
         ;; A record of an earlier release names the row ID alone.
         (let ((path (if (stringp path) (list path) path)))
           (unless (list-mode-goto-key-path path)
             ;; A row above the target still loads its child rows, so
             ;; the target waits for the print that shows the row, and
             ;; the jump waits on the nearest printed row meanwhile.
             (when (cdr path)
               (list-mode-goto-key-path (butlast path)))
             (setq gitlab--target target)))))
      t)))

(defun gitlab--bookmark-list-setup (arguments sort)
  "Return a setup function for a list buffer.
ARGUMENTS and SORT come from a bookmark record.  The list mode
sets its own sort column, so the setup runs after the mode and
replaces it."
  (lambda ()
    (setq-local gitlab-list--arguments arguments)
    (when sort
      (list-mode-set-sort (car sort) (cdr sort)))))

;;;###autoload
(defun gitlab-bookmark-jump (bookmark)
  "Open the GitLab buffer that BOOKMARK names.
BOOKMARK is a bookmark record, not a bookmark name, so
`bookmark-jump' passes it here.  The jump restores the project,
the directory in which glab runs, the collection arguments, the
scope and the sort column, then moves point to the saved field
line, job row or list row.  A job log restarts its trace, because
a trace streams and has no snapshot."
  (interactive
   (let ((bookmark-alist
          (cl-remove-if-not (lambda (record)
                              (bookmark-prop-get record 'kind))
                            bookmark-alist)))
     (list (bookmark-get-bookmark
            (bookmark-completing-read "GitLab bookmark")))))
  (let ((kind (bookmark-prop-get bookmark 'kind))
        (id (bookmark-prop-get bookmark 'id))
        (repository (bookmark-prop-get bookmark 'repository))
        (directory (bookmark-prop-get bookmark 'directory))
        (name (bookmark-prop-get bookmark 'name))
        (arguments (bookmark-prop-get bookmark 'arguments))
        (sort (bookmark-prop-get bookmark 'sort))
        (scope (bookmark-prop-get bookmark 'scope)))
    (let ((gitlab-repository (unless (eq scope 'group) repository))
          (gitlab-cli-directory (or directory gitlab-cli-directory))
          (gitlab--pending-target (bookmark-prop-get bookmark 'target)))
      (pcase kind
        ('merge-request (gitlab-display-merge-request id))
        ('work-item (gitlab-display-work-item id))
        ('pipeline (gitlab-display-pipeline id))
        ('job (gitlab-display-job-log
               id name (bookmark-prop-get bookmark 'pipeline)))
        ('merge-request-list
         (gitlab-list--show
          gitlab-merge-request-list-buffer-name
          #'gitlab-merge-request-list-mode
          (gitlab--bookmark-list-setup arguments sort)
          (when (eq scope 'group) (cons 'group repository))))
        ('work-item-list
         (gitlab-list--show
          gitlab-work-item-list-buffer-name
          #'gitlab-work-item-list-mode
          (gitlab--bookmark-list-setup arguments sort)
          (when (eq scope 'group) (cons 'group repository))))
        ('pipeline-list
         (gitlab-list--show
          gitlab-pipeline-list-buffer-name
          #'gitlab-pipeline-list-mode
          (gitlab--bookmark-list-setup arguments sort)))
        (_ (user-error "Unknown GitLab bookmark kind: %S" kind))))))

(put 'gitlab-bookmark-jump 'bookmark-handler-type "GitLab")

;;; Detail display helper

(defun gitlab--prepare-detail (name mode id &optional repository)
  "Prepare NAME in MODE for ID, start the fetch and return BUFFER.
NAME is a function of ID and the project context that returns the
buffer name.  REPOSITORY names the project and the instance of the
object, and it defaults to `gitlab-repository'.  An open display
buffer of the same MODE, ID and context wins, whatever its current
name is, so a renamed buffer stays in use.  The function captures
the current buffer as the origin and the directory in which glab
must run, then does not display the buffer."
  (gitlab--prepare-buffer name mode id :repository repository))

(defun gitlab--show-detail (name mode id &optional repository)
  "Show NAME in MODE for ID.
NAME is the namer function of `gitlab--prepare-detail', and
REPOSITORY is the optional project of the object.  The function
captures the current buffer as the origin, then pops to the
display buffer."
  (pop-to-buffer (gitlab--prepare-detail name mode id repository)))

(provide 'gitlab-mode)

;;; gitlab-mode.el ends here
