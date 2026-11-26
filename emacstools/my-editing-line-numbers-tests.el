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


(ert-deftest my/line-numbers-legacy-syslog-mode-reapplies-policy ()
  (require 'package)
  (package-initialize)
  (require 'syslog-mode)
  (with-temp-buffer
    (rename-buffer "minicom-line-number-regression.log" t)
    (setq buffer-file-name "/tmp/minicom-line-number-regression.log")
    (insert "Jan  1 12:34:56 host service: test record\n")
    (fundamental-mode)
    (display-line-numbers-mode 1)
    (syslog-mode)
    (should (eq major-mode 'syslog-mode))
    (should buffer-read-only)
    (should display-line-numbers-mode)
    (should display-line-numbers)))

(ert-deftest my/line-numbers-file-and-revert-hooks-repair-inconsistent-state ()
  (with-temp-buffer
    (rename-buffer "file-setup-number-regression.log" t)
    (setq buffer-file-name "/tmp/file-setup-number-regression.log")
    (dolist (hook '(find-file-hook hack-local-variables-hook after-revert-hook))
      (display-line-numbers-mode 1)
      (setq-local display-line-numbers nil)
      (run-hooks hook)
      (should display-line-numbers-mode)
      (should display-line-numbers))))

(ert-deftest my/line-numbers-file-repair-honors-global-disable-and-utility-exclusion ()
  (with-temp-buffer
    (special-mode)
    (setq buffer-file-name "/tmp/utility-buffer.txt")
    (display-line-numbers-mode 1)
    (my/editing-line-numbers-after-file-setup)
    (should-not display-line-numbers-mode))
  (with-temp-buffer
    (let ((my/editing-line-numbers-mode nil))
      (setq buffer-file-name "/tmp/not-managed.txt")
      (display-line-numbers-mode -1)
      (my/editing-line-numbers-after-file-setup)
      (should-not display-line-numbers-mode))))

(ert-run-tests-batch-and-exit)
