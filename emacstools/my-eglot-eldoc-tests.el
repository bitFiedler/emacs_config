;;; my-eglot-eldoc-tests.el --- Multiline documentation checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'eglot)
(load (expand-file-name "my-eglot-eldoc.el"
                        (file-name-directory (or load-file-name buffer-file-name))) nil t)

(ert-deftest my/eglot-eldoc-full-hover-preserves-document-and-metadata ()
  (let ((doc (propertize "variable port_ini_state\n\nType: enum port_state\nDefinition..."
                         'face 'font-lock-type-face)) result metadata)
    (should
     (eq t (my/eglot-eldoc--hover
            (lambda (callback &rest _) (funcall callback doc :echo 23 :thing 'port_ini_state) t)
            (lambda (text &rest args) (setq result text metadata args)))))
    (should (eq result doc))
    (should (equal (get-text-property 0 'face result) 'font-lock-type-face))
    (should-not (plist-get metadata :echo))
    (should (eq (plist-get metadata :thing) 'port_ini_state))))

(ert-deftest my/eglot-eldoc-disabled-keeps-native-short-echo ()
  (let ((my/eglot-eldoc-multiline nil) metadata)
    (my/eglot-eldoc--hover
     (lambda (callback) (funcall callback "variable x\nType: int" :echo 10))
     (lambda (_ &rest args) (setq metadata args)))
    (should (= (plist-get metadata :echo) 10))))

(ert-deftest my/eglot-eldoc-asynchronous-callback-remains-usable ()
  (let (later result)
    (my/eglot-eldoc--hover (lambda (callback) (setq later callback) t)
                          (lambda (doc &rest _) (setq result doc)))
    (should-not result)
    (funcall later "int value\nFull documentation" :echo 9)
    (should (equal result "int value\nFull documentation"))))

(ert-deftest my/eglot-eldoc-buffer-local-lines-and-restore ()
  (with-temp-buffer
    (let ((original eldoc-echo-area-use-multiline-p)
          (my/eglot-eldoc-max-lines 3) (managed t))
      (cl-letf (((symbol-function 'eglot-managed-p) (lambda () managed)))
        (my/eglot-eldoc--apply)
        (should (= eldoc-echo-area-use-multiline-p 3))
        (setq my/eglot-eldoc-max-lines 5)
        (my/eglot-eldoc--apply)
        (should (= eldoc-echo-area-use-multiline-p 5))
        (setq managed nil)
        (my/eglot-eldoc--apply)
        (should (equal eldoc-echo-area-use-multiline-p original))
        (should-not (local-variable-p 'eldoc-echo-area-use-multiline-p))))))

(ert-deftest my/eglot-eldoc-preserves-local-option-and-later-user-edit ()
  (with-temp-buffer
    (setq-local eldoc-echo-area-use-multiline-p 2)
    (let ((managed t))
      (cl-letf (((symbol-function 'eglot-managed-p) (lambda () managed)))
        (my/eglot-eldoc--apply)
        (setq managed nil)
        (my/eglot-eldoc--apply)
        (should (= eldoc-echo-area-use-multiline-p 2))
        (should (local-variable-p 'eldoc-echo-area-use-multiline-p))
        (setq managed t)
        (my/eglot-eldoc--apply)
        (setq-local eldoc-echo-area-use-multiline-p 7)
        (setq managed nil)
        (my/eglot-eldoc--apply)
        (should (= eldoc-echo-area-use-multiline-p 7))))))

(ert-deftest my/eglot-eldoc-real-provider-delivers-full-echo ()
  (save-window-excursion
    (with-temp-buffer
      (set-window-buffer (selected-window) (current-buffer))
      (let ((doc "variable port_ini_state\n\nType: enum port_state") later result metadata)
        (cl-letf (((symbol-function 'eglot-server-capable) (lambda (&rest _) t))
                  ((symbol-function 'eglot--current-server-or-lose) (lambda () 'server))
                  ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () nil))
                  ((symbol-function 'eglot--hover-info) (lambda (&rest _) doc))
                  ((symbol-function 'eglot--async-request)
                   (lambda (_server _method _params &rest args)
                     (setq later (plist-get args :success-fn)))))
          (should (eglot-hover-eldoc-function
                   (lambda (text &rest args) (setq result text metadata args))))
          (should-not result)
          (funcall later '(:contents "hover"))
          (should (equal result doc))
          (should-not (plist-get metadata :echo)))))))

(ert-deftest my/eglot-eldoc-install-is-idempotent ()
  (my/eglot-eldoc-install)
  (my/eglot-eldoc-install)
  (should (= 1 (cl-count #'my/eglot-eldoc--apply eglot-managed-mode-hook)))
  (should (advice-member-p #'my/eglot-eldoc--hover 'eglot-hover-eldoc-function)))

(ert-run-tests-batch-and-exit)
