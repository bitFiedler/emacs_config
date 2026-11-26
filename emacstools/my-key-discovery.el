;;; my-key-discovery.el --- Readable prefix help and personal keys -*- lexical-binding: t; -*-

;; Which-Key is bundled with Emacs 30+.  Older versions need its package.
(require 'which-key)
(require 'subr-x)

(defgroup my/key-discovery nil
  "Readable prefix help and personal shortcut choices."
  :group 'which-key)

(defcustom my/which-key-humanize-command-names t
  "Show symbol names as words in Which-Key, without changing commands.
Explicit readable labels are kept.  Full command names remain available
through `describe-key' (C-h k) and M-x."
  :type 'boolean)

(defun my/which-key-readable-command (binding)
  "Return a readable display-only description for BINDING."
  (let ((description (cdr binding)))
    (if (and my/which-key-humanize-command-names
             (stringp description)
             (not (string-prefix-p "group:" description))
             (string-match-p "\\`[[:alnum:]/_+!?*:<>=.-]+\\'" description))
        (cons (car binding)
              (replace-regexp-in-string
               "-" " " (string-remove-prefix "my/" description)))
      binding)))

(defun my/which-key-description-width (available-width)
  "Reserve key/separator space within AVAILABLE-WIDTH columns."
  (max 8 (- available-width 18)))

(defconst my/which-key--readable-rule
  '((nil . "\\`[[:alnum:]/_+!?*:<>=.-]+\\'")
    . my/which-key-readable-command))

(defun my/key-discovery-setup ()
  "Enable readable prefix help and migrate the requested personal keys.
Safe to rerun in an active session; does not load Helm or start builds."
  (interactive)
  ;; Keep lowercase h available for the planned file-history prefix.
  (when (eq (lookup-key global-map (kbd "C-c h")) 'helm-command-prefix)
    (global-unset-key (kbd "C-c h")))
  (global-set-key (kbd "C-c H") '("Helm" . helm-command-prefix))
  (global-set-key (kbd "C-c c") '("Compare buffers (Ediff)" . ediff-buffers))
  (when (and (boundp 'my/project-build-map) (keymapp my/project-build-map))
    (when (eq (lookup-key global-map (kbd "C-c B")) my/project-build-map)
      (global-unset-key (kbd "C-c B")))
    (global-set-key (kbd "C-c b") (cons "Project build" my/project-build-map))
    (when (eq (lookup-key my/project-build-map (kbd "r"))
              #'my/project-build-repeat)
      (define-key my/project-build-map (kbd "r") nil))
    (dolist (entry '(("b" . "Choose build task")
                     ("p" . "Preview build command")
                     ("c" . "Choose build container")))
      (let ((command (lookup-key my/project-build-map (kbd (car entry)))))
        (when command
          (define-key my/project-build-map (kbd (car entry))
                      (cons (cdr entry) command))))))
  (setq which-key-popup-type 'side-window
        which-key-side-window-location 'bottom
        which-key-side-window-max-height 0.4
        which-key-show-prefix 'top
        which-key-idle-delay 0.5
        which-key-idle-secondary-delay 0.1
        which-key-show-early-on-C-h t
        which-key-max-display-columns 2
        which-key-add-column-padding 2
        which-key-separator "  →  "
        which-key-max-description-length #'my/which-key-description-width
        which-key-show-docstrings nil
        which-key-sort-order #'which-key-key-order)
  ;; Last: retain existing explicit/package replacements.  add-to-list avoids
  ;; accumulating this function rule when the config is reloaded.
  (add-to-list 'which-key-replacement-alist my/which-key--readable-rule t)
  (which-key-mode 1))

;; Helm's lazy config may set its prefix after this file is loaded.
(with-eval-after-load 'helm
  (my/key-discovery-setup))
(my/key-discovery-setup)

(provide 'my-key-discovery)
;;; my-key-discovery.el ends here
