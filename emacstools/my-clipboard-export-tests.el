;;; my-clipboard-export-tests.el --- Unicode clipboard export checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(load-file (expand-file-name "my-clipboard-export.el"
                             (file-name-directory (or load-file-name buffer-file-name))))

(ert-deftest my/clipboard-export-preserves-valid-unicode ()
  (let* ((text "ä → … 中文\nlast\n")
         (prepared (my/clipboard--prepare text)))
    (should (equal (car prepared) text))
    (should (zerop (cdr prepared)))
    (should (equal (my/clipboard--prepare (encode-coding-string text 'utf-8-unix))
                   prepared))))

(ert-deftest my/clipboard-export-replaces-three-truncated-log-bytes ()
  (let* ((raw (decode-coding-string
               (unibyte-string ?a #xe2 ?\n ?b #xe2 ?\n ?c #xe2) 'utf-8-unix))
         (prepared (my/clipboard--prepare raw)))
    (should (= (cdr prepared) 3))
    (should (equal (car prepared) "a�\nb�\nc�"))
    (should-not (string-match-p my/clipboard--raw-byte-regexp (car prepared)))
    (should (equal (decode-coding-string (encode-coding-string (car prepared) 'utf-8-unix)
                                       'utf-8-unix)
                   (car prepared)))))

(ert-deftest my/clipboard-export-keeps-buffer-and-kill-ring-original ()
  (with-temp-buffer
    (let* ((raw (decode-coding-string (unibyte-string ?a #xe2 ?b) 'utf-8-unix))
           (kill-ring nil) (kill-ring-yank-pointer nil) received
           (interprogram-cut-function (lambda (text) (setq received text))))
      (insert raw)
      (set-buffer-modified-p nil)
      (my/clipboard-export-enable)
      (kill-new raw)
      (should (equal received "a�b"))
      (should (equal (car kill-ring) raw))
      (should (equal (buffer-string) raw))
      (should-not (buffer-modified-p)))))

(ert-deftest my/clipboard-export-reload-does-not-wrap-recursively ()
  (let* ((writer (lambda (_) t))
         (interprogram-cut-function writer))
    (my/clipboard-export-enable)
    (my/clipboard-export-enable)
    (should (eq interprogram-cut-function #'my/clipboard-copy))
    (should (eq my/clipboard--original-cut-function writer)))
  (let ((interprogram-cut-function nil))
    (my/clipboard-export-enable)
    (should-not interprogram-cut-function)))

(ert-run-tests-batch-and-exit)
