module engine

fn rw_cfg() Config {
	return Config{
		...base_config('/tmp/u')
		list_prefix:     'usafa79'
		domain_name:     'listdist.com'
		subj_pass:       '2175'
		rewrite_msgid:   true
		rewrite_domains: ['ALL']
		site_url:        'https://listdist.com/usafa79'
	}
}

const rw_raw = 'Received: from mx.example.com by mail.listdist.com\r\n' +
	'Return-Path: <geoff@mulligan.com>\r\n' + 'Message-ID: <orig123@mulligan.com>\r\n' +
	'From: "Geoff M" <geoff@mulligan.com>\r\n' + 'To: usafa79-CS21@listdist.com\r\n' +
	'Subject: [usafa79-CS21] Re: hello\r\n' +
	'DKIM-Signature: v=1; a=rsa-sha256; d=mulligan.com; s=sel\r\n' + '\r\n' +
	'Body one.\r\n<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->\r\nBody two.\r\n'

fn rewrite_raw(raw string, group string) string {
	return rewrite_message(parse_message(raw), rw_cfg(), group)
}

fn header_value(out string, name string) string {
	for line in out.split('\r\n') {
		if line.len == 0 {
			break // end of headers
		}
		if line.to_lower().starts_with(name.to_lower() + ':') {
			return line[name.len + 1..].trim_space()
		}
	}
	return ''
}

fn test_trace_field_preserved() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert out.contains('Received: from mx.example.com by mail.listdist.com')
}

fn test_return_path_and_incoming_sender_dropped() {
	raw := rw_raw.replace('Return-Path: <geoff@mulligan.com>\r\n', 'Return-Path: <x@y.com>\r\nSender: <s@y.com>\r\n')
	out := rewrite_raw(raw, 'CS21')
	assert !out.contains('Return-Path:')
	// the only Sender: is the one we add (bounces)
	assert header_value(out, 'Sender') == '<usafa79-bounces@listdist.com>'
}

fn test_message_id_rewritten_when_enabled() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert !out.contains('orig123@mulligan.com')
	assert header_value(out, 'Message-ID').contains('@listdist.com>')
}

fn test_message_id_kept_when_disabled() {
	mut cfg := rw_cfg()
	cfg = Config{
		...cfg
		rewrite_msgid: false
	}
	out := rewrite_message(parse_message(rw_raw), cfg, 'CS21')
	assert out.contains('<orig123@mulligan.com>')
}

fn test_normalize_list_address_strips_group_suffix() {
	assert normalize_list_address('usafa79-CS21@listdist.com', 'usafa79') == 'usafa79@listdist.com'
	assert normalize_list_address('<usafa79-NUNTIO@listdist.com>', 'usafa79') == '<usafa79@listdist.com>'
	assert normalize_list_address('usafa79@listdist.com', 'usafa79') == 'usafa79@listdist.com'
}

fn test_normalize_list_address_multiple_recipients() {
	v := '"A" <usafa79-CS21@listdist.com>, "B" <usafa79-CS34@listdist.com>'
	assert normalize_list_address(v, 'usafa79') == '"A" <usafa79@listdist.com>, "B" <usafa79@listdist.com>'
}

// The prefix appearing mid-word, not at a real address boundary, must be left
// untouched: it isn't a list address, just an address that happens to contain
// the prefix as a substring right before a hyphen.
fn test_normalize_list_address_ignores_midword_match() {
	v := 'notusafa79-oops@example.com'
	assert normalize_list_address(v, 'usafa79') == v
}

// Same idea but the prefix is a suffix of a longer local part, immediately
// followed by '@' (so the old "matches_prefix" check alone would have fired).
fn test_normalize_list_address_ignores_suffix_match() {
	v := 'bob.usafa79@example.com'
	assert normalize_list_address(v, 'usafa79') == v
}

fn test_subject_tag_dedup_group() {
	out := rewrite_raw(rw_raw, 'CS21')
	// existing [usafa79-CS21] stripped, single tag re-applied
	assert header_value(out, 'Subject') == '[usafa79-CS21] Re: hello'
}

fn test_subject_fallback_uses_listprefix() {
	// SUBJECT unset -> tag falls back to LISTPREFIX (never "[]")
	out := rewrite_raw(rw_raw, '')
	assert header_value(out, 'Subject').starts_with('[usafa79]')
}

fn test_to_normalized_group_stripped() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert header_value(out, 'To') == 'usafa79@listdist.com'
}

fn test_from_munged_and_reply_to_preserves_sender() {
	out := rewrite_raw(rw_raw, 'CS21')
	from := header_value(out, 'From')
	assert from.contains('on behalf of')
	assert from.contains('<usafa79-CS21@listdist.com>')
	// no incoming Reply-To in rw_raw -> falls back to the original sender
	assert header_value(out, 'Reply-To').contains('geoff@mulligan.com')
}

fn test_reply_to_is_order_independent() {
	// same headers, different From/Reply-To order -> identical Reply-To
	a := 'From: alice@x.com\r\nReply-To: team@x.com\r\nTo: usafa79@listdist.com\r\nSubject: s\r\n\r\nb\r\n'
	b := 'Reply-To: team@x.com\r\nFrom: alice@x.com\r\nTo: usafa79@listdist.com\r\nSubject: s\r\n\r\nb\r\n'
	ra := header_value(rewrite_message(parse_message(a), rw_cfg(), ''), 'Reply-To')
	rb := header_value(rewrite_message(parse_message(b), rw_cfg(), ''), 'Reply-To')
	assert ra == rb
	// an explicit incoming Reply-To is honored (not clobbered by the munged From)
	assert ra == 'team@x.com'
}

