;;; ewm-build.el --- Build the ewm-core module from source -*- lexical-binding: t -*-

;; Copyright (C) 2026 Evgeny Zemtsov
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Installed from a source checkout (for example with `package-vc-install'),
;; EWM has the compositor sources next to its Lisp files but no compiled
;; module.  Like vterm, it builds the module with cargo the first time it is
;; loaded, and again when the sources are newer than the module, as after a
;; `package-vc-upgrade', or when `ewm-build-cargo-arguments' changed.  The
;; module lands next to ewm.el as ewm-core.so.
;;
;; The system libraries (wayland, libinput, mesa, ...) and a Rust toolchain
;; come from the distribution.  Installs that ship a prebuilt module, such as
;; the Nix package, have no sources here and are left alone.
;;
;; Run M-x ewm-build-module to build by hand.  A loaded module cannot be
;; replaced in a running Emacs, so a rebuild takes effect after a restart.

;;; Code:

(require 'seq)

(defgroup ewm-build nil
  "Building the ewm-core module from source."
  :group 'ewm)

(defcustom ewm-build-module-automatically 'ask
  "What to do when loading EWM finds the ewm-core module missing or stale.
A module is stale when the compositor sources are newer than it, or
when it was built with other `ewm-build-cargo-arguments'.
`ask' asks first; where Emacs cannot ask, such as in a daemon with no
client frame, it builds as for t.  t builds without asking.  nil never
builds: a missing module is then an error, a stale one only a warning."
  :type '(choice (const :tag "Ask first" ask)
                 (const :tag "Build without asking" t)
                 (const :tag "Never build" nil))
  :group 'ewm-build)

(defcustom ewm-build-cargo-program "cargo"
  "The cargo executable used to build the ewm-core module."
  :type 'string
  :group 'ewm-build)

(defcustom ewm-build-cargo-arguments
  '("build" "--release" "--locked" "--features" "screencast")
  "Arguments to cargo for building the ewm-core module.
The build must stay a release one, the module is taken from the
release directory of `ewm-build-target-directory'.  The screencast
feature is screen sharing through PipeWire; without it the build needs
no PipeWire headers."
  :type '(repeat string)
  :group 'ewm-build)

(defcustom ewm-build-target-directory nil
  "Directory cargo builds the ewm-core module in.
nil means target/ in the compositor sources.  Passed to cargo as
--target-dir, so it takes precedence over CARGO_TARGET_DIR."
  :type '(choice (const :tag "target/ in the sources" nil) directory)
  :group 'ewm-build)

(defconst ewm-build--lisp-directory
  (file-name-directory (or load-file-name buffer-file-name))
  "Directory holding EWM's Lisp files, where the built module goes.")

(defconst ewm-build--buffer "*ewm-build*"
  "Buffer showing cargo's output.")

(defun ewm-build-source-directory ()
  "Return the compositor source directory, or nil when there is none.
Looked for next to EWM's Lisp files and one level up, as in the
repository layout."
  (seq-find (lambda (dir) (file-exists-p (expand-file-name "Cargo.toml" dir)))
            (list (expand-file-name "compositor" ewm-build--lisp-directory)
                  (expand-file-name "../compositor" ewm-build--lisp-directory))))

(defun ewm-build-module-file ()
  "Return the file a built ewm-core module is installed as."
  (expand-file-name (concat "ewm-core" module-file-suffix)
                    ewm-build--lisp-directory))

(defun ewm-build--arguments-file ()
  "Return the file recording the cargo arguments the module was built with."
  (concat (ewm-build-module-file) ".args"))

(defun ewm-build--recorded-arguments ()
  "Return the cargo arguments recorded for the built module.
Return the symbol `unknown' when nothing readable is recorded, as for a
module built before the arguments were recorded."
  (let ((file (ewm-build--arguments-file)))
    (or (and (file-readable-p file)
             (ignore-errors
               (with-temp-buffer
                 (insert-file-contents file)
                 (let ((args (read (current-buffer))))
                   (and (listp args) (seq-every-p #'stringp args)
                        (list args))))))
        '(unknown))))

(defun ewm-build-module-arguments-changed-p ()
  "Return non-nil when the module was built with other cargo arguments.
The arguments compared are `ewm-build-cargo-arguments'.  A module with
no record of its arguments is not taken as changed."
  (let ((recorded (car (ewm-build--recorded-arguments))))
    (and (file-exists-p (ewm-build-module-file))
         (not (eq recorded 'unknown))
         (not (equal recorded ewm-build-cargo-arguments)))))

(defun ewm-build--target-directory (source)
  "Return cargo's target directory for the sources in SOURCE."
  (expand-file-name (or ewm-build-target-directory "target") source))

(defun ewm-build--source-time (source)
  "Return the modification time of the newest file cargo builds from SOURCE."
  (let ((files (append
                (seq-filter #'file-exists-p
                            (mapcar (lambda (name) (expand-file-name name source))
                                    '("Cargo.toml" "Cargo.lock" "build.rs")))
                (directory-files-recursively
                 (expand-file-name "src" source) "" nil))))
    (seq-reduce (lambda (newest file)
                  (let ((time (file-attribute-modification-time
                               (file-attributes file))))
                    (if (time-less-p newest time) time newest)))
                files 0)))

(defun ewm-build-module-stale-p (&optional source)
  "Return non-nil when the built module is missing or older than SOURCE.
SOURCE defaults to `ewm-build-source-directory'."
  (let ((source (or source (ewm-build-source-directory)))
        (module (ewm-build-module-file)))
    (and source
         (or (not (file-exists-p module))
             (time-less-p (file-attribute-modification-time
                           (file-attributes module))
                          (ewm-build--source-time source))))))

(defun ewm-build--can-ask-p ()
  "Return non-nil when Emacs can ask the user a question.
A daemon with no client frame yet cannot."
  (not (or noninteractive
           (equal (terminal-name) "initial_terminal"))))

;;;###autoload
(defun ewm-build-module ()
  "Build the ewm-core module from EWM's compositor sources with cargo.
The module is installed as `ewm-build-module-file'.  If a module is
already loaded the new one takes effect after Emacs restarts."
  (interactive)
  (let* ((source (or (ewm-build-source-directory)
                     (user-error "No compositor sources next to %s"
                                 ewm-build--lisp-directory)))
         (cargo (or (executable-find ewm-build-cargo-program)
                    (user-error "Cannot find %s; install a Rust toolchain"
                                ewm-build-cargo-program)))
         (target (ewm-build--target-directory source))
         (built (expand-file-name (concat "release/libewm_core" module-file-suffix)
                                  target))
         (module (ewm-build-module-file))
         (buffer (get-buffer-create ewm-build--buffer))
         (default-directory (file-name-as-directory source)))
    (with-current-buffer buffer
      (erase-buffer)
      (insert (format "Building the ewm-core module in %s\n\n" source)))
    (when (ewm-build--can-ask-p)
      (display-buffer buffer))
    (message "Building the ewm-core module, this can take several minutes...")
    (let ((status (apply #'call-process cargo nil buffer (ewm-build--can-ask-p)
                         (append ewm-build-cargo-arguments
                                 (list "--target-dir" target)))))
      (unless (and (eql status 0) (file-exists-p built))
        (unless (ewm-build--can-ask-p)
          ;; A daemon's messages go to its terminal, the buffer does not.
          (message "%s" (with-current-buffer buffer
                          (buffer-substring
                           (save-excursion (goto-char (point-max))
                                           (forward-line -30)
                                           (point))
                           (point-max)))))
        (error "Building the ewm-core module failed (cargo exited with %s), see %s"
               status ewm-build--buffer)))
    ;; A loaded module is mapped from its file: write a new file and rename
    ;; it over the old one rather than rewriting it in place.
    (let ((temp (make-temp-name (concat module ".new"))))
      (copy-file built temp t)
      (rename-file temp module t))
    (with-temp-file (ewm-build--arguments-file)
      (prin1 ewm-build-cargo-arguments (current-buffer))
      (insert "\n"))
    (message (if (featurep 'ewm-core)
                 "Built %s; restart Emacs to load it"
               "Built %s")
             module)
    module))

(defun ewm-build--rebuild-reason (source)
  "Return why the module built from SOURCE needs building, or nil.
The reason is `missing', `sources' or `arguments'."
  (cond ((not (file-exists-p (ewm-build-module-file))) 'missing)
        ((ewm-build-module-stale-p source) 'sources)
        ((ewm-build-module-arguments-changed-p) 'arguments)))

(defun ewm-build-ensure-module ()
  "Build the ewm-core module if it is missing or stale, as configured.
Return the module file to load when EWM has sources here, else nil:
the module then comes from the load path, as a prebuilt one.  Batch
Emacs never builds, it only uses a module that is already there."
  (when-let* ((source (ewm-build-source-directory)))
    (let ((module (ewm-build-module-file))
          (reason (and (not noninteractive) (ewm-build--rebuild-reason source))))
      (when reason
        (if (and ewm-build-module-automatically
                 (or (not (eq ewm-build-module-automatically 'ask))
                     (not (ewm-build--can-ask-p))
                     (y-or-n-p
                      (pcase reason
                        ('missing "EWM needs its ewm-core module.  Build it now with cargo? ")
                        ('sources "The ewm-core module is older than its sources.  Rebuild it now? ")
                        ('arguments "The ewm-core module was built with other `ewm-build-cargo-arguments'.  Rebuild it now? ")))))
            (ewm-build-module)
          (pcase reason
            ('missing
             (user-error "The ewm-core module is not built; run M-x ewm-build-module"))
            ('sources
             (display-warning 'ewm "The ewm-core module is older than its sources; run M-x ewm-build-module"))
            ('arguments
             (display-warning 'ewm "The ewm-core module was built with other `ewm-build-cargo-arguments'; run M-x ewm-build-module")))))
      (and (file-exists-p module) module))))

(provide 'ewm-build)
;;; ewm-build.el ends here
