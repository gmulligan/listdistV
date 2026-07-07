module engine

import strings

// InboundAction classifies an inbound envelope recipient/message before any
// action is taken on it - a pure decision, kept separate from handle_inbound
// (which actually acts on that decision) so the routing logic is testable
// without sending mail or touching the moderation spool.
pub enum InboundAction {
	post               // a normal list/group post
	send_group_list    // -groups@: reply with the configured group names
	notify_bounce      // -bounces@: forward the bounce to the admin
	drop_noreply       // -noreply@, or a bounce of one of our own notices
	notify_unsubscribe // -unsubscribe@ / -unsubscribe-<group>@
	drop_auto          // auto-generated mail (DSN, vacation reply, ...) to a post address
	bad_to             // recipient doesn't belong to this list at all
}

// recipient_suffix strips the list prefix off `addr` (an address, optionally
// with a display name, e.g. from a To:/envelope header), lowercased, so
// callers can match on what follows it ("-bounces@...", "@...", ...).
// Returns '' if `addr` doesn't belong to this list at all.
pub fn recipient_suffix(cfg Config, addr string) string {
	email := extract_address(addr)
	prefix := cfg.list_prefix.to_lower()
	if !email.starts_with(prefix) {
		return ''
	}
	return email[prefix.len..]
}

// is_our_notice reports whether `raw`'s headers (not body) carry the
// X-Listdist-Notice loop-breaker marker this app stamps on the notices it
// sends (moderation holds, bounce/unsubscribe forwards, ...), so a bounce of
// one of our own notices can be dropped instead of re-notified forever.
pub fn is_our_notice(raw string) bool {
	header := raw.all_before('\r\n\r\n')
	for line in header.split_into_lines() {
		if line.to_lower().starts_with('x-listdist-notice:') {
			return true
		}
	}
	return false
}

// is_auto_generated reports whether `raw` looks machine-generated (a bounce/DSN,
// an out-of-office, or similar auto-reply) rather than an actual human post -
// via a null Return-Path, a Mailer-Daemon From, or an Auto-Submitted header
// that isn't explicitly "no".
pub fn is_auto_generated(raw string) bool {
	header := raw.all_before('\r\n\r\n')
	for line in header.split_into_lines() {
		l := line.to_lower()
		if l.starts_with('return-path:') && l.contains('<>') {
			return true
		}
		if l.starts_with('from:') && l.contains('mailer-daemon') {
			return true
		}
		if l.starts_with('auto-submitted:') {
			val := l.all_after('auto-submitted:').trim_space()
			if val.len > 0 && val != 'no' {
				return true
			}
		}
	}
	return false
}

// inbound_action classifies an inbound message purely from its envelope
// recipient and headers - no side effects, no config beyond list_prefix, so
// it's cheap to log and to unit test. handle_inbound acts on the result.
pub fn inbound_action(cfg Config, raw string, recipient string) InboundAction {
	suffix := recipient_suffix(cfg, recipient)
	if suffix.len == 0 {
		return .bad_to
	}
	tag := if suffix.starts_with('-') { suffix[1..].all_before('@') } else { '' }
	match true {
		tag == 'bounces' {
			if is_our_notice(raw) {
				return .drop_noreply
			}
			return .notify_bounce
		}
		tag == 'noreply' {
			return .drop_noreply
		}
		tag == 'groups' {
			return .send_group_list
		}
		tag == 'unsubscribe' || tag.starts_with('unsubscribe-') {
			return .notify_unsubscribe
		}
		else {}
	}
	if is_auto_generated(raw) {
		return .drop_auto
	}
	return .post
}

// compose_admin_notice builds a raw notice email (headers + original message)
// to LISTADMIN about an operational event (a bounce, an unsubscribe request
// sent to the wrong place, an SRS envelope-fault, ...), tagged with
// X-Listdist-Notice so a bounce of the notice itself gets dropped rather than
// re-notified (see is_our_notice).
fn (ld Listdist) compose_admin_notice(raw string, kind string, subject string) string {
	prefix := ld.config.list_prefix
	domain := ld.config.domain_name
	mut b := strings.new_builder(raw.len + 256)
	b.write_string('From: ${prefix}-noreply@${domain}\r\n')
	b.write_string('To: ${ld.config.list_admin}\r\n')
	b.write_string('Date: ${rfc5322_date_now()}\r\n')
	b.write_string('Subject: ${subject}\r\n')
	b.write_string('X-Listdist-Notice: ${kind}\r\n')
	b.write_string('\r\n')
	b.write_string('--- Original message follows ---\r\n\r\n')
	b.write_string(raw)
	return b.str()
}

