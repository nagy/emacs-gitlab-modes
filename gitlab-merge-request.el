;;; gitlab-merge-request.el --- Merge request views -*- lexical-binding: t; -*-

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

;; Merge request views.  `gitlab-merge-request-mode' displays one merge
;; request per buffer.  `gitlab-merge-request-list-mode' displays the
;; collection.  Both refresh themselves through the base modes of
;; gitlab-mode.el.
;;
;; The detail buffer renders every field of the merge request REST
;; answer as a field table.  Nested objects become one readable line:
;; a user yields Name (@username), a milestone yields its title and a
;; pipeline yields #ID status with a link to the pipeline buffer.
;;
;; Notes are separate.  The first render shows only the merge request
;; fields, so an automatic refresh stays cheap.  The command
;; `gitlab-merge-request-show-notes' fetches the notes endpoint once and
;; renders the notes below the fields.  A later refresh keeps them.
;;
;; The command `gitlab-approve-merge-request' approves the merge
;; request on behalf of the user, and the command
;; `gitlab-merge-merge-request' merges it.
;;
;; The list columns are IID, Title, State, Author, Branches, Labels and
;; Updated.  The row key is the IID, so an update keeps point on the
;; same merge request and an open row keeps its commits.
;;
;; The option `gitlab-show-author-username' adds the account name to a
;; user, so a user reads Name (@username).
;;
;; The command `gitlab-approve-merge-request' runs `glab mr approve'
;; in the background and reports the approval.  The command
;; `gitlab-merge-merge-request' asks for confirmation, runs `glab mr
;; merge' in the background and reports the merge.  Both fetch the
;; merge request again after the write, so the buffer shows the new
;; state.  They hold no key, so M-x reaches them in a detail buffer,
;; on a list row and on a GitLab web URL in any buffer.
;;
;; The notes request asks for one page of 100 items, so a merge
;; request with more notes shows the first page only.
;;
;; `gitlab-list-merge-requests' shows one project and
;; `gitlab-list-group-merge-requests' shows one group, with a Project
;; column first and the full identifier as row ID.  Both take C-u to
;; include closed and merged requests.  Filters such as a label live in
;; `gitlab-merge-request-list-arguments' as REST query parameters.
;;
;; The Title cell of a draft merge request carries `gitlab-draft'.  A
;; merge request with a merge conflict shows
;; `gitlab-conflict-marker' behind its state, as in `opened ⚠', and
;; one that sits behind its target branch shows
;; `gitlab-behind-marker', as in `opened ↓'.
;;
;; TAB expands a merge request row into its local commits, newest
;; first.  The IID column holds the short hash, the Title the subject,
;; the Author the author and the Updated the author date.  RET opens
;; the commit, c copies the full hash and w opens the commit page.  A
;; group row, or a row whose head commit the checkout lacks, expands
;; into one note row.  The option `gitlab-git-commit-limit' caps the
;; list with a note that counts the rest.
;;
;; An active region over commit rows narrows RET and o to the selected
;; commits, from the parent of the oldest to the newest.  A region of
;; one commit row shows that commit.  A region that holds commits of
;; two merge requests signals an error.  With evil, V selects the
;; lines and RET or o serves the range.  The region comes from
;; `list-mode-region-rows', so a linewise selection counts its last
;; line with no help from this layer.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'gitlab-data)
(require 'gitlab-git)
(require 'gitlab-mode)
(require 'gitlab-read)

(defcustom gitlab-merge-request-list-buffer-name "*GitLab Merge Requests*"
  "Buffer name of the merge request list.
The display layer inserts the project context before the closing
star, so the list of each project and of each instance has its own
buffer, for example \"*GitLab Merge Requests group/project*\".  The
buffer lookup reads the buffer-local identity and not the name, so
a renamed buffer stays reachable."
  :type 'string
  :group 'gitlab)

(defcustom gitlab-merge-request-show-commits t
  "Non-nil if a merge request buffer lists the local commits.
The list needs the head commit of the answer in the local
checkout, so a commit that the user pushed, fetched or checked out
serves, and so does a commit of the merge request fetch refspec:

  +refs/merge-requests/*/head:refs/remotes/origin/merge-requests/*

A project without that commit shows no commit section."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-merge-request-sections-hook
  '(gitlab-insert-title
    gitlab-insert-fields
    gitlab-merge-request-insert-commits
    gitlab-merge-request-insert-notes)
  "Functions that insert the sections of a merge request buffer.
`gitlab-detail-mode' runs the entries in order through
`magit-run-section-hook'.  Remove an entry to drop a section, or
move an entry to change the order of the sections.

An entry takes no arguments and inserts through
`magit-insert-section'.  It reads the decoded answer of the buffer
from `gitlab--buffer-data'."
  :type '(repeat function)
  :group 'gitlab)

(defcustom gitlab-merge-request-show-behind t
  "Non-nil if the list marks a merge request that sits behind its target.
The check compares the head commit of the answer with the target
branch of the local checkout, so it needs no fetch refspec.  The
head commit counts when the checkout holds it, and a fetched merge
request ref answers otherwise:

  +refs/merge-requests/*/head:refs/remotes/origin/merge-requests/*

The package reads the destination of the refspec, so any prefix
works.  A row whose head commit the checkout lacks stays unmarked.
A merge request behind its target cannot merge with a fast-forward
merge, and it merges cleanly with a merge commit."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-merge-request-list-arguments nil
  "Extra REST query parameters for the merge request list.
The value is a list of strings of the form \"name=value\", for
example (\"state=closed\") or (\"labels=bug\").  A prefix argument
on `gitlab-list-merge-requests' adds state=all for that invocation
only."
  :type '(repeat string)
  :group 'gitlab)

(defvar-local gitlab-merge-request--notes nil
  "Decoded notes of the merge request in the current buffer.")

(defvar-local gitlab-merge-request--notes-loaded nil
  "Non-nil if the notes of the current buffer were fetched.")

;;; List

(defvar gitlab-merge-request-list-format
  [("IID" 7 gitlab-list--number-sort)
   ("Title" 42 t)
   ("State" 10 t)
   ("Author" 20 t)
   ("Branches" 32 t)
   ("Labels" 18 t)
   ("Updated" 20 t)]
  "Columns of the merge request list.
The fit sizes a column to its widest cell, so these widths apply
only with `list-mode-fit-columns' nil.")

(defvar gitlab-merge-request-group-list-format
  [("Project" 28 t)
   ("IID" 7 gitlab-list--number-sort)
   ("Title" 40 t)
   ("State" 10 t)
   ("Author" 20 t)
   ("Branches" 30 t)
   ("Labels" 16 t)
   ("Updated" 20 t)]
  "Columns of the merge request list of a group.
The Project column comes first, because one group holds the merge
requests of many projects.  A project list keeps
`gitlab-merge-request-list-format' and shows no such column.")

(defun gitlab-merge-request--group-p ()
  "Return non-nil when the current list buffer shows a group."
  (declare (side-effect-free t))
  (eq gitlab--scope 'group))

(defun gitlab-merge-request--row-context (merge-request)
  "Return the project context of MERGE-REQUEST, or nil.
The `web_url' field names the project of the row, so a group list
never reads the project from the buffer."
  (when-let* ((request (gitlab-merge-request-from-json merge-request))
              (url (gitlab-merge-request-web-url request)))
    (nth 2 (gitlab--url-object url))))

(defun gitlab-merge-request--row-id (merge-request)
  "Return the row ID of MERGE-REQUEST in the current list.
A project list keeps the bare IID.  A group list writes the full
identifier, so two projects that both hold !12 stay apart."
  (let* ((request (gitlab-merge-request-from-json merge-request))
         (iid (or (gitlab-merge-request-iid request) "")))
    (if (gitlab-merge-request--group-p)
        (gitlab-data-identifier
         'merge-request iid (gitlab-merge-request--row-context request))
      iid)))

(defconst gitlab-merge-request-conflict-marker "⚠"
  "Marker that the State cell of a conflicted merge request shows.
The marker follows the state text, so the column grows by the
width of the marker only while the table holds a conflicted row.")

(defconst gitlab-merge-request-behind-marker "↓"
  "Marker that the State cell of a merge request behind its target shows.
The marker follows the conflict marker, so a row that holds both
reads \"opened ⚠ ↓\".")

(defvar-local gitlab-merge-request--behind nil
  "Hash of the rows whose place behind the target branch is known.
The key is a cons of the row ID and the `sha' field, and the value
is the answer.  The key holds the head commit, so a refreshed
answer with a new head commits again, and an unchanged table reads
no Git ref twice.")

(defun gitlab-merge-request--behind-key (merge-request)
  "Return the cache key of MERGE-REQUEST."
  (declare (side-effect-free t))
  (let ((request (gitlab-merge-request-from-json merge-request)))
    (cons (gitlab-merge-request--row-id request)
          (or (gitlab-merge-request-head-sha request) ""))))

(defun gitlab-merge-request--behind-table ()
  "Return the behind cache of the current buffer."
  (or gitlab-merge-request--behind
      (setq-local gitlab-merge-request--behind
                  (make-hash-table :test #'equal))))

(defun gitlab-merge-request--behind-state (merge-request)
  "Return non-nil when MERGE-REQUEST is known to sit behind its target."
  (eq t (gethash (gitlab-merge-request--behind-key merge-request)
                 (gitlab-merge-request--behind-table))))

(defun gitlab-merge-request--check-behind (data)
  "Fill the behind cache of the current buffer from DATA.
The check reads the local merge request refs once and answers every
row that the cache does not hold yet, so an unchanged table runs no
Git command on a later render.  It stays away from a buffer of
another project, and from a row that is no longer open."
  (when (and gitlab-merge-request-show-behind
             (gitlab--local-checkout-p))
    (let ((table (gitlab-merge-request--behind-table))
          (data (mapcar #'gitlab-merge-request-from-json data)))
      (when (> (hash-table-count table) 2048)
        (setq table (setq-local gitlab-merge-request--behind
                                (make-hash-table :test #'equal))))
      (let ((pending (seq-filter
                      (lambda (merge-request)
                        (and (equal "opened"
                                    (gitlab-merge-request-state
                                     merge-request))
                             (not (hash-table-contains-p
                                   (gitlab-merge-request--behind-key
                                    merge-request)
                                   table))))
                      data)))
        (when pending
          (let ((answer (gitlab-git-merge-requests-behind pending)))
            (dolist (merge-request pending)
              (puthash (gitlab-merge-request--behind-key merge-request)
                       (and (gethash (gitlab-merge-request-iid
                                      merge-request)
                                     answer)
                            t)
                       table))))))))

(defun gitlab-merge-request--marker (glyph face)
  "Return GLYPH as a State cell marker that carries FACE."
  (declare (pure t) (side-effect-free t))
  (concat " " (gitlab--propertize glyph face)))

(defun gitlab-merge-request--state-cell (merge-request)
  "Return the State cell of MERGE-REQUEST.
A merge request with a merge conflict carries
`gitlab-merge-request-conflict-marker' behind its state text, and a
merge request that sits behind its target branch carries
`gitlab-merge-request-behind-marker' behind that."
  (let* ((request (gitlab-merge-request-from-json merge-request))
         (state (gitlab-merge-request-state request)))
    (concat (gitlab--propertize state (or (gitlab--status-face state)
                                          'default))
            (when (gitlab-merge-request-conflict-p request)
              (gitlab-merge-request--marker
               gitlab-merge-request-conflict-marker 'gitlab-conflict))
            (when (gitlab-merge-request--behind-state request)
              (gitlab-merge-request--marker
               gitlab-merge-request-behind-marker 'gitlab-behind)))))

(cl-defstruct (gitlab-merge-request-row
               (:include gitlab-list-row)
               (:constructor gitlab-merge-request-row-create))
  "Row of the merge request list.")

(cl-defmethod list-row-cells ((row gitlab-merge-request-row) _columns)
  "Return the cells of the merge request ROW.
A group list puts the project of the row in the leftmost cell, and
the IID cell keeps the full identifier as its navigation target."
  (let* ((merge-request (gitlab-merge-request-from-json
                         (gitlab-list-row-data row)))
         (iid (gitlab-merge-request-iid merge-request))
         (title (let ((title (gitlab-merge-request-title merge-request)))
                  (if (gitlab-merge-request-draft-p merge-request)
                      (gitlab--propertize title 'gitlab-draft)
                    title)))
         (state (gitlab-merge-request--state-cell merge-request))
         (author (gitlab--format-author
                  (gitlab-merge-request-author merge-request)))
         (source (gitlab--format-branch
                  (gitlab-merge-request-source-branch merge-request)))
         (target (gitlab--format-branch
                  (gitlab-merge-request-target-branch merge-request)))
         (labels (gitlab--format-labels
                  (gitlab-merge-request-labels merge-request)))
         (updated (gitlab-list--date-cell
                   (gitlab-merge-request-updated-at merge-request))))
    (vconcat
     (when (gitlab-merge-request--group-p)
       (vector (or (gitlab-merge-request--row-context merge-request) "-")))
     (vector
      (gitlab-list--id-cell (format "!%s" (or iid ""))
                            'gitlab-merge-request-iid
                            (gitlab-list-row-id row))
      title
      state
      author
      (format "%s -> %s" source target)
      labels
      updated))))

(defun gitlab-merge-request--rows (data)
  "Return the list rows of merge request DATA."
  (let ((data (mapcar #'gitlab-merge-request-from-json data)))
    (gitlab-merge-request--check-behind data)
    (mapcar (lambda (merge-request)
              (let ((id (gitlab-merge-request--row-id merge-request)))
                (gitlab-merge-request-row-create
                 :key id
                 :id id
                 :kind 'merge-request
                 :number (string-to-number
                          (or (gitlab-merge-request-iid merge-request)
                              ""))
                 :expandable t
                 :data merge-request)))
            data)))

(defun gitlab-merge-request--fetch-list (success error)
  "Fetch the merge request list for the current list buffer.
Call SUCCESS with the decoded array or ERROR with a condition."
  (gitlab-merge-request-list-async
   success error gitlab-list--arguments
   (and gitlab--scope (cons gitlab--scope gitlab--context))))

;;; Expanded commit rows

(defvar-local gitlab-merge-request--commits nil
  "Hash of the commit answer of the expanded list rows.
The key is a cons of the row ID and the head commit of the answer,
so a refreshed head reads Git again and an unchanged table reads
nothing.")

(defun gitlab-merge-request--commit-table ()
  "Return the commit cache of the current buffer."
  (or gitlab-merge-request--commits
      (setq-local gitlab-merge-request--commits
                  (make-hash-table :test #'equal))))

(defun gitlab-merge-request--missing-commit (sha)
  "Return the text that reports a head commit SHA absent from the checkout.
The text names the commit, so a reader knows what to fetch.  It
names the head alone when the answer carries no commit."
  (declare (side-effect-free t))
  (if (and (stringp sha) (not (string-empty-p sha)))
      (format "Commit %s not found locally."
              (substring sha 0 (min 7 (length sha))))
    "No local commit."))

(defun gitlab-merge-request--commit-answer (row)
  "Return the commit answer of the merge request list ROW.
The value is a plist with `:kind' and, for the `commits' kind, the
`:info' plist of `gitlab-git-merge-request-commits'.  KIND is
`commits', `foreign' for a row of another project or of a group, and
`none' for a row whose head commit the checkout lacks."
  (let* ((data (gitlab-merge-request-from-json
                (gitlab-list-row-data row)))
         (sha (and data (or (gitlab-merge-request-head-sha data) "")))
         (key (cons (gitlab-list-row-id row) sha))
         (table (gitlab-merge-request--commit-table)))
    (when (> (hash-table-count table) 2048)
      (setq table (setq-local gitlab-merge-request--commits
                              (make-hash-table :test #'equal))))
    (or (gethash key table)
        (puthash key (gitlab-merge-request--commit-answer-compute data)
                 table))))

(defun gitlab-merge-request--commit-answer-compute (row)
  "Return the commit answer of the merge request ROW.
The answer reads the head commit that ROW names, so a row of
another project and a row whose head commit the checkout lacks
take the `foreign' and `none' kinds."
  (if (or (null row) (not (gitlab--local-checkout-p)))
      (list :kind (if row 'foreign 'none))
    (let* ((row (gitlab-merge-request-from-json row))
           (iid (gitlab-merge-request-iid row))
           (info (gitlab-git-merge-request-commits iid row)))
      (if info
          (list :kind 'commits :info info)
        (list :kind 'none)))))

(cl-defstruct (gitlab-commit-row (:include gitlab-list-row)
                                 (:constructor gitlab-commit-row-create))
  "Row of the local commits of a merge request list row.
The key is a cons of the merge request row ID and the hash of the
commit, so a commit that two merge requests share prints twice and
the table keeps one key per line.")

(cl-defmethod list-row-cells ((row gitlab-commit-row) _columns)
  "Return the cells of the commit ROW.
The IID column holds the short hash, and the Title, Author and
Updated columns hold the subject, the author and the author date."
  (let* ((commit (gitlab-commit-from-alist
                  (gitlab-list-row-data row)))
         (index (gitlab-merge-request--id-index))
         (cells (gitlab-merge-request--child-cells)))
    (when commit
      (let ((sha (gitlab-commit-sha commit))
            (short (gitlab-commit-short commit)))
        (aset cells index
              (gitlab--nav-string
               (gitlab--propertize short 'gitlab-hash)
               'gitlab-commit-sha sha
               (format "Commit %s" short)))
        (aset cells (1+ index) (or (gitlab-commit-subject commit) ""))
        (aset cells (+ 3 index)
              (gitlab--format-author (gitlab-commit-author commit)))
        (aset cells (+ 6 index)
              (gitlab-list--date-cell (gitlab-commit-date commit)))))
    cells))

(cl-defmethod list-row-visit ((row gitlab-commit-row))
  "Open the commit of ROW."
  (gitlab-git-show-commit (gitlab-list-row-id row)))

(defun gitlab-merge-request--note-row (id text)
  "Return a child row of the merge request list row ID that reads TEXT.
The row reports why a merge request shows no commit, so opening it
opens the merge request that holds the report."
  (gitlab-list-note-row-create
   :key (cons 'note id)
   :id id
   :kind 'merge-request
   :column (gitlab-merge-request--id-index)
   :text text
   :face 'gitlab-date))

(cl-defmethod list-row-children ((row gitlab-merge-request-row))
  "Return the commit rows of ROW, or one row that reports why not.
The commits come from the local checkout, so the answer is
synchronous and a refresh reads Git again when the head moved."
  (let* ((id (gitlab-list-row-id row))
         (answer (gitlab-merge-request--commit-answer row))
         (info (plist-get answer :info))
         (commits (mapcar #'gitlab-commit-from-alist
                          (plist-get info :commits)))
         (total (plist-get info :total)))
    (pcase (plist-get answer :kind)
      ('commits
       (if (null commits)
           (list (gitlab-merge-request--note-row id "No commits."))
         (append
          (mapcar (lambda (commit)
                    (let* ((sha (gitlab-commit-sha commit))
                           (raw (gitlab-data-set-field
                                 "web_url"
                                 (copy-sequence
                                  (or (gitlab-commit-raw commit) nil))
                                 (gitlab-web-url 'commit sha))))
                      (gitlab-commit-row-create
                       :key (cons id sha)
                       :id sha
                       :kind 'merge-request
                       :data (gitlab-commit-from-alist raw))))
                  commits)
          (when (< (length commits) total)
            (list (gitlab-merge-request--note-row
                   id (format "%d more commits."
                              (- total (length commits)))))))))
      (_
       (list (gitlab-merge-request--note-row
              id (gitlab-merge-request--missing-commit
                  (gitlab-merge-request-head-sha
                   (gitlab-merge-request-from-json
                    (gitlab-list-row-data row))))))))))

(defun gitlab-merge-request--id-index ()
  "Return the column index of the IID cell of the current list."
  (declare (side-effect-free t))
  (if (gitlab-merge-request--group-p) 1 0))

(defun gitlab-merge-request--child-cells ()
  "Return the empty cells of a child row of the current list.
A child row of this layer fills the columns that it has a value
for and leaves the others empty, so the table keeps one column
layout for a parent row and its children."
  (declare (side-effect-free t))
  (make-vector (if (gitlab-merge-request--group-p) 8 7) ""))

(defun gitlab-merge-request--region-rows ()
  "Return the commit rows of the active region, in display order.
A row that holds no commit contributes nothing, so a region that
also covers a merge request row or a note row still answers its
commits.  Return nil without an active region or without a commit
row."
  (seq-filter #'gitlab-commit-row-p (list-mode-region-rows)))

(defun gitlab-merge-request--open-region ()
  "Open the commit rows of the active region as one diff.
Return nil without a commit row, so `gitlab-list-open' opens the
row at point.  Signal a user error when the region holds commit
rows of two merge requests, because one diff names one request,
and when the local checkout holds no ref of the project."
  (when-let* ((rows (gitlab-merge-request--region-rows)))
    (let ((parents (delete-dups (mapcar #'gitlab-list--parent-id rows))))
      (when (cdr parents)
        (user-error
         "The region holds the commits of two merge requests"))
      (unless (gitlab-merge-request--checkout-p gitlab--context)
        (user-error "No local checkout of %s" gitlab--context))
      (let* ((parent (car parents))
             (row (when-let* ((parent-row (list-mode-find-row parent)))
                    (gitlab-list-row-data parent-row)))
             (iid (if row
                      (gitlab-merge-request-iid
                       (gitlab-merge-request-from-json row))
                    (gitlab-data-id-string parent))))
        (gitlab-git-show-changes iid row (mapcar #'gitlab-list-row-id rows)))
      t)))

(define-derived-mode gitlab-merge-request-list-mode gitlab-list-mode
  "GitLab Merge Requests"
  "Display the merge requests of the current project or of a group.
The table columns are IID, Title, State, Author, Branches, Labels
and Updated, and a group list puts the Project column first.  RET
opens the merge request at point; c copies its identifier and w
opens its web page.  TAB expands a row into its local commits: the
short hash, the subject, the author and the author date.  With an
active region over the commit rows, RET shows the diff of that
commit range, and a region of one commit row shows its commit
view."
  :group 'gitlab
  :interactive nil
  (setq-local list-mode-columns
              (if (gitlab-merge-request--group-p)
                  gitlab-merge-request-group-list-format
                gitlab-merge-request-list-format))
  (setq-local list-mode-default-sort-key '("Updated" . t))
  (setq-local gitlab-list--kind 'merge-request)
  (setq-local gitlab-list--fetch-function #'gitlab-merge-request--fetch-list)
  (setq-local gitlab-list--rows-function #'gitlab-merge-request--rows)
  (setq-local gitlab-list--region-open-function
              #'gitlab-merge-request--open-region)
  (list-mode-init))

(defun gitlab-merge-request--open-list (context)
  "Display the merge request table for CONTEXT.
CONTEXT is a plist with :all, :repository and :scope."
  (let* ((all (plist-get context :all))
         (repository (plist-get context :repository))
         (scope (plist-get context :scope))
         (arguments (if all
                        (gitlab--cli-set-parameter
                         gitlab-merge-request-list-arguments "state" "all")
                      gitlab-merge-request-list-arguments)))
    (if scope
        (gitlab-list--show
         gitlab-merge-request-list-buffer-name
         #'gitlab-merge-request-list-mode
         (lambda ()
           (setq-local gitlab-list--arguments arguments))
         scope)
      (let ((gitlab-repository (or repository gitlab-repository)))
        (gitlab-list--show
         gitlab-merge-request-list-buffer-name
         #'gitlab-merge-request-list-mode
         (lambda ()
           (setq-local gitlab-list--arguments arguments)))))))

;;;###autoload
(defun gitlab-list-merge-requests (&optional all)
  "Display the merge requests of the current project.
With prefix argument ALL, include closed and merged requests by
setting state=all in the query parameters.  A directory without a
project context prompts for the project, because neither a Git
remote nor `gitlab-repository' names one."
  (interactive "P")
  (let ((repository (unless (gitlab-git-context)
                      (gitlab-read-repository))))
    (list-collection-display-list
     (gitlab-read--collection 'merge-request
                              #'gitlab-merge-request--open-list)
     (list :all all :repository repository))))

;;;###autoload
(defun gitlab-list-group-merge-requests (&optional all)
  "Display the merge requests of a group.
The command reads a group context and asks GitLab for the merge
requests of that group, so one buffer holds the merge requests of
many projects.  A Project column comes first, because a row alone
names no project.  With prefix argument ALL, include closed and
merged requests by setting state=all in the query parameters."
  (interactive "P")
  (let ((group (gitlab-read-group
                nil (and (eq gitlab--scope 'group) gitlab--context))))
    (list-collection-display-list
     (gitlab-read--collection 'merge-request
                              #'gitlab-merge-request--open-list)
     (list :all all :scope (cons 'group group)))))

;;; Detail

(defun gitlab-merge-request--fetch (iid success error)
  "Fetch merge request IID for the current detail buffer.
Call SUCCESS with the decoded answer, or ERROR with a condition."
  (gitlab-merge-request-show-async iid success error))

(defun gitlab-merge-request--title (id data)
  "Return the title line of merge request ID with DATA.
ID is the object ID and DATA the decoded answer."
  (declare (side-effect-free t))
  (let ((title (gitlab-merge-request-title
                (gitlab-merge-request-from-json data))))
    (format "!%s %s" (gitlab-data-id-string id)
            (if (string-empty-p title) "(no title)" title))))

(cl-defmethod gitlab-detail-map ((object gitlab-merge-request))
  "Return the ordered detail map of merge request OBJECT.
The field order follows the raw answer, and the values come from the
normalized slots of OBJECT where the struct holds them."
  (let ((raw (gitlab-merge-request-raw object)))
    (gitlab--detail-map-entries
     object
     (list
      (cons 'id (gitlab-merge-request-id object))
      (cons 'iid (gitlab-merge-request-iid object))
      (cons 'title (gitlab-merge-request-title object))
      (cons 'state (gitlab-merge-request-state object))
      (cons 'source_branch (gitlab-merge-request-source-branch object))
      (cons 'target_branch (gitlab-merge-request-target-branch object))
      (cons 'author (gitlab-merge-request-author object))
      (cons 'assignees (gitlab-merge-request-assignees object))
      (cons 'reviewers (gitlab-merge-request-reviewers object))
      (cons 'labels (gitlab-merge-request-labels object))
      (cons 'description (gitlab-merge-request-description object))
      (cons 'draft (gitlab-data-field "draft" raw))
      (cons 'has_conflicts (gitlab-data-field "has_conflicts" raw))
      (cons 'web_url (gitlab-merge-request-web-url object))
      (cons 'pipeline (gitlab-merge-request-pipeline object))
      (cons 'head_pipeline (gitlab-merge-request-head-pipeline object))
      (cons 'diff_refs (gitlab-merge-request-diff-refs object))
      (cons 'merge_status (gitlab-merge-request-merge-status object))
      (cons 'created_at (gitlab-merge-request-created-at object))
      (cons 'updated_at (gitlab-merge-request-updated-at object)))
     (mapcar #'car raw))))

(defun gitlab-merge-request--render (iid data)
  "Render merge request IID with DATA in the current buffer.
The function serves a caller that already holds the answer, so the
Git views and their tests render without a fetch.  `iid' is unused,
because the title reads the buffer-local `gitlab--id'."
  (ignore iid)
  (let ((gitlab--last-data (gitlab-merge-request-from-json data))
        (gitlab--sections-hook 'gitlab-merge-request-sections-hook))
    (gitlab--render-sections 'merge-request)
    (let ((magit-section-cache-visibility nil))
      (magit-section-show magit-root-section))))

(defun gitlab-merge-request-insert-commits ()
  "Insert the local commits of the merge request as a group section.
Every commit is a child section, so a render keeps the place of the
reader on a commit.  Every line carries `gitlab-commit-sha', so RET
opens the commit.  Every line is also one text button, so the mouse
face covers the line without joining the lines above and below.
The function inserts nothing without a local head commit, and
nothing for a buffer whose project is not the local checkout,
because a commit of another project would be wrong."
  (when (and gitlab-merge-request-show-commits
             (gitlab--local-checkout-p))
    (when-let* ((info (gitlab-git-merge-request-commits
                       gitlab--id gitlab--buffer-data)))
      (let ((commits (mapcar #'gitlab-commit-from-alist
                             (plist-get info :commits)))
            (total (plist-get info :total)))
        (insert "\n")
        (magit-insert-section (gitlab-group "Commits")
          (gitlab--insert-group-heading (format "Commits (%d)" total))
          (if (null commits)
              (insert "No commits.\n")
            (dolist (commit commits)
              (magit-insert-section
                  (gitlab-commit (gitlab-commit-sha commit))
                (let ((start (point)))
                  (insert
                   (format "%s %s  (%s, %s)"
                           (gitlab--propertize
                            (gitlab-commit-short commit)
                            'gitlab-hash)
                           (gitlab-commit-subject commit)
                           (gitlab--format-author
                            (gitlab-commit-author commit))
                           (gitlab--format-date
                            (gitlab-commit-date commit))))
                  (add-text-properties
                   start (point)
                   (list 'gitlab-commit-sha
                         (gitlab-commit-sha commit)))
                  (gitlab--buttonize start (point) "Open the commit")
                  (insert "\n")))))
          (when (< (length commits) total)
            (insert (format "\n%d more commits.\n"
                            (- total (length commits))))))))))

(defun gitlab-merge-request--note-heading (note)
  "Return the heading line of NOTE with its author and its date."
  (let* ((note (gitlab-note-from-json note))
         (created (gitlab--format-date
                   (gitlab-note-created-at note)))
         (system (gitlab-note-system note)))
    (concat (gitlab--format-author (gitlab-note-author note))
            "  "
            (gitlab--propertize
             (format "%s%s" created (if system "  (system)" ""))
             'gitlab-field-name))))

(defun gitlab-merge-request-insert-notes ()
  "Insert the fetched notes as a group section.
Every note is a child section with its author line as the heading,
so TAB folds the text of one note and a render keeps the place of
the reader inside it.  The section of a note keys on the note ID,
and on the position of the note when the answer carries no ID."
  (when gitlab-merge-request--notes-loaded
    (let ((notes (mapcar #'gitlab-note-from-json
                         gitlab-merge-request--notes))
          (index 0))
      (insert "\n")
      (magit-insert-section (gitlab-group "Notes")
        (gitlab--insert-group-heading "Notes")
        (if (null notes)
            (insert "No notes.\n")
          (dolist (note notes)
            (setq index (1+ index))
            (magit-insert-section
                (gitlab-note (or (gitlab-note-id note) index))
              (magit-insert-heading
               (gitlab-merge-request--note-heading note))
              (let ((body (gitlab-note-body note)))
                (insert (if (string-empty-p body) "(no text)" body)
                        "\n\n")))))))))

(defun gitlab-merge-request--notes-done (buffer notes)
  "Store the notes in BUFFER and render the merge request again.
NOTES is the decoded notes array."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq gitlab-merge-request--notes
            (mapcar #'gitlab-note-from-json notes)
            gitlab-merge-request--notes-loaded t)
      (gitlab--force-render))))

;;;###autoload
(defun gitlab-merge-request-show-notes ()
  "Fetch and display the notes of the current merge request.
The notes load once per call; an automatic refresh re-renders the
stored notes without another request."
  (interactive nil gitlab-merge-request-mode)
  (unless (derived-mode-p 'gitlab-merge-request-mode)
    (user-error "This is not a merge request buffer"))
  (let ((buffer (current-buffer))
        (iid gitlab--id))
    (gitlab-merge-request-notes-async
     iid
     (lambda (notes)
       (gitlab-merge-request--notes-done buffer notes))
     (lambda (error)
       (when (buffer-live-p buffer)
         (with-current-buffer buffer
           (gitlab--set-error error)))))))

;;;###autoload
(defun gitlab-approve-merge-request ()
  "Approve the merge request at point on behalf of the current user.
Point names the merge request through its text property, its
display buffer or its web URL, so the command works in a merge
request buffer, on a list row and on a link in any buffer.  A
target outside a merge request buffer asks for confirmation first.
The request runs in the background, so the buffer never blocks.  The
answer of the approve request holds no merge request field, so the
command fetches the merge request again and the buffer shows the
new approval state.  A failing request shows its condition in the
header line of a GitLab buffer and in the echo area elsewhere."
  (interactive)
  (let ((object (gitlab--object-at-point 'merge-request)))
    (unless object
      (user-error "No merge request at point"))
    (let* ((iid (nth 1 object))
           (context (nth 2 object))
           (buffer (gitlab--write-buffer 'merge-request iid context))
           (identifier (gitlab-data-identifier 'merge-request iid context)))
      (if (and (gitlab--target-elsewhere-p object)
               (not (yes-or-no-p (format "Approve %s? " identifier))))
          (message "Approval cancelled")
        (let ((gitlab-repository context)
              (gitlab-cli-directory (gitlab-cli-directory-of)))
          (gitlab-merge-request-approve-async
           iid
           (lambda (_text)
             (message "Approved %s" identifier)
             (gitlab--refresh-after-write buffer))
           (lambda (error)
             (gitlab--report-error buffer error))))))))

;;;###autoload
(defun gitlab-merge-merge-request ()
  "Merge the merge request at point.
Point names the merge request through its text property, its
display buffer or its web URL, so the command works in a merge
request buffer, on a list row and on a link in any buffer.  Ask for
confirmation, because a merge changes the target branch, and run
`glab mr merge' in the background, so the buffer never blocks.  The
answer of the merge request holds no merge request field, so the
command fetches the merge request again and the buffer shows the
new state.  A failing request shows its condition in the header
line of a GitLab buffer and in the echo area elsewhere."
  (interactive)
  (let ((object (gitlab--object-at-point 'merge-request)))
    (unless object
      (user-error "No merge request at point"))
    (let* ((iid (nth 1 object))
           (context (nth 2 object))
           (buffer (gitlab--write-buffer 'merge-request iid context))
           (identifier (gitlab-data-identifier 'merge-request iid context)))
      (when (yes-or-no-p (format "Merge %s? " identifier))
        (let ((gitlab-repository context)
              (gitlab-cli-directory (gitlab-cli-directory-of)))
          (gitlab-merge-request-merge-async
           iid
           (lambda (_text)
             (message "Merged %s" identifier)
             (gitlab--refresh-after-write buffer))
           (lambda (error)
             (gitlab--report-error buffer error))))))))

(define-derived-mode gitlab-merge-request-mode gitlab-detail-mode
  "GitLab Merge Request"
  "Display one GitLab merge request.
Every top-level field of the glab JSON answer appears in a field
table.  A local head commit adds the commit list below the
fields, when `gitlab-merge-request-show-commits' is non-nil.
d shows the local changes and l the local commit log, and an
active region over commit lines limits both to those commits.
`gitlab-merge-request-show-notes' loads the notes below the fields.
`gitlab-approve-merge-request' approves the merge request on
behalf of the user, and `gitlab-merge-merge-request' merges it.
RET opens the pipeline, the commit or the web page at point."
  :group 'gitlab
  :interactive nil
  (setq-local gitlab--kind 'merge-request)
  (setq-local gitlab--label "GitLab merge request")
  (setq-local gitlab--parent-function #'gitlab-list-merge-requests)
  (setq-local gitlab--parent-identity-function
              (lambda () (list #'gitlab-merge-request-list-mode nil)))
  (setq-local gitlab--parent-label "merge request list")
  (setq-local gitlab--sibling-open-function
              (lambda (id _name) (gitlab-display-merge-request id)))
  (setq-local gitlab--fetch-function #'gitlab-merge-request--fetch)
  (setq-local gitlab--sections-hook 'gitlab-merge-request-sections-hook)
  (setq-local gitlab--title-function #'gitlab-merge-request--title)
  (setq-local gitlab-merge-request--notes nil)
  (setq-local gitlab-merge-request--notes-loaded nil))

(defun gitlab-merge-request--region-commits ()
  "Return the commit hashes on the lines of the active region.
The hashes come back in display order, newest first.  A line
without the `gitlab-commit-sha' property contributes nothing.
Return nil without an active region or without a commit line."
  (when (use-region-p)
    (save-excursion
      (let ((end (gitlab--selection-end))
            (commits nil))
        (goto-char (region-beginning))
        (beginning-of-line)
        (while (< (point) end)
          (when-let* ((sha (get-text-property (point) 'gitlab-commit-sha)))
            (push sha commits))
          (forward-line 1))
        (nreverse commits)))))

(defun gitlab-merge-request--target-data (iid context)
  "Return the merge request data of IID in CONTEXT, or nil.
The data of the current detail buffer wins, and the merge request
row at point serves next, so the local commit range reads the same
base that the display shows.  A group row compares its own project
too, because two projects can both hold the same IID."
  (let ((iid (gitlab-data-id-string iid)))
    (cond
     ((and (eq gitlab--kind 'merge-request)
           (equal (gitlab-data-id-string gitlab--id) iid)
           (equal gitlab--context context))
      gitlab--last-data)
     ((derived-mode-p 'gitlab-merge-request-list-mode)
      (when-let* ((row (gitlab-list--data-at-point)))
        (when (and (equal (gitlab-merge-request-iid
                           (gitlab-merge-request-from-json row))
                          iid)
                   (or (not (gitlab-merge-request--group-p))
                       (equal (gitlab-merge-request--row-context row)
                              context)))
          row))))))

(defun gitlab-merge-request--checkout-p (context)
  "Return non-nil when the current directory holds CONTEXT.
A nil CONTEXT keeps the old behavior, because then the buffer of
the user names its own project."
  (or (null context)
      (equal context (gitlab-git-remote-context (gitlab-cli-directory-of)))))

(defun gitlab-merge-request-show-changes ()
  "Show the local changes of the merge request at point.
Point names the merge request through its text property, its
display buffer or its web URL, so the command works in a merge
request buffer, on a list row and on a link in any buffer.  The
view needs the head commit of the answer in the local checkout.
With an active region over commit lines, the view covers only those
commits, and one selected commit shows its commit view.  Magit
supplies the diff buffer and its Ediff command on E.  Signal a user
error in a buffer of another project, because the local checkout
holds no commit of that project."
  (interactive)
  (let ((object (gitlab--object-at-point 'merge-request)))
    (unless object
      (user-error "No merge request at point"))
    (let ((iid (nth 1 object))
          (context (nth 2 object)))
      (unless (gitlab-merge-request--checkout-p context)
        (user-error "No local checkout of %s" context))
      (gitlab-git-show-changes iid
                               (gitlab-merge-request--target-data iid context)
                               (gitlab-merge-request--region-commits)))))

(defun gitlab-merge-request-show-log ()
  "Show the local commit log of the merge request at point.
Point names the merge request through its text property, its
display buffer or its web URL, so the command works in a merge
request buffer, on a list row and on a link in any buffer.  The
log holds only the commits of the merge request.  With an active
region over commit lines, the log covers only those commits.
Magit supplies the log buffer and its Ediff commands.  Signal a
user error in a buffer of another project, because the local
checkout holds no ref of that project."
  (interactive)
  (let ((object (gitlab--object-at-point 'merge-request)))
    (unless object
      (user-error "No merge request at point"))
    (let ((iid (nth 1 object))
          (context (nth 2 object)))
      (unless (gitlab-merge-request--checkout-p context)
        (user-error "No local checkout of %s" context))
      (gitlab-git-show-log iid
                           (gitlab-merge-request--target-data iid context)
                           (gitlab-merge-request--region-commits)))))

(define-key gitlab-merge-request-mode-map (kbd "n")
  #'gitlab-merge-request-show-notes)
(define-key gitlab-merge-request-mode-map (kbd "d")
  #'gitlab-merge-request-show-changes)
(define-key gitlab-merge-request-mode-map (kbd "l")
  #'gitlab-merge-request-show-log)

(defun gitlab-merge-request--buffer-name (iid &optional context)
  "Return the detail buffer name for merge request IID.
CONTEXT is the project identity of the display buffer, nil when the
project is unknown."
  (declare (pure t) (side-effect-free t))
  (if context
      (format "*GitLab MR %s!%s*" context iid)
    (format "*GitLab MR !%s*" iid)))

;;;###autoload
(defun gitlab-display-merge-request (&optional iid repository)
  "Display the merge request with IID in its own buffer.
IID is the project-scoped number, with or without a leading !, or
a full identifier such as group/project!12.  REPOSITORY names the
project and the instance of the merge request, and it defaults to
the repository part of IID, to the project of the current directory
or to the set `gitlab-repository'.  A merge request of another
project opens in its own buffer.  Interactively, IID is read with
completion from the cached list."
  (interactive)
  (if iid
      (let* ((split (gitlab-data-identifier-split
                     'merge-request (gitlab-data-id-string iid)))
             (iid (cdr split))
             (repository (or repository (car split))))
        (when (string-prefix-p "!" iid)
          (setq iid (substring iid 1)))
        (gitlab--show-detail #'gitlab-merge-request--buffer-name
                             #'gitlab-merge-request-mode
                             iid repository))
    (list-collection-display
     (gitlab-read--collection 'merge-request
                              #'gitlab-merge-request--open-list)
     "Merge request: ")))

(provide 'gitlab-merge-request)

;;; gitlab-merge-request.el ends here
