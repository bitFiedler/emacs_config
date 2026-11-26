;;; my-magit-log.el --- Colored commit graphs by default -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'magit-log)

(require 'ansi-color)

(defgroup my/magit-log nil "Personal Magit graph appearance." :group 'magit-log)
(defcustom my/magit-log-graph-style 'nerd
  "Graph display: Nerd Font commit nodes, Unicode nodes, or plain ASCII.
Connectors use Unicode line drawing for nerd/unicode styles.  Original Git
text is preserved.  Reload this module and refresh logs after changing."
  :type '(choice (const nerd) (const unicode) (const ascii)) :group 'my/magit-log)
(defconst my/magit-log--default-colors
  '("#7195FF" "#86E05A" "#FFE34D" "#F176E5" "#4DE0E0" "#FF7070")
  "Six distinct bright hues: blue, green, yellow, magenta, cyan and red.")
(defcustom my/magit-log-graph-colors my/magit-log--default-colors
  "Bright colors used only for Magit log graph lanes, in rotation order.
The default avoids gray, dark blue and similar yellow/orange or pink/lavender
pairs.  Set nil to use Git's own graph palette.  Git configuration is unchanged."
  :type '(repeat color) :group 'my/magit-log)

;; defcustom preserves an existing session value on reload.  Upgrade either
;; previous default while retaining independently customized palettes.
(when (member my/magit-log-graph-colors
              '(("#7DCFFF" "#A6E3A1" "#FFD580" "#F5A9D0" "#C4A7E7" "#56D4DD" "#FF8F8F" "#E0E0E0")
                ("#7DCFFF" "#A6E3A1" "#FFD580" "#F5A9D0" "#C4A7E7" "#56D4DD" "#FF8F8F" "#FFB86C")))
  (setq my/magit-log-graph-colors (copy-sequence my/magit-log--default-colors)))

(defun my/magit-log--bright-palette (original &rest arguments)
  "Run ORIGINAL with graph colors scoped to this log command."
  (let ((magit-git-global-arguments
         (append magit-git-global-arguments
                 (when my/magit-log-graph-colors
                   (list "-c" (concat "log.graphColors="
                                      (mapconcat (lambda (color) (concat color " bold"))
                                                 my/magit-log-graph-colors ",")))))))
    (apply original arguments)))

(defun my/magit-log--foreground (face)
  "Extract an explicit graph foreground from FACE's ANSI face specification."
  (cond ((eq face 'magit-log-graph) nil)
        ((and (consp face) (keywordp (car face))) (plist-get face :foreground))
        ((facep face) (face-foreground face nil t))
        ((consp face) (seq-some #'my/magit-log--foreground face))))

(defun my/magit-log--connected-lane-colors (rows &optional backwards)
  "Map nodes to colors along graph edges in ROWS.
Follow vertical and diagonal edges into the next row, carrying colors across
consecutive commit nodes.  Reset columns without an edge instead of leaking
colors from unrelated branches.  BACKWARDS follows edges in reverse."
  (let ((lanes (make-hash-table :test #'eql))
        (nodes (make-hash-table :test #'eql)))
    (dolist (row (if backwards (reverse rows) rows))
      (let ((next (make-hash-table :test #'eql)) diagonals)
        (cl-loop for pos from (car row) below (cdr row)
                 for column from 0
                 for char = (char-after pos)
                 for color = (my/magit-log--foreground (get-text-property pos 'font-lock-face))
                 do (cond
                     ((eq char ?*)
                      (when-let* ((incoming (gethash column lanes)))
                        (puthash pos incoming nodes)
                        (puthash column incoming next)))
                     ((and color (eq char ?|)) (puthash column color next))
                     ((and color (memq char '(?/ ?\\)))
                      (let* ((step (if (eq char ?/) -1 1))
                             (destination (+ column (if backwards (- step) step))))
                        (push (cons destination color) diagonals)))))
        ;; A vertical continuation owns the receiving lane at a join.
        (dolist (edge diagonals)
          (unless (gethash (car edge) next)
            (puthash (car edge) (cdr edge) next)))
        (setq lanes next)))
    nodes))

(defun my/magit-log--color-closing-edges (rows)
  "Color closing slash edges in ROWS from their source branch.
Git may color a collapsing edge with its destination parent's color instead.
Read already-colored nodes, but keep the continuing vertical lane's color."
  (let ((lanes (make-hash-table :test #'eql)))
    (dolist (row rows)
      (let ((next (make-hash-table :test #'eql)) diagonals)
        (cl-loop for pos from (car row) below (cdr row)
                 for column from 0
                 for char = (char-after pos)
                 for color = (my/magit-log--foreground (get-text-property pos 'font-lock-face))
                 do (cond
                     ((and color (memq char '(?* ?|))) (puthash column color next))
                     ((eq char ?/)
                      (let ((source (or (gethash (1+ column) lanes) color)))
                        (when source
                          (put-text-property pos (1+ pos) 'font-lock-face
                                             (list :foreground source :weight 'bold))
                          (push (cons (1- column) source) diagonals))))
                     ((and color (eq char ?\\))
                      (push (cons (1+ column) color) diagonals))))
        (dolist (edge diagonals)
          (unless (gethash (car edge) next)
            (puthash (car edge) (cdr edge) next)))
        (setq lanes next)))))

(defun my/magit-log--decorate-raw-graph ()
  "Color nodes from their lanes and add display-only graph glyphs.
Run after ANSI decoding, before Magit copies graph prefixes into sections."
  (let* ((inhibit-read-only t)
         (nerd-font (and (eq my/magit-log-graph-style 'nerd)
                         (or (not (display-graphic-p))
                             (find-font (font-spec :family "Symbols Nerd Font Mono")))))
         (node (if nerd-font
                   (propertize "\ueafc" 'face '(:family "Symbols Nerd Font Mono"))
                 "●"))
         rows)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "^[-_/|*o<>. \\\]+" nil t)
        (push (cons (match-beginning 0) (match-end 0)) rows))
      (setq rows (nreverse rows))
      (let ((above (my/magit-log--connected-lane-colors rows))
            (below (my/magit-log--connected-lane-colors rows t)))
        (dolist (row rows)
          (cl-loop for pos from (car row) below (cdr row)
                   for char = (char-after pos)
                   do
                   (when (eq char ?*)
                     (let* ((previous (gethash pos above))
                            (next (gethash pos below))
                            (lane (or previous next))
                            (color (or (my/magit-log--foreground (get-text-property pos 'font-lock-face))
                                       lane (car my/magit-log-graph-colors)
                                       (face-foreground 'default nil t)))
                            (face (list :foreground color :weight 'bold)))
                       (put-text-property pos (1+ pos) 'font-lock-face face)
                       (unless (eq my/magit-log-graph-style 'ascii)
                         (let ((glyph (copy-sequence node)))
                           (add-face-text-property 0 (length glyph) face t glyph)
                           (put-text-property pos (1+ pos) 'display glyph)))))
                   (unless (eq my/magit-log-graph-style 'ascii)
                     (when-let* ((glyph (pcase char
                                          (?| "│") (?/ "╱") (?\\ "╲") ((or ?- ?_) "─"))))
                       (put-text-property pos (1+ pos) 'display glyph)))))))
      (my/magit-log--color-closing-edges rows)))

(defun my/magit-log--wash-graph (original &rest arguments)
  "Decorate Git's graph before ORIGINAL builds Magit sections."
  (let ((decode (symbol-function 'ansi-color-apply-on-region)))
    (cl-letf (((symbol-function 'ansi-color-apply-on-region)
               (lambda (&rest args)
                 (prog1 (apply decode args)
                   (my/magit-log--decorate-raw-graph)))))
      (apply original arguments))))

(advice-add 'magit--insert-log :around #'my/magit-log--bright-palette)
(advice-add 'magit-log-wash-log :around #'my/magit-log--wash-graph)

(defun my/magit-log-apply-defaults ()
  "Use colored, decorated topological graphs for ordinary Magit logs.
Apply to the current session as well as fresh log buffers.  Future manual
changes in Magit's log menu still work normally."
  (interactive)
  (let ((arguments '("--graph" "--color" "--decorate" "--topo-order" "-n256")))
    (setq magit-log-color-graph-limit nil)
    (put 'magit-log-mode 'magit-log-default-arguments (copy-sequence arguments))
    (put 'magit-log-mode 'magit-log-current-arguments (copy-sequence arguments))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (eq major-mode 'magit-log-mode)
          ;; Keep revision/file filters, limits and other options.  Special
          ;; searches such as --follow deliberately do not display a graph.
          (unless (cl-intersection magit-log-remove-graph-args magit-buffer-log-args :test #'equal)
            (setq-local magit-buffer-log-args
                        (append '("--graph" "--color" "--decorate" "--topo-order")
                                (cl-set-difference magit-buffer-log-args
                                                   '("--graph" "--color" "--decorate" "--topo-order"
                                                     "--date-order" "--author-date-order") :test #'equal))))))))
  (magit-margin-set-variable 'magit-log-mode 'magit-log-margin
                             '(t "%Y-%m-%d %H:%M:%S" magit-log-margin-width t 18)))

(my/magit-log-apply-defaults)
(provide 'my-magit-log)
;;; my-magit-log.el ends here
