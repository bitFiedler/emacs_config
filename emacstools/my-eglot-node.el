;;; my-eglot-node.el --- Install missing Eglot servers on demand -*- lexical-binding: t; -*-

(require 'eglot)

(defvar my/eglot-node-jobs (make-hash-table :test #'equal)
  "Active npm processes keyed by package name.")

(defun my/eglot-node-finish (proc _event)
  "Resume Eglot in waiting buffers after PROC finishes successfully."
  (when (memq (process-status proc) '(exit signal))
    (let ((package (process-get proc 'package)))
      (remhash package my/eglot-node-jobs)
      (cancel-timer (process-get proc 'timeout))
      (if (and (eq (process-status proc) 'exit)
               (zerop (process-exit-status proc))
               (file-executable-p (process-get proc 'binary)))
          (progn
            (message "Installed %s for Eglot" package)
            (dolist (entry (process-get proc 'waiting))
              (when (buffer-live-p (car entry))
                (with-current-buffer (car entry)
                  (when (and (eq major-mode (cdr entry)) buffer-file-name
                             (not (file-remote-p default-directory))
                             (not (eglot-managed-p)))
                    (eglot-ensure))))))
        (display-warning 'eglot
                         (format "Could not install %s. See *Eglot npm* and retry with M-x eglot"
                                 package))))))

(defun my/eglot-node-install (package prefix binary node-dir)
  "Install PACKAGE under PREFIX and check BINARY, using NODE-DIR."
  (let ((proc (gethash package my/eglot-node-jobs)))
    (unless proc
      (make-directory prefix t)
      (let* ((default-directory prefix)
             (process-environment (copy-sequence process-environment))
             (exec-path (cons node-dir exec-path))
             (npm (or (executable-find "npm")
                      (user-error "Install npm for %s, then retry with M-x eglot" package))))
        (setenv "PATH" (concat node-dir path-separator (getenv "PATH")))
        (setq proc
              (make-process
               :name (concat "install-" package) :buffer (get-buffer-create "*Eglot npm*")
               :connection-type 'pipe :noquery t :sentinel #'my/eglot-node-finish
               :command (list npm "install" "--prefix" prefix "--no-save"
                              "--no-audit" "--no-fund" "--ignore-scripts"
                              "--fetch-retries=1" "--loglevel=http" package)))
        (puthash package proc my/eglot-node-jobs)
        (process-put proc 'package package)
        (process-put proc 'binary binary)
        (process-put proc 'timeout
                     (run-at-time 180 nil
                                  (lambda ()
                                    (when (process-live-p proc)
                                      (message "npm timed out installing %s" package)
                                      (delete-process proc)))))))
    (process-put proc 'waiting
                 (cons (cons (current-buffer) major-mode)
                       (assq-delete-all (current-buffer) (process-get proc 'waiting))))
    (user-error "Installing %s in the background. See *Eglot npm*" package)))

(defun my/eglot-node-contact (package program argument)
  "Find PROGRAM from PACKAGE and return its Eglot command with ARGUMENT."
  (if (file-remote-p default-directory)
      (list "npx" program argument)
    (let* ((path-node (executable-find "node"))
           (node (or path-node
                     (seq-find #'file-executable-p
                               (reverse (file-expand-wildcards
                                         "~/.nvm/versions/node/*/bin/node")))
                     (user-error "Install Node.js and npm for %s, then retry with M-x eglot"
                                 package)))
           (dir (file-name-directory node))
           (prefix (locate-user-emacs-file (concat "eglot-node/" package "/")))
           (binary (expand-file-name (concat "node_modules/.bin/" program) prefix))
           (exec-path (cons dir exec-path))
           (server (or (executable-find program)
                       (and (file-executable-p binary) binary))))
      (when (or (gethash package my/eglot-node-jobs) (not server))
        (my/eglot-node-install package prefix binary dir))
      ;; npm launchers use /usr/bin/env node, including NVM installations.
      (if path-node
          (list server argument)
        (list "env" (concat "PATH=" dir path-separator (getenv "PATH")) server argument)))))

(defun my/eglot-pyright-contact (_interactive)
  (my/eglot-node-contact "pyright" "pyright-langserver" "--stdio"))

(defun my/eglot-bash-contact (_interactive)
  (my/eglot-node-contact "bash-language-server" "bash-language-server" "start"))

(add-to-list 'eglot-server-programs
             '((python-mode python-ts-mode) . my/eglot-pyright-contact))
(add-to-list 'eglot-server-programs
             '((sh-mode bash-ts-mode) . my/eglot-bash-contact))

(provide 'my-eglot-node)
