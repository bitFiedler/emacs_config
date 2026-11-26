;;; my-notes.el --- Temporary Org notes -*- lexical-binding: t; -*-

(defgroup my/notes nil "Temporary personal notes." :group 'org)
(defcustom my/notes-directory "~/Documents/org/"
  "Directory offered when saving a new temporary notes buffer."
  :type 'directory :group 'my/notes)

(defun my/notes-create ()
  "Create the temporary Org notes buffer without selecting it.
Preserve existing notes on reload.  Saving uses the normal Emacs file
prompt; choose an .org filename to keep Org mode on subsequent visits."
  (or (get-buffer "*notes*")
      (let ((directory (file-name-as-directory
                        (expand-file-name my/notes-directory))))
        (make-directory directory t)
        (with-current-buffer (get-buffer-create "*notes*")
          (org-mode)
          (setq default-directory directory)
          ;; Offer to save unsaved notes on exit, even though no file is visited.
          (setq-local buffer-offer-save t)
          (set-buffer-modified-p nil)
          (current-buffer)))))

;;;###autoload
(defun my/notes ()
  "Open temporary Org notes, creating a fresh buffer when needed."
  (interactive)
  (pop-to-buffer (my/notes-create)))

;; Avoid loading Org during init or disturbing command-line/session windows.
(if after-init-time
    (my/notes-create)
  (add-hook 'emacs-startup-hook #'my/notes-create 90))

(provide 'my-notes)
;;; my-notes.el ends here
