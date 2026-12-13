;;; gitlab-evil.el --- Evil bindings for GitLab modes -*- lexical-binding: t; -*-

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

;; Optional evil integration.  The file needs evil, but the package
;; does not declare it, so a user without evil installs nothing.  The
;; entry library enables the mode as soon as evil loads:
;;
;;   (require 'gitlab-evil)
;;   (gitlab-evil-mode 1)
;;
;; Both lines are optional.  When `gitlab-evil-auto-enable' is non-nil,
;; which is the default, the autoloaded `gitlab-evil-auto-setup'
;; enables `gitlab-evil-mode' once evil is loaded.
;;
;; The mode installs one local minor mode per GitLab buffer.  Evil
;; state maps take precedence over a major mode map, so every command
;; key needs a state binding to reach the buffer.  The evil motions
;; stay untouched: j, k, gg, G, C-d, C-u, /, n and N keep their
;; meaning.
;;
;; Every key that evil already binds goes through a key remap of the
;; evil command, for example [remap evil-ret].  A remap follows the
;; command and not the key, so a user who moves evil-ret to another
;; key keeps the GitLab behaviour on the new key.  A key with no evil
;; command, such as gr, stays a plain key binding.  A list buffer
;; binds RET and o itself, so the list layer names those two as plain
;; keys: a remap of `evil-ret' never reaches a command that another
;; map already answers.
;;
;; Evil expands a linewise selection to its whole lines before a
;; command runs, but it leaves out the expansion for a command that
;; keeps the visual state, and a remapped key reaches the GitLab
;; command under the name of the evil command.  The region of such a
;; command stops at the beginning of the last selected line, so a
;; detail buffer and a job log read the selection end through
;; `gitlab-evil--selection-end', which reaches the end of that line.
;; A list buffer needs no such function: it reads its rows through
;; `list-mode-region-rows', which takes the far end of the region into
;; account on its own.
;;
;; Detail buffers: RET opens the pipeline, merge request, work item,
;; web page or commit at point; o opens it in another window; TAB
;; folds the section at point; q quits the window; gr, r and R
;; refresh; p pops back; C-x C-j opens the parent list; c copies the
;; ID; w opens the web page.  The evil fold keys zc, zo and za reach
;; the sections through `evil-fold-list'.
;;
;; List buffers: RET opens the row; o opens it in another window; TAB
;; expands a row into its child rows; c or Y copies its ID; w opens
;; its web page; S sorts the current column.  A visual line selection
;; followed by y copies every selected row ID, one per line, and the
;; same selection followed by RET or o shows the diff of that commit
;; range.  RET and o are plain keys here, because the major mode binds
;; both and a remap of the evil command would never reach them.
;;
;; Job log buffers: q quits; gr, r and R restart the trace; ~ toggles the
;; timestamps; C-x C-j opens the pipeline; c copies the job ID; G and
;; gg reach the end and the start.  A log holds no object that o opens,
;; so o keeps its evil meaning there.
;;
;; Every buffer binds the two replace commands, `evil-replace' and
;; `evil-enter-replace-state', through a remap to
;; `revert-buffer-quick', so a refresh asks for less confirmation than
;; a plain `revert-buffer'.  A display buffer takes no text edit, so
;; the replace commands have no meaning here.
;;
;; In a detail buffer and in the normal state of a list buffer, y
;; exports the JSON of the view through `gitlab-export-json'.

;;; Code:

(require 'seq)
(require 'gitlab-mode)
(require 'gitlab-merge-request)
(require 'gitlab-work-item)
(require 'gitlab-pipeline)

(declare-function evil-define-minor-mode-key "evil" (state mode key def))
(declare-function evil-visual-state-p "evil" ())
(declare-function evil-visual-type "evil" (&optional selection))
(declare-function gitlab-export-json "gitlab-export" ())
(declare-function magit-section-toggle "magit-section" (section))
(declare-function magit-section-show "magit-section" (section))
(declare-function magit-section-hide "magit-section" (section))
(declare-function magit-section-show-children "magit-section"
                  (section &optional depth))
(declare-function magit-section-show-level-1-all "magit-section" ())
(declare-function magit-current-section "magit-section" ())
(defvar magit-root-section)
(defvar evil-fold-list)
(defvar evil-visual-end)

;; Evil defines `evil-define-minor-mode-key' before it provides its
;; feature, and `evil-after-load-hook' runs between the two, so a plain
;; `require' of evil recurses at that moment.  Load evil only when its
;; functions are absent.
(unless (fboundp 'evil-define-minor-mode-key)
  (require 'evil))

(defcustom gitlab-evil-auto-enable t
  "Non-nil if the evil bindings install without an explicit call.
`gitlab-evil-auto-setup' then enables `gitlab-evil-mode' once evil
loads.  Set this option to nil before evil loads to keep the
bindings off until a user calls `gitlab-evil-mode'."
  :type 'boolean
  :group 'gitlab)

(defvar gitlab-evil-detail-keys
  '(([remap evil-ret] . gitlab-open-at-point)
    ;; `o' opens below in evil, a text edit that a display buffer
    ;; takes not, so the key opens the object in another window.
    ([remap evil-open-below] . gitlab-open-other-window)
    ("<mouse-2>" . gitlab-mouse-open-at-point)
    ;; TAB is C-i, the jump of the evil jump list, in the normal state.
    ;; A detail buffer folds a section instead, and `p' returns to the
    ;; buffer that opened it.
    ("TAB" . magit-section-toggle)
    ([remap evil-record-macro] . quit-window)
    ("gr" . revert-buffer)
    ([remap evil-replace] . revert-buffer-quick)
    ([remap evil-enter-replace-state] . revert-buffer-quick)
    ([remap evil-paste-after] . gitlab-pop)
    ([remap dired-jump] . gitlab-go-to-parent)
    ([remap dired-up-directory] . gitlab-go-to-parent)
    ([remap evil-change] . gitlab-copy-id)
    ([remap evil-yank] . gitlab-export-json)
    ([remap evil-forward-word-begin] . gitlab-open-web))
  "Keys that `gitlab-evil-mode' binds in detail buffers.
A key is a key string, or a `[remap COMMAND]' vector for a command
that evil already binds.")

(defvar gitlab-evil-list-keys
  '(("RET" . gitlab-list-open)
    ("o" . gitlab-open-other-window)
    ("<mouse-2>" . list-mode-mouse-visit)
    ("TAB" . list-mode-toggle-row)
    ([remap evil-record-macro] . quit-window)
    ("gr" . revert-buffer)
    ([remap evil-replace] . revert-buffer-quick)
    ([remap evil-enter-replace-state] . revert-buffer-quick)
    ([remap evil-change-whole-line] . list-mode-sort)
    ([remap evil-change] . gitlab-list-copy-id)
    ([remap evil-yank-line] . gitlab-list-copy-id)
    ([remap evil-yank] . gitlab-export-json)
    ([remap evil-forward-word-begin] . gitlab-list-open-web))
  "Keys that `gitlab-evil-mode' binds in list buffers.
A key is a key string, or a `[remap COMMAND]' vector for a command
that evil already binds.  `RET' and `o' are plain keys, because the
major mode binds both and a remap of the evil command would never
reach them; the two keys serve the region of a commit range, so they
run the commands of this layer.  Evil leaves `TAB' unbound in its
normal state, so a plain key reaches the expansion of a row.")

(defvar gitlab-evil-list-visual-keys
  '(([remap evil-yank] . gitlab-evil-list-copy-ids)
    ("RET" . gitlab-list-open)
    ;; Evil binds `o' to `exchange-point-and-mark' in visual state.
    ;; A plain key keeps `C-x C-x' on its own command, because a remap
    ;; of the mark exchange would follow that key too.
    ("o" . gitlab-open-other-window))
  "Keys that `gitlab-evil-mode' binds in visual state of list buffers.
A key is a key string, or a `[remap COMMAND]' vector for a command
that evil already binds.  The two open keys serve a region of
expanded commit rows, because `gitlab-list-open' and
`gitlab-open-other-window' read the active region before the row at
point.")

(defvar gitlab-evil-job-log-keys
  '(([remap evil-record-macro] . quit-window)
    ("gr" . gitlab-job-log-restart)
    ([remap evil-replace] . revert-buffer-quick)
    ([remap evil-enter-replace-state] . revert-buffer-quick)
    ("TAB" . gitlab-job-log-toggle-section)
    ([remap dired-jump] . gitlab-go-to-parent)
    ([remap dired-up-directory] . gitlab-go-to-parent)
    ([remap evil-invert-char] . gitlab-job-log-toggle-timestamps)
    ([remap evil-change] . gitlab-copy-id))
  "Keys that `gitlab-evil-mode' binds in job log buffers.
A key is a key string, or a `[remap COMMAND]' vector for a command
that evil already binds.  The `zc', `zo' and `za' fold keys reach
the sections through `evil-fold-list' and `outline-minor-mode'.")

;;; Selection

(defun gitlab-evil--selection-end ()
  "Return the end of the selection of the current buffer.
A linewise visual selection covers whole lines, but the region that
evil hands a command stops at the beginning of the last selected line.
`evil-visual-end' names the beginning of the line behind the
selection, so the line before that position ends the selection.  Every
other selection answers `region-end'."
  (if (and (evil-visual-state-p)
           (eq (evil-visual-type) 'line)
           evil-visual-end)
      (save-excursion
        (goto-char evil-visual-end)
        (when (and (bolp) (not (bobp)))
          (backward-char))
        (line-end-position))
    (region-end)))

(defun gitlab-evil--install-selection-end ()
  "Make the display layer read the selection end of the current buffer.
A detail buffer and a job log read the selected lines through
`gitlab--selection-end', so a linewise visual selection covers its
last line.  A list buffer needs no such function: it reads its rows
through `list-mode-region-rows', which takes the far end of the
region into account on its own."
  (setq-local gitlab--selection-end-function
              (when (derived-mode-p 'gitlab-detail-mode
                                    'gitlab-job-log-mode)
                #'gitlab-evil--selection-end)))

(add-hook 'after-change-major-mode-hook
          #'gitlab-evil--install-selection-end)

;;; Local minor modes

(define-minor-mode gitlab-evil-detail-mode
  "Install the evil bindings of GitLab detail buffers.
Do not enable this mode directly: enable `gitlab-evil-mode'."
  :group 'gitlab
  :lighter nil)

(define-minor-mode gitlab-evil-list-mode
  "Install the evil bindings of GitLab list buffers.
Do not enable this mode directly: enable `gitlab-evil-mode'."
  :group 'gitlab
  :lighter nil)

(define-minor-mode gitlab-evil-job-log-mode
  "Install the evil bindings of GitLab job log buffers.
Do not enable this mode directly: enable `gitlab-evil-mode'."
  :group 'gitlab
  :lighter nil)

(defun gitlab-evil--key-sequence (key)
  "Return the key sequence of KEY.
KEY is a key string or a key vector, so a `[remap COMMAND]' entry
passes through unchanged."
  (declare (pure t) (side-effect-free t))
  (if (vectorp key) key (key-parse key)))

(defun gitlab-evil--bind (state mode keys)
  "Bind STATE's evil keys for MODE from the KEYS list."
  (apply #'evil-define-minor-mode-key state mode
         (mapcan (lambda (binding)
                   (list (gitlab-evil--key-sequence (car binding))
                         (cdr binding)))
                 keys)))

(gitlab-evil--bind 'normal 'gitlab-evil-detail-mode gitlab-evil-detail-keys)
(gitlab-evil--bind 'normal 'gitlab-evil-list-mode gitlab-evil-list-keys)
(gitlab-evil--bind 'visual 'gitlab-evil-list-mode gitlab-evil-list-visual-keys)
(gitlab-evil--bind 'normal 'gitlab-evil-job-log-mode gitlab-evil-job-log-keys)

;;; Folds

;; `evil-fold-list' holds no entry for a Magit section buffer, so a
;; detail buffer adds its own.  Evil calls a fold action with no
;; argument and demotes its error, so every action wraps the section
;; command in a lambda of no argument.
(add-to-list
 'evil-fold-list
 `((gitlab-detail-mode)
   :open-all   (lambda () (magit-section-show magit-root-section))
   :close-all  magit-section-show-level-1-all
   :toggle     (lambda () (magit-section-toggle (magit-current-section)))
   :open       (lambda () (magit-section-show (magit-current-section)))
   :open-rec   (lambda () (magit-section-show-children
                           (magit-current-section)))
   :close      (lambda () (magit-section-hide (magit-current-section)))))

;;; Selection

(defun gitlab-evil-list-copy-ids ()
  "Copy the IDs of the selected list rows.
A linewise visual selection copies every row that it covers, the last
one included, and a row that a table prints on one line joins once.
The placeholder line of a running fetch names no object, so it
contributes nothing."
  (interactive nil gitlab-list-mode)
  (let ((ids (seq-keep (lambda (row)
                         (when (gitlab-list-row-p row)
                           (gitlab-list--row-id row)))
                       (list-mode-region-rows))))
    (if ids
        (progn
          (kill-new (mapconcat #'identity ids "\n"))
          (message "Copied %d IDs" (length ids)))
      (user-error "No rows selected"))))

;;; Global mode

(defun gitlab-evil--maybe-enable ()
  "Enable the matching local evil mode in the current buffer."
  (gitlab-evil--install-selection-end)
  (cond
   ((derived-mode-p 'gitlab-pipeline-mode)
    (gitlab-evil-detail-mode 1))
   ((derived-mode-p 'gitlab-merge-request-mode)
    (gitlab-evil-detail-mode 1))
   ((derived-mode-p 'gitlab-work-item-mode)
    (gitlab-evil-detail-mode 1))
   ((derived-mode-p 'gitlab-job-log-mode)
    (gitlab-evil-job-log-mode 1))
   ((derived-mode-p 'gitlab-list-mode)
    (gitlab-evil-list-mode 1))))

(defun gitlab-evil--disable ()
  "Disable every local evil mode in the current buffer."
  (gitlab-evil-detail-mode -1)
  (gitlab-evil-list-mode -1)
  (gitlab-evil-job-log-mode -1))

;;;###autoload
(defun gitlab-evil-auto-setup ()
  "Enable `gitlab-evil-mode' when the option allows it.
The entry library puts this function on `evil-after-load-hook', so a
user who has no evil loads no evil code."
  (when gitlab-evil-auto-enable
    (gitlab-evil-mode 1)))

;;;###autoload
(define-minor-mode gitlab-evil-mode
  "Install the evil bindings of the GitLab modes.
The mode is global; it enables one local minor mode in each
GitLab buffer and follows new buffers through the major mode
hook.  The package never requires evil.  The autoloaded
`gitlab-evil-auto-setup' calls this mode once evil is loaded."
  :global t
  :group 'gitlab
  (if gitlab-evil-mode
      (progn
        (add-hook 'after-change-major-mode-hook
                  #'gitlab-evil--maybe-enable)
        (dolist (buffer (buffer-list))
          (with-current-buffer buffer
            (gitlab-evil--maybe-enable))))
    (remove-hook 'after-change-major-mode-hook
                 #'gitlab-evil--maybe-enable)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (gitlab-evil--disable)))))

(provide 'gitlab-evil)

;;; gitlab-evil.el ends here
