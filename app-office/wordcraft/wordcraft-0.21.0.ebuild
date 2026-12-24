# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

RUST_MIN_VER="1.95.0"

CRATES=""

CRAFT_LANGS="ar bg bn bs cs da de el es et fa fr he hi hr hu id it ja ka ko lv nb nl pl pt-BR ro ru sk sl sr sr-Latn sv tr uk vi zh-CN zh-HK zh-TW"

inherit cargo mndz-cargo desktop xdg

DESCRIPTION="Open-source native word processor"
HOMEPAGE="https://getartcraft.com/apps/wordcraft https://github.com/storytold/wordcraft"
# Upstream commit: 261c6192c03d90fe6de6ca2ccd4beae37f865159
SRC_URI="https://github.com/storytold/wordcraft/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
SRC_URI+=" https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/wordcraft-${PV}/wordcraft-${PV}-crates.tar.xz"

LICENSE="|| ( MIT Apache-2.0 )"
# Dependent crate licenses
LICENSE+="
	Apache-2.0 Apache-2.0-with-LLVM-exceptions BSD-2 BSD Boost-1.0
	CC0-1.0 CDLA-Permissive-2.0 IJG ISC MIT Old-MIT MPL-2.0 Unicode-3.0
	ZLIB
"
# assets/fonts are OFL-1.1. The rest is embedded proofing data: SCOWL word lists
# with Ispell affix files, the public-domain Moby Hyphenator II list, CC0-1.0
# patterns trained from it, and BSD or MIT hyphenation patterns.
LICENSE+="OFL-1.1 SCOWL Ispell BSD MIT public-domain CC0-1.0"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm ~arm64 ~loong ~ppc64 ~riscv ~s390 ~sparc ~x86"
IUSE="+gui +cli +portal +X +wayland test"
REQUIRED_USE="|| ( gui cli ) gui? ( || ( X wayland ) )"
RESTRICT="!test? ( test )"

# gui still needs xdg-open.
RDEPEND="
	gui? (
		sys-apps/dbus
		x11-misc/xdg-utils
		media-libs/libglvnd
		media-libs/vulkan-loader
		x11-libs/libxkbcommon
		portal? ( sys-apps/xdg-desktop-portal )
		!portal? ( gnome-extra/zenity )
	)
	X? (
		x11-libs/libX11
		x11-libs/libXcursor
		x11-libs/libXi
		x11-libs/libXrandr
		x11-libs/libxkbcommon[X]
	)
	wayland? (
		dev-libs/wayland
	)
"
BDEPEND="media-fonts/craft-fonts:="

src_prepare() {
	default
	mndz-cargo_git_sources
	mndz-cargo_language_data
}

src_compile() {
	export CRAFT_FONTS_DIR="${BROOT}/usr/share/craft-fonts"
	export CRAFT_FONTS_REQUIRED=1
	local -a pkgs=()
	use gui && pkgs+=( -p wordcraft )
	use cli && pkgs+=( -p wordcraft-cli )
	cargo_src_compile "${pkgs[@]}"
}

src_test() {
	# cargo_src_test would forward a package selection and drop the library crates.
	cargo_src_test --workspace --exclude wordcraft-web --exclude xtask
}

src_install() {
	# cargo install rejects -p. src_compile already built the selected bins.
	use gui && dobin "$(cargo_target_dir)/wordcraft"
	use cli && dobin "$(cargo_target_dir)/wordcraft-cli"

	use gui && QA_FLAGS_IGNORED+=" usr/bin/wordcraft"
	use cli && QA_FLAGS_IGNORED+=" usr/bin/wordcraft-cli"

	if use gui; then
		domenu packaging/linux/ai.storyteller.wordcraft.desktop
		insinto /usr/share/mime/packages
		newins packaging/linux/ai.storyteller.wordcraft.mime.xml \
			ai.storyteller.wordcraft.xml

		local rel_date
		if [[ -n ${SOURCE_DATE_EPOCH} ]]; then
			rel_date=$(date -u -d "@${SOURCE_DATE_EPOCH}" +%Y-%m-%d) || die
		else
			rel_date=$(date -u +%Y-%m-%d) || die
		fi
		sed -e "s/@VERSION@/${PV}/g" -e "s/@DATE@/${rel_date}/g" \
			packaging/linux/ai.storyteller.wordcraft.metainfo.xml.in \
			> "${T}"/ai.storyteller.wordcraft.metainfo.xml || die
		insinto /usr/share/metainfo
		doins "${T}"/ai.storyteller.wordcraft.metainfo.xml

		local sz
		for sz in 16 24 32 48 64 128 256 512; do
			doicon -s "${sz}" \
				"assets/app-icon/hicolor/${sz}x${sz}/apps/ai.storyteller.wordcraft.png"
		done
		if [[ -f assets/app-icon/hicolor/scalable/apps/ai.storyteller.wordcraft.svg ]]; then
			doicon -s scalable \
				assets/app-icon/hicolor/scalable/apps/ai.storyteller.wordcraft.svg
		fi
	fi
}
