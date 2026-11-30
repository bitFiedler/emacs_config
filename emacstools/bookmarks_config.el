;;; bookmarks_config.el --- Orange bookmark styling -*- lexical-binding: t; -*-
(use-package bm
  :ensure t
  :config
  (global-set-key (kbd "<f2>") 'bm-toggle)
  (global-set-key (kbd "<C-f2>") 'bm-next)
  (global-set-key (kbd "<S-f2>") 'bm-previous)
  (global-set-key (kbd "<C-S-f2>") 'bm-remove-all-current-buffer)
  ;; Allow cross-buffer 'next'
  (setq bm-cycle-all-buffers t)
  (setq bm-highlight-style 'bm-highlight-only-line) ;; the first one
  )

;; Key Binding	Action
;; F2	            Toggle a bookmark on an off.
;; Shift F2	        Go Backward to previous bookmark.
;; Ctrl F2	        Go to next bookmark
;; Ctrl Shift F2	Clear all bookmarks in this file.
;; =============================================================================

(require 'hl-line)
(require 'color)
(require 'cl-lib)
(require 'term/tty-colors)

(defcustom my/bookmark-orange "DarkOrange1"
  "Original bookmark orange, used for the ribbon and line tint."
  :type 'color :group 'bm)
(defcustom my/bookmark-line-tint 0.18
  "Orange fraction blended into the hl-line background (0 to 1).
This is a color blend, not separate face opacity.  The actual background
opacity remains the same frame alpha used by hl-line.  After changing
this value, run `my/bookmarks-refresh-appearance'."
  :type 'float :group 'bm)

(defcustom my/bookmark-highlight-full-line t
  "Extend bookmark highlighting past the last character to the window edge.
When nil, highlight only the bookmarked line's text. Applies to normal
and persistent bookmarks in graphical and terminal frames. Run
`my/bookmarks-refresh-appearance' after changing this option."
  :type 'boolean :group 'bm)

(defcustom my/bookmark-graphical-icon-height 0.8
  "Graphical Nerd Font bookmark size, relative to the buffer font."
  :type 'float :group 'bm)

(defcustom my/bookmark-graphical-icon-padding 1
  "Graphical pixels before the bookmark glyph, keeping adjacent marks compact."
  :type 'natnum :group 'bm)

(defcustom my/bookmark-graphical-column-width 4
  "Minimum graphical gutter width in character columns for both symbols.
Unlike icon padding, this changes the space reserved beside the text.
Run `my/bookmarks-refresh-terminal-markers' after changing it."
  :type 'natnum :group 'bm)

(defcustom my/bookmark-terminal-markers t
  "Show Nerd Font ribbons and reserve a stable gutter in editing windows.
Applies to graphical and terminal windows; name retained for compatibility."
  :type 'boolean :group 'bm)
(defcustom my/bookmark-terminal-column-width 1
  "Minimum fixed terminal bookmark column width, in character cells.
Existing left margins are reused. A wider custom symbol may need more cells.
Run `my/bookmarks-refresh-appearance' after changing this value."
  :type 'integer :group 'bm)
(defcustom my/bookmark-terminal-symbol ""
  "Terminal bookmark ribbon (nf-fa-bookmark). The terminal needs a Nerd Font.
Use a simple character such as B if the terminal lacks that font."
  :type 'string :group 'bm)
(defcustom my/bookmark-terminal-low-color "yellow"
  "Bookmark fallback color for terminals with fewer than 256 colors."
  :type 'color :group 'bm)
(defface my/bookmark-terminal-marker
  '((t (:foreground "#FF7F00" :weight normal)))
  "Terminal ribbon with the same orange as the graphical bookmark."
  :group 'bm)

(defun my/bookmarks-color-rgb (name &optional frame)
  "Resolve NAME before terminal palette approximation, optionally on FRAME."
  (when (stringp name)
    (let ((standard (tty-color-standard-values (downcase name))))
      (if standard
          (mapcar (lambda (value) (/ value 65535.0)) standard)
        (color-name-to-rgb name (and (framep frame) frame))))))

(defun my/bookmarks-line-background (frame)
  "Return a subtle orange tint over FRAME's hl-line background."
  (let* ((base (or (my/bookmarks-color-rgb (face-background hl-line-face frame t) frame)
                   (my/bookmarks-color-rgb (face-background 'default frame t) frame)
                   '(0.0 0.0 0.0)))
         (orange (or (my/bookmarks-color-rgb my/bookmark-orange frame) '(1.0 0.5 0.0)))
         (amount (max 0.0 (min 1.0 my/bookmark-line-tint))))
    (apply #'color-rgb-to-hex
           (append (cl-mapcar (lambda (a b) (+ (* amount a) (* (- 1 amount) b)))
                              orange base)
                   '(2)))))

(defvar my/bookmarks--terminal-overlays nil
  "Window-specific terminal ribbons owned by this configuration.")
(defvar my/bookmarks--refreshing nil
  "Guard against recursive window changes during marker refresh.")

(defun my/bookmarks--terminal-margin (window active width)
  "Keep a stable WIDTH-column gutter on an ACTIVE WINDOW, reusing margins."
  (let* ((saved (window-parameter window 'my/bookmark-original-margins))
         (installed (window-parameter window 'my/bookmark-installed-margins))
         (current (window-margins window)))
    (if active
        (let* ((original (if (and saved (equal current installed)) (cdr saved) current))
               (desired (cons (max (or (car original) 0) width) (cdr original))))
          (set-window-parameter window 'my/bookmark-original-margins (cons t original))
          (set-window-parameter window 'my/bookmark-installed-margins desired)
          (unless (equal current desired)
            (set-window-margins window (car desired) (cdr desired))))
      (when saved
        (when (equal current installed)
          (set-window-margins window (cadr saved) (cddr saved)))
        (set-window-parameter window 'my/bookmark-original-margins nil)
        (set-window-parameter window 'my/bookmark-installed-margins nil)))))

(defun my/bookmarks--editing-window-p (window)
  "Whether WINDOW is an editing window that needs a stable marker column."
  (with-current-buffer (window-buffer window)
    (if (fboundp 'my/editing-line-numbers-buffer-p)
        (my/editing-line-numbers-buffer-p)
      (and (not (minibufferp))
           (not (string-prefix-p " " (buffer-name)))
           (not (string-prefix-p "*helm" (downcase (buffer-name))))
           (not (derived-mode-p 'special-mode 'dired-mode 'comint-mode
                                'term-mode 'vterm-mode 'eshell-mode))
           (or buffer-file-name
               (derived-mode-p 'prog-mode 'text-mode 'conf-mode 'fundamental-mode))))))

(defvar my/bookmarks--combined-originals (make-hash-table :test #'eq)
  "Original diagnostic strings temporarily owned by combined graphical marks.")
(defcustom my/bookmark-diagnostic-gap 1
  "Exact graphical pixel gap between a bookmark and its diagnostic icon."
  :type 'natnum :group 'bm)

(defcustom my/bookmark-diagnostic-invert-multiple t
  "Invert slot two when a graphical source line has multiple diagnostics.
Applies with or without a bookmark.  The highest-severity icon is retained."
  :type 'boolean :group 'bm)

(defun my/bookmarks--margin-display-string (icons)
  "Build direct margin specifications for ICONS and its pixel spacers.
Display strings do not interpret nested display properties.  Therefore each
spacer must be a top-level margin display, not a property inside its string."
  (mapconcat
   (lambda (index)
     (let* ((text (substring icons index (1+ index)))
            (display (get-text-property 0 'display text))
            (spec (if (and (eq (aref text 0) ?\s)
                           (eq (car-safe display) 'space))
                      display
                    text)))
       (propertize " " 'display `((margin left-margin) ,spec))))
   (number-sequence 0 (1- (length icons))) ""))

(defun my/bookmarks--combined-icon (bookmark-icon bookmark window)
  "Return one tightly composed graphical string for BOOKMARK in WINDOW.
Restore independent terminal indicators through window-specific copies."
  (let* ((begin (save-excursion (goto-char (overlay-start bookmark)) (line-beginning-position)))
         (end (save-excursion (goto-char begin) (min (point-max) (1+ (line-end-position)))))
         (diagnostics (cl-remove-if-not
                       (lambda (overlay)
                         (and (= begin (save-excursion
                                         (goto-char (overlay-start overlay))
                                         (line-beginning-position)))
                              (or (overlay-get overlay 'flycheck-error)
                                  (overlay-get overlay 'flymake-diagnostic))))
                       (overlays-in begin end)))
         (severity 0) (face nil))
    (dolist (overlay diagnostics)
      (let* ((error (overlay-get overlay 'flycheck-error))
             (diagnostic (overlay-get overlay 'flymake-diagnostic))
             (kind (if error (flycheck-error-level error)
                     (flymake-diagnostic-type diagnostic)))
             (rank (pcase kind ((or 'error :error) 3) ((or 'warning :warning) 2) (_ 1))))
        (when (> rank severity)
          (setq severity rank
                ;; Use the same severity palette regardless of which checker
                ;; happened to report first.  A bookmark must not recolor it.
                face (let* ((name (pcase rank (3 "error") (2 "warning") (_ "note")))
                            (shared (intern (concat "my/diagnostic-font-" name))))
                       (if (facep shared) shared
                         (if error (intern (format "flycheck-fringe-%s" kind))
                           (pcase rank (3 'flymake-error-fringe)
                             (2 'flymake-warning-fringe) (_ 'flymake-note-fringe)))))))
        (unless (gethash overlay my/bookmarks--combined-originals)
          (when-let* ((original (overlay-get overlay 'before-string)))
            (puthash overlay original my/bookmarks--combined-originals)
            (overlay-put overlay 'before-string nil)
            ;; Leave terminal rendering unchanged even in mixed GUI/TTY sessions.
            (dolist (terminal-window (get-buffer-window-list (overlay-buffer overlay) nil t))
              (unless (display-graphic-p (window-frame terminal-window))
                (let ((copy (make-overlay (overlay-start overlay) (overlay-end overlay)
                                          (overlay-buffer overlay))))
                  (overlay-put copy 'window terminal-window)
                  (overlay-put copy 'before-string original)
                  (push copy my/bookmarks--terminal-overlays))))))))
    (if (= severity 0) bookmark-icon
      (let ((icon (if (require 'nerd-icons nil t)
                      (let ((nerd-icons-scale-factor 1.0))
                        (nerd-icons-codicon
                         (pcase severity (3 "nf-cod-error") (2 "nf-cod-warning") (_ "nf-cod-info"))
                         :face face :height (if (boundp 'my/flycheck-icon-height)
                                                my/flycheck-icon-height 0.8)))
                    (propertize "!" 'face face))))
        (when (and my/bookmark-diagnostic-invert-multiple (> (length diagnostics) 1))
          (add-face-text-property 0 (length icon) '(:inverse-video t) nil icon))
        (put-text-property 0 (length icon) 'help-echo
                           (format "%d diagnostic%s on this line; highest severity shown"
                                   (length diagnostics) (if (= (length diagnostics) 1) "" "s")) icon)
        (concat bookmark-icon
                (propertize " " 'display `(space :width (,my/bookmark-diagnostic-gap)))
                icon)))))

(defun my/bookmarks--empty-bookmark-slot (window)
  "Reserve exactly the width of WINDOW's graphical bookmark glyph."
  (let* ((nerd-icons-scale-factor 1.0)
         (glyph (if (require 'nerd-icons nil t)
                    (nerd-icons-faicon "nf-fa-bookmark"
                                      :face 'my/bookmark-terminal-marker
                                      :height my/bookmark-graphical-icon-height)
                  my/bookmark-terminal-symbol))
         (width (with-selected-window window (max 1 (string-pixel-width glyph)))))
    (concat (propertize " " 'display `(space :width (,my/bookmark-graphical-icon-padding)))
            (propertize " " 'display `(space :width (,width))))))

(defun my/bookmarks--diagnostic-slots (window bookmarks)
  "Keep graphical diagnostic icons in slot two, even without BOOKMARKS."
  (when (and my/bookmark-terminal-markers (display-graphic-p (window-frame window)))
    (with-current-buffer (window-buffer window)
      (save-restriction
        (widen)
        (let ((lines (make-hash-table :test #'eql)))
          (dolist (bookmark bookmarks)
            (puthash (save-excursion (goto-char (overlay-start bookmark))
                                    (line-beginning-position)) t lines))
          (dolist (overlay (overlays-in (point-min) (point-max)))
            (when (and (or (overlay-get overlay 'flycheck-error)
                           (overlay-get overlay 'flymake-diagnostic))
                       (or (overlay-get overlay 'before-string)
                           (gethash overlay my/bookmarks--combined-originals)))
              (let ((line (save-excursion (goto-char (overlay-start overlay))
                                          (line-beginning-position))))
                (unless (gethash line lines)
                  (puthash line t lines)
                  (let* ((icon (my/bookmarks--combined-icon
                                (my/bookmarks--empty-bookmark-slot window) overlay window))
                         (marker (make-overlay line line (current-buffer))))
                    (overlay-put marker 'window window)
                    (overlay-put marker 'my/diagnostic-fixed-slot t)
                    (overlay-put marker 'before-string (my/bookmarks--margin-display-string icon))
                    (push marker my/bookmarks--terminal-overlays)))))))))))

(defun my/bookmarks-refresh-terminal-markers (&rest _)
  "Refresh window-specific Nerd Font ribbons while preserving existing margins."
  (unless my/bookmarks--refreshing
    (let ((my/bookmarks--refreshing t))
      (maphash (lambda (overlay string)
                 (when (overlay-buffer overlay) (overlay-put overlay 'before-string string)))
               my/bookmarks--combined-originals)
      (clrhash my/bookmarks--combined-originals)
      (mapc #'delete-overlay my/bookmarks--terminal-overlays)
      (setq my/bookmarks--terminal-overlays nil)
      (dolist (frame (frame-list))
        (dolist (window (window-list frame 'no-minibuffer))
          (let ((bookmarks
                 (when my/bookmark-terminal-markers
                   (with-current-buffer (window-buffer window)
                     (save-restriction
                       (widen)
                       (let ((lists (bm-lists))) (append (car lists) (cdr lists))))))))
            (my/bookmarks--terminal-margin
             window
             (and my/bookmark-terminal-markers
                  (or bookmarks (my/bookmarks--editing-window-p window)))
             (max (if (display-graphic-p frame) my/bookmark-graphical-column-width 1)
                  my/bookmark-terminal-column-width
                  (string-width my/bookmark-terminal-symbol)))
            (dolist (bookmark bookmarks)
              (let* ((marker (make-overlay (overlay-start bookmark) (overlay-end bookmark)
                                            (overlay-buffer bookmark)))
                     (icon (if (and (display-graphic-p frame) (require 'nerd-icons nil t))
                               (let ((nerd-icons-scale-factor 1.0))
                                 (concat (propertize " " 'display
                                                     `(space :width (,my/bookmark-graphical-icon-padding)))
                                         (nerd-icons-faicon "nf-fa-bookmark"
                                                           :face 'my/bookmark-terminal-marker
                                                           :height my/bookmark-graphical-icon-height)))
                             (propertize my/bookmark-terminal-symbol
                                         'face 'my/bookmark-terminal-marker))))
                (when (display-graphic-p frame)
                  (with-current-buffer (overlay-buffer bookmark)
                    (setq icon (my/bookmarks--combined-icon icon bookmark window))))
                (overlay-put marker 'window window)
                (overlay-put marker 'my/bookmark-terminal t)
                (overlay-put marker 'before-string
                             (if (display-graphic-p frame)
                                 (my/bookmarks--margin-display-string icon)
                               (propertize " " 'display `((margin left-margin) ,icon))))
                (push marker my/bookmarks--terminal-overlays)))
            (my/bookmarks--diagnostic-slots window bookmarks)))))))

(defun my/bookmarks--after-edit (_overlay after &rest _)
  "Follow the bookmark after its upstream edit hook adjusts its bounds."
  (when after (my/bookmarks-refresh-terminal-markers)))

(dolist (function '(bm-bookmark-add bm-bookmark-remove bm-redraw-bookmarks))
  (unless (advice-member-p #'my/bookmarks-refresh-terminal-markers function)
    (advice-add function :after #'my/bookmarks-refresh-terminal-markers)))
(dolist (function '(bm-freeze bm-freeze-in-front))
  (unless (advice-member-p #'my/bookmarks--after-edit function)
    (advice-add function :after #'my/bookmarks--after-edit)))
(with-eval-after-load 'flycheck
  (advice-add 'flycheck--setup-highlighting :after #'my/bookmarks-refresh-terminal-markers))
(with-eval-after-load 'flymake
  (advice-add 'flymake--handle-report :after #'my/bookmarks-refresh-terminal-markers))
(add-hook 'flycheck-after-syntax-check-hook #'my/bookmarks-refresh-terminal-markers)
(add-hook 'window-state-change-functions #'my/bookmarks-refresh-terminal-markers)

;; Original orange ribbon; hl-line-like tint instead of a solid color slab.
(defun my/bookmarks-refresh-appearance (&rest _)
  "Apply bookmark colors and ribbon markers, including existing bookmarks."
  (interactive)
  ;; Apply future-frame defaults separately; nil would rewrite every frame.
  (dolist (frame (cons t (frame-list)))
    (let* ((limited (and (framep frame) (not (display-graphic-p frame))
                         (< (display-color-cells frame) 256)))
           (orange (apply #'color-rgb-to-hex
                          (append (or (my/bookmarks-color-rgb my/bookmark-orange frame)
                                      '(1.0 0.5 0.0)) '(2))))
           (background (if limited my/bookmark-terminal-low-color
                         (my/bookmarks-line-background frame)))
           (foreground (if limited "black" 'unspecified)))
      (dolist (face '(bm-face bm-persistent-face))
        (set-face-attribute face frame :background background :foreground foreground
                            :box nil :inverse-video nil
                            :extend my/bookmark-highlight-full-line))
      (dolist (face '(bm-fringe-face bm-fringe-persistent-face my/bookmark-terminal-marker))
        (set-face-attribute face frame
                            :foreground (if limited my/bookmark-terminal-low-color orange)
                            :background 'unspecified :box nil :inverse-video nil))))
  (set-face-attribute 'my/bookmark-terminal-marker nil :weight 'normal)
  (set-face-attribute 'my/bookmark-terminal-marker t :weight 'normal)
  ;; BM retains line highlighting; our per-window font overlays own the markers.
  (setq bm-highlight-style 'bm-highlight-only-line)
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (> (bm-count) 0)
        (let ((lists (bm-lists)))
          (dolist (bookmark (append (car lists) (cdr lists)))
            (overlay-put bookmark 'before-string nil)))
        (bm-redraw-bookmarks))))
  (my/bookmarks-refresh-terminal-markers)
  (force-mode-line-update t))

(add-hook 'enable-theme-functions #'my/bookmarks-refresh-appearance)
(add-hook 'after-make-frame-functions #'my/bookmarks-refresh-appearance)
(my/bookmarks-refresh-appearance)
