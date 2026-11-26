;;; my-ascii-table.el --- Readable ASCII and Latin-1 reference -*- lexical-binding: t; -*-

(require 'cl-lib)

(defgroup my/ascii-table nil "Personal character reference." :group 'help)
(defcustom my/ascii-table-columns nil
  "Number of dec/hex/value groups; nil fits up to four groups to the window.
The octal command adds an octal column to each group."
  :type '(choice (const :tag "Fit window" nil) (integer :tag "Groups"))
  :group 'my/ascii-table)

(defvar-local my/ascii-table--limit 255)
(defvar-local my/ascii-table--base nil)

(defconst my/ascii-table--controls
  ["NUL" "SOH" "STX" "ETX" "EOT" "ENQ" "ACK" "BEL"
   "BS" "TAB" "LF" "VT" "FF" "CR" "SO" "SI"
   "DLE" "DC1" "DC2" "DC3" "DC4" "NAK" "SYN" "ETB"
   "CAN" "EM" "SUB" "ESC" "FS" "GS" "RS" "US"]
  "ASCII control names, indexed by character code.")

(defun my/ascii-table-value (code)
  "Return a readable representation of CODE without inserting control bytes."
  (cond ((< code 32) (format "%s (^%c)" (aref my/ascii-table--controls code) (+ code 64)))
        ((= code 32) "SPC")
        ((= code 127) "DEL (^?)")
        ((<= 128 code 159) (format "U+%04X" code))
        ((= code 160) "NBSP")
        ((= code 173) "SHY")
        (t (format "'%c'" code))))

(defun my/ascii-table--border (widths left middle right)
  "Insert a table border using WIDTHS and LEFT, MIDDLE, RIGHT glyphs."
  (insert (propertize
           (concat left (mapconcat (lambda (width) (make-string (+ width 2) ?─))
                                   widths middle) right "\n")
           'face 'shadow)))

(defun my/ascii-table--row (values widths &optional heading)
  "Insert a table row of VALUES padded to WIDTHS, optionally as a HEADING."
  (insert (propertize "│ " 'face 'shadow))
  (cl-loop for value in values for width in widths for first = t then nil
           do (unless first (insert (propertize " │ " 'face 'shadow)))
           do (insert (if heading
                          (propertize (format (format "%%-%ds" width) value)
                                      'face 'font-lock-keyword-face)
                        (concat value (make-string (max 0 (- width (string-width value))) ?\s)))))
  (insert (propertize " │\n" 'face 'shadow)))

(define-derived-mode my/ascii-table-mode special-mode "ASCII"
  "Read-only ASCII/Latin-1 reference; q quits and g refreshes the table."
  (setq-local truncate-lines t)
  (setq-local revert-buffer-function #'my/ascii-table-refresh))

(define-key my/ascii-table-mode-map (kbd "g") #'my/ascii-table-refresh)

(defun my/ascii-table-refresh (&rest _)
  "Refresh the character table, adapting its layout to the current window."
  (interactive)
  (ascii-table my/ascii-table--limit my/ascii-table--base))

(defun my/ascii-table-read-only (_original &optional limit base)
  "Display LIMIT characters in a protected dec/hex/value reference.
Keep the bundled library unchanged.  BASE 8 adds octal; decimal and hex
commands both show decimal and hexadecimal values together."
  (setq limit (if limit (prefix-numeric-value limit) 255))
  (unless (and (integerp limit) (<= 0 limit) (characterp limit))
    (user-error "The limit must be a nonnegative character code"))
  (switch-to-buffer "*ASCII*")
  (let* ((inhibit-read-only t)
         (octal (eq base 8))
         (dec-width (max 3 (length (number-to-string limit))))
         (hex-width (max 4 (length (format "0x%02X" limit))))
         (group-widths (append (list dec-width hex-width) (when octal '(3)) '(8)))
         (group-width (+ (apply #'+ group-widths) (* 3 (length group-widths))))
         (groups (max 1 (min 4 (or my/ascii-table-columns
                                  (/ (max 1 (1- (window-body-width))) group-width)))))
         (widths (apply #'append (make-list groups group-widths)))
         (headings (apply #'append
                          (make-list groups (append '("dec" "hex")
                                                    (when octal '("oct")) '("val")))))
         (rows (ceiling (1+ limit) groups)))
    (erase-buffer)
    (insert (propertize (format "ASCII / Latin-1 reference: 0–%d\n" limit) 'face 'bold)
            "0–127: ASCII; 128–255: Latin-1 (not UTF-8 bytes).\n"
            "Control names use caret notation; 128–159 are C1 controls.\n"
            "SPC = space; NBSP = nonbreaking space; SHY = soft hyphen.\n\n")
    (my/ascii-table--border widths "┌" "┬" "┐")
    (my/ascii-table--row headings widths t)
    (my/ascii-table--border widths "├" "┼" "┤")
    (dotimes (row rows)
      (let (values)
        (dotimes (group groups)
          (let ((code (+ (* row groups) group)))
            (setq values
                  (append values
                          (if (> code limit) (make-list (length group-widths) "")
                            (append (list (propertize (format (format "%%%dd" dec-width) code)
                                                     'face 'font-lock-constant-face)
                                          (propertize (format "0x%02X" code) 'face 'font-lock-constant-face))
                                    (when octal (list (format "%03o" code)))
                                    (list (my/ascii-table-value code))))))))
        (my/ascii-table--row values widths)))
    (my/ascii-table--border widths "└" "┴" "┘")
    (insert "\ng: refresh for window width    q: quit\n")
    (goto-char (point-min))
    (my/ascii-table-mode)
    (setq-local my/ascii-table--limit limit my/ascii-table--base base)
    (set-buffer-modified-p nil)))

(with-eval-after-load 'ascii-table
  (unless (advice-member-p #'my/ascii-table-read-only 'ascii-table)
    (advice-add 'ascii-table :around #'my/ascii-table-read-only)))

(provide 'my-ascii-table)
;;; my-ascii-table.el ends here
