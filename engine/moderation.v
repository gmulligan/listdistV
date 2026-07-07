module engine

import os
import time
import strings
import crypto.md5

// mod_file_path is where a held message lives: <spool>/0MOD~<id> (ports the C's
// 0MOD~ spool naming). The id is a server-generated hex token, never client input.
pub fn mod_file_path(cfg Config, id string) string {
	return os.join_path(cfg.spool_dir, '0MOD~${id}')
}

// hold_for_moderation writes a message to the spool as a held file and returns its
// id (the .moderate action's storage half).
pub fn (ld Listdist) hold_for_moderation(raw string) !string {
	os.mkdir_all(ld.config.spool_dir) or {}
	id := md5.hexhash('${raw.len}:${time.now().unix_nano()}')[..16]
	os.write_file(mod_file_path(ld.config, id), raw)!
	return id
}

// mod_id_from_subject extracts a held-message id from a release/discard subject
// ("... - MODERATED <id>]") and validates it as hex (ports get_mod_file's parse plus
// its no-'/'/no-'..' traversal guard). Returns '' when absent or invalid.
pub fn mod_id_from_subject(subject string) string {
	marker := ' - MODERATED '
	i := subject.index(marker) or { return '' }
	rest := subject[i + marker.len..]
	id := rest.all_before(']').trim_space()
	if !is_hex_id(id) {
		return ''
	}
	return id
}

// moderate_message holds a message and emails the admin a notice from which they can
// release or discard it (the .moderate action). The notice sets Reply-To to the
// -release@ address and embeds the id in the subject, so an admin reply releases it.
pub fn (ld Listdist) moderate_message(raw string, mailer Mailer) ! {
	id := ld.hold_for_moderation(raw)!
	subject := parse_message(raw).subject()
	ld.admin_message(ld.moderation_notice(raw, id, subject), mailer)!
}

fn (ld Listdist) moderation_notice(raw string, id string, orig_subject string) string {
	prefix := ld.config.list_prefix
	domain := ld.config.domain_name
	tag := subject_tag_prefix(ld.config)
	mut b := strings.new_builder(raw.len + 256)
	b.write_string('From: ${prefix}-noreply@${domain}\r\n')
	b.write_string('To: ${ld.config.list_admin}\r\n')
	b.write_string('Date: ${rfc5322_date_now()}\r\n')
	b.write_string('Subject: [${tag} - MODERATED ${id}] ${orig_subject}\r\n')
	b.write_string('Reply-To: ${prefix}-release@${domain}\r\n')
	b.write_string('X-Listdist-Notice: moderated\r\n')
	b.write_string('\r\n')
	b.write_string('A message is held for moderation. Reply to this message to release it, or send to ${prefix}-discard@${domain} to discard it (keep the subject intact).\r\n\r\n')
	b.write_string(raw)
	return b.str()
}

// release_moderated loads a held message by id, re-runs it through the pipeline as an
// admin release (which bypasses the moderation policy), and removes the held file
// (ports the -release@ handler / do_release). The released message keeps its original
// From; admin authority comes from the release, not from the sender.
pub fn (ld Listdist) release_moderated(id string, mailer Mailer) ! {
	if !is_hex_id(id) {
		return error('bad moderation id')
	}
	path := mod_file_path(ld.config, id)
	ld.debug('release_moderated: loading held file ${path}')
	raw := os.read_file(path) or { return error('no held message ${id} at ${path}') }
	// Re-derive the group exactly the way the original inbound routing did (see
	// dispatch_message/handle_inbound): via envelope_recipient, which prefers
	// X-Envelope-To/X-Original-To/Delivered-To over To/Cc. Using list_address
	// (To/Cc only) here would silently fall back to the whole list whenever the
	// message was routed to a group via one of those MTA-added headers rather
	// than a literal To: match - releasing a held group post to everyone.
	recipient := parse_message(raw).envelope_recipient(ld.config.list_prefix)
	group := group_from_list_address(recipient, ld.config.list_prefix)
	plan := ld.plan_post_session(raw, group, '', true) // session_admin -> released
	ld.debug('release_moderated: id=${id} group=${group} decision=${plan.decision} recipients=${plan.recipients.len}')
	if plan.decision == .send {
		ld.deliver_post(plan, raw, mailer)!
		ld.log_it('released ${id} to ${group}: ${plan.recipients.len} recipient(s)')
	} else {
		ld.log_it('release ${id}: not sent (decision=${plan.decision}, reason=${plan.reason})')
	}
	os.rm(path) or { ld.debug('release_moderated: could not remove ${path}: ${err}') }
	ld.debug('release_moderated: done (held file removed)')
}

// HeldMessage summarizes one pending moderation-hold file for display (the
// /moderation admin page), without needing the caller to re-parse the raw
// message itself.
pub struct HeldMessage {
pub:
	id       string
	from     string
	subject  string
	group    string // '' means whole list; NUNTIO shows as the literal group value
	size     int
	held_at  time.Time
}

// list_held_messages scans the spool for pending 0MOD~<id> files and summarizes
// each one (id, from, subject, the group it was originally routed to, size, and
// held-since time from the file's mtime). Ordered oldest-first, so the admin
// sees the longest-waiting message first. A file that fails to parse is still
// listed (with best-effort blank fields) rather than silently dropped - an
// admin should still be able to discard a corrupt hold file from the page.
pub fn (ld Listdist) list_held_messages() []HeldMessage {
	entries := os.ls(ld.config.spool_dir) or { return [] }
	mut out := []HeldMessage{}
	for name in entries {
		if !name.starts_with('0MOD~') {
			continue
		}
		id := name['0MOD~'.len..]
		if !is_hex_id(id) {
			continue
		}
		path := os.join_path(ld.config.spool_dir, name)
		raw := os.read_file(path) or { continue }
		parsed := parse_message(raw)
		recipient := parsed.envelope_recipient(ld.config.list_prefix)
		group := group_from_list_address(recipient, ld.config.list_prefix)
		held_at := os.file_last_mod_unix(path)
		out << HeldMessage{
			id:      id
			from:    parsed.from()
			subject: parsed.subject()
			group:   group
			size:    raw.len
			held_at: time.unix(held_at)
		}
	}
	out.sort(a.held_at.unix() < b.held_at.unix())
	return out
}

// discard_moderated removes a held message by id without sending (ports -discard@).
pub fn (ld Listdist) discard_moderated(id string) ! {
	if !is_hex_id(id) {
		return error('bad moderation id')
	}
	os.rm(mod_file_path(ld.config, id)) or {}
}
