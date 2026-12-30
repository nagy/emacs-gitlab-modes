;;; gitlab-mode-test.el --- Tests of the GitLab display layer -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;;; Commentary:

;; Unit tests of the renderers, the stale check and the two base modes.
;; The tests never start glab and never open a network connection.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'magit-section)
(require 'subr-x)
(require 'gitlab-test-helper)
(require 'gitlab-mode)
(require 'gitlab-merge-request)

(declare-function gitlab-display-job-log "gitlab-pipeline"
                  (job-id &optional name pipeline-id repository))
(declare-function gitlab-display-merge-request "gitlab-merge-request"
                  (iid &optional repository))
(declare-function gitlab-display-pipeline "gitlab-pipeline"
                  (pipeline-id &optional repository))

;;; Fixture rows

(cl-defstruct (gitlab-mode-test-row (:include gitlab-list-row)
                                    (:constructor gitlab-mode-test-row-create))
  "Row of the fixture table of this suite.
KIDS holds the child rows that the row answers for its expansion,
and DATA holds an `id' and a `title', which the two columns print."
  kids)

(cl-defmethod list-row-cells ((row gitlab-mode-test-row) _columns)
  "Return the ID and the title of the fixture ROW."
  (let ((data (gitlab-list-row-data row)))
    (vector (gitlab-data-id-string (gitlab-data-field "id" data))
            (gitlab-data-field-string "title" data))))

(cl-defmethod list-row-children ((row gitlab-mode-test-row))
  "Return the child rows of the fixture ROW."
  (gitlab-mode-test-row-kids row))

(defun gitlab-mode-test-row (id title &optional kids)
  "Return the fixture row of ID and TITLE with KIDS children."
  (gitlab-mode-test-row-create
   :key id
   :id id
   :number (string-to-number id)
   :expandable (and kids t)
   :kids kids
   :data (list (cons 'id id) (cons 'title title))))

(defun gitlab-mode-test-rows (specs)
  "Return the fixture rows of SPECS, a list of ID and title conses."
  (mapcar (lambda (spec)
            (gitlab-mode-test-row (car spec) (cdr spec)))
          specs))

(defun gitlab-mode-test--header-text ()
  "Return the text of the header line of the current buffer.
The header holds strings and the `header-line-indent' symbol, so
keep the strings only."
  (apply #'concat
         (delq nil (mapcar (lambda (item) (and (stringp item) item))
                           (flatten-list header-line-format)))))

(defun gitlab-mode-test--visible-keys ()
  "Return the keys of the printed rows, in display order."
  (mapcar (lambda (pair) (list-row-key (car pair)))
          (list-mode-visible-rows)))

(defun gitlab-mode-test--visible-depths ()
  "Return the depth of every printed row, in display order."
  (mapcar #'cdr (list-mode-visible-rows)))

(ert-deftest gitlab-mode-format-value ()
  "Values render as readable text."
  (should (equal "-" (gitlab--format-value nil)))
  (should (equal "no" (gitlab--format-value :false)))
  (should (equal "yes" (gitlab--format-value t)))
  (should (equal "UX, CLI" (gitlab--format-value '("UX" "CLI"))))
  (should (equal "Alice"
                 (gitlab--format-value
                  '((username . "alice") (name . "Alice")))))
  (let ((gitlab-show-author-username t))
    (should (equal "Alice (@alice)"
                   (gitlab--format-value
                    '((username . "alice") (name . "Alice")))))))

(ert-deftest gitlab-mode-format-object-pipeline ()
  "A nested pipeline becomes text with a navigation property."
  (let* ((value (gitlab--format-value
                 '((id . 100) (status . "success") (ref . "main"))))
         (id (get-text-property 0 'gitlab-pipeline-id value)))
    (should (equal "#100 success" value))
    (should (equal "100" id))))

(ert-deftest gitlab-mode-format-date-and-duration ()
  "Timestamps and durations have compact forms.
A timestamp with an offset prints the same instant as the UTC
timestamp of a GitLab answer."
  (should (equal "2026-10-31 20:57:30"
                 (gitlab--format-date "2026-10-31T20:57:30.763Z")))
  (should (equal "2026-10-31 20:57:30"
                 (gitlab--format-date "2026-10-31T22:57:30+02:00")))
  (should (equal "yesterday" (gitlab--format-date "yesterday")))
  (should (equal "8m 42s" (gitlab--format-duration 522)))
  (should (equal "1m 40s" (gitlab--format-duration 100.234765)))
  (should (equal "1h 0m 5s" (gitlab--format-duration 3605))))

(ert-deftest gitlab-mode-json-encode-false ()
  "A nested JSON false keeps its JSON form."
  (should (equal "{\"flag\":false,\"none\":null}"
                 (gitlab--json-encode '((flag . :false) (none))))))

(ert-deftest gitlab-mode-label-face ()
  "Every label of a label list takes `gitlab-label'."
  (let ((text (gitlab--format-labels '("UX" "backend"))))
    (should (equal "UX, backend" text))
    (should (eq 'gitlab-label (get-text-property 0 'face text)))
    (should (eq 'gitlab-label (get-text-property 4 'face text))))
  (should (equal "-" (gitlab--format-labels nil)))
  (should (equal "-" (gitlab--format-labels '())))
  (should (equal "UX" (gitlab--format-labels "UX")))
  (should-not (get-text-property 0 'face (gitlab--format-labels "UX"))))

(ert-deftest gitlab-mode-state-face-fills-the-background ()
  "A merge request state paints a badge in bold.
The state faces fill their background with the colors of the web
interface, because a state that only sets a foreground does not
read as a badge."
  (dolist (pair '(("opened" . gitlab-status-opened)
                  ("merged" . gitlab-status-merged)
                  ("closed" . gitlab-status-closed)))
    (let ((face (cdr pair)))
      (should (eq face (gitlab--status-face (car pair))))
      (should (stringp (face-attribute face :background)))
      (should (eq 'bold (face-attribute face :inherit)))))
  (should (eq 'gitlab-status-running (gitlab--status-face "running"))))

(ert-deftest gitlab-mode-date-field-face ()
  "Timestamp fields carry `gitlab-date' and a compact form."
  (dolist (key '(created_at updated_at latest_build_started_at
                 latest_build_finished_at authored_date))
    (let ((text (gitlab--format-field-value
                 key "2026-10-31T20:57:30.763Z")))
      (should (equal "2026-10-31 20:57:30" text))
      (should (eq 'gitlab-date (get-text-property 0 'face text))))))

(ert-deftest gitlab-mode-date-keeps-a-propertized-stamp ()
  "A timestamp keeps the properties that `list-format-time' returns."
  (let ((stamp (concat (propertize "261031"
                                   'face '(:foreground "#00a3a0"))
                       (propertize "205730"
                                   'face '(italic org-agenda-date)))))
    (put-text-property 0 (length stamp) 'help-echo
                       "2026-10-31 20:57:30" stamp)
    (cl-letf (((symbol-function 'list-format-time)
               (lambda (&rest _) stamp)))
      (let ((cell (gitlab-list--date-cell
                   "2026-10-31T20:57:30.763Z")))
        (should (equal (substring-no-properties stamp)
                       (substring-no-properties cell)))
        (should (eq (get-text-property 0 'face cell)
                    (get-text-property 0 'face stamp)))
        (should (equal "2026-10-31 20:57:30"
                       (get-text-property 0 'help-echo cell))))
      (let ((text (gitlab--format-field-value
                   'updated_at "2026-10-31T20:57:30.763Z")))
        (should (eq (get-text-property 0 'face text)
                    (get-text-property 0 'face stamp)))
        (should (equal "2026-10-31 20:57:30"
                       (get-text-property 0 'help-echo text)))))))

(ert-deftest gitlab-mode-id-field-face ()
  "Identifier fields carry `gitlab-id'."
  (dolist (key '(id iid project_id sha before_sha merge_commit_sha))
    (should (eq 'gitlab-id
                (get-text-property
                 0 'face (gitlab--format-field-value key "42")))))
  (should (eq 'gitlab-branch
              (get-text-property
               0 'face (gitlab--format-field-value 'ref "main")))))

(ert-deftest gitlab-mode-author-face ()
  "An author field and a branch field carry their own face."
  (should (equal "Alice" (gitlab--format-author
                           '((name . "Alice") (username . "alice")))))
  (let ((author (let ((gitlab-show-author-username t))
                  (gitlab--format-author
                   '((name . "Alice") (username . "alice"))))))
    (should (equal "Alice (@alice)" author))
    (should (eq 'gitlab-author (get-text-property 0 'face author)))
    (should (eq 'gitlab-id (get-text-property 7 'face author))))
  (should (equal "@alice" (gitlab--format-author '((username . "alice")))))
  (should (eq 'gitlab-author
              (get-text-property 0 'face (gitlab--format-author "Bob"))))
  (should (equal "-" (gitlab--format-author nil)))
  (should-not (get-text-property 0 'face (gitlab--format-author nil)))
  (should (eq 'gitlab-branch
              (get-text-property 0 'face (gitlab--format-branch "main"))))
  (should (eq 'gitlab-tag
              (get-text-property
               0 'face (gitlab--format-branch "v1.0" t))))
  (should (equal "-" (gitlab--format-branch nil)))
  (dolist (key '(source_branch target_branch ref))
    (should (eq 'gitlab-branch
                (get-text-property
                 0 'face (gitlab--format-field-value key "main")))))
  (should (eq 'gitlab-author
              (get-text-property
               0 'face (gitlab--format-field-value
                        'author '((name . "Alice"))))))
  (dolist (key '(merge_user merged_by))
    (let ((text (let ((gitlab-show-author-username t))
                  (gitlab--format-field-value
                   key '((name . "Alice") (username . "alice"))))))
      (should (equal "Alice (@alice)" text))
      (should (eq 'gitlab-author (get-text-property 0 'face text)))
      (should (eq 'gitlab-id (get-text-property 7 'face text))))
    (should (equal "Alice"
                   (gitlab--format-field-value
                    key '((name . "Alice") (username . "alice")))))))

(ert-deftest gitlab-mode-tag-field-face ()
  "A ref that the tag flag marks a tag takes `gitlab-tag'."
  (let ((data '((ref . "v1.0") (tag . t))))
    (should (eq 'gitlab-tag
                (get-text-property
                 0 'face (gitlab--format-field-value
                          'ref (gitlab-data-field "ref" data) data))))
    (should (eq 'gitlab-branch
                (get-text-property
                 0 'face (gitlab--format-field-value
                          'ref "v1.0" '((ref . "v1.0") (tag . :false))))))
    (should-not (get-text-property
                 0 'face (gitlab--format-field-value 'tag t data)))))

(ert-deftest gitlab-mode-author-list-face ()
  "A field that holds users takes the faces of every user."
  (let ((reviewers
           (let ((gitlab-show-author-username t))
             (gitlab--format-field-value
              'reviewers
              '(((name . "Bob") (username . "bob"))
                ((name . "Carol") (username . "carol")))))))
    (should (equal "Bob (@bob), Carol (@carol)" reviewers))
    (should (eq 'gitlab-author (get-text-property 0 'face reviewers)))
    (should (eq 'gitlab-id (get-text-property 5 'face reviewers))))
  (should (equal "Bob, Carol"
                 (gitlab--format-field-value
                  'reviewers
                  '(((name . "Bob") (username . "bob"))
                    ((name . "Carol") (username . "carol"))))))
  (dolist (key '(author assignee assignees reviewers user))
    (let ((text (let ((gitlab-show-author-username t))
                  (gitlab--format-field-value
                   key '((name . "Alice") (username . "alice"))))))
      (should (eq 'gitlab-author (get-text-property 0 'face text)))
      (should (eq 'gitlab-id (get-text-property 7 'face text)))))
  (should (equal "-"
                 (gitlab--format-field-value 'assignees nil))))

(ert-deftest gitlab-mode-list-id-cell ()
  "A list identifier cell carries its face, its property and a button."
  (let* ((cell (gitlab-list--id-cell "!12" 'gitlab-merge-request-iid))
         (category (get-text-property 0 'category cell)))
    (should (equal "!12" cell))
    (should (eq 'gitlab-id (get-text-property 0 'face cell)))
    (should (equal "!12" (get-text-property 0 'gitlab-merge-request-iid cell)))
    (should (eq 'gitlab-object (get category 'type)))
    (should (eq 'highlight (get-text-property 0 'mouse-face cell)))
    (should-not (get-text-property 0 'keymap cell))))

(ert-deftest gitlab-mode-propertize-names-both-face-properties ()
  "`gitlab--propertize' names its face in both face properties."
  (let ((string (gitlab--propertize "x" 'shadow)))
    (should (equal "x" string))
    (should (eq 'shadow (get-text-property 0 'face string)))
    (should (eq 'shadow (get-text-property 0 'font-lock-face string)))))

(ert-deftest gitlab-mode-rendered-faces-survive-font-lock ()
  "A rendered detail buffer keeps every face after fontification.
`magit-section-mode' sets `font-lock-defaults' to a nil keyword
list, so `font-lock-mode' turns on in an interactive session, and
unfontification removes a plain `face' property.  Each face must
also name `font-lock-face'."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (gitlab--render-fields
      "Pipeline #1001 success"
      '((user (username . "alice") (name . "Alice"))
        (sha . "1111111111111111111111111111111111111111")
        (updated_at . "2026-10-31T20:57:30.763Z")))
     (font-lock-ensure)
     (cl-labels ((paint (needle)
                   (goto-char (point-min))
                   (should (search-forward needle nil t))
                   (get-text-property (match-beginning 0) 'font-lock-face)))
       (should (eq (paint "Updated At:") 'gitlab-field-name))
       (should (eq (paint "2026-10-31 20:57:30") 'gitlab-date))
       (should (eq (paint "Alice") 'gitlab-author))
       (should (eq (paint "1111111111111111111111111111111111111111")
                   'gitlab-id))
       (should (eq (paint "Pipeline #1001 success") 'gitlab-title))))))

(ert-deftest gitlab-mode-render-fields ()
  "A field table has labels, values and a field property."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab--render-fields
      "Merge request !12"
      '((iid . 12)
        (title . "Fix")
        (author (username . "alice") (name . "Alice"))))
     (should (string-match-p "Merge request !12" (buffer-string)))
     (should (string-match-p "Alice" (buffer-string)))
     (gitlab--goto-field 'title)
     (should (eq 'title (gitlab--field-at-point)))
     (should (string-match-p "Title:" (buffer-substring
                                        (line-beginning-position)
                                        (line-end-position)))))))

(ert-deftest gitlab-mode-render-fields-author-username ()
  "The author option adds the account name to a rendered field."
  (gitlab-test-with-environment
   (let ((gitlab-show-author-username t))
     (with-temp-buffer
       (gitlab--render-fields
        "Merge request !12"
        '((iid . 12)
          (author (username . "alice") (name . "Alice"))))
       (should (string-match-p "Alice (@alice)" (buffer-string)))))))

(ert-deftest gitlab-mode-point-record-text ()
  "A plain line records its text and its ordinal among equal lines."
  (with-temp-buffer
    (insert "Header\nsame\nother\nsame\n")
    (goto-char (point-min))
    (forward-line 3)
    (let ((record (gitlab--point-record)))
      (should (equal '(text "same" . 1) (plist-get record :identity)))
      (should (= 0 (plist-get record :offset)))
      (should (= 0 (plist-get record :column))))))

(ert-deftest gitlab-mode-point-record-blank-line ()
  "A blank line leans on the nearest line above that has an identity."
  (with-temp-buffer
    (insert "Header\nNote\n\nFooter\n")
    (goto-char (point-min))
    (forward-line 2)
    (let ((record (gitlab--point-record)))
      (should (equal '(text "Note" . 0) (plist-get record :identity)))
      (should (= 1 (plist-get record :offset))))))

(ert-deftest gitlab-mode-point-record-property ()
  "A field line records its section and its column."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (gitlab--render-fields "Merge request !12"
                            '((iid . 12) (status . "success")))
     (gitlab--goto-field 'status)
     (forward-char 10)
     (let ((record (gitlab--point-record)))
       (should (eq 'gitlab-field
                   (oref (plist-get record :section) type)))
       (should (equal 'status (oref (plist-get record :section) value)))
       (should (= 0 (plist-get record :line)))
       (should (= 10 (plist-get record :column)))))))

(ert-deftest gitlab-mode-point-restore-shifted ()
  "A restore finds the same line after the lines above changed."
  (with-temp-buffer
    (insert "Header\nNote one\nNote two\n")
    (goto-char (point-min))
    (forward-line 2)
    (forward-char 5)
    (let ((record (gitlab--point-record)))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "A much longer header\nAnother line\n\n\nNote one\nNote two   \n"))
      (gitlab--restore-point record)
      (should (equal "Note two" (gitlab--line-text)))
      (should (= 5 (- (point) (line-beginning-position)))))))

(ert-deftest gitlab-mode-point-restore-clips-column ()
  "A shorter line clips the column of point to its end."
  (with-temp-buffer
    (insert "Header\nNote      \n")
    (goto-char (point-min))
    (forward-line 1)
    (forward-char 8)
    (let ((record (gitlab--point-record)))
      (should (= 8 (plist-get record :column)))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Header\nNote\n"))
      (gitlab--restore-point record)
      (should (equal "Note" (gitlab--line-text)))
      (should (= (line-end-position) (point))))))

(ert-deftest gitlab-mode-point-restore-without-record ()
  "A nil record moves point to the start of the buffer."
  (with-temp-buffer
    (insert "Header\n\n")
    (goto-char (point-max))
    (gitlab--restore-point nil)
    (should (= (point-min) (point)))))

(ert-deftest gitlab-mode-render-keeps-point ()
  "A render keeps the section line and the column of point."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--last-data '((one . 1) (two . 2) (three . 3)))
     (gitlab--render)
     (gitlab--goto-field 'three)
     (forward-char 8)
     (let ((column (- (point) (line-beginning-position))))
       (gitlab--render)
       (should (eq 'three (oref (magit-current-section) value)))
       (should (= column (- (point) (line-beginning-position))))))))

(ert-deftest gitlab-mode-render-keeps-section-line ()
  "A new field above the reader keeps the line of the reader.
The record names the section, so a line that arrives above the
section moves the section and not the reader."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--last-data '((one . 1) (two . 2)))
     (gitlab--render)
     (gitlab--goto-field 'two)
     (setq-local gitlab--last-data '((zero . 0) (one . 1) (two . 2)))
     (gitlab--render)
     (should (eq 'two (oref (magit-current-section) value))))))

(ert-deftest gitlab-mode-render-keeps-other-window-point ()
  "A render keeps the point of a window that shows the buffer."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab other window point test*"))
         (configuration (current-window-configuration)))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-detail-mode)
             (setq-local gitlab--last-data
                         '((one . 1) (two . 2) (three . 3)))
             (gitlab--render))
           (switch-to-buffer buffer)
           (let ((window (display-buffer buffer
                                         '(display-buffer-below-selected))))
             (set-window-point window
                               (with-current-buffer buffer
                                 (gitlab--goto-field 'two)
                                 (point)))
             (select-window (next-window window))
             (with-current-buffer buffer
               (gitlab--render))
             (with-selected-window window
               (should (eq 'two (oref (magit-current-section) value))))))
       (set-window-configuration configuration)
       (kill-buffer buffer)))))

(ert-deftest gitlab-mode-stale-check ()
  "The stale check honours the refresh interval and pending state."
  (let ((gitlab-refresh-visible-only nil)
        (gitlab-refresh-interval 30)
        (gitlab-refresh-fast-interval 5))
    (with-temp-buffer
      (setq-local gitlab--last-fetch-time nil)
      (should (gitlab--buffer-stale-p))
      (setq-local gitlab--last-fetch-time (float-time))
      (should-not (gitlab--buffer-stale-p))
      (setq-local gitlab--last-fetch-time (- (float-time) 40))
      (should (gitlab--buffer-stale-p))
      (setq-local gitlab--pending t)
      (should-not (gitlab--buffer-stale-p)))))

(ert-deftest gitlab-mode-stale-check-finished-pipeline ()
  "A finished pipeline buffer does not poll."
  (gitlab-test-with-environment
   (let ((gitlab-refresh-visible-only nil)
         (gitlab-refresh-interval 30)
         (gitlab-refresh-fast-interval 5))
     (with-temp-buffer
       (gitlab-detail-mode)
       (setq-local gitlab--kind 'pipeline)
       (setq-local gitlab--last-fetch-time (- (float-time) 400))
       (setq-local gitlab--last-data
                   '((status . "success")
                     (jobs . (((status . "success"))
                              ((status . "failed"))
                              ((status . "manual"))))))
       (should-not (gitlab--buffer-stale-p))
       (let ((gitlab-refresh-finished-pipelines nil))
         (should (gitlab--buffer-stale-p)))
       (setq-local gitlab--last-data
                   '((status . "running")
                     (jobs . (((status . "running"))))))
       (should (gitlab--buffer-stale-p))
       (setq-local gitlab--last-data
                   '((status . "success")
                     (jobs . (((status . "success"))
                              ((status . "running"))))))
       (should (gitlab--buffer-stale-p))
       (setq-local gitlab--kind 'merge-request)
       (setq-local gitlab--last-data '((status . "merged")))
       (should (gitlab--buffer-stale-p))))))

(ert-deftest gitlab-mode-detail-refresh ()
  "A synchronous fetch renders the detail buffer."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--id "12")
     (setq-local gitlab--fetch-function
                 (lambda (_id success _error)
                   (funcall success '((iid . 12) (title . "Fix")))))
     (gitlab--refresh)
     (should (string-match-p "Fix" (buffer-string)))
     (should-not gitlab--pending)
     (should-not (buffer-modified-p)))))

(ert-deftest gitlab-mode-detail-error-keeps-data ()
  "A failed refresh keeps the last good content."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--id "12")
     (setq-local gitlab--fetch-function
                 (lambda (_id success _error)
                   (funcall success '((iid . 12) (title . "Good")))))
     (gitlab--refresh)
     (setq-local gitlab--fetch-function
                 (lambda (_id _success error)
                   (funcall error '(gitlab-cli-error "Boom"))))
     (gitlab--refresh)
     (should (string-match-p "Good" (buffer-string)))
     (should (string-match-p "Boom" (or header-line-format ""))))))

(ert-deftest gitlab-mode-refresh-after-write ()
  "A write drops the cache of its kind and fetches the buffer again."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--id "12")
     (setq-local gitlab--kind 'merge-request)
     (let ((invalidated nil)
           (reverted nil))
       (cl-letf (((symbol-function 'gitlab-cache-invalidate)
                  (lambda (&optional kind) (setq invalidated kind)))
                 ((symbol-function 'gitlab--revert-buffer)
                  (lambda (&rest _arguments) (setq reverted t))))
         (gitlab--refresh-after-write (current-buffer)))
       (should (eq 'merge-request invalidated))
       (should reverted)))))

(ert-deftest gitlab-mode-refresh-after-write-dead-buffer ()
  "A write that outlives its buffer drops every cached list."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab write test*"))
         (invalidated 'unset)
         (reverted nil))
     (kill-buffer buffer)
     (cl-letf (((symbol-function 'gitlab-cache-invalidate)
                (lambda (&optional kind) (setq invalidated kind)))
               ((symbol-function 'gitlab--revert-buffer)
                (lambda (&rest _arguments) (setq reverted t))))
       (gitlab--refresh-after-write buffer))
     (should-not invalidated)
     (should-not reverted))))

(ert-deftest gitlab-mode-list-refresh ()
  "A synchronous list fetch installs the rows of the collection."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t) ("Title" 20 t)])
     (setq-local gitlab-list--fetch-function
                 (lambda (success _error)
                   (funcall success '(((id . 1) (title . "One"))
                                      ((id . 2) (title . "Two"))))))
     (setq-local gitlab-list--rows-function
                 (lambda (data)
                   (mapcar (lambda (row)
                             (let ((id (gitlab-data-id-string
                                        (gitlab-data-field "id" row))))
                               (gitlab-mode-test-row
                                id (gitlab-data-field-string "title" row))))
                           data)))
     (list-mode-init)
     (gitlab-list--refresh)
     (should (= 2 (length list-mode-rows)))
     (should (equal '("1" "2") (gitlab-mode-test--visible-keys)))
     (should (string-match-p "One" (buffer-string))))))


(ert-deftest gitlab-mode-list-header-line ()
  "A list buffer shows the column names in its header line.
The library rebuilds the header line on every print, so the error
path and its end leave the names in place."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t) ("Title" 12 t)])
     (setq-local list-mode-default-sort-key '("ID" . t))
     (list-mode-init)
     (list-mode-set-rows (gitlab-mode-test-rows '(("1" . "one"))))
     (should (string-match-p "ID" (gitlab-mode-test--header-text)))
     (should (string-match-p "Title" (gitlab-mode-test--header-text)))
     (gitlab--set-error '(gitlab-cli-error "Offline"))
     (should (string-match-p "Offline" (format "%s" mode-line-process)))
     (gitlab--clear-error)
     (should (string-match-p "Title" (gitlab-mode-test--header-text))))))


(defvar gitlab-mode-test--header-format
  [("ID" 8 t) ("Title" 12 t)]
  "Columns of `gitlab-mode-test-list-mode'.")

(define-derived-mode gitlab-mode-test-list-mode gitlab-list-mode
  "GitLab Test List"
  "List mode that declares its columns itself.
The suite runs the mode body of an open buffer again through
`gitlab-list--show', so the body declares the columns and installs
the header line every time."
  :group 'gitlab
  (setq-local list-mode-columns gitlab-mode-test--header-format)
  (setq-local list-mode-default-sort-key '("ID" . t))
  (list-mode-init))


(ert-deftest gitlab-mode-list-second-display-keeps-header ()
  "A second display of an open list buffer keeps its header line.
`define-derived-mode' runs `kill-all-local-variables', so the mode
body declares the columns and installs the header again."
  (gitlab-test-with-environment
   (cl-letf (((symbol-function 'pop-to-buffer)
              (lambda (buffer &rest _arguments) (set-buffer buffer)))
             ((symbol-function 'gitlab-list--refresh) #'ignore))
     (gitlab-list--show "*GitLab Test List*" #'gitlab-mode-test-list-mode)
     (should (string-match-p "Title" (gitlab-mode-test--header-text)))
     (gitlab-list--show "*GitLab Test List*" #'gitlab-mode-test-list-mode)
     (should (string-match-p "Title" (gitlab-mode-test--header-text)))
     (kill-buffer (current-buffer)))))


(ert-deftest gitlab-mode-list-reads-nothing-on-a-line-without-a-row ()
  "A placeholder line and a line behind the table read no data.
The provider of `thing-at-point' answers nil instead of signalling,
so no command at point meets a `wrong-type-argument'."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t)])
     (list-mode-init)
     (list-mode-set-rows
      (list (list-row-placeholder-create :key "pending")))
     (goto-char (point-min))
     (should-not (gitlab-list--row-at-point))
     (should-not (gitlab-list--data-at-point))
     (should-not (gitlab-list--thing-at-point-url))
     (should-not (thing-at-point 'url))
     (should-error (gitlab-list-copy-id) :type 'user-error)
     (should-error (gitlab-list-open-web) :type 'user-error))))

(ert-deftest gitlab-mode-list-keys-keep-the-region ()
  "RET and o run the commands of this layer, so a region opens as one.
The rest of the row keys come from `list-mode-map'."
  (with-temp-buffer
    (gitlab-list-mode)
    (should (eq (key-binding (kbd "RET")) #'gitlab-list-open))
    (should (eq (key-binding (kbd "o")) #'gitlab-open-other-window))
    (should (eq (key-binding (kbd "TAB")) #'list-mode-toggle-row))
    (should (eq (key-binding (kbd "S")) #'list-mode-sort))
    (should (eq (key-binding (kbd "{")) #'list-mode-narrow-column))
    (should (eq (key-binding (kbd "}")) #'list-mode-widen-column))
    (should (eq (key-binding (kbd "c")) #'gitlab-list-copy-id))
    (should (eq (key-binding (kbd "w")) #'gitlab-list-open-web))))

(ert-deftest gitlab-mode-list-visit-unknown-kind ()
  "A row that names no GitLab object opens nothing."
  (should-error (gitlab-list--visit-id 'job "1") :type 'user-error))

(ert-deftest gitlab-mode-apply-target-waits-on-the-parent ()
  "A target whose child row waits for a fetch lands on the parent row.
The target stays, so the print that shows the child row moves point
there, and a record of an earlier release that names the ID alone
still opens its row."
  (with-temp-buffer
    (gitlab-list-mode)
    (setq-local list-mode-columns [("ID" 8 t)])
    (list-mode-init)
    (list-mode-set-rows
     (list (gitlab-mode-test-row "10" "ten")
           (gitlab-mode-test-row "20" "twenty")))
    (setq-local gitlab--target '(row "10" "10.1"))
    (gitlab--apply-target)
    (should (equal "10" (list-mode-key-at-point)))
    (should (equal '(row "10" "10.1") gitlab--target))
    (setq-local gitlab--target '(row . "20"))
    (gitlab--apply-target)
    (should (equal "20" (list-mode-key-at-point)))
    (should-not gitlab--target)))

(ert-deftest gitlab-mode-list-error ()
  "A list error goes to the mode line."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t)])
     (setq-local gitlab-list--fetch-function
                 (lambda (_success error)
                   (funcall error '(gitlab-cli-error "Offline"))))
     (list-mode-init)
     (gitlab-list--refresh)
     (should (string-match-p "Offline" (format "%s" mode-line-process))))))


(ert-deftest gitlab-mode-navigation-property ()
  "RET opens the object that the text property names."
  (with-temp-buffer
    (insert (gitlab--nav-string "#100 success" 'gitlab-pipeline-id "100"))
    (goto-char (point-min))
    (let (opened)
      (cl-letf (((symbol-function 'gitlab-display-pipeline)
                 (lambda (id) (setq opened id))))
        (gitlab-open-at-point))
      (should (equal "100" opened)))))

(ert-deftest gitlab-mode-navigation-string-is-a-button ()
  "A navigation string is a text button of the type `gitlab-object'.
`button.el' supplies the mouse face, the tooltip and the action, so
the renderer names none of them."
  (let* ((string (gitlab--nav-string "#100" 'gitlab-pipeline-id "100"))
         (category (get-text-property 0 'category string)))
    (should (equal "#100" string))
    (should (eq 'gitlab-object (get category 'type)))
    (should (equal "100" (get-text-property 0 'gitlab-pipeline-id string)))
    (should (eq 'highlight (get-text-property 0 'mouse-face string)))
    (should (equal "100" (get-text-property 0 'help-echo string)))
    (should-not (get-text-property 0 'keymap string))))

(ert-deftest gitlab-mode-list-open-region-hook ()
  "An active region opens through the region function of the list.
The row at point answers only when that function declines."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t) ("Title" 12 t)])
     (list-mode-init)
     (list-mode-set-rows (gitlab-mode-test-rows '(("7" . "title"))))
     (goto-char (point-min))
     (let ((opened nil)
           (transient-mark-mode t))
       (cl-letf (((symbol-function 'list-mode-visit-row)
                  (lambda () (setq opened 'row))))
         (setq-local gitlab-list--region-open-function
                     (lambda () (setq opened 'region) t))
         (push-mark (point) t t)
         (goto-char (point-max))
         (activate-mark)
         (gitlab-list-open)
         (should (eq 'region opened))
         (deactivate-mark)
         (setq opened nil)
         (setq-local gitlab-list--region-open-function (lambda () nil))
         (push-mark (point) t t)
         (goto-char (point-max))
         (activate-mark)
         (gitlab-list-open)
         (should (eq 'row opened)))))))


(ert-deftest gitlab-mode-button-push-opens-object ()
  "`push-button' runs the action of a GitLab object button."
  (with-temp-buffer
    (insert (gitlab--nav-string "#100" 'gitlab-pipeline-id "100") "\n")
    (gitlab-detail-mode)
    (let (opened)
      (cl-letf (((symbol-function 'gitlab-display-pipeline)
                 (lambda (id) (setq opened id))))
        (should (push-button (point-min))))
      (should (equal "100" opened)))))

(ert-deftest gitlab-mode-button-opens-commit ()
  "A commit line opens the commit at point."
  (with-temp-buffer
    (insert (gitlab--button-string "abc123d Fix" "Open the commit"))
    (add-text-properties (point-min) (point-max)
                         '(gitlab-commit-sha "abc123def"))
    (gitlab-detail-mode)
    (let (opened)
      (cl-letf (((symbol-function 'gitlab-git-show-commit)
                 (lambda (sha) (setq opened sha))))
        (goto-char (point-min))
        (gitlab-open-at-point))
      (should (equal "abc123def" opened)))))

(ert-deftest gitlab-mode-button-follows-one-click ()
  "One click follows a button in a detail buffer alone.
A list buffer keeps the click for the selection of a row."
  (with-temp-buffer
    (gitlab-detail-mode)
    (should (gitlab--button-follow-mouse-1-p (point-min)))
    (gitlab-list-mode)
    (should-not (gitlab--button-follow-mouse-1-p (point-min)))))

(defun gitlab-mode-test--reference-url (text)
  "Return the web URL of the first reference of TEXT."
  (with-temp-buffer
    (setq-local gitlab--context "group/project@gitlab.example.com")
    (insert text)
    (goto-char (point-min))
    (should (re-search-forward (gitlab--bug-reference-regexp) nil t))
    (gitlab--bug-reference-url)))

(ert-deftest gitlab-mode-bug-reference-regexp ()
  "The reference regexp marks the sigil, the number and the project."
  (with-temp-buffer
    (insert "Fix !12 and other/proj#34 and a/b/c!7 and plain")
    (goto-char (point-min))
    (let ((regexp (gitlab--bug-reference-regexp)))
      (should (re-search-forward regexp nil t))
      (should (equal "!12" (match-string-no-properties 0)))
      (should-not (match-string-no-properties 2))
      (should (equal "!" (match-string-no-properties 3)))
      (should (equal "12" (match-string-no-properties 4)))
      (should (re-search-forward regexp nil t))
      (should (equal "other/proj#34" (match-string-no-properties 0)))
      (should (equal "other/proj" (match-string-no-properties 2)))
      (should (equal "#" (match-string-no-properties 3)))
      (should (re-search-forward regexp nil t))
      (should (equal "a/b/c!7" (match-string-no-properties 0)))
      (should-not (re-search-forward regexp nil t)))))

(ert-deftest gitlab-mode-bug-reference-url ()
  "A reference becomes the web URL of its object on the buffer instance."
  (should (equal
           "https://gitlab.example.com/group/project/-/merge_requests/12"
           (gitlab-mode-test--reference-url "Fix !12")))
  (should (equal
           "https://gitlab.example.com/other/proj/-/pipelines/34"
           (gitlab-mode-test--reference-url "See other/proj#34")))
  (should (equal
           "https://gitlab.example.com/group/project/-/jobs/56"
           (gitlab-mode-test--reference-url "Job &56")))
  (should (equal
           "https://gitlab.example.com/group/project/-/work_items/21"
           (gitlab-mode-test--reference-url "Work item %21"))))

(ert-deftest gitlab-mode-detail-links-text ()
  "A detail buffer links its text through two built-in modes."
  (let ((gitlab-bug-reference t)
        (gitlab-goto-address t))
    (with-temp-buffer
      (gitlab-detail-mode)
      (should bug-reference-mode)
      (should goto-address-mode)
      (should (equal (gitlab--bug-reference-regexp)
                     bug-reference-bug-regexp))
      (should (eq #'gitlab--bug-reference-url bug-reference-url-format))))
  (let ((gitlab-bug-reference nil)
        (gitlab-goto-address nil))
    (with-temp-buffer
      (gitlab-detail-mode)
      (should-not bug-reference-mode)
      (should-not goto-address-mode))))

(ert-deftest gitlab-mode-detail-reference-overlay ()
  "The overlay of a reference carries its web URL."
  (gitlab-test-with-environment
   (with-temp-buffer
     (insert "Fix !12\n")
     (gitlab-detail-mode)
     (setq-local gitlab--context "group/project@gitlab.example.com")
     (bug-reference-fontify (point-min) (point-max))
     (let ((overlay (seq-find (lambda (overlay)
                                (overlay-get overlay 'bug-reference-url))
                              (overlays-in (point-min) (point-max)))))
       (should overlay)
       (should (equal
                "https://gitlab.example.com/group/project/-/merge_requests/12"
                (overlay-get overlay 'bug-reference-url)))))))

(defun gitlab-mode-test--insert-title ()
  "Insert the title section of the test detail buffer."
  (gitlab--insert-title "Test detail"))

(defun gitlab-mode-test--insert-first ()
  "Insert the first group section of the test detail buffer."
  (insert "\n")
  (magit-insert-section (gitlab-group "First")
    (gitlab--insert-group-heading "First")
    (insert "first body one\nfirst body two\n")))

(defun gitlab-mode-test--insert-second ()
  "Insert the second group section of the test detail buffer."
  (insert "\n")
  (magit-insert-section (gitlab-group "Second")
    (gitlab--insert-group-heading "Second")
    (insert "second body one\nsecond body two\n")))

(defvar gitlab-mode-test-sections-hook
  '(gitlab-mode-test--insert-title
    gitlab-mode-test--insert-first
    gitlab-mode-test--insert-second)
  "Sections of the test detail buffer.")

(defun gitlab-mode-test--group (value)
  "Return the group section of VALUE in the current buffer, or nil."
  (magit-get-section `((gitlab-group . ,value)
                       (gitlab-detail . ,(oref magit-root-section value)))))

(ert-deftest gitlab-mode-detail-sections ()
  "A detail buffer is a tree of Magit sections.
The root section names the buffer kind, one section covers each
field line, and a group section holds its rows."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (should (eq major-mode 'gitlab-detail-mode))
     (should (derived-mode-p 'magit-section-mode))
     (should (eq 'magit-section-toggle
                 (lookup-key gitlab-detail-mode-map (kbd "TAB"))))
     (gitlab--render-fields "Merge request !12" '((iid . 12) (title . "Fix")))
     (should magit-root-section)
     (should (equal '(gitlab-title gitlab-field gitlab-field)
                    (mapcar (lambda (section) (oref section type))
                            (oref magit-root-section children))))
     (should (eq 'gitlab-title
                 (get-text-property (point-min) 'face)))
     (should (equal '(iid title)
                    (mapcar (lambda (section) (oref section value))
                            (seq-filter (lambda (section)
                                          (eq 'gitlab-field
                                              (oref section type)))
                                        (oref magit-root-section children))))))))

(ert-deftest gitlab-mode-detail-fold-section ()
  "TAB folds the section at point and TAB folds it open again.
The command works from any line of a section, not only from its
heading."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--sections-hook 'gitlab-mode-test-sections-hook)
     (gitlab--render)
     (goto-char (point-min))
     (search-forward "second body two")
     (beginning-of-line)
     (let ((section (magit-current-section)))
       (should (eq 'gitlab-group (oref section type)))
       (should (equal "Second" (oref section value)))
       (call-interactively #'magit-section-toggle)
       (should (oref section hidden))
       (should (invisible-p (oref section content)))
       (should-not (oref (gitlab-mode-test--group "First") hidden)))
     (goto-char (point-min))
     (search-forward "Second")
     (beginning-of-line)
     (call-interactively #'magit-section-toggle)
     (should-not (oref (gitlab-mode-test--group "Second") hidden)))))

(ert-deftest gitlab-mode-detail-fold-survives-render ()
  "A render keeps the folded sections of a detail buffer.
The visibility cache keys on the section identity, so a fold
survives a second tree."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--sections-hook 'gitlab-mode-test-sections-hook)
     (gitlab--render)
     (goto-char (point-min))
     (search-forward "First")
     (beginning-of-line)
     (call-interactively #'magit-section-toggle)
     (should (oref (gitlab-mode-test--group "First") hidden))
     (gitlab--render)
     (should (oref (gitlab-mode-test--group "First") hidden))
     (should-not (oref (gitlab-mode-test--group "Second") hidden)))))

(ert-deftest gitlab-mode-detail-section-ident-names-the-kind ()
  "Two buffer kinds never share a section identity.
A fold of one buffer would otherwise reach the buffer of another
kind through the identity keyed visibility cache."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--kind 'merge-request
                 gitlab--sections-hook 'gitlab-mode-test-sections-hook)
     (gitlab--render)
     (let ((merge-request (magit-section-ident
                           (gitlab-mode-test--group "First"))))
       (setq-local gitlab--kind 'pipeline)
       (gitlab--render)
       (should-not (equal merge-request
                          (magit-section-ident
                           (gitlab-mode-test--group "First"))))))))

(ert-deftest gitlab-mode-render-dropped-section ()
  "A render that drops the recorded section keeps the reader near it.
`magit-section-goto-successor' falls back to a neighbour section of
the vanished one, and to the root section when nothing is left."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--last-data '((one . 1) (two . 2)))
     (gitlab--render)
     (gitlab--goto-field 'two)
     (setq-local gitlab--last-data '((one . 1)))
     (gitlab--render)
     (should (eq 'one (oref (magit-current-section) value)))
     (setq-local gitlab--last-data nil)
     (gitlab--render)
     (should (= (point-min) (point))))))

(ert-deftest gitlab-mode-imenu-index-with-sections ()
  "The imenu index names the sections and the field lines."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (gitlab--render-fields "Merge request !12" '((iid . 12) (title . "Fix")))
     (let ((index (gitlab--imenu-index)))
       (should (equal "Merge request !12" (car (car index))))
       (should (member "Title" (mapcar #'car index)))))))

(ert-deftest gitlab-mode-list-revert ()
  "`revert-buffer' fetches the collection again."
  (gitlab-test-with-environment
   (with-temp-buffer
     (let ((calls 0))
       (gitlab-list-mode)
       (setq-local list-mode-columns [("ID" 8 t)])
       (setq-local gitlab-list--fetch-function
                   (lambda (success _error)
                     (setq calls (1+ calls))
                     (funcall success nil)))
       (setq-local gitlab-list--rows-function #'ignore)
       (list-mode-init)
       (gitlab-list--refresh)
       (should (= 1 calls))
       (revert-buffer nil t)
       (should (= 2 calls))))))


(ert-deftest gitlab-mode-detail-directory ()
  "A detail buffer keeps the project root for glab."
  (gitlab-test-with-environment
   (let ((default-directory (file-name-as-directory "/some/project/sub")))
     (with-temp-buffer
       (cl-letf (((symbol-function 'project-current)
                  (lambda (&rest _arguments) 'stub-project))
                 ((symbol-function 'project-root)
                  (lambda (_project) "/some/project/")))
         (let ((buffer (gitlab--prepare-detail
                        (lambda (_id _context) "*GitLab directory test*")
                        #'gitlab-detail-mode "1")))
           (unwind-protect
               (with-current-buffer buffer
                 (should (equal "/some/project/" default-directory))
                 (should (equal "/some/project/" gitlab-cli-directory))
                 (should-not (buffer-modified-p)))
             (kill-buffer buffer))))))))

(ert-deftest gitlab-mode-detail-directory-outside-project ()
  "A detail buffer keeps the directory when it belongs to no project."
  (gitlab-test-with-environment
   (let ((default-directory (file-name-as-directory "/no/project")))
     (with-temp-buffer
       (cl-letf (((symbol-function 'project-current)
                  (lambda (&rest _arguments) nil)))
         (let ((buffer (gitlab--prepare-detail
                        (lambda (_id _context)
                          "*GitLab directory fallback test*")
                        #'gitlab-detail-mode "1")))
           (unwind-protect
               (with-current-buffer buffer
                 (should (equal (file-name-as-directory "/no/project")
                                default-directory))
                 (should (equal (file-name-as-directory "/no/project")
                                gitlab-cli-directory)))
             (kill-buffer buffer))))))))




(ert-deftest gitlab-mode-prepare-buffer-session-order ()
  "A display session cleans up, enters its mode, sets up and starts."
  (gitlab-test-with-environment
   (let* ((gitlab-repository "group/project")
          (events nil)
          (mode (lambda ()
                  (push 'mode events)
                  (setq-local gitlab--kind 'merge-request))))
     (with-temp-buffer
       (cl-letf (((symbol-function 'gitlab--refresh)
                  (lambda () (push 'start events))))
         (let ((buffer (gitlab--prepare-buffer
                        (lambda (_id _context) "*GitLab session test*")
                        mode "12"
                        :cleanup (lambda () (push 'cleanup events))
                        :setup (lambda () (push 'setup events)))))
           (unwind-protect
               (with-current-buffer buffer
                 (should (equal '(start setup mode cleanup) events))
                 (should (equal "12" gitlab--id))
                 (should (equal (list mode "12" "group/project")
                                gitlab--identity))
                 (should (equal "group/project!12"
                                list-buffers-directory)))
             (kill-buffer buffer))))))))

(ert-deftest gitlab-mode-kill-pending-clears-before-delete ()
  "Cancelling a fetch clears its state before deleting its process."
  (let ((process (make-pipe-process :name "gitlab-test-cancel" :noquery t)))
    (unwind-protect
        (with-temp-buffer
          (setq-local gitlab--pending process
                      gitlab--refresh-requested t
                      gitlab--fetch-marker (list nil))
          (let (seen)
            (cl-letf (((symbol-function 'delete-process)
                       (lambda (_process)
                         (setq seen (list gitlab--pending
                                          gitlab--refresh-requested
                                          gitlab--fetch-marker)))))
              (gitlab--kill-pending))
            (should (equal '(nil nil nil) seen))
            (should-not gitlab--pending)
            (should-not gitlab--refresh-requested)
            (should-not gitlab--fetch-marker)))
      (delete-process process))))

(ert-deftest gitlab-mode-list-columns ()
  "Each list mode declares its columns and its default sort column.
The library owns the fit, so the mode hands over the declaration
and the header line follows it."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-merge-request-list-mode)
     (should (eq list-mode-columns gitlab-merge-request-list-format))
     (should (equal '("Updated" . t) (list-mode-sort-key))))
   (with-temp-buffer
     (gitlab-pipeline-list-mode)
     (should (eq list-mode-columns gitlab-pipeline-list-format))
     (should (equal '("Updated" . t) (list-mode-sort-key))))
   (with-temp-buffer
     (gitlab-work-item-list-mode)
     (should (eq list-mode-columns gitlab-work-item-list-format))
     (should (equal '("Updated" . t) (list-mode-sort-key))))))














(ert-deftest gitlab-mode-list-number-sort ()
  "The ID column sorts by the number of the row and ignores the sigil."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns
                 [("IID" 7 gitlab-list--number-sort)
                  ("Title" 20 t)])
     (list-mode-init)
     (list-mode-set-rows (gitlab-mode-test-rows '(("13" . "b")
                                                  ("2" . "a"))))
     (list-mode-set-sort "IID" nil)
     (should (equal '("2" "13") (gitlab-mode-test--visible-keys)))
     (list-mode-set-sort "IID" t)
     (should (equal '("13" "2") (gitlab-mode-test--visible-keys))))))


(ert-deftest gitlab-mode-list-change-hook-kind ()
  "A list refresh passes its collection kind to the change hook."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t)])
     (setq-local gitlab-list--kind 'merge-request)
     (setq-local gitlab-list--fetch-function
                 (lambda (success _error) (funcall success nil)))
     (setq-local gitlab-list--rows-function #'ignore)
     (list-mode-init)
     (let* (seen
            (gitlab-change-functions
             (list (lambda (kind id _data) (setq seen (list kind id))))))
       (gitlab-list--refresh)
       (should (equal '(merge-request nil) seen))))))


(ert-deftest gitlab-mode-list-buffers-directory ()
  "A list buffer names its project in `list-buffers-directory'."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project"))
     (with-temp-buffer
       (gitlab-list-mode)
       (setq-local gitlab-list--kind 'merge-request)
       (gitlab--update-list-buffers-directory)
       (should (equal "group/project" list-buffers-directory))))))

(ert-deftest gitlab-mode-format-object-job ()
  "A nested job gets no pipeline property."
  (let* ((value (gitlab--format-value
                 '((id . 5) (status . "failed") (stage . "test")
                   (name . "lint"))))
         (pipeline (get-text-property 0 'gitlab-pipeline-id value)))
    (should (equal "#5 failed" value))
    (should-not pipeline)))

(ert-deftest gitlab-mode-parent-and-sibling-commands-need-a-parent ()
  "A buffer without a parent signals a `user-error'.
A detail buffer names no parent view here, and a list buffer holds
no siblings at all."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (should-error (gitlab-go-to-parent) :type 'user-error)
     (should-error (gitlab-next-sibling) :type 'user-error)
     (should-error (gitlab-previous-sibling) :type 'user-error))
   (with-temp-buffer
     (gitlab-list-mode)
     (should-error (gitlab-next-sibling) :type 'user-error))))

(ert-deftest gitlab-mode-go-to-parent-keys ()
  "The detail and job log modes remap `dired-jump'."
  (dolist (mode '(gitlab-detail-mode gitlab-job-log-mode))
    (with-temp-buffer
      (funcall mode)
      (should (eq #'gitlab-go-to-parent
                  (key-binding (kbd "C-x C-j"))))
      (dolist (command '(dired-jump dired-up-directory))
        (should (eq #'gitlab-go-to-parent
                    (command-remapping command)))))))

(ert-deftest gitlab-mode-go-to-parent-list-keys ()
  "A list buffer keeps the Dired meaning of `dired-jump'."
  (with-temp-buffer
    (gitlab-list-mode)
    (should (eq #'dired-jump (key-binding (kbd "C-x C-j"))))))

(ert-deftest gitlab-mode-sibling-keys ()
  "The detail and job log modes bind both sibling commands."
  (dolist (mode '(gitlab-detail-mode gitlab-job-log-mode))
    (with-temp-buffer
      (funcall mode)
      (should (eq #'gitlab-next-sibling
                  (key-binding (kbd "C-c C-n"))))
      (should (eq #'gitlab-previous-sibling
                  (key-binding (kbd "C-c C-p"))))
      (should (eq #'gitlab-next-sibling (key-binding [mouse-9])))
      (should (eq #'gitlab-previous-sibling (key-binding [mouse-8]))))))

(ert-deftest gitlab-mode-sibling-group-list ()
  "A detail buffer walks the rows of the group list that opened it."
  (gitlab-test-with-environment
   (let ((list-buffer (generate-new-buffer " *gitlab-group-list*"))
         (detail (generate-new-buffer " *gitlab-group-detail*")))
     (unwind-protect
         (progn
           (with-current-buffer list-buffer
             (gitlab-merge-request-list-mode)
             (setq-local gitlab--scope 'group)
             (setq-local gitlab--context "my-group")
             (setq-local gitlab--identity
                         (list #'gitlab-merge-request-list-mode nil
                               "my-group"))
             (setq-local list-mode-columns [("IID" 12 t)])
             (list-mode-init)
             (list-mode-set-rows
              (mapcar (lambda (id) (gitlab-mode-test-row id id))
                      '("group/one!12" "group/two!13"))))
           (with-current-buffer detail
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "13"
                         gitlab--context "group/two"
                         gitlab--identity
                         (list #'gitlab-merge-request-mode "13"
                               "group/two"))
             (let ((opened nil))
               (cl-letf (((symbol-function 'gitlab-display-merge-request)
                          (lambda (id) (setq opened id))))
                 (gitlab-previous-sibling))
               (should (equal "group/one!12" opened)))))
       (with-current-buffer list-buffer (set-buffer-modified-p nil))
       (with-current-buffer detail (set-buffer-modified-p nil))
       (kill-buffer list-buffer)
       (kill-buffer detail)))))

(ert-deftest gitlab-mode-sibling-ignores-another-project-list ()
  "A project list of another context supplies no siblings.
The fallback serves a group list alone, because only its rows name
their own project.  A bare IID of another project's list must not
be taken for this object."
  (gitlab-test-with-environment
   (let ((list-buffer (generate-new-buffer " *gitlab-other-project-list*"))
         (detail (generate-new-buffer " *gitlab-other-project-detail*")))
     (unwind-protect
         (progn
           (with-current-buffer list-buffer
             (gitlab-merge-request-list-mode)
             (setq-local gitlab--context "group/one"
                         gitlab--identity
                         (list #'gitlab-merge-request-list-mode nil
                               "group/one")
                         list-mode-columns [("IID" 12 t)])
             (list-mode-init)
             (list-mode-set-rows
              (mapcar (lambda (id) (gitlab-mode-test-row id id))
                      '("12" "13"))))
           (with-current-buffer detail
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12"
                         gitlab--context "group/two"
                         gitlab--identity
                         (list #'gitlab-merge-request-mode "12"
                               "group/two"))
             (let ((opened nil))
               (cl-letf (((symbol-function 'gitlab-display-merge-request)
                          (lambda (id) (setq opened id))))
                 (should-error (gitlab-next-sibling) :type 'user-error))
               (should-not opened))))
       (with-current-buffer list-buffer (set-buffer-modified-p nil))
       (with-current-buffer detail (set-buffer-modified-p nil))
       (kill-buffer list-buffer)
       (kill-buffer detail)))))

(ert-deftest gitlab-mode-sibling-position-names-the-row-project ()
  "A group row names its project, so two equal IIDs stay apart."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-merge-request-mode)
     (setq-local gitlab--kind 'merge-request
                 gitlab--id "12"
                 gitlab--context "group/two")
     (should (= 1 (gitlab--sibling-position
                   '(("group/one!12" . nil)
                     ("group/two!12" . nil))))))))

(ert-deftest gitlab-mode-list-children ()
  "The children of a list buffer are the top-level rows in display order.
A child row of an expanded row stays out, because it belongs to the
parent row and not to the collection."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t)])
     (list-mode-init)
     (let ((row (gitlab-mode-test-row
                 "10" "ten" (list (gitlab-mode-test-row "10.1" "child")))))
       (list-mode-set-rows (list row (gitlab-mode-test-row "2" "two")))
       (should (equal '(("10" . nil) ("2" . nil)) (gitlab--children)))
       (list-mode-goto-key-path '("10"))
       (list-mode-toggle-row)
       (should (equal '("10" "10.1" "2")
                      (gitlab-mode-test--visible-keys)))
       (should (equal '(("10" . nil) ("2" . nil))
                      (gitlab--children)))))))


(ert-deftest gitlab-mode-children-by-function ()
  "A parent buffer with a children function answers with it."
  (with-temp-buffer
    (gitlab-detail-mode)
    (setq-local gitlab--children-function
                (lambda () '(("5001" . "build") ("5002" . "test"))))
    (should (equal '(("5001" . "build") ("5002" . "test"))
                   (gitlab--children)))))

(ert-deftest gitlab-mode-open-other-window-dispatch ()
  "`gitlab-open-other-window' runs the RET path of the buffer.
A list buffer visits through the library, which binds the display
action itself, and a detail buffer binds that action around
`gitlab-open-at-point'."
  (with-temp-buffer
    (gitlab-list-mode)
    (let ((opened nil)
          (action nil))
      (cl-letf (((symbol-function 'gitlab-list-open)
                 (lambda ()
                   (setq opened 'list
                         action display-buffer-overriding-action))))
        (gitlab-open-other-window))
      (should (eq 'list opened))
      (should (equal '((display-buffer-reuse-window
                        display-buffer-pop-up-window)
                       (inhibit-same-window . t))
                     action))))
  (with-temp-buffer
    (gitlab-detail-mode)
    (let ((opened nil)
          (action nil))
      (cl-letf (((symbol-function 'gitlab-open-at-point)
                 (lambda ()
                   (setq opened 'detail
                         action display-buffer-overriding-action))))
        (gitlab-open-other-window))
      (should (eq 'detail opened))
      (should (equal '((display-buffer-reuse-window
                        display-buffer-pop-up-window)
                       (inhibit-same-window . t))
                     action)))))


(ert-deftest gitlab-mode-open-other-window-selects-other-window ()
  "The command selects a window other than the caller window."
  (save-window-excursion
    (let ((origin (get-buffer-create " *gitlab-other-window-origin*"))
          (target (get-buffer-create " *gitlab-other-window-target*"))
          start)
      (unwind-protect
          (progn
            (switch-to-buffer origin)
            (setq start (selected-window))
            (cl-letf (((symbol-function 'gitlab-open-at-point)
                       (lambda () (pop-to-buffer target))))
              (with-temp-buffer
                (gitlab-detail-mode)
                (gitlab-open-other-window)))
            (should-not (eq start (selected-window)))
            (should (eq target (window-buffer (selected-window))))
            (should (= 2 (length (window-list)))))
        (kill-buffer origin)
        (kill-buffer target)))))

(ert-deftest gitlab-mode-command-modes ()
  "Every display command names the modes in which it works."
  (should (equal '(gitlab-detail-mode)
                 (command-modes #'gitlab-open-at-point)))
  (should (equal '(gitlab-detail-mode)
                 (command-modes #'gitlab-mouse-open-at-point)))
  (should (equal '(gitlab-detail-mode)
                 (command-modes #'gitlab-mouse-visit-or-set-point)))
  (should (equal '(gitlab-detail-mode) (command-modes #'gitlab-open-web)))
  (should (equal '(gitlab-detail-mode) (command-modes #'gitlab-pop)))
  (should-not (command-modes #'gitlab-copy-id))
  (should (equal '(gitlab-detail-mode gitlab-job-log-mode)
                 (command-modes #'gitlab-go-to-parent)))
  (should (equal '(gitlab-detail-mode gitlab-job-log-mode)
                 (command-modes #'gitlab-next-sibling)))
  (should (equal '(gitlab-detail-mode gitlab-job-log-mode)
                 (command-modes #'gitlab-previous-sibling)))
  (should (equal '(gitlab-list-mode) (command-modes #'gitlab-list-open)))
  (should-not (command-modes #'gitlab-open-other-window))
  (should (equal '(gitlab-list-mode)
                 (command-modes #'gitlab-list-copy-id)))
  (should (equal '(gitlab-list-mode)
                 (command-modes #'gitlab-list-open-web))))

(ert-deftest gitlab-mode-command-modes-filter-mx ()
  "A mode-tagged command hides outside its mode in command completion."
  (with-temp-buffer
    (should-not (command-completion-default-include-p
                 #'gitlab-open-web (current-buffer)))
    (gitlab-detail-mode)
    (should (command-completion-default-include-p
             #'gitlab-open-web (current-buffer)))
    (gitlab-list-mode)
    (should-not (command-completion-default-include-p
                 #'gitlab-open-web (current-buffer)))))

(ert-deftest gitlab-mode-remaps-the-json-major-mode ()
  "Both JSON major modes remap the export command of each base mode.
The binding lives in this layer and not in `gitlab-export', because
an autoloaded display command loads `gitlab-mode' alone.  Emacs 30
ships `json-ts-mode' beside `js-json-mode', so a buffer that visits
JSON with tree-sitter keeps the export key.  The target stays a
symbol, so the export layer loads on the first key that reaches it."
  (should (fboundp 'json-ts-mode))
  (dolist (mode '(gitlab-detail-mode gitlab-list-mode))
    (with-temp-buffer
      (funcall mode)
      (should (eq (command-remapping 'js-json-mode)
                  'gitlab-export-json))))
  (dolist (map (list gitlab-detail-mode-map gitlab-list-mode-map))
    (dolist (mode '(js-json-mode json-ts-mode))
      (should (eq 'gitlab-export-json
                  (lookup-key map (vector 'remap mode)))))))

(ert-deftest gitlab-mode-list-expands-a-row ()
  "A list shows the child rows of an expanded row below their parent.
The key path of the printed line names the child row, so a refresh
keeps point on that child."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 12 t) ("Title" 20 t)])
     (list-mode-init)
     (let ((row (gitlab-mode-test-row
                 "10" "ten"
                 (list (gitlab-mode-test-row "10.1" "child")))))
       (list-mode-set-rows
        (list row (gitlab-mode-test-row "20" "twenty")))
       (should (equal '("10" "20") (gitlab-mode-test--visible-keys)))
       (list-mode-goto-key-path '("10"))
       (list-mode-toggle-row)
       (should (equal '("10" "10.1" "20")
                      (gitlab-mode-test--visible-keys)))
       (should (equal '(0 1 0) (gitlab-mode-test--visible-depths)))
       (should (string-match-p "child" (buffer-string)))
       (goto-char (point-min))
       (forward-line 1)
       (should (equal '("10" "10.1") (list-mode-key-path-at-point)))
       (should (equal '(row "10" "10.1") (gitlab--line-identity)))
       ;; TAB on a leaf row signals, because it holds no child rows.
       (should-error (list-mode-toggle-row) :type 'user-error)
       (should (list-row-expanded row))))))


(ert-deftest gitlab-mode-list-order-keeps-children ()
  "The sort keeps the child rows of an expanded row behind their parent.
The library sorts each sibling list on its own, so a descending
order swaps the parents and never a child with its parent."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t)])
     (list-mode-init)
     (let ((ten (gitlab-mode-test-row
                 "10" "ten"
                 (list (gitlab-mode-test-row "10.1" "child"))))
           (twenty (gitlab-mode-test-row
                    "20" "twenty"
                    (list (gitlab-mode-test-row "20.1" "child")))))
       (setf (list-row-expanded ten) t)
       (setf (list-row-expanded twenty) t)
       (list-mode-set-rows (list twenty ten))
       (list-mode-set-sort "ID" nil)
       (should (equal '("10" "10.1" "20" "20.1")
                      (gitlab-mode-test--visible-keys)))
       (list-mode-set-sort "ID" t)
       (should (equal '("20" "20.1" "10" "10.1")
                      (gitlab-mode-test--visible-keys)))))))


(ert-deftest gitlab-mode-list-sort-command ()
  "S sets the sort key, flips it and restores the collection order."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 8 t) ("Title" 20 t)])
     (list-mode-init)
     (list-mode-set-rows (gitlab-mode-test-rows '(("2" . "two")
                                                  ("1" . "one"))))
     (goto-char (point-min))
     (list-mode-sort 0)
     (should (equal '("ID" . nil) (list-mode-sort-key)))
     (should (equal '("1" "2") (gitlab-mode-test--visible-keys)))
     (list-mode-sort 0)
     (should (equal '("ID" . t) (list-mode-sort-key)))
     (should (equal '("2" "1") (gitlab-mode-test--visible-keys)))
     (list-mode-sort -1)
     (should-not (list-mode-sort-key))
     (should (equal '("2" "1") (gitlab-mode-test--visible-keys))))))


(ert-deftest gitlab-mode-browse-url ()
  "A GitLab web URL opens the object of its own project."
  (let (calls)
    (cl-letf (((symbol-function 'gitlab-display-merge-request)
               (lambda (id &optional repository)
                 (push (list 'merge-request id repository) calls)))
              ((symbol-function 'gitlab-display-work-item)
               (lambda (id &optional repository)
                 (push (list 'work-item id repository) calls)))
              ((symbol-function 'gitlab-display-pipeline)
               (lambda (id &optional repository)
                 (push (list 'pipeline id repository) calls)))
              ((symbol-function 'gitlab-display-job-log)
               (lambda (id &optional name pipeline-id repository)
                 (push (list 'job id name pipeline-id repository) calls))))
      (should (gitlab-browse-url
               "https://gitlab.com/group/project/-/merge_requests/12/diffs"))
      (should (gitlab-browse-url
               "https://gitlab.example.com/a/b/-/pipelines/1001?ref=main"))
      (should (gitlab-browse-url
               "https://gitlab.example.com/a/b/-/jobs/5001#L10"))
      (should (gitlab-browse-url
               "https://gitlab.example.com/a/b/-/work_items/7"))
      (should (gitlab-browse-url
               "https://gitlab.example.com/a/b/-/issues/8"))
      (should-not (gitlab-browse-url "https://gitlab.com/group/project")))
    (should (equal '((merge-request "12" "group/project")
                     (pipeline "1001" "a/b@gitlab.example.com")
                     (job "5001" nil nil "a/b@gitlab.example.com")
                     (work-item "7" "a/b@gitlab.example.com")
                     (work-item "8" "a/b@gitlab.example.com"))
                   (nreverse calls)))))

(ert-deftest gitlab-mode-open-web-builds-from-context ()
  "The fallback names the context when the buffer holds no repository."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-detail-mode)
     (setq-local gitlab--kind 'merge-request)
     (setq-local gitlab--id "12")
     (setq-local gitlab--context "group/project")
     (setq-local gitlab-repository nil)
     (cl-letf (((symbol-function 'browse-url)
                (lambda (url &rest _arguments) url)))
       (should (equal (gitlab-open-web)
                      (concat "https://gitlab.com/group/project"
                              "/-/merge_requests/12")))))))

(ert-deftest gitlab-mode-browse-url-handler-option ()
  "The option adds and removes the `browse-url' entry."
  (let ((browse-url-default-handlers (copy-sequence
                                      browse-url-default-handlers)))
    (customize-set-variable 'gitlab-browse-url-handler nil)
    (should-not (assoc gitlab--browse-url-regexp browse-url-default-handlers))
    (customize-set-variable 'gitlab-browse-url-handler t)
    (should (eq #'gitlab-browse-url
                (cdr (assoc gitlab--browse-url-regexp
                            browse-url-default-handlers))))
    (customize-set-variable 'gitlab-browse-url-handler nil)))

(ert-deftest gitlab-mode-display-commands-take-repository ()
  "A display command passes its project to the display helper."
  (let (arguments)
    (cl-letf (((symbol-function 'gitlab--show-detail)
               (lambda (&rest value)
                 (prog1 (current-buffer) (setq arguments value)))))
      (gitlab-display-merge-request "!12" "group/project@host")
      (should (equal '("12" "group/project@host") (cddr arguments)))
      (gitlab-display-pipeline "1001" "group/project@host")
      (should (equal '("1001" "group/project@host") (cddr arguments))))
    (cl-letf (((symbol-function 'gitlab-pipeline--prepare-job-log)
               (lambda (&rest value)
                 (prog1 (current-buffer) (setq arguments value)))))
      (gitlab-display-job-log "5001" nil nil "group/project@host")
      (should (equal '("5001" nil nil "group/project@host") arguments)))))

(ert-deftest gitlab-mode-object-at-point ()
  "The object at point comes from the property, the buffer or the URL."
  (with-temp-buffer
    (insert "https://gitlab.example.com/a/b/-/pipelines/1001")
    (goto-char (point-min))
    (should (equal '(pipeline "1001" "a/b@gitlab.example.com" url)
                   (gitlab--object-at-point))))
  (with-temp-buffer
    (insert "no GitLab object here")
    (should-not (gitlab--object-at-point)))
  (with-temp-buffer
    (insert (propertize
             "web"
             'list-value
             (url-generic-parse-url
              "https://gitlab.example.com/a/b/-/merge_requests/12")))
    (goto-char (point-min))
    (should (equal '(merge-request "12" "a/b@gitlab.example.com" url)
                   (gitlab--object-at-point))))
  (with-temp-buffer
    (insert (propertize "!12" 'gitlab-merge-request-iid "12"))
    (setq-local gitlab--context "group/project")
    (goto-char (point-min))
    (should (equal '(merge-request "12" "group/project" property)
                   (gitlab--object-at-point)))
    (should-error (gitlab--object-at-point 'pipeline) :type 'user-error))
  (with-temp-buffer
    (gitlab-detail-mode)
    (setq-local gitlab--kind 'pipeline)
    (setq-local gitlab--id "7")
    (setq-local gitlab--context "group/project")
    (should (equal '(pipeline "7" "group/project" buffer)
                   (gitlab--object-at-point)))))

(ert-deftest gitlab-mode-kind-descriptors ()
  "The display descriptor drives kind dispatch and kind facts."
  (should (eq #'gitlab-merge-request-mode
              (gitlab--kind-mode 'merge-request)))
  (should (equal "mr" (gitlab--kind-property 'merge-request :prefix)))
  (should (eq 'job (gitlab--kind-by-prefix "job")))
  (should (eq 'pipeline (gitlab--kind-of-mode 'gitlab-pipeline-mode)))
  (should-not (gitlab--kind-property 'epic :prefix)))

(ert-deftest gitlab-mode-open-at-point-work-item-property ()
  "A work item text property opens the work item through its descriptor."
  (let (opened)
    (with-temp-buffer
      (insert (propertize "%21" 'gitlab-work-item-iid "group/project%21"))
      (goto-char (point-min))
      (cl-letf (((symbol-function 'gitlab-display-work-item)
                 (lambda (iid) (setq opened iid))))
        (gitlab-open-at-point))
      (should (equal "group/project%21" opened)))))

(ert-deftest gitlab-mode-copy-id-at-point ()
  "Copy-id reads the object at point."
  (let ((kill-ring nil))
    (with-temp-buffer
      (insert "See https://gitlab.com/group/project/-/merge_requests/12 now")
      (goto-char (point-min))
      (search-forward "merge_requests")
      (gitlab-copy-id)
      (should (equal "12" (car kill-ring))))
    (with-temp-buffer
      (insert "no object")
      (should-error (gitlab-copy-id) :type 'user-error))))

(ert-deftest gitlab-mode-object-at-point-group-row ()
  "A group row ID names its own project, not the group."
  (with-temp-buffer
    (insert (propertize "!12" 'gitlab-merge-request-iid
                        "other/project!12"))
    (setq-local gitlab--scope 'group)
    (setq-local gitlab--context "group")
    (goto-char (point-min))
    (should (equal '(merge-request "12" "other/project" property)
                   (gitlab--object-at-point)))))

(provide 'gitlab-mode-tests)

;;; gitlab-mode-test.el ends here
