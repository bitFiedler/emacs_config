;;; local-file-history.el --- Durable local editing snapshots -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'subr-x)
(require 'project)
(require 'button)

(defgroup local-file-history nil "Local zstd file and draft history." :group 'files)
(defcustom local-file-history-directory (expand-file-name "local-file-history/" user-emacs-directory)
  "Device-local private store; do not put this on a network share." :type 'directory)
(defcustom local-file-history-max-file-size (* 20 1024 1024)
  "Maximum snapshot payload bytes; nil means no capture size limit." :type '(choice integer (const nil)))
(defcustom local-file-history-idle-delay 30 "Seconds of idle time before a draft checkpoint." :type 'number)
(defcustom local-file-history-max-checkpoint-interval 5
  "Maximum seconds between draft checkpoints during continuous editing." :type 'number)
(defcustom local-file-history-before-delete-interval 2
  "Minimum seconds between snapshots before deleting text." :type 'number)
(defcustom local-file-history-capture-read-only t
  "Whether to capture read-only buffers and existing non-writable files.
When nil, automatic capture skips these, including external file changes.
Existing revisions and already staged jobs are retained."
  :type 'boolean)
(defcustom local-file-history-draft-checkpoints t "Record unsaved editing states." :type 'boolean)
(defcustom local-file-history-external-monitoring 'enrolled-files
  "Watch only files enrolled through visiting/editing." :type '(choice (const enrolled-files) (const off)))
(defcustom local-file-history-excluded-paths '("\\.gpg\\'" "\\.age\\'")
  "Regular expressions for sensitive paths that must not be captured." :type '(repeat regexp))
(defcustom local-file-history-zstd-program "zstd" "zstd executable; no fallback compression." :type 'string)
(defcustom local-file-history-compression-level 3 "zstd compression level." :type 'integer)
(defcustom local-file-history-max-pending-jobs 256 "Maximum ready jobs queued by this UI." :type 'integer)
(defcustom local-file-history-max-staging-bytes (* 200 1024 1024) "Maximum staged payload bytes." :type 'integer)
(defcustom local-file-history-picker 'auto "History picker backend." :type '(choice (const auto) (const helm) (const builtin)))
(defcustom local-file-history-use-icons t "Use Nerd Icons with text labels." :type 'boolean)
(defcustom local-file-history-diff-function #'local-file-history-ediff
  "Function called with two temporary buffers for comparison." :type 'function)
(defcustom local-file-history-syntax-highlighting t
  "Fontify snapshot comparisons with their source language and diff previews.
Temporary snapshots remain read-only and never run source major-mode hooks."
  :type 'boolean)
(defcustom local-file-history-retention-days 30 "Retention used by cleanup previews." :type 'integer)
(defcustom local-file-history-retention-basis 'active-editing-days
  "Retention basis for cleanup." :type '(choice (const active-editing-days) (const calendar-days)))
(defcustom local-file-history-max-revisions 200 "Unpinned per-file revision budget." :type 'integer)
(defcustom local-file-history-max-storage-bytes (* 1024 1024 1024) "Soft compressed-object budget." :type 'integer)
(defcustom local-file-history-keep-newest 2 "Newest valid revisions protected per file; minimum two." :type 'integer)
(defcustom local-file-history-query-limit 500 "Maximum revisions per history/region query; partial results are labeled." :type 'integer)

(defconst local-file-history--module-directory
  (file-name-directory (or load-file-name buffer-file-name)))
(defvar local-file-history--process nil)
(defvar local-file-history--worker-settings nil)
(defvar local-file-history--callbacks (make-hash-table :test #'equal))
(defvar local-file-history--sequence 0)
(defvar local-file-history--input "")
(defvar local-file-history--timer nil)
(defvar local-file-history--last-error nil)
(defvar local-file-history--vundo-paused (make-hash-table :test #'eq :weakness 'key))
(defvar-local local-file-history--tick nil)
(defvar-local local-file-history--dirty-since nil)
(defvar-local local-file-history--last-edit 0)
(defvar-local local-file-history--last-capture 0)
(defvar-local local-file-history--last-delete 0)
(defvar-local local-file-history--watch nil)
(defvar-local local-file-history--enrolled nil)
(defvar local-file-history-mode nil)
(defvar local-file-history--scan-token 0)
(defvar local-file-history--scan-pending nil)
(defvar local-file-history--inhibit-capture nil)
(declare-function helm "helm" (&rest args))
(declare-function helm-make-source "helm-source" (name class &rest args))
(declare-function helm-marked-candidates "helm" ())
(declare-function helm-exit-and-execute-action "helm" (action))
(declare-function helm-toggle-visible-mark "helm" (&optional arg))
(declare-function nerd-icons-codicon "nerd-icons")
(declare-function file-notify-add-watch "filenotify")
(declare-function file-notify-rm-watch "filenotify")
(defvar helm-map)
(defvar vundo--orig-buffer)

(defun local-file-history--fail (error)
  "Report ERROR without preventing normal editing or saving."
  (let ((text (if (stringp error) error (error-message-string error))))
    (unless (equal text local-file-history--last-error)
      (setq local-file-history--last-error text)
      (display-warning 'local-file-history (concat text "; see M-x local-file-history-manage")))))

(defun local-file-history--ineligibility-reason ()
  "Return the reason this buffer cannot be captured, or nil if eligible."
  (condition-case error
      (cond
       ((null buffer-file-name) "buffer is not visiting a file")
       ((file-remote-p buffer-file-name) "remote file")
       ((and (not local-file-history-capture-read-only)
             (or buffer-read-only
                 (and (file-exists-p buffer-file-name)
                      (not (file-writable-p buffer-file-name)))))
        "read-only capture is disabled")
       ((or (derived-mode-p 'image-mode)
            (let ((case-fold-search t))
              (string-match-p
               "\\.\\(?:png\\|jpe?g\\|gif\\|webp\\|svgz?\\|bmp\\|tiff?\\|ico\\|avif\\|heic\\|heif\\|jxl\\|pbm\\|pgm\\|ppm\\|pnm\\|xbm\\|xpm\\)\\'"
               buffer-file-name))) "image files are not supported")
       ((and (file-exists-p buffer-file-name)
             (not (file-regular-p buffer-file-name))) "not a regular file")
       ((minibufferp) "minibuffer")
       ((or (string-prefix-p " " (buffer-name))
            (string-prefix-p "*" (buffer-name))) "internal buffer name")
       ((bound-and-true-p epa-file-encrypt-to) "encrypted buffer")
       ((string-prefix-p
         (file-name-as-directory (file-truename local-file-history-directory))
         (file-truename buffer-file-name)) "file is inside the history store")
       ((cl-find-if (lambda (pattern) (string-match-p pattern buffer-file-name))
                    local-file-history-excluded-paths)
        (format "path matches exclusion %S"
                (cl-find-if (lambda (pattern) (string-match-p pattern buffer-file-name))
                            local-file-history-excluded-paths)))
       ((and local-file-history-max-file-size
             (> (buffer-size) local-file-history-max-file-size))
        (format "buffer size %d exceeds capture limit %d"
                (buffer-size) local-file-history-max-file-size)))
    (error (format "eligibility check failed: %s" (error-message-string error)))))

(defun local-file-history--eligible-p ()
  "Whether this is an eligible local editing buffer."
  (null (local-file-history--ineligibility-reason)))

(defun local-file-history--path () (file-truename buffer-file-name))
(defun local-file-history--project ()
  (let ((project (project-current nil)))
    (expand-file-name (if project (project-root project) default-directory))))

(defun local-file-history--encode (text)
  "Serialize TEXT losslessly, including Emacs raw-byte characters and CRs.
LFH1 uses UTF-8 Unix plus ESC ESC for literal ESC and ESC Rxx; for raw bytes."
  (unless (multibyte-string-p text) (setq text (string-to-multibyte text)))
  (encode-coding-string
   (concat "LFH1\n"
           (replace-regexp-in-string
            (concat "[\e" (string #x3fff80) "-" (string #x3fffff) "]")
            (lambda (match)
              (let ((c (aref match 0)))
                (if (= c 27) "\e\e" (format "\eR%02x;" (- c #x3fff00)))))
            text t t))
   'utf-8-unix))

(defun local-file-history--decode (bytes)
  "Decode an LFH1 draft BYTES without interpreting source coding/EOLs."
  (unless (string-prefix-p "LFH1\n" bytes) (error "Unsupported draft encoding"))
  (let ((text (decode-coding-string (substring bytes 5) 'utf-8-unix)))
    (replace-regexp-in-string
     "\e\\(?:\e\\|R[0-9a-f][0-9a-f];\\)"
     (lambda (match)
       (if (equal match "\e\e") "\e"
         (string (+ #x3fff00 (string-to-number (substring match 2 4) 16)))))
     text t t)))

(defun local-file-history--filter (_process chunk)
  (setq local-file-history--input (concat local-file-history--input chunk))
  (let (end)
    (while (setq end (string-match "\n" local-file-history--input))
      (let* ((line (substring local-file-history--input 0 end))
             (_ (setq local-file-history--input (substring local-file-history--input (1+ end))))
             (reply (json-parse-string line :object-type 'plist :array-type 'list
                                       :null-object nil :false-object nil))
             (callback (gethash (plist-get reply :id) local-file-history--callbacks)))
        (remhash (plist-get reply :id) local-file-history--callbacks)
        (when callback
          (condition-case error (funcall callback (plist-get reply :result) (plist-get reply :error))
            (error (local-file-history--fail error))))))))

(defun local-file-history--sentinel (process event)
  (when (and (eq process local-file-history--process) (not (process-live-p process)))
    (setq local-file-history--process nil)
    (let ((callbacks local-file-history--callbacks))
      (setq local-file-history--callbacks (make-hash-table :test #'equal))
      (maphash (lambda (_ callback)
                 (condition-case nil (funcall callback nil "History worker exited; staged captures retained")
                   (error nil))) callbacks))
    (local-file-history--fail (concat "History worker " (string-trim event)))))

(defun local-file-history--worker ()
  "Start one lazy worker; restart only on an explicit command after failure."
  (when (and (process-live-p local-file-history--process)
             (not (equal (car local-file-history--worker-settings)
                         (expand-file-name local-file-history-directory))))
    (error "History directory changed; run local-file-history-restart first"))
  (unless (process-live-p local-file-history--process)
    (let ((python (executable-find "python3"))
          (zstd (executable-find local-file-history-zstd-program)))
      (unless python (error "python3 is required for local-file-history"))
      (unless zstd (error "zstd is missing; ordinary backups/autosave remain enabled"))
      (setq local-file-history--input ""
            local-file-history--worker-settings
            (list (expand-file-name local-file-history-directory) zstd
                  local-file-history-compression-level local-file-history-max-file-size)
            local-file-history--process
            (make-process :name "local-file-history" :buffer nil
                          :stderr (get-buffer-create " *local-file-history worker log*")
                          :coding '(utf-8-unix . utf-8-unix) :connection-type 'pipe :noquery t
                          :command (list python (expand-file-name "local-file-history-worker.py" local-file-history--module-directory)
                                         "--store" (expand-file-name local-file-history-directory)
                                         "--zstd" zstd "--level" (number-to-string local-file-history-compression-level)
                                         "--max-size" (number-to-string (or local-file-history-max-file-size 0)))
                          :filter #'local-file-history--filter :sentinel #'local-file-history--sentinel)))))

(defun local-file-history--request (op params callback &optional automatic)
  "Send OP/PARAMS asynchronously; CALLBACK receives result and error string."
  (condition-case error
      (progn
        (when (and automatic local-file-history--last-error
                   (not (process-live-p local-file-history--process)))
          (error "History worker stopped; use M-x local-file-history-restart"))
        (local-file-history--worker)
        (let ((id (format "%s-%s" (emacs-pid) (cl-incf local-file-history--sequence))))
          (puthash id callback local-file-history--callbacks)
          (process-send-string
           local-file-history--process
           (concat (json-serialize (list :version 1 :id id :op op :params (or params (list)))
                                   :null-object nil :false-object :json-false) "\n"))))
    (error (funcall callback nil (error-message-string error)))))

(defun local-file-history--write-bytes (file bytes)
  (let ((coding-system-for-write 'no-conversion) (write-region-inhibit-fsync nil))
    (with-temp-buffer (set-buffer-multibyte nil) (insert bytes)
                      (write-region (point-min) (point-max) file nil 'silent)))
  (set-file-modes file #o600))

(defun local-file-history--stage (event label disk)
  "Freeze a complete capture; return immutable job ID. Caller owns errors."
  (when-let* ((reason (local-file-history--ineligibility-reason)))
    (error "Buffer is not eligible for local history: buffer=%S file=%S event=%S: %s"
           (buffer-name) buffer-file-name event reason))
  (let* ((directory (expand-file-name "jobs/" local-file-history-directory))
         (path (local-file-history--path))
         (id (substring (secure-hash 'sha256 (format "%s%s%s%s" (emacs-pid) (float-time) (random) path)) 0 32))
         (data (expand-file-name (concat id ".data") directory))
         (meta (expand-file-name (concat id ".json") directory))
         (part (concat meta ".part"))
         (disk-size (when disk
                      (let ((attributes (file-attributes buffer-file-name)))
                        (unless attributes
                          (error "History source file disappeared before capture: %s" buffer-file-name))
                        (file-attribute-size attributes))))
         (bytes (unless disk (save-restriction (widen)
					       (local-file-history--encode (buffer-substring-no-properties (point-min) (point-max)))))))
    (when (file-remote-p local-file-history-directory)
      (error "History store must be a local filesystem directory"))
    (make-directory directory t)
    (set-file-modes (expand-file-name local-file-history-directory) #o700)
    (set-file-modes directory #o700)
    (let* ((files (directory-files directory t "\\.\\(?:data\\|json\\)\\'"))
           ;; The worker can consume a ready job after directory-files returns.
           ;; A vanished entry contributes no bytes to the remaining queue.
           (size (cl-loop for file in files
                          for attributes = (file-attributes file)
                          when attributes sum (file-attribute-size attributes))))
      (let ((jobs (length (directory-files directory nil "\\.json\\'")))
            (incoming (if disk disk-size (length bytes))))
        (when (or (>= jobs local-file-history-max-pending-jobs)
                  (> (+ size incoming) local-file-history-max-staging-bytes))
          (error (concat "History staging limit reached: file=%S buffer=%S event=%S "
                         "representation=%s; queued-jobs=%d/%d staged-bytes=%d "
                         "incoming-bytes=%d byte-limit=%d store=%S; "
                         "existing captures retained; this capture was not staged")
                 path (buffer-name) event (if disk "disk" "draft")
                 jobs local-file-history-max-pending-jobs size incoming
                 local-file-history-max-staging-bytes local-file-history-directory))))
    (when (and local-file-history-max-file-size
               (> (if disk disk-size (length bytes))
                  local-file-history-max-file-size))
      (error "History capture exceeds the configured payload size limit"))
    (if disk
        (progn (copy-file buffer-file-name data nil) (set-file-modes data #o600))
      (local-file-history--write-bytes data bytes))
    (local-file-history--write-bytes
     part (encode-coding-string
           (json-serialize
            (list :version 1 :id id :path path :visited (expand-file-name buffer-file-name)
                  :project (local-file-history--project) :created (float-time)
                  :day (format-time-string "%Y-%m-%d") :event event :label (or label "")
                  :representation (if disk "disk" "draft")
                  :coding (symbol-name (or buffer-file-coding-system 'utf-8-unix))
                  :mode (file-modes buffer-file-name) :multibyte (if enable-multibyte-characters 1 0))
            :null-object nil :false-object :json-false) 'utf-8-unix))
    (rename-file part meta)
    id))

(defun local-file-history--capture (event &optional label callback disk automatic)
  "Stage then commit EVENT. CALLBACK runs only after a durable acknowledgement."
  (unless (and automatic (not (local-file-history--eligible-p)))
    (condition-case error
      (let ((job (local-file-history--stage event label disk)))
        (unless disk
          (setq local-file-history--tick (buffer-chars-modified-tick)
                local-file-history--last-capture (float-time) local-file-history--dirty-since nil))
        (local-file-history--request
         "ingest" (list :job job)
         (lambda (result failure)
           (if failure (local-file-history--fail failure)
             (when callback (funcall callback result)))) automatic))
    (error (local-file-history--fail error)))))

(defun local-file-history--before-change (begin end)
  (when (and local-file-history-mode local-file-history--enrolled
             (not local-file-history--inhibit-capture)
             (not (gethash (current-buffer) local-file-history--vundo-paused))
             (not (equal local-file-history--tick (buffer-chars-modified-tick)))
             (or (> (- end begin) 4096)
                 (and (> end begin)
                      (>= (- (float-time) local-file-history--last-delete)
                          local-file-history-before-delete-interval))))
    (setq local-file-history--last-delete (float-time))
    (local-file-history--capture "before-delete" nil nil nil t)))

(defun local-file-history--after-change (&rest _)
  (when local-file-history--enrolled
    (setq local-file-history--last-edit (float-time))
    (unless local-file-history--dirty-since
      (setq local-file-history--dirty-since local-file-history--last-edit))))

(defun local-file-history--before-save ()
  (when (and local-file-history-mode (local-file-history--eligible-p)
             (file-exists-p buffer-file-name))
    (local-file-history--capture "pre-save" nil nil t t)))
(defun local-file-history--after-save ()
  (when (and local-file-history-mode (local-file-history--eligible-p))
    (local-file-history--capture "saved" nil nil t t)
    (local-file-history--capture "draft" nil nil nil t)))

(defun local-file-history--on-kill ()
  (when (and local-file-history-mode local-file-history--enrolled (buffer-modified-p))
    (local-file-history--capture "buffer-close" nil nil nil t))
  (local-file-history--remove-watch))

(defun local-file-history--remove-watch ()
  (when local-file-history--watch
    (ignore-errors (file-notify-rm-watch local-file-history--watch))
    (setq local-file-history--watch nil)))

(defun local-file-history--enroll ()
  (when (and local-file-history-mode (local-file-history--eligible-p)
             (not local-file-history--enrolled))
    (setq local-file-history--enrolled t)
    (add-hook 'before-change-functions #'local-file-history--before-change nil t)
    (add-hook 'after-change-functions #'local-file-history--after-change nil t)
    (add-hook 'kill-buffer-hook #'local-file-history--on-kill nil t)
    (when (file-exists-p buffer-file-name)
      (local-file-history--capture "baseline" nil nil t t))
    (local-file-history--capture "baseline" nil nil nil t)
    (when (and (eq local-file-history-external-monitoring 'enrolled-files)
               (require 'filenotify nil t) (file-exists-p buffer-file-name))
      (let ((buffer (current-buffer)))
        (setq local-file-history--watch
              (ignore-errors
                (file-notify-add-watch
                 buffer-file-name '(change)
                 (lambda (_event)
                   (when (buffer-live-p buffer)
                     (with-current-buffer buffer
                       (when (and local-file-history-mode (file-exists-p buffer-file-name))
                         (local-file-history--capture "external" nil nil t t))))))))))))

(defun local-file-history--poll ()
  "Checkpoint dirty buffers even while commands such as C-k keep arriving."
  (when (and local-file-history-mode local-file-history-draft-checkpoints)
    (maphash
     (lambda (source _)
       (unless (cl-some (lambda (buffer)
                          (with-current-buffer buffer
                            (and (derived-mode-p 'vundo-mode)
                                 (boundp 'vundo--orig-buffer)
                                 (eq vundo--orig-buffer source))))
                        (buffer-list))
         (remhash source local-file-history--vundo-paused)))
     local-file-history--vundo-paused)
    (let ((now (float-time)) (captured 0))
      (dolist (buffer (buffer-list))
        (with-current-buffer buffer
          (when (and (< captured 2) local-file-history--enrolled
                     local-file-history--dirty-since
                     (not (gethash buffer local-file-history--vundo-paused))
                     (or (>= (- now local-file-history--last-edit) local-file-history-idle-delay)
                         (>= (- now local-file-history--last-capture) local-file-history-max-checkpoint-interval)))
            (cl-incf captured)
            (local-file-history--capture "draft" nil nil nil t)))))))

(defun local-file-history--vundo-enter () (puthash (current-buffer) t local-file-history--vundo-paused))
(defun local-file-history--vundo-exit ()
  (when-let* ((source (and (boundp 'vundo--orig-buffer) vundo--orig-buffer)))
    (remhash source local-file-history--vundo-paused)
    (when (buffer-live-p source)
      (with-current-buffer source
        (when local-file-history--enrolled
          (setq local-file-history--dirty-since (float-time)
                local-file-history--last-edit (float-time)))))))

;;;###autoload
(define-minor-mode local-file-history-mode
  "Globally record eligible local files without replacing autosave or undo."
  :global t :group 'local-file-history
  (when (timerp local-file-history--timer) (cancel-timer local-file-history--timer))
  (setq local-file-history--timer nil)
  (dolist (hook '((find-file-hook . local-file-history--enroll)
                  (before-save-hook . local-file-history--before-save)
                  (after-save-hook . local-file-history--after-save)
                  (vundo-pre-enter-hook . local-file-history--vundo-enter)
                  (vundo-post-exit-hook . local-file-history--vundo-exit)))
    (if local-file-history-mode (add-hook (car hook) (cdr hook))
      (remove-hook (car hook) (cdr hook))))
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (if local-file-history-mode (local-file-history--enroll)
        (local-file-history--remove-watch)
        (remove-hook 'before-change-functions #'local-file-history--before-change t)
        (remove-hook 'after-change-functions #'local-file-history--after-change t)
        (remove-hook 'kill-buffer-hook #'local-file-history--on-kill t)
        (setq local-file-history--enrolled nil))))
  (when local-file-history-mode
    (setq local-file-history--timer (run-with-timer 1 1 #'local-file-history--poll))))

(defun local-file-history-restart ()
  "Restart the worker deliberately and reconcile ready captures."
  (interactive)
  (when (process-live-p local-file-history--process)
    (let ((process local-file-history--process))
      (setq local-file-history--process nil)
      (delete-process process)))
  (maphash (lambda (_ callback) (funcall callback nil "History worker restarted; staged data retained")) local-file-history--callbacks)
  (clrhash local-file-history--callbacks)
  (setq local-file-history--last-error nil)
  (local-file-history--request "recover" nil
                               (lambda (result error)
                                 (if error (local-file-history--fail error)
                                   (message "History worker ready; %s pending jobs" (plist-get result :pending))))))

(defun local-file-history-snapshot (&optional label)
  "Checkpoint unsaved text now. With prefix argument, prompt for LABEL."
  (interactive (list (when current-prefix-arg (read-string "Checkpoint label: "))))
  (local-file-history--capture "checkpoint" label
                               (lambda (result) (message "Durable history checkpoint %s" (plist-get result :revision)))))

(defun local-file-history--icon (name)
  (if (and local-file-history-use-icons (require 'nerd-icons nil t))
      (condition-case nil (concat (nerd-icons-codicon name) " ") (error "")) ""))

(defun local-file-history--prepare-source-view (&optional source path)
  "Fontify this temporary snapshot using SOURCE's mode or PATH's extension.
Do not visit a file, load directory/file locals, or run editor/server hooks."
  (let ((inhibit-read-only t))
    (when local-file-history-syntax-highlighting
      (let* ((mode (if (buffer-live-p source)
                       (buffer-local-value 'major-mode source)
                     (assoc-default (or path "") auto-mode-alist #'string-match))))
        (when (consp mode) (setq mode (car mode)))
        (when (and (symbolp mode) (fboundp mode))
          (condition-case error
              (progn
                (delay-mode-hooks (funcall mode))
                (setq delayed-mode-hooks nil)
                (font-lock-mode 1)
                (font-lock-ensure))
            (error (message "History syntax highlighting unavailable: %s"
                            (error-message-string error)))))))
    (use-local-map (copy-keymap (or (current-local-map) (make-sparse-keymap))))
    (local-set-key (kbd "q") #'quit-window)
    (setq buffer-read-only t buffer-offer-save nil)
    (set-buffer-modified-p nil)))

(defun local-file-history--checkout (revision callback)
  "Load a verified REVISION into a utility buffer, then call CALLBACK."
  (local-file-history--request
   "checkout" (list :revision (if (stringp revision) revision (plist-get revision :id)))
   (lambda (result error)
     (if error (local-file-history--fail error)
       (let* ((row (plist-get result :revision)) (file (plist-get result :file))
              (buffer (generate-new-buffer " *local-file-history revision*")))
         (unwind-protect
             (with-current-buffer buffer
               (let* ((bytes (with-temp-buffer (set-buffer-multibyte nil)
                                               (insert-file-contents-literally file) (buffer-string)))
                      (draft (equal (plist-get row :representation) "draft"))
                      (coding (intern (or (plist-get row :coding) "utf-8-unix")))
                      (text (if draft (local-file-history--decode bytes)
                              (decode-coding-string bytes coding))))
                 (unless (= (or (plist-get row :multibyte) 1) 1)
                   (set-buffer-multibyte nil)
                   (setq text (encode-coding-string text 'no-conversion)))
                 (insert text)
                 (setq buffer-file-coding-system coding))
               (special-mode)
               (local-file-history--prepare-source-view nil (or (plist-get row :visited)
                                                               (plist-get row :path)))
               (funcall callback buffer row))
           (delete-file file)))))))

(defun local-file-history-ediff (old current)
  "Compare OLD and CURRENT snapshot buffers using Ediff."
  (require 'ediff)
  (let ((windows (current-window-configuration)))
    (ediff-buffers old current
                   (list (lambda ()
                           (add-hook 'ediff-after-quit-hook-internal
                                     (lambda ()
                                       (when (buffer-live-p old) (kill-buffer old))
                                       (when (buffer-live-p current) (kill-buffer current))
                                       (set-window-configuration windows)) nil t))))))

(defun local-file-history--compare-row (row source)
  (local-file-history--checkout
   row (lambda (old _row)
         (if (not (buffer-live-p source)) (kill-buffer old)
           (with-current-buffer old (local-file-history--prepare-source-view source))
           (let ((current (generate-new-buffer " *local-file-history current*")))
             (with-current-buffer current
               (insert (with-current-buffer source
                         (save-restriction (widen) (buffer-substring-no-properties (point-min) (point-max)))))
               (local-file-history--prepare-source-view source))
             (funcall local-file-history-diff-function old current))))))

(defun local-file-history--ensure-undo-capacity (bytes)
  (when (and (integerp undo-outer-limit) (> undo-outer-limit 0) (> bytes undo-outer-limit))
    (user-error "Recovery exceeds undo-outer-limit; increase that limit before applying")))

(defun local-file-history--apply-text (text source tick)
  "Apply TEXT only after a durable safety checkpoint of SOURCE at TICK."
  (when (buffer-live-p source)
    (with-current-buffer source
      (unless (= tick (buffer-chars-modified-tick)) (user-error "Buffer changed; history operation cancelled"))
      (when (or buffer-read-only (eq buffer-undo-list t)) (user-error "Restore needs a writable buffer with undo enabled"))
      (local-file-history--ensure-undo-capacity
       (+ (buffer-size) (string-bytes text)))
      (local-file-history--capture
       "before-restore" nil
       (lambda (_result)
         (when (buffer-live-p source)
           (with-current-buffer source
             (unless (= tick (buffer-chars-modified-tick)) (user-error "Buffer changed while checkpointing; restore cancelled"))
             (save-restriction
               (widen)
               (undo-boundary)
               (atomic-change-group (erase-buffer) (insert text))
               (undo-boundary))
             (message "History restored into buffer; undo with C-/; C-x C-s saves"))))))))

(defun local-file-history--restore-row (row source)
  (when (yes-or-no-p "Restore this revision into the buffer (leave unsaved)? ")
    (let ((tick (with-current-buffer source (buffer-chars-modified-tick))))
      (local-file-history--checkout
       row (lambda (old _row)
             (unwind-protect
                 (local-file-history--apply-text (with-current-buffer old (buffer-string)) source tick)
               (kill-buffer old)))))))

(defun local-file-history--row-label (row)
  (format "%s%s  %-13s %8s B  %s%s"
          (local-file-history--icon (if (string-empty-p (plist-get row :label))
                                        (if (equal (plist-get row :representation) "draft") "nf-cod-edit" "nf-cod-save") "nf-cod-tag"))
          (format-time-string "%Y-%m-%d %H:%M:%S" (plist-get row :created))
          (plist-get row :event) (plist-get row :raw_size)
          (plist-get row :label) (concat "  " (abbreviate-file-name (plist-get row :visited))
					 "  [" (substring (plist-get row :id) 0 8) "]")))

(defun local-file-history--helm-p ()
  (and (not (eq local-file-history-picker 'builtin))
       (or (require 'helm nil t)
           (when (eq local-file-history-picker 'helm) (user-error "Helm is not installed")))))

(defun local-file-history--row-source (row source project)
  (if (not project) source
    (find-file-noselect (plist-get row :visited))))

(defun local-file-history--browse (project &optional action)
  (let ((source (current-buffer)))
    (local-file-history--request
     "list" (append (if project (list :project (local-file-history--project))
                      (list :path (local-file-history--path))) (list :limit local-file-history-query-limit))
     (lambda (result error)
       (if error (local-file-history--fail error)
         (let ((candidates (mapcar (lambda (row) (cons (local-file-history--row-label row) row)) (plist-get result :revisions))))
           (unless candidates (user-error "No captured history for this scope"))
           (when (plist-get result :partial) (message "Showing newest %s of %s revisions; raise query limit for older entries" (length candidates) (plist-get result :total)))
           (if (local-file-history--helm-p)
               (helm :sources
                     (list (helm-make-source
                            (if (plist-get result :partial) "Local history (partial)" "Local history") 'helm-source-sync
                            :candidates candidates
                            :action (if action (list (cons "Restore into buffer" (lambda (row) (funcall action row (local-file-history--row-source row source project)))))
                                      (list (cons "Compare with unsaved buffer (Ediff)" (lambda (row) (local-file-history--compare-row row (local-file-history--row-source row source project))))
                                            (cons "Restore into buffer" (lambda (row) (local-file-history--restore-row row (local-file-history--row-source row source project))))
                                            (cons "View revision" (lambda (row) (local-file-history--checkout row (lambda (buffer _) (pop-to-buffer buffer)))))
                                            (cons "Label / protect revision" (lambda (row)
                                                                               (local-file-history--request "label" (list :revision (plist-get row :id) :label (read-string "Label (empty removes): "))
                                                                                                            (lambda (_ failure) (if failure (local-file-history--fail failure) (message "History label updated"))))))))))
                     :buffer "*Local File History*")
             (let* ((choice (completing-read "History revision: " candidates nil t))
                    (row (cdr (assoc choice candidates))))
               (funcall (or action #'local-file-history--compare-row) row (local-file-history--row-source row source project))))))))))

(defun local-file-history-compare () (interactive) (local-file-history--browse nil))
(defun local-file-history-restore () (interactive) (local-file-history--browse nil #'local-file-history--restore-row))
(defun local-file-history-project ()
  "Browse captured paths in this project, including deleted files."
  (interactive) (local-file-history--browse t))

(defun local-file-history--validate-hunks (hunks)
  "Validate HUNKS against the current buffer before any mutation."
  (let ((ordered (sort (copy-sequence hunks) (lambda (a b) (< (plist-get a :start) (plist-get b :start))))) previous)
    (save-restriction
      (widen)
      (dolist (h ordered)
        (let ((start (plist-get h :start)) (end (plist-get h :end)))
          (when (plist-get h :ambiguous)
            (user-error "Repeated text makes this mapping ambiguous; inspect whole-file Ediff instead"))
          (when (or (< start 0) (< end start) (> end (buffer-size))) (user-error "Invalid history change bounds"))
          (when (and previous (or (< start (plist-get previous :end))
                                  (= start (plist-get previous :start))))
            (user-error "Overlapping historical alternatives; choose one"))
          (unless (equal (buffer-substring-no-properties (1+ start) (1+ end)) (plist-get h :expected))
            (user-error "History change is stale; rescan"))
          (setq previous h))))
    ordered))

(defun local-file-history--apply-hunks (hunks source tick &optional after)
  (when (buffer-live-p source)
    (with-current-buffer source
      (unless (= tick (buffer-chars-modified-tick)) (user-error "Buffer changed; rescan region history"))
      (local-file-history--validate-hunks hunks)
      (when (cl-some (lambda (h) (plist-get h :outside)) hunks)
        (unless (yes-or-no-p "Selected hunks extend outside the region; apply their complete ranges? ") (user-error "Cancelled")))
      (when (or buffer-read-only (eq buffer-undo-list t)) (user-error "Recovery needs a writable undo-enabled buffer"))
      (local-file-history--ensure-undo-capacity
       (cl-loop for h in hunks sum (+ (string-bytes (plist-get h :expected))
                                      (string-bytes (plist-get h :replacement)))))
      (local-file-history--capture
       "before-restore" nil
       (lambda (_result)
         (when (buffer-live-p source)
           (with-current-buffer source
             (unless (= tick (buffer-chars-modified-tick)) (user-error "Buffer changed while checkpointing; rescan"))
             (let ((ordered (local-file-history--validate-hunks hunks)))
               (save-restriction
                 (widen) (undo-boundary)
                 (let ((local-file-history--inhibit-capture t))
                   (atomic-change-group
                     (dolist (h (reverse ordered))
                       (goto-char (1+ (plist-get h :start)))
                       (delete-region (point) (1+ (plist-get h :end)))
                       (insert (plist-get h :replacement)))))
                 (undo-boundary)))
             (message "Applied %s history changes; one undo step; buffer remains unsaved" (length hunks))
             (when after (funcall after)))))))))

(defun local-file-history--compare-hunk (hunk &optional source)
  "Compare exact current and historical hunk text with the configured tool."
  (let ((old (generate-new-buffer " *local-history historical hunk*"))
        (current (generate-new-buffer " *local-history current hunk*")))
    (with-current-buffer old
      (insert (plist-get hunk :replacement)) (local-file-history--prepare-source-view source))
    (with-current-buffer current
      (insert (plist-get hunk :expected)) (local-file-history--prepare-source-view source))
    (funcall local-file-history-diff-function old current)))

(defun local-file-history--preview-hunk (hunk &optional source)
  (let ((buffer (get-buffer-create "*Local History Change*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer) (insert (plist-get hunk :diff))
        ;; Real filenames let Diff mode infer the language; hunk-only avoids
        ;; reopening the source or fetching unrelated Git revisions.
        (when-let* ((path (and (buffer-live-p source)
                              (buffer-local-value 'buffer-file-name source))))
          (goto-char (point-min))
          (when (looking-at "--- [^\n]*\n[+][+][+] [^\n]*\n")
            (replace-match (format "--- %s\n+++ %s\n"
                                   (file-name-nondirectory path) (file-name-nondirectory path)) t t)))
        (delay-mode-hooks (diff-mode))
        (setq delayed-mode-hooks nil)
        (setq-local diff-font-lock-syntax (and local-file-history-syntax-highlighting 'hunk-only))
        (font-lock-mode 1)
        (font-lock-ensure)
        (goto-char (point-min))
        (setq buffer-read-only t)))
    (display-buffer buffer)))

(defun local-file-history--apply-and-refresh (hunks source tick result)
  (let ((begin (with-current-buffer source
                 (copy-marker (1+ (or (plist-get result :region-start) 0)))))
        (end (with-current-buffer source
               (copy-marker (1+ (or (plist-get result :region-end) (buffer-size))) t))))
    (local-file-history--apply-hunks
     hunks source tick
     (lambda ()
       (when (and (marker-buffer begin) (marker-buffer end))
         (with-current-buffer source
           (local-file-history-region begin end)))
       (set-marker begin nil) (set-marker end nil)))))

(defun local-file-history--region-picker (result source tick)
  (unless (and (buffer-live-p source) (= tick (with-current-buffer source (buffer-chars-modified-tick))))
    (user-error "Buffer changed while scanning; select region and rescan"))
  (let* ((hunks (plist-get result :changes))
         (candidates (cl-loop for h in hunks for index from 1
                              collect (cons (format "%s%3d  lines %d–%d  %s%s"
                                                    (local-file-history--icon "nf-cod-diff_modified") index
                                                    (plist-get h :line) (plist-get h :end_line)
                                                    (concat (if (plist-get h :ambiguous) "[ambiguous] " "")
                                                            (if (plist-get h :outside) "[extends region] " "")
                                                            (let ((origin (car (plist-get h :sources))))
                                                              (if origin (concat (format-time-string "%m-%d %H:%M " (plist-get origin :created))
                                                                                 (or (plist-get origin :label) "") " ") "")))
                                                    (truncate-string-to-width (replace-regexp-in-string "\n" " ↵ " (plist-get h :replacement)) 100 nil nil "…")) h))))
    (unless candidates
      (user-error "No differing changes in this scan (%s revisions scanned, %s skipped); whole-file history remains available"
                  (plist-get result :scanned) (plist-get result :skipped)))
    (when (or (plist-get result :partial) (> (plist-get result :skipped) 0))
      (message "Partial region history: %s revisions scanned; %s skipped. Whole-file history remains available" (plist-get result :scanned) (plist-get result :skipped)))
    (if (local-file-history--helm-p)
        (let* ((map (copy-keymap helm-map))
               (apply-action (lambda (candidate)
                               (local-file-history--apply-and-refresh (or (helm-marked-candidates) (list candidate)) source tick result))))
          (define-key map (kbd "SPC") #'helm-toggle-visible-mark)
          (define-key map (kbd "C-q") #'quoted-insert)
          (define-key map (kbd "a") (lambda () (interactive) (helm-exit-and-execute-action apply-action)))
          (helm :sources (list (helm-make-source
				(if (plist-get result :partial) "Region changes (partial; SPC mark, a apply)" "Region changes (SPC mark, a apply)")
				'helm-source-sync :candidates candidates :multiline nil :keymap map
				:action (list (cons "Compare change (configured tool)"
                                                           (lambda (hunk) (local-file-history--compare-hunk hunk source)))
                                              (cons "Apply marked/current changes" apply-action))
				:persistent-action (lambda (hunk) (local-file-history--preview-hunk hunk source))))
                :buffer "*Local History Region*"))
      (let ((choices (completing-read-multiple "Changes to apply (comma-separated): " candidates nil t)))
        (when choices
          (local-file-history--apply-and-refresh (mapcar (lambda (choice) (cdr (assoc choice candidates))) choices) source tick result))))))

(defun local-file-history-cancel ()
  "Cancel pending region UI results; durable captures continue safely."
  (interactive)
  (cl-incf local-file-history--scan-token)
  (setq local-file-history--scan-pending nil)
  (remove-hook 'pre-command-hook #'local-file-history--cancel-on-quit)
  (message "History scan UI cancelled; completed captures are retained"))

(defun local-file-history--cancel-on-quit ()
  (when (and local-file-history--scan-pending
             (memq this-command '(keyboard-quit abort-recursive-edit)))
    (local-file-history-cancel)))

(defun local-file-history-region (begin end)
  "Browse historical alternatives for active region BEGIN..END."
  (interactive "r")
  (setq begin (if (markerp begin) (marker-position begin) begin)
        end (if (markerp end) (marker-position end) end))
  (let ((source (current-buffer)) (tick (buffer-chars-modified-tick))
        (token (cl-incf local-file-history--scan-token)))
    (setq local-file-history--scan-pending t)
    (add-hook 'pre-command-hook #'local-file-history--cancel-on-quit)
    (message "Scanning region history asynchronously; C-g cancels display")
    (local-file-history--capture
     "comparison" nil
     (lambda (capture)
       (when (= token local-file-history--scan-token)
	 (local-file-history--request
          "changes" (list :current (plist-get capture :revision) :start (1- begin) :end (1- end) :limit local-file-history-query-limit)
          (lambda (result error)
            (when (= token local-file-history--scan-token)
              (setq local-file-history--scan-pending nil)
              (remove-hook 'pre-command-hook #'local-file-history--cancel-on-quit)
              (if error (local-file-history--fail error)
		(local-file-history--region-picker
		 (append result (list :region-start (1- begin) :region-end (1- end))) source tick))))))))))

;;;###autoload
(defun local-file-history ()
  "Browse current file history, or selective changes for an active region."
  (interactive)
  (if (use-region-p) (local-file-history-region (region-beginning) (region-end))
    (local-file-history--browse nil)))

(defun local-file-history--policy (&optional force)
  (list :days local-file-history-retention-days :basis (symbol-name local-file-history-retention-basis)
        :revisions local-file-history-max-revisions :bytes local-file-history-max-storage-bytes
        :newest local-file-history-keep-newest :force (if force t :json-false)))

(defun local-file-history-cleanup (&optional force)
  "Preview cleanup before confirmation. FORCE ignores age/count, not protection."
  (interactive "P")
  (let ((policy (local-file-history--policy force)))
    (local-file-history--request
     "cleanup-plan" policy
     (lambda (plan error)
       (if error (local-file-history--fail error)
         (let ((buffer (get-buffer-create "*Local History Cleanup Preview*")))
           (with-current-buffer buffer
             (let ((inhibit-read-only t))
               (erase-buffer)
               (insert (format "Cleanup preview: %s revisions; %s protected; retained bytes %s\n\n" (plist-get plan :count) (plist-get plan :protected) (plist-get plan :retained_bytes)))
               (dolist (row (plist-get plan :revisions)) (insert (local-file-history--row-label (append row (list :raw_size 0))) "\n"))
               (special-mode)))
           (display-buffer buffer)
           (when (yes-or-no-p (format "Delete these %s history revisions? Source files and ordinary backups stay untouched. " (plist-get plan :count)))
             (local-file-history--request
              "cleanup" (list :policy policy :token (plist-get plan :token))
              (lambda (result failure)
                (if failure (local-file-history--fail failure)
                  (message "History cleanup: %s" result)))))))))))

(defun local-file-history-force-cleanup ()
  "Preview cleanup ignoring age/count limits, keeping labels/two newest valid."
  (interactive) (local-file-history-cleanup t))

(defun local-file-history-backup (destination)
  "Export independently verifiable history to a new DESTINATION directory."
  (interactive (list (read-file-name "New history backup directory: " nil nil nil "local-file-history-backup")))
  (local-file-history--request "backup" (list :destination (expand-file-name destination))
                               (lambda (result error) (if error (local-file-history--fail error) (message "History backup completed: %s" result)))))
(defun local-file-history-backup-verify (source)
  (interactive "DHistory backup to verify: ")
  (local-file-history--request "backup-verify" (list :source (expand-file-name source))
                               (lambda (result error) (if error (local-file-history--fail error) (message "Backup verified: %s" result)))))
(defun local-file-history-backup-restore (source)
  "Verify and merge exported SOURCE into this store without deleting history."
  (interactive "DHistory backup to merge/restore: ")
  (when (yes-or-no-p "Verify and merge backup into history (existing revisions retained)? ")
    (local-file-history--request "backup-restore" (list :source (expand-file-name source))
                                 (lambda (result error) (if error (local-file-history--fail error) (message "History restored: %s" result))))))

(defvar local-file-history-management-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map special-mode-map)
    (dolist (entry '(("g" . local-file-history-manage) ("b" . local-file-history-backup)
                     ("v" . local-file-history-verify) ("i" . local-file-history-backup-restore)
                     ("c" . local-file-history-cleanup) ("f" . local-file-history-force-cleanup)
                     ("r" . local-file-history-restart)))
      (define-key map (kbd (car entry)) (cdr entry)))
    map))
(define-derived-mode local-file-history-management-mode special-mode "File-History"
  "Read-only local history status and maintenance.")
(defun local-file-history-verify ()
  (interactive)
  (local-file-history--request "verify" nil (lambda (result error)
                                              (if error (local-file-history--fail error)
						(message "History integrity: %S" result)))))
(defun local-file-history-manage ()
  "Show acknowledged revisions, staging, errors and maintenance commands."
  (interactive)
  (local-file-history--request
   "status" nil
   (lambda (result error)
     (let ((buffer (get-buffer-create "*Local File History Management*")))
       (with-current-buffer buffer
         (let ((inhibit-read-only t))
           (erase-buffer)
           (insert (local-file-history--icon "nf-cod-history") "Local file history\n\n")
           (insert "g refresh | b export backup | v verify live store | i merge backup\nc preview cleanup | f force age/count cleanup | r restart/repair | q quit\n\n")
           (if error (insert "Worker error: " error "\n")
             (cl-loop for (key value) on result by #'cddr do (insert (format "%s: %S\n" key value))))
           (when (and result (> (plist-get result :compressed_bytes) local-file-history-max-storage-bytes))
             (insert "\nAbove compressed storage soft cap: preview cleanup with c. Protected revisions will be retained.\n"))
           (insert (format "\nUI pending requests: %s\nLast error: %s\nAutosave/backups/undo settings have not been disabled.\n" (hash-table-count local-file-history--callbacks) (or local-file-history--last-error "none")))
           (insert-text-button "Worker log" 'action (lambda (_) (pop-to-buffer " *local-file-history worker log*")))
           (local-file-history-management-mode)))
       (pop-to-buffer buffer)))))

(provide 'local-file-history)
;;; local-file-history.el ends here
