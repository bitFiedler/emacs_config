;;; my-symbol-icons.el --- Shared semantic Nerd Font icons -*- lexical-binding: t; -*-

(require 'cl-lib)
(defgroup my/symbol-icons nil
  "Shared symbol identities and optical sizes, without a color policy."
  :group 'faces)

(defcustom my/symbol-icon-mapping
  '((function . "nf-cod-symbol_method")
    (method . "nf-cod-symbol_method")
    (constructor . "nf-cod-symbol_method")
    (variable . "nf-cod-symbol_variable")
    (field . "nf-cod-symbol_field")
    (parameter . "nf-cod-symbol_parameter")
    (type-parameter . "nf-cod-symbol_parameter")
    (constant . "nf-cod-symbol_constant")
    (macro . "nf-cod-symbol_constant")
    (class . "nf-cod-symbol_class")
    (interface . "nf-cod-symbol_interface")
    (struct . "nf-cod-symbol_structure")
    (event . "nf-cod-symbol_event")
    (operator . "nf-cod-symbol_operator")
    (module . "nf-cod-symbol_namespace")
    (namespace . "nf-cod-symbol_namespace")
    (property . "nf-cod-symbol_property")
    (enum . "nf-cod-symbol_enum")
    (enum-member . "nf-cod-symbol_enum_member")
    (reference . "nf-cod-go_to_file")
    (keyword . "nf-cod-symbol_keyword")
    (file . "nf-cod-symbol_file")
    (folder . "nf-cod-folder")
    (color . "nf-cod-symbol_color")
    (unit . "nf-cod-symbol_ruler")
    (snippet . "nf-cod-symbol_snippet")
    (text . "nf-cod-symbol_key")
    (key . "nf-cod-symbol_key")
    (array-item . "nf-cod-symbol_array")
    (branch . "nf-cod-source_control")
    (statement . "nf-cod-symbol_event")
    (heading . "nf-cod-list_tree")
    (block . "nf-cod-file_code")
    (hint . "nf-cod-type_hierarchy_sub"))
  "Shared Codicon names for VS Code completion kinds and breadcrumb extensions.
Aliases use the same glyph. File-type breadcrumb icons remain a separate policy.
Reference, folder and text use Nerd Font names for the same upstream glyphs."
  :type '(alist :key-type symbol :value-type string) :group 'my/symbol-icons)

(defcustom my/symbol-icon-scales
  '(("variable" . 1.5515)
    ("field" . 1.1340)
    ("parameter" . 1.7474)
    ("type-parameter" . 1.7474)
    ("constant" . 1.3932)
    ("macro" . 1.3932)
    ("interface" . 1.9918)
    ("struct" . 1.1636)
    ("enum" . 1.1636)
    ("enum-member" . 1.1636)
    ("reference" . 1.0734)
    ("keyword" . 1.1636)
    ("folder" . 1.1636)
    ("text" . 1.8009)
    ("key" . 1.8009)
    ("array-item" . 1.1636)
    ("heading" . 1.2962))
  "Per-kind optical height ratios relative to the function glyph.
Measured from the bundled Symbols Nerd Font Mono NFM.ttf. Unlisted kinds use
1.0. This changes geometry only; callers supply their own size and color."
  :type '(alist :key-type string :value-type number) :group 'my/symbol-icons)

(declare-function nerd-icons-codicon "nerd-icons")

(defun my/symbol-icon-kind (kind)
  "Normalize server KIND aliases to a shared symbol kind."
  (let ((kind (if (stringp kind) (intern kind) kind)))
    (or (cdr (assq kind '((typeParameter . type-parameter)
                         (enumMember . enum-member) (structure . struct)
                         (attribute . property)))) kind)))

(defun my/symbol-icon-name (kind)
  "Return the shared Nerd Font icon name for KIND."
  (alist-get (my/symbol-icon-kind kind) my/symbol-icon-mapping))

(defun my/symbol-icon (kind &rest args)
  "Render KIND with caller-supplied ARGS and shared optical sizing.
No color is chosen here. Preserve the caller's :face and base :height.
Return nil if the kind/library/glyph is unavailable."
  (when-let* ((name (my/symbol-icon-name kind))
              (_ (require 'nerd-icons nil t)))
    (let* ((kind (my/symbol-icon-kind kind))
           (scale (or (cdr (assoc (symbol-name kind) my/symbol-icon-scales)) 1.0))
           (height (or (plist-get args :height) 1.0))
           (adjust (or (plist-get args :v-adjust) 0.0)))
      (setq args (plist-put args :height (* height scale)))
      (setq args (plist-put args :v-adjust (+ adjust (* height -0.3 (- scale 1.0)))))
      (ignore-errors (apply #'nerd-icons-codicon name args)))))

(defun my/symbol-icon-migrate-scales (legacy)
  "Migrate a standalone LEGACY scale variable, then alias it warning-free.
Preserve legacy per-kind values and all additional shared kinds. Reloading an
existing alias leaves values alone. LEGACY is a variable symbol."
  (unless (eq (indirect-variable legacy) 'my/symbol-icon-scales)
    (when (boundp legacy)
      (let ((old (symbol-value legacy)))
        (setq my/symbol-icon-scales
              (append old (cl-remove-if
                           (lambda (entry) (assoc (car entry) old))
                           my/symbol-icon-scales))))
      ;; defvaralias warns when replacing a bound non-alias variable.
      (makunbound legacy))
    (defvaralias legacy 'my/symbol-icon-scales)))

(provide 'my-symbol-icons)
;;; my-symbol-icons.el ends here
