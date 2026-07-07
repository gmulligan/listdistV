module engine

import time

// rfc5322_date_now formats the current UTC time as an RFC 5322 Date header
// value, e.g. "Wed, 01 Jul 2026 10:00:00 +0000". Used to synthesize a Date
// header wherever a message is built or rewritten without one - a plain list
// post whose original had no Date, a web-composed send, an account-lifecycle
// notice, or a moderation notice all build or pass through raw text that may
// carry no Date at all, and mail without one is unusual enough on its own to
// draw spam-filter suspicion. Always UTC (+0000): simplest, unambiguous, and
// avoids needing the host's local UTC offset.
pub fn rfc5322_date_now() string {
	return rfc5322_date(time.utc())
}

// rfc5322_date is the pure formatter behind rfc5322_date_now, split out so it's
// testable against a fixed time rather than "now".
pub fn rfc5322_date(t time.Time) string {
	dow := time.long_days[iclamp(0, t.day_of_week() - 1, 6)][0..3]
	mon := time.long_months[iclamp(0, t.month - 1, 11)][0..3]
	return '${dow}, ${t.day:02} ${mon} ${t.year:04} ${t.hour:02}:${t.minute:02}:${t.second:02} +0000'
}

fn iclamp(lo int, v int, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}
