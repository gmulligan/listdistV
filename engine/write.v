module engine

import os
import time
import x.json2

// WritePolicy is the allowlist of fields the generic assembly loop may write.
// It is supplied by the app (which owns its form/schema) so the engine stays
// schema-agnostic. This replaces the old blocklist: a field is written only if
// it is explicitly permitted for the acting role, so unknown or privileged keys
// (Valid, Admin, ...) can never be injected via a crafted request.
pub struct WritePolicy {
pub:
	owner_fields []string // dotted paths any record owner may set
	admin_fields []string // dotted paths only an admin may set
}

// allows reports whether `path` may be written by this actor.
pub fn (p WritePolicy) allows(path string, is_admin bool) bool {
	if path in p.owner_fields {
		return true
	}
	if is_admin && path in p.admin_fields {
		return true
	}
	return false
}

// UserInput is the normalized form input the write path needs. It is
// deliberately decoupled from veb so the record-building logic below can be
// unit tested. `fields` holds every raw form field (name -> value) exactly as
// the C `cgiFormEntries` loop saw them, including dotted names like
// `Address.City`. `groups` holds the selected group names (the veb app collects
// these from uniquely-named checkboxes, since veb's form map is single-valued).
pub struct UserInput {
pub:
	is_admin bool
	is_add   bool
	fields   map[string]string
	groups   []string
}

// WriteResult reports what happened so the caller can refresh state and log,
// mirroring the tail of the C update_user (filename can change on add/rename).
pub struct WriteResult {
pub:
	filename string // stem, no directory, no .json
	primary  string // primary email, for logging
}

// build_record assembles a brand new user record from the submitted form,
// mirroring update_user(): it does NOT edit the old record in place. The old
// record is consulted only to (a) keep an unchanged password, (b) preserve the
// Valid flag, and (c) preserve admin-locked group memberships for non-admins.
pub fn build_record(inp UserInput, old ?User, cfg Config, policy WritePolicy) !map[string]json2.Any {
	lastname := form_val(inp, 'LastName').trim_space()
	if lastname.len == 0 {
		return error('Lastname cannot be blank')
	}

	// --- primary email ---
	mut primary := form_val(inp, 'Email.Primary').trim_space().to_lower()
	if primary.len > 0 && (primary.len < 5 || !valid_email(primary)) {
		primary = ''
	}
	if !inp.is_admin && primary.len == 0 {
		return error('Valid Primary email required')
	}
	primary_on := !checkbox(inp, 'Email.Primary.Off')

	// --- password (plaintext, matching the current C store) ---
	pass := form_val(inp, 'pass').trim_space()
	pass1 := form_val(inp, 'pass1').trim_space()
	if (!inp.is_admin && inp.is_add && pass.len < 6) || (pass.len > 0 && pass.len < 6) {
		return error('Password must be at least 6 characters')
	}
	if !inp.is_admin && pass != pass1 {
		return error('Passwords do not match')
	}
	mut final_pass := pass
	if final_pass.len == 0 {
		// keep the stored password (already bcrypt, or legacy plaintext that
		// gets upgraded on next login)
		if o := old {
			final_pass = o.get_string('Password')
		}
	} else {
		// store per HASHPASS: bcrypt-hash (default) or, if explicitly turned off,
		// plaintext as-is - see store_password for why that's a deliberate tradeoff.
		final_pass = store_password(cfg, final_pass)!
	}

	// --- additional emails Email2/Email3 (+ Email2SEND/Email3SEND radios) ---
	mut emails_on := []json2.Any{}
	mut emails_off := []json2.Any{}
	for n in 2 .. 10 {
		raw := form_val(inp, 'Email${n}').trim_space().to_lower()
		if raw.len == 0 {
			continue
		}
		if raw.len < 5 || !valid_email(raw) {
			return error('Invalid secondary email address - ${raw}')
		}
		send := form_val(inp, 'Email${n}SEND').to_lower() != 'false'
		if send {
			emails_on << json2.Any(raw)
		} else {
			emails_off << json2.Any(raw)
		}
	}

	// --- squadron email radio (true/false, stored as bool) ---
	sq_raw := form_val(inp, 'Email.Squadron').to_lower()
	mut email_squadron := -1
	if sq_raw.len > 0 {
		email_squadron = if sq_raw.starts_with('false') || sq_raw.starts_with('no') {
			0
		} else {
			1
		}
	}

	// --- spouse email ---
	mut spouse_email := form_val(inp, 'Email.Spouse').trim_space().to_lower()
	if spouse_email.len > 0 && (spouse_email.len < 5 || !valid_email(spouse_email)) {
		return error('Invalid spouse email address - ${spouse_email}')
	}

	// --- assemble the Email sub-object ---
	mut email_obj := map[string]json2.Any{}
	email_obj['Primary'] = json2.Any([json2.Any(primary), json2.Any(if primary_on {
		'ON'
	} else {
		'OFF'
	})])
	if email_squadron >= 0 {
		email_obj['Squadron'] = json2.Any(email_squadron == 1)
	}
	if emails_on.len > 0 {
		email_obj['On'] = json2.Any(emails_on)
	}
	if emails_off.len > 0 {
		email_obj['Off'] = json2.Any(emails_off)
	}
	if spouse_email.len > 0 {
		email_obj['Spouse'] = json2.Any(spouse_email)
	}

	// --- start the record ---
	mut rec := map[string]json2.Any{}
	rec['LastName'] = json2.Any(lastname)
	rec['Email'] = json2.Any(email_obj)
	rec['Password'] = json2.Any(final_pass)

	// --- generic pass over remaining form fields (dotted names -> nested) ---
	// Allowlist: only fields the policy permits for this actor are written.
	// Everything else (unknown keys, or admin-only fields submitted by a
	// non-admin) is dropped, closing the field-injection hole.
	for name, value in inp.fields {
		if skip_field(name) {
			continue
		}
		if !policy.allows(name, inp.is_admin) {
			continue
		}
		v := value.trim_space()
		if v.len == 0 {
			continue
		}
		if name.starts_with('Phone') {
			set_path(mut rec, name, fix_phone(v))
		} else {
			set_path(mut rec, name, v)
		}
	}

	// --- groups (admin-gated) ---
	mut groups := []json2.Any{}
	mut seen := map[string]bool{}
	for g in inp.groups {
		name := g.trim_space()
		if name.len == 0 || name.to_lower() in seen {
			continue
		}
		if gc := cfg.group_by_name(name) {
			if gc.admin_only && !inp.is_admin {
				continue
			}
		}
		groups << json2.Any(name)
		seen[name.to_lower()] = true
	}
	// preserve admin-locked memberships for a non-admin update
	if !inp.is_admin && !inp.is_add {
		if o := old {
			for g in cfg.groups {
				if g.admin_only && g.name.len > 0 && o.is_in_group(g.name)
					&& g.name.to_lower() !in seen {
					groups << json2.Any(g.name)
					seen[g.name.to_lower()] = true
				}
			}
		}
	}
	if groups.len > 0 {
		rec['Groups'] = json2.Any(groups)
	}

	// --- Valid flag ---
	if !inp.is_add {
		if o := old {
			valid := o.get_string('Valid')
			if valid.len > 0 {
				rec['Valid'] = json2.Any(valid)
			}
		}
	} else if inp.is_admin {
		rec['Valid'] = json2.Any('Valid')
	}

	return rec
}

