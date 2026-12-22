# Copyright 2020-2025 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit mndz-prefix-loader shell-completion

DENO_PN="${PN//-bin/}"

DESCRIPTION="A modern runtime for JavaScript and TypeScript"
HOMEPAGE="https://deno.com"

LICENSE="MIT"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
IUSE="bash-completion fish-completion zsh-completion"

DEPEND="
    bash-completion? ( >=app-shells/bash-completion-2.0 )
    fish-completion? ( app-shells/fish )
    zsh-completion? ( app-shells/zsh )
"

BASE_URI="https://github.com/denoland/${DENO_PN}/releases/download/v${PV}"
SRC_URI="
    amd64? (
        ${BASE_URI}/${DENO_PN}-x86_64-unknown-linux-gnu.zip
            -> ${PN}-${PV}-amd64.zip
    )
    arm64? (
        ${BASE_URI}/${DENO_PN}-aarch64-unknown-linux-gnu.zip
            -> ${PN}-${PV}-arm64.zip
    )
"

BDEPEND="app-arch/unzip"

QA_PREBUILT="*"

S="${WORKDIR}"

src_prepare() {
    default

    # src_compile runs deno, so a prefix needs its loader first.
    mndz-prefix-loader_set "${S}"
}

src_compile() {
    if use bash-completion; then
        ./deno completions bash > deno.bash ||
            die 'Unable to generate bash completions'
    fi

    if use fish-completion; then
        ./deno completions fish > deno.fish ||
            die 'Unable to generate fish completions'
    fi

    if use zsh-completion; then
        ./deno completions zsh > deno.zsh ||
            die 'Unable to generate zsh completions'
    fi
}

src_install() {
    exeinto /usr/bin

    doexe deno

    # deno run and deno serve otherwise look for new releases.
    newenvd - 50deno-bin <<<'DENO_NO_UPDATE_CHECK=1'

    # In a prefix the owner can write /usr/bin, and deno upgrade would put a
    # build that uses the host's loader there. It stops when the binary is
    # read-only.
    if use prefix; then
        fperms 0555 /usr/bin/deno
    fi

    use bash-completion &&
        newbashcomp deno.bash "${DENO_PN}"

    use fish-completion &&
        newfishcomp deno.fish deno.fish

    use zsh-completion &&
        newzshcomp deno.zsh "_${DENO_PN}"
}

pkg_postinst() {
    if use prefix; then
        elog "deno compile builds on a downloaded denort that uses the host's loader,"
        elog "so its output does not start in this prefix. Point DENORT_BIN at a"
        elog "denort patched with patchelf --set-interpreter to build for the prefix."
        elog
        elog "${EPREFIX}/usr/bin/deno is mode 0555, so deno upgrade stops before it"
        elog "replaces the binary. deno upgrade pr and deno upgrade --branch skip that"
        elog "check and install a build that uses the host's loader; re-emerge"
        elog "${CATEGORY}/${PN} to repair."
    fi
}
