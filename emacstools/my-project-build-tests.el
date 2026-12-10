;;; my-project-build-tests.el --- Isolated build integration tests -*- lexical-binding: t; -*-
(require 'ert)
(load-file (expand-file-name "my-project-build.el" (file-name-directory (or load-file-name buffer-file-name))))

(ert-deftest my/build-native-and-docker-command-quoting ()
  (let* ((root (file-name-as-directory (make-temp-file "project space ' " t)))
         (task '("Build" :command "printf '%s' \"a;b\"" :docker-image "registry.example/image:tag" :container-root "/workspace")))
    (unwind-protect
        (progn
          (should (equal (my/project-build--command root '("Native" :command "make -j2")) "make -j2"))
          (let ((command (my/project-build--command root task)))
            ;; The shell must reconstruct every argument, including metacharacters.
            (should (equal (shell-command-to-string (concat "python3 -c " (shell-quote-argument "import sys; print(sys.argv[-1], end='')") " " command))
                           (plist-get (cdr task) :command))))
          (should-error (my/project-build--command root '("Bad" :command "make" :directory "../")))
          (should-error (my/project-build--command root '("Bad" :command "make" :docker-image "image"))))
      (delete-directory root t))))

(ert-deftest my/build-auto-start-default-and-task-override ()
  (let* ((root (file-name-as-directory temporary-file-directory))
         (task '("Docker" :command "make" :docker-image "image" :container-root "/project"))
         (my/project-build-auto-start-docker t))
    (should (string-match-p "--auto-start" (my/project-build--command root task)))
    (should-not (string-match-p "--auto-start"
                               (my/project-build--command root (append task '(:docker-auto-start nil)))))
    (let ((my/project-build-auto-start-docker nil))
      (should-not (string-match-p "--auto-start" (my/project-build--command root task)))
      (should (string-match-p "--auto-start"
                             (my/project-build--command root (append task '(:docker-auto-start t))))))))

(ert-deftest my/build-environment-mappings-and-explicit-startup-opt-out ()
  (let* ((root (file-name-as-directory temporary-file-directory))
         (task '("Docker" :command "make" :docker-image "image" :container-root "/project"
                 :docker-auto-start nil :docker-environment ("DOWNLOAD_KEY=HOST_KEY")))
         (command (my/project-build--command root task)))
    (should (string-match-p "--no-auto-start" command))
    (should (string-match-p "--env-map" command))
    (should (string-match-p "DOWNLOAD_KEY" command))
    (should-error
     (my/project-build--command root
                               '("Bad" :command "make" :docker-image "image" :container-root "/project"
                                 :docker-environment ("KEY=literal-value!"))))))

(ert-deftest my/build-root-can-override-a-source-submodule ()
  (let* ((parent (make-temp-file "build parent " t))
         (my/project-build-root parent)
         (my/project-build--root nil))
    (unwind-protect
        (cl-letf (((symbol-function 'project-current)
                   (lambda (&rest _) (ert-fail "Override should bypass submodule discovery"))))
          (should (equal (my/project-build--project-root) (file-name-as-directory (file-truename parent))))
          (let ((my/project-build-root "relative"))
            (should-error (my/project-build--project-root) :type 'user-error))
          (let ((my/project-build-root (expand-file-name "missing" parent)))
            (should-error (my/project-build--project-root) :type 'user-error)))
      (delete-directory parent t))))

(ert-deftest my/build-preview-does-not-start-a-process ()
  (let ((root (file-name-as-directory temporary-file-directory)))
    (cl-letf (((symbol-function 'compilation-start) (lambda (&rest _) (ert-fail "Preview started build"))))
      (save-window-excursion
        (my/project-build--preview root '("Check" :command "make" :docker-image "image" :container-root "/project"))
        (with-current-buffer "*Project Build Command*"
          (should (string-match-p "does not start a build" (buffer-string))))))))

(defun my/build-test--wait (buffer)
  (let ((deadline (+ (float-time) 8)))
    (while (and (get-buffer-process buffer) (< (float-time) deadline))
      (accept-process-output (get-buffer-process buffer) 0.05))
    (should-not (get-buffer-process buffer))))

(ert-deftest my/build-error-navigation-and-recompile ()
  (let* ((root (file-name-as-directory (make-temp-file "build navigation " t)))
         (file (expand-file-name "src/example.c" root))
         (my/project-build--last (make-hash-table :test #'equal))
         (task '("Simulated Docker" :command "unused" :docker-image "image" :container-root "/workspace"))
         (output "make: Entering directory '/workspace/src'\nexample.c:3:2: error: relative diagnostic\n/workspace/src/example.c:4:2: error: absolute diagnostic\n")
         buffer process)
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert "one\ntwo\nthree\nfour\n"))
    (unwind-protect
        (save-window-excursion
          (cl-letf (((symbol-function 'my/project-build--select-container) (lambda (_root task) task))
                    ((symbol-function 'my/project-build--command)
                     (lambda (&rest _) (concat "printf %s " (shell-quote-argument output) "; exit 2"))))
            (setq buffer (my/project-build--start root task))
            (setq process (get-buffer-process buffer)))
          (my/build-test--wait buffer)
          (with-current-buffer buffer
            (should (derived-mode-p 'compilation-mode))
            (should (= (process-exit-status process) 2))
            (compilation-next-error-function 1 t))
          (set-buffer (window-buffer (selected-window)))
          (should (equal (buffer-file-name) file))
          (should (= (line-number-at-pos) 3))
          (with-current-buffer buffer (compilation-next-error-function 1))
          (set-buffer (window-buffer (selected-window)))
          (should (equal (buffer-file-name) file))
          (should (= (line-number-at-pos) 4))
          (with-current-buffer buffer (my/project-build-repeat))
          (my/build-test--wait buffer)
          (with-current-buffer buffer
            (should (equal my/project-build--mount "/workspace"))
            (compilation-next-error-function 1 t))
          (set-buffer (window-buffer (selected-window)))
          (should (= (line-number-at-pos) 3)))
      (when (buffer-live-p buffer) (kill-buffer buffer))
      (when-let* ((visited (get-file-buffer file))) (kill-buffer visited))
      (delete-directory root t))))

(ert-deftest my/build-helm-selection-repeats-exact-command-in-build-buffer ()
  (let* ((root (file-name-as-directory (make-temp-file "build repeat " t)))
         (my/project-build-root root)
         (my/project-build--last (make-hash-table :test #'equal))
         (my/project-build-tasks '(("First" :command "printf first")
                                   ("Chosen" :command "printf chosen")))
         (source (generate-new-buffer " *build repeat source*"))
         (original-require (symbol-function 'require))
         buffer)
    (unwind-protect
        (save-window-excursion
          (switch-to-buffer source)
          (setq default-directory root)
          ;; Exercise the real chooser's candidate/action callbacks.  No Helm
          ;; installation, firmware compilation or Docker is needed here.
          (cl-letf (((symbol-function 'require)
                     (lambda (feature &rest arguments)
                       (if (eq feature 'helm) t
                         (apply original-require feature arguments))))
                    ((symbol-function 'helm-make-source)
                     (lambda (_name _class &rest properties) properties))
                    ((symbol-function 'helm)
                     (lambda (&rest arguments)
                       (let* ((properties (plist-get arguments :sources))
                              (task (cdr (assoc "Chosen" (plist-get properties :candidates))))
                              (action (cdar (plist-get properties :action))))
                         (funcall action task)))))
            (call-interactively (lookup-key my/project-build-map (kbd "b"))))
          (setq buffer (gethash root my/project-build--last))
          (my/build-test--wait buffer)
          (with-current-buffer buffer
            (should (equal (car compilation-arguments) "printf chosen")))
          ;; Repeat with g in the build buffer; the redundant prefix is gone.
          (should-not (lookup-key my/project-build-map (kbd "r")))
          (switch-to-buffer buffer)
          (call-interactively (key-binding (kbd "g")))
          (my/build-test--wait buffer)
          (with-current-buffer buffer
            (should (equal (car compilation-arguments) "printf chosen"))
            (should (string-match-p "chosen" (buffer-string))))
          (should (eq buffer (gethash root my/project-build--last))))
      (when (buffer-live-p buffer) (kill-buffer buffer))
      (kill-buffer source)
      (delete-directory root t))))

(ert-deftest my/build-path-map-is-local-and-can-be-cleared ()
  (let ((original (copy-tree (default-value 'compilation-transform-file-match-alist))))
    (with-temp-buffer
      (my/project-build-compilation-mode)
      (setq-local my/project-build--root "/host/project/")
      (setq-local my/project-build--mount "/workspace")
      (my/project-build--configure-output)
      (should (equal (my/project-build--map-file "/workspace/file.c") "/host/project/file.c"))
      (should (equal (my/project-build--map-file "/workspace-other/file.c") "/workspace-other/file.c"))
      (should (equal original (default-value 'compilation-transform-file-match-alist)))
      (setq-local my/project-build--mount nil)
      (my/project-build--configure-output)
      (should (equal original compilation-transform-file-match-alist)))))

(ert-deftest my/build-refuses-duplicate-running-task ()
  (let* ((root (file-name-as-directory (make-temp-file "build duplicate " t)))
         (task '("Waiting" :command "sleep 5")) buffer)
    (unwind-protect
        (save-window-excursion
          (setq buffer (my/project-build--start root task))
          (should-error (my/project-build--start root task) :type 'user-error))
      (when-let* ((process (and buffer (get-buffer-process buffer))))
        (set-process-query-on-exit-flag process nil) (delete-process process))
      (when (buffer-live-p buffer) (kill-buffer buffer))
      (delete-directory root t))))

(ert-deftest my/build-output-follows-pauses-and-resumes-per-window ()
  ;; Batch Emacs has no redisplay and reports stale window-end geometry.
  ;; Exercise this test in an isolated terminal Emacs after its first redisplay.
  (skip-unless (not noninteractive))
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *build follow test*")) process)
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (my/project-build-compilation-mode)
            (should (eq compilation-scroll-output t))
            (should-not compilation-auto-jump-to-first-error)
            (let ((inhibit-read-only t))
              (dotimes (line 150) (insert (format "line %d\n" line))))
            (setq process (make-pipe-process :name "build-follow-test" :buffer buffer :noquery t))
            (set-process-filter process #'compilation-filter)
            (set-marker (process-mark process) (point-max))
            (my/project-build--install-follow-filter process)
            ;; Reinstall/reload must not wrap the filter recursively.
            (my/project-build--setup-scrolling)
            (should (eq (process-get process 'my/project-build-original-filter) #'compilation-filter))
            (let ((live (selected-window)) (reader (split-window-below)))
              (goto-char (point-max))
              (recenter -1)
              (set-window-start reader (point-min))
              (set-window-point reader (point-min))
              (redisplay t)
              (let ((start (window-start reader)) (position (window-point reader)))
                (my/project-build--follow-filter process "new output\n")
                (should (= (window-point live) (point-max)))
                (should (= (window-point reader) position))
                (should (= (window-start reader) start)))
              ;; A burst larger than the viewport followed immediately by a
              ;; second chunk must not accidentally pause before redisplay.
              (my/project-build--follow-filter process (make-string 200 ?\n))
              (my/project-build--follow-filter process "burst tail\n")
              (should (= (window-point live) (point-max)))
              (should (= (window-point reader) (point-min)))
              ;; Scrolling to the bottom should resume even with point on an
              ;; earlier visible line; scrolling away again must pause again.
              (set-window-start reader (save-excursion (goto-char (point-max)) (forward-line -3) (point)))
              (set-window-point reader (window-start reader))
              (redisplay t)
              (should (< (window-point reader) (point-max)))
              (my/project-build--follow-filter process "resumed output\n")
              (should (= (window-point reader) (point-max)))
              (set-window-start reader (point-min))
              (set-window-point reader (point-min))
              (my/project-build--follow-filter process "paused again\n")
              (should (= (window-point reader) (point-min)))))
        (when process (delete-process process))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest my/build-container-choice-pins-and-restarts-only-on-request ()
  (let* ((task '("Docker" :command "make" :docker-image "image" :container-root "/project"))
         (root temporary-file-directory)
         (records '(((id . "first") (name . "manual") (running . t))
                    ((id . "second") (name . "managed") (running . t))))
         (answers '("managed [second] — running" "Reuse / connect")) actions)
    (cl-letf (((symbol-function 'my/project-build--container-query)
               (lambda (_root _task &rest args)
                 (if (equal args '("--list-containers")) records (push args actions))))
              ((symbol-function 'completing-read) (lambda (&rest _) (pop answers)))
              ((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
      (let* ((chosen (my/project-build--select-container root task))
             (command (my/project-build--command root chosen)))
        (should (equal (plist-get (cdr chosen) :docker-container) "second"))
        (should (string-match-p "--container second" command))
        (should-not (string-match-p "--restart-container" command))
        (should-not (plist-get (cdr task) :docker-container))
        (should (equal actions '(("--container" "second" "--remember-container")))))
      (setq actions nil answers '("manual [first] — running" "Restart selected container"))
      (my/project-build--select-container root task)
      (should (equal (reverse actions) '(("--container" "first" "--restart-container")
                                                ("--container" "first" "--remember-container"))))
      (setq actions nil answers '("manual [first] — running" "Cancel"))
      (should-error (my/project-build--select-container root task) :type 'user-error)
      (should-not actions)
      (setq answers '("manual [first] — running" "Restart selected container"))
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) nil)))
        (should-error (my/project-build--select-container root task) :type 'user-error))
      (should-not actions))))

(ert-deftest my/build-container-single-match-and-native-avoid-prompt ()
  (cl-letf (((symbol-function 'my/project-build--container-query)
             (lambda (&rest _) '(((id . "only") (running . t)))))
            ((symbol-function 'completing-read) (lambda (&rest _) (ert-fail "Unexpected prompt"))))
    (should (equal (plist-get (cdr (my/project-build--select-container
                                  temporary-file-directory
                                  '("Docker" :command "make" :docker-image "image" :container-root "/project")))
                             :docker-container) "only"))
    (should (equal (my/project-build--select-container temporary-file-directory '("Native" :command "make"))
                   '("Native" :command "make")))))


(ert-deftest my/build-select-shared-container-does-not-build ()
  (let* ((my/project-build-root temporary-file-directory)
         (my/project-build-tasks '(("First" :command "make" :docker-image "image" :container-root "/project")
                                   ("Second" :command "make clean" :docker-image "image" :container-root "/project")))
         selected)
    (cl-letf (((symbol-function 'my/project-build--select-container)
               (lambda (_root task) (setq selected task) (append task '(:docker-container "chosen"))))
              ((symbol-function 'compilation-start) (lambda (&rest _) (ert-fail "Started a build")))
              ((symbol-function 'completing-read) (lambda (&rest _) (ert-fail "Duplicate context prompt"))))
      (call-interactively (lookup-key my/project-build-map (kbd "c")))
      (should (plist-get (cdr selected) :docker-image)))))

(ert-deftest my/build-container-query-parses-json-and-reports-errors ()
  (cl-letf (((symbol-function 'process-file)
             (lambda (_program _input destination _display &rest args)
               (should (member "--list-containers" args))
               (insert "[{\"id\":\"chosen\",\"name\":\"build\",\"running\":true}]")
               0)))
    (should (equal (alist-get 'id (car (my/project-build--container-query temporary-file-directory
                                     '("Build" :docker-image "image" :container-root "/project")
                                     "--list-containers"))) "chosen"))))


(ert-deftest my/build-eglot-contact-prompts-before-launch-and-preserves-flags ()
  (let* ((contact '("python3" "/tools/my-docker-clangd.py" "--image" "image" "--host-root" "/tmp/project"
                    "--container-root" "/workspace" "--database" "/workspace/db" "--" "--log=verbose"))
         (guess (list '(c-ts-mode) '(vc . "/tmp/project") 'eglot-lsp-server contact '("c")))
         calls)
    (cl-letf (((symbol-function 'my/project-build--select-container)
               (lambda (root task preferred)
                 (push (list root task preferred) calls)
                 (append task '(:docker-container "chosen")))))
      (should (eq (my/project-build--eglot-container-contact guess) guess))
      (should (equal (nth 3 guess) contact))
      (should (equal (caar calls) "/tmp/project"))
      (should (equal (plist-get (cdr (cadar calls)) :docker-image) "image"))
      (should (nth 2 (car calls)))
      (setq calls nil)
      (my/project-build--eglot-container-contact (list nil nil nil '("clangd") nil))
      (should-not calls))))

(ert-deftest my/build-eglot-reuses-validated-preference-without-reprompt ()
  (let ((records '(((id . "other") (running . t))
                   ((id . "chosen") (running . t) (selected . t)))))
    (cl-letf (((symbol-function 'my/project-build--container-query)
               (lambda (_root _task &rest args) (when (equal args '("--list-containers")) records)))
              ((symbol-function 'completing-read) (lambda (&rest _) (ert-fail "Reprompted for valid preference"))))
      (should (equal (plist-get (cdr (my/project-build--select-container
                                     temporary-file-directory
                                     '("Eglot" :command "true" :docker-image "image" :container-root "/project") t))
                                :docker-container) "chosen")))))

(when noninteractive (ert-deftest my/build-shellcheck-severity-and-purple-style ()
  (with-temp-buffer
    (my/project-build-compilation-mode)
    (let ((inhibit-read-only t))
      (dolist (level '("style" "warning" "info" "error"))
        (insert (format "/tmp/a.sh:83:10: %s: example [SC2236]\n" level))))
    (font-lock-ensure)
    (goto-char (point-min))
    (dolist (expected '((0 my/project-build-shellcheck-style)
                        (1 compilation-warning) (0 compilation-info) (2 compilation-error)))
      (let ((message (get-text-property (point) 'compilation-message))
            (faces (get-text-property (point) 'font-lock-face)))
        (should message)
        (should (= (compilation--message->type message) (car expected)))
        (should (memq (cadr expected) faces)))
      (forward-line))))

(ert-deftest my/build-apt-progress-is-not-a-diagnostic ()
  (dolist (mode '(compilation-mode my/project-build-compilation-mode))
    (with-temp-buffer
      (funcall mode)
      (let ((inhibit-read-only t))
        (insert "  pmstatus:libdbus-1-3:0.0589:Unpacking libdbus-1-3 (amd64)\n"
                "pmstatus:dpkg-exec:0.0000:Running dpkg\n"
                "dlstatus:1:12.3456:Retrieving file\n"
                "/tmp/example.c:12:3: error: broken expression\n"
                "/tmp/example.c:13:3: warning: unused value\n"))
      (font-lock-ensure)
      (goto-char (point-min))
      (dotimes (_ 3)
        (should-not (get-text-property (point) 'compilation-message))
        (forward-line))
      (dolist (severity '(2 1))
        (should (= severity (compilation--message->type
                             (get-text-property (point) 'compilation-message))))
        (forward-line)))))

(ert-run-tests-batch-and-exit))
