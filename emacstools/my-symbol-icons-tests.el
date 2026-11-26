;;; my-symbol-icons-tests.el --- Shared icon checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'package)
(package-initialize)
(load (expand-file-name "my-symbol-icons.el"
                        (file-name-directory (or load-file-name buffer-file-name))) nil t)

(ert-deftest my/symbol-icons-all-vscode-kinds-exist-in-installed-font ()
  (require 'nerd-icons)
  (dolist (kind '(method function constructor variable field typeParameter constant
                 class interface struct event operator module property enum enumMember
                 reference keyword file folder color unit snippet text))
    (should (stringp (my/symbol-icon-name kind)))
    (let ((icon (my/symbol-icon kind)))
      (should (stringp icon))
      (should (= 1 (length icon))))))

(ert-deftest my/symbol-icons-aliases-and-special-kinds ()
  (should (equal (my/symbol-icon-name 'typeParameter) (my/symbol-icon-name 'parameter)))
  (should (equal (my/symbol-icon-name 'enumMember) (my/symbol-icon-name 'enum-member)))
  (should (equal (my/symbol-icon-name 'namespace) (my/symbol-icon-name 'module)))
  (should (equal (my/symbol-icon-name 'reference) "nf-cod-go_to_file"))
  (should (equal (my/symbol-icon-name 'text) "nf-cod-symbol_key"))
  (should-not (my/symbol-icon-name 'unknown)))

(ert-deftest my/symbol-icons-retain-caller-colors-and-scale ()
  (require 'nerd-icons)
  (let (received)
    (cl-letf (((symbol-function 'nerd-icons-codicon)
               (lambda (_ &rest args) (setq received args) "X")))
      (my/symbol-icon 'variable :face 'font-lock-variable-name-face :height 0.9)
      (should (eq (plist-get received :face) 'font-lock-variable-name-face))
      (should (> (plist-get received :height) 0.9))
      (should (< (plist-get received :v-adjust) 0))
      (my/symbol-icon 'function :height 1.0)
      (should (= (plist-get received :height) 1.0))
      (should-not (plist-get received :face)))))

(ert-deftest my/symbol-icons-customization-is-shared-immediately ()
  (let ((my/symbol-icon-mapping '((variable . "nf-cod-symbol_field"))))
    (should (equal (my/symbol-icon-name "variable") "nf-cod-symbol_field"))))

(ert-run-tests-batch-and-exit)
