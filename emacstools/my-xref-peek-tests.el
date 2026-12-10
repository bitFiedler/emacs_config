;;; my-xref-peek-tests.el --- Peek tests -*- lexical-binding: t; -*-
(require 'ert)
(load-file (expand-file-name "my-xref-peek.el" (file-name-directory load-file-name)))
(ert-deftest my/peek-preview-scrolls-and-cancel-restores ()
  (save-window-excursion
    (let ((source (generate-new-buffer "peek-source"))
          (target (generate-new-buffer "peek-target")))
      (unwind-protect
          (progn
            (switch-to-buffer source) (insert "symbol") (goto-char 3)
            (with-current-buffer target
              (emacs-lisp-mode)
              (dotimes (_ 200) (insert "(message \"hello\")\n")))
            (cl-letf (((symbol-function 'xref-find-backend) (lambda () 'test))
                      ((symbol-function 'xref-backend-identifier-at-point) (lambda (_) "symbol"))
                      ((symbol-function 'xref-backend-definitions)
                       (lambda (&rest _) (list (xref-make "symbol" (xref-make-buffer-location target 1))))))
              (my/xref-peek)
              (should buffer-read-only)
              (should (eq (buffer-base-buffer) target))
              (scroll-up-command 3)
              (should (> (window-start) 1))
              (should (eq (key-binding (kbd "r")) #'my/xref-peek-references))
              (my/xref-peek-close)
              (should (eq (current-buffer) source))
              (should (= (point) 3))
              (should-not (buffer-local-value 'buffer-read-only target))))
        (my/xref-peek-close)
        (kill-buffer source) (kill-buffer target)))))
(ert-deftest my/peek-failed-query-restores-origin ()
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (cl-letf (((symbol-function 'xref-find-backend) (lambda () (user-error "No backend"))))
        (should-error (my/xref-peek))
        (should-not my/xref-peek--layout)))))
(ert-run-tests-batch-and-exit)
