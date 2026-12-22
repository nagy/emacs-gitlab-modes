;;; gitlab-evil-test.el --- Tests of the optional evil layer -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;;; Commentary:

;; Tests of gitlab-evil.el.  Evil is a build-time test dependency, not
;; a package dependency.

;;; Code:

(require 'ert)
(require 'evil)
(require 'gitlab-test-helper)
(require 'gitlab-evil)

(declare-function gitlab-export-json "gitlab-export" ())

(cl-defstruct (gitlab-evil-test-row (:include gitlab-list-row)
                                      (:constructor gitlab-evil-test-row-create))
  "Row of the fixture table of this suite.")

(cl-defmethod list-row-cells ((row gitlab-evil-test-row) _columns)
  "Return the one cell of the fixture ROW."
  (vector (gitlab-list-row-id row)))

(defun gitlab-evil-test--rows (ids)
  "Return the fixture rows of IDS, one row per ID string."
  (mapcar (lambda (id)
            (gitlab-evil-test-row-create :key id :id id))
          ids))

(ert-deftest gitlab-evil-local-mode ()
  "Each display mode adopts the evil bindings of its kind."
  (gitlab-test-with-environment
   (dolist (case '((gitlab-merge-request-mode . gitlab-evil-detail-mode)
                   (gitlab-work-item-mode . gitlab-evil-detail-mode)
                   (gitlab-pipeline-mode . gitlab-evil-detail-mode)
                   (gitlab-merge-request-list-mode . gitlab-evil-list-mode)
                   (gitlab-job-log-mode . gitlab-evil-job-log-mode)))
     (with-temp-buffer
       (funcall (car case))
       (gitlab-evil--maybe-enable)
       (should (symbol-value (cdr case)))))))

(ert-deftest gitlab-evil-copy-ids ()
  "A visual range copies the row IDs."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 6 t)])
     (list-mode-init)
     (list-mode-set-rows (gitlab-evil-test--rows '("1" "2")))
     (let ((transient-mark-mode t)
           copied)
       (goto-char (point-min))
       (push-mark (point) t t)
       (goto-char (point-max))
       (activate-mark)
       (cl-letf (((symbol-function 'kill-new)
                  (lambda (text &rest _) (setq copied text))))
         (gitlab-evil-list-copy-ids))
       (should (equal "1\n2" copied))))))


(ert-deftest gitlab-evil-copy-ids-child-row ()
  "A child row copies its plain ID and not its cons."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 6 t)])
     (list-mode-init)
     (list-mode-set-rows
      (list (gitlab-evil-test-row-create :key (cons "301" "176"))))
     (goto-char (point-min))
     (should (equal "176"
                    (gitlab-list--row-id (list-mode-row-at-point)))))))


(defun gitlab-evil-test--binding (mode key &optional visual)
  "Return the command that MODE binds to KEY with evil.
VISUAL reads the binding in visual state instead of normal state."
  (with-temp-buffer
    (funcall mode)
    (gitlab-evil--maybe-enable)
    (evil-local-mode 1)
    (if visual (evil-visual-char) (evil-normal-state))
    (key-binding (kbd key))))

(ert-deftest gitlab-evil-list-keys ()
  "The list bindings reach the commands of the list layer."
  (gitlab-test-with-environment
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "RET")
               #'gitlab-list-open))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "o")
               #'gitlab-open-other-window))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "S")
               #'list-mode-sort))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "TAB")
               #'list-mode-toggle-row))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "gr")
               #'revert-buffer))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "r")
               #'revert-buffer-quick))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "R")
               #'revert-buffer-quick))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "y")
               #'gitlab-export-json))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "y" 'visual)
               #'gitlab-evil-list-copy-ids))
   ;; A visual line selection serves the commit range of the open keys.
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "RET" 'visual)
               #'gitlab-list-open))
   (should (eq (gitlab-evil-test--binding #'gitlab-list-mode "o" 'visual)
               #'gitlab-open-other-window))))

(ert-deftest gitlab-evil-detail-keys-remap ()
  "The detail bindings reach the GitLab commands through a remap."
  (gitlab-test-with-environment
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "RET")
               #'gitlab-open-at-point))
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "o")
               #'gitlab-open-other-window))
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "q")
               #'quit-window))
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "r")
               #'revert-buffer-quick))
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "R")
               #'revert-buffer-quick))
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "y")
               #'gitlab-export-json))
   (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode "TAB")
               #'magit-section-toggle))))

