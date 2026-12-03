# SPDX-License-Identifier: BSD-2-Clause
# Port of newer_than() from the Gluon autoupdater (version.c, BSD-2-Clause,
# Copyright 2017 Jan-Philipp Litza). Same ordering rules as the autoupdater.
#
#   awk -v a=<candidate> -v b=<installed> -f newer-than.awk
#
# Exit status 0 if a is newer than b, 1 otherwise.

function isdig(c) {
	return c ~ /^[0-9]$/
}

function order(c) {
	if (isdig(c))
		return 0
	if (c ~ /^[A-Za-z]$/)
		return ORD[c]
	if (c == "")
		return -1
	if (c == "~")
		return -2
	return ORD[c] + 256
}

function newer_than(a, b,    ia, ib, ac, bc, fd) {
	if (a == "")
		return 0
	if (b == "")
		return 1

	ia = 1
	ib = 1
	while (ia <= length(a) || ib <= length(b)) {
		fd = 0

		while ((ia <= length(a) && !isdig(substr(a, ia, 1))) ||
		       (ib <= length(b) && !isdig(substr(b, ib, 1)))) {
			ac = order(substr(a, ia, 1))
			bc = order(substr(b, ib, 1))
			if (ac != bc)
				return ac > bc
			ia++
			ib++
		}

		while (substr(a, ia, 1) == "0")
			ia++
		while (substr(b, ib, 1) == "0")
			ib++

		while (isdig(substr(a, ia, 1)) && isdig(substr(b, ib, 1))) {
			if (fd == 0)
				fd = ORD[substr(a, ia, 1)] - ORD[substr(b, ib, 1)]
			ia++
			ib++
		}

		if (isdig(substr(a, ia, 1)))
			return 1
		if (isdig(substr(b, ib, 1)))
			return 0
		if (fd != 0)
			return fd > 0
	}

	return 0
}

BEGIN {
	for (i = 1; i < 256; i++)
		ORD[sprintf("%c", i)] = i
	exit !newer_than(a, b)
}
