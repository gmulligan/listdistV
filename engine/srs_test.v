module engine

fn test_srs_forward_format() {
	got := srs_forward('secret', 'alice@othermail.com', 'listdist.com')
	// SRS0=<hash>=<ts>=<domain>=<local>@<fwd>
	assert got.starts_with('SRS0=')
	assert got.ends_with('=othermail.com=alice@listdist.com')
	parts := got.all_before('@').split('=')
	assert parts.len == 5
	assert parts[0] == 'SRS0'
	assert parts[1].len == 4 // 4-char hash
	assert parts[2].len == 2 // 2-char timestamp
	assert parts[3] == 'othermail.com'
	assert parts[4] == 'alice'
}

fn test_srs_roundtrip() {
	fwd := srs_forward('topsecret', 'Bob.Jones@example.org', 'listdist.com')
	orig := srs_reverse('topsecret', fwd) or { panic('reverse failed') }
	assert orig == 'bob.jones@example.org' // extract_address lowercases
}

fn test_srs_reverse_rejects_tampering() {
	fwd := srs_forward('topsecret', 'alice@x.com', 'listdist.com')
	// swap the original domain -> hash no longer matches -> reverse fails
	tampered := fwd.replace('=x.com=', '=evil.com=')
	assert srs_reverse('topsecret', tampered) == none
	// wrong secret -> hash fails
	assert srs_reverse('wrongsecret', fwd) == none
	// not an SRS address
	assert srs_reverse('topsecret', 'plain@x.com') == none
}

fn test_envelope_from_srs() {
	cfg := Config{
		...base_config('/u')
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		key:         'k'
		env_from:    'SRS'
	}
	ld := Listdist{
		config: cfg
		users:  UserStore{}
	}
	ef := ld.envelope_from('poster@gmail.com')
	assert ef.starts_with('SRS0=')
	assert ef.ends_with('=gmail.com=poster@listdist.com')
	// and it reverses back
	assert (srs_reverse('k', ef) or { '' }) == 'poster@gmail.com'
}
