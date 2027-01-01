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
;;; The builder wrote this manifest and names every input, so no list of
;;; upstream files is kept here.
(defparameter *recovery-builder* "script/build-recovery.lisp")

(defun sole-form (operator forms)
  (let ((found (remove-if-not (lambda (form) (and (consp form) (eq (first form) operator)))
                              forms)))
    (unless (= (length found) 1)
      (error "expected one ~(~A~) form, found ~D" operator (length found)))
    (first found)))

(defun recovery-builder-inputs ()
  ;; The (key path) pairs that the packaged release records in its manifest.
  ;; The builder also lists the paths alone. Comparing both shows a partial read.
  (handler-case
      (let* ((labels (sole-form 'labels (cddr (builder-form *recovery-builder*))))
             (identity (sole-form 'source-identity (second labels)))
             (body (sole-form 'let* (cddr identity)))
             (listed (second (assoc 'paths (second body))))
             (record (sole-form 'list (cddr (sole-form 'flet (cddr body)))))
             (inputs (loop for (key value) on (rest record) by #'cddr
                           when (and (keywordp key) (consp value)
                                     (eq (first value) 'file-identity)
                                     (stringp (second value)) (null (cddr value)))
                             collect (list key (second value))))
             (keys (mapcar #'first inputs))
             (paths (mapcar #'second inputs)))
        (unless inputs (error "no recorded inputs"))
        (unless (and (consp listed) (eq (first listed) 'quote)
                     (every #'stringp (second listed)))
          (error "no list of input paths"))
        (unless (equal keys (remove-duplicates keys))
          (error "duplicate keys in ~S" keys))
        (let ((unpaired (set-exclusive-or paths (second listed) :test #'string=)))
          (when unpaired
            (error "recorded inputs and listed paths differ: ~S" unpaired)))
        inputs)
    (error (condition)
      (fail "Cannot determine the inputs that ~A records: ~A" *recovery-builder* condition))))

(defun check-recovery-manifest ()
  (let ((recovery (manifest-fields (read-manifest "recovery/manifest.sexp") :recovery-image 2))
        (inputs (recovery-builder-inputs)))
    (check-provenance recovery "Recovery")
    (loop for (key path) in inputs
          do (unless (and (= 1 (loop for name in recovery by #'cddr count (eq name key)))
                          (blob-id-p (getf recovery key)))
               (fail "Missing, duplicate or invalid recovery manifest blob: ~S" key))
             (runtime-file path "recovery manifest input"))
    (loop for key in recovery by #'cddr
          when (and (uiop:string-suffix-p key "-BLOB") (not (assoc key inputs)))
            do (fail "Unexpected recovery manifest blob: ~S, ~A does not record it"
                     key *recovery-builder*))))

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
