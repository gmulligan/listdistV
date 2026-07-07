module engine

import x.json2

// all_group is the magic group name that force-distributes to everyone (the C
// tALLSTRING). It is spelled "NUNTIO", and unlike a normal list post it reaches
// every valid user's entire address set (primary + On + Off), including users who
// have turned their subscription OFF. It is admin-only (enforced in plan_post).
pub const all_group = 'NUNTIO'

// RecipientResult is the outcome of resolving who should receive a post, plus the
// sender-related flags the C get_recipients returns.
pub struct RecipientResult {
pub:
	recipients []string
	from_ok    bool // sender is a valid poster (member of the target group)
	passlist   bool // sender's record has Passlist set
	moderated  bool // sender's record has Moderated set
}

pub fn (r RecipientResult) count() int {
	return r.recipients.len
}

// resolve_recipients ports the C get_recipients. `group` is the target group
// (case-insensitive), '' for the whole list, or 'ALL' for everyone's every
// non-spouse address. `from` is the sender's bare address. Only records with
// Valid == "valid" are considered.
//
// Modes:
//   ALL          -> every valid user's primary+on+off addresses
//   '' (list)    -> every valid user's primary (if ON) and on-addresses
//   named group  -> as list, but only for members (Groups membership or a
//                   field-group match, e.g. Squadron == group)
//
// Recipients are de-duplicated case-insensitively (the C did not dedup; this
// avoids sending a member two copies).
pub fn resolve_recipients(store UserStore, cfg Config, group string, from string) RecipientResult {
	g := group.trim_space()
	is_all := g.to_lower() == all_group.to_lower()
	has_group := g.len > 0 && !is_all
	from_l := from.trim_space().to_lower()

	mut recips := []string{}
	mut from_ok := false
	mut passlist := false
	mut moderated := false

	for user in store.users {
		if user.get_string('Valid').to_lower() != 'valid' {
			continue
		}

		all_emails := user_all_emails(user)
		member := !has_group || user.is_in_group(g) || is_in_field_group(cfg, user, g)

		// sender check: does `from` belong to this record?
		if from_l.len > 0 {
			for e in all_emails {
				if e.to_lower() == from_l {
					from_ok = if has_group { member } else { true }
					if user.is_on('Passlist') {
						passlist = true
					}
					if user.is_on('Moderated') {
						moderated = true
					}
					break
				}
			}
		}

		// recipient collection (validate: skip status tokens / malformed records,
		// naming the record so bad data can be found and fixed)
		mut candidates := []string{}
		if is_all {
			candidates << all_emails
		} else if member {
			p := user.primary_email_active()
			if p.len > 0 {
				candidates << p
			}
			candidates << user.emails_on()
		}
		for c in candidates {
			if valid_addr(c) {
				recips << c
			} else if c.trim_space().len > 0 {
				cfg_debug(cfg, 'skipping bad address "${c}" in record ${user.id()}')
			}
		}
	}

	cfg_debug(cfg, 'fromok = ${from_ok}')
	cfg_debug(cfg, 'passlist = ${passlist}')
	cfg_debug(cfg, 'moderated = ${moderated}')
	cfg_debug(cfg, 'recip count = ${dedup_ci(recips).len}')
	return RecipientResult{
		recipients: dedup_ci(recips)
		from_ok:    from_ok
		passlist:   passlist
		moderated:  moderated
	}
}

// user_all_emails returns a user's primary + on + off addresses (the C
// tEMAIL_ALL: everything except the spouse address).
fn user_all_emails(user User) []string {
	mut out := []string{}
	p := user.email_primary()
	if p.len > 0 {
		out << p
	}
	out << user.emails_on()
	out << user.emails_off()
	return out
}

// is_known_group reports whether `group` is a valid post target: either a
// configured GROUPS entry, or a value that actually appears in some user's
// field-group (e.g. a Squadron code like "CS21"), regardless of that user's
// current Valid/address state. A name that matches neither is unknown - almost
// always a typo in the recipient address or a --group argument - and should be
// reported as bad_group rather than silently falling through to "no valid
// recipients", which reads the same as a real (but currently empty) group.
pub fn is_known_group(store UserStore, cfg Config, group string) bool {
	if cfg.is_configured_group(group) {
		return true
	}
	for user in store.users {
		if is_in_field_group(cfg, user, group) {
			return true
		}
	}
	return false
}

// is_in_field_group ports is_infieldgroup: for each (G)-marked field, the user is
// "in" the group whose name equals that field's value (e.g. a user with
// Squadron == "CS21" is in group "CS21").
fn is_in_field_group(cfg Config, user User, group string) bool {
	if group.len == 0 {
		return false
	}
	for field in cfg.field_groups {
		v := user_field_ci(user, field)
		if v.len > 0 && v.to_lower() == group.to_lower() {
			return true
		}
	}
	return false
}

// user_field_ci reads a (possibly dotted) field from a record with
// case-insensitive key matching, since config field names (e.g. "squadron") may
// differ in case from the record's JSON keys (e.g. "Squadron").
fn user_field_ci(user User, field string) string {
	mut cur := user.data
	for seg in field.split('.') {
		m := cur.as_map()
		mut next := ?json2.Any(none)
		for k, v in m {
			if k.to_lower() == seg.to_lower() {
				next = v
				break
			}
		}
		cur = next or { return '' }
	}
	return any_to_string(cur)
}

// dedup_ci removes case-insensitive duplicate addresses, preserving order and the
// first-seen spelling.
fn dedup_ci(list []string) []string {
	mut out := []string{}
	mut seen := map[string]bool{}
	for raw in list {
		e := raw.trim_space()
		if e.len == 0 {
			continue
		}
		key := e.to_lower()
		if key in seen {
			continue
		}
		seen[key] = true
		out << e
	}
	return out
}
