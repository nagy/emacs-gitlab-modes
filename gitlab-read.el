;;; gitlab-read.el --- Completing read of GitLab IDs -*- lexical-binding: t; -*-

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

;; ID completion for the display commands.  The functions read the
;; cached lists of gitlab-data.el, so repeated prompts during one
;; session do not start one glab process each.  The cache expires
;; after `gitlab-cache-ttl' seconds.
;;
;; A prompt always accepts an ID typed by hand.  Completion is a
;; convenience, not a requirement, so a project whose list is too
;; large to fetch still works.
;;
;; Every prompt announces a completion category and an annotation
;; function, so a completion UI that reads the metadata of
;; `completion-extra-properties' shows the title of a merge request,
;; the status of a pipeline or the name of a job beside its ID.
;; Marginalia, Embark and `completion-category-overrides' therefore
;; treat one kind of object as one kind of object.
;;
;; `gitlab-read-repository' is the other direction: it reads the project
;; itself, for a directory that names no project.  It completes from
;; `gitlab-repositories', the projects of this session, and from the
;; project of the current directory, and it answers in the PATH or
;; PATH@HOST spelling.
;;
;; A merge request candidate is !IID, a work item candidate %IID, a
;; pipeline candidate #ID and a job candidate the plain job ID.  The
;; identifier candidates sort by their number, so #1000 follows #999.
;; Each prompt names its own history, such as
;; `gitlab-read-merge-request-history' and
;; `gitlab-read-repository-history', so `savehist-mode' restores the
;; answers of one session in the next one.
;;
;; Every resource prompt is a `list-collection' from
;; `list-mode-collection'.  The kind descriptor holds the cached row
;; source, label, annotation, number sort, raw input resolution and
;; display visit, so a kind's display command and list commands share
;; one declaration.  The job prompt builds its collection over the
;; jobs of the pipeline that its first prompt chose.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'list-mode-collection)
(require 'gitlab-data)
(require 'gitlab-git)

(defvar gitlab-read-repository-history nil
  "History of the repository prompts.")

(defvar gitlab-read-merge-request-history nil
  "History of the merge request prompts.")

(defvar gitlab-read-work-item-history nil
  "History of the work item prompts.")

(defvar gitlab-read-pipeline-history nil
  "History of the pipeline prompts.")

(defvar gitlab-read-job-history nil
  "History of the job prompts.")

;;;###autoload
(defun gitlab-read-repository (&optional prompt)
  "Read a GitLab project and return it as PATH or PATH@HOST.
PROMPT defaults to \"Repository: \".  Completion offers the
projects that this session displayed, from `gitlab-repositories',
and the project of the current directory, which is also the
default answer.  A project of another instance reads PATH@HOST, so
one prompt reaches every instance the user can authenticate to.
The candidate of the current directory carries a mark, and the
prompt keeps the order of the list, because the project of the
current directory comes first."
  (let* ((current (gitlab-git-context))
         (candidates (delete-dups (delq nil (cons current gitlab-repositories))))
         (completion-extra-properties
          (list :category 'gitlab-repository
                :annotation-function
                (lambda (candidate)
                  (when (equal candidate current) "  (current)"))
                :display-sort-function #'identity))
         (input (completing-read (or prompt "Repository: ")
                                 candidates nil nil nil
                                 'gitlab-read-repository-history
                                 current)))
    (gitlab-cli-repository-normalize input)))

(defvar gitlab-read-group-history nil
  "History of the group prompts.")

;;;###autoload
(defun gitlab-read-group (&optional prompt current)
  "Read a GitLab group and return it as PATH or PATH@HOST.
PROMPT defaults to \"Group: \".  CURRENT names the group of the
calling buffer, so a group buffer offers its own group.  The prompt
accepts a group path, a PATH@HOST string and a group URL such as
https://HOST/groups/PATH, so a link pasted from a browser works.
Without CURRENT, the default comes from the namespace of the project
of the current directory.  Completion offers the namespaces of the
projects that this session displayed, in the PATH or PATH@HOST
spelling, so a group of another instance stays reachable.  No
request starts before the list fetch."
  (let* ((parent (unless current
                   (gitlab-read--namespace (gitlab-git-context))))
         (default (or current parent))
         (candidates (delete-dups
                      (delq nil
                            (cons default
                                  (mapcar #'gitlab-read--namespace
                                          gitlab-repositories)))))
         (completion-extra-properties
          (list :category 'gitlab-group
                :annotation-function
                (lambda (candidate)
                  (when (equal candidate default) "  (current)"))
                :display-sort-function #'identity))
         (input (completing-read (or prompt "Group: ")
                                 candidates nil nil nil
                                 'gitlab-read-group-history
                                 default)))
    (gitlab-read--group-text input)))

(defun gitlab-read--namespace (context)
  "Return the group namespace of CONTEXT, or nil.
The function drops the last path segment and keeps the instance, so
group/sub/project answers group/sub@host."
  (declare (side-effect-free t))
  (when-let* ((split (gitlab-cli-repository-split context))
              (path (cdr split))
              (position (cl-search "/" path :from-end t)))
    (let ((namespace (substring path 0 position)))
      (if (car split)
          (format "%s@%s" namespace (car split))
        namespace))))

(defun gitlab-read--group-text (text)
  "Return TEXT as a group context in PATH or PATH@HOST form.
The function accepts a path, a PATH@HOST string, a group URL such
as https://HOST/groups/PATH, and the same URL behind a page of the
group."
  (let* ((text (string-trim (or text "")))
         (url (and (string-match
                    "\\`\\(?:https?://\\)?\\([^/]+\\)/groups/\\(.+\\)\\'"
                    text)
                   (cons (match-string 1 text) (match-string 2 text)))))
    (if url
        (let ((host (car url))
              (path (cdr url)))
          (when (string-match "/-/\\|[?#]" path)
            (setq path (substring path 0 (match-beginning 0))))
          (gitlab-cli-repository-normalize
           (format "%s@%s" (string-trim path "/+" "/+") host)))
      (gitlab-cli-repository-normalize text))))

