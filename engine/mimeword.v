module engine

import strings
import encoding.base64

// decode_rfc2047 decodes RFC 2047 encoded-words ("=?charset?enc?text?=") in a header
// value to UTF-8. Unlike the C's decoder (which handled only the Q encoding), this
// handles both B (base64) and Q (quoted-printable) - the base64 form is what most
// modern mail uses for non-ASCII subjects. UTF-8 is passed through; other charsets
// are treated as Latin-1 (correct for ISO-8859-1, close for Windows-1252). Text that
// isn't a valid encoded-word is left untouched, and whitespace separating two
// adjacent encoded-words is dropped per the RFC.
pub fn decode_rfc2047(s string) string {
	if !s.contains('=?') {
		return s
	}
	mut out := strings.new_builder(s.len)
	mut pending_ws := strings.new_builder(8)
	mut after_word := false
	mut i := 0
	for i < s.len {
		if s[i] == `=` && i + 1 < s.len && s[i + 1] == `?` {
			if w := decode_one_word(s, i) {
				// between two encoded-words the separating whitespace is removed
				if !after_word {
					out.write_string(pending_ws.str())
				}
				pending_ws = strings.new_builder(8)
				out.write_string(w.text)
				i = w.end
				after_word = true
				continue
			}
		}
		c := s[i]
		if after_word && (c == ` ` || c == `\t` || c == `\r` || c == `\n`) {
			pending_ws.write_u8(c)
			i++
			continue
		}
		out.write_string(pending_ws.str())
		pending_ws = strings.new_builder(8)
		after_word = false
		out.write_u8(c)
		i++
	}
	out.write_string(pending_ws.str())
	return out.str()
}

struct DecodedWord {
	text string
	end  int // index just past the closing "?="
}

fn decode_one_word(s string, start int) ?DecodedWord {
	p := start + 2
	q1 := idx_from(s, `?`, p) or { return none }
	q2 := idx_from(s, `?`, q1 + 1) or { return none }
	endq := idx_pair_from(s, q2 + 1) or { return none } // position of "?="
	if q1 <= p || q2 <= q1 + 1 {
		return none
	}
	charset := s[p..q1].to_lower()
	enc := s[q1 + 1..q2].to_lower()
	body := s[q2 + 1..endq]
	raw := match enc {
		'b' { base64.decode(body) }
		'q' { decode_q(body) }
		else { return none }
	}
	return DecodedWord{
		text: charset_to_utf8(charset, raw)
		end:  endq + 2
	}
}

fn idx_from(s string, ch u8, from int) ?int {
	mut i := from
	for i < s.len {
		if s[i] == ch {
			return i
		}
		i++
	}
	return none
}

fn idx_pair_from(s string, from int) ?int {
	mut i := from
	for i + 1 < s.len {
		if s[i] == `?` && s[i + 1] == `=` {
			return i
		}
		i++
	}
	return none
}

// decode_q decodes RFC 2047 "Q" text: '_' is a space and =XX is a hex byte.
fn decode_q(body string) []u8 {
	mut out := []u8{cap: body.len}
	mut i := 0
	for i < body.len {
		c := body[i]
		if c == `_` {
			out << u8(` `)
			i++
		} else if c == `=` && i + 2 < body.len {
			h1 := hex_val(body[i + 1]) or {
				out << c
				i++
				continue
			}
			h2 := hex_val(body[i + 2]) or {
				out << c
				i++
				continue
			}
			out << (u8(h1) << 4) | u8(h2)
			i += 3
		} else {
			out << c
			i++
		}
	}
	return out
}

fn hex_val(c u8) ?int {
	if c >= `0` && c <= `9` {
		return int(c - `0`)
	}
	if c >= `a` && c <= `f` {
		return int(c - `a` + 10)
	}
	if c >= `A` && c <= `F` {
		return int(c - `A` + 10)
	}
	return none
}

// charset_to_utf8 converts decoded bytes to a UTF-8 string. UTF-8 passes through;
// anything else is treated as Latin-1 (each byte a codepoint), which is right for
// ISO-8859-1 and close for Windows-1252.
fn charset_to_utf8(charset string, raw []u8) string {
	if charset == 'utf-8' || charset == 'utf8' {
		return raw.bytestr()
	}
	mut out := strings.new_builder(raw.len + 8)
	for b in raw {
		if b < 0x80 {
			out.write_u8(b)
		} else {
			out.write_u8(0xC0 | (b >> 6))
			out.write_u8(0x80 | (b & 0x3F))
		}
	}
	return out.str()
}

// encode_rfc2047_subject re-encodes a header value as a UTF-8 base64 encoded-word
// when it contains non-ASCII, so outbound headers stay RFC-clean instead of raw
// 8-bit. All-ASCII values are returned unchanged.
pub fn encode_rfc2047_subject(s string) string {
	mut ascii := true
	for b in s.bytes() {
		if b >= 0x80 {
			ascii = false
			break
		}
	}
	if ascii {
		return s
	}
	return '=?UTF-8?B?${base64.encode(s.bytes())}?='
}
