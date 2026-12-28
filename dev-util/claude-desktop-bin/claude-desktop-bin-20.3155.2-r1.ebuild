# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit desktop mndz-prefix-loader prefix unpacker xdg

DESCRIPTION="Claude Desktop app (prebuilt binary)"
HOMEPAGE="https://claude.com/download"

APT_POOL="https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop"
SRC_URI="
	amd64? ( ${APT_POOL}/claude-desktop_${PV}_amd64.deb )
	arm64? ( ${APT_POOL}/claude-desktop_${PV}_arm64.deb )
"

S="${WORKDIR}"

LICENSE="all-rights-reserved"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
IUSE="apparmor +command-sandbox cowork gnome libnotify pulseaudio suid wayland"
RESTRICT="bindist mirror strip"

# * covers the installed tree, including nested ELF files.
QA_PREBUILT="opt/claude-desktop/*"

# apparmor: the profile uses abi/4.0, which apparmor-profiles has from 4.1.1.
# It cannot be installed in a prefix, where the host loads the profile.
# cowork: the app's VM runs with qemu's sandbox and user networking.
RDEPEND="
	>=sys-libs/glibc-2.34
	app-accessibility/at-spi2-core:2
	app-crypt/libsecret
	dev-libs/expat
	dev-libs/glib:2
	dev-libs/nspr
	dev-libs/nss
	media-libs/alsa-lib
	media-libs/libglvnd
	media-libs/mesa
	media-video/pipewire
	net-print/cups
	sys-apps/dbus
	sys-apps/xdg-desktop-portal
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
	cowork? (
		amd64? ( app-emulation/qemu[qemu_softmmu_targets_x86_64,seccomp,slirp] )
		arm64? ( app-emulation/qemu[qemu_softmmu_targets_aarch64,seccomp,slirp] )
		app-emulation/virtiofsd
	)
	gnome? ( dev-libs/gjs )
	libnotify? ( x11-libs/libnotify )
	pulseaudio? ( media-libs/libpulse )
"

# Set the caller's qemu, firmware and virtiofsd to the paths where the app
# looks for the parts of a Cowork VM.
claude-desktop_cowork_paths() {
	virtiofsd=/usr/libexec/virtiofsd
	if use amd64; then
		qemu=/usr/bin/qemu-system-x86_64
		firmware=/usr/share/OVMF/OVMF_CODE_4M.fd
	else
		qemu=/usr/bin/qemu-system-aarch64
		firmware=/usr/share/AAVMF/AAVMF_CODE.fd
	fi
}

