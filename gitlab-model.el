;;; gitlab-model.el --- GitLab domain objects -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy <danielnagy@posteo.de>
;; Version: 0.1.0
;; Keywords: tools, convenience
;; URL: https://github.com/nagy/emacs-gitlab-modes

;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.
;;
;; You should have received a copy of the GNU Affero General Public
;; License along with this program.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; The domain model of the package.  The data layer builds one of these
;; objects from each decoded GitLab answer, normalizes its known facts
;; once at that seam, and keeps the original alist in a `raw' slot, so
;; unknown fields, field order and JSON export stay intact.
;;
;; The model also owns the derived facts that the display layer and the
;; local Git layer share: status and transitional/settled state, merge
;; request draft/conflict/head facts, sorted pipeline jobs and job
;; lookup, and work item type.  It holds no face, buffer or process
;; code, so it loads below both the data layer and the display layer.
;;
;; The JSON field helpers (`gitlab-data-field',
;; `gitlab-data-field-string', `gitlab-data-set-field' and
;; `gitlab-data-id-string') live here, because the constructors use
;; them and the transport keeps using them on raw answers.  `:false'
;; is JSON false, nil is JSON null, and the helpers keep that
;; difference when they return raw values.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(require 'gitlab-error)

(defcustom gitlab-transitional-states
  '("created" "waiting_for_resource" "preparing" "pending" "running"
    "scheduled")
  "Status values that still change without user action.
A display buffer with one of these values polls faster than a
buffer with a final status.  The comparison ignores case."
  :type '(repeat string)
  :group 'gitlab)

;;; Raw field access

(defun gitlab-data-alist-p (value)
  "Return non-nil when VALUE is a non-empty alist.
A JSON object decodes to an alist with symbol keys.  A JSON array
of objects is a list of alists, not an alist."
  (declare (pure t) (side-effect-free t))
  (and (consp value)
       (consp (car value))
       (not (consp (caar value)))))

(defun gitlab-data-field (name data &optional default)
  "Return field NAME of the decoded JSON object DATA.
NAME is a string or a symbol, compared as a symbol.  Return
DEFAULT when DATA has no such field.  Nested objects stay
alists; call this function again to read them."
  (declare (side-effect-free t))
  (let* ((key (if (symbolp name) name (intern name)))
         (pair (and (consp data) (assq key data))))
    (if pair (cdr pair) default)))

(defun gitlab-data-set-field (name data value)
  "Set field NAME of the decoded JSON object DATA to VALUE.
Return DATA.  A missing field is appended."
  (let* ((key (if (symbolp name) name (intern name)))
         (pair (and (consp data) (assq key data))))
    (if pair
        (setcdr pair value)
      (setq data (nconc data (list (cons key value))))))
  data)

(defun gitlab-model--text (value)
  "Return scalar VALUE as text, or nil for JSON null."
  (declare (pure t) (side-effect-free t))
  (cond
   ((null value) nil)
   ((stringp value) value)
   ((numberp value) (number-to-string value))
   ((eq value :false) "false")
   ((eq value t) "true")
   (t (format "%s" value))))

(defun gitlab-data-field-string (name data &optional default)
  "Return field NAME of DATA as a string.
A nil field returns DEFAULT, which defaults to the empty string."
  (declare (side-effect-free t))
  (or (gitlab-model--text (gitlab-data-field name data))
      default
      ""))

(defun gitlab-data-id-string (id)
  "Return ID as a string suitable for a glab argument.
ID is a number, a string or a symbol."
  (declare (pure t) (side-effect-free t))
  (cond
   ((stringp id) id)
   ((numberp id) (number-to-string id))
   (t (format "%s" id))))

(defun gitlab-model--bool (value)
  "Return VALUE as a boolean, reading `:false' as false."
  (declare (pure t) (side-effect-free t))
  (and value (not (eq value :false))))

(defun gitlab-model--bool-field (name data)
  "Return field NAME of DATA as a boolean."
  (declare (side-effect-free t))
  (gitlab-model--bool (gitlab-data-field name data)))

(defun gitlab-model--id-field (name data)
  "Return field NAME of DATA as an ID string, or nil."
  (declare (side-effect-free t))
  (when-let* ((value (gitlab-data-field name data)))
    (gitlab-data-id-string value)))

(defun gitlab-model--text-field (name data)
  "Return field NAME of DATA as text, or nil."
  (declare (side-effect-free t))
  (gitlab-model--text (gitlab-data-field name data)))

(defun gitlab-model--text-field-or-empty (name data)
  "Return field NAME of DATA as text, or the empty string."
  (declare (side-effect-free t))
  (or (gitlab-model--text-field name data) ""))

(defun gitlab-model--nonempty-string (value)
  "Return VALUE when it is a non-empty string, or nil."
  (declare (pure t) (side-effect-free t))
  (and (stringp value) (not (string-empty-p value)) value))

(defun gitlab-model--text-list (value)
  "Return VALUE as a list of strings, or nil."
  (declare (side-effect-free t))
  (when (listp value)
    (delq nil (mapcar #'gitlab-model--text value))))

;;; Users and nested references

(cl-defstruct (gitlab-user (:constructor gitlab-user-create))
  "A GitLab user in an author, assignee or reviewer field.
ID, USERNAME and NAME are the identity fields, and RAW is the
original decoded alist."
  id username name raw)

(defun gitlab-user-from-json (data)
  "Return DATA as a `gitlab-user', or nil without DATA.
DATA may be an already built object, a decoded alist or a plain
name string."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-user-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-user-create
     :id (gitlab-model--id-field "id" data)
     :username (gitlab-model--text-field "username" data)
     :name (gitlab-model--text-field "name" data)
     :raw data))
   ((stringp data)
    (gitlab-user-create :name data))
   (t nil)))

(defun gitlab-model--users (value)
  "Return VALUE as a list of `gitlab-user' objects, or nil."
  (declare (side-effect-free t))
  (cond
   ((null value) nil)
   ((gitlab-data-alist-p value)
    (list (gitlab-user-from-json value)))
   ((listp value)
    (delq nil (mapcar #'gitlab-user-from-json value)))
   (t nil)))

(cl-defstruct (gitlab-pipeline-ref (:constructor gitlab-pipeline-ref-create))
  "Reference to a pipeline from a merge request or a job.
ID, IID, STATUS, REF, SHA, NAME and WEB-URL are normalized fields,
and RAW is the original decoded alist."
  id iid status ref sha name web-url raw)

(defun gitlab-pipeline-ref-from-json (data)
  "Return DATA as a `gitlab-pipeline-ref', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-pipeline-ref-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-pipeline-ref-create
     :id (gitlab-model--id-field "id" data)
     :iid (gitlab-model--id-field "iid" data)
     :status (gitlab-model--text-field-or-empty "status" data)
     :ref (gitlab-model--text-field "ref" data)
     :sha (gitlab-model--text-field "sha" data)
     :name (gitlab-model--text-field "name" data)
     :web-url (gitlab-model--text-field "web_url" data)
     :raw data))
   (t nil)))

(cl-defstruct (gitlab-diff-refs (:constructor gitlab-diff-refs-create))
  "Commit references of a merge request diff.
BASE-SHA, HEAD-SHA and START-SHA are normalized strings, and RAW
is the original decoded alist."
  base-sha head-sha start-sha raw)

(defun gitlab-diff-refs-from-json (data)
  "Return DATA as a `gitlab-diff-refs', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-diff-refs-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-diff-refs-create
     :base-sha (gitlab-model--text-field "base_sha" data)
     :head-sha (gitlab-model--text-field "head_sha" data)
     :start-sha (gitlab-model--text-field "start_sha" data)
     :raw data))
   (t nil)))

