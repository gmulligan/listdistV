module engine

import x.json2
import crypto.md5

fn dt_cfg() Config {
	return Config{
		...base_config('/tmp/u')
		list_prefix:         'usafa79'
		domain_name:         'listdist.com'
		key:                 'lkjioweir2349'
		site_url:            'https://listdist.com/usafa79'
		single_send_domains: ['single.com']
	}
}

fn dt_user(file string, primary string) User {
	js := '{"Email":{"Primary":["${primary}","ON"]}}'
	return User{
		file: file
		data: json2.decode[json2.Any](js) or { panic(err) }
	}
}

fn dt_ld(cfg Config, users []User) Listdist {
	return Listdist{
		config: cfg
		users:  UserStore{
			users: users
		}
	}
}

fn test_single_send_domain_isolated() {
	ld := dt_ld(dt_cfg(), [])
	txns := ld.plan_distribution(['a@other.com', 'b@single.com', 'c@other.com'], false)
	// b@single.com goes alone; a and c batch together
	assert txns.len == 2
	singles := txns.filter(it.len == 1)
	assert singles.len == 1
	assert singles[0][0] == 'b@single.com'
	batched := txns.filter(it.len > 1)
	assert batched.len == 1
	assert batched[0] == ['a@other.com', 'c@other.com']
}

fn test_track_forces_all_single_when_message_has_placeholder() {
	mut cfg := dt_cfg()
	cfg = Config{
		...cfg
		track: true
	}
	ld := dt_ld(cfg, [])
	txns := ld.plan_distribution(['a@x.com', 'b@x.com', 'c@x.com'], true)
	assert txns.len == 3
	assert txns.all(it.len == 1)
}

// TRACK being on in the config must NOT by itself force single-send: a plain
// list post with no tracking placeholder in the body has nothing to
// personalize per recipient, so it should still batch normally.
fn test_track_without_placeholder_batches_normally() {
	mut cfg := dt_cfg()
	cfg = Config{
		...cfg
		track: true
	}
	ld := dt_ld(cfg, [])
	txns := ld.plan_distribution(['a@x.com', 'b@x.com', 'c@x.com'], false)
	assert txns.len == 1
	assert txns[0].len == 3
}

fn test_message_has_tracking_placeholder() {
	assert message_has_tracking_placeholder('hi\r\n<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->\r\n')
	assert !message_has_tracking_placeholder('hi\r\nno placeholder here\r\n')
}

fn test_batches_at_max_recips() {
	ld := dt_ld(dt_cfg(), [])
	mut r := []string{}
	for i in 0 .. 31 {
		r << 'u${i}@other.com'
	}
	txns := ld.plan_distribution(r, false)
	assert txns.len == 2
	assert txns[0].len == 30
	assert txns[1].len == 1
}

fn test_apply_tracking_substitutes_beacon() {
	ld := dt_ld(dt_cfg(), [dt_user('bob.json', 'bob@x.com')])
	msg := 'Subject: x\r\n\r\nHi\r\n<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->\r\nBye\r\n'
	out := ld.apply_tracking(msg, 'bob@x.com')
	// placeholder replaced, body preserved
	assert !out.contains('ReplaceThis-LISTDIST-TrackLine')
	assert out.contains('Hi')
	assert out.contains('Bye')
	// beacon carries the id and the KEY-salted, track-scoped token, over https
	// (site_url is https). The token hashes the record filename with .json
	// stripped (matching the C), plus the "track" scope so it can never be
	// replayed as an account-action token.
	token := scoped_token('lkjioweir2349', token_scope_track, 'bob')
	assert out.contains('/image/DO_DOT-${token}')
	assert out.contains('https://www.listdist.com/usafa79/image/DO_DOT-')
}

// BASEPATH (reverse-proxy mount prefix, e.g. "/usafa79proxy") and LISTPREFIX
// (this list's own route segment, e.g. "usafa79") are distinct concepts that
// can differ - the beacon URL must place BASEPATH before the list-prefix
// segment, not merge or confuse the two.
fn test_apply_tracking_beacon_includes_reverse_proxy_base_path() {
	mut cfg := dt_cfg()
	cfg = Config{
		...cfg
		base_path: '/usafa79proxy'
	}
	ld := dt_ld(cfg, [dt_user('bob.json', 'bob@x.com')])
	msg := 'Subject: x\r\n\r\nHi\r\n<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->\r\nBye\r\n'
	out := ld.apply_tracking(msg, 'bob@x.com')
	assert out.contains('https://www.listdist.com/usafa79proxy/usafa79/image/DO_DOT-')
}

fn test_apply_tracking_unknown_recipient_still_removes_placeholder() {
	ld := dt_ld(dt_cfg(), [])
	msg := 'a\r\n<!-- ReplaceThis-LISTDIST-TrackLine X99 -->\r\nb\r\n'
	out := ld.apply_tracking(msg, 'nobody@x.com')
	assert !out.contains('ReplaceThis-LISTDIST-TrackLine')
}

fn test_envelope_from_modes() {
	base := dt_cfg()
	// default (ENVFROM unset) -> bounces
	assert dt_ld(base, []).envelope_from('alice@x.com') == 'usafa79-bounces@listdist.com'
	// literal @-address
	c2 := Config{
		...base
		env_from: 'relay@mx.com'
	}
	assert dt_ld(c2, []).envelope_from('alice@x.com') == 'relay@mx.com'
	// SENDER -> first token of the poster address
	c3 := Config{
		...base
		env_from: 'SENDER'
	}
	assert dt_ld(c3, []).envelope_from('alice@x.com junk') == 'alice@x.com'
	// SRS -> rewrites the sender into an SRS0 address at our domain (needs KEY)
	c4 := Config{
		...base
		env_from: 'SRS'
		key:      'k'
	}
	ef4 := dt_ld(c4, []).envelope_from('alice@x.com')
	assert ef4.starts_with('SRS0=')
	assert ef4.ends_with('=x.com=alice@listdist.com')
	// SRS with no KEY -> falls back to bounces
	c5 := Config{
		...base
		env_from: 'SRS'
		key:      ''
	}
	assert dt_ld(c5, []).envelope_from('alice@x.com') == 'usafa79-bounces@listdist.com'
}

fn test_gen_md5_salted_uppercase_and_empty_guard() {
	t := gen_md5('lkjioweir2349', 'bob.json', false)
	// MD5(KEY ++ string), uppercase
	assert t == md5.hexhash('lkjioweir2349' + 'bob.json').to_upper()
	assert t == t.to_upper()
	// empty input yields "" regardless of key
	assert gen_md5('lkjioweir2349', '', false) == ''
}
