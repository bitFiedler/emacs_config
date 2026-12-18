;;; my-markdown-preview.el --- Livedown and portable Nerd Font HTML -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(require 'json)

(defvar markdown-command)
(defvar markdown-command-needs-filename)
(defvar markdown-xhtml-header-content)
(defvar markdown-xhtml-body-preamble)
(defvar markdown-mode-map)
(defvar xwidget-webkit-mode-map)
(declare-function xwidget-webkit-browse-url "xwidget" (url &optional new-session))
(declare-function xwidget-webkit-current-session "xwidget" ())
(declare-function xwidget-webkit-uri "xwidget.c" (xwidget))
(declare-function xwidget-webkit-zoom "xwidget.c" (xwidget factor))
(declare-function xwidget-webkit-execute-script "xwidget.c" (xwidget script &optional callback))
(declare-function xwidget-at "xwidget.c" (pos))
(declare-function my/device-font-monitor-info "my-device-font" (&optional frame))

(defgroup my-markdown-preview nil
  "Livedown previews and Markdown HTML exports."
  :group 'markdown)
(defconst my/markdown--directory
  (file-name-directory (or load-file-name buffer-file-name)))
(defcustom my/markdown-livedown-program
  (or (executable-find "livedown")
      (car (file-expand-wildcards (expand-file-name "~/.nvm/versions/node/*/bin/livedown")))
      "livedown")
  "Livedown executable, also used to find its Markdown renderer."
  :type 'string)
(defcustom my/markdown-livedown-port 1337
  "Port for the single active Livedown preview."
  :type 'integer)
(defcustom my/markdown-livedown-open-browser t
  "Open a browser when starting Livedown."
  :type 'boolean)
(defcustom my/markdown-preview-browser 'auto
  "Browser for Livedown previews.
Auto uses xwidget WebKit in a graphical frame when compiled in, otherwise
the external browser.  External always uses Livedown's browser launcher."
  :type '(choice (const auto) (const external)))
(defcustom my/markdown-nerd-font-file
  (expand-file-name "assets/nerd-symbols.woff2" my/markdown--directory)
  "Symbols Nerd Font WOFF2 embedded in preview and exported HTML."
  :type 'file)
(defcustom my/markdown-assets-directory
  (expand-file-name "emacs-markdown-preview/"
                    (or (getenv "XDG_CACHE_HOME") "~/.cache/"))
  "Private, versioned cache for offline Markdown browser libraries.
Nothing is downloaded when loading this module. Missing assets are installed
when preview starts, or explicitly with `my/markdown-preview-update-assets'."
  :type 'directory)
(defcustom my/markdown-webkit-auto-dpi-zoom t
  "Adjust WebKit's default zoom using physical monitor DPI."
  :type 'boolean)
(defcustom my/markdown-webkit-dpi-zoom-levels '((110 . 1.1) (0 . 1.0))
  "Minimum physical DPI and corresponding native WebKit zoom factors.
The highest matching threshold wins.  WebKit needs its own zoom because it
does not inherit Emacs' monitor-aware editing font size."
  :type '(alist :key-type number :value-type number))

(defcustom my/markdown-webkit-laptop-zoom 0.9
  "Default native WebKit zoom on the N900D9658 laptop and its Dell 24-inch displays.
Nil uses the regular monitor DPI thresholds."
  :type '(choice (const :tag "Use DPI thresholds" nil) number))

(defvar my/markdown--font-cache nil)
(defvar my/markdown--preview-process nil)
(defvar my/markdown--preview-buffer nil)
(defvar my/markdown--preview-file nil)
(defvar my/markdown--preview-timer nil)
(defvar my/markdown--assets-process nil)
(defvar my/markdown--assets-info-cache nil)
(defvar my/markdown--embedded-assets-cache nil)
(defvar my/markdown--pending-preview nil)

(defun my/markdown--cached-livedown ()
  "Return the verified private Livedown executable, if installed."
  (with-temp-buffer
    (when (eq 0 (call-process
                 (or (executable-find "python3") (user-error "Python 3 is required for Markdown assets"))
                 nil t nil (my/markdown--assets-helper) "livedown-status"
                 "--cache" (expand-file-name my/markdown-assets-directory)))
      (json-parse-string (buffer-string)))))

(defun my/markdown--livedown-program ()
  "Find configured, system, or privately cached Livedown."
  (or (executable-find my/markdown-livedown-program)
      (and (file-executable-p my/markdown-livedown-program)
           my/markdown-livedown-program)
      (my/markdown--cached-livedown)))

(defun my/markdown--node-program ()
  "Find Node without requiring Livedown to be installed already."
  (let* ((livedown (or (executable-find my/markdown-livedown-program)
                       (and (file-executable-p my/markdown-livedown-program)
                            my/markdown-livedown-program)))
         (sibling (and livedown (expand-file-name "node" (file-name-directory livedown)))))
    (or (and sibling (file-executable-p sibling) sibling)
        (executable-find "node")
        (cl-find-if #'file-executable-p
                    (reverse (file-expand-wildcards
                              (expand-file-name "~/.nvm/versions/node/*/bin/node"))))
        (user-error "Node.js is required for Markdown preview setup"))))

(defun my/markdown--assets-helper ()
  "Return the Python helper used only for cache checks or explicit setup."
  (expand-file-name "my-markdown-assets.py" my/markdown--directory))

(defun my/markdown--assets-info ()
  "Return verified cache metadata, or nil. Never install or download."
  (let* ((pointer (expand-file-name "current.json" my/markdown-assets-directory))
         (paths (list pointer (my/markdown--assets-helper)
                      (expand-file-name "my-markdown-build.cjs" my/markdown--directory)))
         (signature (mapcar (lambda (path) (cons path (file-attributes path))) paths)))
    (if (equal signature (car my/markdown--assets-info-cache))
        (cdr my/markdown--assets-info-cache)
      (let ((info
             (when (file-readable-p pointer)
               (with-temp-buffer
                 (when (eq 0 (call-process
                              (or (executable-find "python3") (user-error "Python 3 is required for Markdown assets"))
                              nil t nil (my/markdown--assets-helper) "status"
                              "--cache" (expand-file-name my/markdown-assets-directory)))
                   (json-parse-string (buffer-string) :object-type 'alist))))))
        (setq my/markdown--assets-info-cache (cons signature info))
        info))))

(defun my/markdown--start-assets-install (&optional force)
  "Install missing assets asynchronously; FORCE refreshes the pinned set."
  (when (process-live-p my/markdown--assets-process)
    (user-error "Markdown asset installation is already running; see *Markdown Assets*"))
  (let* ((node (my/markdown--node-program))
         (install-livedown (not (my/markdown--livedown-program)))
         (buffer (get-buffer-create "*Markdown Assets*"))
         (old-preview my/markdown--preview-process)
         (old-source my/markdown--preview-buffer)
         (frame (selected-frame)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)) (erase-buffer))
      (setq-local header-line-format "Installing Markdown preview components…"))
    (setq my/markdown--assets-process
          (make-process
           :name "markdown-assets" :buffer buffer :connection-type 'pipe :noquery t
           :command (append (list (or (executable-find "python3") (user-error "Python 3 is required for Markdown assets"))
                                  (my/markdown--assets-helper) "install" "--cache"
                                  (expand-file-name my/markdown-assets-directory) "--node" node)
                            (when install-livedown '("--ensure-livedown"))
                            (when force '("--force")))
           :sentinel
           (lambda (process _event)
             (when (and (eq process my/markdown--assets-process)
                        (memq (process-status process) '(exit signal)))
               (setq my/markdown--assets-process nil my/markdown--assets-info-cache nil
                     my/markdown--embedded-assets-cache nil)
               (let* ((pending my/markdown--pending-preview)
                      (ready (and (eq (process-status process) 'exit)
                                  (zerop (process-exit-status process))
                                  (my/markdown--assets-info)
                                  (my/markdown--livedown-program)))
                      (summary (if ready
                                   "Done (100%) — Markdown preview is ready."
                                 "Markdown preview installation failed. See the log above.")))
                 (setq my/markdown--pending-preview nil)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq header-line-format summary)
                     (let ((inhibit-read-only t))
                       (save-excursion
                         (goto-char (point-max))
                         (insert "\n" summary "\n")))))
                 (if ready
                     (let ((source (or (car pending)
                                       (and (eq old-preview my/markdown--preview-process) old-source)))
                           (target-frame (or (cdr pending) frame)))
                       (message "%s" summary)
                       (when (and (buffer-live-p source) (frame-live-p target-frame))
                         (with-selected-frame target-frame
                           (with-current-buffer source (my/markdown--start-preview)))))
                   (display-warning 'my-markdown-preview
                                    "Markdown preview installation failed; see *Markdown Assets*. Existing cache was retained.")))))))
    (message "Installing Markdown preview components; progress in *Markdown Assets*")))

(defun my/markdown-preview-update-assets ()
  "Install missing Livedown and refresh pinned renderer packages for offline use.
Downloads occur only on this explicit call or when starting a preview with
missing assets. Restart the active preview after a successful refresh."
  (interactive)
  (my/markdown--start-assets-install t)
  (display-buffer "*Markdown Assets*"))

(defun my/markdown--runtime-settings (&optional preview)
  "Return local runtime URLs for PREVIEW, or embedded URLs for HTML export."
  (let* ((info (or (my/markdown--assets-info)
                   (user-error "Offline renderer cache is missing; start markdown-preview or run C-c C-c U")))
         (key (alist-get 'key info)))
    (if preview
        (let ((base (format "/__emacs_markdown_assets/%s/" key)))
          `((runtime . ,(concat base "runtime.js")) (mathCss . ,(concat base "math.css"))))
      (unless (equal key (car my/markdown--embedded-assets-cache))
        (setq my/markdown--embedded-assets-cache
              (cons key
                    (mapcar
                     (lambda (entry)
                       (cons (car entry)
                             (concat (cadr entry)
                                     (with-temp-buffer
                                       (set-buffer-multibyte nil)
                                       (insert-file-contents-literally
                                        (expand-file-name (caddr entry) (alist-get 'directory info)))
                                       (base64-encode-string (buffer-string) t)))))
                     '((runtime "data:text/javascript;base64," "runtime.js")
                       (mathCss "data:text/css;base64," "math.css")
                       (notices "data:text/plain;base64," "licenses.txt"))))))
      (cdr my/markdown--embedded-assets-cache))))
(defvar my/markdown--webkit-zoom-changes
  (make-hash-table :test #'eq :weakness 'key)
  "Known native zoom offsets from 100%, keyed by WebKit widget.
Views created before tracking began deliberately have no entry.")
(defvar my/markdown--webkit-dpi-bases
  (make-hash-table :test #'eq :weakness 'key)
  "Last applied monitor-default zoom, keyed by WebKit widget.")

(defun my/markdown--webkit-target-zoom (&optional frame)
  "Return the monitor-default WebKit zoom factor for FRAME."
  (let* ((frame (or frame (selected-frame)))
         ;; WebKit does not inherit the editor font's compositor-aware scaling.
         ;; Use the panel's physical DPI so desktop scaling does not cancel the
         ;; extra zoom that a high-density embedded page still needs.
         (info (and my/markdown-webkit-auto-dpi-zoom (display-graphic-p frame)
                    (fboundp 'my/device-font-monitor-info)
                    (my/device-font-monitor-info frame)))
         (dpi (plist-get info :dpi))
         (threshold nil) (zoom 1.0))
    (when dpi
      (dolist (entry my/markdown-webkit-dpi-zoom-levels)
        (when (and (<= (car entry) dpi) (> (cdr entry) 0)
                   (or (null threshold) (> (car entry) threshold)))
          (setq threshold (car entry) zoom (float (cdr entry))))))
    (if (and (numberp my/markdown-webkit-laptop-zoom)
             (> my/markdown-webkit-laptop-zoom 0)
             (fboundp 'my/device-font-wsl-display-p)
             (my/device-font-wsl-display-p info))
        (float my/markdown-webkit-laptop-zoom)
      zoom)))

(defun my/markdown--webkit-apply-dpi (widget frame)
  "Update WIDGET's default for FRAME while preserving manual zoom changes."
  (when (numberp (gethash widget my/markdown--webkit-zoom-changes))
    (let ((old (gethash widget my/markdown--webkit-dpi-bases 1.0))
          (target (my/markdown--webkit-target-zoom frame)))
      (unless (= old target)
        (xwidget-webkit-zoom widget (- target old)))
      (puthash widget target my/markdown--webkit-dpi-bases))))

(defun my/markdown-webkit-refresh-dpi (&optional frame)
  "Refresh visible WebKit views after FRAME's monitor/defaults change."
  (interactive)
  (let ((frame (or frame (selected-frame))))
    (when (and (display-graphic-p frame) (fboundp 'xwidget-at))
      (dolist (window (window-list frame 'no-minibuf))
        (with-current-buffer (window-buffer window)
          (when (derived-mode-p 'xwidget-webkit-mode)
            (let ((widget (xwidget-at (point-min))))
              (when widget (my/markdown--webkit-apply-dpi widget frame)))))))))

(defun my/markdown--webkit-new-zoom-session (&rest _)
  "Track a new WebKit view and apply its monitor's default zoom."
  (let ((widget (xwidget-webkit-current-session)))
    (puthash widget 0.0 my/markdown--webkit-zoom-changes)
    (puthash widget 1.0 my/markdown--webkit-dpi-bases)
    (my/markdown--webkit-apply-dpi widget (selected-frame))))

(defun my/markdown--webkit-track-zoom (original widget factor)
  "Call ORIGINAL on WIDGET with FACTOR and track known native zoom changes."
  (let ((offset (gethash widget my/markdown--webkit-zoom-changes)))
    (if (and (numberp offset) (floatp factor))
        ;; WebKit rejects nonpositive zoom; keep our accounting consistent
        ;; when the user repeatedly presses minus at the lower limit.
        (let* ((target (max 0.1 (+ 1.0 offset factor)))
               (change (- target 1.0 offset))
               (result (funcall original widget change)))
          (puthash widget (- target 1.0) my/markdown--webkit-zoom-changes)
          result)
      (funcall original widget factor))))

(defun my/markdown-webkit-reset-zoom ()
  "Reset the current WebKit view to its monitor-default native zoom.
For views predating zoom tracking, open the URL in a fresh view; Emacs
provides no native zoom getter or absolute setter for those views."
  (interactive)
  (let* ((widget (xwidget-webkit-current-session))
         (offset (gethash widget my/markdown--webkit-zoom-changes)))
    (if (numberp offset)
        (let ((target (my/markdown--webkit-target-zoom)))
          (xwidget-webkit-zoom widget (- target 1.0 offset))
          (puthash widget target my/markdown--webkit-dpi-bases)
          (xwidget-webkit-execute-script
           widget "if (window.emacsMarkdownPageZoom) { window.emacsMarkdownPageZoom.reset(); }")
          (message "WebKit zoom: %d%% (monitor default)" (round (* target 100))))
      (let ((url (xwidget-webkit-uri widget)))
        (unless url (user-error "This WebKit view has no URL"))
        (xwidget-webkit-browse-url url t)
        (message "Opened a fresh WebKit view at its monitor-default zoom")))))

(defun my/markdown--xwidget-available-p (&optional frame)
  "Whether FRAME can display an embedded WebKit preview."
  (and (display-graphic-p frame)
       (featurep 'xwidget-internal)
       (require 'xwidget nil t)
       (fboundp 'xwidget-webkit-browse-url)))

(defun my/markdown--open-internal-preview (process frame url)
  "Open URL only after PROCESS is ready and still owns this preview."
  (when (and (eq process my/markdown--preview-process)
             (process-live-p process) (frame-live-p frame))
    (with-selected-frame frame
      (condition-case err
          (xwidget-webkit-browse-url url t)
        (error
         (require 'browse-url)
         (message "Embedded Markdown browser failed (%s); opening externally"
                  (error-message-string err))
         (browse-url-default-browser url))))))

(defun my/markdown--livedown-filter (process chunk frame url internal)
  "Log CHUNK and launch the internal browser once Livedown is listening."
  (when (buffer-live-p (process-buffer process))
    (with-current-buffer (process-buffer process)
      (let ((inhibit-read-only t))
        (save-excursion (goto-char (point-max)) (insert chunk)))))
  (when (and internal (not (process-get process 'markdown-browser-scheduled)))
    (let ((output (concat (process-get process 'markdown-ready-output) chunk)))
      (process-put process 'markdown-ready-output (substring output (max 0 (- (length output) 2048))))
      (when (string-match-p "markdowning started on http://localhost:" output)
        (process-put process 'markdown-browser-scheduled t)
        ;; Do not switch the source buffer from inside a process filter.
        (run-at-time 0 nil #'my/markdown--open-internal-preview process frame url)))))

(defun my/markdown--programs ()
  "Return absolute Node and Livedown executable paths."
  (let* ((livedown (my/markdown--livedown-program))
         (node (my/markdown--node-program)))
    (unless livedown (user-error "Livedown is missing; start preview or run C-c C-c U to install it"))
    (list node livedown)))

(defun my/markdown--font-style ()
  "Return self-contained CSS so browsers need no installed Nerd Font."
  (unless (file-readable-p my/markdown-nerd-font-file)
    (user-error "Nerd Font file is missing: %s" my/markdown-nerd-font-file))
  (let ((key (list my/markdown-nerd-font-file
                   (file-attribute-modification-time (file-attributes my/markdown-nerd-font-file)))))
    (unless (equal key (car my/markdown--font-cache))
      (setq my/markdown--font-cache
            (cons key
                  (concat
                   "<style id=\"emacs-nerd-symbols\">\n"
                   "@font-face{font-family:'Emacs Nerd Symbols';src:url(data:font/woff2;base64,"
                   (with-temp-buffer
                     (set-buffer-multibyte nil)
                     (insert-file-contents-literally my/markdown-nerd-font-file)
                     (base64-encode-string (buffer-string) t))
                   ") format('woff2');font-weight:100 900;font-style:normal;"
                   "unicode-range:U+E000-F8FF,U+F0000-FFFFD,U+100000-10FFFD;}\n"
                   "body,.markdown-body{font-family:'Emacs Nerd Symbols',system-ui,sans-serif;}\n"
                   "pre,code,kbd,samp,.markdown-body pre,.markdown-body code{"
                   "font-family:'Emacs Nerd Symbols',ui-monospace,monospace;}\n</style>\n"))))
    (cdr my/markdown--font-cache)))

(defun my/markdown-render (begin end output)
  "Render BEGIN..END into OUTPUT with Livedown's Markdown parser."
  (pcase-let* ((`(,node ,livedown) (my/markdown--programs))
               (stderr (make-temp-file "markdown-render-error-")))
    (unwind-protect
        (let ((coding-system-for-read 'utf-8-unix)
              (coding-system-for-write 'utf-8-unix))
          (unless (eq 0 (call-process-region
                         begin end node nil (list output stderr) nil
                         (expand-file-name "my-markdown-render.cjs" my/markdown--directory)
                         livedown))
            (user-error "Markdown render failed: %s"
                        (with-temp-buffer (insert-file-contents stderr)
                                          (string-trim (buffer-string))))))
      (delete-file stderr))))

(defun my/markdown--appearance (&optional preview)
  "Return portable fonts, dark/light styling and the browser theme chooser."
  (concat "<script>window.emacsMarkdownAssets = "
          (json-encode (my/markdown--runtime-settings preview)) ";</script>\n"
          (my/markdown--font-style)
          "<style id=\"emacs-markdown-theme\">\n"
          (with-temp-buffer
            (insert-file-contents (expand-file-name "assets/markdown-theme.css" my/markdown--directory))
            (buffer-string))
          "\n</style>\n<script>\n"
          (with-temp-buffer
            (insert-file-contents (expand-file-name "assets/markdown-theme.js" my/markdown--directory))
            (buffer-string))
          "\n</script>\n"))

(defun my/markdown--standalone-with-font (original &rest args)
  "Include the embedded icon font in standalone Markdown HTML."
  (let ((markdown-xhtml-header-content
         (concat markdown-xhtml-header-content "\n" (my/markdown--appearance)))
        (markdown-xhtml-body-preamble
         (concat markdown-xhtml-body-preamble "\n" (my/markdown--theme-controls))))
    (apply original args)))

(defun my/markdown--theme-controls ()
  "Return native theme controls, usable without JavaScript."
  (with-temp-buffer
    (insert-file-contents (expand-file-name "assets/markdown-theme-controls.html" my/markdown--directory))
    (buffer-string)))

(defun my/markdown--write-preview ()
  "Atomically update the preview copy without modifying the source buffer.
Livedown must never see the empty/truncated file during a rewrite."
  (when (timerp my/markdown--preview-timer) (cancel-timer my/markdown--preview-timer))
  (setq my/markdown--preview-timer nil)
  (when (and (buffer-live-p my/markdown--preview-buffer) my/markdown--preview-file)
    (let ((content (with-current-buffer my/markdown--preview-buffer
                     (save-restriction (widen) (buffer-substring-no-properties (point-min) (point-max)))))
          (coding-system-for-write 'utf-8-unix)
          (staging (make-temp-file
                    (expand-file-name ".emacs-livedown-write-"
                                      (file-name-directory my/markdown--preview-file)))))
      (unwind-protect
          (progn
            (with-temp-file staging
              (insert (my/markdown--theme-controls) "\n" (my/markdown--appearance t) "\n" content))
            (rename-file staging my/markdown--preview-file t))
        (when (file-exists-p staging) (delete-file staging))))))

(defun my/markdown--schedule-preview (&rest _)
  (when (timerp my/markdown--preview-timer) (cancel-timer my/markdown--preview-timer))
  (setq my/markdown--preview-timer (run-with-idle-timer 0.4 nil #'my/markdown--write-preview)))

(defun my/markdown-preview-stop ()
  "Stop the owned Livedown process and remove its disposable Markdown copy."
  (interactive)
  (setq my/markdown--pending-preview nil)
  (when (timerp my/markdown--preview-timer) (cancel-timer my/markdown--preview-timer))
  (setq my/markdown--preview-timer nil)
  (let ((process my/markdown--preview-process))
    (setq my/markdown--preview-process nil)
    (when (process-live-p process) (delete-process process)))
  (when (buffer-live-p my/markdown--preview-buffer)
    (with-current-buffer my/markdown--preview-buffer
      (remove-hook 'after-change-functions #'my/markdown--schedule-preview t)
      (remove-hook 'after-save-hook #'my/markdown--write-preview t)
      (remove-hook 'kill-buffer-hook #'my/markdown-preview-stop t)))
  (when (and my/markdown--preview-file (file-exists-p my/markdown--preview-file))
    (delete-file my/markdown--preview-file))
  (setq my/markdown--preview-file nil my/markdown--preview-buffer nil))

(defun my/markdown-livedown-preview (&optional _output-buffer-name)
  "Preview this buffer, installing missing offline assets only on first use."
  (interactive)
  (when (file-remote-p default-directory) (user-error "Livedown needs a local directory"))
  (setq my/markdown--assets-info-cache nil)
  (if (and (my/markdown--assets-info) (my/markdown--livedown-program))
      (my/markdown--start-preview)
    (setq my/markdown--pending-preview (cons (current-buffer) (selected-frame)))
    (unless (process-live-p my/markdown--assets-process)
      (my/markdown--start-assets-install))))

(defun my/markdown--refresh-source-if-stale ()
  "Refresh an externally changed file before preview, preserving unsaved edits."
  (when (and buffer-file-name (file-exists-p buffer-file-name)
             (not (verify-visited-file-modtime (current-buffer))))
    (if (buffer-modified-p)
        (message "Preview uses your unsaved buffer; the saved file also changed externally")
      (revert-buffer t t t)
      (message "Reloaded the updated Markdown file before preview"))))

(defun my/markdown--start-preview ()
  "Preview the current Markdown buffer using Livedown, with embedded icons.
Updates follow edits after a short idle delay; the source is not saved.
Relative images resolve beside the source through a temporary sibling file."
  (interactive)
  (when (file-remote-p default-directory) (user-error "Livedown needs a local directory"))
  (my/markdown--refresh-source-if-stale)
  (pcase-let* ((`(,node ,livedown) (my/markdown--programs))
               (frame (selected-frame))
               (url (format "http://localhost:%d" my/markdown-livedown-port))
               (internal (and my/markdown-livedown-open-browser
                              (eq my/markdown-preview-browser 'auto)
                              (my/markdown--xwidget-available-p frame))))
    (my/markdown--font-style)
    (my/markdown-preview-stop)
    (setq my/markdown--preview-file
          (make-temp-file (expand-file-name ".emacs-livedown-" default-directory) nil ".md")
          my/markdown--preview-buffer (current-buffer))
    (condition-case err
        (progn
          (my/markdown--write-preview)
          (setq my/markdown--preview-process
                (let ((process-environment (copy-sequence process-environment)))
                  ;; Livedown's old native watcher loses replaced file inodes.
                  ;; Poll this one preview path so every atomic update is seen.
                  (setenv "CHOKIDAR_USEPOLLING" "1")
                  (setenv "CHOKIDAR_INTERVAL" "100")
                  (make-process
                 :name "markdown-livedown" :buffer "*Markdown Livedown*"
                 :command (append (list node (expand-file-name "my-markdown-server.cjs" my/markdown--directory)
                                        "start" my/markdown--preview-file
                                        "--port" (number-to-string my/markdown-livedown-port)
                                        "--livedown" livedown "--assets"
                                        (alist-get 'store (my/markdown--assets-info))
                                        "--verbose")
                                  (when (and my/markdown-livedown-open-browser (not internal)) '("--open")))
                 :noquery t
                 :filter (lambda (process chunk)
                           (my/markdown--livedown-filter process chunk frame url internal))
                 :sentinel (lambda (process event)
                             (when (and (eq process my/markdown--preview-process)
                                        (not (process-live-p process)))
                               (my/markdown-preview-stop)
                               (message "Livedown stopped: %s; see *Markdown Livedown*"
                                        (string-trim event)))))))
          (add-hook 'after-change-functions #'my/markdown--schedule-preview nil t)
          (add-hook 'after-save-hook #'my/markdown--write-preview nil t)
          (add-hook 'kill-buffer-hook #'my/markdown-preview-stop nil t)
          (message "Livedown preview: http://localhost:%d" my/markdown-livedown-port))
      (error (my/markdown-preview-stop) (signal (car err) (cdr err))))))

(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "C-c C-c U") #'my/markdown-preview-update-assets)
  (setq markdown-command #'my/markdown-render
        markdown-command-needs-filename nil)
  (advice-add 'markdown-preview :override #'my/markdown-livedown-preview)
  (advice-add 'markdown-standalone :around #'my/markdown--standalone-with-font))

(with-eval-after-load 'xwidget
  (advice-add 'xwidget-webkit-new-session :after #'my/markdown--webkit-new-zoom-session)
  (advice-add 'xwidget-webkit-zoom :around #'my/markdown--webkit-track-zoom)
  (define-key xwidget-webkit-mode-map "0" #'my/markdown-webkit-reset-zoom)
  ;; GUI wheel events and the older mouse-button event names.
  (dolist (key '([C-wheel-up] [C-mouse-4]))
    (define-key xwidget-webkit-mode-map key #'xwidget-webkit-zoom-in))
  (dolist (key '([C-wheel-down] [C-mouse-5]))
    (define-key xwidget-webkit-mode-map key #'xwidget-webkit-zoom-out))
  ;; Bind directly instead of depending on the global scrolling command
  ;; remaps.  GTK can report shifted space as either a character or symbol.
  (dolist (key (list (kbd "M-v") (kbd "S-SPC") [S-space] [prior]))
    (define-key xwidget-webkit-mode-map key #'xwidget-webkit-scroll-down))
  (dolist (key (list (kbd "C-v") [next]))
    (define-key xwidget-webkit-mode-map key #'xwidget-webkit-scroll-up))
  (my/markdown-webkit-refresh-dpi))

(with-eval-after-load 'my-device-font
  ;; Reuse the existing monitor-change detection, without another timer.
  (advice-add 'my/fontify-frame :after #'my/markdown-webkit-refresh-dpi))

(add-hook 'kill-emacs-hook #'my/markdown-preview-stop)
(provide 'my-markdown-preview)
;;; my-markdown-preview.el ends here