;;; Merge requests

(cl-defstruct (gitlab-merge-request
               (:constructor gitlab-merge-request-create))
  "A GitLab merge request.
The normalized fields hold the common facts of a list or detail
answer; RAW keeps the original alist for unknown fields and field
order."
  id iid title state description draft author assignees reviewers labels
  source-branch target-branch created-at updated-at web-url sha head-sha
  diff-refs pipeline head-pipeline has-conflicts merge-status raw)

(defun gitlab-merge-request-from-json (data)
  "Return DATA as a `gitlab-merge-request', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-merge-request-p data) data)
   ((gitlab-data-alist-p data)
    (let* ((diff (gitlab-diff-refs-from-json
                  (gitlab-data-field "diff_refs" data)))
           (sha (gitlab-model--text-field "sha" data))
           (head (or (gitlab-model--nonempty-string
                      (and diff (gitlab-diff-refs-head-sha diff)))
                     (gitlab-model--nonempty-string sha))))
      (gitlab-merge-request-create
       :id (gitlab-model--id-field "id" data)
       :iid (gitlab-model--id-field "iid" data)
       :title (gitlab-model--text-field-or-empty "title" data)
       :state (gitlab-model--text-field-or-empty "state" data)
       :description (gitlab-model--text-field "description" data)
       :draft (gitlab-model--bool-field "draft" data)
       :author (gitlab-user-from-json
                (gitlab-data-field "author" data))
       :assignees (gitlab-model--users
                   (gitlab-data-field "assignees" data))
       :reviewers (gitlab-model--users
                   (gitlab-data-field "reviewers" data))
       :labels (gitlab-model--text-list
                (gitlab-data-field "labels" data))
       :source-branch (gitlab-model--text-field-or-empty
                       "source_branch" data)
       :target-branch (gitlab-model--text-field-or-empty
                       "target_branch" data)
       :created-at (gitlab-model--text-field "created_at" data)
       :updated-at (gitlab-model--text-field "updated_at" data)
       :web-url (gitlab-model--text-field "web_url" data)
       :sha sha
       :head-sha head
       :diff-refs diff
       :pipeline (gitlab-pipeline-ref-from-json
                  (gitlab-data-field "pipeline" data))
       :head-pipeline (gitlab-pipeline-ref-from-json
                       (gitlab-data-field "head_pipeline" data))
       :has-conflicts (gitlab-model--bool-field "has_conflicts" data)
       :merge-status (gitlab-model--text-field-or-empty
                      "merge_status" data)
       :raw data)))
   (t nil)))

