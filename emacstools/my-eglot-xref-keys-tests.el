;;; my-eglot-xref-keys-tests.el --- Xref precedence checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(load-file (expand-file-name "my-eglot-xref-keys.el"
                             (file-name-directory (or load-file-name buffer-file-name))))
(defvar my/test-tags-mode nil)

(ert-deftest my/eglot-xref-keys-override-and-release-tag-bindings ()
  (with-temp-buffer
    (let* ((tags-map (make-sparse-keymap))
           (my/test-tags-mode t)
           (minor-mode-map-alist (cons (cons 'my/test-tags-mode tags-map)
                                       minor-mode-map-alist)))
      (dolist (key '("M-." "M-," "M-?"))
        (define-key tags-map (kbd key) #'ignore))
      (define-key tags-map (kbd "C-.") #'ignore)
      (should (eq (key-binding (kbd "M-.")) #'ignore))
      ;; Exercise the actual managed-mode activation flag, with no LSP process.
      (setq-local eglot--managed-mode t)
      (dolist (entry '(("M-." . xref-find-definitions)
                       ("M-," . xref-go-back)
                       ("M-?" . xref-find-references)))
        (should (eq (key-binding (kbd (car entry))) (cdr entry))))
      (should (eq (key-binding (kbd "C-.")) #'ignore))
      (setq-local eglot--managed-mode nil)
      (should (eq (key-binding (kbd "M-.")) #'ignore)))))

(ert-deftest my/eglot-xref-backend-priority-survives-later-tag-activation ()
  (with-temp-buffer
    (setq-local eglot--managed-mode t)
    (setq-local xref-backend-functions '(my/test-tag-backend eglot-xref-backend t))
    (my/eglot-xref-keys-prioritize-backend)
    (add-hook 'xref-backend-functions #'my/test-later-tag-backend nil t)
    (should (eq (car xref-backend-functions) #'eglot-xref-backend))
    (remove-hook 'xref-backend-functions #'eglot-xref-backend t)
    (should (memq #'my/test-tag-backend xref-backend-functions))
    (should (memq #'my/test-later-tag-backend xref-backend-functions))))

(ert-deftest my/eglot-xref-respects-disabled-xref-support ()
  (with-temp-buffer
    (setq-local eglot--managed-mode t)
    (setq-local xref-backend-functions '(my/test-tag-backend t))
    (my/eglot-xref-keys-prioritize-backend)
    (should (equal xref-backend-functions '(my/test-tag-backend t)))))

(ert-run-tests-batch-and-exit)
