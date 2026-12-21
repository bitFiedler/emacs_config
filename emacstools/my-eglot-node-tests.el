;;; my-eglot-node-tests.el --- Isolated npm tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'my-eglot-node)

(ert-deftest my/eglot-node-first-use ()
  (let* ((user-emacs-directory (make-temp-file "node-test" t))
         (exec-path (list user-emacs-directory))
         (my/eglot-node-jobs (make-hash-table :test #'equal))
         (node (expand-file-name "node" user-emacs-directory))
         (npm (expand-file-name "npm" user-emacs-directory))
         (resumed nil))
    (unwind-protect
        (with-temp-buffer
          (setq buffer-file-name "/tmp/example.py")
          (cl-letf (((symbol-function 'file-expand-wildcards) #'ignore)
                    ((symbol-function 'eglot-ensure) (lambda () (setq resumed t))))
            (should (string-match-p "Node.js" (error-message-string
                                               (should-error (my/eglot-pyright-contact nil)))))
            (make-symbolic-link "/bin/true" node)
            (should (string-match-p "Install npm" (error-message-string
                                                   (should-error (my/eglot-bash-contact nil)))))
            (with-temp-file npm
              (insert "#!/bin/sh\nset -e\ntest \"$3\" = \"$PWD/\"\n"
                      "for package do :; done\ntest \"$package\" = pyright\n"
                      "mkdir -p node_modules/.bin\nln -s /bin/true node_modules/.bin/pyright-langserver\n"))
            (set-file-modes npm #o700)
            (should-error (my/eglot-pyright-contact nil) :type 'user-error)
            (let ((proc (gethash "pyright" my/eglot-node-jobs)))
              (should proc)
              (should-error (my/eglot-pyright-contact nil) :type 'user-error)
              (should (eq proc (gethash "pyright" my/eglot-node-jobs)))
              (while (accept-process-output proc 2)))
            (should resumed)
            (should (equal "--stdio" (car (last (my/eglot-pyright-contact nil)))))
            (make-symbolic-link "/bin/true" (expand-file-name "bash-language-server" user-emacs-directory))
            (should (equal "start" (car (last (my/eglot-bash-contact nil)))))
            (should (zerop (hash-table-count my/eglot-node-jobs)))))
      (delete-directory user-emacs-directory t))))
