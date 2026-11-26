;;; my-eglot-modeline.el --- Nerd Font Eglot status -*- lexical-binding: t; -*-

(require 'cl-lib)

(declare-function eglot-managed-p "eglot")
(declare-function eglot-current-server "eglot")
(declare-function eglot--shutdown-requested "eglot")
(declare-function jsonrpc-running-p "jsonrpc")
(declare-function jsonrpc-last-error "jsonrpc")
(declare-function flymake-diagnostics "flymake")
(declare-function flymake-diagnostic-type "flymake")
(declare-function nerd-icons-mdicon "nerd-icons")

(defgroup my/eglot-modeline nil
  "Eglot connection status in the mode line."
  :group 'eglot)

(defcustom my/eglot-modeline-enabled t
  "Display the Eglot rocket in buffers using or starting Eglot."
  :type 'boolean :group 'my/eglot-modeline)

(defcustom my/eglot-modeline-diagnostic-errors t
  "Also reflect current-buffer Flymake diagnostics in the rocket color.
Errors are red, warnings orange, and notes retain the normal color."
  :type 'boolean :group 'my/eglot-modeline)

(defcustom my/eglot-modeline-normal-face 'mode-line
  "Normal rocket face, matching ordinary mode-line icons."
  :type 'face :group 'my/eglot-modeline)

(defface my/eglot-modeline-error
  '((t (:inherit error :foreground "#ff6c6b")))
  "Red rocket for connection, protocol or diagnostic errors."
  :group 'my/eglot-modeline)

(defface my/eglot-modeline-warning
  '((t (:inherit warning :foreground "#ffaf00")))
  "Orange rocket for warning diagnostics."
  :group 'my/eglot-modeline)

(defvar-local my/eglot-modeline--server nil)
(defvar-local my/eglot-modeline--failure nil)
(defvar-local my/eglot-modeline--errors 0)
(defvar-local my/eglot-modeline--warnings 0)
(defconst my/eglot-modeline--entry
  '(my/eglot-modeline-enabled (:eval (my/eglot-modeline-render))))

(defun my/eglot-modeline--track (server)
  "Remember starting SERVER in its initiating buffer."
  (setq my/eglot-modeline--server server
        my/eglot-modeline--failure nil)
  (force-mode-line-update t))

(defun my/eglot-modeline--diagnostics (&rest _)
  "Cache the error count outside mode-line redisplay."
  (setq my/eglot-modeline--errors 0 my/eglot-modeline--warnings 0)
  (when (and (bound-and-true-p flymake-mode) (fboundp 'flymake-diagnostics))
    (dolist (diagnostic (flymake-diagnostics))
      (pcase (flymake-diagnostic-type diagnostic)
        (:error (cl-incf my/eglot-modeline--errors))
        (:warning (cl-incf my/eglot-modeline--warnings)))))
  (force-mode-line-update))

(defun my/eglot-modeline--managed ()
  "Track connection changes without starting any server."
  (if (eglot-managed-p)
      (progn
        (my/eglot-modeline--track (eglot-current-server))
        (my/eglot-modeline--diagnostics))
    ;; An explicit disconnect should hide the indicator.  Keep an unexpectedly
    ;; dead server so an asynchronous startup/connection failure stays visible.
    (when (and my/eglot-modeline--server
               (or (jsonrpc-running-p my/eglot-modeline--server)
                   (eglot--shutdown-requested my/eglot-modeline--server)))
      (setq my/eglot-modeline--server nil
            my/eglot-modeline--failure nil)))
  (force-mode-line-update t))

(defun my/eglot-modeline--connect (original &rest args)
  "Remember synchronous connection errors from ORIGINAL with ARGS."
  (setq my/eglot-modeline--failure nil)
  (condition-case err
      (apply original args)
    (error
     (setq my/eglot-modeline--failure (error-message-string err))
     (force-mode-line-update t)
     (signal (car err) (cdr err)))))

(defun my/eglot-modeline--state ()
  "Return (STATUS . DESCRIPTION), or nil when Eglot is unused.
STATUS is t for errors, `warning' for warnings, and nil for normal state."
  (when (featurep 'eglot)
    (let* ((managed (eglot-managed-p))
           (server (or (and managed (eglot-current-server))
                       my/eglot-modeline--server)))
      (cond
       (my/eglot-modeline--failure
        (cons t (concat "Eglot: " my/eglot-modeline--failure)))
       ((and server (not (jsonrpc-running-p server)))
        (unless (eglot--shutdown-requested server)
          '(t . "Eglot: language server exited unexpectedly; inspect M-x eglot-stderr-buffer")))
       (server
        (let ((rpc-error (jsonrpc-last-error server)))
          (cond
           (rpc-error (cons t (format "Eglot: recent LSP error: %s" rpc-error)))
           ((and managed my/eglot-modeline-diagnostic-errors
                 (> my/eglot-modeline--errors 0))
            (cons t (format "Eglot: connected; %d error diagnostic(s) in this buffer"
                            my/eglot-modeline--errors)))
           ((and managed my/eglot-modeline-diagnostic-errors
                 (> my/eglot-modeline--warnings 0))
            (cons 'warning (format "Eglot: connected; %d warning diagnostic(s) in this buffer"
                                   my/eglot-modeline--warnings)))
           (t (cons nil (if managed "Eglot: connected" "Eglot: connecting"))))))))))

(defun my/eglot-modeline-render ()
  "Render the requested Nerd Font rocket with current Eglot status."
  (when (and my/eglot-modeline-enabled (featurep 'eglot))
    (when-let* ((state (my/eglot-modeline--state)))
      (let* ((face (pcase (car state)
                     ('warning 'my/eglot-modeline-warning)
                     ('t 'my/eglot-modeline-error)
                     (_ my/eglot-modeline-normal-face)))
             (icon (if (require 'nerd-icons nil t)
                       (nerd-icons-mdicon "nf-md-rocket_launch_outline" :face face)
                     (propertize "Eglot" 'face face))))
        (concat " " (propertize icon 'help-echo (cdr state)) " ")))))

(defun my/eglot-modeline-install ()
  "Install into misc-info, including already open buffers, without duplicates.
Works with the configured Doom modeline and standard mode lines containing
`mode-line-misc-info'.  Reloading never connects or restarts Eglot."
  (interactive)
  (setq-default mode-line-misc-info
                (append (cl-remove my/eglot-modeline--entry
                                   (default-value 'mode-line-misc-info) :test #'equal)
                        (list my/eglot-modeline--entry)))
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (local-variable-p 'mode-line-misc-info)
        (setq mode-line-misc-info
              (append (cl-remove my/eglot-modeline--entry mode-line-misc-info :test #'equal)
                      (list my/eglot-modeline--entry))))
      (when (and (featurep 'eglot) (eglot-managed-p))
        (my/eglot-modeline--managed))))
  (force-mode-line-update t))

(with-eval-after-load 'eglot
  (add-hook 'eglot-server-initialized-hook #'my/eglot-modeline--track)
  (add-hook 'eglot-managed-mode-hook #'my/eglot-modeline--managed)
  (advice-add 'flymake--handle-report :after #'my/eglot-modeline--diagnostics)
  (add-hook 'flymake-mode-hook #'my/eglot-modeline--diagnostics)
  (advice-add 'eglot--connect :around #'my/eglot-modeline--connect))

(my/eglot-modeline-install)

(provide 'my-eglot-modeline)
;;; my-eglot-modeline.el ends here
