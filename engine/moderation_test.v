module engine

import os
import time
import x.json2

fn mod_ld(dir string) Listdist {
	cfg := Config{
		...base_config('/u')
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		list_admin:  'admin@listdist.com'
		subject:     'USAFA'
		spool_dir:   dir
	}
	return Listdist{
		config: cfg
		users:  UserStore{}
	}
}

fn test_mod_id_from_subject() {
	// released reply subjects carry the id between " - MODERATED " and "]"
	assert mod_id_from_subject('Re: [USAFA - MODERATED a1b2c3d4e5f60718] hello') == 'a1b2c3d4e5f60718'
	assert mod_id_from_subject('[USAFA - MODERATED deadbeef] x') == 'deadbeef'
	// no marker, or non-hex (traversal attempt) -> rejected
	assert mod_id_from_subject('normal subject') == ''
	assert mod_id_from_subject('[USAFA - MODERATED ../secret] x') == ''
	assert mod_id_from_subject('[USAFA - MODERATED ] x') == ''
}

fn test_list_held_messages_orders_oldest_first_and_derives_group() {
	dir := os.join_path(os.temp_dir(), 'ld_mod_list_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	ld := mod_ld(dir)

	older := ld.hold_for_moderation('Subject: first\r\nFrom: a@x.com\r\nX-Original-To: usafa79-CS21@listdist.com\r\n\r\nbody\r\n') or {
		panic(err)
	}
	// force a distinguishable, later mtime on the second file
	time.sleep(1100 * time.millisecond)
	newer := ld.hold_for_moderation('Subject: second\r\nFrom: b@x.com\r\nTo: usafa79@listdist.com\r\n\r\nbody\r\n') or {
		panic(err)
	}
	// an unrelated file in the same spool dir must be ignored, not listed/crash
	os.write_file(os.join_path(dir, 'not-a-hold-file.txt'), 'ignore me') or { panic(err) }

	held := ld.list_held_messages()
	assert held.len == 2
	assert held[0].id == older
	assert held[0].subject == 'first'
	assert held[0].from == 'a@x.com'
	assert held[0].group == 'CS21'
	assert held[1].id == newer
	assert held[1].subject == 'second'
	assert held[1].group == '' // whole list
}

fn test_hold_and_release_roundtrip() {
	dir := os.join_path(os.temp_dir(), 'ld_mod_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	ld := mod_ld(dir)
	raw := 'From: nonmember@x.com\r\nTo: usafa79@listdist.com\r\nSubject: hi\r\n\r\nbody\r\n'

	id := ld.hold_for_moderation(raw) or { panic(err) }
	assert is_hex_id(id)
	path := mod_file_path(ld.config, id)
	assert os.exists(path)
	assert os.read_file(path)! == raw

	// discard removes the held file
	ld.discard_moderated(id) or { panic(err) }
	assert !os.exists(path)

	// discard/release refuse a non-hex id (traversal guard)
	if _ := ld.discard_moderated_result('../conf') {
		assert false // should have errored
	}
}

// helper wrapper so the test can assert the guard errors
fn (ld Listdist) discard_moderated_result(id string) !bool {
	ld.discard_moderated(id)!
	return true
}

// A message routed to a group via X-Original-To/Delivered-To (no To: header
// naming the list at all - common when the MTA adds those headers) must be
// released to that SAME group, not silently fall back to the whole list.
fn test_release_uses_envelope_recipient_not_just_to_header() {
	dir := os.join_path(os.temp_dir(), 'ld_mod_release_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	mut cfg := Config{
		...base_config('/u')
		list_prefix:  'usafa79'
		domain_name:  'listdist.com'
		list_admin:   'admin@listdist.com'
		spool_dir:    dir
		field_groups: ['squadron']
		sendmail:     true
	}
	// capture what the release actually sends, without touching a real MTA
	capture := os.join_path(dir, 'capture.txt')
	fake := os.join_path(dir, 'fake_sendmail.sh')
	os.write_file(fake, '#!/bin/sh\necho "ARGS: \$@" > "${capture}"\ncat >> "${capture}"\n') or {
		panic(err)
	}
	os.chmod(fake, 0o755) or { panic(err) }
	cfg = Config{
		...cfg
		sendmail_path: fake
	}
	mut users := []User{}
	users << mod_user('alice.json', 'alice@x.com', 'CS21')
	users << mod_user('bob.json', 'bob@x.com', 'CS34')
	ld := Listdist{
		config: cfg
		users:  UserStore{
			users: users
		}
	}
	mailer := mailer_from_config(cfg)

	// no To: header names the list at all - only X-Original-To does
	raw := 'Subject: hi\r\nFrom: stranger@example.com\r\n' +
		'X-Original-To: usafa79-CS21@listdist.com\r\nDelivered-To: usafa79-CS21@listdist.com\r\n\r\nbody\r\n'
	id := ld.hold_for_moderation(raw) or { panic(err) }
	ld.release_moderated(id, mailer) or { panic(err) }

	sent := os.read_file(capture) or { panic(err) }
	// alice (CS21) got it, bob (CS34) did not
	assert sent.contains('alice@x.com')
	assert !sent.contains('bob@x.com')
}

fn mod_user(file string, email string, squadron string) User {
	return User{
		file: file
		data: {
			'Valid':    json2.Any('valid')
			'Squadron': json2.Any(squadron)
			'Email':    json2.Any({
				'Primary': json2.Any([json2.Any(email), json2.Any('ON')])
			})
		}
	}
}

fn test_mod_file_path_shape() {
	ld := mod_ld('/var/spool')
	assert mod_file_path(ld.config, 'abc123') == '/var/spool/0MOD~abc123'
}
