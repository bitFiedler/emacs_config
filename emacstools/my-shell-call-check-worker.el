;;; my-shell-call-check-worker.el --- Static Bash call analysis -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'json)
(require 'subr-x)
(require 'seq)
(require 'treesit)
(defconst my/shell-call-check-worker-builtins
  '("!" ":" "." "[" "alias" "bg" "bind" "break" "builtin" "caller" "cd"
    "command" "compgen" "complete" "compopt" "continue" "declare" "dirs" "disown"
    "echo" "enable" "eval" "exec" "exit" "export" "false" "fc" "fg" "getopts"
    "hash" "help" "history" "jobs" "kill" "let" "local" "logout" "mapfile"
    "popd" "printf" "pushd" "pwd" "read" "readarray" "readonly" "return" "set"
    "shift" "shopt" "source" "suspend" "test" "times" "trap" "true" "type"
    "typeset" "ulimit" "umask" "unalias" "unset" "wait"))
(defun my/shell-call-check-worker-literal (node)
  "Return a conservative literal token, never expand or execute shell text."
  (when node
    (let ((text (treesit-node-text node t)))
      (when (and (> (length text) 1) (memq (aref text 0) '(?\" ?\'))
                 (= (aref text 0) (aref text (1- (length text)))))
        (setq text (substring text 1 -1)))
      (when (string-match-p "\\`[[:alnum:]_./:+@%=-]+\\'" text) text))))
(defun my/shell-call-check-worker-parse (text)
  "Extract functions, literal command calls and source sites from TEXT."
  (with-temp-buffer
    (insert text)
    (let* ((root (treesit-parser-root-node (treesit-parser-create 'bash)))
           (stack (list root)) functions calls sources (dynamic 0))
      (while stack
        (let ((node (pop stack)))
          (pcase (treesit-node-type node)
            ("function_definition"
             (when-let* ((name (my/shell-call-check-worker-literal
                               (treesit-node-child-by-field-name node "name"))))
               (push name functions)))
            ("command"
             (let* ((name-node (treesit-node-child-by-field-name node "name"))
                    (name (my/shell-call-check-worker-literal name-node))
                    (site (and name-node (list :start (treesit-node-start name-node)
                                              :end (treesit-node-end name-node)))))
               (cond
                ((member name '("source" "."))
                 (push (append site (list :path (my/shell-call-check-worker-literal
                                                (treesit-node-child-by-field-name node "argument")))) sources))
                (name (push (append site (list :name name)) calls))
                (t (cl-incf dynamic))))))
          (dotimes (index (treesit-node-child-count node t))
            (push (treesit-node-child node index t) stack))))
      (list :functions functions :calls (nreverse calls) :sources (nreverse sources)
            :dynamic dynamic :parse-error (treesit-node-check root 'has-error)))))
(defun my/shell-call-check-worker-read (path max-size)
  (unless (and (file-regular-p path) (<= (file-attribute-size (file-attributes path)) max-size))
    (error "Missing/nonregular/oversized analysis input: %s" path))
  (with-temp-buffer (insert-file-contents path) (buffer-string)))
(defun my/shell-call-check-worker-analyze (request)
  "Analyze a versioned REQUEST using only parsing and filesystem reads."
  (unless (= (or (plist-get request :version) 0) 1) (error "Unsupported request version"))
  (unless (treesit-language-available-p 'bash) (error "Bash tree-sitter grammar unavailable"))
  (let* ((path (expand-file-name (plist-get request :path)))
         (text (plist-get request :text))
         (config-file (expand-file-name (plist-get request :config)))
         (project (file-name-directory config-file))
         (config (json-parse-string (my/shell-call-check-worker-read config-file 65536)
                                    :object-type 'plist :array-type 'list :null-object nil :false-object nil))
         (roots (mapcar (lambda (root) (file-name-as-directory (file-truename (expand-file-name root project))))
                        (or (plist-get config :source_roots) '("."))))
         (command-roots (mapcar (lambda (root) (expand-file-name root project))
                                (plist-get config :command_roots)))
         (known (make-hash-table :test #'equal))
         (functions (make-hash-table :test #'equal))
         (seen (make-hash-table :test #'equal))
         (main (progn
                 (unless (and (stringp text) (<= (string-bytes text) (* 2 1024 1024)))
                   (error "Main script exceeds 2 MiB limit"))
                 (my/shell-call-check-worker-parse text)))
         (queue (list (list path main nil)))
         (bytes (string-bytes text)) (files 0) diagnostics loaded
         (complete t))
    (unless (= (or (plist-get config :version) 0) 1) (error "Unsupported project configuration version"))
    (dolist (name (append my/shell-call-check-worker-builtins (plist-get config :external_commands)))
      (puthash name t known))
    (when-let* ((manifest (plist-get config :command_inventory)))
      (dolist (name (split-string (my/shell-call-check-worker-read (expand-file-name manifest project)
                                                                 (* 2 1024 1024)) "\n" t))
        (puthash (string-trim name) t known)))
    (puthash (file-truename path) t seen)
    (while queue
      (pcase-let ((`(,file ,parsed ,origin) (pop queue)))
        (when (plist-get parsed :parse-error)
          (setq complete nil)
          (push (append (or origin '(:start 1 :end 2))
                        (list :severity "note" :message
                              (format "SHCALL003: Parse errors in %s; call resolution is incomplete" file))) diagnostics))
        (dolist (name (plist-get parsed :functions)) (puthash name t functions))
        (dolist (source (plist-get parsed :sources))
          (let* ((literal (plist-get source :path))
                 (site (or origin source))
                 (candidates
                  (when literal
                    (append (unless (file-name-absolute-p literal)
                              (list (expand-file-name literal (file-name-directory file))))
                            (mapcar (lambda (root)
                                      (expand-file-name (string-remove-prefix "/" literal) root)) roots))))
                 (resolved (cl-find-if (lambda (candidate)
                                         (and (file-regular-p candidate)
                                              (cl-some (lambda (root) (file-in-directory-p candidate root)) roots))) candidates)))
            (if (not resolved)
                (progn (setq complete nil)
                       (push (append site (list :severity "note" :message
                                               (format "SHCALL002: Cannot resolve sourced helper %s; analysis is incomplete"
                                                       (or literal "(dynamic path)")))) diagnostics))
              (setq resolved (file-truename resolved))
              (unless (gethash resolved seen)
                (puthash resolved t seen)
                (cl-incf files)
                (when (> files 64) (error "Source graph exceeds 64 files"))
                (let ((content (my/shell-call-check-worker-read resolved (* 2 1024 1024))))
                  (cl-incf bytes (string-bytes content))
                  (when (> bytes (* 8 1024 1024)) (error "Source graph exceeds 8 MiB"))
                  (push resolved loaded)
                  (push (list resolved (my/shell-call-check-worker-parse content) site) queue))))))))
    (dolist (call (plist-get main :calls))
      (let* ((name (plist-get call :name))
             (base (file-name-nondirectory name))
             (external (or (gethash name known)
                           (and (file-name-absolute-p name) (gethash base known))
                           (cl-some
                            (lambda (root)
                              (if (file-name-absolute-p name)
                                  (file-regular-p (expand-file-name (string-remove-prefix "/" name) root))
                                (cl-some (lambda (directory)
                                           (file-regular-p (expand-file-name (concat directory "/" name) root)))
                                         '("bin" "sbin" "usr/bin" "usr/sbin")))) command-roots))))
        (unless (or (gethash name functions) external)
          (push (append call (list :severity (if complete "warning" "note") :message
                                  (format "SHCALL001: Unresolved command/function '%s': no definition in this script or mapped helpers, or configured external command%s"
                                          name (if complete "" "; source analysis is incomplete")))) diagnostics))))
    (setq diagnostics (nreverse diagnostics))
    (when (> (length diagnostics) 300)
      (setq diagnostics (append (seq-take diagnostics 300)
                                (list '(:start 1 :end 2 :severity "note"
                                        :message "SHCALL004: Results limited to 300 findings")))))
    (list :version 1 :diagnostics (vconcat diagnostics) :sources (vconcat loaded)
          :dynamic-calls (plist-get main :dynamic) :complete (if complete t :json-false))))
(defun my/shell-call-check-worker-main ()
  "Read one JSON request from stdin and emit one JSON response."
  (let ((coding-system-for-read 'utf-8-unix) (coding-system-for-write 'utf-8-unix))
    (princ (json-serialize
            (condition-case error
                (my/shell-call-check-worker-analyze
                 (with-temp-buffer
                   (insert-file-contents "/dev/stdin")
                   (json-parse-string (buffer-string) :object-type 'plist :array-type 'list
                                      :null-object nil :false-object nil)))
              (error (list :version 1 :error (error-message-string error))))
            :null-object nil :false-object :json-false))))
(provide 'my-shell-call-check-worker)
;;; my-shell-call-check-worker.el ends here
