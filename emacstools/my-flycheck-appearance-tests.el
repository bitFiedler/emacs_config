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
        (should (= left-margin-width (my/flycheck--minimum-margin)))
        (let* ((icon (my/flycheck--icon 'error))
               (face (get-text-property 1 'face icon)))
          (should (equal (get-text-property 0 'display icon) '(space :width (4))))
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

(ert-deftest my/flycheck-split-window-gutters-stay-wide ()
  (save-window-excursion
    (delete-other-windows)
    (let ((left (generate-new-buffer " flycheck-left-test"))
          (right (generate-new-buffer " flycheck-right-test")))
      (unwind-protect
          (let* ((first (selected-window))
                 (second (split-window-right)))
            (set-window-buffer first left)
            (set-window-buffer second right)
            (dolist (buffer (list left right))
              (with-current-buffer buffer
                (setq-local flycheck-mode t flycheck-indication-mode 'left-margin
                            left-margin-width 2)))
            ;; Reproduce a window-local gutter narrower than its buffer default.
            (set-window-margins first 5 1)
            (set-window-margins second 1 3)
            (my/flycheck--sync-window-margins)
            (should (equal (window-margins first) '(5 . 1)))
            (should (equal (window-margins second) '(2 . 3)))
            ;; Geometry hooks must not continually change already-correct windows.
            (cl-letf (((symbol-function 'set-window-margins)
                       (lambda (&rest _) (ert-fail "Unnecessary margin update"))))
              (my/flycheck--sync-window-margins))
            (with-current-buffer right (setq-local flycheck-mode nil))
            (set-window-margins second 1 3)
            (my/flycheck--sync-window-margins)
            (should (equal (window-margins second) '(1 . 3))))
        (kill-buffer left)
        (kill-buffer right)))))

(ert-deftest my/flymake-font-diagnostics-replace-fringe-on-reload ()
  (require 'flymake)
  (with-temp-buffer
    (insert "example\n")
    (setq-local flymake-diagnostic-functions
                (list (lambda (report &rest _)
                        (funcall report
                                 (list (flymake-make-diagnostic
                                        (current-buffer) 1 4 :error "example error"))))))
    (flymake-mode 1)
    (flymake-start)
    (my/diagnostic-font-markers-flymake)
    (should (eq flymake-indicator-type 'margins))
    (should-not flymake-autoresize-margins)
    (let* ((diagnostic (car (flymake-diagnostics)))
           (display (flymake--bs-display (flymake-diagnostic-type diagnostic) 'margins)))
      (should (equal (car display) '(margin left-margin)))
      (should (> (aref (cadr display) 0) #xe000))
      (should (facep 'my/diagnostic-font-error)))
    (flymake-mode -1)))

(ert-run-tests-batch-and-exit)
