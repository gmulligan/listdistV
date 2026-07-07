module engine

import x.json2

fn export_user(data map[string]json2.Any) User {
	return User{
		file: 'x.json'
		data: json2.Any(data)
	}
}

fn test_csv_field_escaping() {
	assert csv_field('plain') == 'plain'
	assert csv_field('a,b') == '"a,b"'
	assert csv_field('has "quote"') == '"has ""quote"""'
	assert csv_field('line\nbreak') == '"line\nbreak"'
}

fn test_export_csv_header_and_row_order() {
	u1 := export_user({
		'LastName':  json2.Any('Mulligan')
		'FirstName': json2.Any('Geoff')
		'Email':     json2.Any({
			'Primary': json2.Any([json2.Any('geoff@mulligan.com'), json2.Any('ON')])
		})
	})
	u2 := export_user({
		'LastName':  json2.Any('Lowery')
		'FirstName': json2.Any('Stephen')
	})
	// row order must match the order passed in (the admin's on-screen order),
	// not be re-sorted
	out := export_csv([u1, u2], base_config('/u'))
	lines := out.split('\r\n')
	assert lines[0].starts_with('LastName,FirstName,')
	assert lines[1].starts_with('Mulligan,Geoff,')
	assert lines[1].contains('geoff@mulligan.com')
	assert lines[2].starts_with('Lowery,Stephen,')
}

fn test_export_csv_escapes_fields_with_commas() {
	u := export_user({
		'LastName': json2.Any('Doe, Jr.')
	})
	out := export_csv([u], base_config('/u'))
	assert out.contains('"Doe, Jr."')
}
