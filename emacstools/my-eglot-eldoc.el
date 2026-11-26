;;; my-eglot-eldoc.el --- Multiline Eglot echo-area documentation -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'eldoc)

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

(defun my/eglot-eldoc--hover (original callback &rest args)
  "Let ORIGINAL supply full hover to CALLBACK rather than a first-line echo.
Keep the full document, text properties, other callback metadata and
Eglot's asynchronous request/cancellation behavior unchanged."
  (if (not my/eglot-eldoc-multiline)
      (apply original callback args)
    (apply original
           (lambda (documentation &rest metadata)
             ;; Eglot supplies :echo as a character offset at the first newline.
             ;; Nil makes ElDoc use the full document subject to its line limit.
             (apply callback documentation (plist-put metadata :echo nil)))
           args)))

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
