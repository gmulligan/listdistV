module engine

import crypto.hmac
import crypto.sha1
import encoding.base64
import time

// SRS (Sender Rewriting Scheme) envelope-from rewriting. Forward encodes an
// original sender into an SRS0 address at the forwarding domain so that
// SPF/DMARC pass on forwarded mail; reverse decodes it back and validates the
// hash.
//
// Format (SRS0): SRS0=<hash>=<timestamp>=<orig-domain>=<orig-local>@<fwd-domain>
//
// INTEROP NOTE: the hash (HMAC-SHA1 of timestamp+domain+local, first 4 base64
// chars), the '=' separator, and the base32 timestamp alphabet must match
// whatever reverses these addresses (e.g. postsrsd/libsrs2 on your MTA). The
// constants below are centralized so they can be aligned if your reverser
// rejects them. listdist can also reverse them itself via srs_reverse. The
// secret is the config KEY.

const srs_sep = '='
const srs_hash_len = 4
const srs_base32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567' // RFC 4648 base32

// srs_timestamp encodes days-since-epoch (mod 1024) as two base32 characters.
fn srs_timestamp(now i64) string {
	mut t := (now / 86400) % 1024
	mut out := []u8{len: 2}
	out[1] = srs_base32[int(t) & 31]
	t >>= 5
	out[0] = srs_base32[int(t) & 31]
	return out.bytestr()
}

fn srs_hash(secret string, data string) string {
	mac := hmac.new(secret.bytes(), data.bytes(), sha1.sum, sha1.block_size)
	enc := base64.encode(mac)
	return if enc.len >= srs_hash_len { enc[..srs_hash_len] } else { enc }
}

// srs_forward rewrites a sender into an SRS0 envelope address at fwd_domain.
// Returns the input address unchanged if it has no domain.
pub fn srs_forward(secret string, sender string, fwd_domain string) string {
	addr := extract_address(sender)
	at := addr.index('@') or { return addr }
	local := addr[..at]
	domain := addr[at + 1..]
	ts := srs_timestamp(time.now().unix())
	h := srs_hash(secret, ts + domain.to_lower() + local.to_lower())
	return 'SRS0${srs_sep}${h}${srs_sep}${ts}${srs_sep}${domain}${srs_sep}${local}@${fwd_domain}'
}

// srs_reverse decodes an SRS0 address back to the original sender, validating
// the hash. Returns none when the address isn't an SRS0 address or the hash
// fails.
pub fn srs_reverse(secret string, srs_addr string) ?string {
	// Do NOT lowercase: the hash is case-sensitive base64. Strip <> if present.
	mut addr := srs_addr.trim_space()
	if addr.contains('<') && addr.contains('>') {
		addr = addr.all_after_last('<').all_before('>').trim_space()
	}
	at := addr.index('@') or { return none }
	local := addr[..at]
	parts := local.split(srs_sep)
	if parts.len < 5 || parts[0].to_upper() != 'SRS0' {
		return none
	}
	h := parts[1]
	ts := parts[2]
	domain := parts[3]
	orig_local := parts[4..].join(srs_sep)
	expect := srs_hash(secret, ts + domain.to_lower() + orig_local.to_lower())
	if h != expect {
		return none
	}
	return '${orig_local}@${domain}'
}

// generate_srs_signature_hash is kept as a thin, testable wrapper matching
// srs_hash's inputs, for anywhere the 4 constituent pieces are more natural
// than a single pre-joined payload (e.g. route_srs_bounce_back verifying a
// forwarded address's embedded timestamp/domain/local against its hash).
pub fn generate_srs_signature_hash(secret_key string, timestamp string, domain string, local_part string) string {
	return srs_hash(secret_key, timestamp + domain.to_lower() + local_part.to_lower())
}
