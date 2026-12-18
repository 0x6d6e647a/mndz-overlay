# Copyright 2020-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit prefix unpacker xdg

DESCRIPTION="Grok Bot desktop agent (prebuilt binary)"
HOMEPAGE="https://x.ai/bot"

# Single assignment. overlay-manager rewrites this on a GitMv bump.
GROK_BOT_COMMIT="18375552e40bd4e76c99b1e8d21b82c39d0a7ba6"

SRC_URI="
	amd64? ( https://downloads.cursor.com/grokbot/stable/${GROK_BOT_COMMIT}/linux/x64/grok-bot_${PV}_amd64.deb )
	arm64? ( https://downloads.cursor.com/grokbot/stable/${GROK_BOT_COMMIT}/linux/arm64/grok-bot_${PV}_arm64.deb )
"

S="${WORKDIR}"

LICENSE="all-rights-reserved"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
IUSE="+wayland +pulseaudio +libnotify suid apparmor"
RESTRICT="bindist mirror strip"

# A glob avoids the space in "Grok Bot", which Portage would split when it
# turns QA_PREBUILT into regexes. * covers the tree.
QA_PREBUILT="opt/Grok*"

BDEPEND="prefix? ( dev-util/patchelf )"

RDEPEND="
	app-accessibility/at-spi2-core:2
	app-crypt/libsecret
	dev-libs/expat
	dev-libs/glib:2
	dev-libs/nspr
	dev-libs/nss
	media-libs/alsa-lib
	media-libs/mesa
	net-print/cups
	sys-apps/dbus
	sys-apps/util-linux
	virtual/libudev
	x11-libs/cairo
	x11-libs/gtk+:3
	x11-libs/libdrm
	x11-libs/libX11
	x11-libs/libxcb
	x11-libs/libXcomposite
	x11-libs/libXdamage
	x11-libs/libXext
	x11-libs/libXfixes
	x11-libs/libxkbcommon
	x11-libs/libXrandr
	x11-libs/libXScrnSaver
	x11-libs/libXtst
	x11-libs/pango
	x11-misc/xdg-utils
	libnotify? ( x11-libs/libnotify )
	pulseaudio? ( media-libs/libpulse )
	wayland? ( dev-libs/wayland )
"

src_install() {
	# unpacker extracts the deb and does not run its maintainer scripts.
	dodir /opt
	cp -a "opt/Grok Bot" "${ED}/opt/" || die

	fperms 0755 "/opt/Grok Bot/grok-bot" "/opt/Grok Bot/chrome_crashpad_handler" || die
	if use suid; then
		fperms 4755 "/opt/Grok Bot/chrome-sandbox" || die
	else
		fperms 0755 "/opt/Grok Bot/chrome-sandbox" || die
	fi

	# A prefix on an older host would start these with the host's loader,
	# whose glibc is too old. Use the prefix's. chrome-sandbox needs only
	# glibc 2.4, and an operator may make it setuid root, which must not
	# trust a loader the prefix owner can replace.
	if use prefix; then
		local interp f
		interp=$(patchelf --print-interpreter "${EPREFIX}/bin/bash") || die
		while IFS= read -r -d '' f; do
			[[ ${f##*/} == chrome-sandbox ]] && continue
			patchelf --print-interpreter "${f}" &>/dev/null || continue
			patchelf --set-interpreter "${interp}" "${f}" || die "patchelf ${f}"
			einfo "interpreter set: ${f#"${ED}"}"
		done < <(find "${ED}/opt/Grok Bot" -type f -perm -u+x -print0)
	fi

	# In a prefix, the command is a wrapper that also points the bundled
	# fontconfig at the prefix's fonts directory.
	if use prefix; then
		cp "${FILESDIR}/grok-bot-prefix" "${T}/grok-bot" || die
		hprefixify "${T}/grok-bot"
		dobin "${T}/grok-bot"
	else
		dosym -r "/opt/Grok Bot/grok-bot" /usr/bin/grok-bot
	fi

	insinto /usr/share/applications
	doins usr/share/applications/grok-bot.desktop

	insinto /usr/share/icons
	doins -r usr/share/icons/hicolor

	if use apparmor; then
		# Attach the profile to the binary under EPREFIX.
		cp "opt/Grok Bot/resources/apparmor-profile" "${T}/grok-bot.apparmor" || die
		sed -i -e "s|\"/opt/Grok Bot/grok-bot\"|\"${EPREFIX}/opt/Grok Bot/grok-bot\"|" \
			"${T}/grok-bot.apparmor" || die
		grep -qF "\"${EPREFIX}/opt/Grok Bot/grok-bot\"" "${T}/grok-bot.apparmor" \
			|| die "AppArmor profile does not attach to ${EPREFIX}/opt/Grok Bot/grok-bot"
		insinto /etc/apparmor.d
		newins "${T}/grok-bot.apparmor" grok-bot
	fi
}
