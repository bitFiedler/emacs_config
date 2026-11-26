;;; my-flycheck-appearance-tests.el --- Diagnostic presentation tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'package)
(package-initialize)
(require 'flycheck)
(load-file (expand-file-name "my-flycheck-appearance.el"
                             (file-name-directory (or load-file-name buffer-file-name))))

(ert-deftest my/flycheck-programming-only ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (should flycheck-mode)
    (should (eq flycheck-indication-mode 'left-margin)))
  (with-temp-buffer
    (text-mode)
    (my/flycheck-enable-in-programming-buffer)
    (should-not flycheck-mode)))

(ert-deftest my/flycheck-excludes-scratch ()
  (with-temp-buffer
    (cl-letf (((symbol-function 'buffer-name) (lambda (&optional _) "*scratch*")))
      (lisp-interaction-mode)
      (should-not flycheck-mode)
      (flycheck-mode 1)
      (should flycheck-mode)
      (my/flycheck-enable-in-programming-buffer)
      (should-not flycheck-mode))))

(ert-deftest my/flycheck-preserves-existing-margin ()
  (with-temp-buffer
    (setq-local left-margin-width 5)
    (let ((flycheck-mode t))
      (my/flycheck--margins)
      (my/flycheck--margins)
      (should (= left-margin-width 5)))
    (let ((flycheck-mode nil)) (my/flycheck--margins))
    (should (= left-margin-width 5))))

(ert-deftest my/flycheck-restores-small-margin ()
  (with-temp-buffer
    (setq-local left-margin-width 1)
    (let ((flycheck-mode t)) (my/flycheck--margins))
    (should (= left-margin-width 2))
    (let ((flycheck-mode nil)) (my/flycheck--margins))
    (should (= left-margin-width 1))))

(ert-deftest my/flycheck-icons-and-strong-underlines ()
  (dolist (level '(error warning info))
    (should (stringp (flycheck-error-level-margin-spec level)))
    (should (> (aref (flycheck-error-level-margin-spec level) 0) #xe000))
    (should (eq (plist-get (face-attribute (intern (format "flycheck-%s" level))
                                          :underline) :style) 'line))))

(ert-deftest my/flycheck-graphical-fringe-preserves-layout ()
  (with-temp-buffer
    (setq-local left-margin-width 1)
    (let ((flycheck-mode t) (my/flycheck-graphical-marker-style 'bitmap))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
        (my/flycheck--margins)
        (should (eq flycheck-indication-mode 'left-fringe))
        (should (= left-margin-width 1))
        (should-not my/flycheck--saved-margin)))))

(ert-deftest my/flycheck-reload-removes-old-graphical-margin ()
  (with-temp-buffer
    (setq-local left-margin-width 1)
    (let ((flycheck-mode t) (my/flycheck-graphical-marker-style 'bitmap))
      (my/flycheck--margins)
      (should (= left-margin-width 2))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
        (my/flycheck--margins)
        (should (= left-margin-width 1))
        (should (eq flycheck-indication-mode 'left-fringe))))))

(ert-deftest my/flycheck-small-graphical-font-markers ()
  (with-temp-buffer
    (let ((flycheck-mode t) (my/flycheck-graphical-marker-style 'font))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
        (my/flycheck--margins)
        (should (eq flycheck-indication-mode 'left-margin))
        (should (= left-margin-width 2))
        (let* ((icon (my/flycheck--icon 'error))
               (face (get-text-property 0 'face icon)))
          (should (= (plist-get face :height) 0.8)))))))

(ert-deftest my/flycheck-fringe-bitmaps-per-severity ()
  (dolist (level '(error warning info))
    (should (eq (flycheck-error-level-fringe-bitmap level)
                (intern (format "my-flycheck-%s" level))))
    (should (eq (flycheck-error-level-fringe-bitmap level t)
                (intern (format "my-flycheck-%s-wide" level))))))

(ert-deftest my/flycheck-shellcheck-diagnostics ()
  (skip-unless (executable-find "shellcheck"))
  (with-temp-buffer
    (insert "#!/bin/bash\necho $example\n")
    (sh-mode)
    (should flycheck-mode)
    (flycheck-select-checker 'sh-shellcheck)
    (flycheck-buffer)
    (let ((deadline (+ (float-time) 5)))
      (while (and (flycheck-running-p) (< (float-time) deadline))
        (accept-process-output nil 0.05)))
    (should (cl-some (lambda (err) (equal (flycheck-error-id err) "SC2086"))
                     flycheck-current-errors))
    (let ((overlay (cl-find-if (lambda (ov) (overlay-get ov 'flycheck-error))
                               (overlays-in (point-min) (point-max)))))
      (should overlay)
      (should (eq (cadar (get-text-property 0 'display (overlay-get overlay 'before-string)))
                  'left-margin)))
    (flycheck-mode -1)))

(ert-run-tests-batch-and-exit)
