# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

VERIFY_SIG_METHOD=openpgp
VERIFY_SIG_OPENPGP_KEY_PATH=/usr/share/openpgp-keys/anthropic-claude-code.asc
inherit mndz-prefix-loader unpacker verify-sig

DESCRIPTION="Claude Code - an agentic coding tool by Anthropic"
HOMEPAGE="https://claude.com/product/claude-code"

CLAUDE_URI="https://downloads.claude.ai/claude-code-releases/${PV}"
SRC_URI="
	amd64? (
		elibc_glibc? ( ${CLAUDE_URI}/linux-x64/claude.zst -> claude-code-${PV}-linux-x64.zst )
		elibc_musl? ( ${CLAUDE_URI}/linux-x64-musl/claude.zst -> claude-code-${PV}-linux-x64-musl.zst )
	)
	arm64? (
		elibc_glibc? ( ${CLAUDE_URI}/linux-arm64/claude.zst -> claude-code-${PV}-linux-arm64.zst )
		elibc_musl? ( ${CLAUDE_URI}/linux-arm64-musl/claude.zst -> claude-code-${PV}-linux-arm64-musl.zst )
	)
	verify-sig? (
		${CLAUDE_URI}/manifest.zst.json -> claude-code-${PV}-manifest.zst.json
		${CLAUDE_URI}/manifest.zst.json.sig -> claude-code-${PV}-manifest.zst.json.sig
	)
"
S="${WORKDIR}"

LICENSE="all-rights-reserved"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
IUSE="
	alsa +command-sandbox cpu_flags_x86_popcnt cpu_flags_x86_sse3
	cpu_flags_x86_ssse3 cpu_flags_x86_sse4_1 cpu_flags_x86_sse4_2
	system-certs +system-ripgrep tmux
"
# The binaries use SSE4.2 and POPCNT; none uses AVX.
REQUIRED_USE="
	amd64? (
		cpu_flags_x86_popcnt cpu_flags_x86_sse3 cpu_flags_x86_ssse3
		cpu_flags_x86_sse4_1 cpu_flags_x86_sse4_2
	)
"
RESTRICT="bindist mirror strip"

# Both packages install a claude command and read the same managed settings.
RDEPEND="
	!dev-util/claude-code
	alsa? ( media-libs/alsa-lib )
	command-sandbox? (
		net-misc/socat
		sys-apps/bubblewrap
	)
	system-certs? ( app-misc/ca-certificates )
	system-ripgrep? ( sys-apps/ripgrep[pcre] )
	tmux? ( app-misc/tmux )
"
BDEPEND="
	$(unpacker_src_uri_depends)
	verify-sig? (
		app-misc/jq
		sec-keys/openpgp-keys-anthropic-claude-code
	)
"

QA_PREBUILT="usr/bin/claude usr/libexec/claude-code-bin/claude"

# The CDN platform for this ARCH and libc.
claude_platform() {
	local platform
	case ${ARCH} in
		amd64) platform=linux-x64 ;;
		arm64) platform=linux-arm64 ;;
		*) die "unsupported ARCH: ${ARCH}" ;;
	esac
	use elibc_musl && platform+=-musl
	echo "${platform}"
}

# NAME=VALUE pairs the native drop-in and the prefix wrapper set.
claude_env() {
	echo DISABLE_UPDATES=1
	echo DISABLE_INSTALLATION_CHECKS=1
	use system-ripgrep && echo USE_BUILTIN_RIPGREP=0
	use system-certs && echo CLAUDE_CODE_CERT_STORE=system
}

src_unpack() {
	local platform zst
	platform=$(claude_platform) || die
	zst=claude-code-${PV}-${platform}.zst

	if use verify-sig; then
		local manifest=${DISTDIR}/claude-code-${PV}-manifest.zst.json version checksum
		verify-sig_verify_detached "${manifest}" "${manifest}.sig"
		version=$(jq -r .version "${manifest}") || die
		[[ ${version} == "${PV}" ]] || die "the signed manifest is for ${version}, not ${PV}"
		checksum=$(jq -r --arg p "${platform}" '.platforms[$p].checksum // empty' "${manifest}") || die
		pushd "${DISTDIR}" >/dev/null || die
		verify-sig_verify_unsigned_checksums - sha256 "${zst}" <<<"${checksum}  ${zst}"
		popd >/dev/null || die
	fi

	unpacker "${DISTDIR}/${zst}"
}

src_install() {
	local bin pair
	bin=claude-code-${PV}-$(claude_platform) || die

	if use prefix; then
		exeinto /usr/libexec/claude-code-bin
		newexe "${bin}" claude
		mndz-prefix-loader_set "${ED}/usr/libexec/claude-code-bin"

		# Settings would need the host's /etc, and env.d reaches only
		# login shells, so the wrapper sets them for every start.
		{
			echo "#!${EPREFIX}/bin/sh"
			while IFS= read -r pair; do
				echo "export ${pair}"
			done < <(claude_env)
			use system-certs &&
				echo "export SSL_CERT_FILE=${EPREFIX}/etc/ssl/certs/ca-certificates.crt"
			echo "exec \"${EPREFIX}/usr/libexec/claude-code-bin/claude\" \"\$@\""
		} > "${T}/claude" || die
		dobin "${T}/claude"
	else
		newbin "${bin}" claude

		local entries
		while IFS= read -r pair; do
			entries+="${entries:+,$'\n'}    \"${pair%%=*}\": \"${pair#*=}\""
		done < <(claude_env)
		insinto /etc/claude-code/managed-settings.d
		newins - 50-claude-code-bin.json <<-EOF
			{
			  "env": {
			${entries}
			  }
			}
		EOF
	fi
}

pkg_postinst() {
	elog "Anthropic's own installer leaves ~/.local/bin/claude, which takes"
	elog "precedence wherever ~/.local/bin comes first on PATH. It and"
	elog "~/.local/share/claude can be removed."
}
