# Copyright 2020-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit toolchain-funcs

# Template body owned by seed packaging; manager rewrite may touch KEYWORDS,
# SBCL floor atom, and deps SRC_URI PV only (see support-dev-util-autolith).

DESCRIPTION="Live, self-modifying Common Lisp AI agent"
HOMEPAGE="https://github.com/luciusmagn/autolith"
# Upstream commit: cb12137fc0f25bf0faea85c6fa7f315175ad6608
SRC_URI="
	https://github.com/luciusmagn/autolith/archive/refs/tags/v${PV}.tar.gz
		-> ${P}.tar.gz
	https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/autolith-${PV}/autolith-${PV}-deps.tar.xz
"

LICENSE="ISC"
# Inventoried projects (token). Autolith ISC; fff MIT; fff-c unique crate SPDX
# (not one line per crate); .qlot software + colorlisp vendor as follows.
# ISC: autolith, cl-colorist, cl-exec-sandbox, clifff, clinedi, colorlisp,
#	mcparen, sbcl-workers, sexp-store
# COLL-Attribution: cl-jobpond, colordiff, datalisp, idsmall, lisp-layout,
#	parenchek, sbcl-generations, sexp-config
# MIT: bordeaux-threads, cffi, closer-mop, dexador, serapeum, 3bz, babel,
#	cl+ssl, cl-tga, deflate, fast-http, fast-io, global-vars, idna, iterate,
#	parse-declarations, pngload, split-sequence, static-vectors, swap-bytes,
#	trivial-features, trivial-file-size, trivial-gray-streams, uiop,
#	usocket, fff, .qlot/asdf.lisp, Quicklisp client, colorlisp grammars +
#	tree-sitter core (except clojure CC0), bordeaux-threads docs theme
# BSD: cl-base64, ironclad, opticl, chipz, chunga, cl-jpeg, cl-ppcre,
#	ieee-floats, local-time, monkeylib-binary-data, nibbles, opticl-core,
#	parse-number, retrospectiff, salza2, skippy, smart-buffer, string-case,
#	yason, zpb-exif, zpng, iterate/ext/fiveam
# BSD-2: cl-cookie, flexi-streams, proc-parse, quri, xsubseq
# public-domain: alexandria, cl-utilities, parse-float, trivial-garbage,
#	iterate/ext/alexandria
# ZLIB: documentation-utils, mmap, pathname-utils, trivial-indent,
#	trivial-mimes
# LLGPL-2.1: lisp-namespace, trivia, trivial-cltl2, type-i
# Unlicense: trivial-macroexpand-all
# WTFPL-2: introspect-environment
# icu: colorlisp vendor/tree-sitter/src/unicode
# CC0-1.0: colorlisp clojure grammar
# fff-c crates: unique SPDX (Apache-2.0, Apache-2.0-with-LLVM-exceptions,
#	Boost-1.0, MIT-0, MPL-2.0, Unicode-3.0, plus tokens already listed).
LICENSE+="
	Apache-2.0 Apache-2.0-with-LLVM-exceptions BSD BSD-2 Boost-1.0
	CC0-1.0 COLL-Attribution ISC LLGPL-2.1 MIT MIT-0 MPL-2.0
	Unicode-3.0 Unlicense WTFPL-2 ZLIB icu public-domain
"
SLOT="0"
KEYWORDS="~amd64 ~ppc ~ppc64"
IUSE="test"
RESTRICT="!test? ( test )"

# Floor matches upstream sbcl.version at this tag; subslot rebuild on SBCL PV.
RDEPEND="
	>=dev-lisp/sbcl-2.6.6:=[source]
	dev-libs/openssl:=
	sys-apps/bubblewrap
	dev-vcs/git
"
BDEPEND="
	${RDEPEND}
	|| ( dev-lang/rust-bin dev-lang/rust )
	virtual/pkgconfig
"

