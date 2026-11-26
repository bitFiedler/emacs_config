;;; my-eglot-modeline-tests.el --- Status indicator checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'eglot)
(load (expand-file-name "my-eglot-modeline.el"
                        (file-name-directory (or load-file-name buffer-file-name))) nil t)

(defmacro my/eglot-modeline-test-server (&rest body)
  (declare (indent 0))
  `(with-temp-buffer
     (let ((managed t) (running t) (shutdown nil) (rpc-error nil))
       (cl-letf (((symbol-function 'eglot-managed-p) (lambda () managed))
                 ((symbol-function 'eglot-current-server) (lambda () 'server))
                 ((symbol-function 'jsonrpc-running-p) (lambda (_) running))
                 ((symbol-function 'jsonrpc-last-error) (lambda (_) rpc-error))
                 ((symbol-function 'eglot--shutdown-requested) (lambda (_) shutdown)))
         ,@body))))

(ert-deftest my/eglot-modeline-connected-and-unused ()
  (my/eglot-modeline-test-server
    (should (equal (my/eglot-modeline--state) '(nil . "Eglot: connected")))
    (setq managed nil)
    (should-not (my/eglot-modeline--state))))

(ert-deftest my/eglot-modeline-errors-and-recovery ()
  (my/eglot-modeline-test-server
    (setq rpc-error "bad request")
    (should (car (my/eglot-modeline--state)))
    (setq rpc-error nil my/eglot-modeline--errors 2)
    (should (car (my/eglot-modeline--state)))
    (let ((my/eglot-modeline-diagnostic-errors nil))
      (should-not (car (my/eglot-modeline--state))))
    (setq my/eglot-modeline--errors 0)
    (should-not (car (my/eglot-modeline--state)))))

(ert-deftest my/eglot-modeline-starting-crash-and-intentional-shutdown ()
  (my/eglot-modeline-test-server
    (setq managed nil)
    (my/eglot-modeline--track 'server)
    (should (equal (my/eglot-modeline--state) '(nil . "Eglot: connecting")))
    (setq running nil)
    (my/eglot-modeline--managed)
    (should (car (my/eglot-modeline--state)))
    (setq shutdown t)
    (my/eglot-modeline--managed)
    (should-not (my/eglot-modeline--state))))

(ert-deftest my/eglot-modeline-sync-start-failure-and-retry ()
  (my/eglot-modeline-test-server
    (setq managed nil)
    (should-error (my/eglot-modeline--connect (lambda () (error "Missing clangd"))))
    (should (car (my/eglot-modeline--state)))
    (my/eglot-modeline--track 'server)
    (should-not my/eglot-modeline--failure)
    (should-not (car (my/eglot-modeline--state)))))

(ert-deftest my/eglot-modeline-icon-and-face ()
  (my/eglot-modeline-test-server
    (let (requested selected-face)
      (cl-letf (((symbol-function 'require) (lambda (&rest _) t))
                ((symbol-function 'nerd-icons-mdicon)
                 (lambda (name &rest args)
                   (setq requested name selected-face (plist-get args :face)) "R")))
        (should (equal (substring-no-properties (my/eglot-modeline-render)) " R "))
        (should (equal requested "nf-md-rocket_launch_outline"))
        (should (eq selected-face 'mode-line))
        (setq rpc-error "failure")
        (my/eglot-modeline-render)
        (should (eq selected-face 'my/eglot-modeline-error))
        (let ((my/eglot-modeline-enabled nil))
          (should-not (my/eglot-modeline-render)))))))

(ert-deftest my/eglot-modeline-warning-color-and-error-priority ()
  (my/eglot-modeline-test-server
    (setq my/eglot-modeline--warnings 1)
    (should (eq (car (my/eglot-modeline--state)) 'warning))
    (let (selected-face)
      (cl-letf (((symbol-function 'require) (lambda (&rest _) t))
                ((symbol-function 'nerd-icons-mdicon)
                 (lambda (_ &rest args)
                   (setq selected-face (plist-get args :face)) "R")))
        (my/eglot-modeline-render)
        (should (eq selected-face 'my/eglot-modeline-warning))
        (setq my/eglot-modeline--errors 1)
        (my/eglot-modeline-render)
        (should (eq selected-face 'my/eglot-modeline-error))
        (setq my/eglot-modeline--errors 0 my/eglot-modeline--warnings 0)
        (my/eglot-modeline-render)
        (should (eq selected-face 'mode-line))))))

(ert-deftest my/eglot-modeline-caches-only-errors-and-warnings ()
  (with-temp-buffer
    (let ((flymake-mode t))
      (cl-letf (((symbol-function 'flymake-diagnostics)
                 (lambda () '(:warning :error :note :warning)))
                ((symbol-function 'flymake-diagnostic-type) #'identity))
        (my/eglot-modeline--diagnostics)
        (should (= my/eglot-modeline--errors 1))
        (should (= my/eglot-modeline--warnings 2))))))

(ert-deftest my/eglot-modeline-real-flymake-report-updates-status ()
  (with-temp-buffer
    (insert "test\n")
    (let ((types '(:warning)))
      (setq-local flymake-diagnostic-functions
                  (list (lambda (report &rest _)
                          (funcall report
                                   (mapcar (lambda (type)
                                             (flymake-make-diagnostic
                                              (current-buffer) 1 2 type "Test diagnostic"))
                                           types)))))
      (flymake-mode 1)
      (flymake-start nil t)
      (should (= my/eglot-modeline--warnings 1))
      (should (= my/eglot-modeline--errors 0))
      (setq types '(:error :warning))
      (flymake-start nil t)
      (should (= my/eglot-modeline--warnings 1))
      (should (= my/eglot-modeline--errors 1))
      (setq types nil)
      (flymake-start nil t)
      (should (= my/eglot-modeline--warnings 0))
      (should (= my/eglot-modeline--errors 0))
      (flymake-mode -1))))

(ert-deftest my/eglot-modeline-install-idempotent-and-local-info-preserved ()
  (with-temp-buffer
    (setq-local mode-line-misc-info '("personal"))
    (my/eglot-modeline-install)
    (my/eglot-modeline-install)
    (should (equal mode-line-misc-info (list "personal" my/eglot-modeline--entry)))
    (should (= 1 (cl-count my/eglot-modeline--entry
                           (default-value 'mode-line-misc-info) :test #'equal)))))

(ert-run-tests-batch-and-exit)
