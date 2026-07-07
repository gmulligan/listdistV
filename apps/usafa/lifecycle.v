module usafa

import veb
import engine

// ---------- account lifecycle: validation, authorization, set/reset password ----------

// find_by_link resolves the ?id= token in an account link back to a record.
fn (app &App) find_by_link(token string) ?engine.User {
	if token.trim_space().len == 0 {
		return none
	}
	return app.ld.users.find_by_token(app.ld.config.key, token, engine.token_scope_account)
}

fn lifecycle_page(heading string, msg string) string {
	return '<section class="card"><h1>${engine.html_escape(heading)}</h1><p>${msg}</p></section>'
}

// GET /validate?id=<token> - a self-service signup confirms their email. On an
// unlocked list the account goes active; on a locked list it awaits admin
// authorization and the admin is emailed an authorize link. Ports validate_account.
@['/validate']
pub fn (mut app App) validate_account(mut ctx Context) veb.Result {
	user := app.find_by_link(ctx.query['id'] or { '' }) or {
		return ctx.html(app.chrome(ctx, 'Validate', lifecycle_page('Invalid validation code',
			'This link is not valid. You can close this window.')))
	}
	if app.ld.config.list_locked != 0 {
		engine.set_user_valid(app.ld.config, user, 'needauthorization') or {
			return ctx.server_error(err.msg())
		}
		mailer := engine.mailer_from_config(app.ld.config)
		app.ld.send_authorize_request(user, mailer) or {}
		app.ld.users.reload() or {}
		return ctx.html(app.chrome(ctx, 'Validate', lifecycle_page('Email validated',
			'Your email address has been validated. Your account is now waiting for authorization from the administrator.')))
	}
	engine.set_user_valid(app.ld.config, user, 'valid') or { return ctx.server_error(err.msg()) }
	app.ld.users.reload() or {}
	return ctx.html(app.chrome(ctx, 'Validate', lifecycle_page('Account active',
		'Your email account is now active. You may log in.')))
}

// GET /authorize?id=<token> - the admin clicks the emailed link to activate a locked
// account; the user is then emailed a confirmation. Ports authorize_account. The
// token in the admin's email is the capability (matches the C).
@['/authorize']
pub fn (mut app App) authorize_account(mut ctx Context) veb.Result {
	user := app.find_by_link(ctx.query['id'] or { '' }) or {
		return ctx.html(app.chrome(ctx, 'Authorize', lifecycle_page('Invalid authorization code',
			'This link is not valid. You can close this window.')))
	}
	engine.set_user_valid(app.ld.config, user, 'valid') or { return ctx.server_error(err.msg()) }
	mailer := engine.mailer_from_config(app.ld.config)
	app.ld.send_authorized_email(user, mailer) or {}
	app.ld.users.reload() or {}
	return ctx.html(app.chrome(ctx, 'Authorize', lifecycle_page('Account activated',
		'The account ${engine.html_escape(user.email_primary())} is now active.')))
}

// GET /setpass?id=<token> - show the set-password form for the record named by the
// token (carried through in a hidden field).
@['/setpass']
pub fn (mut app App) setpass_form(mut ctx Context) veb.Result {
	token := ctx.query['id'] or { '' }
	app.find_by_link(token) or {
		return ctx.html(app.chrome(ctx, 'Set password', lifecycle_page('Invalid link', 'This password link is not valid. You can close this window.')))
	}
	body := '<section class="card"><h1>Set your password</h1>
		<form method="post" action="/setpass">
			<input type="hidden" name="id" value="${engine.html_attr_escape(token)}">
			<p><label class="form-field"><span>New password</span><input name="pass" type="password"></label></p>
			<p><label class="form-field"><span>Confirm password</span><input name="pass2" type="password"></label></p>
			<p><input type="submit" value="Set password"></p>
		</form></section>'
	return ctx.html(app.chrome(ctx, 'Set password', body))
}

// POST /setpass - set the record's password from the form (ports set_password).
@['/setpass'; post]
pub fn (mut app App) setpass_submit(mut ctx Context) veb.Result {
	token := form_field(ctx.form, 'id')
	user := app.find_by_link(token) or {
		return ctx.html(app.chrome(ctx, 'Set password', lifecycle_page('Invalid link', 'This password link is not valid. You can close this window.')))
	}
	pass := ctx.form['pass'] or { '' }
	pass2 := ctx.form['pass2'] or { '' }
	if pass.len < 8 {
		return ctx.html(app.chrome(ctx, 'Set password', lifecycle_page('Password too short', 'Please choose a password of at least 8 characters. Use the back button to try again.')))
	}
	if pass != pass2 {
		return ctx.html(app.chrome(ctx, 'Set password', lifecycle_page('Passwords do not match', 'The two passwords did not match. Use the back button to try again.')))
	}
	stored_pass := engine.store_password(app.ld.config, pass) or { return ctx.server_error(err.msg()) }
	engine.set_user_password(app.ld.config, user, stored_pass) or { return ctx.server_error(err.msg()) }
	app.ld.users.reload() or {}
	return ctx.html(app.chrome(ctx, 'Set password', lifecycle_page('Password set',
		'Your password has been set. You may now <a href="/login">log in</a>.')))
}

// GET /resetpass - a form to request a password-reset link.
@['/resetpass']
pub fn (mut app App) resetpass_form(mut ctx Context) veb.Result {
	body := '<section class="card"><h1>Reset password</h1>
		<form method="post" action="/resetpass">
			<p><label class="form-field"><span>Your email address</span><input name="email" type="email"></label></p>
			<p><input type="submit" value="Send reset link"></p>
		</form></section>'
	return ctx.html(app.chrome(ctx, 'Reset password', body))
}

// POST /resetpass - email a set-password link if the address matches an account.
// Always shows the same message so it never reveals whether an address is a member.
// Ports send_password_request.
@['/resetpass'; post]
pub fn (mut app App) resetpass_submit(mut ctx Context) veb.Result {
	email := form_field(ctx.form, 'email').to_lower()
	if email.len > 0 {
		if user := app.ld.users.find_by_primary_email(email) {
			mailer := engine.mailer_from_config(app.ld.config)
			app.ld.send_setpass_email(user, false, mailer) or {}
		}
	}
	return ctx.html(app.chrome(ctx, 'Reset password', lifecycle_page('Check your email',
		'If that address matches an account, a password-reset link has been sent to it.')))
}
