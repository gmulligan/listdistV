module engine

import x.json2

// account_token is the per-record link token used in account emails (validate /
// authorize / set-password). It is scoped separately from the tracking beacon
// token (see token_scope_account in token.v) - the two used to be identical,
// which meant a tracking-pixel URL doubled as a password-reset credential.
pub fn (ld Listdist) account_token(u User) string {
	return scoped_token(ld.config.key, token_scope_account, u.record_file())
}

// site_base is the absolute URL prefix for links in emails: SITEURL if configured,
// otherwise scheme://www.<domain> (same host shape as the tracking beacon).
pub fn (ld Listdist) site_base() string {
	return ld.config.site_base()
}

// set_user_valid writes the account's Valid state (valid / needauthorization / ...)
// to the record, mirroring set_user_password.
pub fn set_user_valid(cfg Config, user User, value string) ! {
	if user.id().len == 0 {
		return error('cannot set valid: no record')
	}
	mut data := map[string]json2.Any{}
	if user.data is map[string]json2.Any {
		data = user.data.clone()
	}
	data['Valid'] = json2.Any(value)
	write_json(cfg, user.id(), data)!
}

// send_user_email sends a plain-text account email to one address from the list's
// system/no-reply sender.
fn (ld Listdist) send_user_email(to string, subject string, body string, mailer Mailer) ! {
	if extract_address(to).len == 0 {
		return error('no recipient address')
	}
	envfrom := if ld.config.sys_from.trim_space().len > 0 {
		ld.config.sys_from
	} else {
		'${ld.config.list_prefix}-noreply@${ld.config.domain_name}'
	}
	raw := 'From: ${envfrom}\r\nTo: ${to}\r\nDate: ${rfc5322_date_now()}\r\nSubject: ${subject}\r\n\r\n${body}'
	mailer.send_raw(envfrom, [extract_address(to)], raw)!
}

fn (ld Listdist) sys_label() string {
	s := ld.config.msys_name.trim_space()
	return if s.len > 0 { s } else { ld.config.list_prefix }
}

// send_validate_email asks a new self-service signup to confirm their address
// (ports send_validate_user_message).
pub fn (ld Listdist) send_validate_email(u User, mailer Mailer) ! {
	sys := ld.sys_label()
	body := 'Thank you for signing up for the ${sys} system. To validate your account, click the link below:\r\n\r\n${ld.site_base()}${ld.config.url('/validate')}?id=${ld.account_token(u)}\r\n'
	ld.send_user_email(u.email_primary(), '${sys} Account Validation', body, mailer)!
}

// send_setpass_email sends a set-password link, for a new admin-added account
// (new_account=true, ports send_add_user_message) or a password reset
// (new_account=false, ports send_password_request).
pub fn (ld Listdist) send_setpass_email(u User, new_account bool, mailer Mailer) ! {
	sys := ld.sys_label()
	lead := if new_account {
		'You have been added to the ${sys} system by the administrator. To set your password and update your account, click the link below:'
	} else {
		'A password reset was requested for your ${sys} account. To set a new password, click the link below:'
	}
	body := '${lead}\r\n\r\n${ld.site_base()}${ld.config.url('/setpass')}?id=${ld.account_token(u)}\r\n'
	ld.send_user_email(u.email_primary(), '${sys} Account', body, mailer)!
}

// send_authorize_request asks the admin to authorize a validated-but-locked account
// (ports the LOCKED branch of validate_account).
pub fn (ld Listdist) send_authorize_request(u User, mailer Mailer) ! {
	sys := ld.sys_label()
	ep := u.email_primary()
	body := '${ep} has signed up for the ${sys} system. To authorize their account, click the link below:\r\n\r\n${ld.site_base()}${ld.config.url('/authorize')}?id=${ld.account_token(u)}\r\n'
	ld.send_user_email(ld.config.list_admin, '${sys} account authorization', body, mailer)!
}

// send_authorized_email tells a user their locked account was authorized (ports the
// notification in authorize_account).
pub fn (ld Listdist) send_authorized_email(u User, mailer Mailer) ! {
	sys := ld.sys_label()
	ld.send_user_email(u.email_primary(), '${sys} account authorized', 'Your account has been authorized for the ${sys} system by the list admin.',
		mailer)!
}
