module engine

import x.json2

// ---- self-contained record builders (v compiles each _test.v separately) ----

fn pm_user(m map[string]json2.Any) User {
	return User{
		file: 'u.json'
		data: json2.Any(m)
	}
}

fn pm_primary(addr string, on bool) json2.Any {
	return json2.Any([json2.Any(addr), json2.Any(if on { 'ON' } else { 'OFF' })])
}

fn pm_arr(items []string) json2.Any {
	mut a := []json2.Any{}
	for it in items {
		a << json2.Any(it)
	}
	return json2.Any(a)
}

fn pm_has(list []string, addr string) bool {
	for e in list {
		if e.to_lower() == addr.to_lower() {
			return true
		}
	}
	return false
}

fn pm_store() UserStore {
	mut users := []User{}
	users << pm_user({
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': pm_primary('alice@x.com', true)
			'On':      pm_arr(['alice2@x.com'])
		})
		'Groups':   pm_arr(['COFFEE'])
		'Squadron': json2.Any('CS21')
		'Passlist': json2.Any(true)
	})
	users << pm_user({
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': pm_primary('bob@x.com', false)
		})
		'Groups':   pm_arr(['COFFEE', 'REUNION'])
		'Squadron': json2.Any('CS34')
	})
	users << pm_user({
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': pm_primary('carol@x.com', true)
		})
		'Squadron': json2.Any('CS21')
	})
	// pat: passlisted, but not a member of any group (squadron ZZ)
	users << pm_user({
		'Valid':    json2.Any('valid')
		'Email':    json2.Any({
			'Primary': pm_primary('pat@x.com', true)
		})
		'Squadron': json2.Any('ZZ')
		'Passlist': json2.Any(true)
	})
	return UserStore{
		users: users
	}
}

fn pm_cfg(moderated string, field_groups []string) Config {
	return Config{
		...base_config('/tmp/u')
		list_admin:   'admin@list.com'
		list_prefix:  'usafa79'
		domain_name:  'listdist.com'
		subj_pass:    '2175'
		moderated:    moderated
		field_groups: field_groups
		groups:       [GroupConfig{
			name: 'COFFEE'
		}, GroupConfig{
			name: 'REUNION'
		}]
	}
}

fn pm_ld(moderated string, field_groups []string) Listdist {
	return Listdist{
		config: pm_cfg(moderated, field_groups)
		users:  pm_store()
	}
}

fn pm_msg(to string, from string) string {
	return 'From: ${from}\r\nTo: ${to}\r\nSubject: hi\r\n\r\nbody\r\n'
}

fn pm_msg_subj(to string, from string, subject string) string {
	return 'From: ${from}\r\nTo: ${to}\r\nSubject: ${subject}\r\n\r\nbody\r\n'
}

// ---- tests ----

fn test_whole_list_from_address() {
	ld := pm_ld('OPEN', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79@listdist.com', 'x@y.com'), '', '')
	assert p.group == ''
	assert p.decision == .send
	assert pm_has(p.recipients, 'alice@x.com')
	assert pm_has(p.recipients, 'alice2@x.com')
	assert pm_has(p.recipients, 'carol@x.com')
	assert pm_has(p.recipients, 'pat@x.com')
	assert !pm_has(p.recipients, 'bob@x.com') // primary OFF
}

fn test_group_parsed_from_address() {
	ld := pm_ld('OPEN', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'x@y.com'), '', '')
	assert p.group == 'CS21'
	assert p.decision == .send
	assert pm_has(p.recipients, 'alice@x.com')
	assert pm_has(p.recipients, 'carol@x.com')
	assert !pm_has(p.recipients, 'bob@x.com')
	assert p.recipients.len == 3 // alice, alice2, carol
}

fn test_group_override_wins() {
	ld := pm_ld('OPEN', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'x@y.com'), 'COFFEE', '')
	assert p.group == 'COFFEE'
	assert p.recipients.len == 2 // alice + alice2 (bob OFF)
}

fn test_bad_group_without_field_groups() {
	ld := pm_ld('OPEN', []) // no field groups configured
	p := ld.plan_post(pm_msg('usafa79-NOPE@listdist.com', 'x@y.com'), '', '')
	assert p.decision == .bad_group
}

