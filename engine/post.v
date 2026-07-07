module engine

// PostDecision is what the pipeline decided to do with an inbound message.
pub enum PostDecision {
	send          // deliver to recipients
	bad_group     // addressed to an unknown group
	no_recipients // nobody would receive it
	moderate      // held for moderation
	reject_sender // sender not allowed (moderation DROP)
	force_all_denied // NUNTIO force-all attempted by a non-admin
}

// PostPlan is the outcome of planning a post, without side effects. `test` prints
// it; `post` acts on it.
pub struct PostPlan {
pub:
	from       string
	group      string // '' = whole list, 'ALL' = everyone, else a group name
	subject    string
	decision   PostDecision
	recipients []string
	reason     string
	is_admin   bool
}

pub fn (p PostPlan) decision_str() string {
	return match p.decision {
		.send { 'send' }
		.bad_group { 'bad_group' }
		.no_recipients { 'no_recipients' }
		.moderate { 'moderate' }
		.reject_sender { 'reject_sender' }
		.force_all_denied { 'force_all_denied' }
	}
}

// ModMode is the moderation policy in effect for a post.
pub enum ModMode {
	open // no moderation
	list // moderate non-members
	all  // moderate everyone
	drop // reject non-members outright
}

fn mod_mode(cfg Config) ModMode {
	return match cfg.moderated.trim_space().to_lower() {
		'open' { ModMode.open }
		'all' { ModMode.all }
		'drop' { ModMode.drop }
		else { ModMode.list } // C default is moderate-non-members
	}
}

// is_subjpass_admin reports whether the subject begins with the configured
// SUBJPASS (case-insensitive), which the C treats as admin authorization.
fn is_subjpass_admin(cfg Config, subject string) bool {
	if cfg.subj_pass.trim_space().len == 0 {
		return false
	}
	return subject.trim_space().to_lower().starts_with(cfg.subj_pass.trim_space().to_lower())
}

// group_from_list_address extracts the target group from the address that routed
// the message here. Local part "<prefix>-GROUP" -> "GROUP" (uppercased);
// "<prefix>" alone -> "" (whole list). Returns "" when the address doesn't match.
pub fn group_from_list_address(addr string, prefix string) string {
	local := addr.all_before('@').trim_space()
	if local.len == 0 {
		return ''
	}
	if prefix.len == 0 {
		// no prefix configured: treat a leading '-group' if present
		return if local.starts_with('-') { local[1..].to_upper() } else { '' }
	}
	if local.to_lower().starts_with(prefix.to_lower()) {
		rest := local[prefix.len..]
		if rest.starts_with('-') {
			return rest[1..].to_upper()
		}
	}
	return ''
}

// plan_post parses a raw message and decides what to do with it. group_override
// and from_override (either may be empty) let the caller force the target group
// or sender, e.g. from the command line or the envelope recipient.
pub fn (ld Listdist) plan_post(raw string, group_override string, from_override string) PostPlan {
	return ld.plan_post_session(raw, group_override, from_override, false)
}

// plan_post_session is plan_post with an explicit session_admin flag. The web send
// path grants admin from the logged-in session (the C passes gADMIN straight into
// process_message) rather than deriving it solely from the From address.
pub fn (ld Listdist) plan_post_session(raw string, group_override string, from_override string, session_admin bool) PostPlan {
	msg := parse_message(raw)
	from := if from_override.trim_space().len > 0 {
		extract_address(from_override)
	} else {
		msg.from()
	}
	subject := msg.subject()
	ld.debug('getfrom from is ${from}')
	ld.debug('get_subject subject is ${subject}')

	mut group := group_override.trim_space().to_upper()
	if group.len == 0 {
		la := msg.list_address(ld.config.list_prefix)
		group = group_from_list_address(la, ld.config.list_prefix)
	}

	// admin is the web session (session_admin), a LISTADMIN address, or a sender who
	// prefixed the subject with SUBJPASS (the C's subject-password elevation).
	admin := session_admin || ld.config.is_list_admin(from) || is_subjpass_admin(ld.config, subject)

	// NUNTIO (force-all) is admin-only. A non-admin attempt is denied outright
	// (the C bounces a notice to the admin and stops).
	is_nuntio := group.to_lower() == all_group.to_lower()
	if is_nuntio && !admin {
		return PostPlan{
			from:     from
			group:    group
			subject:  subject
			decision: .force_all_denied
			reason:   'force-all (NUNTIO) requires admin'
		}
	}

	// validate a named group: must be NUNTIO, a configured group, or a value that
	// actually appears in some user's field-group (e.g. a real Squadron code).
	// Anything else is reported as bad_group - a typo should say so, not silently
	// resolve to "no valid recipients" (which reads the same as a real, empty group).
	if group.len > 0 && !is_nuntio {
		if !is_known_group(ld.users, ld.config, group) {
			return PostPlan{
				from:     from
				group:    group
				subject:  subject
				decision: .bad_group
				reason:   'unknown group "${group}"'
			}
		}
	}

	res := resolve_recipients(ld.users, ld.config, group, from)
	if res.count() == 0 {
		return PostPlan{
			from:     from
			group:    group
			subject:  subject
			decision: .no_recipients
			reason:   'no valid recipients'
		}
	}

	mut from_ok := res.from_ok
	if admin || res.passlist {
		from_ok = true
	}
	mode := mod_mode(ld.config)
	mut moderated := res.moderated
	if !from_ok && mode == .list {
		moderated = true
	}

	if !from_ok && mode == .drop {
		return PostPlan{
			from:       from
			group:      group
			subject:    subject
			decision:   .reject_sender
			recipients: res.recipients
			reason:     'sender not permitted to post'
			is_admin:   admin
		}
	}

	if !admin && (moderated || mode == .all) {
		return PostPlan{
			from:       from
			group:      group
			subject:    subject
			decision:   .moderate
			recipients: res.recipients
			reason:     'message held for moderation'
			is_admin:   admin
		}
	}

	return PostPlan{
		from:       from
		group:      group
		subject:    subject
		decision:   .send
		recipients: res.recipients
		is_admin:   admin
	}
}

// deliver_post distributes a planned post whose decision is `send`. The message
// is rewritten into a proper list message (subject tag, List-* headers, From/
// Reply-To handling, etc.) and sent with an envelope sender of SYSFROM. Returns an
// error for any non-send decision.
pub fn (ld Listdist) deliver_post(plan PostPlan, raw string, mailer Mailer) ! {
	if plan.decision != .send {
		return error('not deliverable (${plan.decision_str()}): ${plan.reason}')
	}
	parsed := parse_message(raw)
	rewritten := rewrite_message(parsed, ld.config, plan.group)
	ld.debug('deliver: group=${plan.group} from=${plan.from} recipients=${plan.recipients.len} envelope_from=${ld.envelope_from(plan.from)}')
	txns := ld.plan_distribution(plan.recipients, message_has_tracking_placeholder(rewritten))
	ld.debug('deliver: ${txns.len} SMTP transaction(s) via ${if ld.config.sendmail { 'sendmail' } else { '${ld.config.smtp_server}:${ld.config.mail_port}' }}')
	ld.dist_message(rewritten, plan.from, plan.recipients, mailer)!
	ld.debug('deliver: distribution complete')
	// Archive the distributed message (best-effort; never fails the send).
	if ld.config.archive != 0 {
		ld.archive_message(rewritten, plan.group) or {
			ld.debug('deliver: archive failed: ${err}')
			eprintln('archive failed: ${err}')
		}
	}
}