# shellcheck disable=SC2329
src_prepare() {
	default

	# Floor-check host SBCL against upstream pin (minimum), then capture
	# the actual lisp-implementation-version for identity stamping.
	local floor host_pv
	floor=$(tr -d '[:space:]' < sbcl.version) || die
	: "${SBCL_HOME:=${BROOT}/usr/$(get_libdir)/sbcl}"
	export SBCL_HOME
	host_pv=$(
		sbcl --noinform --no-userinit --no-sysinit --non-interactive \
			--eval '(write-string (lisp-implementation-version))' \
			--eval '(terpri)'
	) || die "could not probe host SBCL version"
	host_pv=$(echo "${host_pv}" | tr -d '[:space:]')

	ver_test "${host_pv}" -ge "${floor}" ||
		die "host SBCL ${host_pv} is older than Autolith floor ${floor} (need >=dev-lisp/sbcl-${floor}[source])"

	# Stamp build-time identity into the tree (build ≡ run ≡ sources).
	printf '%s\n' "${host_pv}" > sbcl.version || die
	einfo "Stamped sbcl.version=${host_pv} (floor was ${floor})"

	# Disable network SBCL install paths in the runtime adapter.
	# Packaged installs must use system SBCL + synthetic source root only.
	cat > bin/autolith-runtime <<'EOF' || die
#!/usr/bin/env bash
# Gentoo packaging: network SBCL install is disabled.
# Use system SBCL from RDEPEND and AUTOLITH_SBCL / AUTOLITH_SBCL_SOURCE_ROOT.
set -euo pipefail

fail() {
	printf 'Autolith (Gentoo package): %s\n' "$1" >&2
	printf '%s\n' "${2:-Install dev-lisp/sbcl with USE=source; do not use bin/autolith-runtime --install.}" >&2
	exit 1
}

adapter_path=$(readlink -f -- "${BASH_SOURCE[0]}")
source_root=$(CDPATH= cd -- "$(dirname -- "$adapter_path")/.." && pwd)
expected_version=$(tr -d '[:space:]' < "$source_root/sbcl.version")

install_requested=false
script_path=
script_arguments=()

while (($#)); do
	case "$1" in
		--install)
			install_requested=true
			shift
			;;
		--script)
			(($# >= 2)) || fail "--script needs a pathname."
			script_path=$2
			shift 2
			while (($#)); do
				script_arguments+=("$1")
				shift
			done
			;;
		*)
			fail "unknown argument $1."
			;;
	esac
done

[[ -n "$script_path" ]] || fail "no Lisp script was provided."
[[ -f "$script_path" ]] || fail "Lisp script $script_path does not exist."

if [[ "$install_requested" == true ]]; then
	fail "network SBCL download/install is disabled in the packaged Autolith."
fi

sbcl_command=${AUTOLITH_SBCL:-}
if [[ -z "$sbcl_command" ]]; then
	sbcl_command=$(command -v sbcl 2>/dev/null) || fail "SBCL not found; set AUTOLITH_SBCL or install dev-lisp/sbcl."
fi
[[ -x "$sbcl_command" ]] || fail "AUTOLITH_SBCL does not name an executable."

actual=$("$sbcl_command" --noinform --no-userinit --no-sysinit --non-interactive \
	--eval '(write-string (lisp-implementation-version))' 2>/dev/null) ||
	fail "could not probe SBCL version."
actual=$(printf '%s' "$actual" | tr -d '[:space:]')
[[ "$actual" == "$expected_version" ]] ||
	fail "SBCL is $actual, packaged Autolith expects $expected_version." \
		"Re-emerge dev-util/autolith, or unset AUTOLITH_SBCL if it names another SBCL."

exec "$sbcl_command" --script "$script_path" "${script_arguments[@]}"
EOF
	chmod +x bin/autolith-runtime || die

	# Do not install script/install as a user entrypoint (network installer).
	if [[ -f script/install ]]; then
		chmod a-x script/install || die
	fi

	# Relocatable dumped cores: stash dump-root at save time; at image entry
	# translate ASDF/Quicklisp paths from dump-root onto the launcher source-root
	# (share dest). Do not hardcode /usr/share/autolith in dumped Lisp.
	cat > script/gentoo-fhs.lisp <<'GENTOO_FHS_LISP' || die
(defpackage #:autolith-gentoo-fhs
  (:use #:cl)
  (:export #:install-compile-namestring-hook
           #:call-with-translated-source-namestring
           #:stash-dump-source-root
           #:relocate-to-live-source-root
           #:install-live-source-root-record
           #:*dump-source-root*))

(in-package #:autolith-gentoo-fhs)

(defvar *dump-source-root* nil
  "Truename of the Autolith source root captured when the image was saved.")

(defun env-directory (name)
  (let ((value (uiop:getenv name)))
    (and (stringp value)
         (plusp (length value))
         (uiop:ensure-directory-pathname value))))

(defun dump-source-root-from-env ()
  (env-directory "AUTOLITH_DUMP_SOURCE_ROOT"))

(defun live-share-root ()
  (env-directory "AUTOLITH_LIVE_SOURCE_ROOT"))

(defun canonicalize-root (root)
  (uiop:ensure-directory-pathname
   (handler-case (truename root)
     (error () root))))

(defun root-namestring (root)
  (namestring (uiop:ensure-directory-pathname root)))

(defun pathname-namestring* (pathname)
  (namestring pathname))

(defun pathname-under-p (pathname root)
  (let ((path (ignore-errors (pathname-namestring* pathname)))
        (root-ns (ignore-errors (root-namestring root))))
    (and path root-ns
         (>= (length path) (length root-ns))
         (string= path root-ns :end1 (length root-ns)))))

(defun translate-path (pathname from-root to-root)
  (let* ((path (pathname-namestring* pathname))
         (from-ns (root-namestring from-root))
         (rel (subseq path (length from-ns))))
    (merge-pathnames rel (uiop:ensure-directory-pathname to-root))))

(defun sbcl-contrib-pathname-p (pathname)
  (let ((ns (namestring pathname)))
    (or (search "/sbcl/contrib/" ns)
        (search "/lib/sbcl/" ns)
        (search "/lib64/sbcl/" ns))))

(defun same-root-p (left right)
  (equal (namestring (canonicalize-root left))
         (namestring (canonicalize-root right))))

(defun set-symbol-value (package-name symbol-name value)
  (let* ((package (find-package package-name))
         (symbol (and package (find-symbol symbol-name package))))
    (when symbol
      (setf (symbol-value symbol) value)
      t)))

(defun local-projects-directory ()
  (uiop:ensure-directory-pathname
   (merge-pathnames "autolith/qlot-local-projects/"
                    (uiop:xdg-cache-home))))

(defun call-with-translated-source-namestring (pathname thunk)
  (let ((dump (dump-source-root-from-env))
        (live (live-share-root)))
    (if (and dump live (pathname-under-p pathname dump))
        (let ((sb-c::*source-namestring*
               (namestring (translate-path pathname dump live))))
          (funcall thunk))
        (funcall thunk))))

(defun install-compile-namestring-hook ()
  (let ((gf-name
          (or (find-symbol "CALL-WITH-AROUND-COMPILE-HOOK" "ASDF")
              (find-symbol "CALL-WITH-AROUND-COMPILE-HOOK"
                           "ASDF/LISP-ACTION")))
        (class-name (find-symbol "CL-SOURCE-FILE" "ASDF")))
    (unless (and gf-name class-name)
      (error "ASDF compile hook symbols are missing."))
    (eval
     `(defmethod ,gf-name :around ((component ,class-name) function)
        (let ((dump (dump-source-root-from-env))
              (live (live-share-root))
              (source (asdf:component-pathname component)))
          (if (and dump live source (pathname-under-p source dump))
              (let ((sb-c::*source-namestring*
                     (namestring (translate-path source dump live))))
                (call-next-method))
              (call-next-method))))))
  t)

(defun stash-dump-source-root (&optional source-root)
  ;; Resolve temporary storage from the booting process, not Portage's TMPDIR.
  (setf uiop:*temporary-directory* nil)
  (setf *dump-source-root*
        (canonicalize-root
         (or source-root
             (dump-source-root-from-env)
             (ignore-errors (asdf:system-source-directory :autolith))
             (uiop:getcwd))))
  *dump-source-root*)

(defun set-system-source-file (system pathname)
  (let ((setter
          (ignore-errors
            (fdefinition
             (list 'setf (find-symbol "SYSTEM-SOURCE-FILE" "ASDF"))))))
    (when (and system setter pathname (probe-file pathname))
      (funcall setter pathname system)
      t)))

(defun relocate-to-live-source-root (live-source-root)
  (let ((dump-root *dump-source-root*))
    (unless dump-root
      (return-from relocate-to-live-source-root nil))
    (let ((live (uiop:ensure-directory-pathname live-source-root)))
      (when (string= (root-namestring dump-root) (root-namestring live))
        (return-from relocate-to-live-source-root nil))
      (when (find-package "ASDF")
        (dolist (name (uiop:symbol-call '#:asdf '#:already-loaded-systems))
          (let* ((system (uiop:symbol-call '#:asdf '#:registered-system name))
                 (asd (and system
                           (ignore-errors
                             (uiop:symbol-call '#:asdf '#:system-source-file
                                               system)))))
            (when (and asd
                       (pathname-under-p asd dump-root)
                       (not (sbcl-contrib-pathname-p asd)))
              (set-system-source-file
               system (translate-path asd dump-root live)))))
        (let ((autolith-asd
                (make-pathname :name "autolith" :type "asd" :defaults live))
              (sys (uiop:symbol-call '#:asdf '#:registered-system "autolith")))
          (set-system-source-file sys autolith-asd))
        (uiop:symbol-call '#:asdf '#:clear-output-translations)
        (uiop:symbol-call '#:asdf '#:initialize-output-translations))
      (let ((ql-home (merge-pathnames ".qlot/" live)))
        (when (probe-file ql-home)
          (let ((home (uiop:ensure-directory-pathname ql-home)))
            (set-symbol-value "QL" "*QUICKLISP-HOME*" home)
            (set-symbol-value "QL-SETUP" "*QUICKLISP-HOME*" home))))
      (let ((index-dir (local-projects-directory)))
        (ensure-directories-exist index-dir)
        (set-symbol-value "QL" "*LOCAL-PROJECT-DIRECTORIES*" (list index-dir))
        (set-symbol-value "QUICKLISP-CLIENT" "*LOCAL-PROJECT-DIRECTORIES*"
                          (list index-dir)))
      t)))

;;; Image records that name their source root must name the live share, not the
;;; dump root, or the installed core fails its own probe. Translation needs both
;;; AUTOLITH_DUMP_SOURCE_ROOT and AUTOLITH_LIVE_SOURCE_ROOT and a root whose
;;; truename is the dump root's, so saved cores at run time and records without
;;; :source-root keep the original behavior.
(defvar *original-image-build-record* nil)
(defvar *original-image-build-record-compatible-p* nil)

(defun directory-truename (root)
  (let ((actual (ignore-errors (truename (uiop:ensure-directory-pathname root)))))
    (and actual (uiop:ensure-directory-pathname actual))))

(defun source-root-translation (source-root)
  "Return the dump and live root namestrings when SOURCE-ROOT is the dump root."
  (let ((dump (dump-source-root-from-env))
        (live (live-share-root)))
    (when (and dump live source-root)
      (let ((dump-actual (directory-truename dump))
            (given-actual (directory-truename source-root)))
        (when (and dump-actual given-actual
                   (string= (namestring dump-actual) (namestring given-actual)))
          (values (uiop:native-namestring dump-actual)
                  (uiop:native-namestring live)))))))

(defun record-source-root-tail (record)
  "Return the property tail holding RECORD's :source-root, or NIL."
  (and (consp record)
       (ignore-errors
        (and (evenp (list-length (rest record)))
             (nth-value 2 (get-properties (rest record) '(:source-root)))))))

(defun record-with-source-root (record namestring)
  (cons (first record)
        (loop for (key value) on (rest record) by #'cddr
              append (list key (if (eq key :source-root) namestring value)))))

(defun image-record-function (name)
  (let* ((package (find-package "SBCL-GENERATIONS"))
         (symbol (and package
                      (multiple-value-bind (symbol status) (find-symbol name package)
                        (and (eq status :external) symbol)))))
    (unless (and symbol (fboundp symbol))
      (error "SBCL-GENERATIONS:~A is missing; update the Gentoo live source-root record wrapper."
             name))
    symbol))

(defun install-live-source-root-record ()
  (let ((build (image-record-function "IMAGE-BUILD-RECORD"))
        (compatible (image-record-function "IMAGE-BUILD-RECORD-COMPATIBLE-P")))
    (unless *original-image-build-record*
      (let ((original-build (fdefinition build))
            (original-compatible (fdefinition compatible)))
        (setf *original-image-build-record* original-build
              *original-image-build-record-compatible-p* original-compatible
              (fdefinition build)
              (lambda (source-root &rest arguments)
                (let ((record (apply original-build source-root arguments))
                      (live (nth-value 1 (source-root-translation source-root))))
                  (if (and live (record-source-root-tail record))
                      (record-with-source-root record live)
                      record)))
              (fdefinition compatible)
              (lambda (record source-root &rest arguments)
                (multiple-value-bind (dump live) (source-root-translation source-root)
                  (let ((tail (and dump (record-source-root-tail record))))
                    (apply original-compatible
                           (if (and tail (equal (second tail) live))
                               (record-with-source-root record dump)
                               record)
                           source-root
                           arguments)))))))
    t))
GENTOO_FHS_LISP

	python3 - <<'GENTOO_PATCH_PY' || die "failed to patch Autolith image entry for relocatable runtime"
from pathlib import Path


def replace_once(path, old, new):
    text = Path(path).read_text()
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"{path}: expected exactly 1 match, got {count}")
    Path(path).write_text(text.replace(old, new, 1))


replace_once(
    "src/startup/active-image.lisp",
    """        (platform-setenv "AUTOLITH_SOURCE_ROOT" (namestring source-root))
        (restart-case
            (main (rest arguments))""",
    """        (platform-setenv "AUTOLITH_SOURCE_ROOT" (namestring source-root))
        (uiop:symbol-call '#:autolith-gentoo-fhs
                          '#:relocate-to-live-source-root
                          source-root)
        (restart-case
            (main (rest arguments))""",
)

replace_once(
    "src/startup/active-image.lisp",
    '''(defun active-image--prepare-saver ()
  "Clear this process's session and credential state before it is saved."
  (setf *active-application* nil''',
    '''(defun active-image--prepare-saver ()
  "Clear this process's session and credential state before it is saved."
  (uiop:symbol-call '#:autolith-gentoo-fhs '#:stash-dump-source-root)
  (setf *active-application* nil''',
)

replace_once(
    "recovery/runtime.lisp",
    """  (let ((source-root
          (uiop:ensure-directory-pathname
           (or (first arguments)
               (error "The recovery image needs the source root.")))))
    (if (equal (rest arguments) '("--probe"))""",
    """  (let ((source-root
          (uiop:ensure-directory-pathname
           (or (first arguments)
               (error "The recovery image needs the source root.")))))
    (unless (equal (rest arguments) '("--probe"))
      (uiop:symbol-call '#:autolith-gentoo-fhs
                        '#:relocate-to-live-source-root
                        source-root))
    (if (equal (rest arguments) '("--probe"))""",
)

replace_once(
    "recovery/runtime.lisp",
    """  (ensure-directories-exist pathname)
  (sb-ext:save-lisp-and-die (namestring pathname)
                            :toplevel    #'recovery-main""",
    """  (ensure-directories-exist pathname)
  (uiop:symbol-call '#:autolith-gentoo-fhs '#:stash-dump-source-root)
  (sb-ext:save-lisp-and-die (namestring pathname)
                            :toplevel    #'recovery-main""",
)

replace_once(
    "script/build-active.lisp",
    """  (load project-setup)
  (load (merge-pathnames "script/build-sandbox.lisp" source-root))""",
    """  (load project-setup)
  (load (merge-pathnames "script/gentoo-fhs.lisp" source-root))
  (uiop:symbol-call '#:autolith-gentoo-fhs '#:install-compile-namestring-hook)
  (load (merge-pathnames "script/build-sandbox.lisp" source-root))""",
)

replace_once(
    "script/build-active.lisp",
    """  (asdf:load-system :autolith)
""",
    """  (asdf:load-system :autolith)
  (uiop:symbol-call '#:autolith-gentoo-fhs '#:install-live-source-root-record)
""",
)

replace_once(
    "script/build-recovery.lisp",
    """             (uiop:symbol-call '#:ql '#:quickload :serapeum :silent t)
             (let ((package (or (find-package "AUTOLITH")
                                (make-package "AUTOLITH" :use '("CL")))))
               (export (mapcar (lambda (name) (intern name package))
                               '("RECOVERY-MAIN" "RECOVERY-IMAGE-SAVE"))
                       package))
             (load (merge-pathnames "recovery/runtime.lisp" source-root)))""",
    """             (load (merge-pathnames "script/gentoo-fhs.lisp" source-root))
             (uiop:symbol-call '#:autolith-gentoo-fhs '#:install-compile-namestring-hook)
             (uiop:symbol-call '#:ql '#:quickload :serapeum :silent t)
             (let ((package (or (find-package "AUTOLITH")
                                (make-package "AUTOLITH" :use '("CL")))))
               (export (mapcar (lambda (name) (intern name package))
                               '("RECOVERY-MAIN" "RECOVERY-IMAGE-SAVE"))
                       package))
             (let ((runtime (merge-pathnames "recovery/runtime.lisp" source-root)))
               (uiop:symbol-call '#:autolith-gentoo-fhs
                                 '#:call-with-translated-source-namestring
                                 runtime
                                 (lambda () (load runtime)))))""",
)
GENTOO_PATCH_PY
}

# shellcheck disable=SC2329
src_compile() {
	local deps_root="${WORKDIR}"
	local qlot_src="${deps_root}/.qlot"
	local fff_src="${deps_root}/fff"
	local host_pv
	host_pv=$(tr -d '[:space:]' < sbcl.version) || die

	[[ -d ${qlot_src} ]] || die "deps tarball missing .qlot/ at ${qlot_src}"
	[[ -d ${fff_src} ]] || die "deps tarball missing fff/ at ${fff_src}"

	# Materialize offline .qlot into the source tree.
	rm -rf .qlot || die
	cp -a "${qlot_src}" .qlot || die

	# --from-source loads .qlot/local-init/; dumped cores do not.
	# Point Quicklisp's local-projects index at XDG cache (share stays read-only).
	mkdir -p .qlot/local-init || die
	cat > .qlot/local-init/qlot-00-fhs.lisp <<'QLOT_00_FHS' || die
(defpackage #:qlot/local-init/fhs
  (:use #:cl))
(in-package #:qlot/local-init/fhs)

(let ((directory
        (uiop:ensure-directory-pathname
         (merge-pathnames "autolith/qlot-local-projects/"
                          (uiop:xdg-cache-home)))))
  (ensure-directories-exist directory)
  (setf ql:*local-project-directories* (list directory)))
QLOT_00_FHS

	# --- fff (cargo offline) ---
	einfo "Building fff (offline cargo)…"
	pushd "${fff_src}" >/dev/null || die
	# Prefer release lib path used by upstream build-fff.lisp.
	local cargo_target="${CARGO_TARGET_DIR:-${T}/fff-target}"
	export CARGO_TARGET_DIR="${cargo_target}"
	cargo build --offline --locked --release -p fff-c || die "cargo build fff-c failed"
	local fff_so
	fff_so=$(find "${cargo_target}" -type f -name 'libfff_c.so' -print -quit) || die
	[[ -n ${fff_so} && -f ${fff_so} ]] || die "libfff_c.so not produced"
	mkdir -p "${T}/natives" || die
	cp -a "${fff_so}" "${T}/natives/libfff_c.so" || die
	popd >/dev/null || die

	# --- colorlisp tree-sitter native (from .qlot software tree) ---
	einfo "Building colorlisp native library…"
	local colorlisp_c colorlisp_root
	colorlisp_c=$(
		find .qlot -type f -path '*/native/colorlisp-tree-sitter.c' -print -quit
	) || die
	[[ -n ${colorlisp_c} && -f ${colorlisp_c} ]] ||
		die "colorlisp native/colorlisp-tree-sitter.c not found under .qlot"
	colorlisp_root=$(dirname "$(dirname "${colorlisp_c}")") || die
	(
		cd "${colorlisp_root}" || die
		# Mirror nix package.nix compile line (offline; sources are vendored in git).
		# shellcheck disable=SC2046
		$(tc-getCC) -shared -fPIC -O2 -std=gnu11 -fvisibility=hidden \
			-I vendor/tree-sitter/include \
			-I vendor/tree-sitter/src \
			$(find vendor/grammars -mindepth 1 -maxdepth 1 -type d -printf '-I %p ') \
			-o "${T}/natives/libcolorlisp-tree-sitter.so" \
			native/colorlisp-tree-sitter.c \
			vendor/tree-sitter/src/lib.c \
			$(find vendor/grammars -type f -name parser.c -print | sort) \
			$(find vendor/grammars -type f -name scanner.c -print | sort) \
			|| die "colorlisp native build failed"
	)

	# --- cl-exec-sandbox helper ---
	einfo "Building cl-exec-sandbox helper…"
	local sandbox_helper sandbox_root
	sandbox_helper=$(
		find .qlot -type f -path '*/scripts/build-helper' -print -quit
	) || die
	[[ -n ${sandbox_helper} && -f ${sandbox_helper} ]] ||
		die "cl-exec-sandbox scripts/build-helper not found under .qlot"
	sandbox_root=$(dirname "$(dirname "${sandbox_helper}")") || die
	bash "${sandbox_helper}" || die "sandbox helper build failed"
	cp -a "${sandbox_root}/build/cl-exec-sandbox-helper" \
		"${T}/natives/cl-exec-sandbox-helper" || die

	# Select the source payload once. src_install exports the committed index.
	rm -rf .github nix server tests native checks emacs || die
	rm -f .gitattributes flake.nix flake.lock cheque.sexp sbcl-windows-releases.sha256 || die
	rm -f bin/autolith-release || die
	find bin -mindepth 1 -maxdepth 1 ! -name autolith ! -name autolith-active \
		! -name autolith-runtime ! -name autolith-search-worker -delete || die
	rm -f script/install script/bootstrap script/bootstrap.lisp \
		script/qlot-install.lisp script/build-fff script/build-fff.lisp || die
	rm -f sbcl-source.sha256 AGENTS.md AUTOLITH.org || die
	cp "${FILESDIR}/gentoo-bootstrap" script/bootstrap || die
	chmod 0755 script/bootstrap || die

	einfo "Fabricating git provenance for image builds…"
	git init --quiet --initial-branch=master . || die
	git config user.name "Autolith Gentoo build" || die
	git config user.email "portage@localhost" || die
	git config gc.auto 0 || die
	printf '%s\n' '/.qlot/' '/sbcl-source/' >> .git/info/exclude || die

	local -a payload=(
		.gitignore LICENSE README.org VERSION autolith.asd bin docs qlfile
		qlfile.lock recovery sbcl.version script src
	)
	local optional
	for optional in sbcl-minimum.version sbcl-source-releases.sha256; do
		[[ ! -f ${optional} ]] || payload+=( "${optional}" )
	done
	git add --force -- "${payload[@]}" || die
	GIT_AUTHOR_DATE='2000-01-01T00:00:00Z' \
		GIT_COMMITTER_DATE='2000-01-01T00:00:00Z' \
		git commit --quiet --message "Autolith ${PV} Portage source" || die
	git gc --quiet --prune=now || die
	rm -f .git/hooks/*.sample || die
	rm -f .git/index || die
	git read-tree HEAD || die
	# gc pack-refs can leave .git/refs empty; Portage drops empty dirs and
	# Git then refuses the tree as a repository. Keep a loose master ref.
	mkdir -p .git/refs/heads || die
	git update-ref refs/heads/master HEAD || die

	# --- Synthetic SBCL source root (USE=source layout) ---
	local gentoo_src="${BROOT}/usr/$(get_libdir)/sbcl/src"
	[[ -d ${gentoo_src} ]] ||
		die "Gentoo SBCL sources missing at ${gentoo_src}; need USE=source on dev-lisp/sbcl"
	mkdir -p "${T}/sbcl-source-root" || die
	printf '"%s"\n' "${host_pv}" > "${T}/sbcl-source-root/version.lisp-expr" || die
	ln -sfn "${gentoo_src}" "${T}/sbcl-source-root/src" || die

	# Export env for core builds and later install.
	# SBCL_HOME is required for nested sbcl children under a clean Portage env.
	: "${SBCL_HOME:=${BROOT}/usr/$(get_libdir)/sbcl}"
	export SBCL_HOME
	export AUTOLITH_SBCL="$(command -v sbcl)"
	export AUTOLITH_SBCL_SOURCE_ROOT="${T}/sbcl-source-root"
	export AUTOLITH_FFF_LIBRARY="${T}/natives/libfff_c.so"
	export COLORLISP_NATIVE_LIBRARY="${T}/natives/libcolorlisp-tree-sitter.so"
	export CL_EXEC_SANDBOX_HELPER="${T}/natives/cl-exec-sandbox-helper"
	export CL_EXEC_SANDBOX_BWRAP="$(command -v bwrap)"
	export HOME="${T}/home"
	export XDG_DATA_HOME="${T}/xdg-data"
	export XDG_CACHE_HOME="${T}/xdg-cache"
	export XDG_STATE_HOME="${T}/xdg-state"
	mkdir -p "${HOME}" "${XDG_DATA_HOME}" "${XDG_CACHE_HOME}" "${XDG_STATE_HOME}" || die
	# Compile-time debug namestrings: map ${S} → live share dest (ebuild-known).
	export AUTOLITH_DUMP_SOURCE_ROOT="${S}"
	export AUTOLITH_LIVE_SOURCE_ROOT="${EPREFIX}/usr/share/autolith"

	# C lean A: emerge-time recovery + active cores under T, installed privately.
	# Manifests are written beside each core as manifest.sexp — use separate dirs.
	local recovery_core="${T}/cores/recovery/autolith-recovery.core"
	local active_core="${T}/cores/active/autolith-active.core"
	mkdir -p "${T}/cores/recovery" "${T}/cores/active" || die
	export AUTOLITH_RECOVERY_CORE="${recovery_core}"
	export AUTOLITH_ACTIVE_CORE="${active_core}"

	# Use --script alone (implies --disable-debugger --quit). Do NOT also pass
	# --non-interactive: on SBCL 2.6.x that combination can skip script body
	# and exit 0 without building a core.
	einfo "Building recovery core…"
	sbcl --noinform --no-userinit --no-sysinit \
		--script "${S}/script/build-recovery.lisp" \
		"${recovery_core}" \
		|| die "recovery core build failed"
	[[ -f ${recovery_core} ]] || die "recovery core missing after build"
	[[ -f ${T}/cores/recovery/manifest.sexp ]] ||
		die "recovery manifest.sexp missing after build"

	einfo "Building active core…"
	sbcl --noinform --no-userinit --no-sysinit \
		--script "${S}/script/build-active.lisp" \
		"${active_core}" \
		|| die "active core build failed"
	[[ -f ${active_core} ]] || die "active core missing after build"
	[[ -f ${T}/cores/active/manifest.sexp ]] ||
		die "active manifest.sexp missing after build"
}

# shellcheck disable=SC2329
src_install() {
	local autolith_share="/usr/share/autolith"
	local autolith_libdir="/usr/$(get_libdir)/autolith"
	local sharedir="${ED}${autolith_share}"
	local host_pv
	host_pv=$(tr -d '[:space:]' < sbcl.version) || die

	dodir "${autolith_share}"

	# ColorLisp vendor C is compile-only; strip it and other agreed .qlot
	# leaves from ${S} before the keep-list copy (deps tarball still has C).
	[[ -d .qlot ]] || die "missing .qlot at ${S}/.qlot"
	rm -rf .qlot/tmp || die
	local qlot_path
	while IFS= read -r qlot_path; do
		[[ -n ${qlot_path} ]] || continue
		rm -rf "${qlot_path}" || die
	done < <(
		find .qlot \( \
			-type d \( \
				-path '*/colorlisp*/vendor/grammars' \
				-o -path '*/colorlisp*/vendor/tree-sitter' \
				-o -path '*/colorlisp*/vendor/common' \
				-o -path '*/cl-exec-sandbox*/build' \
				-o -path '*/bordeaux-threads*/docs' \
				-o -path '*/ironclad*/testing' \
				-o -name '.github' \
			\) \
			-o -type f -path '*/colorlisp*/native/colorlisp-tree-sitter.c' \
			\) -print
		if [[ -d .qlot/dists/cffi ]]; then
			find .qlot/dists/cffi -type d \( -name doc -o -name tests -o -name examples \) -print
		fi
	)

	# Export the same contents and modes used to build the cores.
	git -c safe.directory="${S}" checkout-index --all --prefix="${sharedir}/" ||
		die "could not stage tracked Autolith payload"
	cp -a .qlot .git "${sharedir}/" || die
	keepdir "${autolith_share}/.git/refs"
	keepdir "${autolith_share}/.git/refs/heads"

	# Architecture-specific natives
	insinto "${autolith_libdir}/lib"
	doins "${T}/natives/libfff_c.so"
	doins "${T}/natives/libcolorlisp-tree-sitter.so"
	exeinto "${autolith_libdir}/libexec"
	doexe "${T}/natives/cl-exec-sandbox-helper"

	# Cores + manifests (dirname/core → dirname/manifest.sexp)
	insinto "${autolith_libdir}/cores/recovery"
	doins "${T}/cores/recovery/autolith-recovery.core"
	doins "${T}/cores/recovery/manifest.sexp"
	insinto "${autolith_libdir}/cores/active"
	doins "${T}/cores/active/autolith-active.core"
	doins "${T}/cores/active/manifest.sexp"

	# Synthetic SBCL source root under the share dest.
	dodir "${autolith_share}/sbcl-source"
	printf '"%s"\n' "${host_pv}" \
		> "${ED}${autolith_share}/sbcl-source/version.lisp-expr" || die
	dosym -r "/usr/$(get_libdir)/sbcl/src" "${autolith_share}/sbcl-source/src"

	# /usr/bin/autolith wrapper (two dests)
	local wrapper="${T}/autolith-wrapper"
	local runtime_env="${T}/autolith-runtime-env"
	# Expand EPREFIX at install time (wrapper runs with set -u; EPREFIX is not
	# defined in the user's shell). Runtime overrides still use \${VAR:-...}.
	cat > "${runtime_env}" <<EOF || die
#!/usr/bin/env bash
# Gentoo mndz-overlay wrapper for Autolith ${PV}
share="${EPREFIX}${autolith_share}"
lib="${EPREFIX}${autolith_libdir}"
export AUTOLITH_SBCL="\${AUTOLITH_SBCL:-${EPREFIX}/usr/bin/sbcl}"
export AUTOLITH_SBCL_SOURCE_ROOT="\${AUTOLITH_SBCL_SOURCE_ROOT:-\${share}/sbcl-source}"
export AUTOLITH_FFF_LIBRARY="\${AUTOLITH_FFF_LIBRARY:-\${lib}/lib/libfff_c.so}"
export COLORLISP_NATIVE_LIBRARY="\${COLORLISP_NATIVE_LIBRARY:-\${lib}/lib/libcolorlisp-tree-sitter.so}"
export CL_EXEC_SANDBOX_HELPER="\${CL_EXEC_SANDBOX_HELPER:-\${lib}/libexec/cl-exec-sandbox-helper}"
export CL_EXEC_SANDBOX_BWRAP="\${CL_EXEC_SANDBOX_BWRAP:-\$(command -v bwrap)}"
export AUTOLITH_RECOVERY_CORE="\${AUTOLITH_RECOVERY_CORE:-\${lib}/cores/recovery/autolith-recovery.core}"
export AUTOLITH_ACTIVE_CORE="\${AUTOLITH_ACTIVE_CORE:-\${lib}/cores/active/autolith-active.core}"
export AUTOLITH_INSTALLATION_KIND="\${AUTOLITH_INSTALLATION_KIND:-gentoo}"

# Allow Git status and trailing-slash clones from the packaged source.
export GIT_CONFIG_COUNT=2
export GIT_CONFIG_KEY_0=safe.directory
export GIT_CONFIG_VALUE_0="\${share}"
export GIT_CONFIG_KEY_1=safe.directory
export GIT_CONFIG_VALUE_1="\${share}/.git"
export GIT_OPTIONAL_LOCKS=0

EOF
	insinto "${autolith_libdir}"
	doins "${runtime_env}"

	cat > "${wrapper}" <<EOF || die
#!/usr/bin/env bash
set -euo pipefail
source "${EPREFIX}${autolith_libdir}/autolith-runtime-env"
exec bash "\${share}/bin/autolith" "\$@"
EOF
	newbin "${wrapper}" autolith

	insinto "${autolith_libdir}/libexec"
	doins "${FILESDIR}/validate-install.lisp" "${FILESDIR}/smoke-registry.lisp"
	exeinto "${autolith_libdir}/libexec"
	doexe "${FILESDIR}/installed-check"

	local staged_status packaged_head
	packaged_head=$(git -c safe.directory="${sharedir}" -C "${sharedir}" rev-parse HEAD) || die
	# The staged active core probes the staged share: map it to the live root
	# its record names, and let Git provenance read the staged repository.
	AUTOLITH_DUMP_SOURCE_ROOT="${ED}${autolith_share}" \
		AUTOLITH_LIVE_SOURCE_ROOT="${EPREFIX}${autolith_share}" \
		GIT_CONFIG_COUNT=2 \
		GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="${sharedir}" \
		GIT_CONFIG_KEY_1=safe.directory GIT_CONFIG_VALUE_1="${sharedir}/.git" \
		GIT_OPTIONAL_LOCKS=0 \
		sbcl --noinform --no-userinit --no-sysinit --script "${FILESDIR}/validate-install.lisp" \
		"${sharedir}/" "${ED}${autolith_libdir}/cores/" "${packaged_head}" ||
		die "Autolith staged runtime validation failed"

	staged_status=$(git -c safe.directory="${sharedir}" -C "${sharedir}" status --porcelain --untracked-files=all) ||
		die "could not inspect staged Autolith provenance"
	[[ -z ${staged_status} ]] || die "staged Autolith Git tree is dirty: ${staged_status}"
	# Leave the packaged index stat-less after checking the staged tree.
	rm -f "${sharedir}/.git/index" || die
	git -c safe.directory="${sharedir}" -C "${sharedir}" read-tree HEAD || die

	dodoc README.org LICENSE || true
}

# shellcheck disable=SC2329
src_test() {
	# Minimal offline verification: stamped version + wrapper --version path
	# is not available pre-install; probe recovery core boots and reports.
	local host_pv
	host_pv=$(tr -d '[:space:]' < sbcl.version) || die
	[[ -f ${T}/cores/recovery/autolith-recovery.core ]] || die "recovery core missing for tests"
	[[ -f ${T}/natives/libfff_c.so ]] || die "fff library missing for tests"

	# Load packaged asd via qlot setup and assert version string.
	export AUTOLITH_SBCL="$(command -v sbcl)"
	export AUTOLITH_SBCL_SOURCE_ROOT="${T}/sbcl-source-root"
	export AUTOLITH_FFF_LIBRARY="${T}/natives/libfff_c.so"
	export COLORLISP_NATIVE_LIBRARY="${T}/natives/libcolorlisp-tree-sitter.so"
	export CL_EXEC_SANDBOX_HELPER="${T}/natives/cl-exec-sandbox-helper"
	export CL_EXEC_SANDBOX_BWRAP="$(command -v bwrap)"
	export HOME="${T}/home"
	export XDG_DATA_HOME="${T}/xdg-data"

	: "${SBCL_HOME:=${BROOT}/usr/$(get_libdir)/sbcl}"
	export SBCL_HOME
	sbcl --noinform --no-userinit --no-sysinit --non-interactive \
		--eval "(load \"${S}/.qlot/setup.lisp\")" \
		--eval "(asdf:load-asd \"${S}/autolith.asd\")" \
		--eval "(ql:quickload :autolith :silent t)" \
		--eval "(let ((v (asdf:component-version (asdf:find-system :autolith)))) (unless (string= v \"${PV}\") (error \"version ~A != ${PV}\" v)))" \
		--quit \
		|| die "offline autolith load / version check failed"

	einfo "src_test: offline load of autolith ${PV} succeeded (SBCL ${host_pv})"
}

# shellcheck disable=SC2329
pkg_postinst() {
	[[ ${ROOT} == / ]] || return 0
	local runtime_env="${EPREFIX}/usr/$(get_libdir)/autolith/autolith-runtime-env"
	if ! (
		unset AUTOLITH_SBCL AUTOLITH_ACTIVE_CORE
		source "${runtime_env}" &&
			timeout 30 "${AUTOLITH_SBCL}" --noinform --core "${AUTOLITH_ACTIVE_CORE}" \
				--end-runtime-options "${share}" --autolith-internal-active-image-probe
	) </dev/null >/dev/null 2>&1; then
		ewarn "The installed Autolith active core failed its probe."
		ewarn "Re-emerge dev-util/autolith to rebuild the Gentoo Autolith images."
	fi
}
