;;; my-eglot-xref-keys.el --- Stable Xref keys while Eglot manages a buffer -*- lexical-binding: t; -*-

(require 'eglot)
(require 'xref)

(defvar my/eglot-xref-keys-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "M-.") #'xref-find-definitions)
    (define-key map (kbd "M-,") #'xref-go-back)
    (define-key map (kbd "M-?") #'xref-find-references)
    map)
  "Xref navigation keys which take precedence over competing minor modes.")

(defvar my/eglot-xref-keys--emulation-alist
  `((eglot--managed-mode . ,my/eglot-xref-keys-map))
  "Activate the Xref override only while Eglot manages the current buffer.")

(defun my/eglot-xref-keys-prioritize-backend ()
  "Keep Eglot ahead of tag backends when it has installed Xref support.
Respect configurations that tell Eglot to stay out of Xref.  Eglot removes
its backend normally on disconnect, restoring the remaining tag backends."
  (when (and (eglot-managed-p)
             (memq #'eglot-xref-backend xref-backend-functions))
    (remove-hook 'xref-backend-functions #'eglot-xref-backend t)
    (add-hook 'xref-backend-functions #'eglot-xref-backend -90 t)))

;; Ordinary minor-mode maps (ggtags, helm-gtags) cannot override these keys.
;; Using Eglot's mode flag also releases the override immediately on disconnect.
(add-to-list 'emulation-mode-map-alists 'my/eglot-xref-keys--emulation-alist)
(add-hook 'eglot-managed-mode-hook #'my/eglot-xref-keys-prioritize-backend)
(dolist (buffer (buffer-list))
  (with-current-buffer buffer
    (my/eglot-xref-keys-prioritize-backend)))

(provide 'my-eglot-xref-keys)
;;; my-eglot-xref-keys.el ends here