// filename_for reproduces the C add/rename naming: "{Last}{First}-{epoch}" with
// every character that is not alphanumeric or '-' stripped.
pub fn filename_for(lastname string, firstname string) string {
	raw := '${lastname}${firstname}-${time.now().unix()}'
	mut b := []u8{}
	for c in raw {
		if (c >= `0` && c <= `9`) || (c >= `A` && c <= `Z`) || (c >= `a` && c <= `z`)
			|| c == `-` {
			b << c
		}
	}
	return b.bytestr()
}

// write_record stamps LastUpdate and writes the record to
// {user_dir}/{filename}.json. Unlike the C (open O_TRUNC + flock), this writes a
// temp file and atomically renames it into place, so a concurrent reader never
// sees a half-written file.
pub fn write_record(cfg Config, filename string, data map[string]json2.Any) ! {
	if filename.len == 0 {
		return error('cannot save: empty filename')
	}
	mut rec := data.clone()
	rec['LastUpdate'] = json2.Any(time.now().format_ss())
	write_json(cfg, filename, rec)!
}

// write_json encodes and atomically writes a record without touching LastUpdate.
fn write_json(cfg Config, filename string, data map[string]json2.Any) ! {
	text := json2.encode[json2.Any](json2.Any(data), prettify: true)
	path := os.join_path(cfg.user_dir, '${filename}.json')
	tmp := '${path}.tmp.${os.getpid()}'
	os.write_file(tmp, text)!
	os.mv(tmp, path)!
}

// set_user_password rewrites just the Password field, preserving everything
// else and NOT bumping LastUpdate. Used for the transparent legacy->bcrypt
// upgrade on first login.
pub fn set_user_password(cfg Config, user User, password_hash string) ! {
	if user.id().len == 0 {
		return error('cannot set password: no record')
	}
	mut data := map[string]json2.Any{}
	if user.data is map[string]json2.Any {
		data = user.data.clone()
	}
	data['Password'] = json2.Any(password_hash)
	write_json(cfg, user.id(), data)!
}

