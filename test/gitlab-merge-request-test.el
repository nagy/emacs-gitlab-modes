;;; gitlab-merge-request-test.el --- Tests of the merge request views -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;;; Commentary:

;; Offline tests of the merge request list and detail buffers.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gitlab-test-helper)
(require 'gitlab-merge-request)

(defun gitlab-merge-request-tests--wait-for (buffer text)
  "Wait until BUFFER contains TEXT."
  (gitlab-test-wait
   (lambda ()
     (and (buffer-live-p buffer)
          (with-current-buffer buffer
            (string-match-p (regexp-quote text) (buffer-string)))))))

(ert-deftest gitlab-merge-request-detail-list-buffers-directory ()
  "A detail buffer names its object in `list-buffers-directory'."
  (gitlab-test-with-environment
   (let* ((gitlab-repository "group/project")
          (buffer (gitlab--prepare-detail
                   (lambda (_id _context) "*GitLab list-buffers test*")
                   #'gitlab-merge-request-mode "12")))
     (unwind-protect
         (with-current-buffer buffer
           (should (equal "group/project!12" list-buffers-directory)))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(defun gitlab-merge-request-tests--cells (data &optional index)
  "Return the cells of DATA, of the row at INDEX when INDEX is non-nil.
The row list comes from `gitlab-merge-request--rows', so a test
reads the same rows that the table prints."
  (let ((rows (if index
                  (list (nth index (gitlab-merge-request--rows data)))
                (gitlab-merge-request--rows data))))
    (mapcar (lambda (row)
              (list-row-cells row gitlab-merge-request-list-format))
            rows)))

(defun gitlab-merge-request-tests--keys (data)
  "Return the row keys of DATA."
  (mapcar #'list-row-key (gitlab-merge-request--rows data)))

(ert-deftest gitlab-merge-request-list-rows ()
  "The list renders both merge requests."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR list test*")))
     (unwind-protect
         (with-current-buffer buffer
           (gitlab-merge-request-list-mode)
           (gitlab-list--refresh)
           (should (gitlab-test-wait
                    (lambda () (= 2 (length list-mode-rows)))))
           (should (= 2 (length list-mode-rows)))
           (should (string-match-p "!12" (buffer-string)))
           (should (string-match-p "Add the export dialog" (buffer-string)))
           (should (string-match-p "closed" (buffer-string))))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-list-id-column-left-aligns ()
  "The IID column sorts numerically without right alignment."
  (dolist (format (list gitlab-merge-request-list-format
                        gitlab-merge-request-group-list-format))
    (let ((column (seq-find (lambda (column) (equal (car column) "IID"))
                            format)))
      (should (eq 'gitlab-list--number-sort (nth 2 column)))
      (should-not (plist-get (nthcdr 3 column) :right-align))
      (should-not (plist-get (nthcdr 3 column) :min-width)))))

(ert-deftest gitlab-merge-request-list-thing-at-point-url ()
  "The url thing at point is the web URL of the row."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR list url test*")))
     (unwind-protect
         (with-current-buffer buffer
           (gitlab-merge-request-list-mode)
           (gitlab-list--refresh)
           (should (gitlab-test-wait
                    (lambda () (= 2 (length list-mode-rows)))))
           (goto-char (point-min))
           (forward-line 1)
           (forward-char 3)
           (should (equal "https://gitlab.example/group/project/-/merge_requests/13"
                          (thing-at-point 'url)))
           (should (equal (gitlab-object-web-url
                           (gitlab-list--data-at-point))
                          (thing-at-point 'url))))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-approve-data ()
  "The approve entry point returns the text answer of glab."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project"))
     (should (string-match-p "Approved merge request !12"
                             (gitlab-merge-request-approve "12"))))))

(ert-deftest gitlab-merge-request-approve-command ()
  "The approve command sends the IID, reports and refreshes."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR approve test*"))
         (iid nil)
         (success nil)
         (refreshed nil)
         (messages nil))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (setq-local gitlab--context "group/project"))
           (cl-letf (((symbol-function 'gitlab-merge-request-approve-async)
                      (lambda (argument callback _error)
                        (setq iid argument
                              success callback))))
             (with-current-buffer buffer
               (call-interactively #'gitlab-approve-merge-request)))
           (should (equal "12" iid))
           (should (functionp success))
           (cl-letf (((symbol-function 'message)
                      (lambda (format-string &rest arguments)
                        (push (apply #'format format-string arguments)
                              messages)))
                     ((symbol-function 'gitlab--refresh-after-write)
                      (lambda (argument) (setq refreshed argument))))
             (funcall success "✓ Approved merge request !12"))
           (should (equal '("Approved group/project!12") messages))
           (should (eq buffer refreshed)))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-write-commands-need-a-target ()
  "The write commands need a merge request at point."
  (with-temp-buffer
    (should-error (gitlab-approve-merge-request) :type 'user-error)
    (should-error (gitlab-merge-merge-request) :type 'user-error)))

(ert-deftest gitlab-merge-request-approve-from-url ()
  "A web URL at point names the merge request, and the write confirms."
  (gitlab-test-with-environment
   (let ((prompt nil)
         (iid nil)
         (repository nil))
     (with-temp-buffer
       (insert
        "https://gitlab.example.com/group/project/-/merge_requests/12")
       (goto-char (point-min))
       (cl-letf (((symbol-function 'yes-or-no-p)
                  (lambda (format-string &rest arguments)
                    (setq prompt (apply #'format format-string arguments))
                    t))
                 ((symbol-function 'gitlab-merge-request-approve-async)
                  (lambda (argument &rest _)
                    (setq iid argument
                          repository gitlab-repository))))
         (gitlab-approve-merge-request))
       (should (equal "12" iid))
       (should (equal "group/project@gitlab.example.com" repository))
       (should (equal "Approve group/project@gitlab.example.com!12? "
                      prompt))))))

(ert-deftest gitlab-merge-request-approve-detail-no-prompt ()
  "A merge request buffer needs no confirmation."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR approve prompt test*"))
         (iid nil))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (setq-local gitlab--context "group/project"))
           (cl-letf (((symbol-function 'yes-or-no-p)
                      (lambda (&rest _) (error "Asked for confirmation")))
                     ((symbol-function 'gitlab-merge-request-approve-async)
                      (lambda (argument &rest _) (setq iid argument))))
             (with-current-buffer buffer
               (gitlab-approve-merge-request)))
           (should (equal "12" iid)))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-approve-from-list-row ()
  "A list row names its merge request through the url at point."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR approve row test*"))
         (prompt nil)
         (iid nil)
         (repository nil))
     (unwind-protect
         (let ((gitlab-repository "group/project"))
           (with-current-buffer buffer
             (gitlab-merge-request-list-mode)
             (gitlab-list--refresh)
             (should (gitlab-test-wait
                      (lambda () (= 2 (length list-mode-rows)))))
             (goto-char (point-min))
             (should (search-forward "!13" nil t))
             (backward-char 1))
           (cl-letf (((symbol-function 'yes-or-no-p)
                      (lambda (format-string &rest arguments)
                        (setq prompt (apply #'format format-string arguments))
                        t))
                     ((symbol-function 'gitlab-merge-request-approve-async)
                      (lambda (argument &rest _)
                        (setq iid argument
                              repository gitlab-repository))))
             (with-current-buffer buffer
               (gitlab-approve-merge-request)))
           (should (equal "13" iid))
           (should (equal "group/project" repository))
           (should (equal "Approve group/project!13? " prompt)))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-target-data-at-row ()
  "The commit range reads the data of the row at point."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR row data test*")))
     (unwind-protect
         (with-current-buffer buffer
           (gitlab-merge-request-list-mode)
           (gitlab-list--refresh)
           (should (gitlab-test-wait
                    (lambda () (= 2 (length list-mode-rows)))))
           (goto-char (point-min))
           (forward-line 1)
           (should (equal "13" (gitlab-merge-request-iid
                                 (gitlab-merge-request--target-data
                                  "13" nil))))
           (should-not (gitlab-merge-request--target-data "99" nil)))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-merge-data ()
  "The merge entry point returns the text answer of glab."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project"))
     (should (string-match-p "Merged merge request !12"
                             (gitlab-merge-request-merge "12"))))))

(ert-deftest gitlab-merge-request-merge-command ()
  "The merge command asks, sends the IID, reports and refreshes."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR merge test*"))
         (iid nil)
         (success nil)
         (prompt nil)
         (refreshed nil)
         (messages nil))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (setq-local gitlab--context "group/project"))
           (cl-letf (((symbol-function 'yes-or-no-p)
                      (lambda (format-string &rest arguments)
                        (setq prompt (apply #'format format-string arguments))
                        t))
                     ((symbol-function 'gitlab-merge-request-merge-async)
                      (lambda (argument callback _error)
                        (setq iid argument
                              success callback))))
             (with-current-buffer buffer
               (call-interactively #'gitlab-merge-merge-request)))
           (should (equal "Merge group/project!12? " prompt))
           (should (equal "12" iid))
           (should (functionp success))
           (cl-letf (((symbol-function 'message)
                      (lambda (format-string &rest arguments)
                        (push (apply #'format format-string arguments)
                              messages)))
                     ((symbol-function 'gitlab--refresh-after-write)
                      (lambda (argument) (setq refreshed argument))))
             (funcall success "✓ Merged merge request !12"))
           (should (equal '("Merged group/project!12") messages))
           (should (eq buffer refreshed)))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-merge-declined ()
  "A declined confirmation sends no merge request."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR merge decline test*"))
         (called nil))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (setq-local gitlab--context "group/project"))
           (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) nil))
                     ((symbol-function 'gitlab-merge-request-merge-async)
                      (lambda (&rest _) (setq called t))))
             (with-current-buffer buffer
               (call-interactively #'gitlab-merge-merge-request)))
           (should-not called))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-detail-render ()
  "The detail buffer shows fields and nested objects."
  (gitlab-test-with-environment
   (let ((gitlab-show-author-username t)
         (buffer (generate-new-buffer "*GitLab MR detail test*")))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (gitlab--refresh))
           (should (gitlab-merge-request-tests--wait-for
                    buffer "Add the export dialog"))
           (with-current-buffer buffer
             (should (string-match-p "Alice (@alice)"
                                     (buffer-string)))
             (should (string-match-p "Milestone One (!16)" (buffer-string)))
             (should (string-match-p "#1001 success" (buffer-string)))
             (should (string-match-p "Fix for #1" (buffer-string)))))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-notes-command ()
  "The notes command adds the notes below the fields."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR notes test*")))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (gitlab--refresh))
           (should (gitlab-merge-request-tests--wait-for
                    buffer "Add the export dialog"))
           (with-current-buffer buffer
             (gitlab-merge-request-show-notes))
           (should (gitlab-merge-request-tests--wait-for
                    buffer "Looks good to me."))
           (with-current-buffer buffer
             (should (string-match-p "Changed the target branch."
                                     (buffer-string)))
             (should (string-match-p "(system)" (buffer-string)))))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-notes-keep-point ()
  "A re-render keeps point inside the notes and not at the end."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR notes point test*")))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (gitlab--refresh))
           (should (gitlab-merge-request-tests--wait-for
                    buffer "Add the export dialog"))
           (with-current-buffer buffer
             (gitlab-merge-request-show-notes))
           (should (gitlab-merge-request-tests--wait-for
                    buffer "Looks good to me."))
           (with-current-buffer buffer
             (goto-char (point-min))
             (should (search-forward "Looks good to me." nil t))
             (gitlab--force-render)
             (should (equal "Looks good to me." (gitlab--line-text)))))
       (kill-buffer buffer)))))

(ert-deftest gitlab-merge-request-open-list-all-overrides-state ()
  "The all prefix replaces a configured state filter."
  (let (setup)
    (cl-letf (((symbol-function 'gitlab-list--show)
               (lambda (_buffer _mode function &rest _arguments)
                 (setq setup function))))
      (let ((gitlab-merge-request-list-arguments
             '("state=closed" "labels=bug")))
        (gitlab-merge-request--open-list '(:all t))))
    (with-temp-buffer
      (funcall setup)
      (should (equal '("state=all" "labels=bug")
                     gitlab-list--arguments)))))

(ert-deftest gitlab-merge-request-list-cells ()
  "A list row carries the IID, state and branch columns."
  (let* ((gitlab-show-author-username t)
         (data '(((iid . 7)
                  (title . "Seven")
                  (state . "opened")
                  (author (name . "Alice") (username . "alice"))
                  (source_branch . "feature")
                  (target_branch . "main")
                  (labels . ("UX"))
                  (updated_at . "2026-10-31T20:57:30.763Z"))))
         (row (car (gitlab-merge-request-tests--cells data))))
    (should (equal "7" (car (gitlab-merge-request-tests--keys data))))
    (should (equal "!7" (aref row 0)))
    (should (equal "Seven" (aref row 1)))
    (should (equal "Alice (@alice)" (substring-no-properties (aref row 3))))
    (should (eq 'gitlab-author (get-text-property 0 'face (aref row 3))))
    (should (eq 'gitlab-id (get-text-property 7 'face (aref row 3))))
    (should (equal "feature -> main" (substring-no-properties (aref row 4))))
    (should (eq 'gitlab-branch (get-text-property 0 'face (aref row 4))))
    (should (eq 'gitlab-branch (get-text-property 11 'face (aref row 4))))
    (should (equal "UX" (substring-no-properties (aref row 5))))
    (should (eq 'gitlab-label (get-text-property 0 'face (aref row 5))))
    (should (equal "2026-10-31 20:57:30" (aref row 6)))
    (should (eq 'gitlab-date (get-text-property 0 'face (aref row 6))))
    (let ((gitlab-show-author-username nil))
      (should (equal "Alice"
                     (substring-no-properties
                      (aref (car (gitlab-merge-request-tests--cells data))
                            3)))))))

(ert-deftest gitlab-merge-request-list-cells-conflict-state ()
  "A conflicted merge request marks its State cell."
  (let* ((data '(((iid . 7) (title . "Seven") (state . "opened")
                  (has_conflicts . nil) (merge_status . "can_be_merged"))
                 ((iid . 8) (title . "Eight") (state . "opened")
                  (has_conflicts . t) (merge_status . "cannot_be_merged"))
                 ((iid . 9) (title . "Nine") (state . "opened")
                  (has_conflicts . :false)
                  (merge_status . "cannot_be_merged_recheck"))
                 ((iid . 10) (title . "Ten") (state . "closed")
                  (has_conflicts . :false))))
         (states (mapcar (lambda (cells) (aref cells 2))
                         (gitlab-merge-request-tests--cells data))))
    (should (equal '("opened"
                     "opened \u26a0"
                     "opened \u26a0"
                     "closed")
                   (mapcar #'substring-no-properties states)))
    (should (eq 'gitlab-status-opened (get-text-property 0 'face (nth 1 states))))
    (should (eq 'gitlab-conflict (get-text-property 7 'face (nth 1 states))))
    (should (eq 'gitlab-status-closed (get-text-property 0 'face (nth 3 states))))
    (should-not (get-text-property 6 'face (nth 3 states)))))

(ert-deftest gitlab-merge-request-list-cells-behind-state ()
  "A merge request behind its target marks its State cell."
  (let* ((gitlab-merge-request-show-behind nil)
         (data '(((iid . 7) (title . "Seven") (state . "opened")
                  (sha . "aaa"))
                 ((iid . 8) (title . "Eight") (state . "opened")
                  (sha . "bbb") (has_conflicts . t))
                 ((iid . 9) (title . "Nine") (state . "closed")
                  (sha . "ccc")))))
    (let ((gitlab-merge-request--behind (make-hash-table :test #'equal)))
      (puthash '("7" . "aaa") t gitlab-merge-request--behind)
      (puthash '("8" . "bbb") t gitlab-merge-request--behind)
      (let ((states (mapcar (lambda (cells) (aref cells 2))
                            (gitlab-merge-request-tests--cells data))))
        (should (equal '("opened \u2193" "opened \u26a0 \u2193" "closed")
                       (mapcar #'substring-no-properties states)))
        (should (eq 'gitlab-status-opened
                    (get-text-property 0 'face (nth 0 states))))
        (should (eq 'gitlab-behind (get-text-property 7 'face (nth 0 states))))
        (should (eq 'gitlab-conflict (get-text-property 7 'face (nth 1 states))))
        (should (eq 'gitlab-behind (get-text-property 9 'face (nth 1 states))))))))

(ert-deftest gitlab-merge-request-check-behind-keeps-a-nil-answer ()
  "A row that the cache holds with a nil answer is not asked again.
The nil value answers that the row is not behind, and the cache key
holds the head commit, so an unchanged row reads no Git ref twice.
`gethash` cannot tell that answer apart from a missing key."
  (let ((gitlab-merge-request-show-behind t)
        (asked 0)
        (gitlab-merge-request--behind (make-hash-table :test #'equal))
        (data '(((iid . 7) (title . "Seven") (state . "opened")
                 (sha . "aaa")))))
    (puthash '("7" . "aaa") nil gitlab-merge-request--behind)
    (with-temp-buffer
      (cl-letf (((symbol-function 'gitlab--local-checkout-p) #'always)
                ((symbol-function 'gitlab-git-merge-requests-behind)
                 (lambda (_rows)
                   (setq asked (1+ asked))
                   (make-hash-table))))
        (gitlab-merge-request--check-behind data))
      (should (= 0 asked)))))

(ert-deftest gitlab-merge-request-check-behind-asks-for-an-unknown-row ()
  "A row that the cache does not hold yet is asked for."
  (let ((gitlab-merge-request-show-behind t)
        (asked nil)
        (gitlab-merge-request--behind (make-hash-table :test #'equal))
        (data '(((iid . 8) (title . "Eight") (state . "opened")
                 (sha . "bbb")))))
    (with-temp-buffer
      (cl-letf (((symbol-function 'gitlab--local-checkout-p) #'always)
                ((symbol-function 'gitlab-git-merge-requests-behind)
                 (lambda (rows)
                   (setq asked rows)
                   (make-hash-table))))
        (gitlab-merge-request--check-behind data))
      (should (equal (mapcar #'gitlab-object-raw asked) data)))))

(ert-deftest gitlab-merge-request-list-cells-draft-title ()
  "A draft merge request prints its title with the draft face."
  (let* ((data '(((iid . 7) (title . "Seven") (draft . nil))
                 ((iid . 8) (title . "Draft: Eight") (draft . t))
                 ((iid . 9) (title . "Nine") (draft . :false))))
         (cells (gitlab-merge-request-tests--cells data))
         (draft (aref (nth 1 cells) 1))
         (open (aref (nth 0 cells) 1))
         (false (aref (nth 2 cells) 1)))
    (should (equal "Draft: Eight" draft))
    (should (eq 'gitlab-draft (get-text-property 0 'face draft)))
    (should-not (get-text-property 0 'face open))
    (should-not (get-text-property 0 'face false))))

(ert-deftest gitlab-merge-request-commit-rows-faces ()
  "A commit row marks its SHA, its author and its date."
  (gitlab-test-with-environment
   (with-temp-buffer
     (setq-local gitlab--id "12")
     (cl-letf (((symbol-function 'gitlab-git-merge-request-commits)
                (lambda (&rest _)
                  (list :commits
                        (list '((sha . "abc123def")
                                (short . "abc123d")
                                (subject . "Fix")
                                (author . "Bob")
                                (date . "2026-10-31T20:57:30Z")))
                        :total 1))))
       (gitlab-test-with-root 'merge-request
         (gitlab-merge-request-insert-commits)))
     (goto-char (point-min))
     (re-search-forward "abc123d")
     (should (eq 'gitlab-hash (get-text-property (match-beginning 0) 'face)))
     (should (equal "abc123def"
                    (get-text-property (match-beginning 0)
                                       'gitlab-commit-sha)))
     (re-search-forward "Bob")
     (should (eq 'gitlab-author (get-text-property (match-beginning 0) 'face)))
     (should (string-match-p "2026-10-31 20:57:30" (buffer-string))))))

(ert-deftest gitlab-merge-request-commit-mouse-face-covers-one-row ()
  "Every mouse face run of the commit list names one commit.
Emacs lights each contiguous character that carries the same
`mouse-face' value, so a run that covers a whole row joins the
runs of the neighbour rows into one block."
  (gitlab-test-with-environment
   (with-temp-buffer
     (setq-local gitlab--id "12")
     (cl-letf (((symbol-function 'gitlab-git-merge-request-commits)
                (lambda (&rest _)
                  (list :commits
                        (list '((sha . "abc123def")
                                (short . "abc123d")
                                (subject . "Fix")
                                (author . "Bob")
                                (date . "2026-10-31T20:57:30Z"))
                              '((sha . "def456abc")
                                (short . "def456a")
                                (subject . "Add")
                                (author . "Ann")
                                (date . "2026-10-31T21:57:30Z")))
                        :total 2))))
       (gitlab-test-with-root 'merge-request
         (gitlab-merge-request-insert-commits)))
     (let ((position (point-min))
           runs)
       (while (< position (point-max))
         (let ((end (or (next-single-property-change position 'mouse-face)
                        (point-max))))
           (when (get-text-property position 'mouse-face)
             (push (cons position end) runs))
           (setq position end)))
       (setq runs (cl-remove-if-not
                   (lambda (run)
                     (get-text-property (car run) 'gitlab-commit-sha))
                   (nreverse runs)))
       (should (= 2 (length runs)))
       (dolist (run runs)
         (let ((sha (get-text-property (car run) 'gitlab-commit-sha))
               (position (car run)))
           (while (< position (cdr run))
             (should (equal sha (get-text-property position
                                                   'gitlab-commit-sha)))
             (setq position (1+ position)))))))))

(ert-deftest gitlab-merge-request-commits-section ()
  "The commit list is a group section with one child per commit."
  (gitlab-test-with-environment
   (with-temp-buffer
     (setq-local gitlab--id "12")
     (cl-letf (((symbol-function 'gitlab-git-merge-request-commits)
                (lambda (&rest _)
                  (list :commits
                        (list '((sha . "abc123def") (short . "abc123d")
                                (subject . "Fix") (author . "Bob")
                                (date . "2026-10-31T20:57:30Z")))
                        :total 1))))
       (gitlab-test-with-root 'merge-request
         (gitlab-merge-request-insert-commits)))
     (let ((group (seq-find (lambda (section)
                              (and (eq 'gitlab-group (oref section type))
                                   (equal "Commits" (oref section value))))
                            (oref magit-root-section children))))
       (should group)
       (should (equal '("abc123def")
                      (gitlab-test-section-children group)))
       (should (string-match-p "Commits (1)"
                               (buffer-substring-no-properties
                                (oref group start) (oref group content))))))))

(ert-deftest gitlab-merge-request-notes-section ()
  "The notes are a group section with one child per note."
  (gitlab-test-with-environment
   (with-temp-buffer
     (setq-local gitlab-merge-request--notes
                 (list '((id . 31)
                         (author (name . "Alice") (username . "alice"))
                         (created_at . "2026-10-31T20:57:30Z")
                         (body . "Looks good"))))
     (setq-local gitlab-merge-request--notes-loaded t)
     (gitlab-test-with-root 'merge-request
       (gitlab-merge-request-insert-notes))
     (let ((group (seq-find (lambda (section)
                              (and (eq 'gitlab-group (oref section type))
                                   (equal "Notes" (oref section value))))
                            (oref magit-root-section children))))
       (should group)
       (should (equal '("31") (gitlab-test-section-children group)))
       (should (string-match-p "Looks good" (buffer-string)))))))

(ert-deftest gitlab-merge-request-notes-author-face ()
  "The notes header marks the author and the account name."
  (gitlab-test-with-environment
   (let ((gitlab-show-author-username t))
     (with-temp-buffer
       (setq-local gitlab-merge-request--notes
                   (list '((author (name . "Alice") (username . "alice"))
                           (created_at . "2026-10-31T20:57:30.763Z")
                           (body . "Fine."))))
       (setq-local gitlab-merge-request--notes-loaded t)
       (gitlab-test-with-root 'merge-request
         (gitlab-merge-request-insert-notes))
       (goto-char (point-min))
       (re-search-forward "Alice")
       (should (eq 'gitlab-author (get-text-property (match-beginning 0) 'face)))
       (re-search-forward "@alice")
       (should (eq 'gitlab-id (get-text-property (match-beginning 0) 'face)))
       (should (string-match-p "Fine." (buffer-string)))))))

(ert-deftest gitlab-merge-request-detail-parent ()
  "A merge request detail buffer opens the merge request list.
The list belongs to the project of the merge request, so a merge
request of another project opens the list of that project."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab MR parent test*")))
     (unwind-protect
         (let ((gitlab-repository "group/project"))
           (with-current-buffer buffer
             (gitlab-merge-request-mode)
             (setq-local gitlab--id "12")
             (gitlab-go-to-parent)
             (should (derived-mode-p 'gitlab-merge-request-list-mode))
             (should (equal "group/project"
                            (buffer-local-value
                             'gitlab--context (current-buffer))))))
       (kill-buffer buffer)
       (when-let* ((list (get-buffer
                          (gitlab--contextual-name
                           gitlab-merge-request-list-buffer-name
                           "group/project"))))
         (kill-buffer list))))))

(defun gitlab-merge-request-tests--detail-buffer (iid)
  "Return a merge request detail buffer for IID without a fetch."
  (let ((buffer (generate-new-buffer "*GitLab MR sibling test*")))
    (with-current-buffer buffer
      (gitlab-merge-request-mode)
      (gitlab--use-project-directory)
      (setq-local gitlab--id iid)
      (setq-local gitlab--identity
                  (list #'gitlab-merge-request-mode iid gitlab--context)))
    buffer))

(defun gitlab-merge-request-tests--list-buffer ()
  "Return a rendered merge request list buffer."
  (let ((buffer (generate-new-buffer "*GitLab MR list sibling test*")))
    (with-current-buffer buffer
      (gitlab-merge-request-list-mode)
      (gitlab--use-project-directory)
      (setq-local gitlab--identity
                  (list #'gitlab-merge-request-list-mode nil gitlab--context))
      (gitlab-list--refresh))
    (gitlab-test-wait
     (lambda () (with-current-buffer buffer
                  (not (null list-mode-rows)))))
    buffer))

(ert-deftest gitlab-merge-request-detail-sibling ()
  "A sibling walk of a merge request opens the neighbour row of its list."
  (gitlab-test-with-environment
   (dolist (case '((gitlab-next-sibling "12" "13")
                   (gitlab-previous-sibling "13" "12")))
     (let ((list (gitlab-merge-request-tests--list-buffer))
           (detail (gitlab-merge-request-tests--detail-buffer (nth 1 case)))
           opened)
       (unwind-protect
           (with-current-buffer detail
             (cl-letf (((symbol-function 'gitlab-display-merge-request)
                        (lambda (iid) (setq opened iid))))
               (call-interactively (car case)))
             (should (equal (nth 2 case) opened)))
         (kill-buffer detail)
         (kill-buffer list))))))

(ert-deftest gitlab-merge-request-detail-sibling-needs-list ()
  "A merge request detail without its list signals a `user-error'."
  (gitlab-test-with-environment
   (let ((detail (gitlab-merge-request-tests--detail-buffer "12")))
     (unwind-protect
         (with-current-buffer detail
           (should-error (gitlab-next-sibling) :type 'user-error))
       (kill-buffer detail)))))

(ert-deftest gitlab-merge-request-group-rows ()
  "A group row keeps its project in the row ID and the leftmost cell."
  (gitlab-test-with-environment
   (let ((data
          '(((iid . 12) (title . "Fix") (state . "opened")
             (author (name . "Alice") (username . "alice"))
             (source_branch . "feature") (target_branch . "main")
             (labels) (updated_at . "2026-10-31T20:57:30Z")
             (web_url . "https://gitlab.example.com/group/project/-/merge_requests/12"))
            ((iid . 12) (title . "Other") (state . "opened")
             (author (name . "Bob") (username . "bob"))
             (source_branch . "fix") (target_branch . "main")
             (labels) (updated_at . "2026-10-31T20:57:30Z")
             (web_url . "https://gitlab.example.com/other/project/-/merge_requests/12")))))
     (with-temp-buffer
       (setq-local gitlab--scope 'group)
       (setq-local gitlab--context "group")
       (let* ((cells (gitlab-merge-request-tests--cells data))
              (first (nth 0 cells))
              (second (nth 1 cells)))
         (should (equal '("group/project@gitlab.example.com!12"
                          "other/project@gitlab.example.com!12")
                        (gitlab-merge-request-tests--keys data)))
         (should (equal "group/project@gitlab.example.com" (aref first 0)))
         (should (equal "other/project@gitlab.example.com" (aref second 0)))
         (should (equal "!12" (aref first 1)))
         (should (equal "group/project@gitlab.example.com!12"
                        (get-text-property 0 'gitlab-merge-request-iid
                                           (aref first 1))))
         (should (= 8 (length first))))))))

(ert-deftest gitlab-merge-request-group-rows-project-list ()
  "A project row keeps the bare IID and no project cell."
  (gitlab-test-with-environment
   (let ((data '(((iid . 12) (title . "Fix") (state . "opened")
                  (author (name . "Alice") (username . "alice"))
                  (source_branch . "feature") (target_branch . "main")
                  (labels) (updated_at . "2026-10-31T20:57:30Z")))))
     (with-temp-buffer
       (setq-local gitlab--scope nil)
       (let ((row (car (gitlab-merge-request-tests--cells data))))
         (should (equal "12" (car (gitlab-merge-request-tests--keys data))))
         (should (equal "!12" (aref row 0)))
         (should (= 7 (length row))))))))

(ert-deftest gitlab-merge-request-group-web-url ()
  "A group row reads its own project from the `web_url' field."
  (should (equal "group/project@gitlab.example.com"
                 (gitlab-merge-request--row-context
                  '((web_url . "https://gitlab.example.com/group/project/-/merge_requests/12")))))
  (should-not (gitlab-merge-request--row-context '((iid . 12)))))

(ert-deftest gitlab-merge-request-command-modes ()
  "The merge request commands name their mode, the display commands do not."
  (should (equal '(gitlab-merge-request-mode)
                 (command-modes #'gitlab-merge-request-show-notes)))
  (should-not (command-modes #'gitlab-merge-request-show-changes))
  (should-not (command-modes #'gitlab-merge-request-show-log))
  (should-not (command-modes #'gitlab-approve-merge-request))
  (should-not (command-modes #'gitlab-merge-merge-request))
  (should-not (command-modes #'gitlab-list-merge-requests))
  (should-not (command-modes #'gitlab-display-merge-request)))




(ert-deftest gitlab-merge-request-region-rows ()
  "The region answers its commit rows and skips the rows that hold none."
  (let ((commit (gitlab-commit-row-create :key '("7" . "aaa") :id "aaa")))
    (cl-letf (((symbol-function 'list-mode-region-rows)
               (lambda ()
                 (list (gitlab-list-note-row-create
                        :key '(note . "7") :id "7" :text "note")
                       commit
                       (list-row-create :key "8")))))
      (should (equal (list commit)
                     (gitlab-merge-request--region-rows))))))








(ert-deftest gitlab-merge-request-region-rows-without-region ()
  "The region holds no commit row without an active region."
  (with-temp-buffer
    (gitlab-merge-request-list-mode)
    (should-not (gitlab-merge-request--region-rows))))

(ert-deftest gitlab-merge-request-region-open ()
  "The region opens the diff of its selected commits.
The parent row comes from the table that prints it, so the range
reads the same base that the reader sees."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-merge-request-list-mode)
     (let* ((parent (gitlab-merge-request-row-create
                     :key "7" :id "7" :kind 'merge-request
                     :expandable t :data '((iid . 7))))
            (commits (list (gitlab-commit-row-create
                            :key '("7" . "aaa") :id "aaa")
                           (gitlab-commit-row-create
                            :key '("7" . "bbb") :id "bbb"))))
       (setf (list-row-expanded parent) t)
       (list-mode-set-rows (list parent))
       (list-mode-set-children parent commits)
       (set-mark (point-min))
       (goto-char (point-max))
       (activate-mark)
       (let (captured)
         (cl-letf (((symbol-function 'gitlab-merge-request--checkout-p)
                    (lambda (_context) t))
                   ((symbol-function 'gitlab-git-show-changes)
                    (lambda (iid data commits)
                      (setq captured (list iid data commits)))))
           (should (gitlab-merge-request--open-region))
           (should (equal '("7" ((iid . 7)) ("aaa" "bbb"))
                          captured))))))))


(ert-deftest gitlab-merge-request-region-open-two-requests ()
  "A region over the commits of two merge requests signals a user error."
  (let ((one (gitlab-commit-row-create :key '("7" . "aaa") :id "aaa"))
        (two (gitlab-commit-row-create :key '("8" . "bbb") :id "bbb")))
    (cl-letf (((symbol-function 'gitlab-merge-request--region-rows)
               (lambda () (list one two))))
      (should-error (gitlab-merge-request--open-region) :type 'user-error))))


(ert-deftest gitlab-merge-request-region-open-without-commit ()
  "A region without a commit row leaves the row at point to RET."
  (cl-letf (((symbol-function 'gitlab-merge-request--region-rows)
             (lambda () nil)))
    (should-not (gitlab-merge-request--open-region))))


(ert-deftest gitlab-merge-request-list-region-hook ()
  "The merge request list names the region function of the base mode."
  (with-temp-buffer
    (gitlab-merge-request-list-mode)
    (should (eq gitlab-list--region-open-function
                #'gitlab-merge-request--open-region))))

(ert-deftest gitlab-merge-request-commit-cache-capped ()
  "The commit cache starts over when it grows past its bound."
  (with-temp-buffer
    (gitlab-merge-request-list-mode)
    (let ((table (gitlab-merge-request--commit-table))
          (row (gitlab-merge-request-row-create
                :key "7" :id "7" :data '((iid . 7) (sha . "abc")))))
      (dotimes (index 2049)
        (puthash (cons "7" (number-to-string index)) nil table))
      (cl-letf (((symbol-function
                  'gitlab-merge-request--commit-answer-compute)
                 (lambda (_row) (list :kind 'none))))
        (gitlab-merge-request--commit-answer row))
      (should (= 1 (hash-table-count
                    gitlab-merge-request--commits))))))



(defun gitlab-merge-request-tests--detail-map-text (value)
  "Return VALUE as the text of a detail map line."
  (list-value--text-string value))

(ert-deftest gitlab-merge-request-detail-map ()
  "The detail map of the merge request fixture keeps labels and values."
  (gitlab-test-with-environment
   (let* ((request (gitlab-merge-request-show "12"))
          (raw (gitlab-object-raw request))
          (map (gitlab-detail-map request)))
     (should (equal (mapcar (lambda (key) (gitlab--field-label key))
                            (mapcar #'car raw))
                    (mapcar #'car map)))
     (should-not (cl-some (lambda (label) (string-suffix-p ":" label))
                          (mapcar #'car map)))
     (should (equal "UX" (cdr (assoc "Labels" map))))
     (should (eq 'gitlab-label
                 (get-text-property
                  0 'face (cdr (assoc "Labels" map)))))
     (should (equal "no" (cdr (assoc "Draft" map))))
     (should (equal "no" (cdr (assoc "Has Conflicts" map))))
     (should (eq 'gitlab-status-opened
                 (get-text-property 0 'face (cdr (assoc "State" map)))))
     (should (eq 'gitlab-branch
                 (get-text-property
                  0 'face (cdr (assoc "Source Branch" map)))))
     (should (eq 'gitlab-date
                 (get-text-property
                  0 'face (cdr (assoc "Updated At" map)))))
     (let ((web (cdr (assoc "Web Url" map))))
       (should (url-p web))
       (should (equal "https://gitlab.example/group/project/-/merge_requests/12"
                      (url-recreate-url web)))
       (let ((expected "https://gitlab.example/group/project/-/merge_requests/12"))
         (should (equal (if (fboundp 'buffer-url-pretty-print)
                            (buffer-url-pretty-print expected)
                          expected)
                        (substring-no-properties
                         (gitlab-merge-request-tests--detail-map-text web)))))
       (let (browsed)
         (cl-letf (((symbol-function 'browse-url)
                    (lambda (url &rest _arguments) (setq browsed url))))
           (list-value-visit web))
         (should (equal "https://gitlab.example/group/project/-/merge_requests/12"
                        browsed))))
     (let ((pipeline (cdr (assoc "Pipeline" map))))
       (should (gitlab-detail-link-p pipeline))
       (let ((text (gitlab-merge-request-tests--detail-map-text pipeline)))
         (should (equal "#1002 success" (substring-no-properties text)))
         (should (equal "1002"
                        (get-text-property 0 'gitlab-pipeline-id text))))
       (let (opened)
         (cl-letf (((symbol-function 'gitlab-display-pipeline)
                    (lambda (id &optional repository)
                      (setq opened (cons id repository)))))
           (list-value-visit pipeline))
         (should (equal (cons "1002" "group/project@gitlab.example")
                        opened))))
     (let ((milestone (cdr (assoc "Milestone" map))))
       (should (gitlab-detail-link-p milestone))
       (let ((text (gitlab-merge-request-tests--detail-map-text milestone)))
         (should (equal "Milestone One (!16)" (substring-no-properties text)))
         (should (equal "https://gitlab.example/groups/group/-/milestones/16"
                        (get-text-property 0 'gitlab-url text))))
       (let (browsed)
         (cl-letf (((symbol-function 'browse-url)
                    (lambda (url &rest _arguments) (setq browsed url))))
           (list-value-visit milestone))
         (should (equal "https://gitlab.example/groups/group/-/milestones/16"
                        browsed))))
     (let ((gitlab-show-author-username t))
       (let ((author (cdr (assoc "Author"
                                 (gitlab-detail-map request)))))
         (should (equal "Alice (@alice)" author))
         (should (eq 'gitlab-author (get-text-property 0 'face author)))
         (should (eq 'gitlab-id (get-text-property 7 'face author)))))
     (dolist (key (mapcar #'car raw))
       (let* ((value (cdr (assoc (gitlab--field-label key) map)))
              (expected (gitlab--format-field-value
                         key (gitlab-data-field key raw) raw))
              (text (gitlab-merge-request-tests--detail-map-text value)))
         (if (url-p value)
             (let ((plain (substring-no-properties expected)))
               (should (equal (if (fboundp 'buffer-url-pretty-print)
                                  (buffer-url-pretty-print plain)
                                plain)
                              (substring-no-properties text))))
           (unless (gitlab-detail-link-p value)
             (should (equal expected text)))))))))

(ert-deftest gitlab-merge-request-detail-map-string-users ()
  "A plain-string user renders as its name in the detail map."
  (let* ((request (gitlab-merge-request-from-json
                   '((iid . 7)
                     (author . "Alice")
                     (assignees . ("Bob" "Carol")))))
         (map (gitlab-detail-map request)))
    (let ((author (cdr (assoc "Author" map))))
      (should (equal "Alice" author))
      (should (eq 'gitlab-author (get-text-property 0 'face author))))
    (let ((assignees (cdr (assoc "Assignees" map))))
      (should (equal "Bob, Carol" assignees))
      (should (eq 'gitlab-author (get-text-property 0 'face assignees))))))

(provide 'gitlab-merge-request-tests)

;;; gitlab-merge-request-test.el ends here
