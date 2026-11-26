;;; my-eglot-modeline-tests.el --- Status indicator checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'eglot)
(load (expand-file-name "my-eglot-modeline.el"
                        (file-name-directory (or load-file-name buffer-file-name))) nil t)

(defmacro my/eglot-modeline-test-server (&rest body)
  (declare (indent 0))
  `(with-temp-buffer
     (setq my/eglot-modeline--server 'server)
     (let ((managed t) (running t) (shutdown nil) (rpc-error nil)
           (my/eglot-modeline--icons (make-hash-table :test #'eq)))
       (cl-letf (((symbol-function 'eglot-managed-p) (lambda () managed))
                 ((symbol-function 'eglot-current-server) (lambda () 'server))
                 ((symbol-function 'jsonrpc-running-p) (lambda (_) running))
                 ((symbol-function 'jsonrpc-last-error) (lambda (_) rpc-error))
                 ((symbol-function 'eglot--shutdown-requested) (lambda (_) shutdown)))
         ,@body))))

(ert-deftest my/eglot-modeline-connected-and-unused ()
  (my/eglot-modeline-test-server
    (should (equal (my/eglot-modeline--state) '(nil . "Eglot: connected")))
    (setq managed nil my/eglot-modeline--server nil)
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
        (should (equal (substring-no-properties (progn (my/eglot-modeline--refresh) (my/eglot-modeline-render))) " R "))
        (should (equal requested "nf-md-rocket_launch_outline"))
        (should (eq selected-face 'mode-line))
        (setq rpc-error "failure")
        (progn (my/eglot-modeline--refresh) (my/eglot-modeline-render))
        (should (eq selected-face 'my/eglot-modeline-error))
        (let ((my/eglot-modeline-enabled nil))
          (should-not (progn (my/eglot-modeline--refresh) (my/eglot-modeline-render))))))))

(ert-deftest my/eglot-modeline-warning-color-and-error-priority ()
  (my/eglot-modeline-test-server
    (setq my/eglot-modeline--warnings 1)
    (should (eq (car (my/eglot-modeline--state)) 'warning))
    (let (selected-face)
      (cl-letf (((symbol-function 'require) (lambda (&rest _) t))
                ((symbol-function 'nerd-icons-mdicon)
                 (lambda (_ &rest args)
                   (setq selected-face (plist-get args :face)) "R")))
        (progn (my/eglot-modeline--refresh) (my/eglot-modeline-render))
        (should (eq selected-face 'my/eglot-modeline-warning))
        (setq my/eglot-modeline--errors 1)
        (progn (my/eglot-modeline--refresh) (my/eglot-modeline-render))
        (should (eq selected-face 'my/eglot-modeline-error))
        (setq my/eglot-modeline--errors 0 my/eglot-modeline--warnings 0)
        (progn (my/eglot-modeline--refresh) (my/eglot-modeline-render))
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

(ert-deftest my/eglot-modeline-inactive-split-keeps-own-cached-icon ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *eglot indicator source*"))
          (other (generate-new-buffer " *eglot indicator other*"))
          (my/eglot-modeline--buffers (make-hash-table :test #'eq)))
      (unwind-protect
          (progn
            (delete-other-windows)
            (set-window-buffer (selected-window) source)
            (let ((right (split-window-right)))
              (set-window-buffer right other)
              (select-window right)
              (cl-letf (((symbol-function 'jsonrpc-running-p) (lambda (_) t))
                        ((symbol-function 'jsonrpc-last-error) (lambda (_) nil)))
                (with-current-buffer source
                  (setq-local eglot--managed-mode t)
                  (setq my/eglot-modeline--warnings 1)
                  (my/eglot-modeline--track 'source-server)
                  (should (stringp my/eglot-modeline--display)))
                (with-current-buffer other
                  (my/eglot-modeline--refresh)
                  (should-not (my/eglot-modeline-render))))
              ;; While another window is selected, redisplay must perform no
              ;; Eglot, JSONRPC or font calls at all, and keep the source icon.
              (cl-letf (((symbol-function 'eglot-current-server)
                         (lambda () (ert-fail "Redisplay must not discover a server")))
                        ((symbol-function 'eglot-managed-p)
                         (lambda () (ert-fail "Redisplay must not query Eglot")))
                        ((symbol-function 'jsonrpc-running-p)
                         (lambda (_) (ert-fail "Redisplay must not query JSONRPC")))
                        ((symbol-function 'nerd-icons-mdicon)
                         (lambda (&rest _) (ert-fail "Redisplay must not construct a glyph"))))
                (with-current-buffer source
                  (let ((icon (my/eglot-modeline-render)))
                    (should (stringp icon))
                    (should (string-match-p "warning" (get-text-property 1 'help-echo icon)))))))
            ;; Server updates also refresh an inactive buffer, without selecting it.
            (cl-letf (((symbol-function 'jsonrpc-running-p) (lambda (_) nil))
                      ((symbol-function 'eglot--shutdown-requested) (lambda (_) nil)))
              (my/eglot-modeline--refresh-server 'source-server)
              (with-current-buffer source
                (should (string-match-p "exited unexpectedly"
                                        (get-text-property 1 'help-echo (my/eglot-modeline-render)))))))
        (kill-buffer source) (kill-buffer other)))))

(ert-deftest my/eglot-modeline-click-uses-clicked-server-in-another-window ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *eglot clicked source*"))
          (other (generate-new-buffer " *eglot selected other*"))
          (stderr (generate-new-buffer " *eglot test stderr*")))
      (unwind-protect
          (progn
            (delete-other-windows)
            (let ((left (selected-window))
                  (right (split-window-right)) captured-server)
              (set-window-buffer left source)
              (set-window-buffer right other)
              (select-window right)
              (with-current-buffer source
                (setq-local eglot--managed-mode t)
                (setq my/eglot-modeline--server 'clicked-server
                      my/eglot-modeline--warnings 1))
              (cl-letf (((symbol-function 'jsonrpc-running-p) (lambda (_) t))
                        ((symbol-function 'jsonrpc-last-error) (lambda (_) nil))
                        ((symbol-function 'jsonrpc-stderr-buffer) (lambda (_) stderr))
                        ((symbol-function 'eglot-stderr-buffer)
                         (lambda (server)
                           (setq captured-server server)
                           ;; Use the real display machinery to check the action.
                           (display-buffer stderr))))
                (with-current-buffer source
                  (my/eglot-modeline--refresh)
                  (should (eq (lookup-key (get-text-property 1 'local-map
                                                            (my/eglot-modeline-render))
                                          [mode-line mouse-1])
                              #'my/eglot-modeline-show-stderr)))
                (let ((event (list 'mouse-1 (list left 'mode-line '(0 . 0) 0))))
                  (my/eglot-modeline-show-stderr event))
                (should (eq captured-server 'clicked-server))
                (should (eq (window-buffer left) source))
                (should (window-live-p (get-buffer-window stderr)))
                (should-not (eq (get-buffer-window stderr) left)))))
        (kill-buffer source) (kill-buffer other) (kill-buffer stderr)))))

(ert-deftest my/eglot-modeline-dead-server-log-and-missing-stderr ()
  (my/eglot-modeline-test-server
    (setq managed nil running nil)
    (let ((stderr (generate-new-buffer " *retained Eglot stderr*")) called)
      (unwind-protect
          (cl-letf (((symbol-function 'jsonrpc-stderr-buffer) (lambda (_) stderr))
                    ((symbol-function 'eglot-stderr-buffer)
                     (lambda (server) (setq called server))))
            (my/eglot-modeline-show-stderr)
            (should (eq called 'server))
            (kill-buffer stderr)
            (should-error (my/eglot-modeline-show-stderr) :type 'user-error))
        (when (buffer-live-p stderr) (kill-buffer stderr))))))

(ert-deftest my/eglot-modeline-install-idempotent-and-local-info-preserved ()
  (with-temp-buffer
    (setq-local mode-line-misc-info '("personal"))
    (my/eglot-modeline-install)
    (my/eglot-modeline-install)
    (should (equal mode-line-misc-info (list "personal" my/eglot-modeline--entry)))
    (should (= 1 (cl-count my/eglot-modeline--entry
                           (default-value 'mode-line-misc-info) :test #'equal)))))

(ert-run-tests-batch-and-exit)
