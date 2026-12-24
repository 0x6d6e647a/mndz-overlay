# Copyright 2020-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

PYTHON_COMPAT=( python3_13 )
inherit python-single-r1

DESCRIPTION="CMake LSP Implementation"
HOMEPAGE="https://github.com/regen100/cmake-language-server"
# Upstream commit: 3e5e86736cc0ca6c8fa6e725347b22021f9af9ce
SRC_URI="
	https://github.com/regen100/cmake-language-server/archive/refs/tags/v0.1.11.tar.gz
		-> ${P}.tar.gz
	https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/cmake-language-server-${PV}/cmake-language-server-${PV}-deps.tar.xz
"

S="${WORKDIR}/${P}"
LICENSE="MIT"
SLOT="0"
# Tilde form of every arch that ::gentoo keywords for the dev-lang/python slot
# in PYTHON_COMPAT. Free-threaded slots and live ebuilds are excluded.
KEYWORDS="~alpha ~amd64 ~arm ~arm64 ~hppa ~loong ~m68k ~mips ~ppc ~ppc64 ~riscv ~s390 ~sparc ~x86"
IUSE="+format test"
RESTRICT="!test? ( test )"
REQUIRED_USE="${PYTHON_REQUIRED_USE}"

RDEPEND="
	${PYTHON_DEPS}
	dev-lang/python:3.13
	dev-build/cmake
"
DEPEND="${RDEPEND}"
BDEPEND="
	${PYTHON_DEPS}
	dev-lang/python:3.13
	dev-build/cmake
	dev-python/pdm
"

