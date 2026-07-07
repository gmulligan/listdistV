module engine

import x.json2

fn sample_policy() WritePolicy {
	return WritePolicy{
		owner_fields: ['FirstName', 'NickName', 'SpouseName', 'Spouse', 'Company', 'BDate',
			'Squadron', 'Address.City', 'Address.State', 'Address.Zip', 'Phone.Home',
			'Phone.Mobile', 'Phone.Business', 'Nee']
		admin_fields: ['Deceased', 'BadEmails', 'Admin', 'Passlist', 'Moderated']
	}
}

fn sval(m map[string]json2.Any, key string) string {
	v := m[key] or { return '' }
	return any_to_string(v)
}

fn submap(m map[string]json2.Any, key string) map[string]json2.Any {
	v := m[key] or { return map[string]json2.Any{} }
	if v is map[string]json2.Any {
		return v
	}
	return map[string]json2.Any{}
}

fn subarr(m map[string]json2.Any, key string) []json2.Any {
	v := m[key] or { return []json2.Any{} }
	if v is []json2.Any {
		return v
	}
	return []json2.Any{}
}

fn test_admin_add_builds_expected_record() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: true
		is_add:   true
		fields:   {
			'LastName':      'Abbott'
			'FirstName':     'Keith'
			'Email.Primary': 'AbbottKE@msn.com'
			'Address.City':  'Monument'
			'Address.State': 'CO'
			'Squadron':      'CS34'
			'Deceased':      'false'
			'Phone.Home':    '(719) 555-1234'
			'pass':          'secret1'
			'pass1':         'secret1'
		}
		groups:   ['COFFEE', 'REUNION']
	}
	rec := build_record(inp, none, cfg, sample_policy()) or { panic('unexpected error: ${err}') }

	assert sval(rec, 'LastName') == 'Abbott'
	assert sval(rec, 'FirstName') == 'Keith'
	assert sval(rec, 'Valid') == 'Valid' // admin add stamps Valid
	// password is stored hashed, never plaintext
	stored_pw := sval(rec, 'Password')
	assert is_hashed(stored_pw)
	pw_ok, _ := verify_password('secret1', stored_pw)
	assert pw_ok

	// primary email lowercased, stored as ["addr","ON"]
	email := submap(rec, 'Email')
	prim := subarr(email, 'Primary')
	assert prim.len == 2
	assert any_to_string(prim[0]) == 'abbottke@msn.com'
	assert any_to_string(prim[1]) == 'ON'

	// nested dotted fields
	addr := submap(rec, 'Address')
	assert sval(addr, 'City') == 'Monument'
	assert sval(addr, 'State') == 'CO'

	// phone normalized
	phone := submap(rec, 'Phone')
	assert sval(phone, 'Home') == '719.555.1234'

	// Deceased "false" -> real bool
	dec := rec['Deceased'] or { json2.Any('') }
	assert dec is bool
	assert (dec as bool) == false

	// groups preserved
	groups := subarr(rec, 'Groups')
	assert groups.len == 2
}

fn test_non_admin_requires_primary() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: false
		is_add:   true
		fields:   {
			'LastName': 'NoEmail'
			'pass':     'secret1'
			'pass1':    'secret1'
		}
	}
	if _ := build_record(inp, none, cfg, sample_policy()) {
		assert false, 'expected error for missing primary email'
	}
}

fn test_password_mismatch_rejected() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: false
		is_add:   true
		fields:   {
			'LastName':      'Smith'
			'Email.Primary': 'smith@example.com'
			'pass':          'secret1'
			'pass1':         'secret2'
		}
	}
	if _ := build_record(inp, none, cfg, sample_policy()) {
		assert false, 'expected password mismatch error'
	}
}

fn test_off_checkbox_sets_off() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: true
		is_add:   true
		fields:   {
			'LastName':          'Doe'
			'Email.Primary':     'doe@example.com'
			'Email.Primary.Off': 'on'
		}
	}
	rec := build_record(inp, none, cfg, sample_policy()) or { panic('unexpected error: ${err}') }
	prim := subarr(submap(rec, 'Email'), 'Primary')
	assert any_to_string(prim[1]) == 'OFF'
}

fn test_fix_phone() {
	assert fix_phone('7195551234') == '719.555.1234'
	assert fix_phone('(719) 555-1234') == '719.555.1234'
	assert fix_phone('+1 719 555 1234') == '719.555.1234'
	assert fix_phone('1-719-555-1234') == '719.555.1234'
	assert fix_phone('+44 20 7946 0958') == '+44 20 7946 0958' // intl left alone
}

fn test_valid_email() {
	assert valid_email('abbottke@msn.com')
	assert valid_email('a.b+c_d-e@sub.example.co')
	assert !valid_email('no-at-sign.com')
	assert !valid_email('two@@example.com')
	assert !valid_email('trailingdot@example.')
	assert !valid_email('@example.com')
	assert !valid_email('user@nodot')
}

fn test_filename_strips_punctuation() {
	name := filename_for("O'Brien", 'Mary Jane')
	assert name.contains('OBrien')
	assert name.contains('MaryJane')
	assert !name.contains("'")
	assert !name.contains(' ')
	assert name.contains('-')
}

fn test_non_admin_cannot_inject_privileged_fields() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: false
		is_add:   true
		fields:   {
			'LastName':      'Evil'
			'Email.Primary': 'evil@example.com'
			'pass':          'secret1'
			'pass1':         'secret1'
			'Deceased':      'true'  // admin-only
			'BadEmails':     'x@y.z' // admin-only
			'Valid':         'Valid' // never form-settable: would self-validate
			'Admin':         'true'  // never form-settable: privilege escalation
			'Whatever':      'junk'  // unknown key
		}
	}
	rec := build_record(inp, none, cfg, sample_policy()) or { panic('unexpected error: ${err}') }
	if _ := rec['Deceased'] {
		assert false, 'Deceased leaked to a non-admin write'
	}
	if _ := rec['BadEmails'] {
		assert false, 'BadEmails leaked to a non-admin write'
	}
	if _ := rec['Valid'] {
		assert false, 'Valid leaked - non-admin could self-validate'
	}
	if _ := rec['Admin'] {
		assert false, 'Admin leaked - privilege escalation'
	}
	if _ := rec['Whatever'] {
		assert false, 'unknown field leaked'
	}
}

fn test_admin_may_set_deceased() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: true
		is_add:   false
		fields:   {
			'LastName':      'Doe'
			'Email.Primary': 'doe@example.com'
			'Deceased':      'true'
		}
	}
	rec := build_record(inp, none, cfg, sample_policy()) or { panic('unexpected error: ${err}') }
	d := rec['Deceased'] or { json2.Any('') }
	assert d is bool
	assert (d as bool) == true
}

fn test_admin_may_set_permission_flags() {
	cfg := base_config('/tmp/users')
	inp := UserInput{
		is_admin: true
		is_add:   false
		fields:   {
			'LastName':      'Boss'
			'Email.Primary': 'boss@example.com'
			'Admin':         'true'
			'Passlist':      'true'
			'Moderated':     'true'
		}
	}
	rec := build_record(inp, none, cfg, sample_policy()) or { panic('unexpected error: ${err}') }
	for key in ['Admin', 'Passlist', 'Moderated'] {
		v := rec[key] or { json2.Any('') }
		assert v is bool, '${key} should be stored as a bool'
		assert (v as bool) == true
	}
}
