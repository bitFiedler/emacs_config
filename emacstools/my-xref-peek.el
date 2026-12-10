;;; my-xref-peek.el --- Scrollable Xref preview -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'xref)
(defgroup my-xref-peek nil "Scrollable definition and reference previews." :group 'tools)
(defcustom my/xref-peek-height 0.35 "Preview height as a fraction of the frame." :type 'number)
(defcustom my/xref-peek-prefer-tree-sitter t
  "Use an available Tree-sitter major mode in the preview only." :type 'boolean)

(defun my/xref-peek--setup-context ()
  "Initialize preview syntax and breadcrumbs without running source hooks."
  (when my/xref-peek-prefer-tree-sitter
    (let* ((entry (assq major-mode
                        '((c-mode c-ts-mode c) (c++-mode c++-ts-mode cpp)
                          (c-ts-mode c-ts-mode c) (c++-ts-mode c++-ts-mode cpp)
                          (python-ts-mode python-ts-mode python)
                          (bash-ts-mode bash-ts-mode bash)
                          (js-ts-mode js-ts-mode javascript)
                          (json-ts-mode json-ts-mode json) (yaml-ts-mode yaml-ts-mode yaml)
                          (python-mode python-ts-mode python)
                          (sh-mode bash-ts-mode bash) (js-mode js-ts-mode javascript)
                          (json-mode json-ts-mode json) (yaml-mode yaml-ts-mode yaml))))
           (mode (cadr entry)) (language (caddr entry)))
      (when (and mode (fboundp mode) (fboundp 'treesit-language-available-p)
                 (treesit-language-available-p language))
        ;; Indirect buffers inherit a primary-parser variable but not the
        ;; source buffer's parser list.  Reinitialize even an existing TS mode
        ;; so fontification has a parser attached to the preview itself.
        (delay-mode-hooks (funcall mode)))))
  ;; Delayed major-mode hooks also defer Font Lock activation.  Initialize
  ;; explicitly, without running source hooks or starting language servers.
  (font-lock-mode 1)
  (font-lock-set-defaults)
  (font-lock-flush)
  (font-lock-ensure)
  (when (fboundp 'my/context-breadcrumb-mode)
    ;; Do not reuse the original buffer's saved header or parser ownership.
    (setq-local my/context-breadcrumb--saved nil)
    (setq-local my/context-breadcrumb--owns-parser nil)
    (setq-local my/context-breadcrumb--parser nil)
    (setq-local my/context-breadcrumb--cache nil)
    (setq-local my/context-breadcrumb--face-cookies nil)
    (setq-local my/context-breadcrumb-position 'top)
    (my/context-breadcrumb-mode 1)))

(defvar my/xref-peek--origin nil)
(defvar my/xref-peek--layout nil)
(defvar my/xref-peek--buffer nil)
(defvar my/xref-peek--items nil)
(defvar my/xref-peek--index 0)

(defvar-local my/xref-peek--active nil)
(defvar my/xref-peek--map
  (let ((map (make-sparse-keymap)))
    (dolist (binding '(("q" . my/xref-peek-close) ("C-g" . my/xref-peek-close)
                       ("RET" . my/xref-peek-open) ("<return>" . my/xref-peek-open)
                       ("d" . my/xref-peek-definition) ("r" . my/xref-peek-references)
                       ("t" . my/xref-peek-type) ("n" . my/xref-peek-next)
                       ("p" . my/xref-peek-previous) ("C-v" . scroll-up-command)
                       ("M-v" . scroll-down-command)))
      (define-key map (kbd (car binding)) (cdr binding)))
    map))
(defvar my/xref-peek--emulation-alist
  `((my/xref-peek--active . ,my/xref-peek--map)))
(add-to-list 'emulation-mode-map-alists 'my/xref-peek--emulation-alist)

(defun my/xref-peek-close ()
  "Close Peek and restore the original layout and cursor."
  (interactive)
  (let ((layout my/xref-peek--layout) (origin my/xref-peek--origin))
    (setq my/xref-peek--layout nil my/xref-peek--origin nil)
    (when (buffer-live-p my/xref-peek--buffer) (kill-buffer my/xref-peek--buffer))
    (setq my/xref-peek--buffer nil)
    (when (window-configuration-p layout) (set-window-configuration layout))
    (when (and (markerp origin) (marker-buffer origin))
      (switch-to-buffer (marker-buffer origin)) (goto-char origin)
      (set-marker origin nil))))

(defun my/xref-peek--show ()
  (let* ((item (nth my/xref-peek--index my/xref-peek--items))
         (target (xref-location-marker (xref-item-location item)))
         (old my/xref-peek--buffer)
         (name (and (buffer-live-p old) (buffer-name old)))
         (buffer (with-current-buffer (marker-buffer target)
                   (clone-indirect-buffer (generate-new-buffer-name "*Peek*") nil))))
    (setq my/xref-peek--buffer buffer)
    (with-current-buffer buffer
      (my/xref-peek--setup-context)
      (setq buffer-read-only t)
      (setq my/xref-peek--active t)
      (when (derived-mode-p 'prog-mode)
        (if (fboundp 'my/editing-line-numbers-apply)
            (my/editing-line-numbers-apply)
          (display-line-numbers-mode 1)))
      ;; A tab line for help leaves the header line free for breadcrumbs.
      (setq-local tab-line-format
                  (list (format " Peek %d/%d [%s] | d definition  r references  t type  n/p results  RET open  q/C-g close  C-v/M-v scroll"
                                (1+ my/xref-peek--index) (length my/xref-peek--items) major-mode)))
      (setq-local mode-line-process nil)
      (goto-char target))
    (select-window (display-buffer-in-side-window
                    buffer `((side . bottom) (slot . 0) (window-height . ,my/xref-peek-height))))
    (goto-char target) (recenter)
    (when (buffer-live-p old) (kill-buffer old))
    (when name (with-current-buffer buffer (rename-buffer name t)))))

(defun my/xref-peek--query (kind)
  (unless (and (markerp my/xref-peek--origin) (marker-buffer my/xref-peek--origin))
    (user-error "No Peek origin; run C-c p in a source buffer"))
  (let ((items
         (with-current-buffer (marker-buffer my/xref-peek--origin)
           (save-excursion
             (goto-char my/xref-peek--origin)
             (let* ((backend (xref-find-backend))
                    (identifier (xref-backend-identifier-at-point backend)))
               (unless identifier (user-error "No identifier at point"))
               (pcase kind
                 ('definition (xref-backend-definitions backend identifier))
                 ('references (xref-backend-references backend identifier))
                 ('type
                  (unless (and (eq backend 'eglot) (fboundp 'eglot--lsp-xrefs-for-method))
                    (user-error "Type preview requires Eglot"))
                  (eglot--lsp-xrefs-for-method :textDocument/typeDefinition))))))))
    (unless items (user-error "No %s locations found" kind))
    (setq my/xref-peek--items items my/xref-peek--index 0)
    (my/xref-peek--show)))

(defun my/xref-peek ()
  "Peek at the definition at point in a scrollable read-only pane."
  (interactive)
  (when my/xref-peek--layout (my/xref-peek-close))
  (setq my/xref-peek--origin (point-marker)
        my/xref-peek--layout (current-window-configuration))
  (condition-case error
      (my/xref-peek--query 'definition)
    (error (my/xref-peek-close) (signal (car error) (cdr error)))))
(defun my/xref-peek-definition () (interactive) (my/xref-peek--query 'definition))
(defun my/xref-peek-references () (interactive) (my/xref-peek--query 'references))
(defun my/xref-peek-type () (interactive) (my/xref-peek--query 'type))
(defun my/xref-peek-next ()
  (interactive)
  (setq my/xref-peek--index (mod (1+ my/xref-peek--index) (length my/xref-peek--items)))
  (my/xref-peek--show))
(defun my/xref-peek-previous ()
  (interactive)
  (setq my/xref-peek--index (mod (1- my/xref-peek--index) (length my/xref-peek--items)))
  (my/xref-peek--show))
(defun my/xref-peek-open ()
  "Open the current preview position normally, retaining Xref back navigation."
  (interactive)
  (let ((target (point))
        (base (or (buffer-base-buffer) (current-buffer))))
    (my/xref-peek-close)
    (xref-push-marker-stack)
    (switch-to-buffer base) (goto-char target)))
(when (buffer-live-p my/xref-peek--buffer)
  (with-current-buffer my/xref-peek--buffer
    (setq my/xref-peek--active t)))
(global-set-key (kbd "C-c p") #'my/xref-peek)
(provide 'my-xref-peek)
