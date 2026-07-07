module engine

import os
import x.json2

pub struct UserStore {
pub:
	user_dir string
pub mut:
	users       []User
	diagnostics []string
}

pub fn load_user_store(user_dir string) !UserStore {
	mut diag := []string{}
	users := load_users(user_dir, mut diag)!
	return UserStore{
		user_dir:    user_dir
		users:       users
		diagnostics: diag
	}
}

pub fn (s UserStore) count() int {
	return s.users.len
}

pub fn (s UserStore) sorted_users(sortfield string, sortdown bool) []User {
	mut users := s.users.clone()
	field := normalize_sort_field(sortfield)
	users.sort_with_compare(fn [field, sortdown] (a &User, b &User) int {
		mut result := compare_users_by_field(a, b, field)
		if sortdown {
			result = -result
		}
		return result
	})
	return users
}

pub fn (s UserStore) find_by_id(id string) ?User {
	for user in s.users {
		if user.id() == id {
			return user
		}
	}
	return none
}

// reload re-reads every user file from disk, replacing the in-memory slice. It
// is called after a write/delete so subsequent requests see the change. Readers
// snapshot the slice (sorted_users clones; find_by_id binds it at loop entry),
// so an in-flight read stays valid across a reload. Concurrent *writers* must
// still be serialized by the caller.
pub fn (mut s UserStore) reload() ! {
	mut diag := []string{}
	s.users = load_users(s.user_dir, mut diag)!
	s.diagnostics = diag
}

// find_by_primary_email returns the user whose primary address matches (used at
// login). Comparison is case-insensitive.
pub fn (s UserStore) find_by_primary_email(email string) ?User {
	target := email.trim_space().to_lower()
	if target.len == 0 {
		return none
	}
	for user in s.users {
		if user.email_primary().to_lower() == target {
			return user
		}
	}
	return none
}

// primary_email_exists mirrors the C add-time duplicate check, which rejects a
// new record whose email already appears as another record's PRIMARY address.
pub fn (s UserStore) primary_email_exists(email string) bool {
	target := email.trim_space().to_lower()
	if target.len == 0 {
		return false
	}
	for user in s.users {
		if user.email_primary().to_lower() == target {
			return true
		}
	}
	return false
}

fn normalize_sort_field(sortfield string) string {
	f := sortfield.trim_space()
	if f == '' {
		return 'LastName'
	}
	if f.to_lower() == 'lastname' {
		return 'LastName'
	}
	if f.to_lower() == 'firstname' {
		return 'FirstName'
	}
	if f.to_lower() == 'address.state' {
		return 'Address.State'
	}
	if f.to_lower() == 'squadron' {
		return 'Squadron'
	}
	if f.to_lower() == 'deceased' {
		return 'Deceased'
	}
	return f
}

fn compare_users_by_field(a &User, b &User, field string) int {
	av := a.get_string(field).to_lower()
	bv := b.get_string(field).to_lower()

	if av < bv {
		return -1
	}
	if av > bv {
		return 1
	}

	alast := a.get_string('LastName').to_lower()
	blast := b.get_string('LastName').to_lower()
	if alast < blast {
		return -1
	}
	if alast > blast {
		return 1
	}

	afirst := a.get_string('FirstName').to_lower()
	bfirst := b.get_string('FirstName').to_lower()
	if afirst < bfirst {
		return -1
	}
	if afirst > bfirst {
		return 1
	}

	aid := a.id()
	bid := b.id()
	if aid < bid {
		return -1
	}
	if aid > bid {
		return 1
	}
	return 0
}

fn load_users(user_dir string, mut diag []string) ![]User {
	if !os.exists(user_dir) {
		return error('directory does not exist: ${user_dir}')
	}

	if !os.is_dir(user_dir) {
		return error('not a directory: ${user_dir}')
	}

	files := os.ls(user_dir)!
	mut users := []User{}
	mut bad := 0
	mut json_count := 0
	diag << 'dir=${user_dir} entries=${files.len}'

	for file in files {
		if !file.ends_with('.json') {
			continue
		}
		json_count++

		path := os.join_path(user_dir, file)

		user := read_user(path) or {
			bad++
			reason := if !os.exists(path) {
				'does not exist at read time (being rewritten? symlink target gone?)'
			} else {
				err.msg()
			}
			diag << 'FAIL ${file}: ${reason}'
			eprintln('FAIL ${file}: ${reason}')
			continue
		}

		users << user
	}

	diag << 'json_files=${json_count} loaded=${users.len} failed=${bad}'
	if bad > 0 {
		eprintln('Warning: ${bad} JSON file(s) failed to load')
	}

	return users
}

fn read_user(path string) !User {
	text := os.read_file(path)!
	data := json2.decode[json2.Any](text)!

	return User{
		file: path
		data: data
	}
}
