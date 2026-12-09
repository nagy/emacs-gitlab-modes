;;; gitlab-buffer-url-test.el --- Buffer URL layer -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;;; Commentary:

;; Tests of gitlab-buffer-url.el.  buffer-url is a build-time test
;; dependency, not a package dependency.

;;; Code:

(require 'ert)
(require 'buffer-url)
(require 'gitlab-test-helper)
(require 'gitlab-buffer-url)
(require 'gitlab-merge-request)
(require 'gitlab-pipeline)
(require 'gitlab-work-item)

(defun gitlab-buffer-url-test--list (mode context &optional scope)
  "Prepare the current buffer as a list buffer of MODE.
CONTEXT names the project or the group, and SCOPE is `group' for a
group collection."
  (funcall mode)
  (setq-local gitlab--context context)
  (setq-local gitlab--scope scope))

(ert-deftest gitlab-buffer-url-project-merge-request-list ()
  "A project merge request list answers its project page."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-merge-request-list-mode
                                   "group/project")
     (should (equal (gitlab-buffer-url--provider)
                    "https://gitlab.com/group/project/-/merge_requests")))))

(ert-deftest gitlab-buffer-url-group-merge-request-list ()
  "A group merge request list answers the group page, not a search."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-merge-request-list-mode
                                   "group/sub" 'group)
     (should (equal (gitlab-buffer-url--provider)
                    "https://gitlab.com/groups/group/sub/-/merge_requests")))))

(ert-deftest gitlab-buffer-url-group-merge-request-list-other-host ()
  "A group list of another instance names that instance."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-merge-request-list-mode
                                   "group/sub@gitlab.example.com" 'group)
     (should (equal (gitlab-buffer-url--provider)
                    (concat "https://gitlab.example.com/groups/group/sub"
                            "/-/merge_requests"))))))

(ert-deftest gitlab-buffer-url-project-merge-request-list-other-host ()
  "A project list of another instance names that instance."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-merge-request-list-mode
                                   "group/project@gitlab.example.com")
     (should (equal (gitlab-buffer-url--provider)
                    (concat "https://gitlab.example.com/group/project"
                            "/-/merge_requests"))))))

(ert-deftest gitlab-buffer-url-pipeline-list ()
  "A pipeline list answers the pipeline page of its project."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-pipeline-list-mode "group/project")
     (should (equal (gitlab-buffer-url--provider)
                    "https://gitlab.com/group/project/-/pipelines")))))

(ert-deftest gitlab-buffer-url-group-work-item-list ()
  "A group work item list answers the group page."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-work-item-list-mode
                                   "group/sub" 'group)
     (should (equal (gitlab-buffer-url--provider)
                    (concat "https://gitlab.com/groups/group/sub"
                            "/-/work_items"))))))

(ert-deftest gitlab-buffer-url-detail-web-url ()
  "A detail buffer prefers the web_url of its answer."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-merge-request-mode)
     (setq-local gitlab--id "12")
     (setq-local gitlab--context "group/project")
     (setq-local gitlab--last-data
                 (list (cons 'web_url
                             (concat "https://gitlab.example.com/group/project"
                                     "/-/merge_requests/12"))))
     (should (equal (gitlab-buffer-url--provider)
                    (concat "https://gitlab.example.com/group/project"
                            "/-/merge_requests/12"))))))

(ert-deftest gitlab-buffer-url-detail-without-data ()
  "A detail buffer waits for its fetch, then builds the URL.
The nil answer stays out of the buffer-url cache, and it keeps the
builtin git-remote provider out of the buffer."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-merge-request-mode)
     (setq-local gitlab--id "12")
     (setq-local gitlab--context "group/project")
     (should-not (gitlab-buffer-url--provider))
     (should-not (buffer-url-get t))
     (setq-local gitlab--last-data '((iid . 12)))
     (should (equal (buffer-url-get t)
                    "https://gitlab.com/group/project/-/merge_requests/12")))))

(ert-deftest gitlab-buffer-url-job-log ()
  "A job log answers the job page of its project."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-job-log-mode)
     (setq-local gitlab--id "42")
     (setq-local gitlab--context "group/project")
     (should (equal (gitlab-buffer-url--provider)
                    "https://gitlab.com/group/project/-/jobs/42")))))

(ert-deftest gitlab-buffer-url-plain-buffer ()
  "A buffer that shows no GitLab object answers nil."
  (gitlab-test-with-environment
   (with-temp-buffer
     (fundamental-mode)
     (should-not (gitlab-buffer-url--provider)))))

(ert-deftest gitlab-buffer-url-registered ()
  "A display buffer carries its provider and no builtin fallback."
  (gitlab-test-with-environment
   (with-temp-buffer
     (gitlab-buffer-url-test--list #'gitlab-merge-request-list-mode
                                   "group/project")
     (should (equal buffer-url-provider-functions
                    (list #'gitlab-buffer-url--provider)))
     (should (equal (buffer-url-get t)
                    "https://gitlab.com/group/project/-/merge_requests")))))

(provide 'gitlab-buffer-url-test)

;;; gitlab-buffer-url-test.el ends here