# pdm runs the virtualenv's interpreter on pdm's own modules, with flags that
# ignore PYTHONDONTWRITEBYTECODE. When that interpreter is not the one pdm is
# installed for, it writes bytecode for its own version beside the live modules,
# which only the sandbox stops, and a prefix build has none. Copy those modules
# into the build directory, and let pdm_run use the copy.
# pdm finds packaging and dep_logic through their metadata, so without the
# .dist-info directories it still uses the live modules.
pdm_copy_modules() {
	local script py site found module path
	PDM_SCRIPT=
	for script in "${BROOT}/usr/lib/python-exec/${EPYTHON}/pdm" "${BROOT}"/usr/lib/python-exec/*/pdm; do
		if [[ -f ${script} ]]; then
			PDM_SCRIPT=${script}
			break
		fi
	done
	[[ -n ${PDM_SCRIPT} ]] || die "pdm python-exec script is missing"
	py=$(head -n 1 "${PDM_SCRIPT}") || die
	py=${py#\#!}
	py=${py%%[[:space:]]*}
	site=$("${py}" -P -c 'import os, pdm; print(os.path.dirname(pdm.__path__[0]))') || die

	PDM_MODULES="${T}/pdm-modules"
	mkdir -p "${PDM_MODULES}" || die
	cp -r "${site}"/{pdm,packaging,dep_logic} "${site}"/{packaging,dep_logic}-*.dist-info \
		"${PDM_MODULES}/" || die

	found=$(PYTHONPATH="${PDM_MODULES}" "${py}" -P -c '
import importlib.metadata, os, pdm
print("pdm", os.path.dirname(pdm.__path__[0]))
for module in "packaging", "dep_logic":
    print(module, importlib.metadata.distribution(module).locate_file(""))
') || die "pdm's modules cannot be located"
	while read -r module path; do
		[[ ${path} == "${PDM_MODULES}" ]] \
			|| die "${module} resolves to ${path}, not to the private copy in ${PDM_MODULES}"
	done <<< "${found}"
}

# Only pdm sees the copy. pip and pytest use the virtualenv's own modules.
pdm_run() {
	PYTHONPATH="${PDM_MODULES}" "${PDM_SCRIPT}" "$@"
}

# Point the implicit PyPI source at the unpacked dists/ directory.
# src_test runs before src_install, so both phases share this edit.
pdm_point_pypi_at_dists() {
	local pyproject="${S}/pyproject.toml"
	[[ -f ${pyproject} ]] || die "pyproject.toml is missing"
	if grep -q 'type = "find_links"' "${pyproject}"; then
		return 0
	fi
	cat >> "${pyproject}" <<-EOF || die
	[[tool.pdm.source]]
	name = "pypi"
	url = "file://${WORKDIR}/dists"
	type = "find_links"
	verify_ssl = false
	EOF
}

# The venv is created at /usr/lib/cmake-language-server inside the image and
# is not moved. Text files record the image path; rewrite those onto the
# merged path. Symlinks stay pointed at the system interpreter.
pdm_rewrite_venv_paths() {
	local venv=$1 dest=$2
	"${BROOT}/usr/bin/python3.13" -c '
import pathlib, sys
root, old, new = sys.argv[1:]
old_b, new_b = old.encode(), new.encode()
for path in pathlib.Path(root).rglob("*"):
    if not path.is_file() or path.is_symlink():
        continue
    data = path.read_bytes()
    if b"\0" in data or old_b not in data:
        continue
    path.write_bytes(data.replace(old_b, new_b))
' "${venv}" "${venv}" "${dest}" || die
}

src_unpack() {
	default
	# GitHub archive root is ${PN}-<raw-tag>. Move it onto ${P} when the tag
	# spelling differs from PV (a v-prefixed tag).
	if [[ ! -d ${P} ]]; then
		local d
		for d in "${WORKDIR}/${PN}-"*; do
			[[ -d ${d} ]] || continue
			mv "${d}" "${WORKDIR}/${P}" || die
			break
		done
	fi
}

src_prepare() {
	default
	# pytest imports the source tree. pdm-backend writes this same line.
	printf '__version__ = "%s"\n' "${PV}" > cmake_language_server/version.py || die
	pdm_point_pypi_at_dists
}

src_test() {
	pdm_copy_modules
	local venv="${T}/venv" saved_path="${PATH}"
	"${EPREFIX}/usr/bin/python3.13" -m venv "${venv}" || die
	export VIRTUAL_ENV="${venv}"
	export PATH="${venv}/bin:${PATH}"
	export PDM_CHECK_UPDATE=false
	# A bare /usr/bin/python3.13 makes pdm create ${S}/.venv and sync into it.
	# Point at the interpreter inside the virtualenv we just created.
	pdm_run use -f "${venv}/bin/python" || die
	PDM_BUILD_SCM_VERSION="${PV}" pdm_run sync -G dev || die
	"${venv}/bin/python" -m pytest tests \
		--deselect tests/test_api.py::test_parse_variables \
		--deselect tests/test_api.py::test_parse_modules \
		--deselect 'tests/test_server.py::test_completions_triggercharacter[find_package(-Boost]' \
		|| die
	export PATH="${saved_path}"
	unset VIRTUAL_ENV
}

src_install() {
	pdm_copy_modules
	local dest=/usr/lib/${PN}
	local venv="${ED}${dest}"
	"${EPREFIX}/usr/bin/python3.13" -m venv "${venv}" || die
	export VIRTUAL_ENV="${venv}"
	export PDM_CHECK_UPDATE=false
	# A bare /usr/bin/python3.13 makes pdm create ${S}/.venv and sync into it.
	# That tree is not merged. Install a non-editable copy into this virtualenv
	# so the console script survives after the work directory is removed.
	pdm_run use -f "${venv}/bin/python" || die
	PDM_BUILD_SCM_VERSION="${PV}" pdm_run sync --prod --no-editable || die
	if use format; then
		"${VIRTUAL_ENV}/bin/pip" install \
			--disable-pip-version-check \
			--no-index \
			--find-links="${WORKDIR}/dists" \
			'cmakelang==0.6.13' 'six==1.16.0' || die
	fi
	pdm_rewrite_venv_paths "${venv}" "${EPREFIX}${dest}"
	dosym "../lib/${PN}/bin/${PN}" "/usr/bin/${PN}"
	if use format; then
		dosym "../lib/${PN}/bin/cmake-format" /usr/bin/cmake-format
	fi
}
