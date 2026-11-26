;;; my-emacs-geometry.el --- Frame geometry management -*- lexical-binding: t; -*-

;;; Code:

(require 'cl-lib)

(defgroup my-emacs-geometry nil
  "Manage Emacs frame geometry."
  :group 'frames
  :prefix "my/geometry-")

(defcustom my/geometry-file
  (expand-file-name "frame-geometry.el" user-emacs-directory)
  "File containing saved frame dimensions."
  :type 'file
  :group 'my-emacs-geometry)

(defcustom my/geometry-default
  '(:width 180 :height 53)
  "Default frame dimensions in character columns and rows."
  :type 'plist
  :group 'my-emacs-geometry)

(defcustom my/geometry-fallback-scale 0.85
  "Fraction of monitor work area used when restored geometry does not fit.
Use a number greater than zero and at most one.  Both dimensions are
reduced, leaving room around the frame.  Nil disables automatic fitting."
  :type '(choice (const :tag "Disabled" nil) (float :tag "Work area fraction"))
  :group 'my-emacs-geometry)

(defvar my/geometry--fitting nil)

(defun my/geometry-fit-frame (&optional frame requested)
  "Fit oversized graphical FRAME to its monitor's usable work area.
REQUESTED is an optional saved character-size plist, checked even if the
window manager already clamped the actual frame.  Otherwise check only
actual dimensions.  Preserve frames that fit and explicit fullscreen or
maximized frames.  Window positioning is best effort on Wayland."
  (interactive)
  (let ((frame (or frame (selected-frame))))
    (when (and (not my/geometry--fitting) (frame-live-p frame)
               (display-graphic-p frame)
               (null (frame-parameter frame 'fullscreen))
               (numberp my/geometry-fallback-scale)
               (< 0 my/geometry-fallback-scale)
               (<= my/geometry-fallback-scale 1))
      (let* ((attrs (frame-monitor-attributes frame))
             (area (or (alist-get 'workarea attrs) (alist-get 'geometry attrs))))
        (when (and (= (length area) 4) (cl-every #'numberp area)
                   (> (nth 2 area) 0) (> (nth 3 area) 0))
          (let* ((edges (frame-edges frame 'outer-edges))
                 (outer-width (- (nth 2 edges) (nth 0 edges)))
                 (outer-height (- (nth 3 edges) (nth 1 edges)))
                 ;; Account for fringes, bars and window-manager decorations.
                 (extra-width (max 0 (- outer-width (frame-text-width frame))))
                 (extra-height (max 0 (- outer-height (frame-text-height frame))))
                 (wanted-width (if requested
                                   (+ extra-width (* (plist-get requested :width)
                                                     (frame-char-width frame)))
                                 outer-width))
                 (wanted-height (if requested
                                    (+ extra-height (* (plist-get requested :height)
                                                       (frame-char-height frame)))
                                  outer-height))
                 (area-width (nth 2 area)) (area-height (nth 3 area)))
            (when (or (> wanted-width area-width) (> wanted-height area-height)
                      (> outer-width area-width) (> outer-height area-height))
              (let* ((my/geometry--fitting t)
                     (width (floor (* area-width my/geometry-fallback-scale)))
                     (height (floor (* area-height my/geometry-fallback-scale)))
                     (frame-resize-pixelwise t))
                (set-frame-size frame (max 1 (- width extra-width))
                                (max 1 (- height extra-height)) t)
                (set-frame-position frame
                                    (+ (nth 0 area) (/ (- area-width width) 2))
                                    (+ (nth 1 area) (/ (- area-height height) 2)))))))))))

(defun my/geometry-fit-restored-frame ()
  "Check restored size after startup fonts and display data are available."
  (let* ((saved (my/geometry-load))
         (requested (list :width (max 1 (- (plist-get saved :width) 2))
                          :height (plist-get saved :height))))
    (my/geometry-fit-frame nil requested)))

(defun my/geometry-load ()
  "Load saved frame dimensions or return defaults."
  (let ((geometry
         (when (file-readable-p my/geometry-file)
           (condition-case nil
               (with-temp-buffer
                 (insert-file-contents my/geometry-file)
                 (goto-char (point-min))
                 (read (current-buffer)))
             (error nil)))))
    (if (and (listp geometry)
             (integerp (plist-get geometry :width))
             (> (plist-get geometry :width) 0)
             (integerp (plist-get geometry :height))
             (> (plist-get geometry :height) 0))
        geometry
      my/geometry-default)))

(defun my/geometry-save ()
  "Save the selected graphical frame dimensions."
  (when (display-graphic-p)
    (let ((geometry
           (list :width (frame-width)
                 :height (frame-height))))
      (with-temp-file my/geometry-file
        (prin1 geometry (current-buffer))
        (insert "\n")))))

(add-hook 'kill-emacs-hook #'my/geometry-save)
(add-hook 'window-setup-hook #'my/geometry-fit-restored-frame)
(add-hook 'after-make-frame-functions #'my/geometry-fit-frame)
;; Also catch growth after a DPI/font change on a smaller monitor.
(add-hook 'window-size-change-functions #'my/geometry-fit-frame)

(provide 'my-emacs-geometry)

;;; my-emacs-geometry.el ends here
