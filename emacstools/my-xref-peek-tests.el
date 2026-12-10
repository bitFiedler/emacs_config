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

(ert-deftest my/peek-tree-sitter-breadcrumbs-preserve-source-mode ()
  (require 'c-ts-mode)
  (skip-unless (treesit-language-available-p 'c))
  (load-file (expand-file-name "my-context-breadcrumb.el"
                              (file-name-directory (symbol-file 'my/xref-peek))))
  (save-window-excursion
    (let ((source (generate-new-buffer "peek-c-source")) (hook-ran nil))
      (unwind-protect
          (progn
            (switch-to-buffer source)
            (c-mode)
            (insert "int example(void) {\n  if (1) {\n    return 2;\n  }\n}\n")
            (setq my/xref-peek--origin (point-marker)
                  my/xref-peek--layout (current-window-configuration)
                  my/xref-peek--index 0
                  my/xref-peek--items
                  (list (xref-make "example" (xref-make-buffer-location source 36))))
            (let ((c-ts-mode-hook (list (lambda () (setq hook-ran t)))))
              (my/xref-peek--show))
            (should (eq major-mode 'c-ts-mode))
            (should (string-match-p "r references" (car tab-line-format)))
            (should (equal header-line-format (list my/context-breadcrumb--format)))
            (save-excursion
              (goto-char (point-min)) (search-forward "int")
              (should (get-text-property (1- (point)) 'face)))
            (save-excursion
              (goto-char (point-min)) (search-forward "return")
              (should (get-text-property (1- (point)) 'face)))
            (should my/context-breadcrumb-mode)
            (should (string-match-p "example" (substring-no-properties
                                                (my/context-breadcrumb-render))))
            (should-not hook-ran)
            (should (eq (buffer-local-value 'major-mode source) 'c-mode))
            (my/xref-peek-close)
            (should (buffer-live-p source)))
        (my/xref-peek-close)
        (kill-buffer source)))))

(ert-deftest my/peek-cpp-ts-source-gets-its-own-working-parser ()
  (require 'c-ts-mode)
  (skip-unless (treesit-language-available-p 'cpp))
  (save-window-excursion
    (let ((source (generate-new-buffer "peek-example.cpp")))
      (unwind-protect
          (progn
            (switch-to-buffer source)
            (c++-ts-mode)
            (insert "class Widget { public: int value() { return 1; } };\n")
            (font-lock-ensure)
            (setq my/xref-peek--origin (point-marker)
                  my/xref-peek--layout (current-window-configuration)
                  my/xref-peek--index 0
                  my/xref-peek--items
                  (list (xref-make "Widget" (xref-make-buffer-location source 1))))
            (my/xref-peek--show)
            (should (eq major-mode 'c++-ts-mode))
            (should display-line-numbers-mode)
            (should display-line-numbers)
            (load-file (expand-file-name "my-editing-line-numbers.el"
                                        (file-name-directory (symbol-file 'my/xref-peek))))
            (my/editing-line-numbers-refresh)
            (should display-line-numbers-mode)
            (should display-line-numbers)
            (should (treesit-parser-list))
            (should (eq (treesit-parser-buffer treesit-primary-parser) (current-buffer)))
            ;; Clear inherited shared faces, then require fresh fontification.
            (with-silent-modifications
              (remove-text-properties (point-min) (point-max) '(face nil fontified nil)))
            (font-lock-flush) (font-lock-ensure)
            (should (get-text-property 1 'face))
            (search-forward "return")
            (should (get-text-property (1- (point)) 'face))
            (my/xref-peek-close)
            (should (eq major-mode 'c++-ts-mode))
            (should (eq (treesit-parser-buffer treesit-primary-parser) source)))
        (my/xref-peek-close) (kill-buffer source)))))

(ert-run-tests-batch-and-exit)
