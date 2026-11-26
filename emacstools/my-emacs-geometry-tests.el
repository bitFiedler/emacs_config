;;; my-emacs-geometry-tests.el --- Geometry fit checks -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(load (expand-file-name "my-emacs-geometry.el"
                        (file-name-directory (or load-file-name buffer-file-name))) nil t)

(defmacro my/geometry-test-display (&rest body)
  (declare (indent 0))
  `(let ((my/geometry-fallback-scale 0.85)
         (area '(-1920 30 1920 1050))
         (edges '(0 0 2500 1400)) (fullscreen nil) (graphic t)
         resized positioned)
     (cl-letf (((symbol-function 'frame-live-p) (lambda (_) t))
               ((symbol-function 'display-graphic-p) (lambda (_) graphic))
               ((symbol-function 'frame-parameter) (lambda (&rest _) fullscreen))
               ((symbol-function 'frame-monitor-attributes)
                (lambda (_) (list (cons 'workarea area))))
               ((symbol-function 'frame-edges) (lambda (&rest _) edges))
               ((symbol-function 'frame-text-width) (lambda (_) (- (nth 2 edges) (car edges) 20)))
               ((symbol-function 'frame-text-height) (lambda (_) (- (nth 3 edges) (cadr edges) 40)))
               ((symbol-function 'frame-char-width) (lambda (_) 10))
               ((symbol-function 'frame-char-height) (lambda (_) 20))
               ((symbol-function 'set-frame-size)
                (lambda (&rest args) (setq resized args)))
               ((symbol-function 'set-frame-position)
                (lambda (&rest args) (setq positioned args))))
       ,@body)))

(ert-deftest my/geometry-oversized-uses-workarea-and-85-percent ()
  (my/geometry-test-display
    (my/geometry-fit-frame 'gui)
    ;; 85% outer dimensions minus decorations; negative monitor origin honored.
    (should (equal resized '(gui 1612 852 t)))
    (should (equal positioned '(gui -1776 109)))))

(ert-deftest my/geometry-fitting-size-is-preserved ()
  (my/geometry-test-display
    (setq edges '(0 0 1500 900))
    (my/geometry-fit-frame 'gui)
    (should-not resized)
    (should-not positioned)))

(ert-deftest my/geometry-saved-request-catches-window-manager-clamping ()
  (my/geometry-test-display
    (setq edges '(0 0 1920 1050))
    (my/geometry-fit-frame 'gui '(:width 270 :height 75))
    (should (equal resized '(gui 1612 852 t)))))

(ert-deftest my/geometry-skips-terminal-fullscreen-missing-and-disabled ()
  (my/geometry-test-display
    (setq graphic nil) (my/geometry-fit-frame 'tty)
    (should-not resized)
    (setq graphic t fullscreen 'maximized) (my/geometry-fit-frame 'gui)
    (should-not resized)
    (setq fullscreen nil area nil) (my/geometry-fit-frame 'gui)
    (should-not resized)
    (setq area '(0 0 1920 1080) my/geometry-fallback-scale nil)
    (my/geometry-fit-frame 'gui)
    (should-not resized)))

(ert-deftest my/geometry-custom-scale-and-height-only-overflow ()
  (my/geometry-test-display
    (setq my/geometry-fallback-scale 0.8 edges '(0 0 1500 1100))
    (my/geometry-fit-frame 'gui)
    (should (equal resized '(gui 1516 800 t)))))

;; Do not write a live user's runtime geometry during isolated batch tests.
(remove-hook 'kill-emacs-hook #'my/geometry-save)
(ert-run-tests-batch-and-exit)
