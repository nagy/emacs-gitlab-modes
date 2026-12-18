;;; gitlab-data-test.el --- Tests of the GitLab data layer -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;;; Commentary:

;; Offline tests of gitlab-data.el.  No test opens a network
;; connection; every request runs mock-glab.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'gitlab-test-helper)
(require 'gitlab-data)
(require 'gitlab-error)

(ert-deftest gitlab-data-field-access ()
  "Field access compares symbols and keeps missing fields distinct."
  (let ((data '((iid . 12) (state . "opened") (title . "Fix"))))
    (should (equal 12 (gitlab-data-field "iid" data)))
    (should (equal 12 (gitlab-data-field 'iid data)))
    (should (equal "missing" (gitlab-data-field "nope" data "missing")))
    (should (equal "12" (gitlab-data-field-string "iid" data)))))

(ert-deftest gitlab-data-alist-p ()
  "Only a JSON object counts as an alist."
  (should (gitlab-data-alist-p '((id . 1))))
  (should-not (gitlab-data-alist-p '(((id . 1)))))
  (should-not (gitlab-data-alist-p nil)))

(ert-deftest gitlab-data-set-field ()
  "Set an existing field and append a missing one."
  (let ((data '((id . 1))))
    (gitlab-data-set-field "status" data "running")
    (should (equal "running" (gitlab-data-field "status" data)))
    (gitlab-data-set-field "status" data "success")
    (should (equal "success" (gitlab-data-field "status" data)))))

(ert-deftest gitlab-merge-request-list ()
  "Fetch the merge request list."
  (gitlab-test-with-environment
   (let ((data (gitlab-merge-request-list)))
     (should (= 2 (length data)))
     (should (gitlab-merge-request-p (car data)))
     (should (equal "12" (gitlab-merge-request-iid (car data)))))))

(ert-deftest gitlab-merge-request-show ()
  "Fetch one merge request."
  (gitlab-test-with-environment
   (let* ((data (gitlab-merge-request-show 12))
          (pipeline (gitlab-merge-request-pipeline data)))
     (should (gitlab-merge-request-p data))
     (should (equal "Add the export dialog"
                    (gitlab-merge-request-title data)))
     (should (gitlab-pipeline-ref-p pipeline))
     (should (equal "success" (gitlab-pipeline-ref-status pipeline))))))

(ert-deftest gitlab-merge-request-notes ()
  "Fetch the notes of a merge request."
  (gitlab-test-with-environment
   (let ((notes (gitlab-merge-request-notes 12)))
     (should (= 2 (length notes)))
     (should (gitlab-note-p (car notes)))
     (should (equal "Looks good to me."
                    (gitlab-note-body (car notes)))))))

(ert-deftest gitlab-pipeline-list-and-show ()
  "Fetch the pipeline list and one pipeline with its jobs."
  (gitlab-test-with-environment
   (let* ((pipelines (gitlab-pipeline-list))
          (pipeline (gitlab-pipeline-show 1001)))
     (should (= 2 (length pipelines)))
     (should (gitlab-pipeline-p (car pipelines)))
     (should (gitlab-pipeline-p pipeline))
     (should (equal "success" (gitlab-pipeline-status pipeline)))
     (should (= 3 (length (gitlab-pipeline-job-list pipeline)))))))

(ert-deftest gitlab-pipeline-jobs-fallback ()
  "When the pipeline answer omits jobs, fetch the jobs endpoint once."
  (gitlab-test-with-environment
   (let ((process-environment
          (cons "GITLAB_TEST_NO_JOBS=1" process-environment)))
     (let* ((pipeline (gitlab-pipeline-show 1001))
            (jobs (gitlab-pipeline-job-list pipeline)))
       (should (= 2 (length jobs)))
       (should (equal "unit-tests" (gitlab-job-name (car jobs))))))))

(ert-deftest gitlab-pipeline-jobs-entry-point ()
  "The jobs entry point returns normalized jobs and does not shadow the accessor."
  (gitlab-test-with-environment
   (let ((jobs (gitlab-pipeline-jobs "1001")))
     (should (= 2 (length jobs)))
     (should (gitlab-job-p (car jobs)))
     (should (equal "unit-tests" (gitlab-job-name (car jobs)))))))

(ert-deftest gitlab-job-trace ()
  "Fetch a job trace as text."
  (gitlab-test-with-environment
   (let ((text (gitlab-job-trace 5001)))
     (should (stringp text))
     (should (string-match-p "step 1" text)))))

(ert-deftest gitlab-job-pipeline-id ()
  "The job endpoint names the pipeline that holds the job."
  (gitlab-test-with-environment
   (let ((job (gitlab-job-show 5001)))
     (should (gitlab-job-p job))
     (should (equal "unit-tests" (gitlab-job-name job)))
     (should (equal "1001" (gitlab-job-pipeline-id 5001))))))

(ert-deftest gitlab-data-merge-request-group-arguments ()
  "A group list uses the group endpoint and one full page."
  (let ((gitlab-repository "group/project"))
    (should (equal '("api"
                     "groups/my-group/merge_requests?state=opened&per_page=100"
                     "--output" "json")
                   (gitlab--cli-merge-request-list-arguments
                    nil (cons 'group "my-group"))))
    (should (equal '("api"
                     "projects/group%2Fproject/merge_requests?state=opened&per_page=100"
                     "--output" "json")
                   (gitlab--cli-merge-request-list-arguments nil nil)))))

(ert-deftest gitlab-data-merge-request-group-host ()
  "A group request names its instance and keeps the project request clean."
  (let ((gitlab-repository "group/project")
        (request nil))
    (cl-letf (((symbol-function 'gitlab-cli-request-async)
               (lambda (arguments _success _error)
                 (setq request (list arguments gitlab-cli--host)))))
      (gitlab-merge-request-list-async
       #'ignore #'ignore nil (cons 'group "my-group@gitlab.example.com"))
      (should (equal "gitlab.example.com" (nth 1 request)))
      (should (equal '("api"
                       "groups/my-group/merge_requests?state=opened&per_page=100"
                       "--output" "json")
                     (car request)))
      (gitlab-merge-request-list-async #'ignore #'ignore nil nil)
      (should (equal "gitlab.com" (nth 1 request))))
    (let ((gitlab-cli--host nil)
          (request nil))
      (cl-letf (((symbol-function 'gitlab-cli-request-async)
                 (lambda (arguments _success _error)
                   (setq request (list arguments gitlab-cli--host)))))
        (let ((gitlab-repository "group/project@gitlab.example.com:8443"))
          (gitlab-merge-request-list-async #'ignore #'ignore nil nil))
        (should (equal "gitlab.example.com:8443" (nth 1 request)))))))

(ert-deftest gitlab-data-list-parameter-override ()
  "Setting a query parameter removes earlier entries of that name."
  (should (equal '("state=all" "labels=bug")
                 (gitlab--cli-set-parameter
                  '("state=closed" "labels=bug") "state" "all"))))

(ert-deftest gitlab-data-kind-descriptors ()
  "The data descriptor drives signs, web sections and URL paths."
  (should (equal "!" (gitlab-data-identifier-sign 'merge-request)))
  (should (equal "work_items" (gitlab-web--section 'work-item)))
  (should (equal 'work-item (gitlab-data--kind-from-url-path "issues")))
  (should (equal 'pipeline
                 (gitlab-data--kind-from-url-path "pipelines")))
  (should (member "merge_requests" (gitlab-data--url-paths)))
  (should-not (gitlab-data--kind-from-url-path "unknown")))

(ert-deftest gitlab-data-web-collection-url ()
  "A collection URL names the project or the group page."
  (should (equal "https://gitlab.com/group/project/-/merge_requests"
                 (gitlab-web-collection-url 'merge-request "group/project")))
  (should (equal "https://gitlab.com/groups/group/sub/-/merge_requests"
                 (gitlab-web-collection-url
                  'merge-request "group/sub" 'group)))
  (should (equal "https://gitlab.example.com/group/project/-/pipelines"
                 (gitlab-web-collection-url
                  'pipeline "group/project@gitlab.example.com")))
  (let ((gitlab-web-base-url "https://gitlab.example.com/"))
    (should (equal "https://gitlab.example.com/groups/group/sub/-/work_items"
                   (gitlab-web-collection-url
                    'work-item "group/sub" 'group))))
  (should-not (gitlab-web-collection-url 'merge-request nil))
  (should-not (gitlab-web-collection-url 'pipeline "group/sub" 'group)))

(ert-deftest gitlab-list-cache ()
  "A cached list keeps its answer until the cache is cleared."
  (gitlab-test-with-environment
   (let ((first (gitlab-merge-request-list-cached))
         (second (gitlab-merge-request-list-cached)))
     (should (equal first second))
     (gitlab-cache-invalidate 'merge-request)
     (should (equal first (gitlab-merge-request-list-cached))))))

(ert-deftest gitlab-list-cache-key-names-the-project ()
  "Two checkouts never share one cached list."
  (gitlab-test-with-environment
   (let ((one (make-temp-file "gitlab-cache-one-" t))
         (two (make-temp-file "gitlab-cache-two-" t)))
     (unwind-protect
         (let ((keys
                (mapcar (lambda (directory)
                          (let ((default-directory
                                 (file-name-as-directory directory)))
                            (gitlab--list-cache-key
                             'merge-request nil nil)))
                        (list one two))))
           (should-not (equal (car keys) (cadr keys))))
       (delete-directory one t)
       (delete-directory two t)))))

(ert-deftest gitlab-data-pagination-arguments ()
  "Notes and jobs requests ask for one full page.
`--paginate' concatenates JSON arrays, which one decode cannot
read, so the query caps the request at 100 items instead."
  (let ((gitlab-repository "group/project"))
    (dolist (arguments (list (gitlab--cli-merge-request-notes-arguments 12)
                             (gitlab--cli-pipeline-jobs-arguments 301)))
      (should-not (member "--paginate" arguments))
      (should (cl-some (lambda (argument)
                         (string-match-p "per_page=100" argument))
                       arguments)))))

(ert-deftest gitlab-api-backend-reserved ()
  "The api backend signals a clear backend error."
  (let ((gitlab-backend 'api))
    (should-error (gitlab-merge-request-list)
                  :type 'gitlab-backend-error)))

(provide 'gitlab-data-tests)

;;; gitlab-data-test.el ends here
