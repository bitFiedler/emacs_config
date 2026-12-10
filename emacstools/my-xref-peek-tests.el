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
(ert-deftest my/peek-return-overrides-source-return-and-name-is-stable ()
  (save-window-excursion
    (let ((source (generate-new-buffer "peek-origin"))
          (target (generate-new-buffer "peek-code")))
      (unwind-protect
          (progn
            (switch-to-buffer source) (insert "symbol") (goto-char 2)
            (with-current-buffer target
              (insert "first\nsecond\n")
              (use-local-map (make-sparse-keymap))
              (local-set-key (kbd "<return>") #'newline-and-indent))
            (setq my/xref-peek--origin (point-marker)
                  my/xref-peek--layout (current-window-configuration)
                  my/xref-peek--index 0
                  my/xref-peek--items
                  (list (xref-make "first" (xref-make-buffer-location target 1))
                        (xref-make "second" (xref-make-buffer-location target 7))))
            (my/xref-peek--show)
            (let ((name (buffer-name)))
              (my/xref-peek-next)
              (should (equal name (buffer-name))))
            (should (eq (key-binding (kbd "RET")) #'my/xref-peek-open))
            (should (eq (key-binding (kbd "<return>")) #'my/xref-peek-open))
            (call-interactively (key-binding (kbd "<return>")))
            (should (eq (current-buffer) target))
            (should (= (point) 7))
            (should-not buffer-read-only)
            (should (equal (buffer-string) "first\nsecond\n")))
        (my/xref-peek-close)
        (kill-buffer source) (kill-buffer target)))))

(ert-run-tests-batch-and-exit)
