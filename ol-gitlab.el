;;; ol-gitlab.el --- Org link types for GitLab objects -*- lexical-binding: t; -*-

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

;; Optional Org link types.  Load this file to register them:
;;
;;   (require 'ol-gitlab)
;;
;;   [[gitlab-mr:12][Review the dialog]]
;;   [[gitlab-work-item:12][Track the work item]]
;;   [[gitlab-pipeline:1001][Watch the pipeline]]
;;   [[gitlab-job:5001][Read the job log]]
;;
;; Follow opens the matching display buffer.  Store reads the current
;; GitLab buffer, so `org-store-link' in a merge request buffer yields a
;; `gitlab-mr:' link, and a point on a job row of a pipeline buffer
;; yields a `gitlab-job:' link.  Export writes an HTML anchor when the
;; project is known, because the web URL needs the project path;
;; without it the link keeps its text form.  The link types come from the
;; display descriptors, so this file registers one link type per object
;; kind without a second kind table.
;;
;; A path names its project when it holds one:
;;
;;   [[gitlab-mr:group/project!12][Fix the dialog]]
;;   [[gitlab-work-item:group/project%12][Fix the dialog]]
;;   [[gitlab-pipeline:group/project#1001][Run]]
;;   [[gitlab-job:group/project&5001][Log]]
;;
;; The sigil comes from `gitlab-data-identifier', so a bookmark
;; location, an Org link and an xref identifier name one object with
;; one syntax.  A bare ID keeps its meaning and reads the project from
;; `gitlab-repository' or from the buffer that opens the link.
;;
;; HTML, markdown and LaTeX export write a web URL when the project is
;; known.  Every other backend writes the URL after the description
;; text.  A project of another instance carries its host, for example
;; group/project@gitlab.example.com!12, so the export links to that
;; instance.

;;; Code:

(require 'org)
(require 'gitlab-data)
(require 'gitlab-mode)
(require 'gitlab-merge-request)
(require 'gitlab-work-item)
(require 'gitlab-pipeline)

(defun gitlab-org--kind (type)
  "Return the GitLab kind of the Org link TYPE."
  (declare (side-effect-free t))
  (let ((prefix (and (string-prefix-p "gitlab-" type)
                     (string-remove-prefix "gitlab-" type))))
    (or (and prefix (gitlab--kind-by-prefix prefix))
        (signal 'gitlab-error
                (list (format "Unknown GitLab link type: %S" type))))))

(defun gitlab-org--link (type id)
  "Return the Org link text of TYPE to ID in the current project.
The project comes from `gitlab-git-context', so a buffer that takes
its project from the Git remote writes a self-contained link."
  (format "%s:%s" type
          (gitlab-data-identifier (gitlab-org--kind type) id
                                  (gitlab-git-context))))

