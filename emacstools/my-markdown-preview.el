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
(defcustom my/markdown-livedown-port 0
  "Preferred first preview port; zero asks the OS for a free port."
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
(cl-defstruct (my/markdown-session (:constructor my/markdown--make-session))
  key id source file process timer port url browser-buffer)
(defvar my/markdown--sessions (make-hash-table :test #'equal)
  "Live preview sessions keyed by canonical file name or unsaved buffer.")
(defvar-local my/markdown--buffer-session nil)
(defvar my/markdown--assets-process nil)
(defvar my/markdown--assets-info-cache nil)
(defvar my/markdown--embedded-assets-cache nil)
(defvar my/markdown--pending-previews nil)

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
         (old-sessions (my/markdown--session-list)))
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
               (let* ((pending my/markdown--pending-previews)
                      (ready (and (eq (process-status process) 'exit)
                                  (zerop (process-exit-status process))
                                  (my/markdown--assets-info)
                                  (my/markdown--livedown-program)))
                      (summary (if ready
                                   "Done (100%) — Markdown preview is ready."
                                 "Markdown preview installation failed. See the log above.")))
                 (setq my/markdown--pending-previews nil)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq header-line-format summary)
                     (let ((inhibit-read-only t))
                       (save-excursion
                         (goto-char (point-max))
                         (insert "\n" summary "\n")))))
                 (if ready
                     (progn
                       (message "%s" summary)
                       (dolist (session old-sessions)
                         (when (eq session (gethash (my/markdown-session-key session)
                                                    my/markdown--sessions))
                           (my/markdown--restart-session session)))
                       (dolist (request pending)
                         (when (and (buffer-live-p (car request)) (frame-live-p (cdr request)))
                           (with-selected-frame (cdr request)
                             (with-current-buffer (car request)
                               (my/markdown--start-preview))))))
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

(defun my/markdown--open-internal-preview (session process frame url)
  "Open URL only if PROCESS still belongs to SESSION."
  (when (and (eq process (my/markdown-session-process session))
             (process-live-p process) (frame-live-p frame))
    (with-selected-frame frame
      (condition-case err
          (let ((opened (xwidget-webkit-browse-url url t)))
            (let ((view (if (derived-mode-p 'xwidget-webkit-mode)
                            (current-buffer) (and (bufferp opened) opened))))
              (when view
                (setf (my/markdown-session-browser-buffer session) view))))
        (error
         (require 'browse-url)
         (message "Embedded Markdown browser failed (%s); opening externally"
                  (error-message-string err))
         (browse-url-default-browser url))))))

(defun my/markdown--livedown-filter (session process chunk frame internal)
  "Log CHUNK and record the URL assigned to SESSION by its server."
  (when (buffer-live-p (process-buffer process))
    (with-current-buffer (process-buffer process)
      (let ((inhibit-read-only t))
        (save-excursion (goto-char (point-max)) (insert chunk)))))
  (when (and (eq process (my/markdown-session-process session))
             (not (my/markdown-session-url session)))
    (let ((output (concat (process-get process 'markdown-ready-output) chunk)))
      (process-put process 'markdown-ready-output (substring output (max 0 (- (length output) 2048))))
      (when (string-match "markdowning started on \\(http://localhost:\\([0-9]+\\)\\)" output)
        (let ((url (match-string 1 output)))
          (setf (my/markdown-session-url session) url
                (my/markdown-session-port session) (string-to-number (match-string 2 output)))
          (when internal
            ;; Do not switch the source buffer from inside a process filter.
            (run-at-time 0 nil #'my/markdown--open-internal-preview
                         session process frame url)))))))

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

(defun my/markdown--session-list ()
  "Return a stable list of current preview sessions."
  (let (sessions)
    (maphash (lambda (_key session) (push session sessions)) my/markdown--sessions)
    sessions))

(defun my/markdown--session-url-matches-p (session url)
  "Whether URL belongs to SESSION, allowing the reconnect query token."
  (let ((base (my/markdown-session-url session)))
    (and base url
         (or (equal url base) (string-prefix-p (concat base "?") url)
             (string-prefix-p (concat base "/") url)))))

(defun my/markdown--session-key ()
  "Use the canonical file path, or this buffer for unsaved Markdown."
  (if buffer-file-name (file-truename buffer-file-name) (current-buffer)))

(defun my/markdown--session-at-point ()
  "Find the preview associated with the current source or WebKit buffer."
  (or my/markdown--buffer-session
      (and buffer-file-name (gethash (my/markdown--session-key) my/markdown--sessions))
      (when (and (derived-mode-p 'xwidget-webkit-mode)
                 (fboundp 'xwidget-webkit-current-session))
        (let ((url (ignore-errors (xwidget-webkit-uri (xwidget-webkit-current-session)))))
          (cl-find-if (lambda (session) (my/markdown--session-url-matches-p session url))
                      (my/markdown--session-list))))))

(defun my/markdown--detach-session ()
  "Detach this source buffer without stopping its preview server."
  (when my/markdown--buffer-session
    (let ((session my/markdown--buffer-session))
      (remove-hook 'after-change-functions #'my/markdown--schedule-preview t)
      (remove-hook 'after-save-hook #'my/markdown--write-preview t)
      (remove-hook 'kill-buffer-hook #'my/markdown--detach-session t)
      (setq my/markdown--buffer-session nil)
      (when (eq (my/markdown-session-source session) (current-buffer))
        (setf (my/markdown-session-source session) nil)
        (when (timerp (my/markdown-session-timer session))
          (cancel-timer (my/markdown-session-timer session)))
        (setf (my/markdown-session-timer session) nil)))))

(defun my/markdown--attach-session (session)
  "Make the current buffer the live source for SESSION."
  (let ((old (my/markdown-session-source session)))
    (when (and (buffer-live-p old) (not (eq old (current-buffer))))
      (with-current-buffer old (my/markdown--detach-session))))
  (when (and my/markdown--buffer-session
             (not (eq my/markdown--buffer-session session)))
    (my/markdown--detach-session))
  (setq-local my/markdown--buffer-session session)
  (setf (my/markdown-session-source session) (current-buffer))
  (add-hook 'after-change-functions #'my/markdown--schedule-preview nil t)
  (add-hook 'after-save-hook #'my/markdown--write-preview nil t)
  (add-hook 'kill-buffer-hook #'my/markdown--detach-session nil t))

(defun my/markdown--write-session (session)
  "Atomically publish SESSION's current source text to its preview copy."
  (when (timerp (my/markdown-session-timer session))
    (cancel-timer (my/markdown-session-timer session)))
  (setf (my/markdown-session-timer session) nil)
  (let ((source (my/markdown-session-source session))
        (file (my/markdown-session-file session)))
    (when (and (buffer-live-p source) file)
      (let ((content (with-current-buffer source
                       (save-restriction (widen)
                         (buffer-substring-no-properties (point-min) (point-max)))))
            (coding-system-for-write 'utf-8-unix)
            (staging (make-temp-file
                      (expand-file-name ".emacs-livedown-write-" (file-name-directory file)))))
        (unwind-protect
            (progn
              (with-temp-file staging
                (insert (my/markdown--theme-controls) "\n" (my/markdown--appearance t) "\n" content))
              (rename-file staging file t))
          (when (file-exists-p staging) (delete-file staging)))))))

(defun my/markdown--write-preview ()
  "Update the preview attached to the current source buffer."
  (when my/markdown--buffer-session
    (my/markdown--write-session my/markdown--buffer-session)))

(defun my/markdown--schedule-preview (&rest _)
  (when my/markdown--buffer-session
    (let ((session my/markdown--buffer-session))
      (when (timerp (my/markdown-session-timer session))
        (cancel-timer (my/markdown-session-timer session)))
      (setf (my/markdown-session-timer session)
            (run-with-idle-timer 0.4 nil #'my/markdown--write-session session)))))

(defun my/markdown--stop-session (session)
  "Stop only SESSION and remove its disposable preview copy."
  (when (eq (gethash (my/markdown-session-key session) my/markdown--sessions) session)
    (remhash (my/markdown-session-key session) my/markdown--sessions))
  (when (timerp (my/markdown-session-timer session))
    (cancel-timer (my/markdown-session-timer session)))
  (setf (my/markdown-session-timer session) nil)
  (let ((process (my/markdown-session-process session)))
    (setf (my/markdown-session-process session) nil)
    (when (process-live-p process) (delete-process process)))
  (when (buffer-live-p (my/markdown-session-source session))
    (with-current-buffer (my/markdown-session-source session)
      (my/markdown--detach-session)))
  (when (and (my/markdown-session-file session)
             (file-exists-p (my/markdown-session-file session)))
    (delete-file (my/markdown-session-file session))))

(defun my/markdown--read-session (prompt)
  "Read one live preview using PROMPT."
  (let ((choices (mapcar
                  (lambda (item)
                    (cons (if (stringp (my/markdown-session-key item))
                              (my/markdown-session-key item)
                            (format "Unsaved: %s" (my/markdown-session-id item)))
                          item))
                  (my/markdown--session-list))))
    (unless choices (user-error "No Markdown previews are running"))
    (cdr (assoc (completing-read prompt choices nil t) choices))))

(defun my/markdown-preview-stop (&optional session)
  "Stop the preview for this file, WebKit view, or chosen session."
  (interactive)
  (setq my/markdown--pending-previews
        (cl-remove (current-buffer) my/markdown--pending-previews :key #'car))
  (let* ((sessions (my/markdown--session-list))
         (target (or session (my/markdown--session-at-point)
                     (and (= (length sessions) 1) (car sessions))
                     (when (called-interactively-p 'interactive)
                       (my/markdown--read-session "Stop preview: ")))))
    (when target (my/markdown--stop-session target))))

(defun my/markdown-preview-switch ()
  "Choose and show any running Markdown preview."
  (interactive)
  (my/markdown--show-session (my/markdown--read-session "Show preview: ")
                             (selected-frame) t))

(defun my/markdown-preview-stop-all ()
  "Stop every Markdown preview owned by this Emacs process."
  (interactive)
  (setq my/markdown--pending-previews nil)
  (dolist (session (my/markdown--session-list))
    (my/markdown--stop-session session)))

(defun my/markdown-livedown-preview (&optional _output-buffer-name)
  "Preview this Markdown buffer, reusing its file's live session."
  (interactive)
  (when (file-remote-p default-directory) (user-error "Livedown needs a local directory"))
  (setq my/markdown--assets-info-cache nil)
  (if (and (my/markdown--assets-info) (my/markdown--livedown-program))
      (my/markdown--start-preview)
    (cl-pushnew (cons (current-buffer) (selected-frame)) my/markdown--pending-previews
                :test (lambda (a b) (eq (car a) (car b))))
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

(defun my/markdown--launch-server (session frame &optional open-browser)
  "Launch SESSION's server, preserving its port when restarting."
  (pcase-let* ((`(,node ,livedown) (my/markdown--programs))
               (internal (and open-browser my/markdown-livedown-open-browser
                              (eq my/markdown-preview-browser 'auto)
                              (my/markdown--xwidget-available-p frame)))
               (port (or (my/markdown-session-port session)
                         (if (= (hash-table-count my/markdown--sessions) 1)
                             my/markdown-livedown-port 0))))
    (setf (my/markdown-session-url session) nil)
    (setf (my/markdown-session-process session)
          (let ((process-environment (copy-sequence process-environment)))
            (setenv "CHOKIDAR_USEPOLLING" "1")
            (setenv "CHOKIDAR_INTERVAL" "100")
            (make-process
             :name (format "markdown-livedown-%s" (my/markdown-session-id session))
             :buffer (get-buffer-create (format "*Markdown Livedown:%s*"
                                                (my/markdown-session-id session)))
             :command (append (list node (expand-file-name "my-markdown-server.cjs" my/markdown--directory)
                                    "start" (my/markdown-session-file session)
                                    "--port" (number-to-string port)
                                    "--livedown" livedown "--assets"
                                    (alist-get 'store (my/markdown--assets-info)) "--verbose")
                              (when (and open-browser my/markdown-livedown-open-browser
                                         (not internal)) '("--open")))
             :noquery t
             :filter (lambda (process chunk)
                       (my/markdown--livedown-filter session process chunk frame internal))
             :sentinel (lambda (process event)
                         (when (and (eq process (my/markdown-session-process session))
                                    (not (process-live-p process)))
                           (my/markdown--stop-session session)
                           (message "Livedown stopped: %s; see its process buffer"
                                    (string-trim event)))))))))

(defun my/markdown--show-session (session frame &optional force)
  "Focus SESSION's existing view, or open its current URL."
  (let ((url (my/markdown-session-url session)))
    (when (and url (or force my/markdown-livedown-open-browser))
      (with-selected-frame frame
        (if (and (eq my/markdown-preview-browser 'auto)
                 (my/markdown--xwidget-available-p frame))
            (if (and (buffer-live-p (my/markdown-session-browser-buffer session))
                     (with-current-buffer (my/markdown-session-browser-buffer session)
                       (my/markdown--session-url-matches-p
                        session (ignore-errors
                                  (xwidget-webkit-uri (xwidget-webkit-current-session))))))
                (pop-to-buffer (my/markdown-session-browser-buffer session))
              (my/markdown--open-internal-preview
               session (my/markdown-session-process session) frame url))
          (require 'browse-url)
          (browse-url-default-browser url))))))

(defun my/markdown--restart-session (session)
  "Restart SESSION on its assigned port after an asset update."
  (let ((process (my/markdown-session-process session)))
    (setf (my/markdown-session-process session) nil)
    (when (process-live-p process) (delete-process process)))
  (my/markdown--launch-server session (selected-frame)))

(defun my/markdown--start-preview ()
  "Create or reuse the current file's independent Markdown preview."
  (interactive)
  (when (file-remote-p default-directory) (user-error "Livedown needs a local directory"))
  (my/markdown--refresh-source-if-stale)
  (my/markdown--programs)
  (my/markdown--font-style)
  (let* ((key (my/markdown--session-key))
         (previous my/markdown--buffer-session)
         (session (gethash key my/markdown--sessions))
         (frame (selected-frame)))
    (when (and previous (not session) (eq (my/markdown-session-key previous) (current-buffer)))
      ;; An unsaved buffer acquired a filename: keep its server and ID.
      (remhash (my/markdown-session-key previous) my/markdown--sessions)
      (setf (my/markdown-session-key previous) key)
      (puthash key previous my/markdown--sessions)
      (setq session previous))
    (when (and session (not (process-live-p (my/markdown-session-process session))))
      (my/markdown--stop-session session)
      (setq session nil))
    (if session
        (progn
          (my/markdown--attach-session session)
          (my/markdown--write-session session)
          (my/markdown--show-session session frame)
          (message "Reused Markdown preview: %s" (or (my/markdown-session-url session) "starting")))
      (setq session
            (my/markdown--make-session
             :key key :id (substring (secure-hash 'sha256 (format "%s:%s" key (float-time))) 0 12)
             :file (make-temp-file (expand-file-name ".emacs-livedown-" default-directory)
                                   nil ".md")))
      (puthash key session my/markdown--sessions)
      (condition-case err
          (progn
            (my/markdown--attach-session session)
            (my/markdown--write-session session)
            (my/markdown--launch-server session frame t)
            (message "Starting Markdown preview for %s" (if (stringp key) key (buffer-name))))
        (error (my/markdown--stop-session session) (signal (car err) (cdr err)))))))

;; A reload from the earlier singleton implementation must not leave its
;; server, timer, or source hooks running without an entry in the new registry.
(when (boundp 'my/markdown--preview-process)
  (when (and (boundp 'my/markdown--preview-timer)
             (timerp my/markdown--preview-timer))
    (cancel-timer my/markdown--preview-timer))
  (when (and (boundp 'my/markdown--preview-buffer)
             (buffer-live-p my/markdown--preview-buffer))
    (with-current-buffer my/markdown--preview-buffer
      (remove-hook 'after-change-functions #'my/markdown--schedule-preview t)
      (remove-hook 'after-save-hook #'my/markdown--write-preview t)
      (remove-hook 'kill-buffer-hook #'my/markdown-preview-stop t)))
  (when (process-live-p my/markdown--preview-process)
    (delete-process my/markdown--preview-process))
  (when (and (boundp 'my/markdown--preview-file)
             (stringp my/markdown--preview-file)
             (string-prefix-p ".emacs-livedown-"
                              (file-name-nondirectory my/markdown--preview-file))
             (file-exists-p my/markdown--preview-file))
    (delete-file my/markdown--preview-file))
  (setq my/markdown--preview-process nil))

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

(remove-hook 'kill-emacs-hook #'my/markdown-preview-stop)
(add-hook 'kill-emacs-hook #'my/markdown-preview-stop-all)
(provide 'my-markdown-preview)
;;; my-markdown-preview.el ends here
