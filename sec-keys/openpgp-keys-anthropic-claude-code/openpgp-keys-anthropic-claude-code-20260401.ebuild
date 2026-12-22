# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

SEC_KEYS_VALIDPGPKEYS=(
	'31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE:anthropic-claude-code:manual'
)

inherit sec-keys

DESCRIPTION="OpenPGP key used by Anthropic to sign Claude Code releases"
HOMEPAGE="https://github.com/anthropics/claude-code"
SRC_URI="https://downloads.claude.ai/keys/claude-code.asc -> anthropic-claude-code-${PV}.asc"

KEYWORDS="~amd64 ~arm64"
