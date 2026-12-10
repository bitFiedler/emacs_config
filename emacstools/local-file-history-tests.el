;;; local-file-history-tests.el --- Isolated recovery tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'package)
(package-initialize)
(load (expand-file-name "local-file-history.el" (file-name-directory (or load-file-name buffer-file-name))) nil t)

(defmacro lfh-test-store (&rest body)
  (declare (indent 0))
  `(let* ((temporary (make-temp-file "lfh-ert-" t))
          (local-file-history-directory (expand-file-name "history/" temporary))
          (local-file-history--process nil)
          (local-file-history--worker-settings nil)
          (local-file-history--input "")
          (local-file-history--callbacks (make-hash-table :test #'equal))
          (local-file-history--last-error nil)
          (local-file-history-mode nil)
          (local-file-history-external-monitoring 'off))
     (unwind-protect (progn ,@body)
       (when (process-live-p local-file-history--process)
         (let ((process local-file-history--process))
           (setq local-file-history--process nil)
           (delete-process process)))
       (delete-directory temporary t))))

(defun lfh-test-wait (predicate)
  (let ((deadline (+ (float-time) 10)))
    (while (and (not (funcall predicate)) (< (float-time) deadline))
      (accept-process-output local-file-history--process 0.05))
    (should (funcall predicate))))

(ert-deftest local-file-history-staging-tolerates-consumed-jobs ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-source-test" t)
     (setq buffer-file-name (expand-file-name "source.txt" temporary))
     (insert "recoverable text")
     (let* ((directory (expand-file-name "jobs/" local-file-history-directory))
            (consumed (expand-file-name "consumed.data" directory))
            (attributes-function (symbol-function 'file-attributes)))
       (make-directory directory t)
       (with-temp-file consumed (insert "old job"))
       (cl-letf (((symbol-function 'file-attributes)
                  (lambda (file &rest args)
                    (if (equal file consumed)
                        (progn (when (file-exists-p consumed) (delete-file consumed)) nil)
                      (apply attributes-function file args)))))
         (let ((id (local-file-history--stage "draft" nil nil)))
           (should (file-exists-p (expand-file-name (concat id ".json") directory)))))))))

(ert-deftest local-file-history-missing-disk-source-has-clear-error ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-source-test" t)
     (setq buffer-file-name (expand-file-name "missing.txt" temporary))
     (should (string-match-p
              "source file disappeared"
              (condition-case error
                  (progn (local-file-history--stage "baseline" nil t) "no error")
                (error (error-message-string error))))))))

(ert-deftest local-file-history-draft-serialization-is-lossless ()
  (dolist (text (list "λ → 日本語 🚀\r\n\r\0no final newline"
                      "literal \eRff; and \e\e"
                      (concat "raw" (unibyte-string 195 167 255) "\r\n")
                      (unibyte-string 195 167 255 0 13 10)))
    (let* ((expected (if (multibyte-string-p text) text (string-to-multibyte text)))
           (roundtrip (local-file-history--decode (local-file-history--encode text))))
      (should (equal roundtrip expected)))))

(ert-deftest local-file-history-real-worker-durable-draft-checkout ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-source-test" t)
     (setq buffer-file-name (expand-file-name "source.py" temporary))
     (insert "before\r\nλ" (unibyte-string 195 167 255 0))
     (let ((expected (buffer-string)) capture done)
       (local-file-history--capture "checkpoint" "test" (lambda (result) (setq capture result)))
       (lfh-test-wait (lambda () capture))
       (should (plist-get capture :durable))
       (local-file-history--checkout
        (plist-get capture :revision)
        (lambda (buffer row)
          (should (equal (with-current-buffer buffer (buffer-string)) expected))
          (should (equal (plist-get row :representation) "draft"))
          (should (with-current-buffer buffer buffer-read-only))
          (kill-buffer buffer) (setq done t)))
       (lfh-test-wait (lambda () done))))))

(ert-deftest local-file-history-baseline-and-continuous-c-k ()
  (lfh-test-store
   (let* ((file (expand-file-name "deletions.txt" temporary))
          (original (apply #'concat (make-list 30 "line that must remain recoverable\n")))
          (local-file-history-mode t) (kill-ring nil) result)
     (with-temp-file file (insert original))
     (with-temp-buffer
       (rename-buffer "lfh-source-test" t)
       (setq buffer-file-name file)
       (insert-file-contents file)
       (set-buffer-modified-p nil)
       (local-file-history--enroll)
       (goto-char (point-min))
       (dotimes (_ 8) (kill-line 1))
       (setq local-file-history--last-capture (- (float-time) 6))
       (local-file-history--poll)
       (local-file-history--request
        "list" (list :path file) (lambda (value error) (should-not error) (setq result value)))
       (lfh-test-wait (lambda () result))
       (should (>= (length (plist-get result :revisions)) 3))
       (let ((baseline (cl-find "baseline" (plist-get result :revisions) :key (lambda (r) (plist-get r :event)) :test #'equal)) done)
         (should baseline)
         (local-file-history--checkout baseline
                                       (lambda (buffer _)
                                         (should (equal original (with-current-buffer buffer (buffer-string))))
                                         (kill-buffer buffer) (setq done t)))
         (lfh-test-wait (lambda () done)))
       (should local-file-history--tick)))))

(ert-deftest local-file-history-whole-restore-is-one-undo-step ()
  (with-temp-buffer
    (buffer-enable-undo)
    (insert "working text\n")
    (setq buffer-undo-list nil)
    (let ((source (current-buffer)))
      (cl-letf (((symbol-function 'local-file-history--capture)
                 (lambda (_event _label callback &rest _) (funcall callback '(:durable t)))))
        (local-file-history--apply-text "historical text\n" source (buffer-chars-modified-tick))
        (should (equal (buffer-string) "historical text\n"))
        (undo-only 1)
        (should (equal (buffer-string) "working text\n"))))))

(ert-deftest local-file-history-marked-hunks-atomic-and-undoable ()
  (with-temp-buffer
    (buffer-enable-undo)
    (insert "a\nnew\nz\n")
    (setq buffer-undo-list nil)
    (let ((hunks '((:start 2 :end 6 :expected "new\n" :replacement "old\n")
                   (:start 6 :end 8 :expected "z\n" :replacement "tail\n"))))
      (cl-letf (((symbol-function 'local-file-history--capture)
                 (lambda (_event _label callback &rest _) (funcall callback '(:durable t)))))
        (local-file-history--apply-hunks hunks (current-buffer) (buffer-chars-modified-tick))
        (should (equal (buffer-string) "a\nold\ntail\n"))
        (undo-only 1)
        (should (equal (buffer-string) "a\nnew\nz\n"))))))

(ert-deftest local-file-history-rejects-overlap-and-stale-batches ()
  (with-temp-buffer
    (buffer-enable-undo) (insert "abcdef")
    (let ((original (buffer-string)))
      (should-error (local-file-history--validate-hunks
                     '((:start 0 :end 3 :expected "abc" :replacement "x")
                       (:start 2 :end 4 :expected "cd" :replacement "y"))) :type 'user-error)
      (should-error (local-file-history--validate-hunks
                     '((:start 0 :end 3 :expected "wrong" :replacement "x"))) :type 'user-error)
      (should (equal original (buffer-string))))))

(ert-deftest local-file-history-edit-during-safety-checkpoint-cancels-restore ()
  (with-temp-buffer
    (buffer-enable-undo) (insert "work")
    (let (callback)
      (cl-letf (((symbol-function 'local-file-history--capture)
                 (lambda (_event _label cb &rest _) (setq callback cb))))
        (local-file-history--apply-text "history" (current-buffer) (buffer-chars-modified-tick))
        (insert " new edit")
        (should-error (funcall callback '(:durable t)) :type 'user-error)
        (should (equal (buffer-string) "work new edit"))))))

(ert-deftest local-file-history-failed-checkpoint-never-applies-recovery ()
  (with-temp-buffer
    (buffer-enable-undo) (insert "work")
    (cl-letf (((symbol-function 'local-file-history--capture) (lambda (&rest _) nil)))
      (local-file-history--apply-text "history" (current-buffer) (buffer-chars-modified-tick))
      (should (equal (buffer-string) "work")))))

(ert-deftest local-file-history-eligibility-excludes-remote-encrypted-and-store ()
  (lfh-test-store
   (with-temp-buffer
     (dolist (file (list "/ssh:host:/source.py" "/tmp/secret.gpg"
                         (expand-file-name "own.py" local-file-history-directory)))
       (rename-buffer "lfh-source-test" t)
       (setq buffer-file-name file)
       (should-not (local-file-history--eligible-p)))
     (rename-buffer "lfh-source-test" t)
     (setq buffer-file-name (expand-file-name "valid.log" temporary))
     (insert (unibyte-string 0 255))
     (should (local-file-history--eligible-p)))))

(ert-deftest local-file-history-read-only-management-and-helm-private-keys ()
  (with-temp-buffer
    (local-file-history-management-mode)
    (should buffer-read-only)
    (should (eq (lookup-key (current-local-map) (kbd "q")) #'quit-window)))
  (require 'helm)
  (let ((original-space (lookup-key helm-map (kbd "SPC"))) captured-map)
    (cl-letf (((symbol-function 'local-file-history--helm-p) (lambda () t))
              ((symbol-function 'helm-make-source)
               (lambda (_name _class &rest options)
                 (setq captured-map (plist-get options :keymap)) 'source))
              ((symbol-function 'helm) (lambda (&rest _) nil)))
      (local-file-history--region-picker '(:changes ((:line 1 :end_line 1 :replacement "old")) :skipped 0)
                                         (current-buffer) (buffer-chars-modified-tick))
      (should (eq (lookup-key captured-map (kbd "SPC")) #'helm-toggle-visible-mark))
      (should (commandp (lookup-key captured-map (kbd "a"))))
      (should (lookup-key captured-map (kbd "C-q")))
      (should (equal original-space (lookup-key helm-map (kbd "SPC")))))))

(ert-deftest local-file-history-timers-and-hooks-are-idempotent ()
  (let ((local-file-history-mode nil) (local-file-history--timer nil)
        (find-file-hook nil) (before-save-hook nil) (after-save-hook nil)
        (vundo-pre-enter-hook nil) (vundo-post-exit-hook nil))
    (cl-letf (((symbol-function 'buffer-list) (lambda () nil)))
      (unwind-protect
          (progn
            (local-file-history-mode 1)
            (let ((old local-file-history--timer))
              (local-file-history-mode 1)
              (should-not (memq old timer-list)))
            (should (= 1 (cl-count #'local-file-history--enroll find-file-hook)))
            (local-file-history-mode -1)
            (should-not local-file-history--timer)
            (should-not find-file-hook))
        (local-file-history-mode -1)))))

(ert-deftest local-file-history-unibyte-buffer-roundtrip ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-binary-source" t)
     (set-buffer-multibyte nil)
     (setq buffer-file-name (expand-file-name "binary.log" temporary))
     (insert (unibyte-string 195 167 255 0 13 10))
     (let ((original (buffer-string)) capture done)
       (local-file-history--capture "checkpoint" nil (lambda (result) (setq capture result)))
       (lfh-test-wait (lambda () capture))
       (local-file-history--checkout
        (plist-get capture :revision)
        (lambda (buffer _)
          (with-current-buffer buffer
            (should-not enable-multibyte-characters)
            (should (equal original (buffer-string))))
          (kill-buffer buffer) (setq done t)))
       (lfh-test-wait (lambda () done))))))

(ert-deftest local-file-history-staged-job-survives-before-worker-starts ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-recovery-source" t)
     (setq buffer-file-name (expand-file-name "survives.txt" temporary))
     (insert "ready for recovery")
     (let ((job (local-file-history--stage "draft" nil nil)) result)
       (should-not local-file-history--process)
       (local-file-history--request "list" (list :path buffer-file-name)
                                    (lambda (value error) (should-not error) (setq result value)))
       (lfh-test-wait (lambda () result))
       (should (equal (plist-get (car (plist-get result :revisions)) :id) job))))))

(ert-deftest local-file-history-config-prefix-and-no-eager-worker ()
  (lfh-test-store
   (let ((user-emacs-directory (file-name-as-directory temporary))
         (global-map (copy-keymap global-map))
         (find-file-hook nil) (before-save-hook nil) (after-save-hook nil)
         (local-file-history--timer nil))
     (unwind-protect
         (progn
           (load (expand-file-name "local-file-history-config.el" local-file-history--module-directory) nil t)
           (should (eq (lookup-key global-map (kbd "C-c h h")) #'local-file-history))
           (should (eq (lookup-key global-map (kbd "C-c h s")) #'local-file-history-snapshot))
           (should-not local-file-history--process)
           (should local-file-history-mode))
       (local-file-history-mode -1)))))

(ert-deftest local-file-history-source-views-fontify-without-running-mode-hooks ()
  (let ((hook-ran nil)
        (emacs-lisp-mode-hook (list (lambda () (setq hook-ran t)))))
    (with-temp-buffer
      (insert "(message \"text\")\n")
      (local-file-history--prepare-source-view nil "/tmp/example.el")
      (should (eq major-mode 'emacs-lisp-mode))
      (should-not hook-ran)
      (should-not delayed-mode-hooks)
      (should-not buffer-file-name)
      (should buffer-read-only)
      (should-not (buffer-modified-p))
      (goto-char (point-min)) (search-forward "text")
      (should (eq (get-text-property (1- (point)) 'face) 'font-lock-string-face)))))

(ert-deftest local-file-history-hunk-ediff-uses-source-language-in-both-copies ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (let ((source (current-buffer))
          (local-file-history-diff-function
           (lambda (old current)
             (unwind-protect
                 (dolist (buffer (list old current))
                   (with-current-buffer buffer
                     (should (eq major-mode 'emacs-lisp-mode))
                     (should buffer-read-only)
                     (goto-char (point-min)) (search-forward "defun")
                     (should (eq (get-text-property (1- (point)) 'face) 'font-lock-keyword-face))))
               (kill-buffer old) (kill-buffer current)))))
      (local-file-history--compare-hunk
       '(:expected "(defun current () nil)" :replacement "(defun historical () t)") source))))

(ert-deftest local-file-history-unified-preview-fontifies-language-and-diff ()
  (with-temp-buffer
    (setq buffer-file-name "/tmp/lfh-example.el")
    (let ((source (current-buffer)) (hook-ran nil)
          (emacs-lisp-mode-hook (list (lambda () (setq hook-ran t)))))
      (unwind-protect
          (progn
            (local-file-history--preview-hunk
             '(:diff "--- current\n+++ historical\n@@ -1 +1 @@\n-(defun old () nil)\n+(defun new () t)\n") source)
            (with-current-buffer "*Local History Change*"
              (should (eq major-mode 'diff-mode))
              (should (eq diff-font-lock-syntax 'hunk-only))
              (should (string-match-p "lfh-example.el" (buffer-string)))
              (goto-char (point-min)) (search-forward "defun")
              (should (cl-some (lambda (overlay)
                                 (let ((face (overlay-get overlay 'face)))
                                   (or (eq face 'font-lock-keyword-face)
                                       (memq 'font-lock-keyword-face (and (listp face) face)))))
                               (overlays-at (1- (point)))))
              (should buffer-read-only))
            (should-not hook-ran))
        (when (get-buffer "*Local History Change*")
          (kill-buffer "*Local History Change*"))))))

(ert-deftest lfh-ineligible-capture-identifies-buffer-file-event-and-reason ()
  (with-temp-buffer
    (rename-buffer "lfh-private-test")
    (setq buffer-file-name "/tmp/private.gpg")
    (let ((local-file-history-excluded-paths '("\\.gpg\\'")))
      (let ((message (condition-case error
                         (local-file-history--stage "draft" nil nil)
                       (error (error-message-string error)))))
        (should (string-match-p "lfh-private-test" message))
        (should (string-match-p "/tmp/private.gpg" message))
        (should (string-match-p "draft" message))
        (should (string-match-p "exclusion" message))))))

(ert-deftest local-file-history-images-are-never-captured ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-image-test" t)
     (dolist (name '("plot.png" "PHOTO.JPG" "icon.svg" "photo.avif"))
       (setq buffer-file-name (expand-file-name name temporary))
       (should-not (local-file-history--eligible-p))
       (local-file-history--enroll)
       (should-not local-file-history--enrolled)
       (should-error (local-file-history--stage "draft" nil nil)))
     ;; A previously enrolled image is skipped silently after reloading too.
     (let ((local-file-history--enrolled t))
       (local-file-history--capture "draft" nil nil nil t)
       (should-not local-file-history--last-error)
       (should-not (file-exists-p local-file-history-directory)))
     (setq buffer-file-name (expand-file-name "no-extension" temporary)
           major-mode 'image-mode)
     (should-not (local-file-history--eligible-p)))))

(ert-deftest local-file-history-staging-warning-identifies-rejected-capture ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-limit-test" t)
     (setq buffer-file-name (expand-file-name "source.txt" temporary))
     (insert "snapshot")
     (dolist (limits '((0 100000) (128 0)))
       (let ((local-file-history-max-pending-jobs (car limits))
             (local-file-history-max-staging-bytes (cadr limits)))
         (local-file-history--capture "before-delete")
         (dolist (text (list buffer-file-name (buffer-name) "before-delete"
                             "queued-jobs=" "incoming-bytes=" "byte-limit="
                             "this capture was not staged"))
           (should (string-match-p (regexp-quote text) local-file-history--last-error)))
         (should-not (directory-files (expand-file-name "jobs/" local-file-history-directory)
                                      nil "\\.json\\'")))))))

(ert-deftest local-file-history-read-only-capture-is-configurable ()
  (lfh-test-store
   (with-temp-buffer
     (rename-buffer "lfh-read-only-test" t)
     (setq buffer-file-name (expand-file-name "build.log" temporary))
     (write-region "output" nil buffer-file-name nil 'silent)
     (let ((local-file-history-capture-read-only nil))
       (setq buffer-read-only t)
       (should-not (local-file-history--eligible-p))
       ;; Also handles a buffer enrolled before read-only mode was enabled.
       (setq local-file-history--enrolled t)
       (local-file-history--capture "external" nil nil t t)
       (should-not local-file-history--last-error)
       (should-not (file-exists-p local-file-history-directory))
       (setq buffer-read-only nil)
       (cl-letf (((symbol-function 'file-writable-p) (lambda (_) nil)))
         (should-not (local-file-history--eligible-p)))
       (should (local-file-history--eligible-p)))
     (let ((local-file-history-capture-read-only t))
       (setq buffer-read-only t)
       (cl-letf (((symbol-function 'file-writable-p) (lambda (_) nil)))
         (should (local-file-history--eligible-p)))))))

(ert-run-tests-batch-and-exit)