// A group name that matches neither a configured GROUPS entry nor any user's
// field-group value (squadrons in pm_store are CS21/CS34/ZZ - "ZZZ" isn't one
// of them) is a typo, not a real empty group: it must be reported as bad_group.
fn test_unknown_group_with_field_groups_is_bad_group() {
	ld := pm_ld('OPEN', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-ZZZ@listdist.com', 'x@y.com'), '', '')
	assert p.decision == .bad_group
}

// A squadron code that IS a real field-group value, but currently has no valid
// recipients (e.g. every matching record is invalid or has no working address),
// is a known group that happens to be empty right now - that must stay
// no_recipients, distinct from a typo'd/nonexistent group.
fn test_known_group_with_no_current_recipients_is_no_recipients() {
	mut store := pm_store()
	store.users << pm_user({
		'Valid':    json2.Any('invalid')
		'Squadron': json2.Any('CS99')
	})
	ld := Listdist{
		config: pm_cfg('OPEN', ['squadron'])
		users:  store
	}
	p := ld.plan_post(pm_msg('usafa79-CS99@listdist.com', 'x@y.com'), '', '')
	assert p.decision == .no_recipients
}

fn test_moderate_all_nonadmin() {
	ld := pm_ld('ALL', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'stranger@y.com'), '', '')
	assert p.decision == .moderate
}

fn test_moderate_all_admin_sends() {
	ld := pm_ld('ALL', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'admin@list.com'), '', '')
	assert p.decision == .send
	assert p.is_admin
}

fn test_drop_stranger_rejected() {
	ld := pm_ld('DROP', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'stranger@y.com'), '', '')
	assert p.decision == .reject_sender
}

fn test_drop_member_sends() {
	ld := pm_ld('DROP', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'alice@x.com'), '', '')
	assert p.decision == .send
}

fn test_passlist_bypasses_list_moderation() {
	// pat is passlisted but not a COFFEE member; under LIST that still lets the
	// post through (from_ok via passlist).
	ld := pm_ld('LIST', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-COFFEE@listdist.com', 'pat@x.com'), '', '')
	assert p.decision == .send
}

fn test_passlist_does_not_bypass_all_moderation() {
	// under ALL, everyone non-admin is moderated, passlist or not.
	ld := pm_ld('ALL', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-COFFEE@listdist.com', 'pat@x.com'), '', '')
	assert p.decision == .moderate
}

fn test_from_override_applies() {
	ld := pm_ld('DROP', ['squadron'])
	// address says stranger, but --from override makes it a member -> send
	p := ld.plan_post(pm_msg('usafa79-CS21@listdist.com', 'stranger@y.com'), '', 'alice@x.com')
	assert p.from == 'alice@x.com'
	assert p.decision == .send
}

fn test_nuntio_denied_for_nonadmin() {
	ld := pm_ld('OPEN', ['squadron'])
	p := ld.plan_post(pm_msg('usafa79-NUNTIO@listdist.com', 'stranger@y.com'), '', '')
	assert p.group == 'NUNTIO'
	assert p.decision == .force_all_denied
}

fn test_nuntio_admin_reaches_everyone_including_off() {
	ld := pm_ld('ALL', ['squadron']) // even under MODERATED=ALL, admin force-all sends
	p := ld.plan_post(pm_msg('usafa79-NUNTIO@listdist.com', 'admin@list.com'), '', '')
	assert p.decision == .send
	assert p.is_admin
	// force-all reaches bob's primary even though it is OFF
	assert pm_has(p.recipients, 'bob@x.com')
	assert pm_has(p.recipients, 'alice@x.com')
	assert pm_has(p.recipients, 'alice2@x.com')
	assert pm_has(p.recipients, 'carol@x.com')
	assert pm_has(p.recipients, 'pat@x.com')
}

fn test_subjpass_elevates_to_admin() {
	ld := pm_ld('ALL', ['squadron']) // ALL would moderate a non-admin
	// stranger, but subject starts with SUBJPASS "2175" -> treated as admin -> send
	p := ld.plan_post(pm_msg_subj('usafa79-CS21@listdist.com', 'stranger@y.com', '2175 hello'),
		'', '')
	assert p.is_admin
	assert p.decision == .send
}

fn test_subjpass_enables_nuntio_for_nonadmin() {
	ld := pm_ld('OPEN', ['squadron'])
	p := ld.plan_post(pm_msg_subj('usafa79-NUNTIO@listdist.com', 'stranger@y.com', '2175 broadcast'),
		'', '')
	assert p.is_admin
	assert p.decision == .send
	assert pm_has(p.recipients, 'bob@x.com') // OFF primary reached via force-all
}