(defun gitlab-merge-request-draft-p (object)
  "Return non-nil when merge request OBJECT is a draft."
  (when-let* ((request (gitlab-merge-request-from-json object)))
    (gitlab-merge-request-draft request)))

(defun gitlab-merge-request-conflict-p (object)
  "Return non-nil when merge request OBJECT has a merge conflict.
A conflict flag or the recheck merge status counts."
  (when-let* ((request (gitlab-merge-request-from-json object)))
    (or (gitlab-merge-request-has-conflicts request)
        (equal "cannot_be_merged_recheck"
               (gitlab-merge-request-merge-status request)))))

;;; Work items

(cl-defstruct (gitlab-work-item (:constructor gitlab-work-item-create))
  "A GitLab work item.
The normalized fields hold the common facts of a list or detail
answer; RAW keeps the original alist for unknown fields and field
order."
  id iid title state issue-type description author assignees labels
  created-at updated-at web-url raw)

(defun gitlab-work-item-from-json (data)
  "Return DATA as a `gitlab-work-item', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-work-item-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-work-item-create
     :id (gitlab-model--id-field "id" data)
     :iid (gitlab-model--id-field "iid" data)
     :title (gitlab-model--text-field-or-empty "title" data)
     :state (gitlab-model--text-field-or-empty "state" data)
     :issue-type (gitlab-model--text-field-or-empty
                  "issue_type" data)
     :description (gitlab-model--text-field "description" data)
     :author (gitlab-user-from-json
              (gitlab-data-field "author" data))
     :assignees (gitlab-model--users
                 (gitlab-data-field "assignees" data))
     :labels (gitlab-model--text-list
              (gitlab-data-field "labels" data))
     :created-at (gitlab-model--text-field "created_at" data)
     :updated-at (gitlab-model--text-field "updated_at" data)
     :web-url (gitlab-model--text-field "web_url" data)
     :raw data))
   (t nil)))

