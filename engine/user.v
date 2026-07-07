module engine

import os
import x.json2

pub struct User {
pub:
	file string
	data json2.Any
}

pub fn (u User) id() string {
	return os.file_name(u.file).trim_string_right('.json')
}

// record_file is the canonical filename the C uses for a record: the dirent name
// with ".json" stripped (the JSON build does `strstr(name, ".json"); *p = 0`).
// Picture files (<record_file>.picN) and the genmd5 token both hang off this, so
// it must match the C exactly.
pub fn (u User) record_file() string {
	return os.file_name(u.file).all_before('.json')
}

// pic_path is where picture n lives: USERDIR/<record-file>.picN (the C naming).
pub fn (u User) pic_path(user_dir string, n int) string {
	return os.join_path(user_dir, '${u.record_file()}.pic${n}')
}

// has_pic ports the C check_pic: does the user's picture-n file exist?
pub fn (u User) has_pic(user_dir string, n int) bool {
	if u.file.len == 0 {
		return false
	}
	return os.exists(u.pic_path(user_dir, n))
}

// empty_user returns a blank record for rendering the "add user" form.
pub fn empty_user() User {
	return User{
		file: ''
		data: json2.Any(map[string]json2.Any{})
	}
}

pub fn (u User) get(path string) ?json2.Any {
	return json_get(u.data, path)
}

pub fn (u User) get_string(path string) string {
	v := u.get(path) or {
		return ''
	}
	return any_to_string(v)
}

pub fn (u User) get_bool(path string) bool {
	v := u.get(path) or {
		return false
	}
	return any_to_bool(v)
}

pub fn (u User) get_string_array(path string) []string {
	v := u.get(path) or {
		return []string{}
	}
	return any_to_string_array(v)
}

pub fn (u User) is_on(path string) bool {
	v := u.get(path) or {
		return false
	}

	match v {
		bool {
			return v
		}
		string {
			return v.to_lower() in ['true', 'yes', 'on', 'valid']
		}
		[]json2.Any {
			if v.len == 0 {
				return false
			}
			// status is conventionally the last element ([addr, status]); a lone
			// element is only "on" if it is itself an on-token (not e.g. an address).
			status := any_to_string(v[v.len - 1]).to_lower()
			return status in ['on', 'true', 'yes', 'valid']
		}
		else {
			return any_to_bool(v)
		}
	}
}

pub fn (u User) full_name() string {
	first := u.get_string('FirstName')
	last := u.get_string('LastName')
	return '${first} ${last}'.trim_space()
}

pub fn (u User) groups() []string {
	return u.get_string_array('Groups')
}

pub fn (u User) is_in_group(group string) bool {
	for item in u.groups() {
		if item.to_lower() == group.to_lower() {
			return true
		}
	}
	return false
}

// email_primary returns the primary address, or '' if the record has no valid one.
// The Primary field is [address, status]; a record whose address was stripped (e.g.
// ["ON"], or a bare "ON") has NO primary address - "ON" is a status token, never an
// email - so this returns '' rather than the token.
pub fn (u User) email_primary() string {
	v := u.get('Email.Primary') or { return '' }
	addr := match v {
		string {
			v
		}
		[]json2.Any {
			if v.len == 0 { '' } else { any_to_string(v[0]) }
		}
		else {
			''
		}
	}
	return if valid_addr(addr) { addr } else { '' }
}

// primary_email_active returns the primary address when it is present, valid, and not
// explicitly turned OFF. This is what recipient collection should use: no valid
// address -> nothing to send; status OFF -> excluded.
pub fn (u User) primary_email_active() string {
	v := u.get('Email.Primary') or { return '' }
	match v {
		string {
			return if valid_addr(v) { v } else { '' }
		}
		[]json2.Any {
			if v.len == 0 {
				return ''
			}
			addr := any_to_string(v[0])
			if !valid_addr(addr) {
				return ''
			}
			if v.len >= 2 {
				status := any_to_string(v[1]).to_lower()
				if status in ['off', 'no', 'false', '0'] {
					return ''
				}
			}
			return addr
		}
		else {
			return ''
		}
	}
}

pub fn (u User) email_primary_status() string {
	v := u.get('Email.Primary') or {
		return ''
	}

	match v {
		[]json2.Any {
			if v.len < 2 {
				return ''
			}
			return any_to_string(v[1])
		}
		else {
			return ''
		}
	}
}

pub fn (u User) emails_on() []string {
	mut out := []string{}

	primary := u.primary_email_active()
	if primary.len > 0 {
		out << primary
	}

	out << u.email_bucket('On')
	return out
}

pub fn (u User) emails_off() []string {
	return u.email_bucket('Off')
}

// email_bucket collects every address in the named Email sub-list (e.g. "On" or
// "Off"), merging across case variants of the key ("On"/"ON"/"on") so an
// inconsistently-cased record loses no addresses. Secondaries carry no per-address
// status; membership in the On or Off list is what decides ON/OFF.
fn (u User) email_bucket(name string) []string {
	em := u.get('Email') or { return []string{} }
	if em is map[string]json2.Any {
		mut out := []string{}
		for k, v in em {
			if k.to_lower() == name.to_lower() {
				out << any_to_string_array(v)
			}
		}
		return out
	}
	return []string{}
}

pub fn (u User) spouse_email() string {
	return u.get_string('Email.Spouse')
}

pub fn (u User) phone(kind string) string {
	return u.get_string('Phone.${kind}')
}
