# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit acct-user

DESCRIPTION="User for the Witen Warden daemon"

ACCT_USER_ID=-1
ACCT_USER_HOME=/var/lib/witen
ACCT_USER_HOME_PERMS=0700
ACCT_USER_GROUPS=( witen-warden witen-plugins )

KEYWORDS="~amd64"

acct-user_add_deps
