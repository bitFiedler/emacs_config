;;; my-shell-call-check.el --- Async unresolved Bash calls in Flymake -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'json)
(require 'flymake)
(defgroup my/shell-call-check nil "Opt-in shell call resolution." :group 'tools)
(defcustom my/shell-call-check-config-name ".shell-call-check.json"
  "Project configuration filename; its presence opts shell files into checking."
  :type 'string :group 'my/shell-call-check)
(defcustom my/shell-call-check-timeout 8
  "Maximum seconds for each isolated parser worker." :type 'number :group 'my/shell-call-check)
(defconst my/shell-call-check--directory (file-name-directory (or load-file-name buffer-file-name)))
(defvar my/shell-call-check-mode)
(defvar-local my/shell-call-check--process nil)
(defvar-local my/shell-call-check--generation 0)
(defun my/shell-call-check--config ()
  (when (and buffer-file-name (not (file-remote-p buffer-file-name)))
    (when-let* ((directory (locate-dominating-file buffer-file-name my/shell-call-check-config-name)))
      (expand-file-name my/shell-call-check-config-name directory))))
(defun my/shell-call-check--cancel ()
  (when (processp my/shell-call-check--process)
    (process-put my/shell-call-check--process 'obsolete t)
    (when (process-live-p my/shell-call-check--process)
      (delete-process my/shell-call-check--process)))
  (setq my/shell-call-check--process nil))
(defun my/shell-call-check--diagnostics (source items)
  "Convert worker ITEMS at absolute character positions, including narrowed views."
  (with-current-buffer source
    (save-restriction
      (widen)
      (mapcar (lambda (item)
                (let* ((begin (max (point-min) (min (point-max) (plist-get item :start))))
                       (end (max begin (min (point-max) (plist-get item :end)))))
                  (flymake-make-diagnostic
                   source begin end (if (equal (plist-get item :severity) "warning") :warning :note)
                   (plist-get item :message)))) items))))

(defun my/shell-call-check-backend (report &rest _)
  "Asynchronously report unresolved literal calls; never execute shell input."
  (let* ((config (my/shell-call-check--config))
         (source (current-buffer))
         (tick (buffer-chars-modified-tick))
         (generation (cl-incf my/shell-call-check--generation)))
    (my/shell-call-check--cancel)
    (cond
     ((or (not config) (not my/shell-call-check-mode)) (funcall report nil))
     ((> (buffer-size) (* 2 1024 1024))
      (funcall report (list (flymake-make-diagnostic source (point-min) (point-min) :note
                                                    "SHCALL000: Script exceeds 2 MiB analysis limit"))))
     (t
      (let* ((output (generate-new-buffer " *shell-call-check output*"))
             (errors (generate-new-buffer " *shell-call-check errors*"))
             (process
              (make-process
               :name "shell-call-check" :buffer output :stderr errors :connection-type 'pipe
               :noquery t :coding 'utf-8-unix
               :command (list (expand-file-name invocation-name invocation-directory)
                              "-Q" "--batch" "-l"
                              (expand-file-name "my-shell-call-check-worker.el" my/shell-call-check--directory)
                              "--funcall" "my/shell-call-check-worker-main")
               :sentinel
               (lambda (process _event)
                 (when (memq (process-status process) '(exit signal))
                   (when-let* ((timer (process-get process 'timeout))) (cancel-timer timer))
                   (unwind-protect
                       (when (and (not (process-get process 'obsolete)) (buffer-live-p source))
                         (with-current-buffer source
                           (when (and my/shell-call-check-mode
                                      (= generation my/shell-call-check--generation)
                                      (= tick (buffer-chars-modified-tick)))
                             (setq my/shell-call-check--process nil)
                             (condition-case error
                                 (let* ((result (json-parse-string
                                                 (with-current-buffer output (buffer-string))
                                                 :object-type 'plist :array-type 'list
                                                 :null-object nil :false-object nil))
                                        (failure (or (process-get process 'failure)
                                                     (plist-get result :error))))
                                   (when failure (error "%s" failure))
                                   (unless (and (= (process-exit-status process) 0)
                                                (= (or (plist-get result :version) 0) 1))
                                     (error "Invalid parser worker response"))
                                   (funcall report
                                            (my/shell-call-check--diagnostics source (plist-get result :diagnostics))))
                               (error
                                (funcall report (list (flymake-make-diagnostic
                                                       source (point-min) (point-min) :note
                                                       (format "SHCALL000: Check unavailable: %s"
                                                               (or (process-get process 'failure)
                                                                   (error-message-string error)))))))))))
                     (when (buffer-live-p output) (kill-buffer output))
                     (when (buffer-live-p errors) (kill-buffer errors))))))))
        (setq my/shell-call-check--process process)
        (process-put process 'timeout
                     (run-at-time my/shell-call-check-timeout nil
                                  (lambda ()
                                    (when (process-live-p process)
                                      (process-put process 'failure "Parser worker timed out")
                                      (delete-process process)))))
        (process-send-string
         process (json-serialize
                  (list :version 1 :path buffer-file-name :config config
                        :text (save-restriction (widen) (buffer-substring-no-properties (point-min) (point-max))))))
        (process-send-eof process))))))
(defun my/shell-call-check--attach ()
  "Keep this backend alongside Eglot when Eglot updates backend settings."
  (when my/shell-call-check-mode
    (add-hook 'flymake-diagnostic-functions #'my/shell-call-check-backend nil t)))
(define-minor-mode my/shell-call-check-mode
  "Check static shell call references using a separate Emacs parser process."
  :lighter " Calls"
  (if my/shell-call-check-mode
      (progn
        (my/shell-call-check--attach)
        (add-hook 'kill-buffer-hook #'my/shell-call-check--cancel nil t)
        (unless (bound-and-true-p flymake-mode) (flymake-mode 1))
        (flymake-start nil t))
    (cl-incf my/shell-call-check--generation)
    (my/shell-call-check--cancel)
    (remove-hook 'flymake-diagnostic-functions #'my/shell-call-check-backend t)
    (remove-hook 'kill-buffer-hook #'my/shell-call-check--cancel t)
    (when (bound-and-true-p flymake-mode) (flymake-start nil t))))
(defun my/shell-call-check-maybe-enable ()
  "Opt in local shell buffers when a project JSON configuration is present."
  (when (and (derived-mode-p 'sh-mode 'bash-ts-mode) (my/shell-call-check--config))
    (my/shell-call-check-mode 1)))
(add-hook 'find-file-hook #'my/shell-call-check-maybe-enable)
(add-hook 'hack-local-variables-hook #'my/shell-call-check-maybe-enable)
(add-hook 'eglot-managed-mode-hook #'my/shell-call-check--attach)
(dolist (buffer (buffer-list))
  (with-current-buffer buffer (my/shell-call-check-maybe-enable)))
(provide 'my-shell-call-check)
;;; my-shell-call-check.el ends here