(defun gitlab-work-item-type (object)
  "Return the issue type of work item OBJECT."
  (when-let* ((item (gitlab-work-item-from-json object)))
    (gitlab-work-item-issue-type item)))

;;; Jobs and pipelines

(cl-defstruct (gitlab-job (:constructor gitlab-job-create))
  "A GitLab CI job.
The normalized fields hold the job facts; RAW keeps the original
alist for unknown fields."
  id name stage status ref duration queued-duration started-at finished-at
  created-at allow-failure web-url pipeline raw)

(defun gitlab-job-from-json (data)
  "Return DATA as a `gitlab-job', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-job-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-job-create
     :id (gitlab-model--id-field "id" data)
     :name (gitlab-model--text-field-or-empty "name" data)
     :stage (gitlab-model--text-field-or-empty "stage" data)
     :status (gitlab-model--text-field-or-empty "status" data)
     :ref (gitlab-model--text-field "ref" data)
     :duration (gitlab-data-field "duration" data)
     :queued-duration (gitlab-data-field "queued_duration" data)
     :started-at (gitlab-model--text-field "started_at" data)
     :finished-at (gitlab-model--text-field "finished_at" data)
     :created-at (gitlab-model--text-field "created_at" data)
     :allow-failure (gitlab-model--bool-field "allow_failure" data)
     :web-url (gitlab-model--text-field "web_url" data)
     :pipeline (gitlab-pipeline-ref-from-json
                (gitlab-data-field "pipeline" data))
     :raw data))
   (t nil)))

(defun gitlab-job-list-sorted (jobs)
  "Return JOBS sorted by job ID, oldest first.
GitLab answers jobs newest first, and job IDs grow with creation
time.  The sort works on a copy."
  (declare (pure t) (side-effect-free t))
  (sort (copy-sequence jobs)
        (lambda (first second)
          (< (string-to-number (or (gitlab-job-id first) ""))
             (string-to-number (or (gitlab-job-id second) ""))))))

(defun gitlab-job-list-from-json (data)
  "Return DATA as a list of `gitlab-job' objects, oldest first."
  (declare (side-effect-free t))
  (when (listp data)
    (gitlab-job-list-sorted
     (delq nil (mapcar #'gitlab-job-from-json data)))))

(cl-defstruct (gitlab-pipeline (:constructor gitlab-pipeline-create))
  "A GitLab pipeline.
JOB-LIST holds the normalized `gitlab-job' objects oldest first;
RAW keeps the original alist for unknown fields and field order."
  id status ref tag source created-at updated-at web-url job-list raw)

(defun gitlab-pipeline-from-json (data)
  "Return DATA as a `gitlab-pipeline', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-pipeline-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-pipeline-create
     :id (gitlab-model--id-field "id" data)
     :status (gitlab-model--text-field-or-empty "status" data)
     :ref (gitlab-model--text-field-or-empty "ref" data)
     :tag (gitlab-model--bool-field "tag" data)
     :source (gitlab-model--text-field-or-empty "source" data)
     :created-at (gitlab-model--text-field "created_at" data)
     :updated-at (gitlab-model--text-field "updated_at" data)
     :web-url (gitlab-model--text-field "web_url" data)
     :job-list (gitlab-job-list-from-json
                (gitlab-data-field "jobs" data))
     :raw data))
   (t nil)))

(defun gitlab-pipeline-job (pipeline job-id)
  "Return the job of PIPELINE with JOB-ID, or nil."
  (when-let* ((pipeline (gitlab-pipeline-from-json pipeline))
              (id (gitlab-data-id-string job-id)))
    (cl-find-if (lambda (job)
                  (equal id (gitlab-job-id job)))
                (gitlab-pipeline-job-list pipeline))))

;;; Notes and commits

(cl-defstruct (gitlab-note (:constructor gitlab-note-create))
  "A note of a merge request.
RAW keeps the original decoded alist for unknown fields."
  id author created-at system body raw)

(defun gitlab-note-from-json (data)
  "Return DATA as a `gitlab-note', or nil without DATA."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-note-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-note-create
     :id (gitlab-model--id-field "id" data)
     :author (gitlab-user-from-json
              (gitlab-data-field "author" data))
     :created-at (gitlab-model--text-field "created_at" data)
     :system (gitlab-model--bool-field "system" data)
     :body (gitlab-model--text-field-or-empty "body" data)
     :raw data))
   (t nil)))

