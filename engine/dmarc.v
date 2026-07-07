module engine

import net

// DmarcResult classifies what a domain's DMARC policy means for us: whether a
// forged/munged From is actively rejected or quarantined by the receiving
// side (enforcing), or not (none_or_absent - covers "no policy", "p=none",
// and any lookup failure that gets mapped by the caller, not this type).
pub enum DmarcResult {
	enforcing
	none_or_absent
	failure
}

// should_munge_domains decides, for a poster From: domain, whether HIDEFROM's
// REWRITEDOMAINS list says we should munge it. `domains` entries:
//   ALL              -> always munge, no lookup
//   a literal domain -> munge only that domain, no lookup
//   MAYBEYES         -> munge if the domain's DMARC policy is enforcing, or the
//                       lookup fails (fail closed towards privacy/deliverability)
//   MAYBENO          -> munge only if the domain's DMARC policy is enforcing;
//                       a lookup failure does NOT munge
// `lookup` is injected so this stays pure/testable without doing real DNS.
pub fn should_munge_domains(domains []string, domain string, lookup fn (string) DmarcResult) bool {
	mut maybe_yes := false
	mut maybe_no := false
	for d in domains {
		u := d.trim_space().to_upper()
		match u {
			'ALL' {
				return true
			}
			'MAYBEYES' {
				maybe_yes = true
			}
			'MAYBENO' {
				maybe_no = true
			}
			else {
				if d.trim_space().to_lower() == domain.to_lower() {
					return true
				}
			}
		}
	}
	if maybe_yes {
		result := lookup(domain)
		return result == .enforcing || result == .failure
	}
	if maybe_no {
		result := lookup(domain)
		return result == .enforcing
	}
	return false
}

// dmarc_policy_from_txt extracts the p= tag from a domain's DMARC TXT records
// ('' if there's no v=DMARC1 record at all; 'none' if there is one but it has
// no p= tag, matching the RFC 7489 default).
pub fn dmarc_policy_from_txt(txts []string) string {
	for t in txts {
		if t.trim_space().to_lower().starts_with('v=dmarc1') {
			for part in t.split(';') {
				p := part.trim_space()
				if p.to_lower().starts_with('p=') {
					return p[2..].trim_space().to_lower()
				}
			}
			return 'none'
		}
	}
	return ''
}

// dmarc_result_from_txt maps a domain's DMARC TXT records to enforcing/absent:
// reject and quarantine both mean a munged/mismatched From gets acted on by
// the receiver, so both count as enforcing here.
pub fn dmarc_result_from_txt(txts []string) DmarcResult {
	policy := dmarc_policy_from_txt(txts)
	return if policy == 'reject' || policy == 'quarantine' { .enforcing } else { .none_or_absent }
}

// lookup_dmarc is the real (non-injected) DmarcResult lookup used as the
// `lookup` callback passed to should_munge_domains: a DNS failure fails
// closed as .failure (see should_munge_domains for what each policy does with
// that).
pub fn lookup_dmarc(domain string) DmarcResult {
	txt := lookup_dmarc_txt(domain, '') or { return .failure }
	return dmarc_result_from_txt(txt)
}

// build_dns_query builds a minimal DNS query packet for `domain`/`qtype`
// (e.g. 16 for TXT) over UDP, tagged with `tx_id` so the response can be
// matched back to this request.
pub fn build_dns_query(tx_id u16, domain string, qtype int) []u8 {
	mut buf := []u8{len: 12}
	buf[0] = u8(tx_id >> 8)
	buf[1] = u8(tx_id & 0xFF)
	buf[2] = 0x01
	buf[3] = 0x00
	buf[5] = 0x01
	for label in domain.split('.') {
		if label.len == 0 {
			continue
		}
		buf << u8(label.len)
		for letter in label {
			buf << u8(letter)
		}
	}
	buf << 0x00
	buf << u8(qtype >> 8)
	buf << u8(qtype & 0xFF)
	buf << 0x00
	buf << 0x01
	return buf
}

// parse_dns_txt reads the TXT records out of a raw DNS response packet.
pub fn parse_dns_txt(resp []u8) ![]string {
	if resp.len < 12 {
		return error('DNS response payload too short')
	}
	// FIX: Use u32 bitshifting to prevent sign mutation warnings
	ancount := (u32(resp[6]) << 8) | u32(resp[7])
	if ancount == 0 {
		return []string{}
	}
	mut idx := 12
	idx = skip_dns_name_string(resp, idx)! + 4
	mut records := []string{}
	for _ in 0 .. ancount {
		if idx >= resp.len {
			break
		}
		idx = skip_dns_name_string(resp, idx)!
		if idx + 10 > resp.len {
			break
		}
		// FIX: Shift as u32
		type_code := (u32(resp[idx]) << 8) | u32(resp[idx + 1])
		rdlen := int((u32(resp[idx + 8]) << 8) | u32(resp[idx + 9]))
		idx += 10
		if idx + rdlen > resp.len {
			break
		}
		if type_code == 16 { // TXT Record
			mut segment_idx := idx
			mut txt_content := ''
			for segment_idx < idx + rdlen {
				str_len := int(resp[segment_idx])
				segment_idx++
				if segment_idx + str_len > idx + rdlen {
					break
				}
				txt_content += resp[segment_idx..segment_idx + str_len].bytestr()
				segment_idx += str_len
			}
			records << txt_content
		}
		idx += rdlen
	}
	return records
}

// Hand-rolled minimalist DNS UDP Client for parsing DMARC TXT records
pub fn lookup_dmarc_txt(domain string, nameserver string) ![]string {
	ns := if nameserver.trim_space().len == 0 { '8.8.8.8:53' } else { nameserver }
	addr := if ns.contains(':') { ns } else { '${ns}:53' }

	mut conn := net.dial_udp(addr)!
	defer { conn.close() or {} }

	tx_id := u16(0x794d)
	query_domain := '_dmarc.${domain}'
	query := build_dns_query(tx_id, query_domain, 16)
	conn.write(query)!

	mut resp := []u8{len: 512}
	// FIX: Capture both the read count and the source address tuple to satisfy net.read()
	read_bytes, _ := conn.read(mut resp)!

	if read_bytes < 12 {
		return error('DNS response payload too short')
	}

	resp_id := (u16(resp[0]) << 8) | u16(resp[1])
	if resp_id != tx_id {
		return error('DNS security alert: spoofed or mismatched transaction ID received')
	}

	if (resp[2] & 0x02) != 0 {
		return error('DNS UDP transport packet truncated; failing closed for safety')
	}

	return parse_dns_txt(resp[..read_bytes])
}

fn skip_dns_name_string(resp []u8, start_pos int) !int {
	mut i := start_pos
	for {
		if i >= resp.len {
			return error('Malformed DNS payload boundary')
		}
		b := resp[i]
		if b == 0 {
			return i + 1
		}
		if (b & 0xC0) == 0xC0 { 
			return i + 2
		}
		i += int(b) + 1
	}
	return error('Unreachable file parsing trace block')
}