;;; my-syslog-display.el --- Non-destructive terminal log display -*- lexical-binding: t; -*-

(require 'ansi-color)
(require 'cl-lib)

(defvar-local my/syslog-display--timer nil)

(defconst my/syslog-display--hidden-text-regexp
  (concat "[\r\0]+\\|"
          ;; OSC title/hyperlink controls, CSI (including truncated/doubled
          ;; bracket fragments), short ESC controls, and a bare ESC fallback.
          "\e\\(?:\\][^\a\e\n]*\\(?:\a\\|\e\\\\\\)"
          "\\|\\[\\[?[0-?]*[ -/]*[@-~]?\\|[ -/]*[@-~]?\\)\\|"
          (regexp-opt (list "…"
                            ;; Undecided/mixed-encoding serial logs can retain
                            ;; UTF-8 bytes as Emacs raw-byte characters.
                            (string-to-multibyte (unibyte-string #xe2 #x80 #xa6)))))
  "CR/NUL runs, escape controls and ellipsis markers to render in a log.")

(defun my/syslog-display--replacement (begin end)
  "Return the display replacement for a control span from BEGIN to END.
An internal CR/NUL run separates progress/status fragments with one visual
newline.  Runs before a newline or end of buffer and other controls are hidden."
  (if (and (memq (char-after begin) '(?\r 0))
           (char-after end)
           (not (eq (char-after end) ?\n)))
      "\n"
    ""))

(defun my/syslog-display--clear ()
  "Remove only overlays belonging to the terminal log display."
  (remove-overlays (point-min) (point-max) 'my/syslog-display t))

(defun syslog-terminal-rendering-refresh (&optional buffer)
  "Render terminal escapes, carriage returns and ellipses in BUFFER.
Control bytes are hidden, never deleted.  ANSI colors take precedence
over syntax colors where the log explicitly requests a color."
  (interactive)
  (with-current-buffer (or buffer (current-buffer))
    (when syslog-terminal-rendering-mode
      (when (timerp my/syslog-display--timer)
        (cancel-timer my/syslog-display--timer))
      (setq my/syslog-display--timer nil)
      (save-restriction
        (widen)
        (save-excursion
          (save-match-data
            (my/syslog-display--clear)
            ;; Track ANSI overlays, including the hidden control sequences,
            ;; so refresh/disable never removes other modules' overlays.
            (let ((original-make-overlay (symbol-function 'make-overlay))
                  (ansi-color-context-region nil)
                  (ansi-color-apply-face-function #'ansi-color-apply-overlay-face))
              (cl-letf (((symbol-function 'make-overlay)
                         (lambda (&rest args)
                           (let ((overlay (apply original-make-overlay args)))
                             (overlay-put overlay 'my/syslog-display t)
                             (overlay-put overlay 'evaporate t)
                             overlay))))
                (ansi-color-apply-on-region (point-min) (point-max) t)))
            (goto-char (point-min))
            (while (re-search-forward my/syslog-display--hidden-text-regexp nil t)
              (let ((overlay (make-overlay (match-beginning 0) (match-end 0))))
                (overlay-put overlay 'my/syslog-display t)
                (overlay-put overlay 'evaporate t)
                (overlay-put overlay 'display
                             (my/syslog-display--replacement
                              (overlay-start overlay) (overlay-end overlay)))))))))))

(defun my/syslog-display--changed (&rest _)
  "Debounce rendering after edits, auto-revert or appended output."
  (when (timerp my/syslog-display--timer)
    (cancel-timer my/syslog-display--timer))
  (setq my/syslog-display--timer
        (run-with-idle-timer 0.25 nil #'my/syslog-display--refresh-live
                             (current-buffer))))

(defun my/syslog-display--refresh-live (buffer)
  "Refresh BUFFER only if it still exists."
  (when (buffer-live-p buffer)
    (syslog-terminal-rendering-refresh buffer)))

(defun my/syslog-display--cleanup ()
  "Cancel pending work and remove display overlays."
  (when (timerp my/syslog-display--timer)
    (cancel-timer my/syslog-display--timer))
  (setq my/syslog-display--timer nil)
  (save-restriction (widen) (my/syslog-display--clear)))

(define-minor-mode syslog-terminal-rendering-mode
  "Toggle terminal log rendering without changing the underlying text.
Disable this mode to see original ESC, CR, NUL and ellipsis characters.
Enable it to display ANSI colors and visual CR/NUL line breaks."
  :lighter nil
  (if syslog-terminal-rendering-mode
      (progn
        (add-hook 'after-change-functions #'my/syslog-display--changed nil t)
        (add-hook 'kill-buffer-hook #'my/syslog-display--cleanup nil t)
        (add-hook 'change-major-mode-hook #'my/syslog-display--cleanup nil t)
        (syslog-terminal-rendering-refresh))
    (remove-hook 'after-change-functions #'my/syslog-display--changed t)
    (remove-hook 'kill-buffer-hook #'my/syslog-display--cleanup t)
    (remove-hook 'change-major-mode-hook #'my/syslog-display--cleanup t)
    (my/syslog-display--cleanup)))

;; Preserve existing interactive commands and saved user shortcuts.
(defalias 'my/syslog-display-mode #'syslog-terminal-rendering-mode)
(defalias 'my/syslog-display-refresh #'syslog-terminal-rendering-refresh)

(defun my/syslog-display-enable ()
  "Enable terminal log rendering in a syslog buffer."
  (syslog-terminal-rendering-mode 1))

(add-hook 'syslog-mode-hook #'my/syslog-display-enable 90)
(dolist (buffer (buffer-list))
  (with-current-buffer buffer
    (when (derived-mode-p 'syslog-mode)
      (if (local-variable-p 'syslog-terminal-rendering-mode)
          ;; Respect an explicit unfiltered view when this module is reloaded.
          (when syslog-terminal-rendering-mode
            (syslog-terminal-rendering-refresh))
        (my/syslog-display-enable)))))

(provide 'my-syslog-display)
;;; my-syslog-display.el ends here
