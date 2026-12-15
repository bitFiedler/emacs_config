;; -*- lexical-binding: t; -*-

;;; my-emacs-sessions.el --- Manual desktop session management -*- lexical-binding: t; -*-

;;; Commentary:
;; Save independent Emacs sessions automatically on exit.
;; Restore sessions only on explicit request using Helm.
;; Keep a configurable number of recently saved sessions.

;;; Code:

(require 'desktop)
(require 'cl-lib)
(require 'subr-x)
(require 'helm)
(require 'helm-source)

;; Keep outer frame geometry separate; save the selected frame's split layout
;; in windows.el instead of disabling window restoration along with frames.
(setq desktop-restore-frames nil)

(defgroup my-emacs-sessions nil
  "Manage independent Emacs desktop sessions."
  :group 'convenience
  :prefix "my/session-")

(defcustom my/session-root
  (expand-file-name "sessions/" user-emacs-directory)
  "Directory containing saved Emacs sessions."
  :type 'directory
  :group 'my-emacs-sessions)

(defcustom my/session-max-count 10
  "Maximum number of saved sessions.
Set to nil to disable automatic cleanup."
  :type '(choice
          (integer :tag "Maximum sessions" 1)
          (const :tag "Unlimited" nil))
  :group 'my-emacs-sessions)

(defcustom my/session-save-on-exit t
  "Whether to save the current session on exit."
  :type 'boolean
  :group 'my-emacs-sessions)

(defcustom my/session-restore-window-layout t
  "Save and restore the selected frame's splits and displayed buffers.
Also preserve the selected pane, per-window point and scroll position.
Outer frame size/position and other frames are not changed."
  :type 'boolean
  :group 'my-emacs-sessions)

(defvar my/session-dir nil
  "Directory assigned to the current Emacs instance.")

(defvar my/session-start-time
  (format-time-string "%Y%m%d-%H%M%S")
  "Timestamp identifying when this Emacs instance started.")

(defun my/session-initialize ()
  "Initialize the current Emacs session directory."
  (unless my/session-dir
    (setq my/session-dir
          (expand-file-name
           (format "session-%s-%d/"
                   my/session-start-time
                   (emacs-pid))
           my/session-root)))
  my/session-dir)

(defun my/session-desktop-file (dir)
  "Return the desktop file path for DIR."
  (expand-file-name desktop-base-file-name dir))

(defun my/session-valid-p (dir)
  "Return non-nil if DIR contains a saved desktop."
  (and (file-directory-p dir)
       (file-readable-p (my/session-desktop-file dir))))

(defun my/session-modification-time (dir)
  "Return modification time of the desktop in DIR."
  (file-attribute-modification-time
   (file-attributes (my/session-desktop-file dir))))

(defun my/session-directories ()
  "Return saved session directories, newest first, oldest last."
  (when (file-directory-p my/session-root)
    (sort
     (cl-remove-if-not
      #'my/session-valid-p
      (directory-files my/session-root t "\\`session-"))
     (lambda (a b)
       (let ((time-a (my/session-modification-time a))
             (time-b (my/session-modification-time b)))
         (if (equal time-a time-b)
             (string> a b)
           (time-less-p time-b time-a)))))))

(defun my/open-files ()
  "Return absolute paths of all open file buffers."
  (delete-dups
   (delq nil
         (mapcar
          (lambda (buf)
            (when (buffer-live-p buf)
              (let ((file
                     (buffer-local-value
                      'buffer-file-name buf)))
                (when file
                  (expand-file-name file)))))
          (buffer-list)))))

(defun my/save-session-files (dir)
  "Save absolute paths of open files in DIR/files.txt."
  (with-temp-file (expand-file-name "files.txt" dir)
    (dolist (file (my/open-files))
      (insert file "\n"))))

(defun my/session-files (dir)
  "Read absolute file paths from DIR/files.txt."
  (let ((file (expand-file-name "files.txt" dir)))
    (when (file-readable-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (split-string (buffer-string) "\n" t)))))

(defun my/session-update-latest ()
  "Point latest to the most recently saved session."
  (let* ((latest (expand-file-name "latest" my/session-root))
         (newest (car (my/session-directories))))
    (when (file-symlink-p latest)
      (delete-file latest))
    (when (file-exists-p latest)
      (user-error "%s exists and is not a symlink" latest))
    (when newest
      (make-symbolic-link newest latest t))))

(defun my/cleanup-sessions ()
  "Remove old sessions according to `my/session-max-count'."
  (interactive)
  (when my/session-max-count
    (let* ((sessions (my/session-directories))
           (old (nthcdr my/session-max-count sessions)))
      (dolist (dir old)
        (delete-directory dir t)
        (message "Deleted old Emacs session: %s" dir))))
  (my/session-update-latest))

(defun my/session--save-windows (dir)
  "Save the selected frame's writable window state as data in DIR."
  (when my/session-restore-window-layout
    (let ((temporary (make-temp-file (expand-file-name ".windows-" dir))))
      (unwind-protect
          (progn
            (with-temp-file temporary
              (let ((print-length nil) (print-level nil))
                (prin1 (list :version 1
                           :files (delq nil (mapcar (lambda (window)
                                                     (with-current-buffer (window-buffer window)
                                                       (when buffer-file-name
                                                         (cons (buffer-name) buffer-file-name))))
                                                   (window-list)))
                           :state (window-state-get (frame-root-window) t))
                       (current-buffer))
                (insert "\n")))
            (rename-file temporary (expand-file-name "windows.el" dir) t))
        (when (file-exists-p temporary) (delete-file temporary))))))

(defun my/session--restore-windows (dir)
  "Restore saved splits from DIR after Desktop has restored their buffers.
Older sessions without windows.el retain their ordinary file restoration."
  (let ((file (expand-file-name "windows.el" dir)))
    (when (and my/session-restore-window-layout (file-readable-p file))
      (condition-case error-data
          (let ((data (with-temp-buffer
                        (insert-file-contents file)
                        (goto-char (point-min))
                        (read (current-buffer)))))
            (unless (and (equal (plist-get data :version) 1)
                         (consp (plist-get data :state)))
              (error "Unsupported session window state"))
            (window-state-put (plist-get data :state) (frame-root-window) 'safe))
        (error (display-warning 'my-emacs-sessions
                                (format "Files restored, but window layout could not be restored: %s"
                                        (error-message-string error-data))))))))

(defvar desktop-first-buffer)
(defvar desktop-buffer-ok-count)
(defvar desktop-buffer-fail-count)

(defvar my/session--pending nil
  "Queued Desktop buffer arguments and their original modification time.")
(defvar my/session--pending-timer nil)
(defvar my/session--restore-total 0
  "Number of buffers in the current group of queued restores.")

(defun my/session--progress-text ()
  "Return a mode-line indicator for the current restore queue."
  (when my/session--pending
    (let* ((remaining (length my/session--pending))
           (total (max remaining my/session--restore-total))
           (entry (car my/session--pending))
           (file (or (nth 2 entry) (nth 3 entry) "buffer"))
           (label (if my/session--pending-timer "Restore" "Restore paused")))
      (propertize
       (format " [%s %d/%d]" label (- total remaining) total)
       'help-echo (format "%s\n%d of %d processed; %d remaining" file (- total remaining) total remaining)))))

(defvar my/session--mode-line '(:eval (my/session--progress-text))
  "Mode-line construct showing background session restore progress.")
(put 'my/session--mode-line 'risky-local-variable t)
(defun my/session--install-mode-line ()
  "Register the progress indicator as a valid mode-line list."
  (add-to-list 'global-mode-string 'my/session--mode-line t)
  ;; A list beginning with a symbol is a conditional mode-line construct,
  ;; not a sequence.  An empty string makes this an ordinary sequence.
  (when (symbolp (car-safe global-mode-string))
    (push "" global-mode-string)))
(my/session--install-mode-line)


(defun my/session--restore-file-without-display (filename _name _misc)
  "Restore FILENAME without selecting it in a window."
  (when filename
    (if (or (desktop-access-file filename)
            (if desktop-missing-file-warning
                (y-or-n-p (format "Desktop: File \"%s\" no longer accessible. Re-create buffer? " filename))
              (message "Desktop: File \"%s\" no longer accessible." filename)
              nil))
        (let* ((auto-insert nil)
               (coding-system-for-read
                (or coding-system-for-read
                    (cdr (assq 'buffer-file-coding-system desktop-buffer-locals))))
               (buffer (find-file-noselect filename :nowarn)))
          (with-current-buffer buffer
            (when (and (not (eq major-mode desktop-buffer-major-mode))
                       (functionp desktop-buffer-major-mode))
              (funcall desktop-buffer-major-mode)))
          buffer))))

(defun my/session--elf-file-p (file)
  "Return non-nil when local FILE starts with the ELF executable signature."
  (and (stringp file) (not (file-remote-p file))
       (condition-case nil
           (with-temp-buffer
             (set-buffer-multibyte nil)
             (insert-file-contents-literally file nil 0 4)
             (equal (buffer-string) (unibyte-string 127 69 76 70)))
         (file-error nil))))

(defun my/session--create-queued-buffer (args)
  "Restore Desktop ARGS, avoiding text-mode setup for ELF executables."
  (if (my/session--elf-file-p (nth 1 args))
      (let ((args (copy-sequence args))
            (find-file-hook nil)
            (after-change-major-mode-hook nil)
            (fundamental-mode-hook nil)
            (auto-mode-alist nil)
            (magic-mode-alist nil)
            (magic-fallback-mode-alist nil)
            (enable-local-variables nil)
            (coding-system-for-read 'no-conversion))
        ;; Desktop normally replays every saved minor mode.  Those text modes
        ;; are unnecessary and can be very expensive for binary buffers.
        (setf (nth 3 args) 'fundamental-mode (nth 4 args) nil)
        (apply #'desktop-create-buffer args))
    (apply #'desktop-create-buffer args)))

(defun my/session-pause-restore ()
  "Pause background restoration, preserving the queue."
  (interactive)
  (when my/session--pending-timer
    (cancel-timer my/session--pending-timer)
    (setq my/session--pending-timer nil))
  (force-mode-line-update t)
  (message "Session restore paused; %d buffers remain" (length my/session--pending)))

(defun my/session--load-pending-one ()
  "Restore one queued buffer without displaying it."
  (when my/session--pending
    (let* ((entry (car my/session--pending))
           (desktop-file-modtime (car entry))
           (desktop-first-buffer nil)
           (desktop-buffer-ok-count 0)
           (desktop-buffer-fail-count 0))
      (condition-case err
          (save-window-excursion
            (force-mode-line-update t)
            (redisplay t)
            (message "Session restoring %s (%d remaining)" (or (nth 2 entry) (nth 3 entry))
                     (length my/session--pending))
            (unless (and (nth 2 entry) (get-file-buffer (nth 2 entry)))
              (cl-letf (((symbol-function 'desktop-restore-file-buffer)
                         #'my/session--restore-file-without-display))
                (my/session--create-queued-buffer (cdr entry))))
            (run-hooks 'desktop-delay-hook)
            (setq desktop-delay-hook nil)
            (setq my/session--pending (cdr my/session--pending)))
        (quit (my/session-pause-restore)
              (message "Session restore paused at %s; use M-x my/session-resume-restore"
                       (or (nth 2 entry) (nth 3 entry))))
        (error
         (setq my/session--pending (cdr my/session--pending))
         (display-warning 'my-emacs-sessions
                          (format "Could not restore %s: %s"
                                  (or (nth 2 entry) (nth 3 entry))
                                  (error-message-string err)))))))
  (force-mode-line-update t)
  (unless my/session--pending
    (setq my/session--restore-total 0)
    (when my/session--pending-timer
      (cancel-timer my/session--pending-timer)
      (setq my/session--pending-timer nil))
    (message "Session background restoration complete")))

(defun my/session--schedule-pending ()
  "Schedule queued buffers one at a time between Emacs commands."
  (when (and my/session--pending (not my/session--pending-timer))
    (setq my/session--pending-timer
          (run-at-time 0.5 0.5 #'my/session--load-pending-one))
    (force-mode-line-update t)))

(defun my/session-resume-restore ()
  "Resume paused background session restoration."
  (interactive)
  (if my/session--pending
      (progn (my/session--schedule-pending)
             (message "Session restore resumed; %d buffers remain" (length my/session--pending)))
    (message "No session buffers are waiting to restore")))

(defun my/session--window-buffer-names (state)
  "Return displayed buffer names in window STATE."
  (let (names)
    (cl-labels ((walk (node)
                  (when (consp node)
                    (when (and (eq (car node) 'buffer) (stringp (cadr node)))
                      (push (cadr node) names))
                    (walk (car node))
                    (walk (cdr node)))))
      (walk state))
    (delete-dups names)))

(defun my/session--saved-window-names (dir)
  "Read displayed buffer names from DIR's saved layout, if valid."
  (let ((file (expand-file-name "windows.el" dir)))
    (when (and my/session-restore-window-layout (file-readable-p file))
      (condition-case nil
          (let ((data (with-temp-buffer
                        (insert-file-contents file)
                        (read (current-buffer)))))
            (when (and (equal (plist-get data :version) 1)
                       (consp (plist-get data :state)))
              (my/session--window-buffer-names (plist-get data :state))))
        (error nil)))))

(defun my/session--visible-entries (dir names queue)
  "Map visible buffer NAMES to their Desktop entries in QUEUE for DIR.
Use saved file identities when available; infer uniquify names for older layouts."
  (let* ((file (expand-file-name "windows.el" dir))
         (data (condition-case nil
                   (with-temp-buffer (insert-file-contents file) (read (current-buffer)))
                 (error nil)))
         (files (plist-get data :files)) result)
    (dolist (name names)
      (let* ((path (cdr (assoc name files)))
             (suffix (and (string-match "\\`\\(.*\\)<\\([^<>]+\\)>\\'" name)
                          (match-string 2 name)))
             (base (if suffix (match-string 1 name) name))
             (matches
              (cl-remove-if-not
               (lambda (args)
                 (let ((filename (nth 1 args)))
                   (and (stringp filename)
                        (if path
                            (equal (expand-file-name filename) (expand-file-name path))
                          (and (equal (nth 2 args) base)
                               (or (not suffix)
                                   (string-suffix-p
                                    (concat "/" suffix "/")
                                    (file-name-as-directory (file-name-directory filename)))))))))
               queue)))
        (when (= (length matches) 1)
          (push (cons name (car matches)) result))))
    (nreverse result)))

(defun my/save-current-session ()
  "Save the current session only if files are open."
  (interactive)
  (when my/session--pending
    (user-error "Session still restoring; original saved session remains available"))
  (let ((files (my/open-files)))
    (when files
      (my/session-initialize)
      (make-directory my/session-dir t)

      (desktop-save my/session-dir t)
      (my/save-session-files my/session-dir)
      (my/session--save-windows my/session-dir)
      (my/cleanup-sessions)

      (message "Saved Emacs session: %s" my/session-dir))))

(defun my/session-name (dir)
  "Return the display name of session DIR."
  (file-name-nondirectory
   (directory-file-name dir)))

(defun my/session-candidates ()
  "Build Helm candidates, excluding sessions without open files."
  (delq nil
        (mapcar
         (lambda (dir)
           (let ((files (my/session-files dir)))
             (when files
               (cons
                (concat
                 (my/session-name dir) "\n"
                 (mapconcat
                  (lambda (file)
                    (concat "  • " file))
                  files "\n")
                 "\n")
                dir))))
         (my/session-directories))))

(defun my/session--restore-elpy (_locals)
  "Restore saved Elpy only when the user has already enabled its global setup.
A desktop's saved `elpy-mode' flag must not enable Elpy or abort Eglot-based
Python session restoration.  Do not call `elpy-enable' implicitly."
  (when (and (bound-and-true-p elpy-enabled-p) (fboundp 'elpy-mode))
    (elpy-mode 1)))

;; Desktop calls this handler instead of replaying a stale elpy-mode flag.
;; Also applies to desktops saved before Elpy was made lazy at startup.
(setf (alist-get 'elpy-mode desktop-minor-mode-handlers)
      #'my/session--restore-elpy)

(defun my/restore-session (dir)
  "Restore the layout from DIR first; load other buffers when idle.
The saved desktop and its lock are left untouched."
  (interactive "DSession directory: ")
  (unless (my/session-valid-p dir)
    (user-error "No saved Emacs desktop in %s" dir))
  (let* ((snapshot (make-temp-file "emacs-session-restore-" t))
         (visible (my/session--saved-window-names dir))
         (modtime (my/session-modification-time dir))
         (create (symbol-function 'desktop-create-buffer))
         (queue nil)
         (placeholders nil))
    (unwind-protect
        (progn
          (copy-file (my/session-desktop-file dir) (my/session-desktop-file snapshot))
          ;; Capture both older eager entries and entries saved as lazy.
          (let ((desktop-dirname nil)
                (desktop-path (list snapshot))
                (desktop-load-locked-desktop 'check-pid)
                (desktop-restore-frames nil)
                (desktop-file-modtime desktop-file-modtime)
                (desktop-file-checksum desktop-file-checksum))
            (cl-letf (((symbol-function 'desktop-create-buffer)
                       (lambda (&rest args) (push args queue)))
                      ((symbol-function 'desktop-append-buffer-args)
                       (lambda (&rest args) (push args queue))))
              (unless (eq t (desktop-read snapshot))
                (user-error "Emacs session was not restored: %s" (my/session-name dir)))))
          (setq queue (nreverse queue))
          (let ((visible-entries (my/session--visible-entries dir visible queue)))
          ;; Placeholders let window-state-put establish the split before files load.
          (dolist (name visible)
            (unless (get-buffer name)
              (push (get-buffer-create name) placeholders)))
          (my/session--restore-windows dir)
          (dolist (buffer placeholders) (kill-buffer buffer))
          (setq placeholders nil)
          ;; Retain all entries before opening visible buffers, so an interrupted
          ;; restore cannot cause an incomplete session to be saved on exit.
          (let ((entries (mapcar (lambda (args) (cons modtime args)) queue)))
            (setq my/session--restore-total
                  (+ (if my/session--pending
                         (max (length my/session--pending) my/session--restore-total)
                       0)
                     (length entries)))
            (setq my/session--pending (nconc my/session--pending entries))
            (my/session--schedule-pending)
            (let ((desktop-file-modtime modtime)
                  (desktop-first-buffer nil)
                  (desktop-buffer-ok-count 0)
                  (desktop-buffer-fail-count 0))
              (dolist (entry entries)
                (when (rassq (cdr entry) visible-entries)
                  (save-window-excursion
                    (if (my/session--elf-file-p (nth 2 entry))
                        (cl-letf (((symbol-function 'desktop-restore-file-buffer)
                                   #'my/session--restore-file-without-display))
                          (my/session--create-queued-buffer (cdr entry)))
                      (apply create (cdr entry))))
                  (setq my/session--pending (delq entry my/session--pending))))))
          ;; Restore saved names after Desktop has opened all visible files.
          (dolist (pair visible-entries)
            (when-let* ((file (nth 1 (cdr pair))) (buffer (get-file-buffer file)))
              (unless (or (equal (buffer-name buffer) (car pair)) (get-buffer (car pair)))
                (with-current-buffer buffer (rename-buffer (car pair))))))
          ;; Reapply points and selections after replacing the placeholders.
          (my/session--restore-windows dir))
          (my/session--schedule-pending)
          (message "Restored session layout; %d buffers queued" (length my/session--pending))
          t)
      (dolist (buffer placeholders) (when (buffer-live-p buffer) (kill-buffer buffer)))
      (delete-directory snapshot t))))

(defun my/restore-last-session ()
  "Restore the most recently saved Emacs session."
  (interactive)
  (let ((dir (car (my/session-directories))))
    (unless dir
      (user-error "No saved Emacs sessions found"))
    (my/restore-session dir)))

(defvar my/session--startup-ready (and after-init-time t)
  "Whether initial window setup has finished for this session.
When the module is loaded during init, defer command-line Helm until then.")
(defvar my/session--chooser-pending nil)

(defun my/session--startup-finished ()
  "Schedule a requested session chooser after initial window setup."
  (setq my/session--startup-ready t)
  (when my/session--chooser-pending
    (setq my/session--chooser-pending nil)
    (run-at-time 0 nil #'my/session--show-chooser)))

(add-hook 'window-setup-hook #'my/session--startup-finished 90)

(defun my/session--show-chooser ()
  "Display the saved-session chooser once the frame is ready."
  (let ((candidates (my/session-candidates)))
    (unless candidates
      (user-error "No saved Emacs sessions found"))
    (helm
     :sources
     (helm-build-sync-source "Emacs Sessions"
       :candidates candidates
       :multiline t
       :match-part (lambda (candidate)
                     (car candidate))
       :action
       '(("Restore session" . my/restore-session)))
     :buffer "*helm emacs sessions*")))

(defun my/helm-sessions ()
  "Select a saved Emacs session using Helm.
When invoked by --eval during startup, wait until initial window setup is
finished.  Repeated startup requests open a single chooser."
  (interactive)
  (if (or my/session--startup-ready noninteractive)
      (my/session--show-chooser)
    (setq my/session--chooser-pending t)
    (message "Emacs session chooser will open after window setup")))

(defun my/session-exit-hook ()
  "Save session on exit when enabled."
  (when my/session-save-on-exit
    (my/save-current-session)))

;;;###autoload
(define-minor-mode my-emacs-sessions-mode
  "Global mode for manually restorable Emacs sessions."
  :global t
  :group 'my-emacs-sessions
  (if my-emacs-sessions-mode
      (progn
        (my/session-initialize)
        (add-hook 'kill-emacs-hook #'my/session-exit-hook))
    (remove-hook 'kill-emacs-hook #'my/session-exit-hook)))

(provide 'my-emacs-sessions)

;;; my-emacs-sessions.el ends here
