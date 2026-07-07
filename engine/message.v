module engine

import strings

// Header is a single header field. The message keeps these in order and allows
// duplicates, so trace fields (Received, Return-Path) survive in place - required
// by RFC 5322.
pub struct Header {
pub:
	name  string
	value string
}

// ParsedMessage is a minimally-parsed RFC822/5322 message: ordered, unfolded
// headers and the raw body. Parsing is liberal (accepts messy input); output
// conformance is enforced when we rewrite/serialize.
pub struct ParsedMessage {
pub:
	headers []Header
	body    string
	raw     string
}

// parse_message splits headers from body at the first blank line and unfolds
// continuation lines, preserving header order and duplicates.
pub fn parse_message(raw string) ParsedMessage {
	norm := raw.replace('\r\n', '\n')
	split_at := norm.index('\n\n') or { norm.len }
	header_block := norm[..split_at]
	body := if split_at < norm.len { norm[split_at + 2..] } else { '' }

	mut headers := []Header{}
	mut name := ''
	mut val := ''
	for line in header_block.split('\n') {
		if line.len > 0 && (line[0] == ` ` || line[0] == `\t`) {
			val += ' ' + line.trim_space()
			continue
		}
		if name.len > 0 {
			headers << Header{
				name:  name
				value: val.trim_space()
			}
		}
		colon := line.index(':') or {
			name = ''
			val = ''
			continue
		}
		name = line[..colon].trim_space()
		val = line[colon + 1..].trim_space()
	}
	if name.len > 0 {
		headers << Header{
			name:  name
			value: val.trim_space()
		}
	}
	return ParsedMessage{
		headers: headers
		body:    body
		raw:     raw
	}
}

// header returns the first (case-insensitive) value for a name, or ''.
pub fn (m ParsedMessage) header(name string) string {
	for h in m.headers {
		if h.name.to_lower() == name.to_lower() {
			return h.value
		}
	}
	return ''
}

pub fn (m ParsedMessage) subject() string {
	return decode_rfc2047(m.header('subject'))
}

pub fn (m ParsedMessage) from() string {
	return extract_address(m.header('from'))
}

// to_addresses returns every bare address in the To and Cc headers.
pub fn (m ParsedMessage) to_addresses() []string {
	mut out := []string{}
	for h in m.headers {
		ln := h.name.to_lower()
		if ln == 'to' || ln == 'cc' {
			for part in h.value.split(',') {
				a := extract_address(part)
				if a.len > 0 {
					out << a
				}
			}
		}
	}
	return out
}

// envelope_recipient resolves the list address a message was delivered to, matching
// the list prefix, preferring the MTA envelope headers over To/Cc (ports get_to's
// precedence): X-Envelope-To / Envelope-To, then X-Original-To / Original-To, then
// To / Cc, then Apparently-To. Within that order it returns the first address whose
// local part is the prefix (<prefix>@) or starts with "<prefix>-". Falls back to the
// first To/Cc address when nothing matches the prefix.
pub fn (m ParsedMessage) envelope_recipient(prefix string) string {
	precedence := [
		['x-envelope-to', 'envelope-to'],
		['x-original-to', 'original-to'],
		['to', 'cc'],
		['apparently-to'],
	]
	p := prefix.to_lower()
	for names in precedence {
		for h in m.headers {
			if h.name.to_lower() !in names {
				continue
			}
			for part in h.value.split(',') {
				a := extract_address(part)
				if a.len == 0 {
					continue
				}
				local := a.all_before('@').to_lower()
				if p.len == 0 || local == p || local.starts_with(p + '-') {
					return a
				}
			}
		}
	}
	addrs := m.to_addresses()
	return if addrs.len > 0 { addrs[0] } else { '' }
}

// list_address returns the first To/Cc address whose local part starts with the
// list prefix (the address that routed the message here), or '' if none.
pub fn (m ParsedMessage) list_address(prefix string) string {
	addrs := m.to_addresses()
	if prefix.len == 0 {
		return if addrs.len > 0 { addrs[0] } else { '' }
	}
	for a in addrs {
		if a.all_before('@').to_lower().starts_with(prefix.to_lower()) {
			return a
		}
	}
	return ''
}

// extract_address pulls the bare address out of a header value such as
// valid_addr reports whether s looks like a deliverable address: an '@' with
// something on each side and no internal whitespace. Guards against status tokens
// (e.g. "ON") or malformed records leaking into the recipient list / RCPT TO.
pub fn valid_addr(s string) bool {
	t := s.trim_space()
	at := t.index('@') or { return false }
	if at <= 0 || at >= t.len - 1 {
		return false
	}
	return !t.contains(' ') && !t.contains('\t')
}

// '"Name" <a@b.com>' or 'a@b.com', lowercased and trimmed.
pub fn extract_address(value string) string {
	v := value.trim_space()
	if v.contains('<') && v.contains('>') {
		return v.all_after_last('<').all_before('>').trim_space().to_lower()
	}
	return v.to_lower()
}

// serialize_message renders headers (folded to stay within the RFC 5322 line
// limit) and the body, CRLF-terminated, for the wire. Only headers are folded;
// the body is emitted with normalized line endings but is otherwise byte-for-byte
// (so HTML, MIME parts, and the tracking placeholder are untouched).
pub fn serialize_message(headers []Header, body string) string {
	mut lines := []string{}
	for h in headers {
		lines << fold_header('${h.name}: ${h.value}')
	}
	return lines.join('\r\n') + '\r\n\r\n' + to_crlf(body)
}

// fold_header folds a header line at whitespace so no line exceeds the RFC 5322
// limit (998 octets; we fold earlier for safety). Continuation lines begin with a
// space. Most headers are short and pass through unchanged.
fn fold_header(line string) string {
	max := 990
	if line.len <= max {
		return line
	}
	mut result := strings.new_builder(line.len + 64)
	mut start := 0
	mut first := true
	for line.len - start > max {
		end := start + max
		mut cut := -1
		for i := end; i > start; i-- {
			if line[i] == ` ` || line[i] == `\t` {
				cut = i
				break
			}
		}
		if cut <= start {
			break
		}
		if !first {
			result.write_u8(` `)
		}
		result.write_string(line[start..cut])
		result.write_string('\r\n')
		first = false
		start = cut + 1
	}
	if !first {
		result.write_u8(` `)
	}
	result.write_string(line[start..])
	return result.str()
}