# Replace a path that is built into the app with an environment variable that
# the prefix wrapper sets. The archive's index has the offset of every file,
# so the new text is padded to the length of the old one.
claude-desktop_path_from_env() {
	local old="\"${1}\"" new="process.env.${2}" count size
	local asar=usr/lib/claude-desktop/resources/app.asar
	count=$(LC_ALL=C grep -aoF -- "${old}" "${asar}" | wc -l) || die "count ${old}"
	[[ ${count} -eq 1 ]] || die "Cowork path: ${count} copies of ${old} in app.asar, expected 1"
	printf -v new "%-${#old}s" "${new}"
	[[ ${#new} -eq ${#old} ]] || die "Cowork path: ${new} is longer than ${old}"
	size=$(stat -c %s "${asar}") || die
	LC_ALL=C sed -i -e "s|${old//./\\.}|${new}|" "${asar}" || die "sed ${old}"
	[[ $(stat -c %s "${asar}") -eq ${size} ]] || die "Cowork path: app.asar changed size at ${old}"
	LC_ALL=C grep -qaF -- "${new}" "${asar}" || die "Cowork path: ${old} was not replaced"
}

src_prepare() {
	default

	# The app uses this copy on Ubuntu 22 only.
	rm usr/lib/claude-desktop/resources/virtiofsd* || die "rm virtiofsd"

	if use prefix && use cowork; then
		local qemu firmware virtiofsd
		claude-desktop_cowork_paths
		claude-desktop_path_from_env "${qemu}" COWORK_QEMU
		claude-desktop_path_from_env "${firmware}" COWORK_FIRMWARE
		claude-desktop_path_from_env "${virtiofsd}" COWORK_VFSD
	fi
}

src_install() {
	local res=usr/lib/claude-desktop/resources
	local qemu firmware virtiofsd
	claude-desktop_cowork_paths

	# doins drops executable bits on the Electron tree.
	dodir /opt
	cp -a usr/lib/claude-desktop "${ED}/opt/claude-desktop" || die "cp app tree"
	fperms "$(usex suid 4755 0755)" /opt/claude-desktop/chrome-sandbox

	mndz-prefix-loader_set "${ED}/opt/claude-desktop" chrome-sandbox

	local entry=com.anthropic.Claude.desktop
	cp usr/share/applications/${entry} "${T}/${entry}" || die
	if use prefix; then
		cp "${FILESDIR}/claude-desktop-prefix" "${T}/claude-desktop" || die
		sed -i -e "s|@QEMU@|${qemu}|" -e "s|@FIRMWARE@|${firmware}|" \
			-e "s|@VIRTIOFSD@|${virtiofsd}|" "${T}/claude-desktop" || die
		if ! use cowork; then
			sed -i -e '/cowork/Id' "${T}/claude-desktop" || die
		fi
		hprefixify "${T}/claude-desktop"
		dobin "${T}/claude-desktop"

		# The host's browser starts the app to return a sign-in link, and its
		# PATH does not have the prefix.
		sed -i -e "s|^Exec=claude-desktop |Exec=${EPREFIX}/usr/bin/claude-desktop |" \
			"${T}/${entry}" || die
		if grep '^Exec=' "${T}/${entry}" | grep -vF "Exec=${EPREFIX}/usr/bin/claude-desktop "; then
			die "desktop entry: the Exec lines above do not start the prefix's command"
		fi
	else
		dosym -r /opt/claude-desktop/claude-desktop /usr/bin/claude-desktop

		# Without this, the app announces versions from Anthropic's apt
		# repository. It reads the file from the host's /etc only.
		insinto /etc/claude-desktop
		newins - managed-settings.json <<-EOF
			{"disableAutoUpdates": true}
		EOF
	fi

	domenu "${T}/${entry}"
	insinto /usr/share/icons
	doins -r usr/share/icons/hicolor
	insinto /usr/share/mime/packages
	doins "${res}"/linux-mime/*.xml

	if use gnome; then
		insinto /usr/share/gnome-shell/search-providers
		doins "${res}"/gnome-search-provider/com.anthropic.Claude.search-provider.ini

		local service=com.anthropic.Claude.SearchProvider.service
		sed -e "s|^Exec=/usr/bin/gjs -m /usr/lib/claude-desktop/|Exec=${EPREFIX}/usr/bin/gjs -m ${EPREFIX}/opt/claude-desktop/|" \
			"${res}/gnome-search-provider/${service}" > "${T}/${service}" || die
		grep -qxF "Exec=${EPREFIX}/usr/bin/gjs -m ${EPREFIX}/opt/claude-desktop/resources/gnome-search-provider/searchProvider.js" \
			"${T}/${service}" || die "search provider: unexpected command in ${service}"
		insinto /usr/share/dbus-1/services
		doins "${T}/${service}"
	fi

	if use cowork; then
		# The app opens these as raw images. The ones that qemu installs are
		# raw; the 4 MB and arm64 ones of sys-firmware/edk2-bin are qcow2.
		dosym -r "/usr/share/qemu/$(usex amd64 edk2-x86_64-code.fd edk2-aarch64-code.fd)" "${firmware}"
		dosym -r "/usr/share/qemu/$(usex amd64 edk2-i386-vars.fd edk2-arm-vars.fd)" "${firmware/_CODE/_VARS}"
	fi

	if use apparmor; then
		sed -e "s|@EPREFIX@|${EPREFIX}|" "${FILESDIR}/claude-desktop.apparmor" \
			> "${T}/claude-desktop.apparmor" || die
		insinto /etc/apparmor.d
		newins "${T}/claude-desktop.apparmor" claude-desktop
	fi
}

pkg_postinst() {
	xdg_pkg_postinst

	if use cowork; then
		elog "Cowork runs a virtual machine. It needs read and write access to /dev/kvm"
		elog "and /dev/vhost-vsock, which members of the kvm group have."
	fi
}
