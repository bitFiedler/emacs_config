;;; my-device-font.el --- Monitor-aware graphical font sizes -*- lexical-binding: t; -*-

(defgroup my/device-font nil
  "Graphical editing fonts selected by monitor DPI, with hostname fallback."
  :group 'faces)

(defcustom my/device-font-family "JetBrains Mono"
  "Font family used for graphical editing frames."
  :type 'string
  :group 'my/device-font)

(defcustom my/device-font-sizes
  '(("N900D9658" . 9) ("mp-linux" . 11))
  "Short hostnames and their graphical font sizes in points.
Matching ignores case and domain suffixes.  Unlisted devices use
`my/device-font-default-size'."
  :type '(alist :key-type string :value-type integer)
  :group 'my/device-font)

(defcustom my/device-font-default-size 11
  "Graphical font size in points for devices not listed explicitly."
  :type 'integer
  :group 'my/device-font)

(defcustom my/device-font-use-monitor-dpi t
  "Use monitor DPI when available, falling back to hostname settings."
  :type 'boolean
  :group 'my/device-font)

(defcustom my/device-font-dpi-sizes '((140 . 13) (110 . 12) (0 . 11))
  "Minimum effective DPI and corresponding font sizes in points.
The highest matching threshold wins; order does not matter.  Effective
DPI is the reported horizontal pixel density divided by the frame scale
factor, to avoid applying compositor scaling twice."
  :type '(alist :key-type number :value-type number)
  :group 'my/device-font)

(defcustom my/device-font-monitor-max-size 13
  "Maximum font size in points selected automatically from monitor DPI.
Hostname fallback sizes are independent of this limit."
  :type 'number
  :group 'my/device-font)

(defcustom my/device-font-laptop-font-size 10
  "Font size in points on the N900D9658 laptop and its Dell 24-inch displays.
Nil uses the regular monitor DPI thresholds."
  :type '(choice (const :tag "Use DPI thresholds" nil) number)
  :group 'my/device-font)

(defcustom my/device-font-monitor-interval 2
  "Seconds between monitor checks; nil disables automatic move detection.
Run `my/apply-device-font' after changing this interval."
  :type '(choice (const :tag "Manual checks only" nil) (number :tag "Seconds"))
  :group 'my/device-font)

(defvar my/device-font--timer nil)
(defvar my/device-font--wslg-monitor-cache nil)

(defun my/device-font--read-wslg-monitors (file size)
  "Read the latest Weston monitor layout from the end of FILE of byte SIZE."
  (with-temp-buffer
    (insert-file-contents-literally file nil (max 0 (- size 131072)) size)
    (let ((number "\\(-?[0-9]+\\)") layout)
      (while (re-search-forward
              (format "rdpMonitor\\[\\([0-9]+\\)\\]: weston x:%s, y:%s, width:%s, height:%s"
                      number number number number)
              nil t)
        (let ((index (match-string 1))
              (geometry (mapcar (lambda (n) (string-to-number (match-string n)))
                                '(2 3 4 5))))
          (when (equal index "0") (setq layout nil))
          (forward-line 1)
          (when (looking-at
                 (format ".*rdpMonitor\\[%s\\]: physicalWidth:\\([0-9]+\\), physicalHeight:\\([0-9]+\\)"
                         index))
            (let ((mm (list (string-to-number (match-string 1))
                            (string-to-number (match-string 2)))))
              (push (cons geometry mm) layout)))))
      layout)))

(defun my/device-font--wslg-size (geometry)
  "Return the size for an exact match to GEOMETRY in the WSLg monitor layout."
  (let ((file "/mnt/wslg/weston.log"))
    (condition-case nil
        (when-let* ((attrs (file-attributes file))
                    (size (file-attribute-size attrs)))
          (let ((signature (list (file-attribute-inode-number attrs)
                                 (file-attribute-modification-time attrs) size)))
            (unless (equal signature (car my/device-font--wslg-monitor-cache))
              (setq my/device-font--wslg-monitor-cache
                    (cons signature (my/device-font--read-wslg-monitors file size))))
            ;; Mirrored outputs may share geometry but have different sizes.
            (let (matches)
              (dolist (monitor (cdr my/device-font--wslg-monitor-cache))
                (when (equal geometry (car monitor))
                  (push (cdr monitor) matches)))
              (setq matches (delete-dups matches))
              (when (= (length matches) 1) (car matches)))))
      (file-error nil))))

(defun my/device-font-monitor-info (&optional frame)
  "Return monitor geometry, physical DPI, scale and effective DPI for FRAME.
Return nil for terminals or unavailable/implausible monitor dimensions."
  (let ((frame (or frame (selected-frame))))
    (when (display-graphic-p frame)
      (let* ((attrs (frame-monitor-attributes frame))
             (geometry (alist-get 'geometry attrs))
             (mm (alist-get 'mm-size attrs))
             (width (nth 2 geometry))
             (mm-width (car mm))
             (scale (frame-scale-factor frame))
             (wslg-mm (and (not (and (numberp mm-width) (> mm-width 0)))
                           (numberp scale) (= scale 1)
                           (eq (window-system frame) 'pgtk)
                           (equal (alist-get 'name attrs) "rdp")
                           (my/device-font--wslg-size geometry))))
        (when wslg-mm (setq mm wslg-mm mm-width (car mm)))
        (when (and (numberp width) (> width 0)
                   (numberp mm-width) (> mm-width 0)
                   (numberp scale) (> scale 0))
          (let ((dpi (/ (* 25.4 width) mm-width)))
            (when (<= 50 dpi 500)
              (append (list :geometry geometry :mm-size mm :dpi dpi :scale scale
                            :effective-dpi (/ dpi scale))
                      (when wslg-mm '(:size-source wslg))))))))))

(defun my/device-font-size (&optional hostname)
  "Return the font size for HOSTNAME, defaulting to `system-name'."
  (let ((host (car (split-string (or hostname (system-name)) "\\." t))))
    (or (cdr (assoc-string host my/device-font-sizes t))
        my/device-font-default-size)))

(defun my/device-font-wsl-display-p (monitor-info)
  "Return non-nil for the N900D9658 laptop panel or a Dell 24-inch display."
  (and (member (plist-get monitor-info :mm-size) '((309 174) (527 296)))
       (equal (downcase (car (split-string (system-name) "\\." t))) "n900d9658")))

(defun my/device-font-frame-size (&optional frame)
  "Return the monitor-selected font size for FRAME, or the device fallback."
  (let* ((info (and my/device-font-use-monitor-dpi
                    (my/device-font-monitor-info frame)))
         (dpi (plist-get info :effective-dpi))
         (threshold nil)
         (size nil))
    (when dpi
      (dolist (entry my/device-font-dpi-sizes)
        (when (and (<= (car entry) dpi)
                   (or (null threshold) (> (car entry) threshold)))
          (setq threshold (car entry) size (cdr entry)))))
    (cond
     ((and my/device-font-laptop-font-size (my/device-font-wsl-display-p info))
      my/device-font-laptop-font-size)
     (size (min size my/device-font-monitor-max-size))
     (t (my/device-font-size)))))

(defun my/device-font (&optional frame)
  "Return the graphical font specification for FRAME's monitor or device."
  (format "%s-%s" my/device-font-family (my/device-font-frame-size frame)))

(defun my/fontify-frame (&optional frame)
  "Apply the monitor-aware editing font to graphical FRAME."
  (let ((frame (or frame (selected-frame))))
    (when (display-graphic-p frame)
      (let ((font (my/device-font frame)))
        (unless (equal (frame-parameter frame 'font) font)
          (set-frame-parameter frame 'font font)))
      (set-frame-parameter frame 'my/device-font-state
                           (my/device-font--state frame)))))

(defun my/device-font--state (frame)
  "Return the monitor/configuration signature for FRAME."
  (list (and my/device-font-use-monitor-dpi
             (my/device-font-monitor-info frame))
        my/device-font-use-monitor-dpi my/device-font-family
        my/device-font-monitor-max-size my/device-font-laptop-font-size
        (copy-tree my/device-font-dpi-sizes)
        (copy-tree my/device-font-sizes) my/device-font-default-size))

(defun my/device-font--check-monitors ()
  "Update graphical frames whose monitor or font configuration changed.
Do not repeatedly reset a manually changed font on an unchanged monitor."
  (dolist (frame (frame-list))
    (when (and (frame-live-p frame) (display-graphic-p frame))
      (condition-case err
          (unless (equal (frame-parameter frame 'my/device-font-state)
                         (my/device-font--state frame))
            (my/fontify-frame frame))
        (error (message "Monitor font update: %s" (error-message-string err)))))))

(defun my/device-font-describe ()
  "Report selected frame's monitor DPI, scaling and chosen font."
  (interactive)
  (let ((info (my/device-font-monitor-info)))
    (message "Monitor %S; configured font %s%s"
             info (my/device-font)
             (if (and info my/device-font-use-monitor-dpi)
                 "" " (hostname fallback)"))))

(defun my/apply-device-font ()
  "Apply monitor fonts and install move detection for graphical frames.
Terminal fonts remain controlled by the terminal application.  Reloading
replaces the previous timer rather than adding another one."
  (interactive)
  (setf (alist-get 'font default-frame-alist)
        (format "%s-%s" my/device-font-family (my/device-font-size)))
  (add-hook 'after-make-frame-functions #'my/fontify-frame)
  (when (timerp my/device-font--timer)
    (cancel-timer my/device-font--timer))
  (setq my/device-font--timer nil)
  (dolist (frame (frame-list))
    (my/fontify-frame frame))
  (when (and (not noninteractive) my/device-font-monitor-interval
             (> my/device-font-monitor-interval 0))
    (setq my/device-font--timer
          (run-with-timer my/device-font-monitor-interval
                          my/device-font-monitor-interval
                          #'my/device-font--check-monitors)))
  (when (called-interactively-p 'interactive)
    (my/device-font-describe)))

(my/apply-device-font)

(provide 'my-device-font)
;;; my-device-font.el ends here
