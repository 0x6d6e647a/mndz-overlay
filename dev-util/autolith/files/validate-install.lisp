(require :asdf)
(require :sb-posix)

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

(defun builder-form (name)
  ;; Read the builder as data. Earlier top-level forms can set up registries.
  (with-open-file (stream (runtime-file name "image builder"))
    (let ((*read-eval* nil)
          (end (gensym)))
      (let ((forms (loop for form = (read stream nil end)
                         until (eq form end)
                         when (and (consp form) (eq (first form) 'let*)
                                   (assoc 'source-root (second form)))
                           collect form)))
        (unless (= (length forms) 1)
          (fail "Expected one source-root binding in ~A" name))
        (first forms)))))

(defun check-declared-files ()
  (let* ((asd (runtime-file "autolith.asd" "system definition"))
         (builder (builder-form "script/build-active.lisp"))
         (loads (loop for form in (cddr builder)
                      when (and (consp form) (eq (first form) 'asdf:load-system))
                        collect form)))
    (asdf:load-asd asd)
    (unless (member loads '(((asdf:load-system :autolith))
                            ((asdf:load-system :autolith/clients))) :test #'equal)
      (fail "Unexpected active builder runtime system: ~S" loads))
    ;; The TUI moved shared components into autolith/client in 0.77.6.
    ;; Check the dependency even if the entire client/shared tree is absent.
    (dolist (name (if (eq (second (first loads)) :autolith/clients)
                      (let ((tui (asdf:registered-system "autolith/tui")))
                        (unless tui (fail "~A does not define autolith/tui" asd))
                        (if (member "autolith/client" (asdf:system-depends-on tui) :test #'equal)
                            '("autolith" "autolith/client" "autolith/tui" "autolith/acp")
                            '("autolith" "autolith/tui" "autolith/acp")))
                      '("autolith")))
      (let ((system (asdf:registered-system name)))
        (unless system (fail "~A does not define the ~A system" asd name))
        (let ((names (system-file-names system (asdf:component-pathname system))))
          (unless names (fail "The ~A system declares no files" name))
          (dolist (file names)
            (runtime-file file (format nil "declared ~A system file" name))))))))

;;; 3. Recovery manifest.
(defparameter *recovery-inputs*
  '((:runtime-blob "recovery/runtime.lisp")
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

(defparameter *trace-inputs*
  '((:trace-context-source-blob "script/trace-context.lisp")))

(defparameter *daemon-inputs*
  '((:daemon-launcher-blob "bin/autolithd")
    (:daemon-entry-blob "bin/autolithd.lisp")))

(defparameter *minimum-version-input*
  '(:sbcl-minimum-version-blob "sbcl-minimum.version"))

(defun recovery-builder-paths ()
  ;; The files that the packaged release records in its recovery manifest.
  (let* ((builder (builder-form "script/build-recovery.lisp"))
         (labels (find 'labels (cddr builder) :key #'car))
         (identity (assoc 'source-identity (second labels)))
         (bindings (second (find 'let* (cddr identity) :key (lambda (x) (and (consp x) (car x))))))
         (paths (second (assoc 'paths bindings))))
    (unless (and (consp paths) (eq (first paths) 'quote) (every #'stringp (second paths)))
      (fail "Cannot read recovery builder source-identity paths"))
    (second paths)))

(defun recovery-layout (paths)
  ;; Version 2 has two layouts. A missing file and missing manifest key
  ;; must not make a required input look optional.
  (let ((specific (loop for entry in (append *trace-inputs* *daemon-inputs*)
                        when (member (second entry) paths :test #'equal)
                          collect entry)))
    (unless (member specific (list *trace-inputs* *daemon-inputs*) :test #'equal)
      (fail "Mixed or incomplete recovery builder inputs: ~S" specific))
    specific))

(defun check-recovery-input (fields key path)
  (unless (and (= 1 (loop for (name) on fields by #'cddr count (eq name key)))
               (blob-id-p (getf fields key)))
    (fail "Missing, duplicate or invalid recovery manifest blob: ~S" key))
  (runtime-file path "recovery manifest input"))

(defun check-recovery-manifest ()
  (let* ((recovery (manifest-fields (read-manifest "recovery/manifest.sexp") :recovery-image 2))
         (paths (recovery-builder-paths))
         (layout (recovery-layout paths)))
    (check-provenance recovery "Recovery")
    (dolist (entry (append *recovery-inputs* layout))
      (destructuring-bind (key path) entry
        (check-recovery-input recovery key path)))
    (dolist (entry (if (equal layout *trace-inputs*) *daemon-inputs* *trace-inputs*))
      (when (or (nth-value 2 (get-properties recovery (list (first entry))))
                (probe-file (merge-pathnames (second entry) *share*)))
        (fail "Mixed recovery layouts: unexpected ~S or ~A" (first entry) (second entry))))
    ;; Releases before 0.81.0 record this file. Later ones may still ship it.
    (destructuring-bind (key path) *minimum-version-input*
      (if (member path paths :test #'equal)
          (check-recovery-input recovery key path)
          (when (nth-value 2 (get-properties recovery (list key)))
            (fail "Unexpected recovery manifest blob: ~S, the recovery builder does not list ~A"
                  key path))))))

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
