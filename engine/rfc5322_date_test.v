module engine

import time

fn test_rfc5322_date_known_value() {
	// Wednesday, July 1, 2026, 10:00:00
	t := time.Time{
		year:   2026
		month:  7
		day:    1
		hour:   10
		minute: 0
		second: 0
	}
	assert rfc5322_date(t) == 'Wed, 01 Jul 2026 10:00:00 +0000'
}

fn test_rfc5322_date_pads_single_digits() {
	// Sunday, January 4, 2026, 1:02:03 - every field single-digit where possible
	t := time.Time{
		year:   2026
		month:  1
		day:    4
		hour:   1
		minute: 2
		second: 3
	}
	assert rfc5322_date(t) == 'Sun, 04 Jan 2026 01:02:03 +0000'
}

fn test_rfc5322_date_now_is_well_formed() {
	// loose shape check on the real "now" path: weekday, day, month name, and a
	// numeric UTC offset are all present.
	s := rfc5322_date_now()
	assert s.ends_with('+0000')
	parts := s.split(' ')
	assert parts.len == 6
	assert parts[0].len == 4 && parts[0].ends_with(',')
}
