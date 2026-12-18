;;; gitlab-pipeline.el --- Pipeline and job views -*- lexical-binding: t; -*-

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

;; Pipeline views.  `gitlab-pipeline-mode' displays one pipeline: the
;; pipeline fields at the top and the jobs table below, all in one
;; read-only buffer.  `gitlab-pipeline-list-mode' displays the
;; collection.  `gitlab-job-log-mode' streams one job trace.
;;
;; The jobs come from the jobs array of the pipeline answer.  The
;; pipeline endpoint usually omits the array, so the data layer fetches
;; the documented jobs endpoint once and merges it into the answer, so
;; the renderer always sees the same shape.
;;
;; The job table is written by hand, not by `tabulated-list-mode',
;; because the pipeline fields occupy the top of the same buffer.
;; Every row carries `gitlab-job-id' and `gitlab-job-name', so RET at a
;; row opens the job log and a refresh keeps point on the same row.
;; The rows read oldest first: GitLab answers the jobs array newest
;; first, so the table sorts a copy of it by job ID.
;;
;; The pipeline list expands one row into the jobs of that pipeline.
;; The child rows use the five columns of the table: the job ID, the
;; status, the name, the stage and the finish time, or the running
;; time of a job that still runs.  A fetch of the jobs runs on the
;; first expansion, prints the placeholder line of `list-mode' while
;; it runs, and lands through `list-mode-set-children'.  The answer
;; stays in the buffer, because an automatic refresh must never
;; collapse a row under the reader.  A pipeline whose status still
;; runs takes one answer per collection refresh, and a final pipeline
;; keeps its answer.  A failed fetch answers one row that names the
;; condition and waits for a collection answer that changes the
;; pipeline, so a failing endpoint never repeats in a loop.
;;
;; The child rows sort by the column of the table like their parents,
;; so the default Updated column puts the newest job first.  The job
;; row of the list carries `gitlab-job-id', so RET opens the job log
;; with the pipeline of the row and a bookmark reopens the list with
;; the row expanded.
;;
;; The job log streams `glab ci trace JOB-ID' into a read-only buffer.
;; ANSI colors become faces.  Killing the buffer deletes the process.
;; A finished log stays readable; `g' starts the trace again.
;;
;; The trace arrives in arbitrary chunks, so the job log filter
;; assembles whole lines before it writes them.  It drops the banner
;; that glab prints on every run, because the header line already
;; names the job.  GitLab prefixes a trace line with an ISO 8601
;; timestamp when the job enables runner timestamps; the option
;; `gitlab-job-log-show-timestamps' and the command
;; `gitlab-job-log-toggle-timestamps' decide whether the buffer shows
;; it.  The prefix stays in the buffer as text with an `invisible'
;; property, so a toggle never asks GitLab again.  A `display'
;; property with an empty string is wrong here: Emacs draws the cursor
;; at the end of the previous line when point sits in such a range at
;; the start of a line, so `move-beginning-of-line' looks like a motion
;; to the line above.  A copy of a region leaves out every range that a
;; property hides, so the kill ring and the clipboard receive the text
;; that the buffer shows.
;;
;; A job log knows its parent pipeline: the display command passes the
;; ID, the bookmark record keeps it, and `gitlab-job-pipeline-id' asks
;; GitLab once when neither holds it.  `gitlab-go-to-parent' opens the
;; pipeline buffer.
;;
;; The pipeline buffer holds the order of its jobs, so
;; `gitlab-next-sibling' and `gitlab-previous-sibling' in a job log
;; read the job rows of the open pipeline buffer.  The log passes the
;; pipeline and the name of the next job on, so the new log can walk
;; up without a request.  A pipeline detail takes its own siblings
;; from the open pipeline list.
;;
;; GitLab writes a section marker into the trace before and after each
;; section.  The job log turns the start marker into a header line with
;; the name and the duration of the section, and it hides the end
;; marker.  The marker text stays in the buffer, so the imenu index and
;; the `display' properties never need the text again.  The buffer runs
;; `outline-minor-mode' over the header lines, so `outline-toggle-children'
;; folds a section and `gitlab-job-log-toggle-section' folds it from any
;; line of the section.
;;
;; The log buffer keeps ANSI colors, stays read-only and kills its
;; process when the buffer dies.  The log has no timeout and streams
;; until glab exits.  It opens at its first line and keeps point there
;; while the trace grows; when point sits on the last line, new output
;; carries it along.
;;
;; GitLab puts an ISO 8601 timestamp in front of every line when the
;; job enables runner timestamps, and a stream identifier follows it:
;; 00O for the runner, 01O for standard output, 01E for standard error
;; and 00O+ for the boundary of a section.  The option
;; `gitlab-job-log-show-timestamps' shows the prefix, and ~ hides or
;; shows the timestamp, the identifier and the space before the text
;; in the current buffer.
;;
;; The right edge of the mode line shows how many trace lines carry a
;; timestamp and the time between the first and the last of them.
;; With an active region it reports the selection alone.  A line
;; without a timestamp does not start or end the span, and fewer than
;; two stamped lines show no section.  The option
;; `gitlab-job-log-show-duration' turns the section off.
;;
;; A section header shows the name, the duration and the count of
;; trace lines, as in "── get_sources (9s, 1 line) ──".  A nested
;; header indents by two spaces per level, and only the header
;; indents, so a copied trace keeps its shape.  A duration keeps at
;; most three decimals and drops the trailing zeroes.  A section that
;; still streams shows neither a duration nor a line count.
;;
;; TAB folds the section around point from any line of it, and S-TAB
;; cycles the whole buffer.  The fold keys of `outline-minor-mode'
;; work too.  New output reopens the section that receives it, and a
;; restart keeps the folds of the old trace.  Imenu lists every
;; section.  The log drops the carriage return at the end of a trace
;; line.
;;
;; A copy of a region holds the text that the buffer shows: it leaves
;; out a hidden timestamp prefix, a section header and an end marker,
;; and keeps the message after a section start marker.
;;
;; TAB, a double click or the expansion commands of `list-mode'
;; expand a pipeline row, and the next expansion retries a failed jobs
;; answer.  A job row opens its log with RET, copies its ID with c and
;; opens its web page with w.  A bookmark stores the key path of the
;; row and reopens the list with the pipeline expanded.  A sibling
;; walk reads the pipeline rows alone.  One left click selects a
;; pipeline row without following the link of its ID cell, so a
;; double click toggles it.
;;
;; The jobs request asks for one page of 100 items, so a pipeline with
;; more jobs shows the first page only.  The rows of the old answer
;; stay on screen while a new one loads; a row that still waits prints
;; the placeholder line of `list-mode', and a failed fetch names the
;; condition.

;;; Code:

(require 'cl-lib)
(require 'outline)
(require 'seq)
(require 'subr-x)
(require 'gitlab-data)
(require 'gitlab-mode)
(require 'gitlab-read)

(declare-function gitlab-cli--insert-chunk "gitlab-cli" (text))

(defcustom gitlab-pipeline-list-buffer-name "*GitLab Pipelines*"
  "Buffer name of the pipeline list.
The display layer inserts the project context before the closing
star, so the list of each project and of each instance has its own
buffer, for example \"*GitLab Pipelines group/project*\".  The buffer
lookup reads the buffer-local identity and not the name, so a
renamed buffer stays reachable."
  :type 'string
  :group 'gitlab)

(defcustom gitlab-pipeline-list-arguments nil
  "Extra REST query parameters for the pipeline list.
The value is a list of strings of the form \"name=value\", for
example (\"status=failed\")."
  :type '(repeat string)
  :group 'gitlab)

(defcustom gitlab-pipeline-job-name-width 36
  "Width of the job name column in the pipeline detail buffer.
A longer name is truncated by the table layout, not by the data."
  :type 'natnum
  :group 'gitlab)

(defcustom gitlab-pipeline-sections-hook
  '(gitlab-insert-title
    gitlab-insert-fields
    gitlab-pipeline-insert-jobs)
  "Functions that insert the sections of a pipeline buffer.
`gitlab-detail-mode' runs the entries in order through
`magit-run-section-hook'.  Remove an entry to drop a section, or
move an entry to change the order of the sections.

An entry takes no arguments and inserts through
`magit-insert-section'.  It reads the decoded answer of the buffer
from `gitlab--buffer-data'."
  :type '(repeat function)
  :group 'gitlab)

(defconst gitlab-pipeline-job-duration-width 12
  "Width of the duration column in the pipeline detail buffer.
A numeric column aligns its values to the right, so a reader
compares two durations by their last digit.")

;;; Pipeline list

(defvar gitlab-pipeline-list-format
  [("ID" 14 gitlab-list--number-sort)
   ("Status" 12 t)
   ("Ref" 34 t)
   ("Source" 20 t)
   ("Updated" 20 t)]
  "Columns of the pipeline list.
The fit sizes a column to its widest cell, so these widths apply
only with `list-mode-fit-columns' nil.")

(defvar-local gitlab-pipeline--jobs nil
  "Hash table of the jobs of the expanded pipelines of a list buffer.
A key is a pipeline ID of the table.  The value is a plist:
`:jobs' holds the decoded jobs array, `:loaded' marks an answer
that arrived, `:process' the fetch that still runs, `:error' the
condition of a failed fetch, `:stale' the mark that a refreshed
collection outdates the answer, and `:tick' the count of the
collection answers that the answer belongs to.

The table belongs to the buffer, so an automatic refresh never
collapses an expanded row and an answer that cannot change stays.
Killing the buffer drops the table.  The rows of the table are row
objects, which a refresh rebuilds, so the answer and not the row
holds the state.")

(put 'gitlab-pipeline--jobs 'permanent-local t)

(defvar-local gitlab-pipeline--refresh-tick 0
  "Number of collection answers that the current list buffer saw.
`gitlab-pipeline--outdate-jobs' reads the count, so a running
pipeline takes one jobs fetch per collection answer and not one per
render.")

(put 'gitlab-pipeline--refresh-tick 'permanent-local t)

(cl-defstruct (gitlab-pipeline-row (:include gitlab-list-row)
                                   (:constructor gitlab-pipeline-row-create))
  "Row of the pipeline list.")

(cl-defmethod list-row-cells ((row gitlab-pipeline-row) _columns)
  "Return the cells of the pipeline ROW."
  (let* ((pipeline (gitlab-pipeline-from-json
                    (gitlab-list-row-data row)))
         (status (gitlab-pipeline-status pipeline))
         (ref (gitlab--format-branch
               (gitlab-pipeline-ref pipeline)
               (gitlab-pipeline-tag pipeline)))
         (source (gitlab-pipeline-source pipeline))
         (updated (gitlab-list--date-cell
                   (gitlab-pipeline-updated-at pipeline))))
    (vector
     (gitlab-list--id-cell (gitlab-list-row-id row) 'gitlab-pipeline-id)
     (gitlab--propertize status (or (gitlab--status-face status)
                                    'default))
     ref
     source
     updated)))

(cl-defstruct (gitlab-job-row (:include gitlab-list-row)
                              (:constructor gitlab-job-row-create))
  "Row of the jobs of one pipeline list row.
The key is a cons of the pipeline ID and the job ID, so a job never
meets a pipeline of the same number.")

(cl-defmethod list-row-cells ((row gitlab-job-row) _columns)
  "Return the cells of the job ROW.
The five columns of the pipeline list read the job: the job ID,
the status, the name, the stage and the finish time or the time
that the job runs."
  (let* ((job (gitlab-job-from-json (gitlab-list-row-data row)))
         (id (gitlab-list-row-id row))
         (status (gitlab-job-status job))
         (name (gitlab-job-name job)))
    (vector
     (gitlab--nav-string (gitlab--propertize id 'gitlab-id)
                         'gitlab-job-id id
                         (format "Job %s (%s)" name id))
     (gitlab--propertize status (or (gitlab--status-face status)
                                    'default))
     name
     (gitlab-job-stage job)
     (gitlab-pipeline--job-time-cell job))))

(cl-defmethod list-row-visit ((row gitlab-job-row))
  "Open the log of the job of ROW.
The row names the pipeline that holds the job, so the log walks up
without a request."
  (gitlab-display-job-log
   (gitlab-list-row-id row)
   (gitlab-job-name (gitlab-job-from-json (gitlab-list-row-data row)))
   (gitlab-list--parent-id row)))

(defun gitlab-pipeline--job-time-cell (job)
  "Return the Updated cell of JOB.
A job that ended shows the time of its end.  A job that still runs
shows the time that it runs, so a reader sees the age of a slow job
in the column that holds the pipeline time."
  (let* ((job (gitlab-job-from-json job))
         (finished (gitlab-job-finished-at job))
         (status (gitlab-job-status job)))
    (cond
     ((and (stringp finished) (not (string-empty-p finished)))
      (gitlab-list--date-cell finished))
     ((gitlab-transitional-state-p status)
      (if-let* ((seconds (gitlab--elapsed-seconds
                          (gitlab-job-started-at job))))
          (gitlab--propertize (format "running %s"
                                      (gitlab--format-duration seconds))
                              'gitlab-date)
        "-"))
     (t "-"))))

(defun gitlab-pipeline--rows (data)
  "Return the list rows of pipeline DATA."
  (mapcar (lambda (pipeline)
            (let* ((pipeline (gitlab-pipeline-from-json pipeline))
                   (id (or (gitlab-pipeline-id pipeline) "")))
              (gitlab-pipeline-row-create
               :key id
               :id id
               :kind 'pipeline
               :number (string-to-number id)
               :expandable t
               :data pipeline)))
          data))

(defun gitlab-pipeline--fetch-list (success error)
  "Fetch the pipeline list for the current list buffer.
Call SUCCESS with the decoded array, or ERROR with a condition.
The function counts the answer, outdates the jobs of a running
pipeline once per answer, and prints the table again when the
collection did not change, because then no render follows."
  (let ((buffer (current-buffer)))
    (gitlab-pipeline-list-async
     (lambda (data)
       (when (buffer-live-p buffer)
         (with-current-buffer buffer
           (setq gitlab-pipeline--refresh-tick
                 (1+ (or gitlab-pipeline--refresh-tick 0)))
           (when (and (gitlab-pipeline--outdate-jobs data)
                      (equal data gitlab--last-data))
             ;; No render follows an answer that did not change, so
             ;; the table renders here: fresh rows read the jobs of a
             ;; live pipeline again instead of the rows that an
             ;; earlier answer installed.
             (gitlab--force-render))))
       (funcall success data))
     error
     gitlab-list--arguments)))

(defun gitlab-pipeline-list-toggle-row ()
  "Expand or collapse the row at point.
The first expansion of a pipeline whose jobs answer failed drops
that answer, so a transient failure retries on the next expansion
and needs no refresh of the whole table."
  (interactive nil gitlab-pipeline-list-mode)
  (let ((row (gitlab-list--row-at-point)))
    (when (and (gitlab-pipeline-row-p row)
               (not (list-row-expanded row)))
      (let ((id (gitlab-list-row-id row)))
        (when (plist-get (gitlab-pipeline--jobs-state id) :error)
          (gitlab-pipeline--forget-jobs id)
          (list-mode-forget-children row)))))
  (list-mode-toggle-row))

(define-derived-mode gitlab-pipeline-list-mode gitlab-list-mode
  "GitLab Pipelines"
  "Display the CI pipelines of the current project.
The table columns are ID, Status, Ref, Source and Updated.  RET
opens the pipeline at point, a job row opens its log, c copies the
ID and w opens the web page.  TAB expands a pipeline row into its
jobs: the job ID, the status, the name, the stage and the finish
time or the time that the job runs.  A double click toggles the row
as well, and one left click keeps the selection."
  :group 'gitlab
  :interactive nil
  (setq-local list-mode-columns gitlab-pipeline-list-format)
  (setq-local list-mode-default-sort-key '("Updated" . t))
  (setq-local gitlab-list--kind 'pipeline)
  (setq-local gitlab-list--fetch-function #'gitlab-pipeline--fetch-list)
  (setq-local gitlab-list--rows-function #'gitlab-pipeline--rows)
  (list-mode-init)
  (add-hook 'kill-buffer-hook #'gitlab-pipeline--cancel-jobs nil t))

(defun gitlab-pipeline--open-list (context)
  "Display the pipeline table for CONTEXT.
CONTEXT is a plist with :arguments and :repository."
  (let ((arguments (plist-get context :arguments))
        (repository (plist-get context :repository)))
    (let ((gitlab-repository (or repository gitlab-repository)))
      (gitlab-list--show
       gitlab-pipeline-list-buffer-name
       #'gitlab-pipeline-list-mode
       (lambda ()
         (setq-local gitlab-list--arguments arguments))))))

;;;###autoload
(defun gitlab-list-pipelines (&optional arguments)
  "Display the CI pipelines of the current project.
ARGUMENTS holds extra REST query parameters as \"name=value\"
strings.  Interactively, a prefix argument reads them.  The default
parameters come from `gitlab-pipeline-list-arguments'.  A directory
without a project context prompts for the project, because neither a
Git remote nor `gitlab-repository' names one."
  (interactive
   (list (when current-prefix-arg
           (split-string-and-unquote
            (read-string "Extra query parameters: ")))))
  (let ((arguments (or arguments gitlab-pipeline-list-arguments))
        (repository (unless (gitlab-git-context)
                      (gitlab-read-repository))))
    (list-collection-display-list
     (gitlab-read--collection 'pipeline #'gitlab-pipeline--open-list)
     (list :arguments arguments :repository repository))))

(define-key gitlab-pipeline-list-mode-map (kbd "TAB")
            #'gitlab-pipeline-list-toggle-row)

;;; Expanded job rows

(defun gitlab-pipeline--jobs-state (pipeline-id)
  "Return the jobs state plist of PIPELINE-ID, or nil."
  (and (hash-table-p gitlab-pipeline--jobs)
       (gethash pipeline-id gitlab-pipeline--jobs)))

(defun gitlab-pipeline--jobs-set (pipeline-id &rest properties)
  "Set the jobs state of PIPELINE-ID from PROPERTIES.
Return the new state."
  (unless (hash-table-p gitlab-pipeline--jobs)
    (setq gitlab-pipeline--jobs (make-hash-table :test #'equal)))
  (let ((state (gethash pipeline-id gitlab-pipeline--jobs))
        (rest properties))
    (while rest
      (setq state (plist-put state (car rest) (cadr rest))
            rest (cddr rest)))
    (puthash pipeline-id state gitlab-pipeline--jobs)
    state))

(defun gitlab-pipeline--forget-jobs (pipeline-id)
  "Forget the jobs of PIPELINE-ID and cancel their fetch.
A pipeline that left the table runs this function, so a buffer
that another display reuses keeps no row of the old collection."
  (let ((state (gitlab-pipeline--jobs-state pipeline-id)))
    (when-let* ((process (plist-get state :process)))
      (when (processp process)
        (delete-process process)))
    (when (hash-table-p gitlab-pipeline--jobs)
      (remhash pipeline-id gitlab-pipeline--jobs))))

(defun gitlab-pipeline--jobs-fetch (pipeline-id)
  "Fetch the jobs of PIPELINE-ID for the current list buffer.
Return the process object, or nil when the request could not start.
A request that signals before it starts a process stores its
condition, because no callback would ever report it and the row
would wait on a fetch that does not run.  A previous answer stays in
place, so a reader sees the rows of a live pipeline while the new
fetch runs.  The state of the row counts the collection answer, so a
refresh moves it on and a render of the same answer never fetches
twice."
  (let ((buffer (current-buffer))
        process)
    (gitlab-pipeline--jobs-set pipeline-id
                               :process t
                               :error nil
                               :stale nil
                               :tick gitlab-pipeline--refresh-tick)
    (setq process
          (condition-case error
              (gitlab-pipeline-jobs-async
               pipeline-id
               (lambda (jobs)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (gitlab-pipeline--jobs-arrive pipeline-id jobs))))
               (lambda (error)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (gitlab-pipeline--jobs-fail pipeline-id error)))))
            (error
             (gitlab-pipeline--jobs-set pipeline-id
                                        :process nil
                                        :error error)
             nil)))
    (when process
      (gitlab-pipeline--jobs-set pipeline-id :process process))
    process))

(defun gitlab-pipeline--show-jobs (pipeline-id)
  "Install the stored job rows of PIPELINE-ID in the current buffer.
A fetch callback runs here, so the function reads the row that the
table prints now: a refresh replaces the row object that started
the fetch, and the answer belongs to the pipeline and not to that
object.  A bookmark target that waits for one of these rows lands
here, because the print of an answer is no render."
  (when-let* ((row (list-mode-find-row pipeline-id)))
    (list-mode-set-children row (gitlab-pipeline--child-rows pipeline-id))
    (when gitlab--target
      (gitlab--apply-target))))

(defun gitlab-pipeline--jobs-arrive (pipeline-id jobs)
  "Store the answer of PIPELINE-ID, JOBS, and show its rows."
  (when (gitlab-pipeline--jobs-state pipeline-id)
    (gitlab-pipeline--jobs-set pipeline-id
                               :process nil
                               :error nil
                               :stale nil
                               :loaded t
                               :jobs (if (listp jobs)
                                         (gitlab-job-list-from-json jobs)
                                       jobs))
    (gitlab-pipeline--show-jobs pipeline-id)))

(defun gitlab-pipeline--jobs-fail (pipeline-id error)
  "Store the failed fetch of PIPELINE-ID in ERROR and show its rows.
The answer of a later collection that changes the pipeline clears
the error, so a reader retries through a refresh and never through
a loop."
  (when (gitlab-pipeline--jobs-state pipeline-id)
    (gitlab-pipeline--jobs-set pipeline-id
                               :process nil
                               :error error
                               :loaded nil
                               :jobs nil
                               :stale nil)
    (gitlab-pipeline--show-jobs pipeline-id)))

(defun gitlab-pipeline--cancel-jobs ()
  "Cancel the jobs fetches of the current list buffer."
  (when (hash-table-p gitlab-pipeline--jobs)
    (maphash (lambda (_pipeline-id state)
               (when-let* ((process (plist-get state :process)))
                 (when (processp process)
                   (delete-process process))))
             gitlab-pipeline--jobs)))

(defun gitlab-pipeline--outdate-jobs (data)
  "Outdate the cached jobs that the collection DATA moves on.
DATA is the pipeline list of the buffer.  The answer of a pipeline
that still runs goes stale once per collection answer, so the next
render fetches the jobs again and its child rows follow a live
pipeline.  The answer of a final pipeline stays, because nothing
changes it without a user action.  A failed fetch of a pipeline
that the new DATA changed goes stale too, so a refresh retries it.
A pipeline that left the table loses its answer.  Return non-nil
when an answer went stale."
  (when (hash-table-p gitlab-pipeline--jobs)
    (let ((tick (or gitlab-pipeline--refresh-tick 0))
          (changed (not (equal data gitlab--last-data)))
          (seen (make-hash-table :test #'equal))
          (gone nil)
          (stale nil))
      (dolist (pipeline data)
        (let* ((pipeline (gitlab-pipeline-from-json pipeline))
               (id (or (gitlab-pipeline-id pipeline) "")))
          (puthash id t seen)
          (let ((state (gitlab-pipeline--jobs-state id)))
            (when (and state
                       (< (or (plist-get state :tick) -1) tick)
                       (or (and (plist-get state :error) changed)
                           (and (plist-get state :loaded)
                                (not (plist-get state :error))
                                (gitlab-transitional-state-p
                                 (gitlab-pipeline-status pipeline)))))
              (setq stale t)
              (gitlab-pipeline--jobs-set id :stale t :error nil)))))
      (maphash (lambda (id _state)
                 (unless (gethash id seen)
                   (push id gone)))
               gitlab-pipeline--jobs)
      (dolist (id gone)
        (gitlab-pipeline--forget-jobs id))
      stale)))

(defun gitlab-pipeline--note-row (pipeline-id text face)
  "Return a child row of PIPELINE-ID that reads TEXT with FACE.
The row reports a pipeline without jobs or a failed fetch, so
opening it opens the pipeline that holds the report."
  (gitlab-list-note-row-create
   :key (cons 'note pipeline-id)
   :id pipeline-id
   :kind 'pipeline
   :text text
   :face face))

(defun gitlab-pipeline--job-rows (pipeline-id jobs)
  "Return the list rows of PIPELINE-ID, one per job of JOBS."
  (mapcar (lambda (job)
            (let* ((job (gitlab-job-from-json job))
                   (id (or (gitlab-job-id job) "")))
              (gitlab-job-row-create
               :key (cons pipeline-id id)
               :id id
               :kind 'pipeline
               :number (string-to-number id)
               :data job)))
          jobs))

(defun gitlab-pipeline--child-rows (pipeline-id)
  "Return the child rows of PIPELINE-ID from the stored answer.
The answer is one note row when the pipeline holds no job and when
the fetch failed, so a row that reports never leaves the table."
  (let* ((state (gitlab-pipeline--jobs-state pipeline-id))
         (jobs (plist-get state :jobs))
         (error (plist-get state :error)))
    (cond
     (error
      (list (gitlab-pipeline--note-row
             pipeline-id
             (format "Jobs: %s" (gitlab--error-message error))
             'gitlab-error)))
     ((not (plist-get state :loaded)) nil)
     ((null jobs)
      (list (gitlab-pipeline--note-row pipeline-id "No jobs."
                                       'gitlab-date)))
     (t (gitlab-pipeline--job-rows pipeline-id jobs)))))

(cl-defmethod list-row-children ((row gitlab-pipeline-row))
  "Return the job rows of ROW, or :pending while their fetch runs.
A row without an answer starts the fetch and reports it.  A
pipeline whose collection answer moved on keeps the rows that it
shows while the new answer loads, so a live pipeline never empties
under the reader.  A failed fetch answers one row that names it and
waits for the next collection answer that changes the pipeline."
  (let* ((id (gitlab-list-row-id row))
         (state (gitlab-pipeline--jobs-state id)))
    (cond
     ((and (plist-get state :loaded)
           (not (plist-get state :stale)))
      (gitlab-pipeline--child-rows id))
     ((plist-get state :loaded)
      (unless (plist-get state :process)
        (gitlab-pipeline--jobs-fetch id))
      (gitlab-pipeline--child-rows id))
     ((plist-get state :error)
      (gitlab-pipeline--child-rows id))
     ((plist-get state :process) :pending)
     ((gitlab-pipeline--jobs-fetch id) :pending)
     (t
      ;; The request could not start, and its condition names why.
      (gitlab-pipeline--child-rows id)))))

;;; Pipeline detail

(defun gitlab-pipeline--fetch (pipeline-id success error)
  "Fetch pipeline PIPELINE-ID for the current detail buffer.
Call SUCCESS with the decoded answer, or ERROR with a condition."
  (gitlab-pipeline-show-async pipeline-id success error))

(defun gitlab-pipeline--fields (data)
  "Return the pipeline detail field order of DATA without jobs."
  (declare (pure t) (side-effect-free t))
  (delq 'jobs (mapcar #'car (gitlab-object-raw data))))

(cl-defmethod gitlab-detail-map ((object gitlab-pipeline))
  "Return the ordered detail map of pipeline OBJECT without jobs.
The field order follows the raw answer without the `jobs' array, and
the values come from the normalized slots of OBJECT where the struct
holds them."
  (let ((raw (gitlab-pipeline-raw object)))
    (gitlab--detail-map-entries
     object
     (list
      (cons 'id (gitlab-pipeline-id object))
      (cons 'status (gitlab-pipeline-status object))
      (cons 'ref (gitlab-pipeline-ref object))
      (cons 'tag (gitlab-data-field "tag" raw))
      (cons 'source (gitlab-pipeline-source object))
      (cons 'created_at (gitlab-pipeline-created-at object))
      (cons 'updated_at (gitlab-pipeline-updated-at object))
      (cons 'web_url (gitlab-pipeline-web-url object)))
     (gitlab-pipeline--fields object))))

(cl-defmethod gitlab-detail-map ((object gitlab-job))
  "Return the ordered detail map of job OBJECT.
The field order follows the raw answer, and the values come from the
normalized slots of OBJECT where the struct holds them."
  (let ((raw (gitlab-job-raw object)))
    (gitlab--detail-map-entries
     object
     (list
      (cons 'id (gitlab-job-id object))
      (cons 'name (gitlab-job-name object))
      (cons 'stage (gitlab-job-stage object))
      (cons 'status (gitlab-job-status object))
      (cons 'ref (gitlab-job-ref object))
      (cons 'duration (gitlab-data-field "duration" raw))
      (cons 'queued_duration (gitlab-data-field "queued_duration" raw))
      (cons 'started_at (gitlab-job-started-at object))
      (cons 'finished_at (gitlab-job-finished-at object))
      (cons 'created_at (gitlab-job-created-at object))
      (cons 'allow_failure (gitlab-data-field "allow_failure" raw))
      (cons 'web_url (gitlab-job-web-url object))
      (cons 'pipeline (gitlab-job-pipeline object)))
     (mapcar #'car raw))))

(defun gitlab-pipeline--title (id data)
  "Return the title line of pipeline ID with DATA.
ID is the object ID and DATA the decoded answer."
  (declare (side-effect-free t))
  (format "Pipeline #%s %s" (gitlab-data-id-string id)
          (gitlab-pipeline-status
           (gitlab-pipeline-from-json data))))

(defun gitlab-pipeline-insert-jobs ()
  "Insert the jobs of the current pipeline as a group section.
Every job is a child section, so a render keeps the place of the
reader on a job row.  The oldest job comes first, because GitLab
answers the jobs array newest first.  The duration column and the
identifier column align their values to the right, as a printed
table does."
  (let ((jobs (gitlab-pipeline-job-list
               (gitlab-pipeline-from-json gitlab--buffer-data))))
    (insert "\n")
    (magit-insert-section (gitlab-group "Jobs")
      (gitlab--insert-group-heading "Jobs")
      (if (null jobs)
          (insert "No jobs.\n")
        (let* ((name-width (max 12 gitlab-pipeline-job-name-width))
               (header (format (format "%%-12s %%-12s %%-%ds %%%ds %%14s\n"
                                       name-width
                                       gitlab-pipeline-job-duration-width)
                               "Status" "Stage" "Name"
                               "Duration" "ID")))
          (insert (gitlab--propertize header 'gitlab-table-header))
          (dolist (job jobs)
            (gitlab-pipeline--insert-job job name-width)))))))

(defun gitlab-pipeline--insert-job (job name-width)
  "Insert one JOB row with NAME-WIDTH for the name column.
The row is one child section of the jobs group, and it is one text
button, so the mouse face covers the row without joining the rows
above and below, and a click or a tooltip reaches the job from any
cell.  The navigation properties stay on the whole row, so RET
offers the job from any cell too."
  (let* ((job (gitlab-job-from-json job))
         (id (or (gitlab-job-id job) ""))
         (status (gitlab-job-status job))
         (stage (gitlab-job-stage job))
         (name (gitlab-job-name job))
         (duration (gitlab--format-duration
                    (gitlab-job-duration job)))
         (help (format "Job %s (%s)" name id))
         (status-cell (gitlab--propertize (format "%-12s" status)
                                          (or (gitlab--status-face status)
                                              'default))))
    (magit-insert-section (gitlab-job id)
      (let ((start (point)))
        (insert (format (format "%%s %%-12s %%-%ds %%%ds %%14s"
                                name-width
                                gitlab-pipeline-job-duration-width)
                        status-cell stage name duration id))
        (add-text-properties start (point)
                             (list 'gitlab-job-id id
                                   'gitlab-job-name name))
        (gitlab--buttonize start (point) help)
        (insert "\n")))))

(defun gitlab-pipeline--children ()
  "Return the job rows of the current pipeline buffer in display order.
Every entry is a cons of the job ID and the job name.  The table
rows fix that order, so the table and the sibling commands never
disagree.  The table lists the oldest job first, because the
domain job list sorts a pipeline's jobs by job ID."
  (save-excursion
    (goto-char (point-min))
    (let (entries)
      (while (not (eobp))
        (when-let* ((id (get-text-property (point) 'gitlab-job-id)))
          (push (cons id (get-text-property (point) 'gitlab-job-name))
                entries))
        (forward-line 1))
      (nreverse entries))))

(defun gitlab-pipeline--goto-job (job-id)
  "Move point to the row of JOB-ID."
  (gitlab--goto-property 'gitlab-job-id job-id))

(defun gitlab-pipeline-job-id-at-point ()
  "Return the job ID at point in a pipeline buffer, or nil."
  (get-text-property (point) 'gitlab-job-id))

(defun gitlab-pipeline-open-job-at-point ()
  "Open the job log of the job at point."
  (interactive nil gitlab-pipeline-mode)
  (let ((id (gitlab-pipeline-job-id-at-point))
        (name (get-text-property (point) 'gitlab-job-name)))
    (if id
        (gitlab-display-job-log id name gitlab--id)
      (user-error "No job at point"))))

(define-derived-mode gitlab-pipeline-mode gitlab-detail-mode
  "GitLab Pipeline"
  "Display one GitLab CI pipeline.
The pipeline fields occupy the top of the buffer and the jobs
table the bottom.  RET on a job opens its log.  `g' refreshes the
pipeline and its jobs."
  :group 'gitlab
  :interactive nil
  (setq-local gitlab--kind 'pipeline)
  (setq-local gitlab--label "GitLab pipeline")
  (setq-local gitlab--parent-function #'gitlab-list-pipelines)
  (setq-local gitlab--parent-identity-function
              (lambda () (list #'gitlab-pipeline-list-mode nil)))
  (setq-local gitlab--parent-label "pipeline list")
  (setq-local gitlab--children-function #'gitlab-pipeline--children)
  (setq-local gitlab--sibling-open-function
              (lambda (id _name) (gitlab-display-pipeline id)))
  (setq-local gitlab--fetch-function #'gitlab-pipeline--fetch)
  (setq-local gitlab--sections-hook 'gitlab-pipeline-sections-hook)
  (setq-local gitlab--title-function #'gitlab-pipeline--title)
  (setq-local gitlab--field-keys-function #'gitlab-pipeline--fields))

(define-key gitlab-pipeline-mode-map (kbd "C-c C-j")
  #'gitlab-pipeline-open-job-at-point)

(defun gitlab-pipeline--buffer-name (pipeline-id &optional context)
  "Return the detail buffer name for PIPELINE-ID.
CONTEXT is the project identity of the display buffer, nil when the
project is unknown."
  (if context
      (format "*GitLab Pipeline %s#%s*" context pipeline-id)
    (format "*GitLab Pipeline #%s*" pipeline-id)))

;;;###autoload
(defun gitlab-display-pipeline (&optional pipeline-id repository)
  "Display the pipeline with PIPELINE-ID in its own buffer.
REPOSITORY names the project and the instance of the pipeline, and
it defaults to the project of the current directory or to the set
`gitlab-repository'.  A pipeline of another project opens in its
own buffer.  Interactively, PIPELINE-ID is read with completion
from the cached list."
  (interactive)
  (if pipeline-id
      (let ((id (gitlab-data-id-string pipeline-id)))
        (gitlab--show-detail #'gitlab-pipeline--buffer-name
                             #'gitlab-pipeline-mode
                             id repository))
    (list-collection-display
     (gitlab-read--collection 'pipeline #'gitlab-pipeline--open-list)
     "Pipeline: ")))

;;; Job log

(defcustom gitlab-job-log-show-timestamps t
  "Non-nil if the job log shows the prefix of a trace line.
GitLab writes an ISO 8601 timestamp in front of every line when
the job enables runner timestamps.  A stream identifier such as
00O, 01O, 01E or 00O+ follows the timestamp.  A nil value hides
the timestamp, the identifier and the space before the text,
without dropping the received text, so
`gitlab-job-log-toggle-timestamps' shows the prefix again."
  :type 'boolean
  :group 'gitlab)

(defcustom gitlab-job-log-show-duration t
  "Non-nil if the job log shows a duration in the mode line.
The section sits on the right edge of the mode line and reports the
number of trace lines that carry a timestamp and the time between
the first and the last of them.  Without an active region it
reports the whole trace.  With an active region it reports the
selection alone and marks the values as the values of the region,
because the total duration of the log says nothing about a reader
who measures one step.  A log with fewer than two stamped lines
shows no section."
  :type 'boolean
  :group 'gitlab)

(defvar-local gitlab-job-log--process nil
  "Streaming trace process of the current job log buffer.")

(defvar-local gitlab-job-log--name nil
  "Human name of the job in the current job log buffer.")

(defvar-local gitlab-job-log--pipeline-id nil
  "ID of the pipeline that holds the job of the current job log.
A job log opened from a pipeline buffer or restored from a
bookmark knows its pipeline.  A nil value asks GitLab once, in
`gitlab-job-log-pipeline-id'.")

(defvar-local gitlab-job-log--finished nil
  "Non-nil if the trace process of the current buffer finished.")

(defvar-local gitlab-job-log--pending nil
  "Tail of the trace that waits for the end of its line.
A process filter receives arbitrary chunks, so an incomplete line
stays here until the next chunk or until the process ends.")

(defvar-local gitlab-job-log--banner t
  "Non-nil if the buffer holds no line of the trace itself.
The empty lines before the first trace line belong to the banner
of glab and never reach the buffer.")

(defvar-local gitlab-job-log--mode-line-base nil
  "Mode line format of the job log buffer without the duration section.
`gitlab-job-log--mode-line-format-base' builds it, and
`gitlab-job-log--mode-line-format' appends the section to it.")

(defvar-local gitlab-job-log--mode-line-cache ""
  "Duration section of the mode line, as last installed.
An unchanged string never rebuilds `mode-line-format'.")

(defvar-local gitlab-job-log--mode-line-state nil
  "Region and buffer state that `gitlab-job-log--mode-line-cache' came from.
`gitlab-job-log--mode-line-maybe-update' compares it against the
current state.")

(defvar-local gitlab-job-log--first-time nil
  "Time of the first trace line that carries a timestamp, in seconds.
`gitlab-job-log--record-line-time' fills it when such a line
arrives, so the total duration of the mode line needs no scan of
the buffer.")

(defvar-local gitlab-job-log--last-time nil
  "Time of the last trace line that carries a timestamp, in seconds.
`gitlab-job-log--record-line-time' fills it when such a line
arrives.")

(defvar-local gitlab-job-log--stamped-lines 0
  "Number of trace lines that carry a timestamp.
`gitlab-job-log--record-line-time' counts them.")

(defconst gitlab-job-log--banner-regexps
  '("\\`Getting job trace\\.\\.\\.\\'"
    "\\`Showing logs for .+ job #[0-9]+\\.\\'")
  "Lines that `glab ci trace' writes before the trace itself.
The command prints them on every run, so the buffer drops them.")

(defconst gitlab-job-log--timestamp-regexp
  (concat "\\(?:\\r\\)?"
          "\\([0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}"
          "T[0-9]\\{2\\}:[0-9]\\{2\\}:[0-9]\\{2\\}"
          "\\(?:\\.[0-9]+\\)?Z\\)[ \t]")
  "Regexp that matches the timestamp prefix of a trace line.
GitLab prefixes a line with an ISO 8601 timestamp and a stream
identifier such as 00O.  Group 1 is the timestamp.")

(defconst gitlab-job-log--stream-regexp
  "[ \t]+\\([0-9][0-9][A-Z]\\+?\\)[ \t]?"
  "Regexp that matches the stream identifier after a timestamp.
GitLab writes 00O for the runner, 01O for the standard output,
01E for the standard error and 00O+ for the boundary of a
section.  Group 1 is the identifier.")

(defconst gitlab-job-log--section-regexp
  (concat "section_\\(start\\|end\\):\\([0-9]+\\):"
          "\\([[:alnum:]_.-]+\\)\\(?:\\[[^]\n]*\\]\\)?")
  "Regexp that matches a section marker of a job trace.
GitLab writes section_start:UNIX:NAME[collapsed=true] before a
section and section_end:UNIX:NAME after it.  Group 1 holds start
or end, group 2 the UNIX time and group 3 the name.")

(defconst gitlab-job-log--section-heading-regexp
  "^.*section_start:[0-9]+:"
  "Regexp that matches the heading line of a section.
The line starts with the timestamp prefix of the trace, so the
regexp looks for the marker anywhere before the end of the line.")

(defvar-local gitlab-job-log--sections nil
  "Open sections of the current job log, innermost first.
Each entry holds the section name, a marker at the start of its
marker line, a marker at the start of the marker text, a marker
at the end of the marker text, the UNIX time of the marker and
the nesting depth of the section.  A top level section has depth
0, and a nested section has the length of the open stack before
its start marker.")

(put 'gitlab-job-log--sections 'permanent-local t)

(defconst gitlab-job-log--hidden-prefix 'gitlab-job-log-hidden-prefix
  "Value of the `invisible' property that hides a trace prefix.
`gitlab-job-log-mode' puts the symbol into `buffer-invisibility-spec',
so a custom spec that names other symbols alone keeps the prefix
hidden too.")

(defvar-local gitlab-job-log--collapsed nil
  "Names of the sections that the current buffer keeps folded.
A restart of the trace erases the buffer, so the list holds the
folds of the old text and the helper applies them again.  The
value stays in the buffer and never reaches a file.")

(put 'gitlab-job-log--collapsed 'permanent-local t)

(defun gitlab-job-log--kill ()
  "Delete the streaming process of the current job log buffer."
  (when (processp gitlab-job-log--process)
    (delete-process gitlab-job-log--process))
  (setq gitlab-job-log--process nil))

(put 'gitlab-job-log--kill 'permanent-local-hook t)

(defun gitlab-job-log--set-header (text &optional face)
  "Set the header line of the current buffer to TEXT with FACE."
  (setq-local header-line-format
              (propertize (format " %s" text) 'face face)))

(defun gitlab-job-log--banner-line-p (line)
  "Return non-nil when LINE is a line of the banner of glab."
  (declare (side-effect-free t))
  (cl-some (lambda (regexp) (string-match-p regexp line))
           gitlab-job-log--banner-regexps))

(defun gitlab-job-log--prefix-end (timestamp-end)
  "Return the end of the trace prefix that starts with a timestamp.
TIMESTAMP-END bounds the timestamp itself.  A stream identifier
such as 00O, 01O, 01E or 00O+ follows the timestamp.  Without an
identifier the prefix holds the one separator that the timestamp
regexp consumed, so the text of the line starts at column 0.  The
helper keeps every further space, because such a space belongs to
the text."
  (save-excursion
    (goto-char timestamp-end)
    (if (looking-at gitlab-job-log--stream-regexp)
        (match-end 0)
      (1+ timestamp-end))))

(defun gitlab-job-log--apply-timestamps (start end)
  "Apply the timestamp option to the lines between START and END.
The helper marks the prefix of each trace line, the timestamp and
the stream identifier, with the text property
`gitlab-job-log-timestamp', gives the timestamp alone the face
`gitlab-date', and hides the prefix when
`gitlab-job-log-show-timestamps' is nil.  The helper hides the
prefix with the `invisible' property, because Emacs draws the
cursor at the end of the previous line when point sits in a
`display' range with an empty string at the start of a line.  A
hidden end marker stays hidden, because the option says nothing
about it."
  (save-excursion
    (let ((inhibit-read-only t))
      (goto-char start)
      (while (< (point) end)
        (unless (get-text-property (point) 'gitlab-job-log-section-end)
          (when (looking-at gitlab-job-log--timestamp-regexp)
            (let ((prefix (match-beginning 1))
                  (timestamp-end (match-end 1))
                  (prefix-end (gitlab-job-log--prefix-end (match-end 1))))
              (add-text-properties prefix prefix-end
                                   '(gitlab-job-log-timestamp t))
              (put-text-property prefix timestamp-end 'face 'gitlab-date)
              (if gitlab-job-log-show-timestamps
                  (remove-text-properties prefix prefix-end
                                          '(invisible nil))
                (put-text-property prefix prefix-end 'invisible
                                   gitlab-job-log--hidden-prefix)))))
        (forward-line 1)))))

(defun gitlab-job-log--delete-trailing-carriage-returns (start)
  "Delete the carriage returns at the end of the line at START.
GitLab ends a trace line with `\\r\\e[0K', which overwrites the
line on a terminal.  The ANSI conversion drops the escape
sequence, and the log keeps whole lines, so the carriage return
would only show as ^M."
  (save-excursion
    (goto-char start)
    (end-of-line)
    (let ((inhibit-read-only t))
      (while (eq (char-before) ?\r)
        (delete-char -1)))))

(defun gitlab-job-log--insert-line (line)
  "Insert one complete LINE of trace output into the current buffer.
The helper drops the banner of glab and, according to
`gitlab-job-log-show-timestamps', the prefix of the line.  It
removes the trailing carriage return of the redraw sequence.  A
section marker becomes its header line, and new output reopens a
section that a fold closed."
  (unless (or (gitlab-job-log--banner-line-p line)
              (and gitlab-job-log--banner (string-blank-p line)))
    (setq gitlab-job-log--banner nil)
    ;; The fold of a section that ended the buffer hides the newline
    ;; above this line, and Emacs would then draw this line on the row
    ;; of the folded header.
    (gitlab-job-log--keep-final-newline-visible)
    (let ((start (gitlab-cli--insert-chunk (concat line "\n"))))
      (gitlab-job-log--delete-trailing-carriage-returns start)
      ;; Inserted text inherits properties from the line above, which
      ;; may hide a folded section or the text of an end marker.
      (let ((inhibit-read-only t))
        (remove-list-of-text-properties
         start (point-max)
         '(invisible display gitlab-job-log-section-start
           gitlab-job-log-section-name gitlab-job-log-section-duration
           gitlab-job-log-section-lines gitlab-job-log-section-end)))
      (gitlab-job-log--apply-timestamps start (point-max))
      (gitlab-job-log--record-line-time start)
      (unless (gitlab-job-log--apply-section start (point-max))
        (gitlab-job-log--reveal-open-section))
      (set-buffer-modified-p nil))))

(defconst gitlab-job-log--indent-width 2
  "Number of spaces that one nesting level adds before a header.")

(defun gitlab-job-log--line-count-string (lines)
  "Return LINES as a count of lines, in the singular for one."
  (declare (pure t) (side-effect-free t))
  (format "%d line%s" lines (if (= lines 1) "" "s")))

(defun gitlab-job-log--section-header (name &optional duration lines depth)
  "Return the header text of the section NAME.
DURATION counts the seconds between the start marker and the end
marker, and LINES counts the trace lines between them.  DEPTH is
the nesting depth of the section, so a nested header indents to
show its parent.  A section without an end marker shows neither a
duration nor a line count."
  (declare (pure t) (side-effect-free t))
  (concat (make-string (* gitlab-job-log--indent-width (or depth 0)) ?\s)
          (cond
           ((and duration lines)
            (format "── %s (%s, %s) ── " name
                    (gitlab-job-log--duration-string duration)
                    (gitlab-job-log--line-count-string lines)))
           (duration
            (format "── %s (%s) ── " name
                    (gitlab-job-log--duration-string duration)))
           (t (format "── %s ── " name)))))

(defun gitlab-job-log--show-section-header (start end name
                                                  &optional duration lines
                                                  depth)
  "Show the header of the marker text between START and END.
NAME is the section name, DURATION the optional number of seconds
and LINES the optional number of trace lines between the start
marker and the end marker.  DEPTH is the nesting depth of the
section."
  (let ((inhibit-read-only t))
    (put-text-property
     start end 'display
     (propertize (gitlab-job-log--section-header name duration lines depth)
                 'face 'gitlab-title))))

(defun gitlab-job-log--section-line-count (start end)
  "Return the count of trace lines between START and END.
START is the line start of the start marker, and END the line
start of the end marker before the end marker joins the line
above.  The helper leaves the line of the start marker out and
counts every line between, so a blank line and the line of a
nested section count."
  (if (or (not start) (<= end start))
      0
    (max 0 (1- (count-lines start end)))))

(defun gitlab-job-log--marker-start (position floor)
  "Return the start of the section marker that ends at POSITION.
GitLab writes a carriage return before the marker and glab may pass
an escape sequence through, so the header covers both.  Stop at
FLOOR."
  (save-excursion
    (goto-char position)
    (while (and (> (point) floor) (memq (char-before) '(?\r ?\e)))
      (backward-char 1))
    (point)))

(defun gitlab-job-log--marker-end (position limit)
  "Return the end of the section marker that starts at POSITION.
GitLab writes a carriage return after the marker and glab may pass
an escape sequence through, so the header covers both.  LIMIT
bounds the search."
  (save-excursion
    (goto-char position)
    (while (and (< (point) limit) (memq (char-after) '(?\r ?\e)))
      (forward-char 1))
    (point)))

(defun gitlab-job-log--keep-final-newline-visible ()
  "Stop every fold of the current buffer from hiding the last newline.
A subtree that ends the buffer reaches `point-max', so
`outline-hide-subtree' hides the newline of its last line too.
Emacs drops the line break of an invisible newline, so the next
trace line would draw on the row of the folded header.  A close
folds its section before the output of the next section arrives,
so a live trace folds every section at the end of the buffer.  A
fold of the text that already follows its section never hides a
newline, and this helper gives both folds one shape."
  (when (eq (char-before (point-max)) ?\n)
    (dolist (overlay (overlays-in (point-min) (point-max)))
      (when (and (eq (overlay-get overlay 'invisible) 'outline)
                 (= (overlay-end overlay) (point-max)))
        (move-overlay overlay (overlay-start overlay)
                      (1- (point-max)))))))

(defun gitlab-job-log--hide-section (position)
  "Hide the body of the section whose heading line starts at POSITION.
Do nothing when the line at POSITION is no heading line."
  (save-excursion
    (goto-char position)
    (when (looking-at outline-regexp)
      (let ((inhibit-read-only t))
        (outline-hide-subtree)
        (gitlab-job-log--keep-final-newline-visible)))))

(defun gitlab-job-log--reveal-open-section ()
  "Show the section that the trace writes into.
A folded section opens again when new output arrives, so a live
trace never hides behind a fold."
  (when-let* ((entry (car gitlab-job-log--sections))
              (line-start (marker-position (nth 1 entry))))
    (save-excursion
      (goto-char line-start)
      (when (and (looking-at outline-regexp)
                 (outline-invisible-p (line-end-position)))
        (let ((inhibit-read-only t))
          (outline-show-subtree))))))

(defun gitlab-job-log--push-section (line-start marker-start marker-end
                                                name time)
  "Record the open section of the line at LINE-START.
MARKER-START and MARKER-END bound the marker text, NAME is the
section name and TIME the UNIX time of the marker.  The name
becomes a text property of the marker, so the imenu index and the
fold record read it without a search of the buffer text.  The
depth of the section is the length of the open stack, so a nested
header indents."
  (let ((depth (length gitlab-job-log--sections)))
    (push (list name (copy-marker line-start) (copy-marker marker-start)
                (copy-marker marker-end) time depth)
          gitlab-job-log--sections)
    (gitlab-job-log--show-section-header marker-start marker-end name
                                         nil nil depth))
  (let ((inhibit-read-only t))
    (add-text-properties line-start marker-end
                         (list 'gitlab-job-log-section-start t
                               'gitlab-job-log-section-name name))))

(defun gitlab-job-log--take-section (name)
  "Remove the open section NAME from the stack and return its entry.
A section that opened after NAME and never closed goes too, so a
missing end marker never breaks the stack."
  (when-let* ((entry (assoc name gitlab-job-log--sections)))
    (setq gitlab-job-log--sections
          (cdr (memq entry gitlab-job-log--sections)))
    entry))

(defun gitlab-job-log--close-section (line-start name time)
  "Close the section of the marker line that starts at LINE-START.
NAME is the section name and TIME the UNIX time of the end marker.
The helper fills the duration of the header and hides the marker
text.  The marker joins the line above instead of keeping a line
of its own, because a hidden newline inside a folded section makes
Emacs draw the header of the next section on the same line.  The
helper folds the section again when the buffer recorded it as
folded."
  (let* ((entry (gitlab-job-log--take-section name))
         (line-end (save-excursion (goto-char line-start)
                                   (line-end-position)))
         (join (> line-start (point-min)))
         (start-line (and entry (marker-position (nth 1 entry))))
         ;; Count before the join, because the join deletes the newline
         ;; above the end marker.
         (lines (if start-line
                    (gitlab-job-log--section-line-count start-line
                                                        line-start)
                  0)))
    (let ((inhibit-read-only t))
      ;; A marker line at the start of the buffer has no line above, so
      ;; it hides together with its newline.
      (add-text-properties line-start
                           (if join line-end
                             (min (point-max) (1+ line-end)))
                           '(display "" gitlab-job-log-section-end t))
      (when join
        (delete-region (1- line-start) line-start)))
    (when entry
      (gitlab-job-log--show-section-header
       (marker-position (nth 2 entry))
       (marker-position (nth 3 entry))
       name
       (max 0 (- time (nth 4 entry)))
       lines
       (nth 5 entry))
      ;; A later imenu entry reads the duration and the line count of
      ;; the closed section.
      (let ((inhibit-read-only t))
        (put-text-property (marker-position (nth 1 entry))
                           (marker-position (nth 3 entry))
                           'gitlab-job-log-section-duration
                           (max 0 (- time (nth 4 entry))))
        (put-text-property (marker-position (nth 1 entry))
                           (marker-position (nth 3 entry))
                           'gitlab-job-log-section-lines
                           lines))
      (when (member name gitlab-job-log--collapsed)
        (gitlab-job-log--hide-section (marker-position (nth 1 entry)))))))

(defun gitlab-job-log--delete-carriage-returns (start end)
  "Delete the carriage returns between START and END.
GitLab ends a line with `\\r\\e[0K', which a terminal uses to
overwrite the line.  The log keeps whole lines, so the ANSI
conversion drops the escape sequence and leaves a carriage
return that a reader sees as ^M."
  (save-excursion
    (goto-char start)
    (let ((inhibit-read-only t)
          (limit (copy-marker end)))
      (unwind-protect
          (while (search-forward "\r" limit t)
            (delete-char -1))
        (set-marker limit nil)))))

(defun gitlab-job-log--apply-section (start end)
  "Handle the section marker of the line between START and END.
Return non-nil when the line holds a marker.  The helper reads the
marker before the carriage returns of the line go, because a
carriage return ends the name of a marker and keeps the message
that follows it out of the name.  The marker line then loses its
carriage returns, so neither a header nor an end marker keeps the
^M of the redraw sequence."
  (save-excursion
    (goto-char start)
    (when (re-search-forward gitlab-job-log--section-regexp end t)
      (let* ((line-start (line-beginning-position))
             (line-end (copy-marker (line-end-position)))
             (kind (match-string-no-properties 1))
             (time (string-to-number (match-string-no-properties 2)))
             (name (match-string-no-properties 3))
             (marker-start (copy-marker
                            (gitlab-job-log--marker-start
                             (match-beginning 0) start)))
             (marker-end (copy-marker
                          (gitlab-job-log--marker-end
                           (match-end 0) line-end))))
        (unwind-protect
            (progn
              (gitlab-job-log--delete-carriage-returns line-start line-end)
              (if (string= kind "start")
                  (gitlab-job-log--push-section line-start marker-start
                                                marker-end name time)
                (gitlab-job-log--close-section line-start name time))
              t)
          (set-marker marker-start nil)
          (set-marker marker-end nil)
          (set-marker line-end nil))))))

(defun gitlab-job-log--replaced-p (position string)
  "Return non-nil when a copy leaves out POSITION of STRING.
The log hides a hidden timestamp prefix, the text of a section
marker and the text of an end marker with text properties, so a copy
matches what the buffer shows."
  (declare (pure t) (side-effect-free t))
  (or (stringp (get-text-property position 'display string))
      (get-text-property position 'invisible string)
      (get-text-property position 'gitlab-job-log-section-start string)
      (get-text-property position 'gitlab-job-log-section-end string)))

(defun gitlab-job-log--replaced-ranges (string)
  "Return the ranges of STRING that a copy leaves out.
The ranges come in order and never overlap."
  (declare (pure t) (side-effect-free t))
  (let ((length (length string))
        (position 0)
        ranges)
    (while (< position length)
      (let ((next (min (next-single-property-change
                        position 'display string length)
                       (next-single-property-change
                        position 'invisible string length)
                       (next-single-property-change
                        position 'gitlab-job-log-section-start
                        string length)
                       (next-single-property-change
                        position 'gitlab-job-log-section-end
                        string length))))
        (when (gitlab-job-log--replaced-p position string)
          (push (cons position next) ranges))
        (setq position next)))
    (nreverse ranges)))

(defun gitlab-job-log--strip-replaced (string)
  "Return STRING without the text that a copy leaves out.
A line that keeps no text keeps no newline either, so a hidden end
marker or the header of a section never leaves an empty line
behind."
  (declare (pure t) (side-effect-free t))
  (let* ((length (length string))
         (keep (make-vector length t)))
    (dolist (range (gitlab-job-log--replaced-ranges string))
      (let ((index (car range)))
        (while (< index (cdr range))
          (aset keep index nil)
          (setq index (1+ index)))))
    (let ((line-start 0))
      (while (< line-start length)
        (let* ((newline (string-search "\n" string line-start))
               (line-end (or newline length))
               (kept nil)
               (dropped nil)
               (index line-start))
          (while (< index line-end)
            (if (aref keep index)
                (setq kept t)
              (setq dropped t))
            (setq index (1+ index)))
          (when (and dropped (not kept) newline)
            (aset keep newline nil))
          (setq line-start (1+ line-end)))))
    (let ((parts nil)
          (position 0))
      (while (< position length)
        (let ((next position))
          (if (aref keep position)
              (progn
                (while (and (< next length) (aref keep next))
                  (setq next (1+ next)))
                (push (substring string position next) parts))
            (while (and (< next length) (not (aref keep next)))
              (setq next (1+ next))))
          (setq position next)))
      (apply #'concat (nreverse parts)))))

(defun gitlab-job-log--filter-buffer-substring (beg end delete)
  "Return the text between BEG and END without the replaced ranges.
DELETE non-nil asks for the deletion of the region, as
`filter-buffer-substring' documents.  A hidden timestamp prefix, a
section header and an end marker leave the copy, so a kill
command never saves text that a reader did not see."
  (let ((string (if delete
                    (delete-and-extract-region beg end)
                  (buffer-substring beg end))))
    (gitlab-job-log--strip-replaced string)))

(defun gitlab-job-log--section-starts ()
  "Return the start of every section marker of the current buffer.
The positions come in buffer order.  The helper reads the text
property `gitlab-job-log-section-start', so a marker that shares a
line with the marker of its neighbour never confuses it."
  (let (starts
        (position (point-min)))
    (save-excursion
      (while (< position (point-max))
        (when (get-text-property position 'gitlab-job-log-section-start)
          (push position starts))
        (setq position (or (next-single-property-change
                            position 'gitlab-job-log-section-start
                            nil (point-max))
                           (point-max)))))
    (nreverse starts)))

(defun gitlab-job-log--collapsed-names ()
  "Return the names of the folded sections of the current buffer.
`gitlab-job-log--start' calls this before it erases the buffer, so
a restart keeps the folds of the old trace."
  (let (names)
    (dolist (position (gitlab-job-log--section-starts))
      (save-excursion
        (goto-char position)
        (when (outline-invisible-p (line-end-position))
          (push (get-text-property position 'gitlab-job-log-section-name)
                names))))
    names))

(defun gitlab-job-log--enclosing-heading ()
  "Return the start of the heading line of the section around point.
Return nil when point sits above the first section."
  (save-excursion
    (beginning-of-line)
    (if (looking-at outline-regexp)
        (point)
      (when (re-search-backward outline-regexp nil t)
        (point)))))

(defun gitlab-job-log-toggle-section ()
  "Fold or unfold the section around point.
The command works on every line of a section, not only on the line
that shows its header, so a reader folds a long step from the
middle of it."
  (interactive nil gitlab-job-log-mode)
  (let ((heading (gitlab-job-log--enclosing-heading)))
    (unless heading
      (user-error "No GitLab section at point"))
    (save-excursion
      (goto-char heading)
      (outline-toggle-children)
      (gitlab-job-log--keep-final-newline-visible))))

(defun gitlab-job-log--imenu-index ()
  "Return an imenu index of the sections of the current job log.
The label holds the section name and, once the end marker arrived,
the duration and the line count of the section.  The helper reads
all three from the text properties of the start marker, so the
index follows a marker that shares a line with the marker of its
neighbour."
  (let (index)
    (dolist (position (gitlab-job-log--section-starts))
      (save-excursion
        (goto-char position)
        (let* ((name (get-text-property position
                                        'gitlab-job-log-section-name))
               (duration (get-text-property
                          position 'gitlab-job-log-section-duration))
               (lines (get-text-property
                       position 'gitlab-job-log-section-lines))
               (label (cond
                       ((and duration lines)
                        (format "%s (%s, %s)" name
                                (gitlab-job-log--duration-string duration)
                                (gitlab-job-log--line-count-string lines)))
                       (duration
                        (format "%s (%s)" name
                                (gitlab-job-log--duration-string duration)))
                       (t name))))
          (push (cons label (line-beginning-position)) index))))
    (nreverse index)))

(defun gitlab-job-log--tail-p ()
  "Return non-nil when new output follows the end of the log.
The log follows only when point sits on the last line of a buffer
that already holds text.  An empty log therefore keeps point at its
start, and a reader who moves point away from the end stops the
follow until the reader returns to the end."
  (and (eobp) (not (bobp))))

(defun gitlab-job-log--write (chunk)
  "Write one CHUNK of trace output into the current buffer.
The helper keeps the tail of the previous chunk, so a line that a
chunk cut in two reaches the buffer as one line.  It follows the
tail when `gitlab-job-log--tail-p' holds before the write."
  (let* ((follow (gitlab-job-log--tail-p))
         (text (concat gitlab-job-log--pending chunk))
         (lines (split-string text "\n"))
         (tail (car (last lines))))
    (setq gitlab-job-log--pending tail)
    (dolist (line (butlast lines))
      (gitlab-job-log--insert-line line))
    (when follow
      (goto-char (point-max)))
    (gitlab-job-log--mode-line-maybe-update 'stream)))

(defun gitlab-job-log--flush ()
  "Write the incomplete line that waits for its end."
  (let ((follow (gitlab-job-log--tail-p))
        (line gitlab-job-log--pending))
    (setq gitlab-job-log--pending nil)
    (when (and line (not (string-empty-p line)))
      (gitlab-job-log--insert-line line))
    (when follow
      (goto-char (point-max))))
  (gitlab-job-log--mode-line-maybe-update))

(defun gitlab-job-log--filter (process chunk)
  "Write the output of PROCESS that arrives in CHUNK into its buffer."
  (let ((buffer (process-buffer process)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (gitlab-job-log--write chunk)))))

(defun gitlab-job-log--timestamp-value (timestamp)
  "Return TIMESTAMP as a time value in seconds.
TIMESTAMP has the form that `gitlab-job-log--timestamp-regexp'
matches, so the fields sit at fixed offsets."
  (declare (pure t) (side-effect-free t))
  (let ((fraction (if (string-match "\\.\\([0-9]+\\)" timestamp)
                      (string-to-number
                       (concat "0." (match-string 1 timestamp)))
                    0)))
    (float-time
     (encode-time
      (list (+ (string-to-number (substring timestamp 17 19)) fraction)
            (string-to-number (substring timestamp 14 16))
            (string-to-number (substring timestamp 11 13))
            (string-to-number (substring timestamp 8 10))
            (string-to-number (substring timestamp 5 7))
            (string-to-number (substring timestamp 0 4))
            nil t t)))))

(defun gitlab-job-log--line-time ()
  "Return the timestamp at the start of the current line, or nil."
  (when (looking-at gitlab-job-log--timestamp-regexp)
    (gitlab-job-log--timestamp-value (match-string 1))))

(defun gitlab-job-log--record-line-time (start)
  "Record the timestamp of the trace line that starts at START.
The mode line reports the duration of the whole trace, so it needs
the time of the first and of the last stamped line and the count of
them.  The helper updates the three values when a line arrives, so
a long trace costs the mode line no scan of the buffer."
  (save-excursion
    (goto-char start)
    (when-let* ((time (gitlab-job-log--line-time)))
      (unless gitlab-job-log--first-time
        (setq gitlab-job-log--first-time time))
      (setq gitlab-job-log--last-time time)
      (setq gitlab-job-log--stamped-lines
            (1+ gitlab-job-log--stamped-lines)))))

(defun gitlab-job-log--region-span ()
  "Return the count and the duration of the active region as a cons.
The count holds the trace lines with a timestamp, and the duration
runs from the first such line to the last.  Return nil without an
active region, with the option off, or with fewer than two stamped
lines.  A line without a timestamp neither starts nor ends the
span.  The helper reads both bounds before it moves point, because
the bounds read point and the mark."
  (when (and gitlab-job-log-show-duration (use-region-p))
    (let ((start-point (region-beginning))
          (end-point (gitlab--selection-end)))
      (save-excursion
        (save-restriction
          (widen)
          (let* ((start (progn (goto-char start-point)
                               (line-beginning-position)))
                 (end (progn (goto-char end-point)
                             (line-end-position)))
                 (first nil)
                 (last nil)
                 (count 0))
            (goto-char start)
            (while (and (< (point) end) (not (eobp)))
              (let ((time (gitlab-job-log--line-time)))
                (when time
                  (setq count (1+ count))
                  (unless first
                    (setq first time))
                  (setq last time)))
              (forward-line 1))
            (when (and first last (> count 1))
              (cons count (- last first)))))))))

(defun gitlab-job-log--duration-string (seconds)
  "Return SECONDS as a compact duration string.
Keep at most three decimals and drop the trailing zeroes, so a
whole second reads without a fraction.  The form grows by hours
and minutes only when needed."
  (declare (pure t) (side-effect-free t))
  (let* ((milliseconds (round (* 1000 (max 0 seconds))))
         (millis (% milliseconds 1000))
         (total (/ (- milliseconds millis) 1000))
         (secs (% total 60))
         (total-minutes (/ (- total secs) 60))
         (minutes (% total-minutes 60))
         (hours (/ (- total-minutes minutes) 60))
         (fraction (replace-regexp-in-string
                    "\\.?0+\\'" "" (format ".%03d" millis))))
    (cond
     ((> hours 0)
      (format "%dh %dm %d%ss" hours minutes secs fraction))
     ((> minutes 0)
      (format "%dm %d%ss" minutes secs fraction))
     (t (format "%d%ss" secs fraction)))))

(defun gitlab-job-log--total-span ()
  "Return the count and the duration of the whole trace as a cons.
The count holds the trace lines with a timestamp, and the duration
runs from the first such line to the last.  Return nil with the
option off or with fewer than two stamped lines.  The values come
from `gitlab-job-log--record-line-time', so the helper reads no
buffer text and a long trace costs it nothing."
  (when (and gitlab-job-log-show-duration
             gitlab-job-log--first-time
             (>= gitlab-job-log--stamped-lines 2))
    (cons gitlab-job-log--stamped-lines
          (- gitlab-job-log--last-time gitlab-job-log--first-time))))

(defun gitlab-job-log--mode-line-text ()
  "Return the duration section of the mode line, or the empty string.
An active region reports its own count and duration and marks them
as the values of the region, because the duration of the whole
trace says nothing about the step that a reader measures.  Without
an active region the section reports the whole trace."
  (cond
   ((not gitlab-job-log-show-duration) "")
   ((use-region-p)
    (if-let* ((span (gitlab-job-log--region-span)))
        (format " [%s in region, %s]"
                (gitlab-job-log--line-count-string (car span))
                (gitlab-job-log--duration-string (cdr span)))
      ""))
   ((when-let* ((span (gitlab-job-log--total-span)))
      (format " [%s, %s]"
              (gitlab-job-log--line-count-string (car span))
              (gitlab-job-log--duration-string (cdr span)))))
   (t "")))

(defun gitlab-job-log--mode-line-signature ()
  "Return a value that changes when the mode line section changes.
The section reports the active region or the whole trace, so point
motion inside an active region, a new selection and a new trace
line all change this value."
  (list (when (use-region-p)
          (cons (region-beginning) (gitlab--selection-end)))
        (buffer-chars-modified-tick)))

(defun gitlab-job-log--mode-line-format-base ()
  "Return the mode line format of the job log without its duration section.
The last construct of the default format fills the rest of the mode
line, so a section that follows it would sit past the right edge.
The helper drops that construct, which keeps the section on the
visible line in a terminal."
  (let ((base (default-value 'mode-line-format)))
    (if (eq (car (last base)) 'mode-line-end-spaces)
        (butlast base)
      base)))

(defun gitlab-job-log--mode-line-format (text)
  "Return a mode line format that shows TEXT at the right edge.
A base format that holds `mode-line-format-right-align' of its own
already right-aligns every construct behind that symbol, so TEXT goes
behind it and needs no second symbol.  A second symbol would align
the section against itself and push the whole right block off the
edge.  A base format without the symbol receives one."
  (append gitlab-job-log--mode-line-base
          (unless (memq 'mode-line-format-right-align
                        gitlab-job-log--mode-line-base)
            (list 'mode-line-format-right-align))
          (list text)))

(defun gitlab-job-log--update-mode-line ()
  "Rebuild the duration section of the mode line and install it.
The section right-aligns, so it sits on the right edge of the mode
line.  The helper rebuilds the format only when the text changes,
because `post-command-hook' runs it after every command."
  (setq gitlab-job-log--mode-line-state
        (gitlab-job-log--mode-line-signature))
  (let ((text (replace-regexp-in-string
               "%" "%%" (gitlab-job-log--mode-line-text) t t)))
    (unless (equal text gitlab-job-log--mode-line-cache)
      (setq gitlab-job-log--mode-line-cache text)
      (setq mode-line-format
            (if (string-empty-p text)
                gitlab-job-log--mode-line-base
              (gitlab-job-log--mode-line-format text)))))
  (force-mode-line-update))

(defun gitlab-job-log--mode-line-maybe-update (&optional stream)
  "Rebuild the duration section when its state changed.
`gitlab-job-log-mode' runs this from `post-command-hook', so a moved
point, a new selection or a new trace line reaches the mode line
without a redraw.  STREAM is non-nil for a chunk of the trace: a
chunk then leaves an active region alone, because a selection
behind the output keeps its span, and one scan of a large
selection per chunk would stall the stream.  The next command
reports the span again."
  (unless (and stream (use-region-p))
    (unless (equal (gitlab-job-log--mode-line-signature)
                   gitlab-job-log--mode-line-state)
      (gitlab-job-log--update-mode-line))))

(defun gitlab-job-log-toggle-timestamps ()
  "Show or hide the timestamp prefix of every trace line.
The prefix holds the timestamp and the stream identifier, so the
command leaves the text of each line at column 0.  It sets the
buffer-local value of `gitlab-job-log-show-timestamps' and applies
it to the lines that the buffer already holds."
  (interactive nil gitlab-job-log-mode)
  (setq-local gitlab-job-log-show-timestamps
              (not gitlab-job-log-show-timestamps))
  (let ((inhibit-read-only t))
    (with-silent-modifications
      (gitlab-job-log--apply-timestamps (point-min) (point-max))))
  (message "Job log prefix %s"
           (if gitlab-job-log-show-timestamps "shown" "hidden")))

(defun gitlab-job-log-pipeline-id ()
  "Return the ID of the pipeline that holds the current job, or nil.
The function prefers `gitlab-job-log--pipeline-id', which the
display command and a bookmark jump fill without a request.  A
nil value asks GitLab once for the details of the job and keeps
the answer, so the parent command works in a log that a bookmark,
an Org link or an xref definition opened."
  (unless gitlab-job-log--pipeline-id
    (setq-local gitlab-job-log--pipeline-id
                (gitlab-job-pipeline-id gitlab--id)))
  gitlab-job-log--pipeline-id)

(defun gitlab-job-log-go-to-parent ()
  "Open the pipeline buffer that holds the current job.
Signal `user-error' when GitLab names no pipeline for the job."
  (interactive nil gitlab-job-log-mode)
  (let ((pipeline-id (gitlab-job-log-pipeline-id)))
    (if pipeline-id
        (gitlab-display-pipeline pipeline-id)
      (user-error "No pipeline for job %s" gitlab--id))))

(defun gitlab-job-log-parent-identity ()
  "Return the identity of the pipeline that holds the current job.
The value is the pair of the pipeline detail mode and the pipeline
ID, so the sibling commands find the pipeline buffer by identity."
  (when-let* ((pipeline-id (gitlab-job-log-pipeline-id)))
    (list #'gitlab-pipeline-mode pipeline-id)))

(defun gitlab-job-log-open-sibling (job-id name)
  "Open the log of JOB-ID with NAME in the current pipeline.
The current log passes its pipeline on, so the opened log can walk
up without a request."
  (gitlab-display-job-log job-id name (gitlab-job-log-pipeline-id)))

(defun gitlab-job-log--start ()
  "Clear the current buffer and start the trace process.
The helper reads the folded sections of the old trace first, so a
restart folds the same sections again when their markers arrive.
It puts point on the first line, because a display command shows the
trace from its start.  It also clears the first time, the last time
and the stamped line count, because the mode line adds to those
values and an increment over the erased buffer would count the old
run twice."
  (gitlab-job-log--kill)
  (setq-local gitlab-job-log--collapsed (gitlab-job-log--collapsed-names))
  (setq gitlab-job-log--finished nil
        gitlab-job-log--sections nil
        gitlab-job-log--pending nil
        gitlab-job-log--first-time nil
        gitlab-job-log--last-time nil
        gitlab-job-log--stamped-lines 0
        gitlab-job-log--banner t)
  (let ((inhibit-read-only t))
    (erase-buffer))
  (goto-char (point-min))
  (set-buffer-modified-p nil)
  (gitlab-job-log--mode-line-maybe-update)
  (gitlab-job-log--set-header
   (format "Job %s%s - streaming"
           gitlab--id
           (if gitlab-job-log--name
               (format " (%s)" gitlab-job-log--name)
             "")))
  (let ((buffer (current-buffer)))
    (setq gitlab-job-log--process
          (gitlab-job-trace-stream
           gitlab--id
           buffer
           (lambda ()
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (gitlab-job-log--flush)
                 (setq gitlab-job-log--finished t
                       gitlab-job-log--process nil)
                 (gitlab-job-log--set-header
                  (format "Job %s - finished" gitlab--id)
                  'gitlab-status-success))))
           (lambda (error)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (gitlab-job-log--flush)
                 (setq gitlab-job-log--process nil)
                 (gitlab-job-log--set-header
                  (format "Job %s - %s" gitlab--id
                          (gitlab--error-message error))
                  'gitlab-error))))
           #'gitlab-job-log--filter))))

(defun gitlab-job-log-restart (&rest _arguments)
  "Clear the current job log and stream the trace again.
Ignoring ARGUMENTS, because `revert-buffer-function' calls this
function with the two `revert-buffer' arguments."
  (interactive nil gitlab-job-log-mode)
  (gitlab-job-log--start))

(defun gitlab-job-log--bookmark-make-record ()
  "Return a bookmark record for the current job log buffer.
The record adds the job name, so the header line of the restored
log names the job, and the pipeline, so the restored log can walk
up to its pipeline without a request.  A job log restarts its
trace on a jump, because a trace streams and has no snapshot."
  (let ((record (gitlab--bookmark-make-record)))
    (cons (car record)
          (append (cdr record)
                  (when gitlab-job-log--name
                    (list (cons 'name gitlab-job-log--name)))
                  (let ((pipeline-id gitlab-job-log--pipeline-id))
                    (when pipeline-id
                      (list (cons 'pipeline pipeline-id))))))))

(define-derived-mode gitlab-job-log-mode special-mode "GitLab Job Log"
  "Display the live trace of one GitLab CI job.
The buffer is read-only and fills while `glab ci trace' runs.  The
banner that glab prints before the trace never reaches the buffer.
The trace shows from its first line, and new output carries point
along only while point sits at the end.
g restarts the trace and ~ toggles the timestamp prefix of every
line, which holds the timestamp and the stream identifier.  A
hidden prefix uses the `invisible' property, so point at the start
of a line stays on that line and `move-beginning-of-line' never
looks like a motion to the line above.  The right edge of the mode
line reports the number of trace lines that carry a timestamp and
their duration, when `gitlab-job-log-show-duration' is non-nil.  An
active region reports the count and the duration of the selection
alone and names the region, so a reader never takes them for the
values of the whole job.  A section of the trace shows a header
line with its name and duration.  TAB folds
the section around point, S-TAB cycles the whole buffer and imenu
lists the sections.  The parent command opens the pipeline that
holds the job.  Killing the buffer deletes the process.  A copy of
a region leaves out the timestamp prefix while it stays hidden, the
text of a section header and the text of every end marker."
  :group 'gitlab
  :interactive nil
  (gitlab--use-project-directory)
  (gitlab--init-text-links)
  (setq-local bookmark-make-record-function
              #'gitlab-job-log--bookmark-make-record)
  (setq-local gitlab--kind 'job)
  (setq-local gitlab--label "GitLab job")
  (setq-local gitlab--parent-function #'gitlab-job-log-go-to-parent)
  (setq-local gitlab--parent-identity-function
              #'gitlab-job-log-parent-identity)
  (setq-local gitlab--parent-label "pipeline")
  (setq-local gitlab--sibling-open-function
              #'gitlab-job-log-open-sibling)
  (setq-local buffer-stale-function nil)
  (setq-local revert-buffer-function #'gitlab-job-log-restart)
  (setq-local filter-buffer-substring-function
              #'gitlab-job-log--filter-buffer-substring)
  (setq-local truncate-lines t)
  (setq-local imenu-create-index-function #'gitlab-job-log--imenu-index)
  (setq-local outline-regexp gitlab-job-log--section-heading-regexp)
  ;; The prefix of a trace line hides through the `invisible'
  ;; property.  A custom spec that names symbols alone would show it,
  ;; so the mode adds its own symbol to the spec of the buffer.
  (add-to-invisibility-spec gitlab-job-log--hidden-prefix)
  (outline-minor-mode 1)
  ;; The mode line of a log already carries the duration section, so the
  ;; outline lighter stays out of it.
  (setq-local minor-mode-alist (cons '(outline-minor-mode "")
                                     minor-mode-alist))
  (setq-local gitlab-job-log--mode-line-base
              (gitlab-job-log--mode-line-format-base))
  (setq-local gitlab-job-log--mode-line-cache "")
  (setq-local gitlab-job-log--mode-line-state nil)
  (setq-local mode-line-format gitlab-job-log--mode-line-base)
  (add-hook 'post-command-hook #'gitlab-job-log--mode-line-maybe-update nil t)
  (add-hook 'kill-buffer-hook #'gitlab-job-log--kill nil t))

(define-key gitlab-job-log-mode-map (kbd "TAB")
  #'gitlab-job-log-toggle-section)
(define-key gitlab-job-log-mode-map (kbd "~")
  #'gitlab-job-log-toggle-timestamps)
(define-key gitlab-job-log-mode-map (kbd "C-c C-n") #'gitlab-next-sibling)
(define-key gitlab-job-log-mode-map (kbd "C-c C-p")
  #'gitlab-previous-sibling)
(define-key gitlab-job-log-mode-map [mouse-9] #'gitlab-next-sibling)
(define-key gitlab-job-log-mode-map [mouse-8] #'gitlab-previous-sibling)
(define-key gitlab-job-log-mode-map [remap dired-jump] #'gitlab-go-to-parent)
(define-key gitlab-job-log-mode-map [remap dired-up-directory]
  #'gitlab-go-to-parent)

(defun gitlab-pipeline--job-log-buffer-name (job-id context)
  "Return the job log buffer name of JOB-ID in CONTEXT."
  (declare (pure t) (side-effect-free t))
  (if context
      (format "*GitLab Job %s&%s*" context job-id)
    (format "*GitLab Job %s*" job-id)))

(defun gitlab-pipeline--prepare-job-log (job-id &optional name pipeline-id
                                                repository)
  "Prepare the job log buffer of JOB-ID and return it.
NAME is the optional job name for the header line.  PIPELINE-ID is
the optional ID of the pipeline that holds the job, so the parent
command costs no request.  REPOSITORY names the project and the
instance of the job, and it defaults to `gitlab-repository'.  The
function captures the directory in which glab must run, starts
`glab ci trace JOB-ID' and does not display the buffer.  An open job
log of the same job and project wins, whatever its current name is."
  (let ((id (gitlab-data-id-string job-id))
        (pipeline (and pipeline-id (gitlab-data-id-string pipeline-id))))
    (gitlab--prepare-buffer
     #'gitlab-pipeline--job-log-buffer-name
     #'gitlab-job-log-mode id
     :repository repository
     :cleanup #'gitlab-job-log--kill
     :setup (lambda ()
              (setq-local gitlab-job-log--name name)
              (setq-local gitlab-job-log--pipeline-id pipeline))
     :start #'gitlab-job-log--start)))

;;;###autoload
(defun gitlab-display-job-log (job-id &optional name pipeline-id repository)
  "Display the live log of JOB-ID in its own buffer.
NAME is the optional job name for the header line.  PIPELINE-ID is
the optional ID of the pipeline that holds the job.  REPOSITORY
names the project and the instance of the job, and it defaults to
`gitlab-repository'.  The command starts `glab ci trace JOB-ID' and
returns immediately."
  (interactive (list (gitlab-read-job-id)))
  (pop-to-buffer (gitlab-pipeline--prepare-job-log
                  job-id name pipeline-id repository)))

(provide 'gitlab-pipeline)

;;; gitlab-pipeline.el ends here
