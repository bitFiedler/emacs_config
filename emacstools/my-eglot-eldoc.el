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

(defun my/eglot-eldoc-install ()
  "Install multiline Eglot documentation without connecting any server."
  (interactive)
  (when (featurep 'eglot)
    (advice-add 'eglot-hover-eldoc-function :around #'my/eglot-eldoc--hover)
    (add-hook 'eglot-managed-mode-hook #'my/eglot-eldoc--apply)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer (my/eglot-eldoc--apply)))))

(with-eval-after-load 'eglot (my/eglot-eldoc-install))

(provide 'my-eglot-eldoc)
;;; my-eglot-eldoc.el ends here
