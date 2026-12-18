;;; gitlab-work-item.el --- Work item views -*- lexical-binding: t; -*-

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

;; Work item views.  GitLab renamed the issue object to work item, and
;; the web interface writes a work item as /-/work_items/12.  The
;; package reads the issue REST endpoint, because it is the stable
;; transport and answers every field of the object.  The work-items
;; endpoint covers every work item type but answers too few fields for
;; a detail buffer.  A work item family therefore lists and displays
;; issues.
;;
;; `gitlab-work-item-mode' displays one work item per buffer and
;; `gitlab-work-item-list-mode' displays the collection.  Both refresh
;; themselves through the base modes of gitlab-mode.el.  The detail
;; buffer derives from `gitlab-detail-mode' and `list-detail-mode' and
;; renders the `gitlab-detail-map' of the work item through
;; `list-detail-render'.  Its title line is the first field, labeled
;; Work Item, because `list-detail-mode' has no separate title API yet.
;; Fields follow in JSON order, and a value prints on one line.
;;
;; The list columns are IID, Type, Title, State, Author, Labels and
;; Updated, and a group list puts the Project column first.  The row
;; key is the IID, or the full identifier in a group list, so an
;; update keeps point on the same row.
;;
;; `gitlab-list-work-items' shows one project and
;; `gitlab-list-group-work-items' shows one group, with a Project
;; column first.  Both take C-u to include closed items.  Filters live
;; in `gitlab-work-item-list-arguments' as REST query parameters.  The
;; IID cell writes %12.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'gitlab-data)
(require 'gitlab-mode)
(require 'gitlab-read)

(defcustom gitlab-work-item-list-buffer-name "*GitLab Work Items*"
  "Buffer name of the work item list.
The display layer inserts the project context before the closing
star, so the list of each project and of each instance has its own
buffer, for example \"*GitLab Work Items group/project*\".  The
buffer lookup reads the buffer-local identity and not the name, so a
renamed buffer stays reachable."
  :type 'string
  :group 'gitlab)

(defcustom gitlab-work-item-list-arguments nil
  "Extra REST query parameters for the work item list.
The value is a list of strings of the form \"name=value\", for
example (\"state=closed\") or (\"labels=bug\").  A prefix argument
on `gitlab-list-work-items' adds state=all for that invocation
only."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-work-item-sections-hook
  '(gitlab-insert-title gitlab-insert-fields)
  "Obsolete hook for work item detail sections.
The work item detail buffer now renders its `gitlab-detail-map' through
`list-detail-render', so this hook has no effect."
  :type '(repeat function)
  :group 'gitlab)
(make-obsolete-variable 'gitlab-work-item-sections-hook
                        "work item details render from `gitlab-detail-map'."
                        "0.1.0")

;;; List

(defvar gitlab-work-item-list-format
  [("IID" 7 gitlab-list--number-sort)
   ("Type" 10 t)
   ("Title" 44 t)
   ("State" 10 t)
   ("Author" 20 t)
   ("Labels" 18 t)
   ("Updated" 20 t)]
  "Columns of the work item list.
The fit sizes a column to its widest cell, so these widths apply
only with `list-mode-fit-columns' nil.")

(defvar gitlab-work-item-group-list-format
  [("Project" 28 t)
   ("IID" 7 gitlab-list--number-sort)
   ("Type" 10 t)
   ("Title" 42 t)
   ("State" 10 t)
   ("Author" 20 t)
   ("Labels" 16 t)
   ("Updated" 20 t)]
  "Columns of the work item list of a group.
The Project column comes first, because one group holds the work
items of many projects.  A project list keeps
`gitlab-work-item-list-format' and shows no such column.")

(defun gitlab-work-item--group-p ()
  "Return non-nil when the current list buffer shows a group."
  (declare (side-effect-free t))
  (eq gitlab--scope 'group))

(defun gitlab-work-item--row-context (work-item)
  "Return the project context of WORK-ITEM, or nil.
The `web_url' field names the project of the row, so a group list
never reads the project from the buffer."
  (when-let* ((item (gitlab-work-item-from-json work-item))
              (url (gitlab-work-item-web-url item)))
    (nth 2 (gitlab--url-object url))))

(defun gitlab-work-item--row-id (work-item)
  "Return the row ID of WORK-ITEM in the current list.
A project list keeps the bare IID.  A group list writes the full
identifier, so two projects that both hold %12 stay apart."
  (let* ((item (gitlab-work-item-from-json work-item))
         (iid (or (gitlab-work-item-iid item) "")))
    (if (gitlab-work-item--group-p)
        (gitlab-data-identifier
         'work-item iid (gitlab-work-item--row-context item))
      iid)))

(cl-defstruct (gitlab-work-item-row (:include gitlab-list-row)
                                    (:constructor gitlab-work-item-row-create))
  "Row of the work item list.")

(cl-defmethod list-row-cells ((row gitlab-work-item-row) _columns)
  "Return the cells of the work item ROW.
A group list puts the project of the row in the leftmost cell, and
the IID cell keeps the full identifier as its navigation target."
  (let* ((work-item (gitlab-work-item-from-json
                     (gitlab-list-row-data row)))
         (id (gitlab-list-row-id row))
         (iid (gitlab-work-item-iid work-item))
         (type (gitlab--format-value
                (gitlab-work-item-issue-type work-item)))
         (title (gitlab-work-item-title work-item))
         (state (gitlab-work-item-state work-item))
         (author (gitlab--format-author
                  (gitlab-work-item-author work-item)))
         (labels (gitlab--format-labels
                  (gitlab-work-item-labels work-item)))
         (updated (gitlab-list--date-cell
                   (gitlab-work-item-updated-at work-item))))
    (vconcat
     (when (gitlab-work-item--group-p)
       (vector (or (gitlab-work-item--row-context work-item) "-")))
     (vector
      (gitlab-list--id-cell (format "%%%s" (or iid ""))
                            'gitlab-work-item-iid id)
      type
      title
      (gitlab--propertize state (or (gitlab--status-face state)
                                    'default))
      author
      labels
      updated))))

(defun gitlab-work-item--rows (data)
  "Return the list rows of work item DATA."
  (mapcar (lambda (work-item)
            (let* ((work-item (gitlab-work-item-from-json work-item))
                   (id (gitlab-work-item--row-id work-item)))
              (gitlab-work-item-row-create
               :key id
               :id id
               :kind 'work-item
               :number (string-to-number
                        (or (gitlab-work-item-iid work-item) ""))
               :data work-item)))
          data))

(defun gitlab-work-item--fetch-list (success error)
  "Fetch the work item list for the current list buffer.
Call SUCCESS with the decoded array or ERROR with a condition."
  (gitlab-work-item-list-async
   success error gitlab-list--arguments
   (and gitlab--scope (cons gitlab--scope gitlab--context))))

(define-derived-mode gitlab-work-item-list-mode gitlab-list-mode
  "GitLab Work Items"
  "Display the work items of the current project or of a group.
A work item is an issue, so the table shows the issue types.  The
columns are IID, Type, Title, State, Author, Labels and Updated,
and a group list puts the Project column first.  RET opens the work
item at point; c copies its identifier and w opens its web page."
  :group 'gitlab
  :interactive nil
  (setq-local list-mode-columns
              (if (gitlab-work-item--group-p)
                  gitlab-work-item-group-list-format
                gitlab-work-item-list-format))
  (setq-local list-mode-default-sort-key '("Updated" . t))
  (setq-local gitlab-list--kind 'work-item)
  (setq-local gitlab-list--fetch-function #'gitlab-work-item--fetch-list)
  (setq-local gitlab-list--rows-function #'gitlab-work-item--rows)
  (list-mode-init))

(defun gitlab-work-item--open-list (context)
  "Display the work item table for CONTEXT.
CONTEXT is a plist with :all, :repository and :scope."
  (let* ((all (plist-get context :all))
         (repository (plist-get context :repository))
         (scope (plist-get context :scope))
         (arguments (if all
                        (gitlab--cli-set-parameter
                         gitlab-work-item-list-arguments "state" "all")
                      gitlab-work-item-list-arguments)))
    (if scope
        (gitlab-list--show
         gitlab-work-item-list-buffer-name
         #'gitlab-work-item-list-mode
         (lambda ()
           (setq-local gitlab-list--arguments arguments))
         scope)
      (let ((gitlab-repository (or repository gitlab-repository)))
        (gitlab-list--show
         gitlab-work-item-list-buffer-name
         #'gitlab-work-item-list-mode
         (lambda ()
           (setq-local gitlab-list--arguments arguments)))))))

;;;###autoload
(defun gitlab-list-work-items (&optional all)
  "Display the work items of the current project.
A work item is an issue, and the web interface writes it in a
`/-/work_items/12' URL.  With prefix argument ALL, include closed
work items by setting state=all in the query parameters.  A
directory without a project context prompts for the project,
because neither a Git remote nor `gitlab-repository' names one."
  (interactive "P")
  (let ((repository (unless (gitlab-git-context)
                      (gitlab-read-repository))))
    (list-collection-display-list
     (gitlab-read--collection 'work-item
                              #'gitlab-work-item--open-list)
     (list :all all :repository repository))))

;;;###autoload
(defun gitlab-list-group-work-items (&optional all)
  "Display the work items of a group.
The command reads a group context and asks GitLab for the issues of
that group, so one buffer holds the work items of many projects.  A
Project column comes first, because a row alone names no project.
With prefix argument ALL, include closed work items by setting
state=all in the query parameters."
  (interactive "P")
  (let ((group (gitlab-read-group
                nil (and (eq gitlab--scope 'group) gitlab--context))))
    (list-collection-display-list
     (gitlab-read--collection 'work-item
                              #'gitlab-work-item--open-list)
     (list :all all :scope (cons 'group group)))))

;;; Detail

(defun gitlab-work-item--fetch (iid success error)
  "Fetch work item IID for the current detail buffer.
Call SUCCESS with the decoded answer, or ERROR with a condition."
  (gitlab-work-item-show-async iid success error))

(defun gitlab-work-item--title (id data)
  "Return the title line of work item ID with DATA.
ID is the object ID and DATA the decoded answer."
  (declare (side-effect-free t))
  (let ((title (gitlab-work-item-title
                (gitlab-work-item-from-json data))))
    (format "%%%s %s" (gitlab-data-id-string id)
            (if (string-empty-p title) "(no title)" title))))

(cl-defmethod gitlab-detail-map ((object gitlab-work-item))
  "Return the ordered detail map of work item OBJECT.
The field order follows the raw answer, and the values come from the
normalized slots of OBJECT where the struct holds them."
  (gitlab--detail-map-entries
   object
   (list
    (cons 'id (gitlab-work-item-id object))
    (cons 'iid (gitlab-work-item-iid object))
    (cons 'title (gitlab-work-item-title object))
    (cons 'state (gitlab-work-item-state object))
    (cons 'issue_type (gitlab-work-item-issue-type object))
    (cons 'description (gitlab-work-item-description object))
    (cons 'author (gitlab-work-item-author object))
    (cons 'assignees (gitlab-work-item-assignees object))
    (cons 'labels (gitlab-work-item-labels object))
    (cons 'created_at (gitlab-work-item-created-at object))
    (cons 'updated_at (gitlab-work-item-updated-at object))
    (cons 'web_url (gitlab-work-item-web-url object)))
   (mapcar #'car (gitlab-object-raw object))))

(cl-defstruct (gitlab-work-item-detail-row
               (:include gitlab-list-row)
               (:constructor gitlab-work-item-detail-row-create))
  "Detail-row adapter for one work item detail buffer.
The DATA slot of `gitlab-list-row' holds the `gitlab-work-item'
struct.")

(cl-defmethod list-row-details ((row gitlab-work-item-detail-row))
  "Return the detail map of the work item of ROW.
The work item title is the first field, because `list-detail-render'
prints the map alone and has no separate title line."
  (let* ((item (gitlab-work-item-from-json (gitlab-list-row-data row)))
         (title (gitlab-work-item--title
                 (or (gitlab-work-item-iid item) "") item)))
    (cons (cons "Work Item"
                (gitlab--propertize title 'gitlab-title))
          (gitlab-detail-map item))))

(defun gitlab-work-item--render-map (_id data)
  "Render work item DATA through the list-mode detail renderer."
  (let* ((item (gitlab-work-item-from-json data))
         (id (or (gitlab-work-item-iid item) ""))
         (row (gitlab-work-item-detail-row-create
               :key id
               :id id
               :kind 'work-item
               :number (string-to-number id)
               :data item)))
    (setq-local list-detail-row row)
    (list-detail-render (list-row-details row))))

(define-derived-mode gitlab-work-item-mode gitlab-detail-mode
  "GitLab Work Item"
  "Display one GitLab work item.
A work item is an issue.  The detail buffer prints its title as the
first field and every top-level field of the glab JSON answer below
it through the detail map of `list-detail-mode'.  RET opens the web
page or the linked object at point."
  :group 'gitlab
  :interactive nil
  (setq-local gitlab--kind 'work-item)
  (setq-local gitlab--label "GitLab work item")
  (setq-local gitlab--parent-function #'gitlab-list-work-items)
  (setq-local gitlab--parent-identity-function
              (lambda () (list #'gitlab-work-item-list-mode nil)))
  (setq-local gitlab--parent-label "work item list")
  (setq-local gitlab--sibling-open-function
              (lambda (id _name) (gitlab-display-work-item id)))
  (setq-local gitlab--fetch-function #'gitlab-work-item--fetch)
  (setq-local gitlab--render-function #'gitlab-work-item--render-map)
  (setq-local magit-section-highlight-current nil))

(defun gitlab-work-item--buffer-name (iid &optional context)
  "Return the detail buffer name for work item IID.
CONTEXT is the project identity of the display buffer, nil when the
project is unknown."
  (declare (pure t) (side-effect-free t))
  (if context
      (format "*GitLab Work Item %s%%%s*" context iid)
    (format "*GitLab Work Item %%%s*" iid)))

;;;###autoload
(defun gitlab-display-work-item (&optional iid repository)
  "Display the work item with IID in its own buffer.
IID is the project-scoped number, with or without a leading %, or a
full identifier such as group/project%12.  REPOSITORY names the
project and the instance of the work item, and it defaults to the
repository part of IID, to the project of the current directory or
to the set `gitlab-repository'.  A work item of another project
opens in its own buffer.  Interactively, IID is read with
completion from the cached list."
  (interactive)
  (if iid
      (let* ((split (gitlab-data-identifier-split
                     'work-item (gitlab-data-id-string iid)))
             (iid (cdr split))
             (repository (or repository (car split))))
        (when (string-prefix-p "%" iid)
          (setq iid (substring iid 1)))
        (gitlab--show-detail #'gitlab-work-item--buffer-name
                             #'gitlab-work-item-mode
                             iid repository))
    (list-collection-display
     (gitlab-read--collection 'work-item
                              #'gitlab-work-item--open-list)
     "Work item: ")))

(provide 'gitlab-work-item)

;;; gitlab-work-item.el ends here
