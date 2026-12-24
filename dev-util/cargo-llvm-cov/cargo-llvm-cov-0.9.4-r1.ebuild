# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

RUST_MIN_VER="1.87.0"

CRATES=""

inherit cargo prefix

DESCRIPTION="Cargo subcommand for LLVM source-based code coverage"
HOMEPAGE="https://github.com/taiki-e/cargo-llvm-cov"
# Upstream commit: 72dbaf99c6db8ca85e6f85bf01796a679a3f6d23
SRC_URI="https://github.com/taiki-e/cargo-llvm-cov/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
SRC_URI+=" https://github.com/0x6d6e647a/mndz-overlay-assets/releases/download/cargo-llvm-cov-${PV}/cargo-llvm-cov-${PV}-crates.tar.xz"

LICENSE="|| ( Apache-2.0 MIT )"
# Dependent crate licenses
LICENSE+=" Apache-2.0 MIT Unicode-3.0"
SLOT="0"
KEYWORDS="~amd64 ~arm ~arm64 ~loong ~mips ~ppc ~ppc64 ~riscv ~s390 ~sparc ~x86"
IUSE="test"
RESTRICT="!test? ( test )"

RDEPEND="llvm-core/llvm"
BDEPEND="test? ( dev-vcs/git )"

# The built binary is not a compiler input. The wrapper is a shell script.
QA_FLAGS_IGNORED="usr/libexec/cargo-llvm-cov/cargo-llvm-cov"

src_prepare() {
	default

	# src_install installs this copy and src_test sources it.
	cp "${FILESDIR}/cargo-llvm-cov" "${T}/cargo-llvm-cov" || die
	hprefixify "${T}/cargo-llvm-cov"
}

src_test() {
	git init || die
	git add -A || die
	git -c user.name="Portage" -c user.email="portage@localhost" \
		commit -m "Track test fixtures" || die
	. "${T}/cargo-llvm-cov" || die
	cargo_llvm_cov_lookup || die
	# dep_coverage needs dependencies in Cargo's registry directory. The
	# default report filter ignores vendored crates.
	local CARGO_SKIP_TESTS=( trybuild ui_test dep_coverage )
	cargo_src_test
}

src_install() {
	# /usr/libexec/cargo-llvm-cov/cargo-llvm-cov
	exeinto /usr/libexec/cargo-llvm-cov
	newexe "$(cargo_target_dir)/cargo-llvm-cov" cargo-llvm-cov
	# /usr/bin/cargo-llvm-cov
	dobin "${T}/cargo-llvm-cov"
}
