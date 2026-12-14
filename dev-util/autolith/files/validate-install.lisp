(require :asdf)

;;; Arguments: share cores commit. The active core's own probe decides whether
;;; it matches the share, so no image manifest format version is pinned here.

(defparameter *share* (uiop:ensure-directory-pathname (second sb-ext:*posix-argv*)))
(defparameter *cores* (uiop:ensure-directory-pathname (third sb-ext:*posix-argv*)))
(defparameter *commit* (fourth sb-ext:*posix-argv*))

(defparameter *active-probe-argument* "--autolith-internal-active-image-probe")

(defun fail (format-control &rest arguments)
  (apply #'format *error-output* format-control arguments)
  (terpri *error-output*)
  (sb-ext:exit :code 1))

(defun read-sole-form (stream description)
  (let ((*read-eval* nil)
        (eof (gensym)))
    (let ((form (read stream nil eof)))
      (unless (and (consp form) (eq (read stream nil eof) eof))
        (fail "Expected exactly one form in ~A" description))
      form)))

(defun read-manifest (name)
  (let ((path (merge-pathnames name *cores*)))
    (handler-case
        (with-open-file (stream path)
          (read-sole-form stream path))
      (error (condition) (fail "Cannot read manifest ~A: ~A" path condition)))))

(defun plist-fields (form description)
  (unless (and (consp form)
               (handler-case (evenp (list-length (cdr form))) (error () nil)))
    (fail "Malformed ~A" description))
  (cdr form))

(defun manifest-fields (form tag version)
  (unless (and (consp form) (eq (car form) tag)
               (eql (getf (cdr form) :version) version))
    (fail "Unsupported manifest format, expected ~S version ~D" tag version))
  (cdr form))

(defun blob-id-p (value)
  (and (stringp value) (member (length value) '(40 64))
       (every (lambda (character) (digit-char-p character 16)) value)))

(defun runtime-file (name context)
  (unless (and (stringp name)
               (notany (lambda (character) (find character name)) '(#\\ #\: #\* #\?))
               (every (lambda (part) (not (member part '("" "." "..") :test #'string=)))
                      (uiop:split-string name :separator "/")))
    (fail "Invalid ~A path: ~S" context name))
  (let* ((path (merge-pathnames name *share*))
         (actual (ignore-errors (truename path))))
    (unless (and actual (uiop:subpathp actual *share*)
                 (zerop (nth-value 2
                                   (uiop:run-program
                                    (list "test" "-f" (namestring actual) "-a" "-r" (namestring actual))
                                    :ignore-error-status t))))
      (fail "Missing or unreadable ~A: ~A" context name))
    actual))

(defun check-provenance (fields kind)
  (unless (equal (getf fields :source-commit) *commit*)
    (fail "~A manifest provenance differs from packaged HEAD ~A" kind *commit*))
  (unless (eq t (getf fields :source-clean-p))
    (fail "~A manifest records dirty source" kind)))

;;; 1. Active manifest, whatever its format version.
(defun check-active-manifest ()
  (let* ((outer (plist-fields (read-manifest "active/manifest.sexp") "active manifest"))
         (active (plist-fields (getf outer :record) "active manifest record"))
         (inputs (getf active :source-files)))
    (check-provenance active "Active")
    (unless (consp inputs) (fail "Active manifest has no source inputs"))
    (dolist (entry inputs)
      (unless (and (consp entry) (consp (cdr entry)) (null (cddr entry))
                   (blob-id-p (second entry)))
        (fail "Malformed active manifest input: ~S" entry))
      (runtime-file (first entry) "active manifest input"))))

;;; 2. Every file the packaged autolith system declares, static files included.
(defun system-file-names (component root)
  (if (typep component 'asdf:parent-component)
      (loop for child in (asdf:component-children component)
            append (system-file-names child root))
      (when (typep component 'asdf:source-file)
        (list (enough-namestring (asdf:component-pathname component) root)))))

(defun check-declared-files ()
  (let ((asd (runtime-file "autolith.asd" "system definition")))
    (asdf:load-asd asd)
    (let ((system (asdf:registered-system "autolith")))
      (unless system (fail "~A does not define the autolith system" asd))
      (let ((names (system-file-names system (asdf:component-pathname system))))
        (unless names (fail "The autolith system declares no files"))
        (dolist (name names)
          (runtime-file name "declared system file"))))))

;;; 3. Recovery manifest.
(defparameter *recovery-inputs*
  '((:runtime-blob "recovery/runtime.lisp")
    (:trace-context-source-blob "script/trace-context.lisp")
    (:builder-blob "script/build-recovery")
    (:builder-source-blob "script/build-recovery.lisp")
    (:runtime-requirement-blob "script/runtime-requirement.lisp")
    (:windows-stat-blob "script/windows-stat.lisp")
    (:source-launcher-blob "recovery/launcher.lisp")
    (:stable-launcher-blob "bin/autolith")
    (:active-source-launcher-blob "bin/autolith-active")
    (:runtime-adapter-blob "bin/autolith-runtime")
    (:check-blob "script/check")
    (:check-source-blob "script/check.lisp")
    (:dependency-lock-blob "qlfile.lock")
    (:sbcl-version-blob "sbcl.version")))

(defun check-recovery-input (fields key path)
  (unless (blob-id-p (getf fields key))
    (fail "Invalid recovery manifest blob: ~S" key))
  (runtime-file path "recovery manifest input"))

(defun check-recovery-manifest ()
  (let ((recovery (manifest-fields (read-manifest "recovery/manifest.sexp") :recovery-image 2)))
    (check-provenance recovery "Recovery")
    (dolist (entry *recovery-inputs*)
      (destructuring-bind (key path) entry
        (check-recovery-input recovery key path)))
    (when (or (getf recovery :sbcl-minimum-version-blob)
              (probe-file (merge-pathnames "sbcl-minimum.version" *share*)))
      (check-recovery-input recovery :sbcl-minimum-version-blob "sbcl-minimum.version"))))

;;; 5. The active core's own probe against the share, in the caller's environment.
(defun check-active-probe ()
  (let ((core (merge-pathnames "active/autolith-active.core" *cores*)))
    (multiple-value-bind (output errors status)
        (uiop:run-program
         (list (uiop:native-namestring sb-ext:*runtime-pathname*)
               "--noinform" "--core" (uiop:native-namestring core)
               "--end-runtime-options" (uiop:native-namestring *share*)
               *active-probe-argument*)
         :input nil :output :string :error-output :string :ignore-error-status t)
      (unless (zerop status)
        (fail "Active core probe failed with status ~D: ~A" status
              (string-trim '(#\Space #\Tab #\Newline) errors)))
      (let ((probe (plist-fields
                    (handler-case
                        (with-input-from-string (stream output)
                          (read-sole-form stream "active core probe output"))
                      (error (condition)
                        (fail "Cannot read active core probe output: ~A" condition)))
                    "active core probe output")))
        (unless (equal (getf probe :source-commit) *commit*)
          (fail "Active core probe provenance differs from packaged HEAD ~A" *commit*))))))

(handler-case
    (progn
      (check-active-manifest)
      (check-declared-files)
      (check-recovery-manifest)
      ;; 4. Onboarding resource.
      (runtime-file "docs/onboarding-sources.org" "onboarding resource")
      (check-active-probe)
      (format t "Validated Autolith manifests and runtime inputs at ~A~%" *commit*))
  (error (condition) (fail "Autolith staged runtime validation failed: ~A" condition)))
