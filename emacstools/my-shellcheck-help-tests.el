;;; my-shellcheck-help-tests.el --- Offline diagnostic help tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'package)
(package-initialize)
(require 'flycheck)
(require 'flymake)
(load-file (expand-file-name "my-shellcheck-help.el"
                             (file-name-directory (or load-file-name buffer-file-name))))

(defmacro my/shellcheck-test-with-doc (&rest body)
  `(let* ((dir (make-temp-file "shellcheck-doc-test-" t))
          (my/shellcheck-doc-directory dir))
     (unwind-protect
         (progn
           (with-temp-file (expand-file-name "SC1090.md" dir)
             (insert "## Dynamic source path\n\n### Correct code\n```sh\n# shellcheck source=helpers.sh\nsource \"$helper\"\n```\n"))
           ,@body)
       (delete-directory dir t))))

(ert-deftest my/shellcheck-offline-examples-and-path-validation ()
  (my/shellcheck-test-with-doc
   (cl-letf (((symbol-function 'browse-url) (lambda (&rest _) (ert-fail "Network browser called")))
             ((symbol-function 'make-process) (lambda (&rest _) (ert-fail "Unexpected subprocess")))
             ((symbol-function 'url-retrieve) (lambda (&rest _) (ert-fail "Network request made"))))
     (let ((text (my/shellcheck--preview "SC1090")))
       (should (string-match-p "source=helpers.sh" text))
       (should-not (string-match-p "```" text)))
     (should-not (my/shellcheck--file "../../outside"))
     (should (string-match-p "local documentation missing" (my/shellcheck--preview "SC2999"))))))

(ert-deftest my/shellcheck-flycheck-hover-and-explainer ()
  (my/shellcheck-test-with-doc
   (let* ((err (flycheck-error-new-at 1 1 'warning "Dynamic source" :id "SC1090" :checker 'sh-shellcheck))
          (explainer (flycheck-checker-get 'sh-shellcheck 'error-explainer)))
     (should (string-match-p "source=helpers.sh" (my/shellcheck--flycheck-tooltip (list err))))
     (with-temp-buffer
       (funcall (funcall explainer err))
       (should (string-match-p "source=helpers.sh" (buffer-string)))
       (should (button-at (save-excursion (goto-char (point-min))
                                         (search-forward "Open local") (point))))))))

(ert-deftest my/shellcheck-eglot-flymake-hover ()
  (my/shellcheck-test-with-doc
   (with-temp-buffer
     (insert "source test\n")
     (let ((diag (flymake-make-diagnostic (current-buffer) 1 7 :warning
                                         '("shellcheck" "SC1090" "Dynamic source path")
                                         '((eglot-lsp-diag . (:code "SC1090" :source "shellcheck"))))))
       (should (equal (my/shellcheck--flymake-code diag) "SC1090"))
       (should (string-match-p "source=helpers.sh" (flymake--format-diagnostic diag :help-echo nil)))
       (should-not (string-match-p "source=helpers.sh" (flymake--format-diagnostic diag :eldoc nil)))))))

(ert-deftest my/shellcheck-full-help-and-key ()
  (my/shellcheck-test-with-doc
   (my/shellcheck-explain "SC1090")
   (with-current-buffer "*ShellCheck explanation*"
     (should buffer-read-only)
     (should (derived-mode-p 'help-mode))
     (should (string-match-p "source=helpers.sh" (buffer-string))))
   (should (eq (lookup-key flycheck-command-map (kbd "h")) #'my/shellcheck-explain))))

(ert-deftest my/shellcheck-idle-popup-and-disable ()
  (require 'posframe)
  (my/shellcheck-test-with-doc
   (with-temp-buffer
     (sh-mode)
     (insert "source test\n")
     (goto-char 1)
     (let ((flycheck-mode t)
           (err (flycheck-error-new-at 1 1 'warning "Dynamic source" :id "SC1090" :checker 'sh-shellcheck))
           shown)
       (flycheck-add-overlay err)
       (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                 ((symbol-function 'posframe-workable-p) (lambda (&rest _) t))
                 ((symbol-function 'posframe-show) (lambda (_buffer &rest args) (setq shown args))))
         (my/shellcheck--idle)
         (should (string-match-p "source=helpers.sh" (plist-get shown :string)))
         (setq shown nil)
         (let ((my/shellcheck-popup-enabled nil)) (my/shellcheck--idle))
         (should-not shown))))))

(ert-deftest my/shellcheck-popup-flips-and-clamps-to-frame ()
  (require 'posframe)
  (let ((xy '(10 . 10))
        (info '(:posframe-width 30 :posframe-height 20
                 :parent-frame-width 100 :parent-frame-height 100
                 :parent-window ignored :position 1
                 :x-pixel-offset 0 :y-pixel-offset 0
                 :header-line-height 0 :tab-line-height 0 :font-height 10)))
    (cl-letf (((symbol-function 'window-inside-pixel-edges) (lambda (&rest _) '(0 0 100 100)))
              ((symbol-function 'window-pixel-edges) (lambda (&rest _) '(0 0 100 100)))
              ((symbol-function 'posn-at-point) (lambda (&rest _) (list nil nil xy nil nil nil nil nil nil nil)))
              ((symbol-function 'posn-x-y) (lambda (&rest _) xy))
              ((symbol-function 'posn-object-x-y) (lambda (&rest _) nil)))
      (should (equal (my/shellcheck--popup-position info) '(10 . 20)))
      (setq xy '(10 . 80))
      (should (equal (my/shellcheck--popup-position info) '(10 . 60)))
      (setq xy '(95 . 80))
      (should (equal (my/shellcheck--popup-position info) '(62 . 60)))
      (setq xy '(0 . 0))
      (should (equal (my/shellcheck--popup-position info) '(8 . 10))))))

(ert-deftest my/shellcheck-popup-size-fits-small-frame ()
  (cl-letf (((symbol-function 'posn-at-point) (lambda (&rest _) 'ignored))
            ((symbol-function 'posn-x-y) (lambda (&rest _) '(10 . 80)))
            ((symbol-function 'window-inside-pixel-edges) (lambda (&rest _) '(0 0 200 200)))
            ((symbol-function 'frame-pixel-width) (lambda (&rest _) 200))
            ((symbol-function 'frame-pixel-height) (lambda (&rest _) 200))
            ((symbol-function 'frame-char-width) (lambda (&rest _) 8))
            ((symbol-function 'frame-char-height) (lambda (&rest _) 10)))
    (let ((limits (my/shellcheck--popup-limits)))
      (should (= (plist-get limits :max-width) 21))
      (should (= (plist-get limits :min-width) 21))
      (should (= (plist-get limits :max-height) 8)))))

(ert-deftest my/shellcheck-mouse-hover-uses-bounded-renderer-without-moving-point ()
  (require 'posframe)
  (save-window-excursion
    (dolist (id '("SC1090" "other-checker-code"))
      (with-temp-buffer
        (insert "0123456789example\n")
        (set-window-buffer (selected-window) (current-buffer))
        (goto-char 1)
        (let* ((flycheck-mode t)
               (my/shellcheck--popup-origin nil)
               (tooltip-help-message "Warning and examples")
               (event (list 'mouse-movement (list (selected-window) 10 '(20 . 80) 0)))
               (err (flycheck-error-new-at 1 10 'warning "Example" :id id :checker 'sh-shellcheck))
               shown)
          (flycheck-add-overlay err)
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                    ((symbol-function 'posframe-workable-p) (lambda (&rest _) t))
                    ((symbol-function 'posframe-show) (lambda (_buffer &rest args) (setq shown args))))
            (should (my/shellcheck--mouse-hover event))
            (should (= (plist-get shown :position) 10))
            (should (eq (plist-get shown :poshandler) #'my/shellcheck--popup-position))
            (should (equal (plist-get shown :string) tooltip-help-message))
            (should (eq my/shellcheck--popup-origin 'mouse))
            (should (= (point) 1))))))))

(ert-deftest my/shellcheck-mouse-leaves-unrelated-help-alone ()
  (save-window-excursion
    (with-temp-buffer
      (insert "ordinary text")
      (set-window-buffer (selected-window) (current-buffer))
      (let ((tooltip-help-message "Unrelated hover help")
            (event (list 'mouse-movement (list (selected-window) 2 '(20 . 20) 0))))
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
          (should-not (my/shellcheck--mouse-hover event)))))))

(ert-deftest my/shellcheck-mouse-popup-hides-with-tooltip ()
  (require 'tooltip)
  (let ((my/shellcheck--popup-origin 'mouse) hidden)
    (cl-letf (((symbol-function 'posframe-hide) (lambda (&rest _) (setq hidden t))))
      (tooltip-hide)
      (should hidden)
      (should-not my/shellcheck--popup-origin))))

(ert-deftest my/shellcheck-mouse-hover-without-event-uses-live-pixels ()
  (require 'posframe)
  (save-window-excursion
    (with-temp-buffer
      (insert "0123456789example\n")
      (set-window-buffer (selected-window) (current-buffer))
      (goto-char 1)
      (let* ((flycheck-mode t)
             (my/shellcheck--popup-origin nil)
             (tooltip-help-message "Warning under the mouse")
             (frame (selected-frame))
             (position (list (selected-window) 10 '(30 . 500) 0))
             (err (flycheck-error-new-at 1 10 'warning "Example" :id "SC1090" :checker 'sh-shellcheck))
             shown sampled)
        (flycheck-add-overlay err)
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                  ((symbol-function 'mouse-pixel-position) (lambda () (cons frame '(30 . 500))))
                  ((symbol-function 'posn-at-x-y)
                   (lambda (x y parent whole)
                     (setq sampled (list x y parent whole)) position))
                  ((symbol-function 'posframe-workable-p) (lambda (&rest _) t))
                  ((symbol-function 'posframe-show) (lambda (_buffer &rest args) (setq shown args))))
          ;; This is the normal tooltip callback; no synthetic motion event.
          (should (my/shellcheck--mouse-hover nil))
          (should (equal sampled (list 30 500 frame t)))
          (should (= (plist-get shown :position) 10))
          (should (= (point) 1))
          ;; A stale event at editing point must not override the live mouse.
          (should (my/shellcheck--mouse-hover
                   (list 'mouse-movement (list (selected-window) 1 '(0 . 0) 0))))
          (should (= (plist-get shown :position) 10))
          (should (= (point) 1)))))))

(ert-deftest my/shellcheck-generic-flymake-mouse-hover-is-bounded ()
  (save-window-excursion
    (with-temp-buffer
      (insert "0123456789example\n")
      (set-window-buffer (selected-window) (current-buffer))
      (goto-char 1)
      (let* ((flymake-mode t)
             (tooltip-help-message "clangd: incompatible types")
             (position (list (selected-window) 10 '(30 . 500) 0))
             (diag (flymake-make-diagnostic (current-buffer) 10 17 :error "Incompatible types"))
             shown)
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                  ((symbol-function 'mouse-pixel-position) (lambda () (cons (selected-frame) '(30 . 500))))
                  ((symbol-function 'posn-at-x-y) (lambda (&rest _) position))
                  ((symbol-function 'flymake-diagnostics) (lambda (&rest _) (list diag)))
                  ((symbol-function 'my/shellcheck--show-popup)
                   (lambda (_code text origin) (setq shown (list text origin (point))))))
          (should (my/shellcheck--mouse-hover nil))
          (should (equal shown (list tooltip-help-message 'mouse 10)))
          (should (= (point) 1)))))))

(ert-deftest my/shellcheck-eglot-hover-without-diagnostic-is-bounded ()
  (save-window-excursion
    (with-temp-buffer
      (emacs-lisp-mode)
      (insert "0123456789example\n")
      (set-window-buffer (selected-window) (current-buffer))
      (goto-char 1)
      (setq-local eglot--managed-mode t)
      (let* ((tooltip-help-message "Language server documentation")
             (position (list (selected-window) 10 '(30 . 500) 0))
             shown)
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                  ((symbol-function 'mouse-pixel-position) (lambda () (cons (selected-frame) '(30 . 500))))
                  ((symbol-function 'posn-at-x-y) (lambda (&rest _) position))
                  ((symbol-function 'my/shellcheck--show-popup)
                   (lambda (_code text origin) (setq shown (list text origin (point))))))
          (should (my/shellcheck--mouse-hover nil))
          (should (equal shown (list tooltip-help-message 'mouse 10)))
          (should (= (point) 1)))))))

(ert-run-tests-batch-and-exit)
