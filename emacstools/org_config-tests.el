;;; org_config-tests.el --- Org pairing regression -*- lexical-binding: t; -*-
(require 'ert)
(require 'org)
(require 'org-tempo)
(require 'elec-pair)
;; Package installation is outside the scope of this isolated check.
(defmacro use-package (&rest _) nil)
(load-file (expand-file-name "org_config.el" (file-name-directory load-file-name)))
(ert-deftest my/org-tempo-does-not-leave-an-angle-bracket ()
  (with-temp-buffer
    (org-mode)
    (electric-pair-local-mode 1)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "< s")))
    (should (equal (buffer-string) "<s"))
    (org-tempo-complete-tag)
    (should (string-match-p "#\\+begin_src" (buffer-string)))
    (should (string-match-p "#\\+end_src" (buffer-string)))
    (should-not (string-match-p ">" (buffer-string)))))
(ert-deftest my/org-pair-policy-keeps-parent-policy-and-other-modes ()
  (with-temp-buffer
    (let ((electric-pair-inhibit-predicate (lambda (char) (eq char ?\"))))
      (org-mode)
      (my/org-setup-electric-pair)
      (should (funcall electric-pair-inhibit-predicate ?<))
      (should (funcall electric-pair-inhibit-predicate ?\"))
      (should-not (funcall electric-pair-inhibit-predicate ?\()))))
(ert-run-tests-batch-and-exit)
