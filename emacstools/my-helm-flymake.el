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

(defface helm-flymake-error
  '((t (:foreground "#ff6b6b" :weight bold)))
  "Error severity in the diagnostic picker." :group 'helm-flymake)
(defface helm-flymake-warning
  '((t (:foreground "#ffbf47" :weight bold)))
  "Warning severity in the diagnostic picker." :group 'helm-flymake)
(defface helm-flymake-note
  '((t (:foreground "#63c5ef")))
  "Informational severity in the diagnostic picker." :group 'helm-flymake)

(defun helm-flymake--severity (type)
  "Return a colored, fixed-width label for diagnostic TYPE."
  (let* ((level (flymake--severity type))
         (kind (cond ((>= level (flymake--severity :error)) 'error)
                     ((>= level (flymake--severity :warning)) 'warning)
                     (t 'note)))
         (label (pcase kind ('error "Error") ('warning "Warning") (_ "Info"))))
    (propertize (format "%-7s" label)
                'face (intern (format "helm-flymake-%s" kind)))))

(defun helm-flymake--columns (&optional project-wide)
  "Return the column heading for PROJECT-WIDE or buffer diagnostics."
  (concat (when project-wide (format "%-24s  " "Buffer"))
          (format "%6s %4s  %-7s  %s" "Line" "Col" "Level" "Message")))

(defun helm-flymake--candidates (buffers &optional project-wide)
  "Collect all diagnostics in BUFFERS, ordered by location.
Show the buffer column only when PROJECT-WIDE is non-nil."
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
                          (cons (concat
                                 (when project-wide
                                   (concat (propertize
                                            (truncate-string-to-width
                                             (buffer-name) 24 nil ?\s "…")
                                            'face 'font-lock-string-face) "  "))
                                 (propertize (format "%6d %4d"
                                                     (line-number-at-pos)
                                                     (1+ (current-column)))
                                             'face 'font-lock-constant-face)
                                 "  " (helm-flymake--severity (flymake-diagnostic-type diag))
                                 "  " (replace-regexp-in-string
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
                      (if project (project-buffers project) (list (current-buffer))) project-wide))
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
                   (concat "Flymake — " (if project-wide "open project buffers" (buffer-name (marker-buffer origin)))
                           "\n" (helm-flymake--columns project-wide))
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