// send_group_list emails the configured groups (and their addresses) to `to`,
// from the no-reply address - the actual content requested by -groups@, not
// just a notice that a request came in.
fn (ld Listdist) send_group_list(to string, mailer Mailer) ! {
	prefix := ld.config.list_prefix
	domain := ld.config.domain_name
	envfrom := '${prefix}-noreply@${domain}'
	mut body := 'Here is the list of ${prefix} Groups:\r\n'
	for g in ld.config.configured_group_names() {
		body += '     ${g} - ${prefix}-${g}@${domain}\r\n'
	}
	raw := 'From: ${envfrom}\r\nTo: ${extract_address(to)}\r\nSubject: [${prefix}] GROUP LIST\r\nX-Listdist-Notice: groups\r\n\r\n${body}'
	mailer.send_raw(envfrom, [extract_address(to)], raw)!
}

// handle_inbound is the stateful half of inbound routing: it classifies the
// message (inbound_action) and then actually acts on that - forwarding
// operational notices to the admin, releasing/discarding a moderation hold,
// or running a normal post through the moderation/distribution pipeline.
// `session_admin` (set when a logged-in web admin forces something, or by the
// CLI's forced --group post path) is one of three ways a sender counts as an
// admin here, alongside LISTADMIN and SUBJPASS.
pub fn (ld Listdist) handle_inbound(raw string, recipient string, session_admin bool, mailer Mailer) ! {
	msg := parse_message(raw)
	from := msg.from()
	subject := msg.subject()
	admin := session_admin || ld.config.is_list_admin(from) || is_subjpass_admin(ld.config,
		subject)

	local_part := extract_address(recipient).split('@')[0]
	if local_part.starts_with('srs0=') {
		if target_sender := ld.route_srs_bounce_back(local_part) {
			ld.log_it('SRS Bounce trace matches signed token. Redirecting envelope fault back to: ${target_sender}')
			ld.admin_message(ld.compose_admin_notice(raw, 'bounce', '[SRS Envelope Error] From: ${target_sender} - ${subject}'),
				mailer)!
		} else {
			ld.log_it('Security Alert: Failed or forged SRS inbound verification sequence signature.')
		}
		return
	}

	action := inbound_action(ld.config, raw, recipient)
	match action {
		.bad_to {
			ld.log_it('misdirected message forwarded to admin (from ${from})')
			ld.admin_message(ld.compose_admin_notice(raw, 'bad_to', '[Misdirected] From: ${from} - ${subject}'),
				mailer)!
		}
		.drop_noreply, .drop_auto {
			ld.log_it('dropped (${action}) from ${from} to ${recipient}')
		}
		.notify_bounce {
			ld.admin_message(ld.compose_admin_notice(raw, 'bounce', '[Bounce] From: ${from} - ${subject}'),
				mailer)!
		}
		.notify_unsubscribe {
			ld.admin_message(ld.compose_admin_notice(raw, 'unsubscribe', '[Unsubscribe request] From: ${from} - ${subject}'),
				mailer)!
		}
		.send_group_list {
			if admin {
				ld.log_it('group list sent to ${from}')
				ld.send_group_list(from, mailer)!
			}
		}
		.post {
			suffix := recipient_suffix(ld.config, recipient)
			tag := if suffix.starts_with('-') { suffix[1..].all_before('@') } else { '' }
			if tag == 'release' {
				id := mod_id_from_subject(subject)
				if !admin {
					ld.admin_message(ld.compose_admin_notice(raw, 'bad_to', '[Unauthorized release attempt] From: ${from} - ${subject}'),
						mailer)!
				} else if id.len > 0 {
					ld.release_moderated(id, mailer)!
				}
				return
			}
			if tag == 'discard' {
				id := mod_id_from_subject(subject)
				if !admin {
					ld.admin_message(ld.compose_admin_notice(raw, 'bad_to', '[Unauthorized discard attempt] From: ${from} - ${subject}'),
						mailer)!
				} else if id.len > 0 {
					ld.discard_moderated(id)!
				}
				return
			}
			group := group_from_list_address(recipient, ld.config.list_prefix)
			plan := ld.plan_post_session(raw, group, from, admin)
			if plan.decision == .send {
				ld.deliver_post(plan, raw, mailer)!
			} else if plan.decision == .moderate {
				ld.moderate_message(raw, mailer)!
			}
		}
	}
}

fn (ld Listdist) route_srs_bounce_back(local_part string) ?string {
	tokens := local_part.split('=')
	if tokens.len < 5 {
		return none
	}

	incoming_hash := tokens[1]
	timestamp := tokens[2]
	original_domain := tokens[3]
	original_local_part := tokens[4..].join('=')

	expected_hash := generate_srs_signature_hash(ld.config.key, timestamp, original_domain,
		original_local_part)
	if incoming_hash != expected_hash {
		return none
	}

	return '${original_local_part}@${original_domain}'
}
