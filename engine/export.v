module engine

import strings

// export_csv renders a CSV of the given users - this is the GENLIST feature: an
// admin picks a set of members (in whatever order the /users page is currently
// sorted/selected in) and exports them here. Columns mirror what's shown in the
// member list plus every email address and BadEmails, so the file is useful for
// a mailing or roster without a second lookup. Values are CSV-escaped per RFC
// 4180. Row order is exactly the order `users` is passed in - callers that want
// the admin's on-screen (sorted, then checkbox-selected) order should pass users
// in that order rather than re-sorting here.
pub fn export_csv(users []User, cfg Config) string {
	mut b := strings.new_builder(256 + users.len * 128)
	header := ['LastName', 'FirstName', 'NickName', 'SpouseName', 'PrimaryEmail', 'PrimaryActive',
		'SecondaryEmails', 'SpouseEmail', 'Squadron', 'City', 'State', 'Zip', 'PhoneHome',
		'PhoneMobile', 'PhoneBusiness', 'Company', 'BDate', 'Groups', 'Deceased', 'BadEmails',
		'Valid']
	b.write_string(csv_row(header))
	for u in users {
		row := [
			u.get_string('LastName'),
			u.get_string('FirstName'),
			u.get_string('NickName'),
			u.get_string('SpouseName'),
			u.email_primary(),
			if u.is_on('Email.Primary') { 'yes' } else { 'no' },
			u.email_bucket('On').join(';'),
			u.spouse_email(),
			u.get_string('Squadron'),
			u.get_string('Address.City'),
			u.get_string('Address.State'),
			u.get_string('Address.Zip'),
			u.phone('Home'),
			u.phone('Mobile'),
			u.phone('Business'),
			u.get_string('Company'),
			u.get_string('BDate'),
			u.groups().join(';'),
			if u.get_bool('Deceased') { 'yes' } else { 'no' },
			u.get_string('BadEmails'),
			u.get_string('Valid'),
		]
		b.write_string(csv_row(row))
	}
	return b.str()
}

fn csv_row(fields []string) string {
	mut out := []string{}
	for f in fields {
		out << csv_field(f)
	}
	return out.join(',') + '\r\n'
}

// csv_field quotes a field per RFC 4180 whenever it contains a comma, quote, or
// newline; an embedded quote is doubled.
fn csv_field(s string) string {
	if s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r') {
		return '"' + s.replace('"', '""') + '"'
	}
	return s
}
