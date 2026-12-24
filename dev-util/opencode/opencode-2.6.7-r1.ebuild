# Copyright 2021-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit shell-completion

DESCRIPTION="The open source coding agent"
HOMEPAGE="https://opencode.ai"
ASSETS_REV="-r1"
# Upstream commit: e78283a2217c8c7501c5b45a4687ab1781f8e8c2
SRC_URI="
	https://github.com/anomalyco/opencode/archive/refs/tags/v${PV}.tar.gz
		-> ${P}.tar.gz
	https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/opencode-${PV}${ASSETS_REV}/opencode-${PV}${ASSETS_REV}-deps.tar.xz
"

LICENSE="MIT"
SLOT="0"
KEYWORDS="~amd64 ~arm64"
IUSE="bash-completion fish-completion test zsh-completion"
# From 2.6.0 the CLI needs a separately built Rune Web bundle for the UI.
if ver_test "${PV}" -lt 2.6.0; then
	IUSE+=" +webui"
fi

# Bun --compile embeds the app in ELF sections that strip destroys; after
# strip the binary reports host Bun (e.g. 1.4.2) instead of OPENCODE_VERSION.
RESTRICT="strip !test? ( test )"

# ~ allows -rN of this PV (Portage '=' does not match 1.4.2-r1).
BDEPEND="~dev-lang/bun-bin-1.4.4"
RDEPEND="sys-apps/ripgrep"

# InstallTree deps: unpack source + overlay node_modules onto ${S}.
# Avoid default_src_unpack so deps are not also expanded under ${WORKDIR}.
src_unpack() {
	unpack ${P}.tar.gz
	cd "${S}" || die
	unpack ${P}${ASSETS_REV}-deps.tar.xz
}

src_compile() {
	export OPENCODE_DISABLE_MODELS_FETCH=1
	export OPENCODE_VERSION="${PV}"
	export OPENCODE_CHANNEL=prod
	export NODE_OPTIONS=--max-old-space-size=4096
	# Deps already installed under ${S} via InstallTree deps tarball.
	# --skip-ripgrep: use rg from RDEPEND; build.ts would download a copy to embed.
	cd packages/cli || die
	if ver_test "${PV}" -lt 2.6.0 && use webui; then
		bun-1.4.4 --bun ./script/build.ts --single --skip-install --skip-ripgrep || die "opencode build failed"
	else
		bun-1.4.4 --bun ./script/build.ts --single --skip-install --skip-ripgrep --skip-web-ui || die "opencode build failed"
	fi
}

src_install() {
	local bin
	bin="$(find packages/cli/dist/cli-* -type f -path '*/bin/opencode' -executable | head -n1)" || die
	[[ -n ${bin} ]] || die "opencode binary not found under packages/cli/dist/cli-*/bin/opencode"

	exeinto /usr/libexec/opencode
	newexe "${bin}" opencode

	# Installed /usr/bin/opencode is a wrapper. Gentoo updates are emerge,
	# not `opencode upgrade --method curl`. Relative exec so src_install
	# completions via ${ED}/usr/bin/opencode find the image ELF.
	# Do not write ${T}/opencode: the binary mkdir()s that path as TMPDIR.
	cat > "${T}/opencode-wrapper" <<-'EOF' || die
	#!/bin/sh
	export OPENCODE_DISABLE_AUTOUPDATE=1
	exec "$(dirname -- "$0")/../libexec/opencode/opencode" "$@"
	EOF
	newbin "${T}/opencode-wrapper" opencode

	# Running the binary for shell completions can open ftrace's trace_marker
	# (sandbox ACCESS DENIED open_wr without this).
	addwrite /sys/kernel/debug/tracing

	if use bash-completion; then
		"${ED}/usr/bin/opencode" --completions bash > opencode.bash || die
		newbashcomp opencode.bash opencode
	fi
	if use zsh-completion; then
		"${ED}/usr/bin/opencode" --completions zsh > opencode.zsh || die
		newzshcomp opencode.zsh _opencode
	fi
	if use fish-completion; then
		"${ED}/usr/bin/opencode" --completions fish > opencode.fish || die
		newfishcomp opencode.fish opencode.fish
	fi
}

src_test() {
	# Upstream package suite; InstallTree deps already unpacked under ${S}.
	# Known ACP subprocess failures are not skipped.
	export OPENCODE_DISABLE_MODELS_FETCH=1
	cd packages/cli || die
	bun-1.4.4 test --timeout 30000 --only-failures || die
}
