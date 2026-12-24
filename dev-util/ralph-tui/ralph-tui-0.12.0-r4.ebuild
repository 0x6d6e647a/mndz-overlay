# Copyright 2020-2025 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit shell-completion

DESCRIPTION="AI Agent Loop Orchestrator TUI"
HOMEPAGE="https://github.com/subsy/ralph-tui"
ASSETS_REV="-r4"
# Upstream commit: 8191b80182c01e1b4ffc0e294f801e49238ef8a6
SRC_URI="
	https://github.com/subsy/ralph-tui/archive/refs/tags/v${PV}.tar.gz
		-> ${P}.tar.gz
	https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/ralph-tui-${PV}${ASSETS_REV}/ralph-tui-${PV}${ASSETS_REV}-deps.tar.xz
"

# The program is MIT. The other licenses cover the bundled modules and
# libopentui.so.
LICENSE="MIT BSD ISC Unicode-3.0 ZLIB"
# No license is known for the sound clips.
LICENSE+=" ralph-sounds? ( all-rights-reserved )"
SLOT="0"
KEYWORDS="~amd64 ~arm64"

IUSE="ralph-sounds test"
RESTRICT="!test? ( test )"
RESTRICT+=" ralph-sounds? ( bindist )"

BDEPEND=">=dev-lang/bun-bin-1.3.6:0"
RDEPEND="${BDEPEND}"

QA_PREBUILT="usr/lib/ralph-tui/node_modules/@opentui/core-linux-*/libopentui.so"

src_unpack() {
	default_src_unpack
	cd "${T}" || die
	unpack ${P}${ASSETS_REV}-deps.tar.xz
}

src_compile() {
	bun install --frozen-lockfile --cache-dir "${T}/bun-cache" || die
	bun run build || die
}

src_install() {
	local dest=/usr/lib/ralph-tui native mod
	case ${ARCH} in
		amd64) native=core-linux-x64 ;;
		arm64) native=core-linux-arm64 ;;
		*) die "no OpenTUI library for ${ARCH}" ;;
	esac
	[[ -f node_modules/@opentui/${native}/libopentui.so ]] ||
		die "OpenTUI library missing: @opentui/${native}"

	# cli.js looks for assets/ and skills/ beside itself, for package.json one
	# level up, and for these modules in node_modules/.
	insinto "${dest}"
	doins package.json
	use ralph-sounds || rm -r dist/assets/sounds || die
	insinto "${dest}/dist"
	doins -r dist/cli.js dist/assets dist/skills
	for mod in react react-reconciler scheduler web-tree-sitter \
		@opentui/{core,react,${native}}; do
		[[ -d node_modules/${mod} ]] || die "module missing: ${mod}"
		insinto "$(dirname "${dest}/node_modules/${mod}")"
		doins -r "node_modules/${mod}"
	done
	dostrip -x "${dest}/node_modules/@opentui/${native}/libopentui.so"

	newbin - ralph-tui <<-EOF
	#!${EPREFIX}/bin/sh
	exec "${EPREFIX}/usr/bin/bun" "${EPREFIX}${dest}/dist/cli.js" "\$@"
	EOF

	einstalldocs
}

src_test() {
	bun test || die
}
