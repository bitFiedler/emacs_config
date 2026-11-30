;;; my-flycheck-appearance.el --- Readable diagnostic markers -*- lexical-binding: t; -*-

(require 'color)
(require 'cl-lib)
(load (expand-file-name "my-shellcheck-help.el"
                        (file-name-directory (or load-file-name buffer-file-name))) nil t)

(defgroup my/flycheck-appearance nil "Personal Flycheck presentation." :group 'tools)
(defcustom my/flycheck-graphical-marker-style 'font
  "Graphical marker rendering: scalable font glyphs or fringe bitmaps."
  :type '(choice (const font) (const bitmap)) :group 'my/flycheck-appearance)
(defcustom my/flycheck-icon-height 0.8
  "Font icon height relative to buffer text; terminals control their own size."
  :type 'float :group 'my/flycheck-appearance)
(defcustom my/flycheck-icon-left-padding 4
  "Graphical pixels reserved before diagnostic glyphs to avoid edge clipping.
Run `my/flycheck-appearance-apply' after changing this option."
  :type 'natnum :group 'my/flycheck-appearance)

(defcustom my/diagnostic-icon-spacing 1
  "Graphical pixels after a diagnostic glyph; terminals retain one space."
  :type 'natnum :group 'my/flycheck-appearance)

(defun my/diagnostic-icon-space ()
  "Return compact graphical spacing, or an ordinary terminal space."
  (if (display-graphic-p)
      (propertize " " 'display `(space :width (,my/diagnostic-icon-spacing)))
    " "))

(defun my/flycheck--minimum-margin (&optional frame)
  "Columns needed for an icon, spacing and graphical safety padding on FRAME."
  (+ 2 (if (display-graphic-p frame)
           (ceiling (/ (float my/flycheck-icon-left-padding)
                       (max 1 (frame-char-width frame))))
         0)))

(defcustom my/flycheck-underline-style 'line
  "Diagnostic underline style.  Reload/apply after changing this option."
  :type '(choice (const line) (const wave)) :group 'my/flycheck-appearance)
(defcustom my/flycheck-background-tint 0.14
  "Amount of diagnostic color mixed into the background, from zero to one."
  :type 'float :group 'my/flycheck-appearance)
(defcustom my/flycheck-colors
  '((error . "#ff6b6b") (warning . "#ffbf47") (info . "#63c5ef"))
  "Colors of diagnostic icons and underlines."
  :type '(alist :key-type symbol :value-type color) :group 'my/flycheck-appearance)

(defvar-local my/flycheck--saved-margin nil)
(defvar-local my/flycheck--installed-margin nil)
(defvar flycheck-mode)
(defvar flycheck-indication-mode)
(autoload 'flycheck-mode "flycheck" nil t)

(defcustom my/diagnostics-prefer-eglot t
  "Use Eglot/Flymake instead of Flycheck while Eglot manages a buffer."
  :type 'boolean :group 'my/flycheck-appearance)
(defvar-local my/diagnostics--original-markers nil)
(defvar my/diagnostics--refreshing nil)

(defun my/diagnostics--rank (overlay)
  "Return diagnostic severity rank for OVERLAY."
  (let ((error (overlay-get overlay 'flycheck-error))
        (diagnostic (overlay-get overlay 'flymake-diagnostic)))
    (if error
        (pcase (flycheck-error-level error) ('error 3) ('warning 2) (_ 1))
      (when diagnostic
        (let ((severity (flymake--lookup-type-property
                         (flymake-diagnostic-type diagnostic) 'severity 0)))
          (cond ((>= severity (warning-numeric-level :error)) 3)
                ((>= severity (warning-numeric-level :warning)) 2) (t 1)))))))

(defun my/diagnostics-one-marker-per-line (&rest _)
  "Keep only the highest-severity diagnostic marker per source line.
All diagnostics, underlines and navigation remain available.  This changes
only before-strings, including when both engines have been enabled manually."
  (unless my/diagnostics--refreshing
    (let ((my/diagnostics--refreshing t)
          (winners (make-hash-table :test #'eql))
          (next nil))
      ;; Release the previous bookmark composition before choosing new winners.
      (when (boundp 'my/bookmarks--combined-originals)
        (maphash (lambda (overlay string)
                   (when (overlay-buffer overlay) (overlay-put overlay 'before-string string)))
                 my/bookmarks--combined-originals)
        (clrhash my/bookmarks--combined-originals))
      (save-restriction
        (widen)
        (dolist (overlay (overlays-in (point-min) (point-max)))
          (when-let* ((rank (my/diagnostics--rank overlay)))
            (let* ((original (or (overlay-get overlay 'before-string)
                                 (cdr (assq overlay my/diagnostics--original-markers))))
                   (line (save-excursion (goto-char (overlay-start overlay))
                                         (line-beginning-position)))
                   (winner (gethash line winners)))
              (when original
                (push (cons overlay original) next)
                (overlay-put overlay 'before-string nil)
                (when (or (not winner) (> rank (car winner)))
                  (puthash line (list rank overlay original) winners)))))))
      (setq my/diagnostics--original-markers next)
      (maphash (lambda (_ winner) (overlay-put (nth 1 winner) 'before-string (nth 2 winner)))
               winners)
      (when (fboundp 'my/bookmarks-refresh-terminal-markers)
        (my/bookmarks-refresh-terminal-markers)))))

(defun my/flycheck-enable-in-programming-buffer ()
  "Use Flymake for Eglot-managed buffers, otherwise Flycheck in code buffers."
  (cond
   ((or (equal (buffer-name) "*scratch*")
        (and my/diagnostics-prefer-eglot (bound-and-true-p eglot--managed-mode)))
    (when (bound-and-true-p flycheck-mode)
      (flycheck-mode -1)))
   ((derived-mode-p 'prog-mode)
    (flycheck-mode 1)))
  (my/diagnostics-one-marker-per-line))

(defun my/flycheck--margins ()
  "Use the chosen graphical markers, or terminal margin glyphs.
Preserve existing larger margins and the right margin and fringes."
  (let ((bitmap (and (display-graphic-p)
                     (eq my/flycheck-graphical-marker-style 'bitmap))))
    (when flycheck-mode
      (setq-local flycheck-indication-mode
                  (if bitmap 'left-fringe 'left-margin)))
    (if (and flycheck-mode (not bitmap))
	(progn
          (unless my/flycheck--saved-margin
            (setq my/flycheck--saved-margin (list left-margin-width)))
          (setq-local left-margin-width (max (my/flycheck--minimum-margin) (or left-margin-width 0)))
          (setq my/flycheck--installed-margin left-margin-width))
      (when my/flycheck--saved-margin
	(when (equal left-margin-width my/flycheck--installed-margin)
          (setq-local left-margin-width (car my/flycheck--saved-margin)))
	(setq my/flycheck--saved-margin nil my/flycheck--installed-margin nil))))
  (dolist (window (get-buffer-window-list nil nil t))
    (set-window-margins window left-margin-width (cdr (window-margins window)))))

(defun my/flycheck--sync-window-margins (&rest _)
  "Keep each displayed Flycheck gutter wide enough after splits/buffer changes.
Window margins are independent of the buffer default.  Preserve larger gutters
and right margins, and avoid setting unchanged geometry from a window hook."
  (dolist (frame (frame-list))
    (dolist (window (window-list frame 'no-minibuffer))
      (with-current-buffer (window-buffer window)
        (when (or (and (bound-and-true-p flycheck-mode)
                       (eq flycheck-indication-mode 'left-margin))
                  (and (bound-and-true-p flymake-mode)
                       (eq (bound-and-true-p flymake-indicator-type) 'margins)))
          (let* ((margins (window-margins window))
                 (width (max (my/flycheck--minimum-margin frame)
                             (or left-margin-width 0) (or (car margins) 0))))
            (unless (equal (car margins) width)
              (set-window-margins window width (cdr margins)))))))))

(defconst my/flycheck--bitmaps
  ;; Rasterized from bundled fonts/SymbolsNerdFontMono/NFM.ttf Codicons:
  ;; error U+EA87, warning U+EA6C, info U+EA74.  8x16 and 16x16 pixels.
  '((error
     [#x00 #x00 #x3C #x66 #x42 #x81 #xA5 #x99 #x99 #xBD #x81 #x42 #x66 #x18 #x00 #x00]
     [#x07E0 #x0E78 #x300C #x6006 #x4002 #xC423 #xC663 #x8383 #x8183 #xC243 #xC663 #x6006 #x3004 #x3818 #x0FF0 #x03C0])
    (warning
     [#x00 #x00 #x18 #x18 #x18 #x24 #x24 #x3C #x42 #x5A #x42 #x81 #x81 #xFF #x00 #x00]
     [#x0180 #x0180 #x03C0 #x0240 #x0660 #x0420 #x0DB0 #x0990 #x1998 #x1188 #x318C #x2004 #x6186 #x4182 #xC003 #xFFFF])
    (info
     [#x00 #x00 #x3C #x66 #x42 #x81 #x81 #x81 #x99 #x99 #x81 #x42 #x66 #x3C #x00 #x00]
     [#x07C0 #x1FF0 #x301C #x6004 #x4006 #xC182 #xC003 #x8183 #x8183 #xC183 #xC182 #x4006 #x6004 #x300C #x1E78 #x07E0]))
  "Nerd Font-derived diagnostic fringe bitmaps.")

(defun my/flycheck--define-bitmaps ()
  "Install narrow/wide graphical icons without resizing any fringe."
  (when (fboundp 'define-fringe-bitmap)
    (dolist (entry my/flycheck--bitmaps)
      (let* ((level (car entry))
             (small (intern (format "my-flycheck-%s" level)))
             (large (intern (format "my-flycheck-%s-wide" level))))
        (define-fringe-bitmap small (nth 1 entry) 16 8 'center)
        (define-fringe-bitmap large (nth 2 entry) 16 16 'center)
        (put level 'flycheck-fringe-bitmaps (cons small large))))))

(defun my/flycheck--icon (level)
  "Return a LEVEL icon with compact graphical or one-cell terminal spacing."
  (let* ((face (intern (format "flycheck-fringe-%s" level)))
         (name (format "nf-cod-%s" level))
         (fallback (pcase level ('error "!") ('warning "!") (_ "i"))))
    (concat (when (and (display-graphic-p) (> my/flycheck-icon-left-padding 0))
              (propertize " " 'display
                          `(space :width (,my/flycheck-icon-left-padding))))
            (if (require 'nerd-icons nil t)
                (let ((nerd-icons-scale-factor 1.0))
                  (nerd-icons-codicon name :face face :height my/flycheck-icon-height))
              (propertize fallback 'face face))
            (my/diagnostic-icon-space))))

(defun my/flycheck-appearance-apply (&rest _)
  "Apply diagnostic icons and faces, including after theme/frame changes."
  (interactive)
  (when (featurep 'flycheck)
    (my/flycheck--define-bitmaps)
    (dolist (entry my/flycheck-colors)
      (let* ((level (car entry)) (color (cdr entry))
             (face (intern (format "flycheck-%s" level)))
             (marker-face (intern (format "flycheck-fringe-%s" level))))
        (put level 'flycheck-margin-spec (my/flycheck--icon level))
        (put level 'flycheck-margin-continuation "  ")
        (set-face-attribute marker-face nil :foreground color :weight 'normal)
        (set-face-attribute face nil
                            :underline `(:style ,my/flycheck-underline-style :color ,color))
        (dolist (frame (frame-list))
          (let* ((base (or (color-name-to-rgb (face-background 'default frame t))
                           '(0.0 0.0 0.0)))
                 (rgb (color-name-to-rgb color))
                 (amount (max 0.0 (min 1.0 my/flycheck-background-tint))))
            (set-face-attribute
             face frame :background
             (if (= amount 0) 'unspecified
               (apply #'color-rgb-to-hex
                      (append (cl-mapcar (lambda (a b) (+ (* amount a) (* (- 1 amount) b)))
                                         rgb base) '(2)))))))))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (bound-and-true-p flycheck-mode)
          (my/flycheck--margins)
          ;; Update existing markers without starting a checker or server.
          (dolist (overlay (overlays-in (point-min) (point-max)))
            (when-let* ((err (overlay-get overlay 'flycheck-error)))
              (flycheck--setup-highlighting err overlay))))))))

(defun my/diagnostic-font--flymake-display (original type where)
  "Preserve a real font face on Flymake margin strings.
Flymake's generic wrapper may replace the glyph's family with nested face
inheritance; that can yield a missing-glyph box.  Keep its mouse/help properties."
  (let ((display (funcall original type where)))
    (when (and (eq where 'margins) (stringp (cadr display)))
      (let* ((kind (flymake--lookup-type-property type 'flymake-type-name))
             (face (and kind (intern (format "my/diagnostic-font-%s" kind)))))
        (when (and face (facep face))
          (add-text-properties 0 (length (cadr display))
                               (list 'face face 'font-lock-face face)
                               (cadr display)))))
    display))

(defun my/diagnostic-font-markers-flymake (&rest _)
  "Use Nerd Font margin symbols for Flymake, including Eglot diagnostics."
  (when (boundp 'flymake-indicator-type)
    (setq-default flymake-indicator-type 'margins
          flymake-margin-indicator-position 'left-margin
          flymake-autoresize-margins nil
          flymake-margin-indicators-string
          (mapcar
           (lambda (entry)
             (let* ((kind (car entry)) (name (cadr entry)) (face (caddr entry))
                    (icon (if (require 'nerd-icons nil t)
                              (let ((nerd-icons-scale-factor 1.0))
                                (nerd-icons-codicon name :face face
                                                   :height my/flycheck-icon-height))
                            (propertize "!" 'face face))))
               (let ((font-face (intern (format "my/diagnostic-font-%s" kind))))
                 (unless (facep font-face) (make-face font-face))
                 (set-face-attribute font-face nil :inherit 'default
                                     :foreground (alist-get (if (eq kind 'note) 'info kind)
                                                            my/flycheck-colors)
                                     :background 'unspecified :box nil :underline nil
                                     :weight 'normal :slant 'normal
                                     :family (or (plist-get (get-text-property 0 'face icon) :family)
                                                 "Symbols Nerd Font Mono")
                                     :height my/flycheck-icon-height)
                 (list kind icon font-face))))
           '((error "nf-cod-error" flymake-error-fringe)
             (warning "nf-cod-warning" flymake-warning-fringe)
             (note "nf-cod-info" flymake-note-fringe))))
    (dolist (entry flymake-margin-indicators-string)
      (put (intern (format "flymake-%s" (car entry)))
           'flymake-margin-string (cdr entry)))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (bound-and-true-p flymake-mode)
          (setq-local flymake-indicator-type 'margins
                      flymake-margin-indicator-position 'left-margin
                      flymake-autoresize-margins nil
                      left-margin-width (max (my/flycheck--minimum-margin)
                                             (or left-margin-width 0)))
          (dolist (overlay (overlays-in (point-min) (point-max)))
            (when-let* ((diagnostic (overlay-get overlay 'flymake-diagnostic)))
              (overlay-put overlay 'before-string
                           (propertize "!" 'display
                                       (flymake--bs-display
                                        (flymake-diagnostic-type diagnostic) 'margins))))))))
    (my/flycheck--sync-window-margins)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer (my/diagnostics-one-marker-per-line)))))

(with-eval-after-load 'flymake
  (advice-add 'flymake--bs-display :around #'my/diagnostic-font--flymake-display)
  (add-hook 'flymake-mode-hook #'my/diagnostic-font-markers-flymake)
  (advice-add 'flymake--handle-report :after #'my/diagnostics-one-marker-per-line)
  (my/diagnostic-font-markers-flymake))

(with-eval-after-load 'flycheck
  (add-hook 'flycheck-mode-hook #'my/flycheck--margins)
  (advice-add 'flycheck--setup-highlighting :after #'my/diagnostics-one-marker-per-line)
  (add-hook 'flycheck-after-syntax-check-hook #'my/diagnostics-one-marker-per-line)
  (my/flycheck-appearance-apply))
(add-hook 'enable-theme-functions #'my/flycheck-appearance-apply)
(add-hook 'after-make-frame-functions #'my/flycheck-appearance-apply)
(add-hook 'prog-mode-hook #'my/flycheck-enable-in-programming-buffer)
(add-hook 'eglot-managed-mode-hook #'my/flycheck-enable-in-programming-buffer)
(defun my/diagnostics-refresh-all (&rest _)
  "Refresh line marker aggregation without starting any checker."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer (my/diagnostics-one-marker-per-line))))
(advice-add 'my/flycheck-appearance-apply :after #'my/diagnostics-refresh-all)
(add-hook 'window-configuration-change-hook #'my/flycheck--sync-window-margins)
(add-hook 'window-buffer-change-functions #'my/flycheck--sync-window-margins)
(add-hook 'window-size-change-functions #'my/flycheck--sync-window-margins)
(my/flycheck--sync-window-margins)

;; A targeted reload also activates checks in existing programming buffers.
(dolist (buffer (buffer-list))
  (with-current-buffer buffer
    (when (or (equal (buffer-name) "*scratch*")
              (derived-mode-p 'prog-mode))
      (my/flycheck-enable-in-programming-buffer))))

(provide 'my-flycheck-appearance)
;;; my-flycheck-appearance.el ends here
