;;; gitlab-model-test.el --- Tests of the GitLab domain model -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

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

;; Unit tests of the normalized GitLab domain objects and their
;; derived facts.  The tests use decoded alists directly, so they do
;; not start glab and need no fixture process.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gitlab-model)

(ert-deftest gitlab-model-merge-request-from-json ()
  "A merge request normalizes its nested fields and keeps its raw answer."
  (let* ((raw '((id . 101)
                (iid . 12)
                (title . "Fix")
                (state . "opened")
                (draft . :false)
                (has_conflicts . t)
                (merge_status . "can_be_merged")
                (source_branch . "feature")
                (target_branch . "main")
                (author (id . 201) (username . "alice") (name . "Alice"))
                (labels . ("UX" "backend"))
                (updated_at . "2026-10-31T20:57:30.763Z")
                (web_url . "https://gitlab.example/g/p/-/merge_requests/12")
                (diff_refs (base_sha . "base")
                           (head_sha . "head")
                           (start_sha . "start"))
                (pipeline (id . 1001) (status . "success"))
                (unknown_field . "kept")))
         (request (gitlab-merge-request-from-json raw)))
    (should (gitlab-merge-request-p request))
    (should (equal "101" (gitlab-merge-request-id request)))
    (should (equal "12" (gitlab-merge-request-iid request)))
    (should (equal "Fix" (gitlab-merge-request-title request)))
    (should (equal "feature" (gitlab-merge-request-source-branch request)))
    (should (equal "main" (gitlab-merge-request-target-branch request)))
    (should (equal '("UX" "backend")
                   (gitlab-merge-request-labels request)))
    (should (equal "alice"
                   (gitlab-user-username
                    (gitlab-merge-request-author request))))
    (should-not (gitlab-merge-request-draft-p request))
    (should (gitlab-merge-request-conflict-p request))
    (should (equal "head" (gitlab-merge-request-head-sha request)))
    (should (gitlab-diff-refs-p (gitlab-merge-request-diff-refs request)))
    (should (equal "base"
                   (gitlab-diff-refs-base-sha
                    (gitlab-merge-request-diff-refs request))))
    (should (gitlab-pipeline-ref-p (gitlab-merge-request-pipeline request)))
    (should (equal "1001"
                   (gitlab-pipeline-ref-id
                    (gitlab-merge-request-pipeline request))))
    (should (eq raw (gitlab-object-raw request)))
    (should (equal "kept" (gitlab-data-field "unknown_field" raw)))
    (should (equal (gitlab-merge-request-from-json raw) request))))

(ert-deftest gitlab-model-merge-request-head-sha-falls-back ()
  "The head SHA falls back to the plain SHA and conflict recheck counts."
  (let ((request
         (gitlab-merge-request-from-json
          '((iid . 7)
            (sha . "plain")
            (has_conflicts . :false)
            (merge_status . "cannot_be_merged_recheck")))))
    (should (equal "plain" (gitlab-merge-request-head-sha request)))
    (should (gitlab-merge-request-conflict-p request)))
  (should-not (gitlab-merge-request-head-sha
               (gitlab-merge-request-from-json '((iid . 7))))))

(ert-deftest gitlab-model-work-item ()
  "A work item carries its type, author, labels and raw answer."
  (let* ((raw '((id . 1)
                (iid . 21)
                (title . "Guide")
                (state . "opened")
                (issue_type . "incident")
                (author (username . "alice") (name . "Alice"))
                (labels . ("docs"))
                (updated_at . "2026-11-01T09:30:00Z")
                (web_url . "https://gitlab.example/g/p/-/work_items/21")))
         (item (gitlab-work-item-from-json raw)))
    (should (gitlab-work-item-p item))
    (should (equal "21" (gitlab-work-item-iid item)))
    (should (equal "incident" (gitlab-work-item-type item)))
    (should (equal "Alice" (gitlab-user-name (gitlab-work-item-author item))))
    (should (equal '("docs") (gitlab-work-item-labels item)))
    (should (equal "https://gitlab.example/g/p/-/work_items/21"
                   (gitlab-object-web-url item)))
    (should (eq raw (gitlab-object-raw item)))))

(ert-deftest gitlab-model-pipeline-jobs-sorted ()
  "A pipeline normalizes jobs oldest first and finds one by ID."
  (let* ((raw '((id . 1001)
                (status . "running")
                (ref . "main")
                (tag . :false)
                (jobs ((id . 3) (name . "third") (status . "running"))
                      ((id . 1) (name . "first") (status . "success"))
                      ((id . 2) (name . "second") (status . "failed")))))
         (jobs '(((id . 3) (name . "third"))
                 ((id . 1) (name . "first"))
                 ((id . 2) (name . "second"))))
         (pipeline (gitlab-pipeline-from-json raw)))
    (should (gitlab-pipeline-p pipeline))
    (should-not (gitlab-pipeline-tag pipeline))
    (should (equal '("first" "second" "third")
                   (mapcar #'gitlab-job-name
                           (gitlab-pipeline-job-list pipeline))))
    (should (equal "2"
                   (gitlab-job-id
                    (gitlab-pipeline-job pipeline "2"))))
    (should-not (gitlab-pipeline-job pipeline "99"))
    (should (equal '("first" "second" "third")
                   (mapcar #'gitlab-job-name
                           (gitlab-job-list-from-json jobs))))))

(ert-deftest gitlab-model-status-and-settled ()
  "Status, transitional state and settling are domain facts."
  (let ((running
         (gitlab-pipeline-from-json
          '((id . 1) (status . "running")
            (jobs ((id . 1) (status . "running"))))))
        (settled
         (gitlab-pipeline-from-json
          '((id . 2) (status . "success")
            (jobs ((id . 1) (status . "success"))
                  ((id . 2) (status . "manual"))))))
        (unsettled
         (gitlab-pipeline-from-json
          '((id . 3) (status . "success")
            (jobs ((id . 1) (status . "success"))
                  ((id . 2) (status . "running")))))))
    (should (equal "running" (gitlab-object-status running)))
    (should (gitlab-object-transitional-p running))
    (should-not (gitlab-object-settled-p running))
    (should (gitlab-object-settled-p settled))
    (should-not (gitlab-object-settled-p unsettled))
    (should (gitlab-transitional-state-p "Pending"))
    (should (gitlab-final-state-p "failed"))
    (should-not (gitlab-final-state-p "pending"))))

(ert-deftest gitlab-model-notes-and-commits ()
  "Notes and local commits normalize their fields and raw answers."
  (let* ((raw '((id . "31")
                (author (username . "alice") (name . "Alice"))
                (created_at . "2026-10-31T20:57:30Z")
                (system . :false)
                (body . "Looks good")))
         (note (gitlab-note-from-json raw))
         (commit (gitlab-commit-from-alist
                  '((sha . "abc123def")
                    (short . "abc123d")
                    (author . "Bob")
                    (date . "2026-10-31T20:57:30Z")
                    (subject . "Fix")))))
    (should (gitlab-note-p note))
    (should (equal "31" (gitlab-note-id note)))
    (should-not (gitlab-note-system note))
    (should (equal "Looks good" (gitlab-note-body note)))
    (should (equal "Alice" (gitlab-user-name (gitlab-note-author note))))
    (should (gitlab-commit-p commit))
    (should (equal "abc123def" (gitlab-commit-sha commit)))
    (should (equal "Fix" (gitlab-commit-subject commit)))
    (should (equal "Bob" (gitlab-commit-author commit)))))

(provide 'gitlab-model-test)

;;; gitlab-model-test.el ends here
