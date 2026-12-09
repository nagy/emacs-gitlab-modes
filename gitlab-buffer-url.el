;;; gitlab-buffer-url.el --- Buffer URL -*- lexical-binding: t; -*-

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

;; Optional buffer-url integration.  Load this file to let every
;; GitLab display buffer report its web URL:
;;
;;   (require 'gitlab-buffer-url)
;;
;; `buffer-url-get' and the commands built on it then answer the page
;; of the collection or of the object that the buffer shows.
;;
;; A list buffer answers its collection, so a merge request list opens
;; the merge request page of its project, and a group list opens the
;; group page.  A pipeline list answers the pipeline page of its
;; project.  The fetch arguments and the sort order stay out of the
;; URL, so the page never becomes a search form.
;;
;; A detail buffer and a job log answer the page of their object.  A
;; detail buffer answers nil until the first fetch has landed, then it
;; reads the `web_url' field of the answer and falls back to a URL
;; built from the context.  A job log builds the URL, because a trace
;; has no web_url field.
;;
;; Each display buffer installs the provider in its own hook value, so
;; the builtin git-remote provider, which would answer the URL of the
;; repository that holds the checkout, never runs there.  buffer-url
;; caches the first non-nil answer per buffer, so a detail buffer
;; waits for the fetch: a built URL could differ from the authoritative
;; web_url.  A nil answer is not cached, and the next query after the
;; fetch reads the field.

;;; Code:

(require 'buffer-url)
(require 'gitlab-data)
(require 'gitlab-mode)

(defun gitlab-buffer-url--collection ()
  "Return the web URL of the collection of the current buffer, or nil.
The answer covers a merge request, work item or pipeline list."
  (when (and (derived-mode-p 'gitlab-list-mode)
             gitlab--context
             (or gitlab-list--kind gitlab--kind))
    (gitlab-web-collection-url (or gitlab-list--kind gitlab--kind)
                               gitlab--context
                               (eq gitlab--scope 'group))))

(defun gitlab-buffer-url--object ()
  "Return the web URL of the object of the current buffer, or nil.
The answer covers a detail buffer and a job log.  A detail buffer
answers nil until its first fetch has landed, because buffer-url
would cache a built URL before the authoritative web_url arrives."
  (when (and gitlab--context
             gitlab--id
             (memq gitlab--kind '(merge-request pipeline job work-item))
             (or (derived-mode-p 'gitlab-detail-mode)
                 (derived-mode-p 'gitlab-job-log-mode)))
    (if (derived-mode-p 'gitlab-detail-mode)
        (when gitlab--last-data
          (or (gitlab-data-field "web_url" gitlab--last-data)
              (gitlab-web-url gitlab--kind gitlab--id gitlab--context)))
      (gitlab-web-url gitlab--kind gitlab--id gitlab--context))))

(defun gitlab-buffer-url--provider ()
  "Return the web URL of the current GitLab display buffer, or nil."
  (or (gitlab-buffer-url--collection)
      (gitlab-buffer-url--object)))

(defun gitlab-buffer-url--install ()
  "Install the URL provider in the current GitLab display buffer.
The buffer-local value holds the provider alone, so a nil answer
stays nil and never falls through to the builtin git-remote
provider, which buffer-url would cache as the URL of the buffer."
  (setq-local buffer-url-provider-functions
              (list #'gitlab-buffer-url--provider)))

(defun gitlab-buffer-url--install-all ()
  "Install the URL provider in every open GitLab display buffer."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'gitlab-list-mode 'gitlab-detail-mode
                            'gitlab-job-log-mode)
        (gitlab-buffer-url--install)))))

(add-hook 'gitlab-list-mode-hook #'gitlab-buffer-url--install)
(add-hook 'gitlab-detail-mode-hook #'gitlab-buffer-url--install)
(add-hook 'gitlab-job-log-mode-hook #'gitlab-buffer-url--install)
(gitlab-buffer-url--install-all)
;; A buffer that a user opened before this layer loaded may hold the
;; git-remote answer in the cache.
(buffer-url-clear-cache)

(provide 'gitlab-buffer-url)

;;; gitlab-buffer-url.el ends here
