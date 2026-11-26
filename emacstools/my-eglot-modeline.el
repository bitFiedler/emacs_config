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
(declare-function eglot-stderr-buffer "eglot")
(declare-function jsonrpc-stderr-buffer "jsonrpc")
(declare-function jsonrpc--process "jsonrpc")
(declare-function eglot--server-buffer-name "eglot")
(declare-function doom-modeline-def-modeline "doom-modeline-core")
(declare-function doom-modeline--active "doom-modeline-core")
(defvar doom-modeline-mode)
(defvar doom-modeline--fn-alist)
(defvar doom-modeline--modelines)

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
(defvar-local my/eglot-modeline--display nil)
(defvar-local my/eglot-modeline--status-face nil)
(defvar my/eglot-modeline--buffers (make-hash-table :test #'eq :weakness 'key)
  "Server to tracked buffers, including failed initialization buffers.")
(defvar my/eglot-modeline--stderr (make-hash-table :test #'eq :weakness 'key)
  "Server to original stderr buffer name and pipe, for deleted-buffer recovery.")
(defvar my/eglot-modeline--icons (make-hash-table :test #'eq))
(defvar my/eglot-modeline--mouse-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'my/eglot-modeline-show-stderr)
    map))
(defconst my/eglot-modeline--entry
  '(my/eglot-modeline-enabled (:eval (my/eglot-modeline-render))))

(defun my/eglot-modeline--track (server)
  "Remember starting SERVER in its initiating buffer."
  (setq my/eglot-modeline--server server
        my/eglot-modeline--failure nil)
  (when server
    (my/eglot-modeline--remember-stderr server)
    (puthash server (cl-adjoin (current-buffer) (gethash server my/eglot-modeline--buffers))
             my/eglot-modeline--buffers))
  (my/eglot-modeline--refresh))

(defun my/eglot-modeline--diagnostics (&rest _)
  "Cache the error count outside mode-line redisplay."
  (setq my/eglot-modeline--errors 0 my/eglot-modeline--warnings 0)
  (when (and (bound-and-true-p flymake-mode) (fboundp 'flymake-diagnostics))
    (dolist (diagnostic (flymake-diagnostics))
      (pcase (flymake-diagnostic-type diagnostic)
        (:error (cl-incf my/eglot-modeline--errors))
        (:warning (cl-incf my/eglot-modeline--warnings)))))
  (my/eglot-modeline--refresh))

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
  (my/eglot-modeline--refresh))

(defun my/eglot-modeline--connect (original &rest args)
  "Remember synchronous connection errors from ORIGINAL with ARGS."
  (setq my/eglot-modeline--failure nil)
  (condition-case err
      (apply original args)
    (error
     (setq my/eglot-modeline--failure (error-message-string err))
     (my/eglot-modeline--refresh)
     (signal (car err) (cdr err)))))

(defun my/eglot-modeline--state ()
  "Return (STATUS . DESCRIPTION), or nil when Eglot is unused.
STATUS is t for errors, `warning' for warnings, and nil for normal state."
  (when (featurep 'eglot)
    (let* ((managed (eglot-managed-p))
           ;; Never discover projects/servers from redisplay or another window.
           (server my/eglot-modeline--server))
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

(defun my/eglot-modeline--icon (face)
  "Return a cached Nerd Font rocket with FACE, outside redisplay."
  (or (gethash face my/eglot-modeline--icons)
      (puthash face
               (if (require 'nerd-icons nil t)
                   (nerd-icons-mdicon "nf-md-rocket_launch_outline" :face face)
                 (propertize "Eglot" 'face face))
               my/eglot-modeline--icons)))

(defun my/eglot-modeline--refresh ()
  "Cache this buffer's status and complete icon outside mode-line redisplay."
  (setq my/eglot-modeline--display
        (when-let* ((state (my/eglot-modeline--state)))
          (let* ((face (pcase (car state)
                         ('warning 'my/eglot-modeline-warning)
                         ('t 'my/eglot-modeline-error)
                         (_ my/eglot-modeline-normal-face)))
                 (issue (car state))
                 (icon (my/eglot-modeline--icon face)))
            (setq my/eglot-modeline--status-face face)
            (concat " "
                    (propertize icon
                                'help-echo (concat (cdr state)
                                                   (if issue "\nmouse-1: Open Eglot stderr in another window" ""))
                                'mouse-face (and issue 'mode-line-highlight)
                                'local-map (and issue my/eglot-modeline--mouse-map))
                    " "))))
  (force-mode-line-update t))

(defun my/eglot-modeline--refresh-server (server)
  "Refresh all live buffers tracked for SERVER, irrespective of selection."
  (when server
    (let ((buffers (cl-remove-if-not #'buffer-live-p
                                    (gethash server my/eglot-modeline--buffers))))
      (puthash server buffers my/eglot-modeline--buffers)
      (dolist (buffer buffers)
        (with-current-buffer buffer
          (when (eq server my/eglot-modeline--server)
            (my/eglot-modeline--refresh)))))))

(defun my/eglot-modeline--process-update (process &rest _)
  "Update tracked status after JSONRPC PROCESS input or exit."
  (let ((server (process-get process 'jsonrpc-connection)))
    (when (gethash server my/eglot-modeline--buffers)
      (my/eglot-modeline--refresh-server server))))

(defun my/eglot-modeline-render ()
  "Return this displayed buffer's cached indicator, including inactive splits.
No server discovery, font loading or status work takes place in redisplay."
  (unless (bound-and-true-p doom-modeline-mode)
    (my/eglot-modeline--doom-render)))

(defun my/eglot-modeline--doom-render ()
  "Render cached status with the displayed window's mode-line background.
Keep the Nerd Font family/height and warning/error foreground, without
inheriting an active mode-line background into inactive windows."
  (when (and my/eglot-modeline-enabled my/eglot-modeline--display)
    (let* ((active (if (and (bound-and-true-p doom-modeline-mode)
                            (fboundp 'doom-modeline--active))
                       (doom-modeline--active)
                     (mode-line-window-selected-p)))
           (base (if active 'mode-line 'mode-line-inactive))
           (source my/eglot-modeline--display)
           (text (copy-sequence source))
           ;; Status faces contribute foreground only, never a background.
           ;; Ordinary icons follow the active/inactive foreground naturally.
           (foreground (and my/eglot-modeline--status-face
                            (not (eq my/eglot-modeline--status-face 'mode-line))
                            (face-foreground my/eglot-modeline--status-face nil t)))
           (position 0))
      (while (< position (length source))
        (let* ((end (next-single-property-change position 'face source (length source)))
               (old-face (get-text-property position 'face source))
               (attributes (and (listp old-face) (keywordp (car old-face))
                                (cl-loop for (key value) on old-face by #'cddr
                                         unless (memq key '(:inherit :background :foreground))
                                         append (list key value))))
               (face (append (list :inherit base) attributes
                             (and old-face foreground (list :foreground foreground)))))
          (put-text-property position end 'face face text)
          (when old-face (put-text-property position end 'font-lock-face face text))
          (setq position end)))
      text)))

(defun my/eglot-modeline--install-doom ()
  "Register a dedicated Doom segment and add it to the existing main layout.
Preserve the owner's left/right segment choices.  Cached glyph properties
must bypass `doom-modeline-display-text', which removes the Nerd Font
family in inactive misc-info fields."
  (when (fboundp 'doom-modeline-def-modeline)
    (add-to-list 'doom-modeline--fn-alist
                 '(my-eglot . my/eglot-modeline--doom-render))
    (when-let* ((main (assq 'main doom-modeline--modelines)))
      (let ((left (cadr main)) (right (caddr main)))
        (unless (or (memq 'my-eglot left) (memq 'my-eglot right))
          (doom-modeline-def-modeline 'main left (cons 'my-eglot right)))))))

(defun my/eglot-modeline--remember-stderr (server)
  "Remember SERVER's live stderr buffer and associated pipe when available."
  (when-let* ((buffer (ignore-errors (jsonrpc-stderr-buffer server)))
              (_ (buffer-live-p buffer)))
    (puthash server (list :name (buffer-name buffer) :pipe (get-buffer-process buffer))
             my/eglot-modeline--stderr)
    buffer))

(defun my/eglot-modeline--stderr-buffer (server)
  "Return SERVER's stderr, recovering a deleted view without reconnecting.
Keep any surviving stderr stream attached to a recreated read-only buffer.
When no stream remains, clearly describe the missing log rather than
presenting an empty buffer as recovered historical stderr."
  (or (my/eglot-modeline--remember-stderr server)
      (let* ((saved (gethash server my/eglot-modeline--stderr))
             (process (ignore-errors (jsonrpc--process server)))
             (name (or (plist-get saved :name)
                       (ignore-errors (concat " " (eglot--server-buffer-name server "stderr")))))
             (existing (and name (get-buffer name)))
             (pipe (or (and (process-live-p (plist-get saved :pipe))
                            (plist-get saved :pipe))
                       (and (processp process)
                            (get-process (concat (process-name process) " stderr")))))
             (buffer (and (processp process)
                          (or existing
                              (get-buffer-create (or name "*Eglot stderr unavailable*"))))))
        (unless buffer
          (user-error "Eglot has no retained process for displaying stderr"))
        (unless existing
          (with-current-buffer buffer
            (let ((inhibit-read-only t))
              (insert "The previous Eglot stderr buffer is no longer available.\n"
                      "Previously deleted log text cannot be recovered.\n\n"
                      (if (process-live-p pipe)
                          "Reattached the existing stderr stream; new output appears below.\n\n"
                        "No live stderr stream remains; this view contains status information only.\n\n")
                      (or (cdr (my/eglot-modeline--state)) "Eglot status unavailable") "\n\n"))
            (special-mode)))
        (when (process-live-p pipe)
          ;; Change only the existing stderr pipe's target, never LSP stdout.
          (set-process-buffer pipe buffer))
        (process-put process 'jsonrpc-stderr buffer)
        (puthash server (list :name (buffer-name buffer) :pipe pipe)
                 my/eglot-modeline--stderr)
        buffer)))

(defun my/eglot-modeline-show-stderr (&optional event)
  "Open the clicked window's Eglot stderr in another window on an issue.
With no EVENT, operate on the current buffer.  Retained server references
allow inspecting stderr after an unexpected exit without reconnecting."
  (interactive (list last-input-event))
  (let* ((window (and (mouse-event-p event) (posn-window (event-start event))))
         (buffer (if (window-live-p window) (window-buffer window) (current-buffer))))
    (with-current-buffer buffer
      ;; Resolve only on an explicit click, never during redisplay.  Prefer the
      ;; currently managed server if a reconnect replaced the retained one.
      (when (and (featurep 'eglot) (eglot-managed-p))
        (when-let* ((current (eglot-current-server)))
          (unless (eq current my/eglot-modeline--server)
            (my/eglot-modeline--track current))))
      (unless (car (my/eglot-modeline--state))
        (user-error "This buffer has no Eglot warning or error"))
      (let ((server my/eglot-modeline--server))
        (unless server
          (user-error "Eglot failed before a server/stderr buffer was created: %s"
                      (or my/eglot-modeline--failure "no retained server")))
        (my/eglot-modeline--stderr-buffer server)
        (let ((display-buffer-overriding-action
               '((display-buffer-reuse-window display-buffer-below-selected)
                 (inhibit-same-window . t) (reusable-frames . nil)
                 (window-height . 0.33))))
          (with-selected-window (or (and (window-live-p window) window)
                                    (get-buffer-window buffer) (selected-window))
            (eglot-stderr-buffer server)))))))

(defun my/eglot-modeline-install ()
  "Install into misc-info, including already open buffers, without duplicates.
Works with the configured Doom modeline and standard mode lines containing
`mode-line-misc-info'.  Reloading never connects or restarts Eglot."
  (interactive)
  (my/eglot-modeline--install-doom)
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
      (if (and (featurep 'eglot) (eglot-managed-p))
          (my/eglot-modeline--managed)
        (my/eglot-modeline--refresh))))
  (force-mode-line-update t))

(with-eval-after-load 'doom-modeline
  (my/eglot-modeline--install-doom))

(with-eval-after-load 'eglot
  (add-hook 'eglot-server-initialized-hook #'my/eglot-modeline--track)
  (add-hook 'eglot-managed-mode-hook #'my/eglot-modeline--managed)
  (advice-add 'flymake--handle-report :after #'my/eglot-modeline--diagnostics)
  (add-hook 'flymake-mode-hook #'my/eglot-modeline--diagnostics)
  (add-hook 'eglot-connect-hook #'my/eglot-modeline--refresh-server)
  (advice-add 'jsonrpc--process-filter :after #'my/eglot-modeline--process-update)
  (advice-add 'jsonrpc--process-sentinel :after #'my/eglot-modeline--process-update)
  (advice-add 'eglot--connect :around #'my/eglot-modeline--connect))

(clrhash my/eglot-modeline--icons)
(my/eglot-modeline-install)

(provide 'my-eglot-modeline)
;;; my-eglot-modeline.el ends here