(defun gitlab-org--identifier (kind path)
  "Return a cons of REPOSITORY and ID that KIND and PATH name.
Signal `user-error' for a PATH without an ID."
  (let* ((parts (gitlab-data-identifier-split kind path))
         (repository (car parts))
         (id (cdr parts)))
    (when (string-empty-p id)
      (user-error "Empty GitLab identifier: %s" path))
    (cons repository id)))

(defun gitlab-org--html-escape (text)
  "Return TEXT with the HTML special characters escaped."
  (declare (pure t) (side-effect-free t))
  (let ((text (replace-regexp-in-string "&" "&amp;" text)))
    (setq text (replace-regexp-in-string "<" "&lt;" text))
    (setq text (replace-regexp-in-string ">" "&gt;" text))
    text))

(defun gitlab-org--export (type path description backend)
  "Export a link of TYPE with PATH and DESCRIPTION for BACKEND.
A PATH that names a project, or a set `gitlab-repository', yields a
web URL, so the HTML, markdown and LaTeX backends keep the link
target.  Every other backend writes the URL after the text, and an
unknown project leaves TEXT alone."
  (let* ((kind (gitlab-org--kind type))
         (identifier (gitlab-org--identifier kind path))
         (url (gitlab-web-url kind (cdr identifier) (car identifier)))
         (text (or description path)))
    (cond
     ((null url) text)
     ((eq backend 'html)
      (format "<a href=\"%s\">%s</a>"
              (gitlab-org--html-escape url)
              (gitlab-org--html-escape text)))
     ((eq backend 'md) (format "[%s](%s)" text url))
     ((eq backend 'latex) (format "\\href{%s}{%s}" url text))
     (t (format "%s (%s)" text url)))))

(defun gitlab-org--open (kind path)
  "Open the GitLab object of KIND and PATH.
KIND selects the identifier syntax.  A PATH that names a project
runs the display command with that project, so one link opens an
object of another project."
  (let* ((identifier (gitlab-org--identifier kind path))
         (repository (car identifier))
         (id (cdr identifier))
         (display (gitlab--kind-property kind :display)))
    (let ((gitlab-repository (or repository gitlab-repository)))
      (funcall display id))))

(defun gitlab-org--follow-mr (path _prefix)
  "Open the merge request named by PATH."
  (gitlab-org--open 'merge-request path))

(defun gitlab-org--follow-work-item (path _prefix)
  "Open the work item named by PATH."
  (gitlab-org--open 'work-item path))

(defun gitlab-org--follow-pipeline (path _prefix)
  "Open the pipeline named by PATH."
  (gitlab-org--open 'pipeline path))

(defun gitlab-org--follow-job (path _prefix)
  "Open the job log named by PATH."
  (gitlab-org--open 'job path))

(defun gitlab-org--store (type id description)
  "Store a link of TYPE to ID with DESCRIPTION.
DESCRIPTION is a format string that receives ID."
  (org-link-store-props
   :type type
   :link (gitlab-org--link type id)
   :description (format description id)))

(defun gitlab-org--store-buffer (type mode description)
  "Store a link of TYPE to the current buffer of MODE.
DESCRIPTION is a format string that receives the object ID.  The
function returns nil outside a GitLab buffer of MODE, because Org
calls the store function of every registered link type in every
buffer, and it returns nil when the buffer has no object."
  (when (and (derived-mode-p mode) gitlab--id)
    (gitlab-org--store type (gitlab-data-id-string gitlab--id) description)))

(defun gitlab-org--store-kind (kind)
  "Store a link to KIND in the current buffer.
A point on a job row of a pipeline buffer belongs to the job, so
the pipeline store returns nil there and the job link stores it."
  (let* ((type (gitlab--kind-link-type kind))
         (mode (gitlab--kind-property kind :mode))
         (description (gitlab--kind-property kind :description)))
    (cond
     ((eq kind 'pipeline)
      (unless (gitlab-pipeline-job-id-at-point)
        (gitlab-org--store-buffer type mode description)))
     ((eq kind 'job)
      (if-let* ((id (gitlab-pipeline-job-id-at-point)))
          (let ((name (get-text-property (point) 'gitlab-job-name)))
            (org-link-store-props
             :type type
             :link (gitlab-org--link
                    type (gitlab-data-id-string id))
             :description (if name
                              (format "Job %s (%s)" id name)
                            (format description id))))
        (gitlab-org--store-buffer type mode description)))
     (t (gitlab-org--store-buffer type mode description)))))

(dolist (entry gitlab--kind-descriptors)
  (let* ((kind (car entry))
         (type (gitlab--kind-link-type kind)))
    (when type
      (org-link-set-parameters
       type
       :follow (lambda (path _prefix)
                 (gitlab-org--open kind path))
       :store (lambda () (gitlab-org--store-kind kind))
       :export (lambda (path description backend)
                 (gitlab-org--export type path description backend))))))

(provide 'ol-gitlab)

;;; ol-gitlab.el ends here
