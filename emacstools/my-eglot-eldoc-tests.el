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
    (should (equal (plist-get metadata :echo) "variable enum port_state port_ini_state"))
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
          (should (equal (plist-get metadata :echo) "variable enum port_state port_ini_state")))))))

(ert-deftest my/eglot-eldoc-variable-type-summary-from-clangd-markdown ()
  (let ((doc "### variable `cmd`  \n\n---\nType: `uint16_t (aka unsigned short)`  \nVery long comment...\n\n---\n```cpp\n// In handle_usb_request\nuint16_t cmd\n```"))
    (should (equal (my/eglot-eldoc--summary doc) "variable uint16_t cmd"))))

(ert-deftest my/eglot-eldoc-function-summary-keeps-return-pointer-and-parameters ()
  (let ((doc "function `MYDEVICE`\n\n---\n→ `struct cdev_dings *`\nParameters: ...\nLong comment...\n---\n```cpp\nstatic struct cdev_dings *MYDEVICE(const struct usbibb_dev *hw_dev_control,\n                                   int grp_i, int dev_i)\n```"))
    (should (equal (my/eglot-eldoc--summary doc)
                   "function static struct cdev_dings *MYDEVICE(const struct usbibb_dev *hw_dev_control, int grp_i, int dev_i)"))))

(ert-deftest my/eglot-eldoc-macro-summary-shows-definition ()
  (should (equal (my/eglot-eldoc--summary
                  "macro `FPGA_MODULE_PORT`\n\n---\n```cpp\n#define FPGA_MODULE_PORT (1U << 5)\n```")
                 "macro FPGA_MODULE_PORT (1U << 5)")))

(ert-deftest my/eglot-eldoc-full-style-and-unknown-server-format ()
  (let ((my/eglot-eldoc-echo-style 'full) result metadata)
    (my/eglot-eldoc--hover
     (lambda (callback) (funcall callback "variable cmd\nType: uint16_t" :echo 12))
     (lambda (text &rest args) (setq result text metadata args)))
    (should (equal result "variable cmd\nType: uint16_t"))
    (should-not (plist-get metadata :echo)))
  (should-not (my/eglot-eldoc--summary "def python_function(arg):\nDocumentation")))

(ert-deftest my/eglot-eldoc-install-is-idempotent ()
  (my/eglot-eldoc-install)
  (my/eglot-eldoc-install)
  (should (= 1 (cl-count #'my/eglot-eldoc--apply eglot-managed-mode-hook)))
  (should (advice-member-p #'my/eglot-eldoc--hover 'eglot-hover-eldoc-function)))

(ert-deftest my/eglot-eldoc-summary-faces-and-no-hooks ()
  (let* ((called nil)
         (c-mode-hook (list (lambda () (setq called t))))
         (text (my/eglot-eldoc--fontify "variable const unsigned short *cmd" 'c-ts-mode)))
    (should (equal text "variable const unsigned short *cmd"))
    (should (eq (get-text-property 0 'face text) 'my/eglot-eldoc-kind))
    (should (get-text-property (string-match "const" text) 'face text))
    (should-not called)))

(ert-deftest my/eglot-eldoc-faces-can-be-disabled ()
  (let ((my/eglot-eldoc-syntax-highlighting nil)
        (my/eglot-eldoc-color-kind nil))
    (should-not (text-properties-at 0 (my/eglot-eldoc--fontify "variable int x" 'c-mode)))
    (should-not (text-properties-at 9 (my/eglot-eldoc--fontify "variable int x" 'c-mode)))))

(ert-deftest my/eglot-eldoc-async-captures-source-language ()
  (let (pending result)
    (with-temp-buffer
      (setq major-mode 'c++-ts-mode)
      (my/eglot-eldoc--hover
       (lambda (cb) (setq pending cb))
       (lambda (_doc &rest metadata) (setq result (plist-get metadata :echo)))))
    (with-temp-buffer
      (funcall pending "variable cmd\nType: `unsigned short`"))
    (should (equal result "variable unsigned short cmd"))
    (should (get-text-property (string-match "unsigned" result) 'face result))))

(ert-run-tests-batch-and-exit)
