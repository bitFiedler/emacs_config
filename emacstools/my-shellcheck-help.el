;;; my-shellcheck-help.el --- Offline ShellCheck explanations -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'button)
(require 'subr-x)
(require 'seq)
(defgroup my/shellcheck-help nil "Offline ShellCheck help." :group 'tools)
(defcustom my/shellcheck-doc-directory (expand-file-name "~/emacstools/shellcheck.wiki/")
  "Local checkout of https://github.com/koalaman/shellcheck.wiki.git."
  :type 'directory :group 'my/shellcheck-help)
(defcustom my/shellcheck-popup-enabled t
  "Show an offline explanation after idling on a ShellCheck diagnostic."
  :type 'boolean :group 'my/shellcheck-help)
(defcustom my/shellcheck-popup-delay 0.8
  "Idle seconds before showing the explanation.  Reload after changing."
  :type 'number :group 'my/shellcheck-help)
(defcustom my/shellcheck-preview-lines 22
  "Maximum lines of examples and explanation in hover/idle previews."
  :type 'integer :group 'my/shellcheck-help)
(defvar my/shellcheck--timer nil)
(defvar my/shellcheck--cache (make-hash-table :test #'equal))
(defvar my/shellcheck--popup-origin nil)
(defvar tooltip-help-message)
(defvar eglot--managed-mode)
(defconst my/shellcheck--popup-buffer " *ShellCheck preview*")

(defun my/shellcheck--code (value)
  "Extract a ShellCheck code from VALUE, or return nil."
  (when (and (stringp value) (string-match "\\bSC[0-9]\\{4\\}\\b" value))
    (match-string 0 value)))

(defun my/shellcheck--file (code)
  "Return the local page for a validated CODE."
  (when (and (stringp code) (string-match-p "\\`SC[0-9]\\{4\\}\\'" code))
    (expand-file-name (concat code ".md") my/shellcheck-doc-directory)))

(defun my/shellcheck--text (code)
  "Read local CODE documentation, caching by filename and modification time."
  (when-let* ((file (my/shellcheck--file code))
              (attrs (file-attributes file))
              (mtime (file-attribute-modification-time attrs)))
    (let ((cached (gethash file my/shellcheck--cache)))
      (if (equal (car cached) mtime) (cdr cached)
        (let ((text (with-temp-buffer (insert-file-contents file) (buffer-string))))
          (puthash file (cons mtime text) my/shellcheck--cache)
          text)))))

(defun my/shellcheck--preview (code)
  "Return a compact plain-text explanation of CODE without network access."
  (let ((text (my/shellcheck--text code)))
    (if (not text)
        (format "%s: local documentation missing.\nM-x my/shellcheck-update-docs to download it." code)
      (setq text (replace-regexp-in-string "^```[^\n]*\n?" "" text))
      (setq text (replace-regexp-in-string "^#+[ \t]+" "" text))
      (concat code "\n\n"
              (string-join (seq-take (split-string (string-trim text) "\n")
                                     my/shellcheck-preview-lines) "\n")
              "\n\nC-c ! h: full offline page    C-c ! e: explain Flycheck warning"))))

(defun my/shellcheck--flymake-code (diagnostic)
  "Extract the code from an Eglot/Flymake DIAGNOSTIC."
  (or (my/shellcheck--code (flymake-diagnostic-text diagnostic))
      (let* ((spec (alist-get 'eglot-lsp-diag (flymake-diagnostic-data diagnostic)))
             (code (plist-get spec :code))
             (source (plist-get spec :source)))
        (or (my/shellcheck--code code)
            (when (and (numberp code) (stringp source)
                       (string-match-p "shellcheck" (downcase source)))
              (format "SC%04d" code))))))

(defun my/shellcheck--code-at-point ()
  "Find a ShellCheck diagnostic at point in Flycheck or Flymake."
  (or (when (and (bound-and-true-p flycheck-mode) (fboundp 'flycheck-overlay-errors-at))
        (cl-loop for err in (flycheck-overlay-errors-at (point))
                 thereis (my/shellcheck--code (flycheck-error-id err))))
      (when (and (bound-and-true-p flymake-mode) (fboundp 'flymake-diagnostics))
        (cl-loop for diag in (flymake-diagnostics (point))
                 thereis (my/shellcheck--flymake-code diag)))))

(defun my/shellcheck--insert-explanation (code)
  "Insert complete offline CODE help in the current help buffer."
  (insert (or (my/shellcheck--text code) (my/shellcheck--preview code)) "\n\n")
  (when-let* ((file (my/shellcheck--file code)) ((file-readable-p file)))
    (insert-text-button "Open local Markdown page"
                        'action (lambda (_) (find-file file)) 'follow-link t)
    (insert "   "))
  (insert-text-button "Open upstream wiki (requires network)"
                      'action (lambda (_) (browse-url (concat "https://www.shellcheck.net/wiki/" code)))
                      'follow-link t))

(defun my/shellcheck-explain (&optional code)
  "Show offline examples for the ShellCheck diagnostic at point.
With a prefix argument, or without a diagnostic, prompt for a code."
  (interactive)
  (setq code (or code (unless current-prefix-arg (my/shellcheck--code-at-point))
                 (completing-read "ShellCheck code: "
                                  (when (file-directory-p my/shellcheck-doc-directory)
                                    (mapcar #'file-name-base
                                            (directory-files my/shellcheck-doc-directory nil "\\`SC[0-9]+\\.md\\'"))))))
  (unless (my/shellcheck--file code) (user-error "Expected a code such as SC1090"))
  (with-help-window "*ShellCheck explanation*"
    (with-current-buffer standard-output
      (insert code " — offline ShellCheck documentation\n\n")
      (my/shellcheck--insert-explanation code))))

(defun my/shellcheck--flycheck-tooltip (errors)
  "Augment Flycheck ERRORS with local examples."
  (let ((codes (delete-dups (delq nil (mapcar (lambda (err)
                                             (my/shellcheck--code (flycheck-error-id err))) errors)))))
    (concat (flycheck-help-echo-all-error-messages errors)
            (when codes "\n\n")
            (mapconcat #'my/shellcheck--preview codes "\n\n"))))

(defun my/shellcheck--flymake-tooltip (original diagnostic destination &rest args)
  "Append local examples to Flymake hover formatting only."
  (let ((text (apply original diagnostic destination args)))
    (if (eq destination :help-echo)
        (if-let* ((code (my/shellcheck--flymake-code diagnostic)))
            (concat text "\n\n" (my/shellcheck--preview code))
          text)
      text)))

(defun my/shellcheck--hide-popup ()
  "Hide the transient preview on the next editing command."
  (when (featurep 'posframe) (posframe-hide my/shellcheck--popup-buffer))
  (setq my/shellcheck--popup-origin nil))

(defun my/shellcheck--hide-mouse-popup (&rest _)
  "Hide a mouse preview when Emacs cancels the underlying tooltip."
  (when (eq my/shellcheck--popup-origin 'mouse)
    (my/shellcheck--hide-popup)))

(defun my/shellcheck--popup-position (info)
  "Place below point or flip above, keeping the popup inside its parent.
INFO is the measured geometry supplied by posframe, including popup borders."
  (let* ((position (posframe-poshandler-point-bottom-left-corner info))
         (width (or (plist-get info :posframe-width) 0))
         (height (or (plist-get info :posframe-height) 0))
         (right (max 0 (- (plist-get info :parent-frame-width) width 8)))
         (bottom (max 0 (- (plist-get info :parent-frame-height) height 8))))
    (cons (max (min 8 right) (min (car position) right))
          (max (min 8 bottom) (min (cdr position) bottom)))))

(defun my/shellcheck--popup-limits (&optional max-width max-height min-width)
  "Return character size limits fitted to the current frame and point.
Use the larger of the spaces above/below point, allowing for popup padding.
Optional MAX-WIDTH, MAX-HEIGHT and MIN-WIDTH override character limits;
the frame bounds still take precedence."
  (let* ((window (selected-window))
         (position (posn-at-point (point) window))
         (edges (window-inside-pixel-edges window))
         (line-height (max 1 (frame-char-height)))
         (top (+ (nth 1 edges) (or (cdr (posn-x-y position)) 0)))
         (available (max (- top 8)
                         (- (frame-pixel-height) top line-height 8)))
         (width (max 1 (min (or max-width 86) (/ (max 1 (- (frame-pixel-width) 32))
                                  (max 1 (frame-char-width))))))
         (height (max 1 (min (or max-height 30) (/ (max 1 (- available 16)) line-height)))))
    (list :max-width width :min-width (max 1 (min (or min-width 36) width)) :max-height height)))

(defun my/shellcheck--show-popup (code &optional text origin)
  "Show CODE or supplied TEXT with frame-aware placement at current point.
ORIGIN distinguishes mouse previews from point previews.  Return non-nil
only when a child-frame popup was actually used."
  (when (and (require 'posframe nil t) (posframe-workable-p))
    (apply #'posframe-show my/shellcheck--popup-buffer
           :string (or text (my/shellcheck--preview code)) :position (point)
           :poshandler #'my/shellcheck--popup-position
           :background-color (face-background 'default nil t)
           :foreground-color (face-foreground 'default nil t)
           :internal-border-width 8
           :internal-border-color (face-background 'default nil t)
           :accept-focus nil
           (my/shellcheck--popup-limits))
    (setq my/shellcheck--popup-origin (or origin 'point))
    t))

(defun my/shellcheck--mouse-hover (event)
  "Use the bounded popup for a diagnostic under mouse EVENT.
Handle Flycheck, Flymake and hover text in Eglot-managed programming buffers.
Other tooltips retain their normal behavior.  Do not move editing point."
  (when (and (display-graphic-p) (stringp tooltip-help-message))
    ;; tooltip-functions usually receives nil: its recorded mouse-motion
    ;; event is maintained by GUD, not by normal help-echo hovering.  Prefer
    ;; live pixels to that event, which may also be stale.
    (let* ((pixels (mouse-pixel-position))
           (frame (car pixels))
           (x (cadr pixels))
           (y (cddr pixels))
           (position (or (when (and (frame-live-p frame) (numberp x) (numberp y))
                           (posn-at-x-y x y frame t))
                         (and event (event-end event))))
           (window (and position (posn-window position)))
           (pos (and position (posn-point position))))
      (when (and (window-live-p window) (integerp pos))
        (with-selected-window window
          (save-excursion
            (goto-char pos)
            (let ((code (my/shellcheck--code-at-point))
                  (errors (when (and (bound-and-true-p flycheck-mode)
                                     (fboundp 'flycheck-overlay-errors-at))
                            (flycheck-overlay-errors-at pos)))
                  (diagnostics (when (and (bound-and-true-p flymake-mode)
                                          (fboundp 'flymake-diagnostics))
                                 (flymake-diagnostics pos)))
                  (eglot-hover (and (bound-and-true-p eglot--managed-mode)
                                    (derived-mode-p 'prog-mode))))
              (when (or code errors diagnostics eglot-hover)
                (my/shellcheck--show-popup code tooltip-help-message 'mouse)))))))))

(defun my/shellcheck--idle ()
  "Show a compact local explanation at point in graphical programming buffers."
  (when (and my/shellcheck-popup-enabled (display-graphic-p)
             (not (eq my/shellcheck--popup-origin 'mouse))
             (derived-mode-p 'prog-mode) (not (active-minibuffer-window))
             (not (region-active-p)))
    (when-let* ((code (my/shellcheck--code-at-point)))
      (unless (my/shellcheck--show-popup code)
        (tooltip-show (my/shellcheck--preview code))))))

(defun my/shellcheck-update-docs ()
  "Download or fast-forward the local ShellCheck wiki asynchronously.
Only this explicit command uses the network; hover and explanations are offline."
  (interactive)
  (unless (executable-find "git") (user-error "Git is required to download the wiki"))
  (when (get-process "shellcheck-docs-update") (user-error "Documentation update is already running"))
  (let* ((dir (directory-file-name (expand-file-name my/shellcheck-doc-directory)))
         (exists (file-directory-p (expand-file-name ".git" dir)))
         (command (if exists (list "git" "-C" dir "pull" "--ff-only")
                    (list "git" "clone" "--depth" "1"
                          "https://github.com/koalaman/shellcheck.wiki.git" dir))))
    (unless exists (make-directory (file-name-directory dir) t))
    (make-process :name "shellcheck-docs-update" :buffer "*ShellCheck documentation update*"
                  :command command :noquery t
                  :sentinel (lambda (process _event)
                              (when (memq (process-status process) '(exit signal))
                                (clrhash my/shellcheck--cache)
                                (message "ShellCheck documentation update %s; see *ShellCheck documentation update*"
                                         (if (= 0 (process-exit-status process)) "finished" "failed")))))
    (message "Updating local ShellCheck documentation...")))

(with-eval-after-load 'flycheck
  (setq flycheck-help-echo-function #'my/shellcheck--flycheck-tooltip)
  (define-key flycheck-command-map (kbd "h") #'my/shellcheck-explain)
  ;; Use the underlying property directly: Flycheck's generalized-variable
  ;; setter is not defined when this deferred body is first macroexpanded.
  (put 'sh-shellcheck 'flycheck-error-explainer
       (lambda (err) (apply-partially #'my/shellcheck--insert-explanation (flycheck-error-id err)))))
(with-eval-after-load 'flymake
  (unless (advice-member-p #'my/shellcheck--flymake-tooltip 'flymake--format-diagnostic)
    (advice-add 'flymake--format-diagnostic :around #'my/shellcheck--flymake-tooltip)))
(with-eval-after-load 'tooltip
  ;; Run before the default native tooltip handler; return nil to fall back
  ;; when this is unrelated help or child frames are unavailable.
  (add-hook 'tooltip-functions #'my/shellcheck--mouse-hover -90)
  (unless (advice-member-p #'my/shellcheck--hide-mouse-popup 'tooltip-hide)
    (advice-add 'tooltip-hide :after #'my/shellcheck--hide-mouse-popup)))
;; Available even when only Eglot/Flymake is active.
(define-key prog-mode-map (kbd "C-c ! h") #'my/shellcheck-explain)
(add-hook 'post-command-hook #'my/shellcheck--hide-popup)
(when (timerp my/shellcheck--timer) (cancel-timer my/shellcheck--timer))
(setq my/shellcheck--timer (run-with-idle-timer my/shellcheck-popup-delay t #'my/shellcheck--idle))

(provide 'my-shellcheck-help)
;;; my-shellcheck-help.el ends here
