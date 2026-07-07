module engine

import x.json2

fn mkuser(file string, m map[string]json2.Any) User {
	return User{
		file: file
		data: json2.Any(m)
	}
}

fn primary(addr string, on bool) json2.Any {
	return json2.Any([json2.Any(addr), json2.Any(if on { 'ON' } else { 'OFF' })])
}

fn arr(items []string) json2.Any {
	mut a := []json2.Any{}
	for it in items {
		a << json2.Any(it)
	}
	return json2.Any(a)
}

fn sample_store() UserStore {
	mut users := []User{}
	users << mkuser('alice.json', {
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': primary('alice@x.com', true)
			'On':      arr(['alice2@x.com'])
		})
		'Groups':   arr(['COFFEE'])
		'Squadron': json2.Any('CS21')
		'Passlist': json2.Any(true)
	})
	users << mkuser('bob.json', {
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': primary('bob@x.com', false) // primary OFF
		})
		'Groups':   arr(['COFFEE', 'REUNION'])
		'Squadron': json2.Any('CS34')
	})
	users << mkuser('carol.json', {
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': primary('carol@x.com', true)
		})
		'Squadron': json2.Any('CS21')
	})
	users << mkuser('dave.json', {
		'Valid': json2.Any('needvalidation') // NOT valid -> excluded
		'Email': json2.Any({
			'Primary': primary('dave@x.com', true)
		})
	})
	users << mkuser('eve.json', {
		'Valid': json2.Any('valid')
		'Email': json2.Any({
			'Primary': primary('eve@x.com', true)
			'Off':     arr(['eveold@x.com'])
		})
	})
	return UserStore{
		users: users
	}
}

fn sample_cfg() Config {
	return Config{
		...base_config('/tmp/u')
		field_groups: ['squadron']
	}
}

fn has(list []string, addr string) bool {
	for e in list {
		if e.to_lower() == addr.to_lower() {
			return true
		}
	}
	return false
}

fn test_whole_list_primary_on_plus_on_emails() {
	r := resolve_recipients(sample_store(), sample_cfg(), '', '')
	// alice (ON) + alice2, carol (ON), eve (ON); bob primary OFF excluded; dave invalid
	assert has(r.recipients, 'alice@x.com')
	assert has(r.recipients, 'alice2@x.com')
	assert has(r.recipients, 'carol@x.com')
	assert has(r.recipients, 'eve@x.com')
	assert !has(r.recipients, 'bob@x.com') // primary OFF
	assert !has(r.recipients, 'dave@x.com') // invalid record
	assert !has(r.recipients, 'eveold@x.com') // off-address not sent on list posts
	assert r.count() == 4
}

fn test_all_group_sends_every_nonspouse_address() {
	r := resolve_recipients(sample_store(), sample_cfg(), 'NUNTIO', '')
	assert has(r.recipients, 'alice@x.com')
	assert has(r.recipients, 'alice2@x.com')
	assert has(r.recipients, 'bob@x.com') // included even though primary OFF
	assert has(r.recipients, 'carol@x.com')
	assert has(r.recipients, 'eve@x.com')
	assert has(r.recipients, 'eveold@x.com') // off-address included for ALL
	assert !has(r.recipients, 'dave@x.com')
	assert r.count() == 6
}

fn test_named_group_members_only() {
	r := resolve_recipients(sample_store(), sample_cfg(), 'COFFEE', '')
	// COFFEE members: alice, bob. alice ON -> alice@ + alice2@; bob primary OFF -> none
	assert has(r.recipients, 'alice@x.com')
	assert has(r.recipients, 'alice2@x.com')
	assert !has(r.recipients, 'bob@x.com')
	assert !has(r.recipients, 'carol@x.com') // not in COFFEE
	assert r.count() == 2
}

fn test_field_group_by_squadron() {
	r := resolve_recipients(sample_store(), sample_cfg(), 'CS21', '')
	// squadron CS21: alice, carol
	assert has(r.recipients, 'alice@x.com')
	assert has(r.recipients, 'alice2@x.com')
	assert has(r.recipients, 'carol@x.com')
	assert !has(r.recipients, 'bob@x.com') // CS34
	assert r.count() == 3
}

fn test_from_ok_and_passlist_for_member() {
	r := resolve_recipients(sample_store(), sample_cfg(), 'COFFEE', 'alice@x.com')
	assert r.from_ok // alice is in COFFEE
	assert r.passlist // alice has Passlist
}

