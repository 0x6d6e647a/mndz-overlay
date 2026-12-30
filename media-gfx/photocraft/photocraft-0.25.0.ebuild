# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

RUST_MIN_VER="1.95.0"

CRATES=""

CRAFT_LANGS="ar az bn bs cs da de el es fi fr gu he hi hu id it ja ka kn ko ml nb nl or pl pt-BR ro ru sk sr-Latn sv ta th tr uk ur vi zh-CN zh-HK zh-TW"

inherit cargo mndz-cargo desktop xdg

DESCRIPTION="Open-source native image editor"
HOMEPAGE="https://getartcraft.com/apps/photocraft https://github.com/storytold/photocraft"
# Upstream commit: ce1b4ec6683c161b9686fd20ccd735539a729eaa
SRC_URI="https://github.com/storytold/photocraft/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
SRC_URI+=" https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/photocraft-${PV}/photocraft-${PV}-crates.tar.xz"

LICENSE="|| ( MIT Apache-2.0 )"
# Dependent crate licenses
LICENSE+="
	Apache-2.0 Apache-2.0-with-LLVM-exceptions BSD-2 BSD Boost-1.0
	CC0-1.0 CDLA-Permissive-2.0 IJG ISC MIT Old-MIT MPL-2.0 Unicode-3.0
	ZLIB
"
LICENSE+="OFL-1.1 ISC CC0-1.0 SCOWL"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm ~arm64 ~loong ~ppc64 ~riscv ~x86"
IUSE="+gui +cli +portal +X +wayland test"
REQUIRED_USE="|| ( gui cli ) gui? ( || ( X wayland ) )"
RESTRICT="!test? ( test )"

# apps/photocraft does not depend on the open crate. gui still needs xdg-open.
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

src_prepare() {
	default
	mndz-cargo_git_sources
	mndz-cargo_language_data
}

src_compile() {
	local -a pkgs=()
	use gui && pkgs+=( -p photocraft )
	use cli && pkgs+=( -p photocraft-cli )
	cargo_src_compile "${pkgs[@]}"
}

src_test() {
	# cargo_src_test would forward a package selection and drop the library crates.
	cargo_src_test --workspace --exclude photocraft-web --exclude xtask
}

src_install() {
	# cargo install rejects -p. src_compile already built the selected bins.
	use gui && dobin "$(cargo_target_dir)/photocraft"
	use cli && dobin "$(cargo_target_dir)/photocraft-cli"

	use gui && QA_FLAGS_IGNORED+=" usr/bin/photocraft"
	use cli && QA_FLAGS_IGNORED+=" usr/bin/photocraft-cli"

	if use gui; then
		domenu packaging/linux/ai.storyteller.photocraft.desktop
		insinto /usr/share/mime/packages
		newins packaging/linux/ai.storyteller.photocraft.mime.xml \
			ai.storyteller.photocraft.xml

		local rel_date
		if [[ -n ${SOURCE_DATE_EPOCH} ]]; then
			rel_date=$(date -u -d "@${SOURCE_DATE_EPOCH}" +%Y-%m-%d) || die
		else
			rel_date=$(date -u +%Y-%m-%d) || die
		fi
		sed -e "s/@VERSION@/${PV}/g" -e "s/@DATE@/${rel_date}/g" \
			packaging/linux/ai.storyteller.photocraft.metainfo.xml.in \
			> "${T}"/ai.storyteller.photocraft.metainfo.xml || die
		insinto /usr/share/metainfo
		doins "${T}"/ai.storyteller.photocraft.metainfo.xml

		local sz
		for sz in 16 24 32 48 64 128 256 512; do
			doicon -s "${sz}" \
				"assets/app-icon/hicolor/${sz}x${sz}/apps/ai.storyteller.photocraft.png"
		done
		doicon -s scalable \
			assets/app-icon/hicolor/scalable/apps/ai.storyteller.photocraft.svg
	fi
}