(defun gitlab-read--strip (text prefixes)
  "Return TEXT without a leading character from PREFIXES."
  (declare (pure t) (side-effect-free t))
  (let ((text (string-trim (or text ""))))
    (while (and (> (length text) 1)
                (memq (aref text 0) prefixes))
      (setq text (substring text 1)))
    text))

(defun gitlab-read--number (candidate)
  "Return the number that CANDIDATE names, or 0."
  (declare (pure t) (side-effect-free t))
  (string-to-number (replace-regexp-in-string "[^0-9]" "" candidate)))

(defun gitlab-read--sort-by-number (candidates)
  "Return CANDIDATES in the order of the number that each one names.
The sort orders a typed identifier list by ID and not by the first
character of the text."
  (sort (copy-sequence candidates)
        (lambda (left right)
          (< (gitlab-read--number left)
             (gitlab-read--number right)))))

(defun gitlab-read--merge-request-rows (_context)
  "Return the cached merge requests for completion."
  (gitlab-merge-request-list-cached))

(defun gitlab-read--work-item-rows (_context)
  "Return the cached work items for completion."
  (gitlab-work-item-list-cached))

(defun gitlab-read--pipeline-rows (_context)
  "Return the cached pipelines for completion."
  (gitlab-pipeline-list-cached))

(defun gitlab-read--merge-request-annotation (object)
  "Return the completion annotation of merge request OBJECT."
  (let ((object (gitlab-merge-request-from-json object)))
    (format "  %s  [%s]"
            (gitlab-merge-request-title object)
            (gitlab-merge-request-state object))))

(defun gitlab-read--work-item-annotation (object)
  "Return the completion annotation of work item OBJECT."
  (let ((object (gitlab-work-item-from-json object)))
    (format "  %s  [%s]"
            (gitlab-work-item-title object)
            (gitlab-work-item-state object))))

(defun gitlab-read--pipeline-annotation (object)
  "Return the completion annotation of pipeline OBJECT."
  (let ((object (gitlab-pipeline-from-json object)))
    (format "  %s  %s"
            (gitlab-pipeline-status object)
            (gitlab-pipeline-ref object))))

(defun gitlab-read--job-annotation (object)
  "Return the completion annotation of job OBJECT."
  (let ((object (gitlab-job-from-json object)))
    (format "  %s  %s  %s"
            (gitlab-job-name object)
            (gitlab-job-stage object)
            (gitlab-job-status object))))

(defconst gitlab-read--kinds
  '((merge-request
     :sigil "!"
     :category gitlab-merge-request
     :history gitlab-read-merge-request-history
     :rows gitlab-read--merge-request-rows
     :annotation gitlab-read--merge-request-annotation
     :display gitlab-display-merge-request)
    (work-item
     :sigil "%"
     :category gitlab-work-item
     :history gitlab-read-work-item-history
     :rows gitlab-read--work-item-rows
     :annotation gitlab-read--work-item-annotation
     :display gitlab-display-work-item)
    (pipeline
     :sigil "#"
     :category gitlab-pipeline
     :history gitlab-read-pipeline-history
     :rows gitlab-read--pipeline-rows
     :annotation gitlab-read--pipeline-annotation
     :display gitlab-display-pipeline)
    (job
     :sigil ""
     :category gitlab-job
     :history gitlab-read-job-history
     :rows nil
     :annotation gitlab-read--job-annotation
     :display gitlab-display-job-log))
  "Completion declaration of each GitLab object kind.
