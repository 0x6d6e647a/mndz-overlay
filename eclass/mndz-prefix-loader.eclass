# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

# @ECLASS: mndz-prefix-loader.eclass
# @MAINTAINER:
# Anthony Mendez <738092+0x6d6e647a@users.noreply.github.com>
# @SUPPORTED_EAPIS: 8
# @BLURB: start prebuilt binaries with a Gentoo Prefix's dynamic loader
# @DESCRIPTION:
# Prebuilt binaries name the host's dynamic loader, such as
# /lib64/ld-linux-x86-64.so.2. A Gentoo Prefix on an older host would start
# them with that loader, whose glibc is too old for them. With USE=prefix,
# mndz-prefix-loader_set gives every ELF executable under a directory the
# interpreter of the prefix's bash instead. Natively it does nothing.
#
# An ebuild calls it once the files are in place: from src_prepare on ${S}
# when a later phase runs the binary, or from src_install on ${ED}. This
# eclass does not export a phase.

case ${EAPI} in
	8) ;;
	*) die "${ECLASS}: EAPI ${EAPI:-0} not supported" ;;
esac

if [[ -z ${_MNDZ_PREFIX_LOADER_ECLASS} ]]; then
_MNDZ_PREFIX_LOADER_ECLASS=1

# Portage reads BDEPEND.
# shellcheck disable=SC2034
BDEPEND="prefix? ( dev-util/patchelf )"

# @FUNCTION: mndz-prefix-loader_set
# @USAGE: <dir> [skip-basename]...
# @DESCRIPTION:
# With USE=prefix, set the interpreter of every executable file under <dir>
# that names one to the interpreter of ${EPREFIX}/bin/bash, and log
# "interpreter set:" for each file. Static binaries, scripts, and files
# whose basename is one of the skip arguments keep their interpreter.
#
# Electron's chrome-sandbox is such a skip: it needs only glibc 2.4, and an
# operator may make it setuid root, so it must not trust a loader the prefix
# owner can replace.
mndz-prefix-loader_set() {
	use prefix || return 0
	local dir=${1:?} interp f s
	shift
	[[ -d ${dir} ]] || die "${FUNCNAME[0]}: ${dir} is not a directory"
	interp=$(patchelf --print-interpreter "${EPREFIX}/bin/bash") || die
	while IFS= read -r -d '' f; do
		for s; do
			[[ ${f##*/} == "${s}" ]] && continue 2
		done
		patchelf --print-interpreter "${f}" &>/dev/null || continue
		patchelf --set-interpreter "${interp}" "${f}" || die "patchelf ${f}"
		einfo "interpreter set: ${f#"${ED}"}"
	done < <(find "${dir}" -type f -perm -u+x -print0)
}

fi
