module engine

// injectable fake lookups
fn lk_enforcing(d string) DmarcResult {
	return DmarcResult.enforcing
}

fn lk_none(d string) DmarcResult {
	return DmarcResult.none_or_absent
}

fn lk_fail(d string) DmarcResult {
	return DmarcResult.failure
}

fn test_should_munge_all_and_list() {
	// ALL -> always, no lookup
	assert should_munge_domains(['ALL'], 'gmail.com', lk_none)
	// explicit domain match -> munge, no lookup
	assert should_munge_domains(['gmail.com', 'yahoo.com'], 'gmail.com', lk_none)
	assert !should_munge_domains(['gmail.com'], 'example.org', lk_none)
	// empty -> never
	assert !should_munge_domains([], 'gmail.com', lk_fail)
}

fn test_should_munge_maybe_policies() {
	// MAYBEYES/MAYBENO both munge when the policy is enforcing
	assert should_munge_domains(['MAYBEYES'], 'gmail.com', lk_enforcing)
	assert should_munge_domains(['MAYBENO'], 'gmail.com', lk_enforcing)
	// neither munges when policy is none/absent
	assert !should_munge_domains(['MAYBEYES'], 'nodmarc.com', lk_none)
	assert !should_munge_domains(['MAYBENO'], 'nodmarc.com', lk_none)
}

fn test_should_munge_dns_failure_fallback() {
	// the whole point: MAYBEYES munges on failure, MAYBENO does not
	assert should_munge_domains(['MAYBEYES'], 'gmail.com', lk_fail)
	assert !should_munge_domains(['MAYBENO'], 'gmail.com', lk_fail)
}

fn test_should_munge_combo() {
	// MAYBEYES + explicit list: listed domain munges without a lookup...
	assert should_munge_domains(['MAYBEYES', 'known.com'], 'known.com', lk_fail)
	// ...and an unlisted domain falls through to the lookup (fail-closed here)
	assert should_munge_domains(['MAYBEYES', 'known.com'], 'other.com', lk_fail)
	assert !should_munge_domains(['MAYBENO', 'known.com'], 'other.com', lk_fail)
}

fn test_dmarc_policy_from_txt() {
	assert dmarc_policy_from_txt(['v=DMARC1; p=reject; rua=mailto:x@y']) == 'reject'
	assert dmarc_policy_from_txt(['v=DMARC1; p=quarantine']) == 'quarantine'
	assert dmarc_policy_from_txt(['v=DMARC1; p=none']) == 'none'
	assert dmarc_policy_from_txt(['v=DMARC1; sp=reject']) == 'none' // no p= -> none
	assert dmarc_policy_from_txt(['some other txt', 'v=spf1 ...']) == '' // no DMARC record
	// enforcing mapping
	assert dmarc_result_from_txt(['v=DMARC1; p=reject']) == .enforcing
	assert dmarc_result_from_txt(['v=DMARC1; p=none']) == .none_or_absent
	assert dmarc_result_from_txt([]) == .none_or_absent
}

fn test_dns_wire_build_and_parse() {
	// build a query and re-read its question name to confirm label encoding
	q := build_dns_query(0x1234, '_dmarc.gmail.com', 16)
	assert q[0] == 0x12 && q[1] == 0x34
	// labels: 6 _dmarc 5 gmail 3 com 0
	assert q[12] == 6
	assert q[13..19].bytestr() == '_dmarc'
	// synthesize a DNS response: header + 1 question + 1 TXT answer "v=DMARC1; p=reject"
	txt := 'v=DMARC1; p=reject'
	mut r := []u8{}
	// header: id, flags(0x8180 resp), qd=1, an=1, ns=0, ar=0
	r << [u8(0x12), 0x34, 0x81, 0x80, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]
	// question: _dmarc.gmail.com TXT IN
	for label in '_dmarc.gmail.com'.split('.') {
		r << u8(label.len)
		r << label.bytes()
	}
	r << u8(0) // end name
	r << [u8(0x00), 0x10, 0x00, 0x01] // TXT, IN
	// answer: name pointer to 0x0c, type TXT, class IN, ttl, rdlength, rdata
	r << [u8(0xC0), 0x0C] // compressed name -> offset 12
	r << [u8(0x00), 0x10, 0x00, 0x01] // TXT, IN
	r << [u8(0x00), 0x00, 0x00, 0x3C] // ttl 60
	rdlen := txt.len + 1
	r << u8(rdlen >> 8)
	r << u8(rdlen & 0xFF)
	r << u8(txt.len) // TXT character-string length
	r << txt.bytes()

	got := parse_dns_txt(r) or { panic(err) }
	assert got.len == 1
	assert got[0] == 'v=DMARC1; p=reject'
	assert dmarc_result_from_txt(got) == .enforcing
}