The table names the sigil, the completion category and history,
the cached row source, the annotation function and the display
command of a kind.")

(defun gitlab-read--kind-spec (kind)
  "Return the completion declaration of KIND."
  (or (alist-get kind gitlab-read--kinds)
      (user-error "Unknown GitLab kind: %S" kind)))

(defun gitlab-read--object-id (kind object)
  "Return the ID of KIND OBJECT."
  (gitlab-data-id-string
   (pcase kind
     ('merge-request
      (gitlab-merge-request-iid
       (gitlab-merge-request-from-json object)))
     ('work-item
      (gitlab-work-item-iid (gitlab-work-item-from-json object)))
     ('pipeline
      (gitlab-pipeline-id (gitlab-pipeline-from-json object)))
     ('job
      (gitlab-job-id (gitlab-job-from-json object)))
     (_ (user-error "Unknown GitLab kind: %S" kind)))))

(defun gitlab-read--object-label (kind object)
  "Return the completion label of KIND OBJECT."
  (let ((spec (gitlab-read--kind-spec kind)))
    (format "%s%s"
            (plist-get spec :sigil)
            (gitlab-read--object-id kind object))))

(defun gitlab-read--collection (kind &optional open rows)
  "Return the `list-collection' of GitLab KIND.
OPEN, when non-nil, opens the list table of KIND for a context
plist.  ROWS, when non-nil, replaces the cached row source, as the
job prompt fetches the jobs of one pipeline."
  (let* ((spec (gitlab-read--kind-spec kind))
         (source (or rows (plist-get spec :rows)))
         (annotation (plist-get spec :annotation)))
    (unless (functionp source)
      (user-error "GitLab %s has no row source" kind))
    (list-collection-create
     :name (intern (format "GitLab %s" kind))
     :category (plist-get spec :category)
     :history (plist-get spec :history)
     :rows source
     :label (lambda (row _context)
              (gitlab-read--object-label kind row))
     :annotation (lambda (row _context)
                   (funcall annotation row))
     :sort #'gitlab-read--sort-by-number
     :resolve (lambda (input _context)
                (gitlab-read--strip input '(?! ?# ?& ?%)))
     :visit (lambda (row _context)
              (funcall (plist-get spec :display)
                       (if (stringp row)
                           row
                         (gitlab-read--object-id kind row))))
     :open open)))

(defun gitlab-read--read-id (kind prompt &optional collection)
  "Read the ID of GitLab KIND with completion.
PROMPT names the prompt, and COLLECTION, when non-nil, supplies the
rows instead of the cached list of KIND."
  (let* ((collection (or collection (gitlab-read--collection kind)))
         (row (list-collection-read-row collection prompt)))
    (if (stringp row)
        row
      (gitlab-read--object-id kind row))))

;;;###autoload
(defun gitlab-read-merge-request-iid (&optional prompt)
  "Read a merge request IID, completing from the cached list.
PROMPT defaults to \"Merge request: \".  A typed ID wins when the
list holds no matching candidate.  A candidate is the whole !IID,
and its annotation holds the title and the state."
  (gitlab-read--read-id 'merge-request (or prompt "Merge request: ")))

;;;###autoload
(defun gitlab-read-work-item-iid (&optional prompt)
  "Read a work item IID, completing from the cached list.
PROMPT defaults to \"Work item: \".  A typed ID wins when the list
holds no matching candidate.  A candidate is the whole %IID, and
its annotation holds the title and the state."
  (gitlab-read--read-id 'work-item (or prompt "Work item: ")))

;;;###autoload
(defun gitlab-read-pipeline-id (&optional prompt)
  "Read a pipeline ID, completing from the cached list.
PROMPT defaults to \"Pipeline: \".  A typed ID wins when the list
holds no matching candidate.  A candidate is the whole #ID, and
its annotation holds the status and the ref."
  (gitlab-read--read-id 'pipeline (or prompt "Pipeline: ")))

;;;###autoload
(defun gitlab-read-job-id (&optional prompt)
  "Read a job ID from a pipeline, completing from the jobs list.
PROMPT defaults to \"Job: \".  The function first reads a
pipeline through `gitlab-read-pipeline-id', then completes over
its jobs.  A typed ID wins when the jobs list holds no matching
candidate.  A candidate is the job ID, and its annotation holds
the name, the stage and the status."
  (let* ((pipeline-id (gitlab-read-pipeline-id "Pipeline of the job: "))
         (data (gitlab-pipeline-show pipeline-id))
         (jobs (gitlab-pipeline-job-list
                (gitlab-pipeline-from-json data)))
         (collection
          (gitlab-read--collection
           'job nil
           (lambda (_context) jobs))))
    (gitlab-read--read-id 'job (or prompt "Job: ") collection)))

(provide 'gitlab-read)

;;; gitlab-read.el ends here