fn test_reply_to_falls_back_to_from_when_absent() {
	msg := 'From: alice@x.com\r\nTo: usafa79@listdist.com\r\nSubject: s\r\n\r\nb\r\n'
	rt := header_value(rewrite_message(parse_message(msg), rw_cfg(), ''), 'Reply-To')
	assert rt == 'alice@x.com'
}

fn test_hidefrom_forces_list_reply_to_ignoring_incoming() {
	mut cfg := rw_cfg()
	cfg = Config{
		...cfg
		hide_from: true
	}
	msg := 'From: alice@x.com\r\nReply-To: team@x.com\r\nTo: usafa79@listdist.com\r\nSubject: s\r\n\r\nb\r\n'
	out := rewrite_message(parse_message(msg), cfg, '')
	// HIDEFROM: reply routes to the list, incoming Reply-To is not leaked
	assert header_value(out, 'Reply-To') == '<usafa79@listdist.com>'
	assert !out.contains('team@x.com')
}

fn test_from_kept_when_domain_not_in_rewrite_list() {
	mut cfg := rw_cfg()
	cfg = Config{
		...cfg
		rewrite_domains: ['aol.com'] // mulligan.com not listed
	}
	out := rewrite_message(parse_message(rw_raw), cfg, 'CS21')
	assert header_value(out, 'From') == '"Geoff M" <geoff@mulligan.com>'
}

fn test_dkim_demoted() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert !out.contains('\r\nDKIM-Signature:')
	assert out.contains('X-DKIM-Signature:')
}

fn test_dkim_dropped_when_configured() {
	mut cfg := rw_cfg()
	cfg = Config{
		...cfg
		drop_dkim: true
	}
	out := rewrite_message(parse_message(rw_raw), cfg, 'CS21')
	assert !out.contains('DKIM-Signature:')
}

fn test_list_headers_and_precedence() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert out.contains('Precedence: list')
	assert header_value(out, 'List-Id') == '<usafa79-CS21@listdist.com>'
	assert out.contains('List-Post: <mailto:usafa79-CS21@listdist.com>')
	assert out.contains('List-Unsubscribe: <mailto:usafa79-unsubscribe-CS21@listdist.com>')
}

fn test_footer_present_for_group() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert out.contains('To manage your subscription')
	assert out.contains('usafa79-unsubscribe-CS21@listdist.com')
}

// If SITEURL is unset, the footer must still show a usable link (falling back
// to scheme://www.<domain>, same as account emails) rather than a dangling
// "To manage your subscription go to" with nothing after it.
fn test_footer_falls_back_when_site_url_unset() {
	cfg := Config{
		...rw_cfg()
		site_url: ''
	}
	out := rewrite_message(parse_message(rw_raw), cfg, 'CS21')
	assert out.contains('To manage your subscription go to http://www.listdist.com')
}

// A message with no Date header at all must get a synthesized one (RFC 5322,
// UTC) rather than going out with none - mail with no Date is unusual enough
// on its own to draw spam-filter suspicion.
fn test_rewrite_synthesizes_missing_date() {
	raw := 'From: a@b.com\r\nTo: usafa79-CS21@listdist.com\r\nSubject: hi\r\n\r\nbody\r\n'
	out := rewrite_message(parse_message(raw), rw_cfg(), 'CS21')
	assert out.contains('\r\nDate: ')
	assert out.to_lower().count('\r\ndate:') == 1
}

// An existing Date header must be preserved verbatim, not overwritten.
fn test_rewrite_preserves_existing_date() {
	raw := 'From: a@b.com\r\nTo: usafa79-CS21@listdist.com\r\nDate: Wed, 01 Jul 2026 10:00:00 -0600\r\nSubject: hi\r\n\r\nbody\r\n'
	out := rewrite_message(parse_message(raw), rw_cfg(), 'CS21')
	assert out.contains('Date: Wed, 01 Jul 2026 10:00:00 -0600')
	assert out.to_lower().count('\r\ndate:') == 1
}

fn test_track_placeholder_and_body_preserved() {
	out := rewrite_raw(rw_raw, 'CS21')
	assert out.contains('<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->')
	assert out.contains('Body one.')
	assert out.contains('Body two.')
}

fn test_nuntio_never_appears_and_no_footer() {
	raw := rw_raw.replace('usafa79-CS21@listdist.com', 'usafa79-NUNTIO@listdist.com')
	out := rewrite_message(parse_message(raw), rw_cfg(), 'NUNTIO')
	// the internal token leaks into no recipient-visible header
	assert !out.to_upper().contains('NUNTIO')
	// list-wide forms
	assert header_value(out, 'To') == 'usafa79@listdist.com'
	assert header_value(out, 'Subject').starts_with('[usafa79]')
	assert header_value(out, 'List-Id') == '<usafa79@listdist.com>'
	// force-all gets no unsubscribe footer
	assert !out.contains('To manage your subscription')
}

fn test_duplicate_singleton_subject_dropped() {
	raw := 'From: a@b.com\r\nSubject: first\r\nSubject: second\r\nTo: usafa79@listdist.com\r\n\r\nbody\r\n'
	out := rewrite_message(parse_message(raw), rw_cfg(), '')
	// only one Subject header in the output
	mut n := 0
	for line in out.split('\r\n') {
		if line.len == 0 {
			break
		}
		if line.to_lower().starts_with('subject:') {
			n++
		}
	}
	assert n == 1
}
