;;; my-flycheck-startup-tests.el --- Lazy startup regression -*- lexical-binding: t; -*-
(require 'ert)
(require 'package)
(package-initialize)
(defconst my/flycheck-startup-test-directory
  (file-name-directory (or load-file-name buffer-file-name)))

(ert-deftest my/flycheck-startup-without-preloaded-checker-opens-files ()
  ;; Run this suite in its own -Q process: eagerly requiring Flycheck hides
  ;; generalized-variable expansion failures in deferred load bodies.
  (should-not (featurep 'flycheck))
  (load-file (expand-file-name "my-editing-line-numbers.el" my/flycheck-startup-test-directory))
  (load-file (expand-file-name "my-flycheck-appearance.el" my/flycheck-startup-test-directory))
  (let ((file (make-temp-file "emacs-startup-file-" nil ".sh" "#!/bin/bash\necho startup\n")))
    (unwind-protect
        (with-current-buffer (find-file-noselect file)
          (should (featurep 'flycheck))
          (should flycheck-mode)
          (should display-line-numbers-mode)
          (should display-line-numbers)
          (let* ((err (flycheck-error-new-at 1 1 'warning "Dynamic source" :id "SC1090" :checker 'sh-shellcheck))
                 (explainer (flycheck-checker-get 'sh-shellcheck 'error-explainer)))
            (should (functionp (funcall explainer err)))))
      (when-let* ((buffer (get-file-buffer file))) (kill-buffer buffer))
      (delete-file file))))

(ert-run-tests-batch-and-exit)