(ert-deftest gitlab-evil-detail-fold-list ()
  "The evil fold keys fold a detail section.
`evil-fold-list' holds no entry for a Magit section buffer, so the
package adds one, and every action wraps the section command in a
lambda of no argument because evil calls a fold action with none."
  (gitlab-test-with-environment
   (should (seq-find (lambda (entry)
                       (memq 'gitlab-detail-mode (car entry)))
                     evil-fold-list))
   (with-temp-buffer
     (gitlab-detail-mode)
     (let ((inhibit-read-only t))
       (erase-buffer)
       (magit-insert-section (gitlab-detail 'test)
         (magit-insert-section (gitlab-group "Group")
           (gitlab--insert-group-heading "Group")
           (insert "body line\n"))))
     (goto-char (point-min))
     (evil-close-fold)
     (should (oref (magit-current-section) hidden))
     (evil-open-fold)
     (should-not (oref (magit-current-section) hidden)))))

(ert-deftest gitlab-evil-job-log-keys-remap ()
  "The job log bindings reach the GitLab commands through a remap."
  (gitlab-test-with-environment
   (should (eq (gitlab-evil-test--binding #'gitlab-job-log-mode "q")
               #'quit-window))
   (should (eq (gitlab-evil-test--binding #'gitlab-job-log-mode "gr")
               #'gitlab-job-log-restart))
   (should (eq (gitlab-evil-test--binding #'gitlab-job-log-mode "r")
               #'revert-buffer-quick))
   (should (eq (gitlab-evil-test--binding #'gitlab-job-log-mode "R")
               #'revert-buffer-quick))
   ;; A job log holds no object that a second window could show, so the
   ;; key keeps the evil command.
   (should (eq (gitlab-evil-test--binding #'gitlab-job-log-mode "o")
               #'evil-open-below))))

(ert-deftest gitlab-evil-remap-follows-command ()
  "A remap keeps the GitLab command on a new key of the evil command."
  (gitlab-test-with-environment
   (keymap-set evil-normal-state-map "C-c C-r" #'evil-ret)
   (unwind-protect
       (should (eq (gitlab-evil-test--binding #'gitlab-merge-request-mode
                                             "C-c C-r")
                   #'gitlab-open-at-point))
     (keymap-unset evil-normal-state-map "C-c C-r"))))

(ert-deftest gitlab-evil-remap-stays-local ()
  "A buffer without a GitLab mode keeps the plain evil command."
  (gitlab-test-with-environment
   (with-temp-buffer
     (evil-local-mode 1)
     (evil-normal-state)
     (should (eq (key-binding (kbd "RET")) #'evil-ret)))))

(ert-deftest gitlab-evil-auto-setup ()
  "The auto setup follows the option, which is on by default."
  (should (default-value 'gitlab-evil-auto-enable))
  (gitlab-test-with-environment
   (dolist (case '((t . t) (nil . nil)))
     (let ((gitlab-evil-auto-enable (car case)))
       (unwind-protect
           (progn
             (gitlab-evil-auto-setup)
             (if (cdr case)
                 (should gitlab-evil-mode)
               (should-not gitlab-evil-mode)))
         (gitlab-evil-mode -1))))))

(ert-deftest gitlab-evil-auto-setup-on-the-load-hook ()
  "The entry library puts the auto setup on the evil load hook.
A user who loads the package with no evil loaded reaches the setup
through this hook."
  (let ((gitlab-evil-auto-enable nil))
    (require 'gitlab-modes))
  (unwind-protect
      (should (memq 'gitlab-evil-auto-setup evil-after-load-hook))
    (remove-hook 'evil-after-load-hook #'gitlab-evil-auto-setup)))

(ert-deftest gitlab-evil-sibling-keys ()
  "Evil leaves the sibling keys to the major mode maps."
  (gitlab-test-with-environment
   (dolist (mode '(gitlab-merge-request-mode gitlab-job-log-mode))
     (should (eq (gitlab-evil-test--binding mode "C-c C-n")
                 #'gitlab-next-sibling))
     (should (eq (gitlab-evil-test--binding mode "C-c C-p")
                 #'gitlab-previous-sibling))
     (should (eq (gitlab-evil-test--binding mode "<mouse-9>")
                 #'gitlab-next-sibling))
     (should (eq (gitlab-evil-test--binding mode "<mouse-8>")
                 #'gitlab-previous-sibling)))))

(ert-deftest gitlab-evil-list-copy-ids-command-modes ()
  "The ID copy command belongs to the list mode alone."
  (should (equal '(gitlab-list-mode)
                 (command-modes #'gitlab-evil-list-copy-ids))))

(ert-deftest gitlab-evil-visual-line-region-covers-whole-lines ()
  "A visual line selection hands over its whole lines.
Evil expands the selection before a command runs, so the region of
the command ends behind the last selected line.  A GitLab region
helper reads the region, so this shape keeps the last selected row
of an expanded commit list.  The test runs the hooks that Emacs runs
around the command, because `execute-kbd-macro' skips them."
  (with-temp-buffer
    (insert "one\ntwo\nthree\nfour\n")
    (evil-local-mode 1)
    (evil-normal-state)
    (goto-char (point-min))
    (evil-visual-line)
    (evil-next-line)
    (evil-visual-post-command 'evil-next-line)
    (let ((this-command 'gitlab-list-open))
      (run-hooks 'pre-command-hook))
    (should (use-region-p))
    (should (equal "one\ntwo\n"
                   (buffer-substring-no-properties (region-beginning)
                                                   (region-end))))))

(ert-deftest gitlab-evil-selection-end-reaches-the-last-line ()
  "A linewise selection ends at the end of its last line.
Evil expands a linewise selection before most commands run, but it
leaves out that expansion for a command that keeps the visual state,
and a remapped key runs the GitLab command under the name of the evil
command.  The region of such a command stops at the beginning of the
last selected line, so the selection end reads the end of that line.
The test drives the hooks that Emacs runs, because
`execute-kbd-macro' skips them."
  (with-temp-buffer
    (insert "one\ntwo\nthree\nfour\n")
    (evil-local-mode 1)
    (evil-normal-state)
    (goto-char (point-min))
    (evil-visual-line)
    (dotimes (_ 2)
      (evil-next-line)
      (evil-visual-post-command 'evil-next-line))
    ;; The region of a remapped command covers the selected lines but
    ;; stops at the beginning of the last one.
    (should-not evil-visual-region-expanded)
    (should (equal "one\ntwo\n"
                   (buffer-substring-no-properties (region-beginning)
                                                   (region-end))))
    (should (equal "one\ntwo\nthree"
                   (buffer-substring-no-properties
                    (region-beginning) (gitlab-evil--selection-end))))
    ;; An expanded selection answers the same end.
    (let ((this-command 'gitlab-list-open))
      (run-hooks 'pre-command-hook))
    (should (equal "one\ntwo\nthree\n"
                   (buffer-substring-no-properties (region-beginning)
                                                   (region-end))))
    (should (equal "one\ntwo\nthree"
                   (buffer-substring-no-properties
                    (region-beginning) (gitlab-evil--selection-end))))))

(ert-deftest gitlab-evil-selection-end-reads-a-char-selection ()
  "A character selection keeps the end of its region."
  (with-temp-buffer
    (insert "one\ntwo\nthree\n")
    (evil-local-mode 1)
    (evil-normal-state)
    (goto-char (point-min))
    (evil-visual-char)
    (evil-next-line)
    (evil-visual-post-command 'evil-next-line)
    (should (equal (region-end) (gitlab-evil--selection-end)))))

(ert-deftest gitlab-evil-list-copy-ids-linewise-selection ()
  "A linewise selection copies its last row too.
The library reads the rows of a region, and its far end joins, so
the row that begins at `region-end' counts as selected."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-list-mode)
     (setq-local list-mode-columns [("ID" 6 t)])
     (list-mode-init)
     (list-mode-set-rows (gitlab-evil-test--rows '("1" "2" "3")))
     (evil-local-mode 1)
     (evil-normal-state)
     (goto-char (point-min))
     (evil-visual-line)
     (dotimes (_ 2)
       (evil-next-line)
       (evil-visual-post-command 'evil-next-line))
     (let (copied)
       (cl-letf (((symbol-function 'kill-new)
                  (lambda (text &rest _) (setq copied text))))
         (gitlab-evil-list-copy-ids))
       (should (equal "1\n2\n3" copied))))))


(ert-deftest gitlab-evil-selection-end-install ()
  "The mode hook installs the selection end of a line-based buffer.
A list buffer needs none: it reads its rows through
`list-mode-region-rows', which takes the far end of the region into
account on its own."
  (gitlab-test-with-environment
   (dolist (mode '(gitlab-merge-request-mode gitlab-job-log-mode))
     (with-temp-buffer
       (funcall mode)
       (should (eq gitlab--selection-end-function
                   #'gitlab-evil--selection-end))))
   (with-temp-buffer
     (gitlab-list-mode)
     (should-not gitlab--selection-end-function))
   (with-temp-buffer
     (fundamental-mode)
     (should-not gitlab--selection-end-function))))


(ert-deftest gitlab-evil-command-modes ()
  "The evil layer hides its local modes and tags its global mode."
  (dolist (mode '(gitlab-evil-detail-mode
                  gitlab-evil-list-mode
                  gitlab-evil-job-log-mode))
    (should-not (commandp mode)))
  (should (equal (command-modes 'gitlab-evil-mode)
                 '(gitlab-detail-mode gitlab-list-mode gitlab-job-log-mode))))

(provide 'gitlab-evil-tests)

;;; gitlab-evil-test.el ends here
