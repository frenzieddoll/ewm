;;; ewm-build-tests.el --- Tests for building the module from source -*- lexical-binding: t -*-

;; Copyright (C) 2026 Evgeny Zemtsov
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Code:

(require 'ert)
(require 'ewm-test-stubs (expand-file-name "ewm-test-stubs.el"
                                           (file-name-directory (or load-file-name buffer-file-name))))
(require 'ewm-build)

(defmacro ewm-build-tests--with-checkout (layout &rest body)
  "Run BODY with a fake checkout whose sources sit as LAYOUT says.
LAYOUT is `repo' for compositor/ next to lisp/, `flat' for compositor/
inside the Lisp directory, or nil for no sources.  `lisp' and `source'
are bound in BODY."
  (declare (indent 1))
  `(let* ((root (make-temp-file "ewm-build-tests" t))
          (lisp (file-name-as-directory (expand-file-name "lisp" root)))
          (source (pcase ,layout
                    ('repo (expand-file-name "compositor" root))
                    ('flat (expand-file-name "compositor" lisp)))))
     (unwind-protect
         (progn
           (make-directory lisp t)
           (when source
             (make-directory (expand-file-name "src" source) t)
             (write-region "" nil (expand-file-name "Cargo.toml" source))
             (write-region "" nil (expand-file-name "src/lib.rs" source)))
           (let ((ewm-build--lisp-directory lisp))
             ,@body))
       (delete-directory root t))))

(defun ewm-build-tests--touch (file seconds)
  "Write FILE and set its modification time SECONDS from now."
  (unless (file-exists-p file)
    (write-region "" nil file))
  (set-file-times file (time-add nil seconds)))

(ert-deftest ewm-build-finds-sources-in-either-layout ()
  "The sources are found next to lisp/ or inside it, else there are none."
  (ewm-build-tests--with-checkout 'repo
    (should (file-equal-p (ewm-build-source-directory) source)))
  (ewm-build-tests--with-checkout 'flat
    (should (file-equal-p (ewm-build-source-directory) source)))
  (ewm-build-tests--with-checkout nil
    (should-not (ewm-build-source-directory))))

(ert-deftest ewm-build-module-goes-next-to-the-lisp ()
  "The built module is ewm-core with the module suffix, beside ewm.el."
  (ewm-build-tests--with-checkout 'repo
    (should (equal (ewm-build-module-file)
                   (expand-file-name (concat "ewm-core" module-file-suffix) lisp)))))

(ert-deftest ewm-build-stale-when-missing-or-older ()
  "A module is stale when missing or older than any source file."
  (ewm-build-tests--with-checkout 'repo
    (ewm-build-tests--touch (expand-file-name "Cargo.toml" source) -100)
    (ewm-build-tests--touch (expand-file-name "src/lib.rs" source) -100)
    (should (ewm-build-module-stale-p))
    (ewm-build-tests--touch (ewm-build-module-file) -50)
    (should-not (ewm-build-module-stale-p))
    (make-directory (expand-file-name "src/handlers" source))
    (ewm-build-tests--touch (expand-file-name "src/handlers/new.rs" source) -10)
    (should (ewm-build-module-stale-p))))

(ert-deftest ewm-build-ensure-leaves-prebuilt-installs-alone ()
  "Without sources nothing is built and the load path supplies the module."
  (ewm-build-tests--with-checkout nil
    (cl-letf (((symbol-function 'ewm-build-module)
               (lambda () (error "Should not build"))))
      (should-not (ewm-build-ensure-module)))))

(ert-deftest ewm-build-ensure-builds-only-when-allowed ()
  "A missing module is built as configured, never from batch Emacs."
  (ewm-build-tests--with-checkout 'repo
    (let (built)
      (cl-letf (((symbol-function 'ewm-build-module)
                 (lambda ()
                   (setq built t)
                   (write-region "" nil (ewm-build-module-file))))
                ((symbol-function 'ewm-build--can-ask-p) #'ignore))
        ;; Batch: the module is left missing, `require' reports it.
        (should-not (ewm-build-ensure-module))
        (should-not built)
        (let ((noninteractive nil))
          (let ((ewm-build-module-automatically nil))
            (should-error (ewm-build-ensure-module) :type 'user-error)
            (should-not built))
          ;; A daemon with no frame cannot ask, so `ask' builds.
          (let ((ewm-build-module-automatically 'ask))
            (should (equal (ewm-build-ensure-module) (ewm-build-module-file)))
            (should built)))))))

(ert-deftest ewm-build-ensure-asks-before-building ()
  "With `ask', a no keeps the stale module and warns."
  (ewm-build-tests--with-checkout 'repo
    (ewm-build-tests--touch (ewm-build-module-file) -100)
    (let ((noninteractive nil)
          (ewm-build-module-automatically 'ask)
          warned)
      (cl-letf (((symbol-function 'ewm-build-module)
                 (lambda () (error "Should not build")))
                ((symbol-function 'ewm-build--can-ask-p) (lambda () t))
                ((symbol-function 'y-or-n-p) #'ignore)
                ((symbol-function 'display-warning)
                 (lambda (&rest _) (setq warned t))))
        (should (equal (ewm-build-ensure-module) (ewm-build-module-file)))
        (should warned)))))

(ert-deftest ewm-build-arguments-changed-when-recorded-differently ()
  "A module recorded with other cargo arguments is rebuilt; no record is not."
  (ewm-build-tests--with-checkout 'repo
    (let ((ewm-build-cargo-arguments '("build" "--release")))
      (ewm-build-tests--touch (expand-file-name "Cargo.toml" source) -100)
      (ewm-build-tests--touch (expand-file-name "src/lib.rs" source) -100)
      (ewm-build-tests--touch (ewm-build-module-file) -50)
      (should-not (ewm-build-module-arguments-changed-p))
      (should-not (ewm-build--rebuild-reason source))
      (write-region (prin1-to-string '("build" "--release")) nil
                    (ewm-build--arguments-file))
      (should-not (ewm-build-module-arguments-changed-p))
      (write-region (prin1-to-string '("build" "--release" "--features" "screencast"))
                    nil (ewm-build--arguments-file))
      (should (ewm-build-module-arguments-changed-p))
      (should (eq (ewm-build--rebuild-reason source) 'arguments)))))

(ert-deftest ewm-build-ensure-asks-when-arguments-changed ()
  "Changed arguments are asked about; a no keeps the module and warns."
  (ewm-build-tests--with-checkout 'repo
    (ewm-build-tests--touch (expand-file-name "Cargo.toml" source) -100)
    (ewm-build-tests--touch (expand-file-name "src/lib.rs" source) -100)
    (ewm-build-tests--touch (ewm-build-module-file) -50)
    (write-region (prin1-to-string '("build")) nil (ewm-build--arguments-file))
    (let ((noninteractive nil)
          (ewm-build-module-automatically 'ask)
          asked warned)
      (cl-letf (((symbol-function 'ewm-build-module)
                 (lambda () (error "Should not build")))
                ((symbol-function 'ewm-build--can-ask-p) (lambda () t))
                ((symbol-function 'y-or-n-p)
                 (lambda (prompt) (setq asked prompt) nil))
                ((symbol-function 'display-warning)
                 (lambda (&rest _) (setq warned t))))
        (should (equal (ewm-build-ensure-module) (ewm-build-module-file)))
        (should (string-match-p "ewm-build-cargo-arguments" asked))
        (should warned)))))

(provide 'ewm-build-tests)
;;; ewm-build-tests.el ends here
