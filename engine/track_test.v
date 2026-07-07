module engine

import os
import x.json2

fn tk_user(dir string, file string, primary string) User {
	return User{
		file: os.join_path(dir, file)
		data: json2.Any({
			'Email': json2.Any({
				'Primary': json2.Any([json2.Any(primary), json2.Any('ON')])
			})
		})
	}
}

fn test_find_by_token_matches_record() {
	s := UserStore{
		users: [
			tk_user('/u', 'AbbottKeith-1679686078.json', 'k@x.com'),
			tk_user('/u', 'BondJames-7.json', 'j@x.com'),
		]
	}
	key := 'lkjioweir2349'
	want := scoped_token(key, token_scope_track, 'AbbottKeith-1679686078')

	u := s.find_by_token(key, want, token_scope_track) or { panic('not found') }
	assert u.record_file() == 'AbbottKeith-1679686078'
	// case-insensitive on the token; unknown token -> none
	u2 := s.find_by_token(key, want.to_lower(), token_scope_track) or {
		panic('lowercase not found')
	}
	assert u2.record_file() == 'AbbottKeith-1679686078'
	assert s.find_by_token(key, 'DEADBEEF', token_scope_track) == none
}

fn test_record_open_and_count() {
	dir := os.join_path(os.temp_dir(), 'ld_track_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	u := tk_user(dir, 'Smith-1.json', 's@x.com')

	assert !u.has_opened(dir)
	assert u.open_count(dir) == 0
	u.record_open(dir) or { panic(err) }
	u.record_open(dir) or { panic(err) }
	assert u.open_count(dir) == 2
	assert u.has_opened(dir)
	// the .track file hangs off the stripped record filename
	assert os.exists(os.join_path(dir, 'Smith-1.track'))
}

fn test_beacon_token_roundtrips_to_user() {
	cfg := Config{
		...base_config('/u')
		key:         'lkjioweir2349'
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		track:       true
		site_url:    'https://listdist.com/usafa79'
	}
	ld := Listdist{
		config: cfg
		users:  UserStore{
			users: [tk_user('/u', 'AbbottKeith-1.json', 'k@x.com')]
		}
	}
	msg := 'H\r\n\r\n<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->\r\n'
	out := ld.apply_tracking(msg, 'k@x.com')

	// pull the token out of the beacon URL .../image/DO_DOT-<TOKEN>"
	marker := '/image/DO_DOT-'
	idx := out.index(marker) or { panic('no beacon in output') }
	token := out[idx + marker.len..].all_before('"')

	// the read-side resolves that token back to the same user
	found := ld.users.find_by_token(cfg.key, token, token_scope_track) or {
		panic('token did not resolve')
	}
	assert found.record_file() == 'AbbottKeith-1'
}
