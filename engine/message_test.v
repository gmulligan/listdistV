module engine

const sample_raw = 'From: "Geoff M" <geoff@mulligan.com>\r\n' + 'To: usafa79-CS21@listdist.com\r\n' +
	'Cc: someone@else.com\r\n' + 'Subject: Hello there\r\n' + 'X-Folded: part one\r\n' +
	'  part two\r\n' + '\r\n' + 'Body line 1\r\nBody line 2\r\n'

fn test_parse_headers_and_body() {
	m := parse_message(sample_raw)
	assert m.header('subject') == 'Hello there'
	assert m.header('to') == 'usafa79-CS21@listdist.com'
	assert m.from() == 'geoff@mulligan.com' // display name stripped, lowercased
	assert m.body.starts_with('Body line 1')
	// folded header is unfolded
	assert m.header('x-folded') == 'part one part two'
}

fn test_extract_address() {
	assert extract_address('"Geoff M" <geoff@x.com>') == 'geoff@x.com'
	assert extract_address('plain@x.com') == 'plain@x.com'
	assert extract_address('  <A@B.COM>  ') == 'a@b.com'
}

fn test_to_addresses_includes_cc() {
	m := parse_message(sample_raw)
	addrs := m.to_addresses()
	assert 'usafa79-cs21@listdist.com' in addrs
	assert 'someone@else.com' in addrs
}

fn test_list_address_matches_prefix() {
	m := parse_message(sample_raw)
	assert m.list_address('usafa79') == 'usafa79-cs21@listdist.com'
	// no prefix match -> ''
	assert m.list_address('other') == ''
}

fn test_group_from_list_address() {
	assert group_from_list_address('usafa79-cs21@listdist.com', 'usafa79') == 'CS21'
	assert group_from_list_address('usafa79@listdist.com', 'usafa79') == '' // whole list
	assert group_from_list_address('usafa79-coffee@x.com', 'usafa79') == 'COFFEE'
	assert group_from_list_address('nomatch@x.com', 'usafa79') == ''
}

fn test_envelope_recipient_precedence() {
	prefix := 'usafa79'
	// X-Original-To (envelope) beats the visible To: header
	m1 := parse_message('To: usafa79@listdist.com\r\nX-Original-To: usafa79-CS21@listdist.com\r\nSubject: x\r\n\r\nb')
	assert m1.envelope_recipient(prefix) == 'usafa79-cs21@listdist.com'

	// Envelope-To beats X-Original-To
	m2 := parse_message('Envelope-To: usafa79-bounces@listdist.com\r\nX-Original-To: usafa79@listdist.com\r\nTo: usafa79@listdist.com\r\n\r\nb')
	assert m2.envelope_recipient(prefix) == 'usafa79-bounces@listdist.com'

	// among To/Cc, the address matching the list prefix wins (not a foreign Cc)
	m3 := parse_message('To: someone@else.com\r\nCc: usafa79-COFFEE@listdist.com\r\n\r\nb')
	assert m3.envelope_recipient(prefix) == 'usafa79-coffee@listdist.com'

	// plain whole-list post
	m4 := parse_message('To: usafa79@listdist.com\r\n\r\nb')
	assert m4.envelope_recipient(prefix) == 'usafa79@listdist.com'

	// nothing matches the prefix -> falls back to first To/Cc
	m5 := parse_message('To: stranger@other.com\r\n\r\nb')
	assert m5.envelope_recipient(prefix) == 'stranger@other.com'
}

fn test_fold_header_long() {
	// build a long header value with spaces so it can fold
	mut parts := []string{}
	for i in 0 .. 200 {
		parts << 'token${i}'
	}
	long := 'References: ' + parts.join(' ')
	assert long.len > 990
	folded := fold_header(long)
	// every physical line must be <= 990 chars
	for ln in folded.split('\r\n') {
		assert ln.len <= 990
	}
	// unfolding (join continuation lines) reproduces the original single-space-joined value
	unfolded := folded.replace('\r\n ', ' ').replace('\r\n', ' ')
	assert unfolded == long
	// a short header is returned unchanged
	assert fold_header('Subject: hi') == 'Subject: hi'
}
