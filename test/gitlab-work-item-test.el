;;; gitlab-work-item-test.el --- Tests of the work item views -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;;; Commentary:

;; Offline tests of the work item list and detail buffers.  GitLab
;; renamed the issue object to work item, so the fixtures hold issue
;; JSON and the web URLs use /-/work_items/.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'bookmark)
(require 'gitlab-test-helper)
(require 'gitlab-work-item)

(defun gitlab-work-item-tests--wait-for (buffer text)
  "Wait until BUFFER contains TEXT."
  (gitlab-test-wait
   (lambda ()
     (and (buffer-live-p buffer)
          (with-current-buffer buffer
            (string-match-p (regexp-quote text) (buffer-string)))))))

(ert-deftest gitlab-work-item-open-list-all-overrides-state ()
  "The all prefix replaces a configured state filter."
  (let (setup)
    (cl-letf (((symbol-function 'gitlab-list--show)
               (lambda (_buffer _mode function &rest _arguments)
                 (setq setup function))))
      (let ((gitlab-work-item-list-arguments
             '("state=closed" "labels=bug")))
        (gitlab-work-item--open-list '(:all t))))
    (with-temp-buffer
      (funcall setup)
      (should (equal '("state=all" "labels=bug")
                     gitlab-list--arguments)))))

(ert-deftest gitlab-work-item-web-url ()
  "The web URL of a work item names the work_items path."
  (let ((gitlab-repository "group/project"))
    (should (equal "https://gitlab.example/group/project/-/work_items/21"
                   (gitlab-web-url 'work-item 21
                                   "group/project@gitlab.example")))))

(ert-deftest gitlab-work-item-data-entry-points ()
  "The data layer reads an issue as a work item."
  (gitlab-test-with-environment
   (let ((items (gitlab-work-item-list)))
     (should (= 2 (length items)))
     (should (gitlab-work-item-p (car items)))
     (should (equal "Add the setup guide"
                    (gitlab-work-item-title (car items)))))
   (let ((item (gitlab-work-item-show "21")))
     (should (gitlab-work-item-p item))
     (should (equal "21" (gitlab-work-item-iid item)))
     (should (equal "issue" (gitlab-work-item-issue-type item))))))

(ert-deftest gitlab-work-item-list-rows ()
  "The list renders every work item."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab work item list test*")))
     (unwind-protect
         (with-current-buffer buffer
           (gitlab-work-item-list-mode)
           (gitlab-list--refresh)
           (should (gitlab-test-wait
                    (lambda () (= 2 (length list-mode-rows)))))
           (should (= 2 (length list-mode-rows)))
           (should (string-match-p "%21" (buffer-string)))
           (should (string-match-p "Add the setup guide" (buffer-string)))
           (should (string-match-p "incident" (buffer-string)))
           (should (string-match-p "closed" (buffer-string)))
           (should (string-match-p "good first issue" (buffer-string))))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-work-item-list-id-column-left-aligns ()
  "The IID column sorts numerically without right alignment."
  (dolist (format (list gitlab-work-item-list-format
                        gitlab-work-item-group-list-format))
    (let ((column (seq-find (lambda (column) (equal (car column) "IID"))
                            format)))
      (should (eq 'gitlab-list--number-sort (nth 2 column)))
      (should-not (plist-get (nthcdr 3 column) :right-align))
      (should-not (plist-get (nthcdr 3 column) :min-width)))))

(ert-deftest gitlab-work-item-list-thing-at-point-url ()
  "The url thing at point is the web URL of the row."
  (gitlab-test-with-environment
   (let ((buffer (generate-new-buffer "*GitLab work item list url test*")))
     (unwind-protect
         (with-current-buffer buffer
           (gitlab-work-item-list-mode)
           (gitlab-list--refresh)
           (should (gitlab-test-wait
                    (lambda () (= 2 (length list-mode-rows)))))
           (goto-char (point-min))
           (while (and (not (string-match-p "Add the setup guide"
                                            (thing-at-point 'line)))
                       (not (eobp)))
             (forward-line 1))
           (should (equal "https://gitlab.example/group/project/-/work_items/21"
                          (thing-at-point 'url))))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-work-item-group-rows ()
  "A group row keeps its project in the row ID and the leftmost cell."
  (with-temp-buffer
    (setq-local gitlab--scope 'group)
    (setq-local gitlab--context "group")
    (let* ((gitlab-show-author-username t)
           (item '((iid . 12)
                   (title . "Group item")
                   (state . "opened")
                   (issue_type . "issue")
                   (author . ((username . "alice") (name . "Alice")))
                   (labels . ("docs"))
                   (updated_at . "2026-11-01T09:30:00.000Z")
                   (web_url . "https://gitlab.example.com/group/project/-/work_items/12")))
           (row (car (gitlab-work-item--rows (list item))))
           (cells (list-row-cells row gitlab-work-item-group-list-format)))
      (should (equal '("group/project@gitlab.example.com%12"
                       "group/project@gitlab.example.com"
                       "%12"
                       "issue"
                       "Group item"
                       "opened"
                       "Alice (@alice)"
                       "docs"
                       "2026-11-01 09:30:00")
                     (cons (gitlab-list-row-id row) (append cells nil))))
      (should (equal "group/project@gitlab.example.com%12"
                     (get-text-property 0 'gitlab-work-item-iid
                                        (aref cells 1))))
      (should (eq 'gitlab-label (get-text-property 0 'face (aref cells 6))))
      (should (= 8 (length cells))))))

(ert-deftest gitlab-work-item-detail-buffer ()
  "The detail buffer renders the fields of the work item."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project"))
     (let ((buffer (gitlab--prepare-detail
                    #'gitlab-work-item--buffer-name
                    #'gitlab-work-item-mode "21")))
       (unwind-protect
           (progn
             (should (gitlab-work-item-tests--wait-for
                      buffer "Add the setup guide"))
             (with-current-buffer buffer
               (should (derived-mode-p 'gitlab-work-item-mode))
               (should (derived-mode-p 'list-detail-mode))
               (should (equal "group/project%21" list-buffers-directory))
               (should (equal "*GitLab Work Item group/project%21*"
                              (buffer-name)))
               (should (string-match-p "%21 Add the setup guide"
                                       (buffer-string)))
               (should (string-match-p "Description:" (buffer-string)))
               (should (string-match-p "good first issue" (buffer-string)))
               (goto-char (point-min))
               (should (re-search-forward "work_items/21" nil t))
               (goto-char (match-beginning 0))
               (should (url-p (list-value-at-point)))
               (should (equal "https://gitlab.example/group/project/-/work_items/21"
                              (url-recreate-url (list-value-at-point))))
               (let (browsed)
                 (cl-letf (((symbol-function 'browse-url)
                            (lambda (url &rest _arguments)
                              (setq browsed url))))
                   (gitlab-open-at-point))
                 (should (equal "https://gitlab.example/group/project/-/work_items/21"
                                browsed)))))
         (with-current-buffer buffer
           (set-buffer-modified-p nil))
         (kill-buffer buffer))))))

(ert-deftest gitlab-work-item-detail-map-mode ()
  "The work item detail buffer renders its map with title, faces and targets."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project")
         (buffer (generate-new-buffer "*GitLab work item map test*")))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (gitlab-work-item-mode)
             (setq-local gitlab--id "21")
             (setq-local gitlab--context "group/project")
             (gitlab-work-item--render-map "21" (gitlab-work-item-show "21"))
             (setq-local gitlab--last-data (gitlab-work-item-show "21"))
             (let ((text (buffer-string)))
               (should (string-match-p "Work Item:.*%21 Add the setup guide"
                                       text))
               (should (string-match-p "Description:.*Write a short setup guide"
                                       text)))
             (let ((sections (mapcar (lambda (section)
                                       (oref section value))
                                     (oref magit-root-section children))))
               (should (equal '("Work Item" "Id" "Iid" "Project Id" "Title"
                                "Description" "State" "Issue Type" "Author"
                                "Assignees" "Labels" "Milestone"
                                "Confidential" "Discussion Locked" "Due Date"
                                "Weight" "Health Status" "User Notes Count"
                                "Merge Requests Count" "Upvotes" "Downvotes"
                                "Subscribed" "Moved To Id"
                                "Service Desk Reply To" "Web Url" "References"
                                "Time Stats" "Task Completion Status"
                                "Created At" "Updated At" "Closed At"
                                "Closed By")
                              (mapcar #'car sections))))
             (goto-char (point-min))
             (search-forward "Work Item")
             (should (eq 'list-detail-label
                         (get-text-property (1- (point)) 'face)))
             (search-forward "%21 Add the setup guide")
             (should (eq 'gitlab-title
                         (get-text-property (match-beginning 0) 'face)))
             (goto-char (point-min))
             (search-forward "State:")
             (search-forward "opened")
             (should (eq 'gitlab-status-opened
                         (get-text-property (match-beginning 0) 'face)))
             (goto-char (point-min))
             (search-forward "Labels:")
             (search-forward "docs")
             (should (eq 'gitlab-label
                         (get-text-property (match-beginning 0) 'face)))
             (goto-char (point-min))
             (search-forward "Updated At:")
             (search-forward "2026-11-01")
             (should (eq 'gitlab-date
                         (get-text-property (match-beginning 0) 'face)))
             (let ((names (mapcar #'car (gitlab--imenu-index))))
               (should (equal "Work Item" (car names)))
               (should (member "Title" names))
               (should (member "Description" names))
               (should (member "Web Url" names)))
             (goto-char (point-min))
             (search-forward "Description:")
             (search-forward "Write")
             (let ((line (line-number-at-pos))
                   (column (- (point) (line-beginning-position))))
               (gitlab--render)
               (should (= line (line-number-at-pos)))
               (should (= column
                          (- (point) (line-beginning-position)))))
             (goto-char (point-min))
             (search-forward "Description:")
             (beginning-of-line)
             (magit-section-toggle (magit-current-section))
             (should (oref (magit-current-section) hidden))
             (gitlab--render)
             (should (oref (magit-current-section) hidden))
             (goto-char (point-min))
             (search-forward "Description:")
             (let ((record (funcall bookmark-make-record-function)))
               (should (equal '(field "Description")
                              (alist-get 'target record)))
               (setq-local gitlab--target '(field "Description"))
               (gitlab--apply-target)
               (should (looking-at-p "Description:"))
               (setq-local gitlab--target '(field . description))
               (goto-char (point-min))
               (gitlab--apply-target)
               (should (looking-at-p "Description:")))))
       (with-current-buffer buffer
         (set-buffer-modified-p nil))
       (kill-buffer buffer)))))

(ert-deftest gitlab-work-item-display-command-parses-identifier ()
  "The display command takes an IID from a full identifier."
  (let (arguments)
    (cl-letf (((symbol-function 'gitlab--show-detail)
               (lambda (&rest value)
                 (setq arguments value)
                 (current-buffer))))
      (gitlab-display-work-item "group/project%21")
      (should (equal "21" (nth 2 arguments)))
      (should (equal "group/project" (nth 3 arguments)))
      (gitlab-display-work-item "%22")
      (should (equal "22" (nth 2 arguments))))))

(ert-deftest gitlab-work-item-read-prompt ()
  "The prompt completes with the % sigil and annotates the title."
  (gitlab-test-with-environment
   (let (collection category annotation)
     (cl-letf (((symbol-function 'gitlab-work-item-list-cached)
                (lambda ()
                  '(((iid . 7) (title . "Seven") (state . "opened"))
                    ((iid . 10) (title . "Ten") (state . "closed")))))
               ((symbol-function 'completing-read)
                (lambda (_prompt table &rest _arguments)
                  (setq collection (funcall table "" nil t))
                  (let ((entries (cdr (funcall table "" nil 'metadata))))
                    (setq category (alist-get 'category entries)
                          annotation
                          (funcall (alist-get 'annotation-function entries)
                                   "%7")))
                  "%7")))
       (should (equal "7" (gitlab-read-work-item-iid))))
     (should (equal '("%7" "%10") collection))
     (should (eq 'gitlab-work-item category))
     (should (equal "  Seven  [opened]" annotation)))))

(ert-deftest gitlab-work-item-display-command-reads-with-collection ()
  "The display command reads a typed ID through the collection."
  (gitlab-test-with-environment
   (let (arguments)
     (cl-letf (((symbol-function 'gitlab-work-item-list-cached)
                (lambda () nil))
               ((symbol-function 'completing-read)
                (lambda (&rest _arguments) "%22"))
               ((symbol-function 'gitlab--show-detail)
                (lambda (&rest value)
                  (setq arguments value)
                  (current-buffer))))
       (call-interactively #'gitlab-display-work-item))
     (should (equal "22" (nth 2 arguments))))))

(ert-deftest gitlab-work-item-bookmark-record ()
  "A work item buffer stores its identifier as the bookmark location."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project"))
     (let ((buffer (gitlab--prepare-detail
                    #'gitlab-work-item--buffer-name
                    #'gitlab-work-item-mode "21")))
       (unwind-protect
           (progn
             (should (gitlab-work-item-tests--wait-for
                      buffer "Add the setup guide"))
             (with-current-buffer buffer
               (let ((record (funcall bookmark-make-record-function)))
                 (should (eq 'work-item (alist-get 'kind record)))
                 (should (equal "gitlab-work-item:group/project%21"
                                (alist-get 'location record)))
                 (should (equal "GitLab Work Item gitlab-work-item:group/project%21"
                                (car record))))))
         (with-current-buffer buffer
           (set-buffer-modified-p nil))
         (kill-buffer buffer))))))


(ert-deftest gitlab-work-item-detail-reentry-keeps-tree ()
  "Re-displaying an open work item buffer keeps its tree if the fetch fails."
  (gitlab-test-with-environment
   (let ((gitlab-repository "group/project"))
     (let ((buffer (gitlab--prepare-detail
                    #'gitlab-work-item--buffer-name
                    #'gitlab-work-item-mode "21")))
       (unwind-protect
           (progn
             (should (gitlab-work-item-tests--wait-for
                      buffer "Add the setup guide"))
             (with-current-buffer buffer
               (should (> (length (oref magit-root-section children)) 0))
               (let ((process-environment
                      (cons "GITLAB_TEST_FAIL=1" process-environment)))
                 (gitlab--prepare-detail
                  #'gitlab-work-item--buffer-name
                  #'gitlab-work-item-mode "21"))
               (should (gitlab-test-wait
                        (lambda ()
                          (with-current-buffer buffer gitlab--last-error))))
               (should (> (length (oref magit-root-section children)) 0))
               (should list-detail-row)
               (should (gitlab--imenu-index))
               (goto-char (point-min))
               (should (re-search-forward "work_items/21" nil t))
               (goto-char (match-beginning 0))
               (should (url-p (list-value-at-point)))))
         (with-current-buffer buffer
           (set-buffer-modified-p nil))
         (kill-buffer buffer))))))

(ert-deftest gitlab-work-item-detail-map ()
  "The detail map of the work item fixture keeps labels and values."
  (gitlab-test-with-environment
   (let* ((item (gitlab-work-item-show "21"))
          (raw (gitlab-object-raw item))
          (map (gitlab-detail-map item)))
     (should (equal (mapcar (lambda (key) (gitlab--field-label key))
                            (mapcar #'car raw))
                    (mapcar #'car map)))
     (should-not (cl-some (lambda (label) (string-suffix-p ":" label))
                          (mapcar #'car map)))
     (should (equal "no" (cdr (assoc "Confidential" map))))
     (should (equal "-" (cdr (assoc "Discussion Locked" map))))
     (should (equal "docs, good first issue"
                    (cdr (assoc "Labels" map))))
     (should (eq 'gitlab-label
                 (get-text-property
                  0 'face (cdr (assoc "Labels" map)))))
     (should (eq 'gitlab-label
                 (get-text-property
                  6 'face (cdr (assoc "Labels" map)))))
     (should (eq 'gitlab-author
                 (get-text-property
                  0 'face (cdr (assoc "Assignees" map)))))
     (should (eq 'gitlab-status-opened
                 (get-text-property 0 'face (cdr (assoc "State" map)))))
     (should (eq 'gitlab-date
                 (get-text-property 0 'face (cdr (assoc "Updated At" map)))))
     (let ((closed (cdr (assoc "Closed At" map))))
       (should (equal "-" closed))
       (should (eq 'gitlab-date (get-text-property 0 'face closed))))
     (let ((web (cdr (assoc "Web Url" map))))
       (should (url-p web))
       (should (equal "https://gitlab.example/group/project/-/work_items/21"
                      (url-recreate-url web)))
       (let ((expected "https://gitlab.example/group/project/-/work_items/21"))
         (should (equal (if (fboundp 'buffer-url-pretty-print)
                            (buffer-url-pretty-print expected)
                          expected)
                        (substring-no-properties
                         (list-value--text-string web))))))
     (let ((gitlab-show-author-username t))
       (let ((author (cdr (assoc "Author"
                                 (gitlab-detail-map item)))))
         (should (equal "Alice (@alice)" author))
         (should (eq 'gitlab-author (get-text-property 0 'face author)))
         (should (eq 'gitlab-id (get-text-property 7 'face author)))))
     (dolist (key (mapcar #'car raw))
       (let* ((value (cdr (assoc (gitlab--field-label key) map)))
              (expected (gitlab--format-field-value
                         key (gitlab-data-field key raw) raw))
              (text (list-value--text-string value)))
         (if (url-p value)
             (let ((plain (substring-no-properties expected)))
               (should (equal (if (fboundp 'buffer-url-pretty-print)
                                  (buffer-url-pretty-print plain)
                                plain)
                              (substring-no-properties text))))
           (should (equal expected text))))))))

(provide 'gitlab-work-item-tests)

;;; gitlab-work-item-test.el ends here
