# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit mndz-prefix-loader

DESCRIPTION="Kiro CLI coding agent (prebuilt binaries)"
HOMEPAGE="https://kiro.dev/cli"
# Upstream basenames omit the version. GitMv keeps the previous ebuild, so the
# distfile name has to carry ${PV} or one Manifest cannot hash both archives.
SRC_URI="
	amd64? (
		elibc_glibc? (
			https://desktop-release.q.us-east-1.amazonaws.com/${PV}/kirocli-x86_64-linux.tar.gz
				-> kirocli-${PV}-x86_64-linux.tar.gz
		)
		elibc_musl? (
			https://desktop-release.q.us-east-1.amazonaws.com/${PV}/kirocli-x86_64-linux-musl.tar.gz
				-> kirocli-${PV}-x86_64-linux-musl.tar.gz
		)
	)
	arm64? (
		elibc_glibc? (
			https://desktop-release.q.us-east-1.amazonaws.com/${PV}/kirocli-aarch64-linux.tar.gz
				-> kirocli-${PV}-aarch64-linux.tar.gz
		)
		elibc_musl? (
			https://desktop-release.q.us-east-1.amazonaws.com/${PV}/kirocli-aarch64-linux-musl.tar.gz
				-> kirocli-${PV}-aarch64-linux-musl.tar.gz
		)
	)
"

LICENSE="all-rights-reserved"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
RESTRICT="bindist mirror strip"

QA_PREBUILT="usr/bin/kiro-cli usr/lib/kiro-cli/*"

RDEPEND="elibc_glibc? ( >=sys-libs/glibc-2.34 )"

S="${WORKDIR}/kirocli"

src_prepare() {
	default

	# src_install runs kiro-cli, so a prefix needs its loader first.
	mndz-prefix-loader_set "${S}/bin"
}

src_install() {
	exeinto /usr/bin
	doexe bin/kiro-cli

	# kiro-cli runs its V3 engine from a runtime embedded in the binary. With
	# the runtime installed under /usr/lib/kiro-cli it uses that one instead
	# of extracting a copy into each user's home. The exit status does not
	# report a failed extraction; the .complete marker does.
	if use elibc_glibc; then
		mkdir -p "${T}/home" || die
		HOME="${T}/home" TMPDIR="${T}" KIRO_NO_AUTO_UPDATE=1 \
			"${S}/bin/kiro-cli" _ extract-runtime --dir "${ED}/usr/lib/kiro-cli" \
			|| die "kiro-cli _ extract-runtime"
		[[ -f $(echo "${ED}"/usr/lib/kiro-cli/"${PV}"-*/.complete) ]] \
			|| die "kiro-cli _ extract-runtime wrote no complete runtime"
		rm -f "${ED}"/usr/lib/kiro-cli/*.lock || die
		mndz-prefix-loader_set "${ED}/usr/lib/kiro-cli"
	fi

	# An update would replace kiro-cli with a build that uses the host's
	# loader. Any value turns auto-update off.
	if use prefix; then
		newenvd - 50kiro-cli <<<'KIRO_NO_AUTO_UPDATE=1'
	fi
}

# In a prefix the owner can write /usr/lib/kiro-cli, and kiro-cli would
# re-extract or prune its runtime there, losing the patched loader. The tree
# is locked once merged. Portage cannot merge into a directory it cannot
# write, so it is unlocked before a merge replaces it and before an unmerge.
_kiro_cli_runtime_unlock() {
	[[ -d ${EROOT}/usr/lib/kiro-cli ]] || return 0
	find "${EROOT}/usr/lib/kiro-cli" -type d -exec chmod u+w {} + || die
}

pkg_preinst() {
	if use prefix && use elibc_glibc; then
		_kiro_cli_runtime_unlock
	fi
}

pkg_prerm() {
	if use prefix && use elibc_glibc; then
		_kiro_cli_runtime_unlock
	fi
}

pkg_postinst() {
	if use prefix && use elibc_glibc; then
		find "${EROOT}/usr/lib/kiro-cli" -type d -exec chmod 0555 {} + || die
	fi

	elog "kiro-cli settings app.disableAutoupdates true"
	elog "An older ~/.local/share/kiro-cli/runtime (and node, kas) can be deleted."
	if use prefix; then
		elog "Start kiro-cli from a prefix login shell (startprefix). Otherwise the"
		elog "host's ldd makes it fall back from V3 to V2, and KIRO_NO_AUTO_UPDATE"
		elog "is unset."
		elog "kiro-cli update and kiro-cli _ extract-runtime install files that use"
		elog "the host's loader; re-emerge ${CATEGORY}/${PN} to repair."
	fi
	if use elibc_musl; then
		elog "kiro-cli's bundled runtimes are glibc-only: interactive chat and V3 do"
		elog "not work. Use kiro-cli chat --no-interactive or"
		elog "kiro-cli acp --agent-engine v2 (set acp.agentEngine v2 for ACP clients)."
	fi
}
