module engine

import time

// max_recips is the C's MAXRECIPS: the most addresses batched into one non-tracked
// SMTP transaction.
const max_recips = 30

// dist_message distributes an already-rewritten message. It ports the C
// dist_message: single-send (one transaction per recipient) when the message
// carries a per-recipient tracking placeholder or the recipient's domain is in
// SINGLESENDDOMAINS, otherwise batches up to MAXRECIPS per transaction.
// TRACK also substitutes a per-recipient tracking beacon. Throttles with
// SINGLESLEEP / MULTISLEEP between transactions.
//
// TRACK being on in the config does NOT by itself force single-send: a plain
// list post (no placeholder in the body) has nothing to personalize per
// recipient, so it still batches normally. Only a message actually built with
// the placeholder (the web-send tracking path) pays the single-send cost.
//
// Divergences from the C, both intentional: the C's send_msg always shells out to
// /usr/sbin/sendmail; we use the configured mailer backend (SMTP or sendmail) via
// send_raw. And batched recipients are passed as a proper address list (the C
// passed a single space-joined argv element).
// admin_message sends an already-composed raw notice (headers + body) to
// LISTADMIN (which may be a comma/space-separated list) - used for moderation
// holds, SRS bounce-back alerts, and other one-off notices. The envelope
// sender is -noreply@, not -bounces@: -noreply@ is dropped unconditionally by
// inbound_action, so a bounce of this very notice can't loop back into
// another notify_bounce cycle.
pub fn (ld Listdist) admin_message(composed string, mailer Mailer) ! {
	admins := ld.config.list_admin.split_any(', ').map(it.trim_space()).filter(it.len > 0)
	if admins.len == 0 {
		return
	}
	envfrom := '${ld.config.list_prefix}-noreply@${ld.config.domain_name}'
	mailer.send_raw(envfrom, admins, composed)!
}

pub fn (ld Listdist) dist_message(rewritten string, from string, recipients []string, mailer Mailer) ! {
	ld.debug('dist_message called')
	envfrom := ld.envelope_from(from)
	has_tracking := message_has_tracking_placeholder(rewritten)
	track := ld.config.track && has_tracking
	ld.debug('envfrom (${ld.config.env_from}) is ${envfrom}')
	ld.debug('gtrack is ${if track { 'TRUE' } else { 'FALSE' }}')
	txns := ld.plan_distribution(recipients, has_tracking)
	mut left := recipients.len
	for i, txn in txns {
		for addr in txn {
			ld.debug('  doing user ${addr} (${left})')
			left--
		}
		msg := if track && txn.len == 1 {
			ld.apply_tracking(rewritten, txn[0])
		} else {
			rewritten
		}
		mailer.send_raw(envfrom, txn, msg) or {
			ld.debug('  send failed for ${txn}: ${err}')
			return err
		}
		ld.debug('  return from sendcmd is 0')
		if i < txns.len - 1 {
			secs := if txn.len == 1 { ld.config.single_sleep } else { ld.config.multi_sleep }
			throttle(secs)
		}
	}
	ld.debug('dist msg done')
}

// message_has_tracking_placeholder reports whether `msg` carries the
// per-recipient tracking-beacon placeholder (only the tracking web-send path,
// compose_websend, ever inserts one). This - not the bare TRACK config flag -
// is what should decide whether distribution must single-send: TRACK being on
// doesn't mean every message needs per-recipient handling, only one that
// actually has something to personalize.
pub fn message_has_tracking_placeholder(msg string) bool {
	return msg.contains('<!-- ReplaceThis-LISTDIST-TrackLine ')
}

// plan_distribution groups recipients into transactions: a single-recipient
// transaction for each address that must be sent individually (the message
// carries a tracking placeholder, or the recipient's domain is in
// SINGLESENDDOMAINS), and batches of up to MAXRECIPS for the rest. Pure, so the
// batching/single-send decision is testable without sending.
pub fn (ld Listdist) plan_distribution(recipients []string, has_tracking bool) [][]string {
	track := ld.config.track && has_tracking
	mut txns := [][]string{}
	mut batch := []string{}
	for r in recipients {
		if track || domain_in_list(r, ld.config.single_send_domains) {
			txns << [r]
		} else {
			batch << r
			if batch.len >= max_recips {
				txns << batch
				batch = []string{}
			}
		}
	}
	if batch.len > 0 {
		txns << batch
	}
	return txns
}

// envelope_from computes the SMTP envelope sender (MAIL FROM) from ENVFROM:
//   BOUNCES (default) -> <prefix>-bounces@<domain>
//   an @-address      -> that address literally
//   SENDER            -> the poster's own address
//   SRS               -> DEFERRED; falls back to bounces for now
fn (ld Listdist) envelope_from(from string) string {
	bounces := '${ld.config.list_prefix}-bounces@${ld.config.domain_name}'
	ef := ld.config.env_from.trim_space()
	up := ef.to_upper()
	if up == 'SRS' {
		// SRS rewrites the poster into an SRS0 address at our domain (needs KEY).
		if ld.config.key.len > 0 && ld.config.domain_name.len > 0 {
			return srs_forward(ld.config.key, from, ld.config.domain_name)
		}
		return bounces
	}
	if ef.len == 0 || up.starts_with('BOUNCE') {
		return bounces
	}
	if ef.contains('@') {
		return ef
	}
	// SENDER: first bare token of the poster address
	parts := from.split_any(' ,').filter(it.trim_space().len > 0)
	return if parts.len > 0 { parts[0] } else { bounces }
}

// apply_tracking replaces the tracking placeholder with a per-recipient beacon.
// Only the placeholder line is touched; the rest of the message is unchanged.
fn (ld Listdist) apply_tracking(msg string, recipient string) string {
	token := ld.tracking_token(recipient)
	scheme := ld.tracking_scheme()
	mut out := []string{}
	for line in msg.split_into_lines() {
		if line.starts_with('<!-- ReplaceThis-LISTDIST-TrackLine ') {
			id := line.all_after('TrackLine ').all_before(' -->').trim_space()
			ext := if id == 'DO_DOT' { 'gif' } else { 'png' }
			url := '${scheme}://www.${ld.config.domain_name}${ld.config.base_path}/${ld.config.list_prefix}/image/${id}-${token}'
			out << '<img src="${url}" referrerpolicy=origin alt="img.${ext}"><br>'
		} else {
			out << line
		}
	}
	return out.join('\r\n')
}

// tracking_token identifies (recipient) for the beacon URL: a token scoped
// separately from account-action tokens (token_scope_track in token.v), so a
// beacon URL can never be replayed at /setpass, /authorize, or /validate.
fn (ld Listdist) tracking_token(recipient string) string {
	el := recipient.trim_space().to_lower()
	for u in ld.users.users {
		for e in user_all_emails(u) {
			if e.to_lower() == el {
				return scoped_token(ld.config.key, token_scope_track, u.record_file())
			}
		}
	}
	return ''
}

fn (ld Listdist) tracking_scheme() string {
	return ld.config.url_scheme()
}

fn domain_in_list(email string, domains []string) bool {
	d := email.all_after('@').to_lower()
	if d.len == 0 {
		return false
	}
	for dom in domains {
		if dom.trim_space().to_lower() == d {
			return true
		}
	}
	return false
}

fn throttle(secs int) {
	if secs > 0 {
		time.sleep(secs * time.second)
	}
}
