module engine

import os
import x.json2

fn lc_ld() Listdist {
	cfg := Config{
		...base_config('/u')
		key:         'testkey'
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		list_admin:  'admin@listdist.com'
		sys_from:    'usafa79-bounces@listdist.com'
		msys_name:   'USAFA79'
		site_url:    'https://listdist.com'
	}
	return Listdist{
		config: cfg
		users:  UserStore{}
	}
}

fn lc_user(record string, email string) User {
	m := {
		'LastName': json2.Any('X')
		'Email':    json2.Any({
			'Primary': json2.Any([json2.Any(email), json2.Any('ON')])
		})
	}
	return User{
		file: '/u/${record}.json'
		data: json2.Any(m)
	}
}

fn test_account_token_matches_find_by_token() {
	ld := lc_ld()
	u := lc_user('SmithJohn-123', 's@x.com')
	tok := ld.account_token(u)
	// the link token is the account-scoped token for the record file (no .json)
	assert tok == scoped_token(ld.config.key, token_scope_account, 'SmithJohn-123')
	assert tok.len == 32 // uppercase hex md5
}

// The whole point of scoping: the same record's account token and tracking
// token must differ, so a tracking-beacon URL (far more exposed than a
// one-time password-reset email) can never be replayed as a
// validate/authorize/setpass link.
fn test_account_and_track_tokens_differ_for_same_record() {
	ld := lc_ld()
	u := lc_user('SmithJohn-123', 's@x.com')
	account_tok := ld.account_token(u)
	track_tok := scoped_token(ld.config.key, token_scope_track, u.record_file())
	assert account_tok != track_tok
}

fn test_site_base_prefers_site_url() {
	ld := lc_ld()
	assert ld.site_base() == 'https://listdist.com'

	ld2 := Listdist{
		config: Config{
			...base_config('/u')
			domain_name: 'listdist.com'
			site_url:    ''
		}
		users:  UserStore{}
	}
	// falls back to scheme://www.<domain>
	assert ld2.site_base().ends_with('www.listdist.com')
}

// fake_capturing_mailer returns a sendmail-backed Mailer that writes whatever
// it "sends" to a file, so a test can inspect the actual composed message
// body without needing a real MTA.
fn fake_capturing_mailer(dir string) (Mailer, string) {
	capture := os.join_path(dir, 'captured.txt')
	fake := os.join_path(dir, 'fake_sendmail.sh')
	os.write_file(fake, '#!/bin/sh\necho "ARGS: \$@" > "${capture}"\ncat >> "${capture}"\n') or {
		panic(err)
	}
	os.chmod(fake, 0o755) or { panic(err) }
	return Mailer{
		backend:       .sendmail
		sendmail_path: fake
	}, capture
}

fn test_emailed_account_links_have_no_prefix_by_default() {
	dir := os.join_path(os.temp_dir(), 'ld_lc_email_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	mailer, capture := fake_capturing_mailer(dir)
	ld := lc_ld()
	u := lc_user('SmithJohn-123', 's@x.com')

	ld.send_validate_email(u, mailer) or { panic(err) }
	body := os.read_file(capture) or { panic(err) }
	assert body.contains('https://listdist.com/validate?id=')
}

// Proves the reverse-proxy BASEPATH gets baked into emailed account-action
// links too, not just web-rendered ones - these are absolute URLs a member
// clicks directly from their inbox, so they must round-trip through the proxy
// correctly the same way in-app links do.
fn test_emailed_account_links_carry_base_path() {
	dir := os.join_path(os.temp_dir(), 'ld_lc_email_bp_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	mailer, capture := fake_capturing_mailer(dir)
	mut ld := lc_ld()
	ld.config = Config{
		...ld.config
		base_path: '/usafa79'
	}
	u := lc_user('SmithJohn-123', 's@x.com')

	ld.send_validate_email(u, mailer) or { panic(err) }
	validate_body := os.read_file(capture) or { panic(err) }
	assert validate_body.contains('https://listdist.com/usafa79/validate?id=')

	ld.send_setpass_email(u, false, mailer) or { panic(err) }
	setpass_body := os.read_file(capture) or { panic(err) }
	assert setpass_body.contains('https://listdist.com/usafa79/setpass?id=')

	ld.send_authorize_request(u, mailer) or { panic(err) }
	authorize_body := os.read_file(capture) or { panic(err) }
	assert authorize_body.contains('https://listdist.com/usafa79/authorize?id=')
}
