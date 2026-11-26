;;; my-eglot-eldoc.el --- Multiline Eglot echo-area documentation -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'eldoc)
(require 'subr-x)

(declare-function eglot-managed-p "eglot")

(defgroup my/eglot-eldoc nil
  "Multiline echo-area hover information from Eglot."
  :group 'eglot)

(defcustom my/eglot-eldoc-multiline t
  "Show the full Eglot hover in the echo area, within its line limit."
  :type 'boolean :group 'my/eglot-eldoc)

(defcustom my/eglot-eldoc-max-lines 3
  "Maximum echo-area screen lines for Eglot documentation.
Also constrained by `max-mini-window-height'.  Full documentation remains
available with `eldoc-doc-buffer'.  Reapply with `my/eglot-eldoc-install'."
  :type 'integer :group 'my/eglot-eldoc)

(defcustom my/eglot-eldoc-echo-style 'summary
  "Echo-area hover presentation; the full document remains available separately.
`summary' puts the type/declaration first, omitting Markdown spacing and long
comments.  `full' uses the entire hover within the configured line limit."
  :type '(choice (const summary) (const full)) :group 'my/eglot-eldoc)

(defcustom my/eglot-eldoc-syntax-highlighting t
  "Fontify code in compact echo summaries using the source language."
  :type 'boolean :group 'my/eglot-eldoc)

(defcustom my/eglot-eldoc-color-kind t
  "Use `my/eglot-eldoc-kind' for the summary's kind label."
  :type 'boolean :group 'my/eglot-eldoc)

(defface my/eglot-eldoc-kind
  '((t (:foreground "#ff6c6b")))
  "Face for function, variable, macro and other echo-summary labels."
  :group 'my/eglot-eldoc)

(defun my/eglot-eldoc--fontify (summary mode)
  "Fontify SUMMARY for source MODE without running user mode hooks.
Tree-sitter modes use their classic counterparts so no grammar is required.
Unrecognized modes keep plain code; the kind label can still be colored."
  (when (stringp summary)
    (let* ((end (string-match " " summary))
           (kind (and end (substring summary 0 end)))
           (code (and end (substring summary (1+ end))))
           (mode (cdr (assq mode '((c-ts-mode . c-mode)
                                  (c++-ts-mode . c++-mode)
                                  (c-mode . c-mode) (c++-mode . c++-mode)
                                  (python-ts-mode . python-mode)
                                  (python-mode . python-mode)
                                  (emacs-lisp-mode . emacs-lisp-mode)
                                  (sh-mode . sh-mode) (bash-ts-mode . sh-mode))))))
      (if (not (member kind '("function" "method" "variable" "field" "parameter" "macro")))
          summary
        (when (and my/eglot-eldoc-syntax-highlighting mode)
          (setq code
                (condition-case nil
                    (with-temp-buffer
                      ;; Keep preprocessing context for macro names/arguments.
                      (when (equal kind "macro") (insert "#define "))
                      (let ((start (point)))
                        (insert code)
                        (delay-mode-hooks (funcall mode))
                        (font-lock-ensure)
                        (buffer-substring start (point-max))))
                  (error code))))
        (concat (if my/eglot-eldoc-color-kind
                    (propertize kind 'face 'my/eglot-eldoc-kind)
                  kind)
                " " code)))))

(defvar-local my/eglot-eldoc--saved nil)

(defun my/eglot-eldoc--apply ()
  "Apply multiline display to managed buffers, restoring it on disconnect."
  (if (and my/eglot-eldoc-multiline (eglot-managed-p))
      (progn
        (unless my/eglot-eldoc--saved
          (setq my/eglot-eldoc--saved
                (list :local (local-variable-p 'eldoc-echo-area-use-multiline-p)
                      :value eldoc-echo-area-use-multiline-p)))
        (setq my/eglot-eldoc--saved
              (plist-put my/eglot-eldoc--saved :applied my/eglot-eldoc-max-lines))
        (setq-local eldoc-echo-area-use-multiline-p my/eglot-eldoc-max-lines))
    (when my/eglot-eldoc--saved
      ;; Do not overwrite an unrelated user change made since installation.
      (when (equal eldoc-echo-area-use-multiline-p
                   (plist-get my/eglot-eldoc--saved :applied))
        (if (plist-get my/eglot-eldoc--saved :local)
            (setq-local eldoc-echo-area-use-multiline-p
                        (plist-get my/eglot-eldoc--saved :value))
          (kill-local-variable 'eldoc-echo-area-use-multiline-p)))
      (setq my/eglot-eldoc--saved nil))))

(defun my/eglot-eldoc--plain (text)
  "Normalize TEXT for a compact echo summary, without altering full hover."
  (string-trim (replace-regexp-in-string
                "[ \t\n\r]+" " "
                (replace-regexp-in-string "`" "" text))))

(defun my/eglot-eldoc--summary (documentation)
  "Extract a type-first echo summary from clangd DOCUMENTATION.
Use actual Type fields/declarations only; never infer an unavailable type.
Other server formats fall back to their original full documentation."
  (when (stringp documentation)
    (let ((text (substring-no-properties documentation)) kind name type declaration)
      (when (string-match
             "\\`[ \t\n#*]*\\(variable\\|field\\|parameter\\|function\\|method\\|macro\\)[ \t]+`?\\([^` \t\n]+\\)"
             text)
        (setq kind (match-string 1 text) name (match-string 2 text))
        (when (string-match "^Type:[ \t]*`?\\([^`\n]+\\)" text)
          (setq type (string-trim (match-string 1 text)))
          (setq type (replace-regexp-in-string "[ \t]+(aka .*).*\\'" "" type)))
        (when (string-match "^```[^\n]*\n\\(\\(?:.\\|\n\\)*?\\)\n```" text)
          (setq declaration (match-string 1 text))
          (setq declaration (replace-regexp-in-string "^[ \t]*//[^\n]*\n" "" declaration))
          (setq declaration (my/eglot-eldoc--plain declaration)))
        (cond
         ((and (member kind '("variable" "field" "parameter")) type)
          (format "%s %s %s" kind type name))
         ((and (member kind '("function" "method" "variable" "field" "parameter")) declaration)
          (concat kind " " declaration))
         ((and (equal kind "macro") declaration)
          (concat "macro " (string-remove-prefix "#define " declaration)))
         (t documentation))))))

(defun my/eglot-eldoc--hover (original callback &rest args)
  "Let ORIGINAL supply full hover to CALLBACK rather than a first-line echo.
Keep the full document, text properties, other callback metadata and
Eglot's asynchronous request/cancellation behavior unchanged."
  (if (not my/eglot-eldoc-multiline)
      (apply original callback args)
    (let ((source-mode major-mode))
      (apply original
           (lambda (documentation &rest metadata)
             ;; Supply a compact echo string while keeping full documentation.
             (apply callback documentation
                    (plist-put metadata :echo
                               (and (eq my/eglot-eldoc-echo-style 'summary)
                                    (my/eglot-eldoc--fontify
                                     (my/eglot-eldoc--summary documentation)
                                     source-mode)))))
           args))))

(defcustom my/eglot-eldoc-mouse-enabled t
  "Show documentation after the mouse rests on an Eglot-managed symbol.
Reapply using `my/eglot-eldoc-install' after changing this option."
  :type 'boolean :group 'my/eglot-eldoc)

(defcustom my/eglot-eldoc-mouse-delay 0.8
  "Seconds the mouse must remain still before requesting documentation."
  :type 'number :group 'my/eglot-eldoc)

(defcustom my/eglot-eldoc-mouse-style 'full
  "Mouse popup content: full documentation or a syntax-colored summary."
  :type '(choice (const full) (const summary)) :group 'my/eglot-eldoc)

(declare-function eglot-current-server "eglot")
(declare-function eglot-server-capable "eglot")
(declare-function eglot--async-request "eglot")
(declare-function eglot--TextDocumentPositionParams "eglot")
(declare-function eglot--hover-info "eglot")
(declare-function flycheck-overlay-errors-at "flycheck")
(declare-function flymake-diagnostics "flymake")
(declare-function my/shellcheck--popup-position "my-shellcheck-help")
(declare-function my/shellcheck--popup-limits "my-shellcheck-help")
(declare-function posframe-workable-p "posframe")
(declare-function posframe-show "posframe")
(declare-function posframe-hide "posframe")

(defvar my/eglot-eldoc--mouse-timer nil)
(defvar my/eglot-eldoc--mouse-target nil)
(defvar my/eglot-eldoc--mouse-since 0)
(defvar my/eglot-eldoc--mouse-requested nil)
(defvar my/eglot-eldoc--mouse-generation 0)
(defconst my/eglot-eldoc--mouse-buffer " *Eglot mouse documentation*")

(defun my/eglot-eldoc--mouse-at ()
  "Return the mouse's text target, including pixels, without selecting it."
  (when (and my/eglot-eldoc-mouse-enabled (display-graphic-p)
             (not (active-minibuffer-window)))
    (let* ((pixels (mouse-pixel-position))
           (frame (car pixels)) (x (cadr pixels)) (y (cddr pixels))
           (position (and (frame-live-p frame) (numberp x) (numberp y)
                          (posn-at-x-y x y frame t)))
           (window (and position (posn-window position)))
           (point (and position (posn-point position))))
      (when (and (window-live-p window) (integerp point)
                 (not (posn-area position)))
        (list window (window-buffer window) point x y)))))

(defun my/eglot-eldoc--mouse-hide ()
  "Invalidate pending responses and hide only our own popup."
  (cl-incf my/eglot-eldoc--mouse-generation)
  (when (featurep 'posframe) (posframe-hide my/eglot-eldoc--mouse-buffer)))

(defun my/eglot-eldoc--mouse-dismiss ()
  "Dismiss on editing; wait for mouse movement before showing again."
  (my/eglot-eldoc--mouse-hide)
  (setq my/eglot-eldoc--mouse-target (my/eglot-eldoc--mouse-at)
        my/eglot-eldoc--mouse-requested t))

(defun my/eglot-eldoc--mouse-diagnostic-p (position)
  "Return non-nil when a diagnostic at POSITION takes priority over hover."
  (or (and (bound-and-true-p flycheck-mode)
           (fboundp 'flycheck-overlay-errors-at)
           (flycheck-overlay-errors-at position))
      (and (bound-and-true-p flymake-mode)
           (fboundp 'flymake-diagnostics)
           (flymake-diagnostics position (min (point-max) (1+ position))))))

(defun my/eglot-eldoc--mouse-text (text mode)
  "Format mouse TEXT for MODE, retaining full documentation by default."
  (let ((summary (and (eq my/eglot-eldoc-mouse-style 'summary)
                      (my/eglot-eldoc--summary text))))
    (or (my/eglot-eldoc--fontify summary mode)
        (when (stringp text)
          (setq text (copy-sequence text))
          (when (and my/eglot-eldoc-color-kind
                     (string-match
                      "\\`[ \t\n#*]*\\(variable\\|field\\|parameter\\|function\\|method\\|macro\\)\\_>"
                      text))
            (put-text-property (match-beginning 1) (match-end 1)
                               'face 'my/eglot-eldoc-kind text))
          text))))

(defun my/eglot-eldoc--mouse-show (text)
  "Show TEXT at temporary point using the shared bounded popup geometry."
  (when (and (fboundp 'my/shellcheck--popup-position)
             (fboundp 'my/shellcheck--popup-limits)
             (require 'posframe nil t) (posframe-workable-p))
    (apply #'posframe-show my/eglot-eldoc--mouse-buffer
           :string text :position (point)
           :poshandler #'my/shellcheck--popup-position
           :background-color (face-background 'default nil t)
           :foreground-color (face-foreground 'default nil t)
           :internal-border-width 8
           :internal-border-color (face-background 'default nil t)
           :accept-focus nil
           (my/shellcheck--popup-limits))))

(defun my/eglot-eldoc--mouse-reply (target generation tick server mode response)
  "Display RESPONSE only while TARGET, GENERATION, TICK and SERVER agree.
MODE is the source language captured before the asynchronous request."
  (pcase-let ((`(,window ,buffer ,position . ,_) target))
    (when (and my/eglot-eldoc-mouse-enabled
               (= generation my/eglot-eldoc--mouse-generation)
               (equal target (my/eglot-eldoc--mouse-at))
               (window-live-p window) (buffer-live-p buffer)
               (eq (window-buffer window) buffer))
      (with-selected-window window
        (save-excursion
          (when (and (= tick (buffer-chars-modified-tick))
                     (eglot-managed-p) (eq server (eglot-current-server)))
            (goto-char position)
            (unless (my/eglot-eldoc--mouse-diagnostic-p position)
              (let* ((contents (plist-get response :contents))
                     (text (and contents
                                (eglot--hover-info contents (plist-get response :range)))))
                (when (and (stringp text) (not (string-empty-p text)))
                  (my/eglot-eldoc--mouse-show
                   (my/eglot-eldoc--mouse-text text mode)))))))))))

(defun my/eglot-eldoc--mouse-request (target)
  "Request documentation asynchronously at TARGET, preserving editing point."
  (pcase-let ((`(,window ,buffer ,position . ,_) target))
    (when (and (window-live-p window) (buffer-live-p buffer)
               (eq (window-buffer window) buffer))
      (with-selected-window window
        (save-excursion
          (goto-char position)
          (when (and (eglot-managed-p) (thing-at-point 'symbol t)
                     (not (my/eglot-eldoc--mouse-diagnostic-p position))
                     (eglot-server-capable :hoverProvider))
            (let ((server (eglot-current-server)))
              (eglot--async-request
               server :textDocument/hover (eglot--TextDocumentPositionParams)
               ;; Separate hint avoids cancelling keyboard ElDoc requests.
               :hint :my/eglot-mouse-hover :timeout 5
               :error-fn #'ignore :timeout-fn #'ignore
               :success-fn
               (apply-partially #'my/eglot-eldoc--mouse-reply target
                                my/eglot-eldoc--mouse-generation
                                (buffer-chars-modified-tick) server major-mode)))))))))

(defun my/eglot-eldoc--mouse-poll ()
  "Observe mouse dwell without consuming mouse events or moving the cursor."
  (condition-case nil
      (let ((target (my/eglot-eldoc--mouse-at)))
        (unless (equal target my/eglot-eldoc--mouse-target)
          (my/eglot-eldoc--mouse-hide)
          (setq my/eglot-eldoc--mouse-target target
                my/eglot-eldoc--mouse-since (float-time)
                my/eglot-eldoc--mouse-requested nil))
        (when (and target (not my/eglot-eldoc--mouse-requested)
                   (>= (- (float-time) my/eglot-eldoc--mouse-since)
                       (max 0 my/eglot-eldoc-mouse-delay)))
          (setq my/eglot-eldoc--mouse-requested t)
          (my/eglot-eldoc--mouse-request target)))
    ;; A disconnect or closing window must not produce recurring timer errors.
    (error (my/eglot-eldoc--mouse-hide))))

(defun my/eglot-eldoc--mouse-install ()
  "Reconfigure the single mouse timer and dismissal hook."
  (when (timerp my/eglot-eldoc--mouse-timer)
    (cancel-timer my/eglot-eldoc--mouse-timer))
  (setq my/eglot-eldoc--mouse-timer nil)
  (my/eglot-eldoc--mouse-hide)
  (setq my/eglot-eldoc--mouse-target nil
        my/eglot-eldoc--mouse-requested nil)
  (remove-hook 'pre-command-hook #'my/eglot-eldoc--mouse-dismiss)
  (when my/eglot-eldoc-mouse-enabled
    (add-hook 'pre-command-hook #'my/eglot-eldoc--mouse-dismiss)
    (setq my/eglot-eldoc--mouse-timer
          (run-with-timer 0.1 0.1 #'my/eglot-eldoc--mouse-poll))))

(defun my/eglot-eldoc-install ()
  "Install multiline Eglot documentation without connecting any server."
  (interactive)
  (when (featurep 'eglot)
    (my/eglot-eldoc--mouse-install)
    (advice-add 'eglot-hover-eldoc-function :around #'my/eglot-eldoc--hover)
    (add-hook 'eglot-managed-mode-hook #'my/eglot-eldoc--apply)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer (my/eglot-eldoc--apply)))))

(with-eval-after-load 'eglot (my/eglot-eldoc-install))

(provide 'my-eglot-eldoc)
;;; my-eglot-eldoc.el ends here