fn test_from_not_ok_when_not_in_group() {
	r := resolve_recipients(sample_store(), sample_cfg(), 'REUNION', 'alice@x.com')
	assert !r.from_ok // alice is not in REUNION
}

fn test_from_not_ok_for_unknown_sender() {
	r := resolve_recipients(sample_store(), sample_cfg(), '', 'stranger@nowhere.com')
	assert !r.from_ok
}

fn test_uppercase_on_bucket_is_included() {
	// records in the wild store the secondary-email bucket as "ON" (uppercase);
	// the resolver must find it case-insensitively.
	mut users := []User{}
	users << mkuser('mike.json', {
		'Valid':    json2.Any('VALID')
		'Email':    json2.Any({
			'Primary':  primary('mjbod57@gmail.com', true)
			'ON':       arr(['bbboone@hotmail.com']) // uppercase key
			'Squadron': json2.Any(true)
		})
		'Squadron': json2.Any('CS21')
		'Groups':   arr(['COFFEE'])
	})
	store := UserStore{
		users: users
	}
	r := resolve_recipients(store, sample_cfg(), 'CS21', '')
	assert has(r.recipients, 'mjbod57@gmail.com') // primary (ON)
	assert has(r.recipients, 'bbboone@hotmail.com') // uppercase ON bucket
	assert r.count() == 2
}

fn test_off_bucket_not_sent_to_group_but_sent_to_all() {
	mut users := []User{}
	users << mkuser('x.json', {
		'Valid': json2.Any('valid')
		'Email': json2.Any({
			'Primary': primary('p@x.com', true)
			'Off':     arr(['old@x.com'])
		})
		'Groups': arr(['COFFEE'])
	})
	store := UserStore{
		users: users
	}
	grp := resolve_recipients(store, sample_cfg(), 'COFFEE', '')
	assert has(grp.recipients, 'p@x.com')
	assert !has(grp.recipients, 'old@x.com') // Off not sent for a group
	all := resolve_recipients(store, sample_cfg(), 'NUNTIO', '')
	assert has(all.recipients, 'old@x.com') // Off sent for ALL
}

fn test_malformed_primary_does_not_leak_status_token() {
	mut users := []User{}
	users << mkuser('good', json2.decode[json2.Any]('{"LastName":"G","Valid":"valid","Email":{"Primary":["good@x.com","ON"]}}') or {
		panic(err)
	} as map[string]json2.Any)
	users << mkuser('bad1', json2.decode[json2.Any]('{"LastName":"B","Valid":"valid","Email":{"Primary":["ON"]}}') or {
		panic(err)
	} as map[string]json2.Any)
	users << mkuser('bad2', json2.decode[json2.Any]('{"LastName":"B","Valid":"valid","Email":{"Primary":"ON"}}') or {
		panic(err)
	} as map[string]json2.Any)
	store := UserStore{
		users: users
	}
	cfg := Config{
		...base_config('/u')
		list_prefix: 'usafa79'
	}
	r := resolve_recipients(store, cfg, '', '')
	assert 'ON' !in r.recipients
	assert 'on' !in r.recipients
	assert 'good@x.com' in r.recipients
}

fn ptest_user(primary_json string) User {
	m := json2.decode[json2.Any]('{"Email":{"Primary":${primary_json}}}') or { panic(err) }
	return mkuser('u', m as map[string]json2.Any)
}

fn test_email_primary_validates() {
	// valid [address, status] -> the address
	assert ptest_user('["geoff@x.com","ON"]').email_primary() == 'geoff@x.com'
	// stripped address, only the status token -> NO email (the ON bounce bug)
	assert ptest_user('["ON"]').email_primary() == ''
	assert ptest_user('"ON"').email_primary() == ''
	// empty / missing -> ''
	assert ptest_user('[]').email_primary() == ''
}

fn test_primary_email_active() {
	// present + on
	assert ptest_user('["a@b.com","ON"]').primary_email_active() == 'a@b.com'
	// present, no explicit status -> still active
	assert ptest_user('["a@b.com"]').primary_email_active() == 'a@b.com'
	// explicitly OFF -> excluded
	assert ptest_user('["a@b.com","OFF"]').primary_email_active() == ''
	// no valid address -> nothing (never "ON")
	assert ptest_user('["ON"]').primary_email_active() == ''
	assert ptest_user('"ON"').primary_email_active() == ''
}