// delete_record removes {user_dir}/{filename}.json.
pub fn delete_record(cfg Config, filename string) ! {
	if filename.len == 0 {
		return error('cannot delete: empty filename')
	}
	path := os.join_path(cfg.user_dir, '${filename}.json')
	os.rm(path)!
}

// fix_phone ports the C normalizer: strips a leading US country code and any
// non-digits, and if exactly 10 digits remain, formats them as xxx.xxx.xxxx.
// Anything else (including "+<intl>") is returned trimmed, unchanged in shape.
pub fn fix_phone(phone string) string {
	p := phone.trim_space()
	if p.len == 0 {
		return p
	}
	// leave a non-US international number as-is
	if p.starts_with('+') && !p.starts_with('+1') {
		return p
	}
	mut rest := p
	if p.starts_with('+1') {
		rest = if p.len > 2 && p[2] == ` ` { p[3..] } else { p[2..] }
	} else if p.starts_with('1') {
		rest = p[1..]
	}
	mut digits := []u8{}
	for c in rest {
		if c >= `0` && c <= `9` {
			digits << c
		}
	}
	d := digits.bytestr()
	if d.len == 10 {
		return '${d[0..3]}.${d[3..6]}.${d[6..10]}'
	}
	return d
}

// valid_email approximates the C VALID_EMAIL regex: a non-empty local part of
// [A-Za-z0-9] runs joined by single [.+_-], one '@', a domain of [A-Za-z0-9-]
// labels, and a final alphabetic TLD of length >= 2.
pub fn valid_email(email string) bool {
	at := email.index('@') or { return false }
	if email.last_index('@') or { -1 } != at {
		return false // exactly one '@'
	}
	local := email[..at]
	domain := email[at + 1..]
	if !valid_local(local) || domain.len == 0 {
		return false
	}
	labels := domain.split('.')
	if labels.len < 2 {
		return false
	}
	for i, label in labels {
		if label.len == 0 {
			return false
		}
		if i < labels.len - 1 {
			if !all_of(label, fn (c u8) bool {
				return is_alnum(c) || c == `-`
			}) {
				return false
			}
		} else {
			// TLD: >= 2 alphabetic
			if label.len < 2 || !all_of(label, fn (c u8) bool { return is_alpha(c) }) {
				return false
			}
		}
	}
	return true
}

// ---- helpers ----

fn form_val(inp UserInput, name string) string {
	return inp.fields[name] or { '' }
}

fn checkbox(inp UserInput, name string) bool {
	v := inp.fields[name] or { return false }
	return v.to_lower() in ['on', 'true', 'yes', '1', 'checked']
}

fn skip_field(name string) bool {
	l := name.to_lower()
	if l in ['id', 'md5', 'lastname', 'pass', 'pass1', 'submit', 'pic1', 'pic2', 'pic1rm',
		'pic2rm', 'group', 'groups'] {
		return true
	}
	if name.starts_with('Email') {
		return true
	}
	if l.starts_with('ig_') {
		return true
	}
	return false
}

// set_path walks a dotted path, creating intermediate objects, and sets the leaf
// to a bool ("true"/"false"), null ("nil"/"null"), or string, matching the
// scalar branch of the C build_json.
fn set_path(mut root map[string]json2.Any, path string, value string) {
	parts := path.split('.')
	if parts.len == 0 {
		return
	}
	set_nested(mut root, parts, leaf_value(value))
}

fn set_nested(mut m map[string]json2.Any, parts []string, leaf json2.Any) {
	key := parts[0]
	if parts.len == 1 {
		m[key] = leaf
		return
	}
	mut child := map[string]json2.Any{}
	if existing := m[key] {
		if existing is map[string]json2.Any {
			child = existing.clone()
		}
	}
	set_nested(mut child, parts[1..], leaf)
	m[key] = json2.Any(child)
}

fn leaf_value(value string) json2.Any {
	l := value.to_lower()
	return match l {
		'true' { json2.Any(true) }
		'false' { json2.Any(false) }
		'nil', 'null' { json2.Any(json2.null) }
		else { json2.Any(value) }
	}
}

fn valid_local(local string) bool {
	if local.len == 0 {
		return false
	}
	mut prev_sep := true // must start with an alnum run
	for c in local {
		if is_alnum(c) {
			prev_sep = false
		} else if c == `.` || c == `+` || c == `_` || c == `-` {
			if prev_sep {
				return false // no leading/doubled separators
			}
			prev_sep = true
		} else {
			return false
		}
	}
	return !prev_sep // must not end on a separator
}

fn is_alpha(c u8) bool {
	return (c >= `A` && c <= `Z`) || (c >= `a` && c <= `z`)
}

fn is_alnum(c u8) bool {
	return is_alpha(c) || (c >= `0` && c <= `9`)
}

fn all_of(s string, pred fn (u8) bool) bool {
	for c in s {
		if !pred(c) {
			return false
		}
	}
	return true
}
