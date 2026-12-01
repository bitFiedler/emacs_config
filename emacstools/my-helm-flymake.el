;;; my-helm-flymake.el --- Follow Flymake diagnostics in Helm -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'flymake)
(require 'project)
(defgroup helm-flymake nil "Flymake navigation with Helm." :group 'flymake)
(defcustom helm-flymake-follow t
  "Follow the selected diagnostic automatically in each new Helm session."
  :type 'boolean :group 'helm-flymake)
(defvar helm-map)
(defvar helm-full-frame)
(defvar helm-follow-mode-persistent)
(declare-function helm "helm" (&rest args))
(declare-function helm-make-source "helm-source" (name class &rest args))

(defun helm-flymake--candidates (buffers)
  "Collect all reported diagnostics in BUFFERS, ordered by location."
  (cl-loop for buffer in buffers when (buffer-live-p buffer) append
           (with-current-buffer buffer
             (save-restriction
               (widen)
               (cl-loop for diag in (sort (copy-sequence (flymake-diagnostics))
                                         (lambda (a b) (< (flymake-diagnostic-beg a)
                                                          (flymake-diagnostic-beg b))))
                        collect
                        (save-excursion
                          (goto-char (flymake-diagnostic-beg diag))
                          (cons (format "%s:%d:%d  %-8s %s"
                                        (buffer-name) (line-number-at-pos)
                                        (1+ (current-column))
                                        (flymake-diagnostic-type diag)
                                        (replace-regexp-in-string
                                         "[\n\r]+" " " (flymake-diagnostic-text diag)))
                                (copy-marker (point)))))))))

;;;###autoload
(defun helm-flymake (&optional project-wide)
  "List every current-buffer Flymake diagnostic in Helm.
With prefix PROJECT-WIDE, include live buffers in the current project.
C-c f toggles automatic following; C-z previews manually.  RET accepts
and C-g restores the original window layout and editing position.
This lists already reported diagnostics, without starting checks."
  (interactive "P")
  (unless (and (require 'helm nil t) (require 'helm-source nil t))
    (user-error "Helm is not installed"))
  (let* ((project (and project-wide (project-current t)))
         (candidates (helm-flymake--candidates
                      (if project (project-buffers project) (list (current-buffer)))))
         (origin-window (selected-window))
         (configuration (current-window-configuration))
         (origin (copy-marker (point)))
         (helm-follow-mode-persistent nil)
         (helm-full-frame nil)
         accepted)
    (unless candidates (user-error "No reported Flymake diagnostics"))
    (cl-labels ((visit (marker)
                  (unless (marker-buffer marker)
                    (user-error "Diagnostic buffer was closed"))
                  (when (window-live-p origin-window)
                    (with-selected-window origin-window
                      (switch-to-buffer (marker-buffer marker))
                      (widen)
                      (goto-char marker)
                      (unless (pos-visible-in-window-p) (recenter))))))
      (unwind-protect
          (let ((map (make-sparse-keymap)))
            (set-keymap-parent map helm-map)
            (define-key map (kbd "C-c f") 'helm-follow-mode)
            (helm :sources
                  (helm-make-source
                   "Flymake: C-c f follow on/off; C-z preview; RET jump; C-g cancel"
                   'helm-source-sync
                   :candidates candidates :keymap map
                   :follow (if helm-flymake-follow 1 -1) :follow-delay 0.1
                   :persistent-action (cons #'visit 'never-split)
                   ;; Helm's inferred header assumes list-shaped closures.
                   :persistent-help "Preview diagnostic; C-c f toggles following"
                   :action (list (cons "Jump to diagnostic"
                                       (lambda (marker)
                                         (visit marker) (setq accepted t)))))
                  :buffer "*helm Flymake*"))
        (unless accepted
          (set-window-configuration configuration)
          (when (marker-buffer origin)
            (with-current-buffer (marker-buffer origin) (goto-char origin))))
        (set-marker origin nil)
        (dolist (candidate candidates) (set-marker (cdr candidate) nil))))))
(provide 'my-helm-flymake)
;;; my-helm-flymake.el ends here
