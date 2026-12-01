;;; my-shell-call-check-tests.el --- Static resolution and async tests -*- lexical-binding: t; -*-
(require 'ert)
(defconst shell-call-test-directory (file-name-directory load-file-name))
(load-file (expand-file-name "my-shell-call-check-worker.el" shell-call-test-directory))
(load-file (expand-file-name "my-shell-call-check.el" shell-call-test-directory))
(defmacro shell-call-test-project (&rest body)
  (declare (indent 0))
  `(let* ((root (make-temp-file "shell-call-test-" t))
          (config (expand-file-name ".shell-call-check.json" root))
          (path (expand-file-name "main.sh" root)))
     (unwind-protect
         (progn
           (with-temp-file config
             (insert "{\"version\":1,\"source_roots\":[\".\"],\"external_commands\":[\"touch\"]}"))
           (with-temp-file path (insert "#!/bin/bash\n"))
           ,@body)
       (delete-directory root t))))
(defun shell-call-test-analyze (path config text)
  (my/shell-call-check-worker-analyze (list :version 1 :path path :config config :text text)))
(defun shell-call-test-names (result)
  (delq nil (mapcar (lambda (d) (plist-get d :name)) (append (plist-get result :diagnostics) nil))))
(defun shell-call-test-wait (predicate)
  (let ((deadline (+ (float-time) 5)))
    (while (and (not (funcall predicate)) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (should (funcall predicate))))
(ert-deftest shell-call-literal-definitions-substitutions-and-no-execution ()
  (shell-call-test-project
    (make-directory (expand-file-name "bin" root))
    (let ((marker (expand-file-name "MUST-NOT-EXIST" root)))
      (with-temp-file (expand-file-name "bin/helpers.sh" root)
        (insert (format "touch %s\nhelper() { echo ok; }\n" marker)))
      (let ((result (shell-call-test-analyze path config
                     "source /bin/helpers.sh\nhelper\nx=$(get_missing)\nlocal_func\nlocal_func() { echo hi; }\n\"$dynamic\"\n")))
        (should (equal (shell-call-test-names result) '("get_missing")))
        (should (= (plist-get result :dynamic-calls) 1))
        (should (eq (plist-get result :complete) t))
        (should-not (file-exists-p marker))))))
(ert-deftest shell-call-missing-and-dynamic-sources-downgrade-uncertain-calls ()
  (shell-call-test-project
    (let ((items (append (plist-get (shell-call-test-analyze path config
                         "source /bin/absent.sh\nsource \"$dynamic\"\nunknown\n") :diagnostics) nil)))
      (should (= (length items) 3))
      (should (cl-every (lambda (item) (equal (plist-get item :severity) "note")) items)))))
(ert-deftest shell-call-source-cycles-and-symlink-escape ()
  (shell-call-test-project
    (with-temp-file (expand-file-name "a.sh" root) (insert "source b.sh\na() { :; }\n"))
    (with-temp-file (expand-file-name "b.sh" root) (insert "source a.sh\nb() { :; }\n"))
    (should-not (shell-call-test-names (shell-call-test-analyze path config "source a.sh\na\nb\n")))
    (let ((outside (make-temp-file "shell-outside-" nil ".sh" "outside() { :; }")))
      (unwind-protect
          (progn
            (make-symbolic-link outside (expand-file-name "escape.sh" root))
            (let ((result (shell-call-test-analyze path config "source escape.sh\noutside\n")))
              (should-not (eq (plist-get result :complete) t))
              (should (member "outside" (shell-call-test-names result)))))
        (delete-file outside)))))
(ert-deftest shell-call-inventory-overlay-commands-and-allowlist ()
  (shell-call-test-project
    (make-directory (expand-file-name "overlay/bin" root) t)
    (with-temp-file (expand-file-name "overlay/bin/tool" root) (insert "binary placeholder"))
    (with-temp-file (expand-file-name "commands" root) (insert "external\n"))
    (with-temp-file config
      (insert "{\"version\":1,\"source_roots\":[\".\"],\"command_roots\":[\"overlay\"],\"command_inventory\":\"commands\",\"external_commands\":[\"permitted\"]}"))
    (should (equal (shell-call-test-names (shell-call-test-analyze path config
                     "tool\n/bin/tool\nexternal\npermitted\nmissing\n")) '("missing")))))
(ert-deftest shell-call-errors-are-explicit-and-input-is-bounded ()
  (shell-call-test-project
    (should-error (shell-call-test-analyze path config (make-string (1+ (* 2 1024 1024)) ?x)))
    (with-temp-file config (insert "{invalid"))
    (should-error (shell-call-test-analyze path config "missing"))))
(ert-deftest shell-call-real-async-worker-publishes-flymake-diagnostic ()
  (shell-call-test-project
    (with-temp-buffer
      (rename-buffer "shell-call-async-test")
      (setq buffer-file-name path)
      (insert "#!/bin/bash\nget_missing\n")
      (setq-local flymake-diagnostic-functions nil)
      (unwind-protect
          (progn
            (my/shell-call-check-mode 1)
            (shell-call-test-wait (lambda () (flymake-diagnostics)))
            (should (string-match-p "get_missing" (flymake-diagnostic-text (car (flymake-diagnostics)))))
            (should (eq (flymake-diagnostic-type (car (flymake-diagnostics))) :warning)))
        (my/shell-call-check-mode -1)))))
(ert-deftest shell-call-stale-results-and-disable-cancel-worker ()
  (shell-call-test-project
    (with-temp-buffer
      (setq buffer-file-name path my/shell-call-check-mode t)
      (insert "missing\n")
      (let (reported)
        (my/shell-call-check-backend (lambda (&rest _) (setq reported t)))
        (let ((process my/shell-call-check--process))
          (insert "# edited\n")
          (shell-call-test-wait (lambda () (not (process-live-p process))))
          (accept-process-output nil 0.02)
          (should-not reported))
        (my/shell-call-check-backend (lambda (&rest _) (setq reported t)))
        (let ((process my/shell-call-check--process))
          (my/shell-call-check--cancel)
          (should-not (process-live-p process))
          (should-not reported))))))
(ert-deftest shell-call-narrowed-source-uses-full-buffer-positions ()
  (with-temp-buffer
    (insert "first\nsecond\n")
    (narrow-to-region 7 12)
    (let ((diagnostic (car (my/shell-call-check--diagnostics
                           (current-buffer) '((:start 1 :end 4 :severity "warning" :message "test"))))))
      (should (= (flymake-diagnostic-beg diagnostic) 1))
      (should (= (point-min) 7)))))
(ert-deftest shell-call-parser-error-and-unavailable-grammar-are-explicit ()
  (shell-call-test-project
    (let ((result (shell-call-test-analyze path config "if then\nmissing\n")))
      (should-not (eq (plist-get result :complete) t))
      (should (cl-some (lambda (item) (string-prefix-p "SHCALL003" (plist-get item :message)))
                       (append (plist-get result :diagnostics) nil))))
    (cl-letf (((symbol-function 'treesit-language-available-p) (lambda (&rest _) nil)))
      (should-error (shell-call-test-analyze path config "missing")))))
(ert-deftest shell-call-disabled-backend-clears-its-own-diagnostics ()
  (shell-call-test-project
    (with-temp-buffer
      (setq buffer-file-name path)
      (insert "missing\n")
      (setq-local flymake-diagnostic-functions nil)
      (my/shell-call-check-mode 1)
      (shell-call-test-wait (lambda () (flymake-diagnostics)))
      (my/shell-call-check-mode -1)
      (should-not (flymake-diagnostics)))))
(ert-deftest shell-call-attach-preserves-other-backends-and-is-idempotent ()
  (with-temp-buffer
    (setq-local my/shell-call-check-mode t
                flymake-diagnostic-functions '(ignore))
    (my/shell-call-check--attach)
    (my/shell-call-check--attach)
    (should (memq #'ignore flymake-diagnostic-functions))
    (should (= (cl-count #'my/shell-call-check-backend flymake-diagnostic-functions) 1))))

(ert-deftest shell-call-timeout-reports-unavailable-and-kills-worker ()
  (shell-call-test-project
    (with-temp-buffer
      (setq buffer-file-name path my/shell-call-check-mode t)
      (insert "missing\n")
      (let ((my/shell-call-check-timeout 0.01)
            (make-process-function (symbol-function 'make-process)) result)
        (cl-letf (((symbol-function 'make-process)
                   (lambda (&rest args)
                     (apply make-process-function
                            (plist-put args :command (list (executable-find "sleep") "2"))))))
          (my/shell-call-check-backend (lambda (items &rest _) (setq result items)))
          (let ((process my/shell-call-check--process))
            (shell-call-test-wait (lambda () result))
            (should-not (process-live-p process))
            (should (string-match-p "timed out" (flymake-diagnostic-text (car result))))))))))

(ert-deftest shell-call-unicode-offsets-are-character-positions ()
  (shell-call-test-project
    (let* ((text "# 日本語 🚀\nmissing\n")
           (item (aref (plist-get (shell-call-test-analyze path config text) :diagnostics) 0)))
      (should (= (plist-get item :start) (1+ (string-match "missing" text))))
      (should (= (- (plist-get item :end) (plist-get item :start)) (length "missing"))))))

(ert-run-tests-batch-and-exit)
