;;; local-file-history-config.el --- Personal history policy -*- lexical-binding: t; -*-

(eval-and-compile
  (load (expand-file-name "local-file-history.el"
                          (file-name-directory (or load-file-name buffer-file-name (bound-and-true-p byte-compile-current-file)))) nil t))

;; All personal policy and shortcuts live here. Ordinary backups, autosave and
;; persistent undo deliberately remain enabled during rollout.
(setq local-file-history-directory (expand-file-name "local-file-history/" user-emacs-directory)
      local-file-history-max-file-size (* 20 1024 1024)
      local-file-history-capture-read-only nil
      local-file-history-draft-checkpoints t
      local-file-history-idle-delay 30
      local-file-history-max-checkpoint-interval 5
      local-file-history-before-delete-interval 2
      local-file-history-external-monitoring 'enrolled-files
      local-file-history-excluded-paths
      '("\\.\\(?:gpg\\|age\\|pgp\\)\\'"
        "/\\.\\(?:ssh\\|aws\\|gnupg\\)/" "/\\.\\(?:authinfo\\|netrc\\|npmrc\\)\\(?:\\.gpg\\)?\\'")
      local-file-history-zstd-program "zstd"
      local-file-history-compression-level 3
      local-file-history-max-pending-jobs 256
      local-file-history-max-staging-bytes (* 200 1024 1024)
      local-file-history-picker 'auto
      local-file-history-use-icons t
      local-file-history-diff-function #'local-file-history-ediff
      local-file-history-syntax-highlighting t
      local-file-history-retention-days 30
      local-file-history-retention-basis 'active-editing-days
      local-file-history-max-revisions 200
      local-file-history-max-storage-bytes (* 1024 1024 1024)
      local-file-history-keep-newest 2
      local-file-history-query-limit 500)

(defun local-file-history-help ()
  "Show the personal local-file-history shortcuts."
  (interactive)
  (with-help-window "*Local File History Help*"
    (princ "Local file history\n\n")
    (princ "C-c h h  current file history / active-region changes\n")
    (princ "C-c h p  project history, including known deleted paths\n")
    (princ "C-c h s  durable checkpoint; C-u prompts for a protected label\n")
    (princ "C-c h c  compare revision with unsaved text (Ediff)\n")
    (princ "C-c h r  restore a revision into buffer, leave unsaved\n")
    (princ "C-c h m  management, status, cleanup and worker recovery\n")
    (princ "C-c h b  export independent history backup\n")
    (princ "C-c h v  verify exported backup\n")
    (princ "C-c h i  verify and merge/restore history backup\n")
    (princ "C-c h q  cancel pending region scan display\n\n")
    (princ "Region Helm: SPC mark, a apply marked/current, RET compare, C-z diff preview, C-g cancel.\n")
    (princ "C-q SPC / C-q a insert literal search characters. Recovery requires a durable safety checkpoint.\n")
    (princ "Autosave/backups/undo remain enabled. No source file is saved by a recovery action.\n")))

(defvar local-file-history-prefix-map (make-sparse-keymap))
(dolist (entry '(("h" "File / region history" local-file-history)
                 ("p" "Project history" local-file-history-project)
                 ("s" "Checkpoint / label" local-file-history-snapshot)
                 ("c" "Compare revision" local-file-history-compare)
                 ("r" "Restore revision" local-file-history-restore)
                 ("m" "Manage history" local-file-history-manage)
                 ("b" "Backup history" local-file-history-backup)
                 ("v" "Verify backup" local-file-history-backup-verify)
                 ("i" "Restore history backup" local-file-history-backup-restore)
                 ("q" "Cancel pending history scan" local-file-history-cancel)
                 ("?" "History help" local-file-history-help)))
  (define-key local-file-history-prefix-map (kbd (car entry)) (cons (cadr entry) (caddr entry))))
(global-set-key (kbd "C-c h") (cons "Local file history" local-file-history-prefix-map))

;; Deliberately reconfigure the worker if transport/store policy changed.
(when (and (process-live-p local-file-history--process)
           (not (equal local-file-history--worker-settings
                       (list (expand-file-name local-file-history-directory)
                             (executable-find local-file-history-zstd-program)
                             local-file-history-compression-level local-file-history-max-file-size))))
  (local-file-history-restart))
(local-file-history-mode 1)

(provide 'local-file-history-config)
;;; local-file-history-config.el ends here
