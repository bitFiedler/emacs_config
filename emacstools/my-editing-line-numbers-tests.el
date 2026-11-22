;;; my-editing-line-numbers-tests.el --- Restore policy checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'desktop)
(load-file (expand-file-name "my-editing-line-numbers.el"
                             (file-name-directory (or load-file-name buffer-file-name))))

(ert-deftest my/line-numbers-desktop-restores-editing-buffer ()
  (with-temp-buffer
    (rename-buffer "line-number-policy-example" t)
    (setq buffer-file-name "/tmp/line-number-policy-example.txt")
    (fundamental-mode)
    ;; A session can restore locals after enabling a saved minor mode.
    (display-line-numbers-mode 1)
    (setq-local display-line-numbers nil)
    (should display-line-numbers-mode)
    (run-hooks 'desktop-after-read-hook)
    (should display-line-numbers-mode)
    (should display-line-numbers)))

(ert-deftest my/line-numbers-utility-buffers-stay-excluded ()
  (with-temp-buffer
    (special-mode)
    (display-line-numbers-mode 1)
    (run-hooks 'desktop-after-read-hook)
    (should-not display-line-numbers-mode)
    (should-not display-line-numbers)))

(ert-run-tests-batch-and-exit)
