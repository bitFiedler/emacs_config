;;; my-notes-tests.el --- Temporary notes checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(load-file (expand-file-name "my-notes.el"
                             (file-name-directory (or load-file-name buffer-file-name))))

(ert-deftest my/notes-creation-preserves-window-and-text ()
  (let ((original (current-buffer))
        (notes (my/notes-create)))
    (should (eq (current-buffer) original))
    (with-current-buffer notes
      (should (derived-mode-p 'org-mode))
      (should-not buffer-file-name)
      (should buffer-offer-save)
      (should (equal default-directory
                     (file-name-as-directory (expand-file-name my/notes-directory))))
      (insert "* Keep this note\n")
      (should (eq (my/notes-create) notes))
      (should (equal (buffer-string) "* Keep this note\n"))
      (erase-buffer)
      (set-buffer-modified-p nil))))

(ert-deftest my/notes-save-prompts-in-notes-directory ()
  (let* ((directory (make-temp-file "my-notes-test-" t))
         (my/notes-directory directory)
         (target (expand-file-name "test.org" directory))
         (notes (my/notes-create)))
    (unwind-protect
        (progn
          ;; Recreate to apply the temporary directory, just as after saving.
          (kill-buffer notes)
          (setq notes (my/notes-create))
          (with-current-buffer notes
            (insert "* Saved note\n")
            (cl-letf (((symbol-function 'read-file-name)
                       (lambda (&rest _)
                         (should (equal default-directory
                                        (file-name-as-directory directory)))
                         target)))
              (save-buffer))
            (should (equal buffer-file-name target))
            (should (file-exists-p target))
            (should-not (buffer-modified-p)))
          (should-not (eq notes (my/notes-create)))
          (with-temp-buffer
            (insert-file-contents target)
            (should (equal (buffer-string) "* Saved note\n"))))
      (when (buffer-live-p notes) (kill-buffer notes))
      (when (get-buffer "*notes*") (kill-buffer "*notes*"))
      (delete-directory directory t))))

(ert-run-tests-batch-and-exit)
