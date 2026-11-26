;;; my-ascii-table-tests.el --- Character reference tests -*- lexical-binding: t; -*-
(require 'ert)
(let ((directory (file-name-directory (or load-file-name buffer-file-name))))
  (load-file (expand-file-name "ascii-table.el" directory))
  (load-file (expand-file-name "my-ascii-table.el" directory)))

(ert-deftest my/ascii-table-decimal-and-hex-together ()
  (save-window-excursion
    (unwind-protect
        (progn
          (ascii-table)
          (should (derived-mode-p 'my/ascii-table-mode))
          (should buffer-read-only)
          (should-not (buffer-modified-p))
          (should (eq (key-binding (kbd "q")) 'quit-window))
          (should-error (insert "oops") :type 'buffer-read-only)
          (let ((text (buffer-string)))
            (should (string-match-p "dec *│ hex *│ val" text))
            (should (string-match-p "124 *│ 0x7C *│ '|'" text))
            (should (string-match-p "255 *│ 0xFF *│ 'ÿ'" text))
            (should-not (string-match-p "[\0-\10\13-\37\177-\237]" text))))
      (when (get-buffer "*ASCII*") (kill-buffer "*ASCII*")))))

(ert-deftest my/ascii-table-representations ()
  (dolist (entry '((0 . "NUL (^@)") (9 . "TAB (^I)") (10 . "LF (^J)")
                   (13 . "CR (^M)") (27 . "ESC (^[)") (32 . "SPC")
                   (127 . "DEL (^?)") (128 . "U+0080") (160 . "NBSP") (173 . "SHY")))
    (should (equal (my/ascii-table-value (car entry)) (cdr entry)))))

(ert-deftest my/ascii-table-narrow-layout-and-refresh ()
  (save-window-excursion
    (unwind-protect
        (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) 40)))
          (ascii-table 65)
          (goto-char (point-min))
          (search-forward "┌")
          (beginning-of-line)
          (should (<= (- (line-end-position) (line-beginning-position)) 40))
          (should (string-match-p "65 *│ 0x41 *│ 'A'" (buffer-string)))
          (should-not (string-match-p "0x42" (buffer-string)))
          (my/ascii-table-refresh)
          (should (= my/ascii-table--limit 65))
          (should buffer-read-only)
          (should-not (buffer-modified-p)))
      (when (get-buffer "*ASCII*") (kill-buffer "*ASCII*")))))

(ert-deftest my/ascii-table-legacy-entry-points ()
  (save-window-excursion
    (unwind-protect
        (progn
          (ascii-table-hex)
          (should (string-match-p "255 *│ 0xFF" (buffer-string)))
          (ascii-table-octal 10)
          (should (string-match-p "dec *│ hex *│ oct *│ val" (buffer-string)))
          (should (string-match-p "10 *│ 0x0A *│ 012 *│ LF" (buffer-string))))
      (when (get-buffer "*ASCII*") (kill-buffer "*ASCII*")))))

(ert-run-tests-batch-and-exit)
