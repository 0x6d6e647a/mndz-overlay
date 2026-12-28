# Copyright 2020-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit desktop mndz-prefix-loader prefix unpacker xdg

DESCRIPTION="Grok Bot desktop agent (prebuilt binary)"
HOMEPAGE="https://x.ai/bot"

# Single assignment. overlay-manager rewrites this on a GitMv bump.
GROK_BOT_COMMIT="09441e5c0e28313d0bb280cd4c7a2658e9d1916b"

SRC_URI="
	amd64? ( https://downloads.cursor.com/grokbot/stable/${GROK_BOT_COMMIT}/linux/x64/grok-bot_${PV}_amd64.deb )
	arm64? ( https://downloads.cursor.com/grokbot/stable/${GROK_BOT_COMMIT}/linux/arm64/grok-bot_${PV}_arm64.deb )
"

S="${WORKDIR}"

LICENSE="all-rights-reserved"
SLOT="0"
KEYWORDS="-* ~amd64 ~arm64"
IUSE="apparmor libnotify pulseaudio suid wayland"
RESTRICT="bindist mirror strip"

# * covers the installed tree, including nested ELF files.
QA_PREBUILT="opt/grok-bot/*"

# apparmor: the profile uses abi/4.0, which apparmor-profiles has from 4.1.1.
# It cannot be installed in a prefix, where the host loads the profile.
RDEPEND="
	>=sys-libs/glibc-2.34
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
	libnotify? ( x11-libs/libnotify )
	pulseaudio? ( media-libs/libpulse )
"

src_install() {
	# unpacker extracts the deb and does not run its maintainer scripts.
	# Electron cannot run chrome-sandbox from a path with a space.
	dodir /opt
	cp -a "opt/Grok Bot" "${ED}/opt/grok-bot" || die

	fperms 0755 /opt/grok-bot/{grok-bot,chrome_crashpad_handler}
	fperms "$(usex suid 4755 0755)" /opt/grok-bot/chrome-sandbox

	mndz-prefix-loader_set "${ED}/opt/grok-bot" chrome-sandbox

	local entry=grok-bot.desktop
	cp usr/share/applications/${entry} "${T}/${entry}" || die

	# In a prefix, the command is a wrapper that also points the bundled
	# fontconfig at the prefix's fonts directory.
	if use prefix; then
		cp "${FILESDIR}/grok-bot-prefix" "${T}/grok-bot" || die
		hprefixify "${T}/grok-bot"
		dobin "${T}/grok-bot"

		# The host's browser starts the app to open a link, and its PATH does
		# not have the prefix.
		sed -i -e "s|^Exec=grok-bot |Exec=${EPREFIX}/usr/bin/grok-bot |" \
			"${T}/${entry}" || die
		if grep '^Exec=' "${T}/${entry}" | grep -vF "Exec=${EPREFIX}/usr/bin/grok-bot "; then
			die "desktop entry: the Exec lines above do not start the prefix's command"
		fi
	else
		dosym -r /opt/grok-bot/grok-bot /usr/bin/grok-bot
	fi

	domenu "${T}/${entry}"

	insinto /usr/share/icons
	doins -r usr/share/icons/hicolor

	if use apparmor; then
		# Upstream's profile names its own path.
		cp "opt/Grok Bot/resources/apparmor-profile" "${T}/grok-bot.apparmor" || die
		sed -i -e "s|\"/opt/Grok Bot/grok-bot\"|\"${EPREFIX}/opt/grok-bot/grok-bot\"|" \
			"${T}/grok-bot.apparmor" || die
		grep -qF "\"${EPREFIX}/opt/grok-bot/grok-bot\"" "${T}/grok-bot.apparmor" \
			|| die "AppArmor profile does not attach to ${EPREFIX}/opt/grok-bot/grok-bot"
		insinto /etc/apparmor.d
		newins "${T}/grok-bot.apparmor" grok-bot
	fi
}
