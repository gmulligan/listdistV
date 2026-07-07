module engine

import crypto.md5
import os
import time

// token_scope_track / token_scope_account domain-separate the two purposes a
// record token is used for. Before this, both a tracking-beacon URL and an
// account-action link (validate/authorize/setpass) for the same record used
// the exact same gen_md5(KEY, record_file) value - so a tracking-pixel URL,
// which is inherently far more exposed (forwarded emails, mail-client caches,
// anyone who ever views a message's raw HTML) than a one-time password-reset
// email, doubled as a permanent, non-expiring "set this member's password"
// credential. scoped_token below mixes the purpose into the hashed string so
// the two token spaces can never collide, even for the same record and KEY.
pub const token_scope_track = 'track'
pub const token_scope_account = 'account'

// scoped_token derives a purpose-scoped token for a record. Two different
// scopes for the same record and KEY always produce different tokens.
pub fn scoped_token(key string, scope string, record_file string) string {
	if record_file.len == 0 {
		return ''
	}
	return gen_md5(key, '${scope}:${record_file}', false)
}

// gen_md5 ports the C genmd5(string, nonce): MD5(KEY ++ string [++ nonce]) as
// UPPERCASE hex. This is the low-level primitive underneath every record token
// (tracking beacon, validate/authorize/setpass links); use scoped_token above
// to build one of those rather than calling this directly, so the purpose is
// always mixed in. It must match the C byte-for-byte.
//
//   - salted with KEY, then the input string (order matters: KEY first)
//   - UPPERCASE hex (the C uses %02X)
//   - an empty input string yields "" (the C's guard), regardless of KEY
//   - nonce=false is the deterministic, verifiable form used everywhere a token is
//     later checked; nonce=true appends /proc/uptime (or the current time) to make
//     a one-shot, non-reproducible value
pub fn gen_md5(key string, s string, nonce bool) string {
	if s.len == 0 {
		return ''
	}
	mut data := key + s
	if nonce {
		up := os.read_file('/proc/uptime') or { time.now().unix().str() }
		data += up
	}
	return md5.hexhash(data).to_upper()
}