(defun gitlab-note-list-from-json (data)
  "Return DATA as a list of `gitlab-note' objects."
  (declare (side-effect-free t))
  (when (listp data)
    (delq nil (mapcar #'gitlab-note-from-json data))))

(cl-defstruct (gitlab-commit (:constructor gitlab-commit-create))
  "A local Git commit of a merge request.
RAW keeps the original entry for unknown fields."
  sha short author date subject raw)

(defun gitlab-commit-from-alist (data)
  "Return DATA as a `gitlab-commit', or nil without DATA.
DATA is a decoded alist from `gitlab-git' or an existing object."
  (declare (side-effect-free t))
  (cond
   ((null data) nil)
   ((gitlab-commit-p data) data)
   ((gitlab-data-alist-p data)
    (gitlab-commit-create
     :sha (gitlab-model--text-field "sha" data)
     :short (gitlab-model--text-field "short" data)
     :author (gitlab-model--text-field "author" data)
     :date (gitlab-model--text-field "date" data)
     :subject (gitlab-model--text-field-or-empty "subject" data)
     :raw data))
   (t nil)))

;;; Shared object facts

(cl-defgeneric gitlab-object-raw (object)
  "Return OBJECT as its raw decoded data.")

(cl-defmethod gitlab-object-raw ((object t))
  "Return OBJECT unchanged."
  object)

(cl-defmethod gitlab-object-raw ((object gitlab-user))
  "Return the raw answer of OBJECT."
  (gitlab-user-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-pipeline-ref))
  "Return the raw answer of OBJECT."
  (gitlab-pipeline-ref-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-diff-refs))
  "Return the raw answer of OBJECT."
  (gitlab-diff-refs-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-merge-request))
  "Return the raw answer of OBJECT."
  (gitlab-merge-request-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-work-item))
  "Return the raw answer of OBJECT."
  (gitlab-work-item-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-job))
  "Return the raw answer of OBJECT."
  (gitlab-job-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-pipeline))
  "Return the raw answer of OBJECT."
  (gitlab-pipeline-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-note))
  "Return the raw answer of OBJECT."
  (gitlab-note-raw object))

(cl-defmethod gitlab-object-raw ((object gitlab-commit))
  "Return the raw answer of OBJECT."
  (gitlab-commit-raw object))

(defun gitlab-model-object-p (object)
  "Return non-nil when OBJECT is a domain model object."
  (declare (pure t) (side-effect-free t))
  (or (gitlab-user-p object)
      (gitlab-pipeline-ref-p object)
      (gitlab-diff-refs-p object)
      (gitlab-merge-request-p object)
      (gitlab-work-item-p object)
      (gitlab-job-p object)
      (gitlab-pipeline-p object)
      (gitlab-note-p object)
      (gitlab-commit-p object)))

(cl-defgeneric gitlab-object-web-url (object)
  "Return the web URL of OBJECT, or nil.")

(cl-defmethod gitlab-object-web-url ((object t))
  "Return the web URL of raw answer OBJECT."
  (let ((raw (gitlab-object-raw object)))
    (and (gitlab-data-alist-p raw)
         (gitlab-model--text-field "web_url" raw))))

(cl-defmethod gitlab-object-web-url ((object gitlab-pipeline-ref))
  "Return the web URL of OBJECT."
  (gitlab-pipeline-ref-web-url object))

(cl-defmethod gitlab-object-web-url ((object gitlab-merge-request))
  "Return the web URL of OBJECT."
  (gitlab-merge-request-web-url object))

(cl-defmethod gitlab-object-web-url ((object gitlab-work-item))
  "Return the web URL of OBJECT."
  (gitlab-work-item-web-url object))

(cl-defmethod gitlab-object-web-url ((object gitlab-job))
  "Return the web URL of OBJECT."
  (gitlab-job-web-url object))

(cl-defmethod gitlab-object-web-url ((object gitlab-pipeline))
  "Return the web URL of OBJECT."
  (gitlab-pipeline-web-url object))

(cl-defgeneric gitlab-object-status (object)
  "Return the status or state text of OBJECT, or nil.")

(defun gitlab-object-id (kind object)
  "Return the ID of KIND for OBJECT."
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
     (_ (format "%s" object)))))

(cl-defmethod gitlab-object-status ((object t))
  "Return the status of raw answer OBJECT, or nil."
  (let ((raw (gitlab-object-raw object)))
    (and (gitlab-data-alist-p raw)
         (gitlab-model--text-field "status" raw))))

(cl-defmethod gitlab-object-status ((object gitlab-pipeline-ref))
  "Return the status of OBJECT."
  (gitlab-pipeline-ref-status object))

(cl-defmethod gitlab-object-status ((object gitlab-merge-request))
  "Return the state of OBJECT."
  (gitlab-merge-request-state object))

(cl-defmethod gitlab-object-status ((object gitlab-work-item))
  "Return the state of OBJECT."
  (gitlab-work-item-state object))

(cl-defmethod gitlab-object-status ((object gitlab-job))
  "Return the status of OBJECT."
  (gitlab-job-status object))

(cl-defmethod gitlab-object-status ((object gitlab-pipeline))
  "Return the status of OBJECT."
  (gitlab-pipeline-status object))

(defun gitlab-transitional-state-p (state)
  "Return non-nil when STATE still changes without user action."
  (declare (side-effect-free t))
  (and (stringp state)
       (cl-some (lambda (name) (string-equal-ignore-case name state))
                gitlab-transitional-states)))

(defun gitlab-final-state-p (state)
  "Return non-nil when STATE cannot change without a user action."
  (declare (side-effect-free t))
  (and (stringp state)
       (not (gitlab-transitional-state-p state))))

(cl-defgeneric gitlab-object-transitional-p (object)
  "Return non-nil when OBJECT still changes without user action.")

(cl-defmethod gitlab-object-transitional-p ((object t))
  "Return non-nil when OBJECT has a transitional status."
  (gitlab-transitional-state-p (gitlab-object-status object)))

(cl-defgeneric gitlab-object-settled-p (object)
  "Return non-nil when OBJECT needs no automatic polling.")

(cl-defmethod gitlab-object-settled-p ((object t))
  "Return non-nil when OBJECT has a final status."
  (gitlab-final-state-p (gitlab-object-status object)))

(cl-defmethod gitlab-object-settled-p ((object gitlab-pipeline))
  "Return non-nil when OBJECT and all its jobs have final statuses."
  (and (gitlab-final-state-p (gitlab-pipeline-status object))
       (cl-every #'gitlab-object-settled-p
                 (gitlab-pipeline-job-list object))))

(provide 'gitlab-model)

;;; gitlab-model.el ends here
