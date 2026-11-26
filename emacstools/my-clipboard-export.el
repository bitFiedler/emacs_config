;;; my-clipboard-export.el --- Export valid Unicode clipboard text -*- lexical-binding: t; -*-

(defgroup my/clipboard-export nil "Text sent to the system clipboard." :group 'killing)
(defcustom my/clipboard-invalid-byte-replacement "�"
  "Text replacing undecodable raw bytes in system clipboard exports.
The original buffer and kill-ring entry are preserved.  Use an empty string
to omit invalid bytes instead.  Valid Unicode is never replaced."
  :type 'string :group 'my/clipboard-export)

(defconst my/clipboard--raw-byte-regexp
  (concat "[" (string #x3fff80) "-" (string #x3fffff) "]")
  "Emacs raw-byte characters which cannot be exported as valid Unicode.")

(defvar my/clipboard--original-cut-function nil
  "Underlying GUI, Wayland or other configured clipboard writer.")

(defun my/clipboard--prepare (text)
  "Return (UNICODE-TEXT . REPLACEMENT-COUNT) for clipboard TEXT.
Decode unibyte UTF-8 text first, retaining undecodable bytes for replacement."
  (unless (multibyte-string-p text)
    (setq text (decode-coding-string text 'utf-8-unix)))
  (let ((count 0))
    (when (string-match-p my/clipboard--raw-byte-regexp text)
      (setq text
            (replace-regexp-in-string
             my/clipboard--raw-byte-regexp
             (lambda (_)
               (setq count (1+ count))
               my/clipboard-invalid-byte-replacement)
             text t t)))
    (cons text count)))

(defun my/clipboard-copy (text)
  "Pass valid Unicode TEXT to the configured system clipboard writer.
This affects only external clipboard export, not the buffer or kill ring."
  (let ((prepared (my/clipboard--prepare text)))
    (funcall my/clipboard--original-cut-function (car prepared))
    (when (> (cdr prepared) 0)
      (message "Clipboard: replaced %d invalid byte%s with %S; original text preserved"
               (cdr prepared) (if (= (cdr prepared) 1) "" "s")
               my/clipboard-invalid-byte-replacement))))

(defun my/clipboard-export-enable ()
  "Wrap the current clipboard writer once, preserving its backend.
Call after changing clipboard backends, or reload this module."
  (interactive)
  (when (and interprogram-cut-function
             (not (eq interprogram-cut-function #'my/clipboard-copy)))
    (setq my/clipboard--original-cut-function interprogram-cut-function
          interprogram-cut-function #'my/clipboard-copy)))

(my/clipboard-export-enable)
(provide 'my-clipboard-export)
;;; my-clipboard-export.el ends here
