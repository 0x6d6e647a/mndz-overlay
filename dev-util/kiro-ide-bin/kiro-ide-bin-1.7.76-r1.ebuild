# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit desktop mndz-prefix-loader prefix xdg

DESCRIPTION="Kiro IDE desktop editor (prebuilt binary)"
HOMEPAGE="https://kiro.dev/"
SRC_URI="
	amd64? (
		https://prod.download.desktop.kiro.dev/releases/stable/linux-x64/signed/${PV}/tar/kiro-ide-${PV}-stable-linux-x64.tar.gz
	)
	arm64? (
		https://prod.download.desktop.kiro.dev/releases/stable/linux-arm64/signed/${PV}/tar/kiro-ide-${PV}-stable-linux-arm64.tar.gz
	)
"

S="${WORKDIR}/Kiro"

LICENSE="all-rights-reserved"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
IUSE="apparmor +command-sandbox libnotify microsoft-auth pulseaudio suid wayland"
RESTRICT="bindist mirror strip"

# * covers the installed tree, including nested ELF files.
QA_PREBUILT="opt/kiro/*"

# apparmor: the profile uses abi/4.0, which apparmor-profiles has from 4.1.1.
# It cannot be installed in a prefix, where the host loads the profile.
RDEPEND="
	>=sys-libs/glibc-2.34
	app-accessibility/at-spi2-core
	app-crypt/libsecret
	dev-libs/expat
	dev-libs/glib:2
	dev-libs/nspr
	dev-libs/nss
	media-libs/alsa-lib
	media-libs/libglvnd
	media-libs/mesa
	net-print/cups
	sys-apps/dbus
	virtual/libudev
	x11-libs/cairo
	x11-libs/gtk+:3[X,wayland?]
	x11-libs/libX11
	x11-libs/libxcb
	x11-libs/libXcomposite
	x11-libs/libXdamage
	x11-libs/libXext
	x11-libs/libXfixes
	x11-libs/libxkbcommon
	x11-libs/libxkbfile
	x11-libs/libXrandr
	x11-libs/pango
	x11-misc/xdg-utils
	apparmor? (
		!prefix? (
			>=sec-policy/apparmor-profiles-4.1.1
			sys-apps/apparmor
		)
	)
	command-sandbox? (
		net-misc/socat
		sys-apps/bubblewrap
	)
	libnotify? ( x11-libs/libnotify )
	microsoft-auth? (
		dev-libs/openssl
		net-libs/libsoup:3.0
		net-libs/webkit-gtk:4.1
		net-misc/curl
		sys-apps/util-linux
	)
	pulseaudio? ( media-libs/libpulse )
"

src_prepare() {
	default

	# Drop Windows PE addons. The set is whatever file reports, including
	# PowerShell assemblies and the win32 debug tokens.
	local f desc
	while IFS= read -r -d '' f; do
		desc=$(file -b -- "${f}") || die "file ${f}"
		case ${desc} in
			PE32*)
				rm -f -- "${f}" || die "rm ${f}"
				;;
		esac
	done < <(find . -type f -print0)

	if ! use microsoft-auth; then
		rm -rf resources/app/extensions/microsoft-authentication \
			|| die "rm microsoft-authentication"
	fi

	# Kiro reads its update policy from a hardcoded path, once in the main
	# process and once in the CLI; neither file is in product.json's
	# checksums. Stop if upstream moves the path, so the installed policy
	# is never silently ignored. In a prefix, read the policy under EPREFIX.
	local policy='"/etc/kiro/policy.json"' found n
	local want=(
		resources/app/out/mainImpl.js
		resources/app/out/vs/code/node/cliProcessMain.js
	)
	found=$(grep -rlF -- "${policy}" . | sed -e 's|^\./||' | LC_ALL=C sort)
	if [[ ${found} != "$(printf '%s\n' "${want[@]}")" ]]; then
		die "policy path: expected only in ${want[*]}, found in: ${found//$'\n'/ }"
	fi
	for f in "${want[@]}"; do
		n=$(grep -oF -- "${policy}" "${f}" | wc -l) || die "count ${f}"
		[[ ${n} -eq 1 ]] || die "policy path: ${n} copies in ${f}, expected 1"
	done
	if use prefix; then
		sed -i -e "s|\"/etc/kiro/policy\.json\"|\"${EPREFIX}/etc/kiro/policy.json\"|g" \
			"${want[@]}" || die "sed policy path"
		if grep -rlF -- "${policy}" .; then
			die "policy path: unprefixed copies remain in the files above"
		fi
	fi
}

src_install() {
	# doins drops executable bits on the Electron tree.
	dodir /opt/kiro
	cp -a . "${ED}/opt/kiro/" || die "cp Kiro tree"

	# The mode in the tarball does not matter.
	fperms "$(usex suid 4755 0755)" /opt/kiro/chrome-sandbox

	mndz-prefix-loader_set "${ED}/opt/kiro" chrome-sandbox

	# A Kiro that found no handler for kiro:// links wrote one to the home
	# directory. Those from before the move to /opt name this path.
	dosym -r /opt/kiro/kiro /usr/share/kiro/kiro

	# In a prefix, the command is a wrapper that also points the bundled
	# fontconfig at the prefix's fonts directory.
	if use prefix; then
		cp "${FILESDIR}/kiro-prefix" "${T}/kiro" || die
		hprefixify "${T}/kiro"
		dobin "${T}/kiro"
	else
		dosym -r /opt/kiro/bin/kiro /usr/bin/kiro
	fi

	# Not -s 1024: the hicolor theme does not list that size, so desktops
	# do not find an icon there.
	newicon resources/app/resources/linux/code.png kiro.png

	cat > "${T}/kiro.desktop" <<-EOF || die "desktop entry"
		[Desktop Entry]
		Name=Kiro
		Comment=Kiro IDE
		GenericName=Text Editor
		Exec=${EPREFIX}/usr/bin/kiro %F
		Icon=kiro
		Type=Application
		StartupNotify=true
		Categories=Development;IDE;TextEditor;
	EOF

	# Kiro looks for a link handler by this name before it writes its own.
	cat > "${T}/kiro-url-handler.desktop" <<-EOF || die "link handler entry"
		[Desktop Entry]
		Name=Kiro - URL Handler
		Comment=Kiro IDE
		Exec=${EPREFIX}/usr/bin/kiro --open-url %U
		Icon=kiro
		Type=Application
		NoDisplay=true
		StartupNotify=true
		MimeType=x-scheme-handler/kiro;
	EOF
	domenu "${T}"/kiro{,-url-handler}.desktop

	insinto /usr/share/bash-completion/completions
	newins resources/completions/bash/kiro kiro
	insinto /usr/share/zsh/site-functions
	doins resources/completions/zsh/_kiro

	cat > "${T}/policy.json" <<-EOF || die "policy.json"
		{"UpdateMode":"none"}
	EOF
	insinto /etc/kiro
	doins "${T}/policy.json"

	if use apparmor; then
		sed -e "s|@EPREFIX@|${EPREFIX}|" "${FILESDIR}/kiro.apparmor" \
			> "${T}/kiro.apparmor" || die
		insinto /etc/apparmor.d
		newins "${T}/kiro.apparmor" kiro
	fi
}

pkg_postinst() {
	xdg_pkg_postinst

	elog "UpdateMode is none"
	elog "The command sandbox stays off until the user enables it and is Unavailable without bubblewrap"
}
