module engine

import os
import x.json2

// ----- find_duplicate_keys (raw text) -----

fn test_find_duplicate_keys_top_level() {
	raw := '{"LastName":"Lowery","Valid":"VALID","LastUpdate":"Mon","LastUpdate":"Apr 24"}'
	dups := find_duplicate_keys(raw)
	assert dups == ['LastUpdate']
}

fn test_find_duplicate_keys_scoped_per_object() {
	// "City" repeated inside Address is a duplicate; "City" also appearing once
	// at the top level is a different scope and must not be flagged.
	raw := '{"City":"top","Address":{"City":"a","State":"b","City":"c"}}'
	dups := find_duplicate_keys(raw)
	assert dups == ['City']
}

fn test_find_duplicate_keys_none() {
	raw := '{"LastName":"Mulligan","Email":{"Primary":["a@b.com","ON"]},"Groups":["A","B"]}'
	assert find_duplicate_keys(raw).len == 0
}

fn test_find_duplicate_keys_ignores_colons_inside_string_values() {
	// a colon inside a string value must never be mistaken for a key marker
	raw := '{"Note":"Time: 10:00, see you: there","Note2":"x"}'
	assert find_duplicate_keys(raw).len == 0
}

fn test_find_duplicate_keys_handles_escaped_quotes() {
	raw := '{"Note":"she said \\"hi\\"","Note":"dup"}'
	assert find_duplicate_keys(raw) == ['Note']
}

// ----- is_placeholder_primary / clean_user_data -----

fn test_placeholder_primary_detected_and_removed() {
	data := {
		'LastName':  json2.Any('Lowery')
		'FirstName': json2.Any('Stephen')
		'Email':     json2.Any({
			'Primary': json2.Any([json2.Any('ON')])
		})
	}
	cleaned, placeholder, _ := clean_user_data(data)
	assert placeholder == true
	email := cleaned['Email'] or { panic('Email missing') }
	if email is map[string]json2.Any {
		assert 'Primary' !in email
	} else {
		panic('Email not a map')
	}
}

fn test_real_primary_address_not_touched() {
	data := {
		'LastName':  json2.Any('Mulligan')
		'FirstName': json2.Any('Geoff')
		'Email':     json2.Any({
			'Primary': json2.Any([json2.Any('geoff@mulligan.com'), json2.Any('ON')])
		})
	}
	cleaned, placeholder, _ := clean_user_data(data)
	assert placeholder == false
	email := cleaned['Email'] or { panic('Email missing') }
	if email is map[string]json2.Any {
		primary := email['Primary'] or { panic('Primary missing') }
		if primary is []json2.Any {
			assert any_to_string(primary[0]) == 'geoff@mulligan.com'
		} else {
			panic('Primary not an array')
		}
	} else {
		panic('Email not a map')
	}
}

fn test_bare_placeholder_primary_string() {
	data := {
		'Email': json2.Any({
			'Primary': json2.Any('OFF')
		})
	}
	_, placeholder, _ := clean_user_data(data)
	assert placeholder == true
}

// ----- Groups de-dup -----

fn test_duplicate_groups_deduped_case_insensitive() {
	data := {
		'Groups': json2.Any([json2.Any('COFFEE'), json2.Any('Coffee'), json2.Any('WDC')])
	}
	cleaned, _, dups := clean_user_data(data)
	assert dups == ['Coffee']
	groups := cleaned['Groups'] or { panic('Groups missing') }
	if groups is []json2.Any {
		assert groups.map(any_to_string(it)) == ['COFFEE', 'WDC']
	} else {
		panic('Groups not an array')
	}
}

fn test_no_duplicate_groups_is_a_no_op() {
	data := {
		'Groups': json2.Any([json2.Any('COFFEE'), json2.Any('WDC')])
	}
	_, _, dups := clean_user_data(data)
	assert dups.len == 0
}

// ----- run_cleanup end-to-end -----

fn cleanup_ld(dir string) Listdist {
	return Listdist{
		config: Config{
			...base_config(dir)
			user_dir: dir
		}
	}
}

fn test_run_cleanup_dry_run_does_not_modify_files() {
	dir := os.join_path(os.temp_dir(), 'ld_cleanup_dry_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, 'Lowery.json')
	original := '{"LastName":"Lowery","FirstName":"Stephen","Email":{"Primary":["ON"]},"LastUpdate":"a","LastUpdate":"b"}'
	os.write_file(path, original) or { panic(err) }

	ld := cleanup_ld(dir)
	report := ld.run_cleanup(false) or { panic(err) }

	assert report.len == 1
	assert report[0].file == 'Lowery'
	assert report[0].duplicate_keys == ['LastUpdate']
	assert report[0].placeholder_primary == true
	assert report[0].missing_name == false

	// dry run: file on disk must be byte-for-byte unchanged
	assert os.read_file(path) or { panic(err) } == original
}

fn test_run_cleanup_fix_rewrites_and_reports_the_same_issues() {
	dir := os.join_path(os.temp_dir(), 'ld_cleanup_fix_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, 'Lowery.json')
	os.write_file(path, '{"LastName":"Lowery","FirstName":"Stephen","Email":{"Primary":["ON"]},"LastUpdate":"a","LastUpdate":"b"}') or {
		panic(err)
	}

	ld := cleanup_ld(dir)
	report := ld.run_cleanup(true) or { panic(err) }
	assert report[0].duplicate_keys == ['LastUpdate']
	assert report[0].placeholder_primary == true

	// re-read and verify the fix actually landed: no duplicate keys, no Primary
	fixed_raw := os.read_file(path) or { panic(err) }
	assert find_duplicate_keys(fixed_raw).len == 0
	fixed := json2.decode[json2.Any](fixed_raw) or { panic(err) }
	if fixed is map[string]json2.Any {
		email := fixed['Email'] or { panic('Email missing') }
		if email is map[string]json2.Any {
			assert 'Primary' !in email
		}
	}
}

fn test_run_cleanup_clean_file_reports_no_issues() {
	dir := os.join_path(os.temp_dir(), 'ld_cleanup_clean_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, 'Mulligan.json')
	original := '{"LastName":"Mulligan","FirstName":"Geoff","Email":{"Primary":["geoff@mulligan.com","ON"]}}'
	os.write_file(path, original) or { panic(err) }

	ld := cleanup_ld(dir)
	report := ld.run_cleanup(true) or { panic(err) }
	assert report.len == 1
	assert !report[0].has_issues()
	// nothing to fix -> file must be untouched, not just "logically equivalent"
	assert os.read_file(path) or { panic(err) } == original
}

fn test_run_cleanup_reports_missing_name_without_guessing() {
	dir := os.join_path(os.temp_dir(), 'ld_cleanup_noname_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, 'Nobody.json')
	os.write_file(path, '{"LastName":"","Email":{}}') or { panic(err) }

	ld := cleanup_ld(dir)
	report := ld.run_cleanup(true) or { panic(err) }
	assert report[0].missing_name == true
}

fn test_run_cleanup_reports_parse_error_for_corrupt_file() {
	dir := os.join_path(os.temp_dir(), 'ld_cleanup_corrupt_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	os.write_file(os.join_path(dir, 'Broken.json'), '{not valid json') or { panic(err) }

	ld := cleanup_ld(dir)
	report := ld.run_cleanup(true) or { panic(err) }
	assert report.len == 1
	assert report[0].parse_error.len > 0
	assert report[0].has_issues()
}
