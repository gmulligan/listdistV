module usafa

import veb
import engine
import net.http
import time

const session_cookie = 'ldsession'

// ---------- session helpers ----------

// session_from resolves the request's session cookie to a live Session, or none.
fn (mut app App) session_from(ctx &Context) ?engine.Session {
	id := ctx.get_cookie(session_cookie) or { return none }
	return app.sessions.get(id)
}

// acting_admin reports whether the request is authenticated as an admin. This is
// the seam that replaced the pre-auth `?admin` dev flag: form rendering and the
// write allowlist both flow through it, so they stay consistent.
fn (mut app App) acting_admin(ctx &Context) bool {
	sess := app.session_from(ctx) or { return false }
	return sess.is_admin
}

// current_user_id returns the logged-in user's record id ('' if not logged in or
// logged in as the master admin, which has no record).
fn (mut app App) current_user_id(ctx &Context) string {
	sess := app.session_from(ctx) or { return '' }
	return sess.user_id
}

fn (mut app App) logged_in(ctx &Context) bool {
	app.session_from(ctx) or { return false }
	return true
}

// can_edit reports whether the request may edit/delete the record `id`:
// an admin may edit anyone; a member may edit only their own record.
fn (mut app App) can_edit(ctx &Context, id string) bool {
	sess := app.session_from(ctx) or { return false }
	return sess.is_admin || sess.user_id == id
}

// ---------- cookie helpers ----------

// secure_cookies reports whether the session cookie should carry the Secure
// flag: true once SITEURL is an https:// URL, false otherwise (matches
// Config.url_scheme, the same signal the tracking beacon uses). This means it
// follows the config automatically - set SITEURL to an https:// address when
// you move behind TLS and the cookie becomes Secure with no code change. Until
// then it must stay false: a browser silently drops a Secure cookie sent over
// plain HTTP, which would break every login.
fn (app &App) secure_cookies() bool {
	return app.ld.config.url_scheme() == 'https'
}

fn (mut app App) start_session(mut ctx Context, user_id string, is_admin bool) ! {
	id := app.sessions.create(user_id, is_admin)!
	ctx.set_cookie(http.Cookie{
		name:      session_cookie
		value:     id
		path:      '/'
		http_only: true
		same_site: .same_site_lax_mode
		secure:    app.secure_cookies()
	})
}

fn (mut app App) clear_session_cookie(mut ctx Context) {
	ctx.set_cookie(http.Cookie{
		name:      session_cookie
		value:     ''
		path:      '/'
		http_only: true
		same_site: .same_site_lax_mode
		secure:    app.secure_cookies()
		expires:   time.unix(0)
	})
}

// ---------- routes ----------

@['/login']
pub fn (mut app App) login_form(mut ctx Context) veb.Result {
	if app.logged_in(ctx) {
		return app.redirect(mut ctx, '/users')
	}
	return ctx.html(app.chrome(ctx, '${app.ld.config.prog_name} login', login_body(app, '')))
}

@['/login'; post]
pub fn (mut app App) do_login(mut ctx Context) veb.Result {
	email := (ctx.form['email'] or { '' }).trim_space()
	pass := ctx.form['pass'] or { '' }

	// Master admin via the configured ADMINPASS (email blank or "admin").
	admin_pass := app.ld.config.admin_pass
	if admin_pass.len > 0 && (email.len == 0 || email.to_lower() == 'admin') && pass == admin_pass {
		app.start_session(mut ctx, '', true) or { return ctx.server_error(err.msg()) }
		return app.redirect(mut ctx, '/users')
	}

	user := app.ld.users.find_by_primary_email(email) or {
		return ctx.html(app.chrome(ctx, 'Login', login_body(app, 'Invalid email or password.')))
	}
	stored := user.get_string('Password')
	if stored.len == 0 {
		return ctx.html(app.chrome(ctx, 'Login', login_body(app, 'No password is set for this account. Ask an administrator to set one.')))
	}
	ok, needs_upgrade := engine.verify_password(pass, stored)
	if !ok {
		return ctx.html(app.chrome(ctx, 'Login', login_body(app, 'Invalid email or password.')))
	}
	// Transparently migrate a legacy plaintext password to bcrypt on first login -
	// but only when HASHPASS wants passwords hashed at all. With HASHPASS: false,
	// leave it exactly as stored; auto-upgrading here would silently override that
	// explicit choice the moment anyone next logs in.
	if needs_upgrade && app.ld.config.hash_pass {
		if hash := engine.hash_password(pass) {
			engine.set_user_password(app.ld.config, user, hash) or {}
			app.ld.users.reload() or {}
		}
	}
	app.start_session(mut ctx, user.id(), user.get_bool('Admin')) or {
		return ctx.server_error(err.msg())
	}
	return app.redirect(mut ctx, '/user/${user.id()}/form')
}

@['/logout'; post]
pub fn (mut app App) do_logout(mut ctx Context) veb.Result {
	if id := ctx.get_cookie(session_cookie) {
		app.sessions.destroy(id)
	}
	app.clear_session_cookie(mut ctx)
	return app.redirect(mut ctx, '/login')
}

fn login_body(app &App, error_msg string) string {
	mut err := ''
	if error_msg.len > 0 {
		err = '<p class="muted" style="color:#b00020">${engine.html_escape(error_msg)}</p>'
	}
	return '
		<section class="card" style="max-width:28rem">
			<h1>${engine.html_escape(app.ld.config.prog_name)} login</h1>
			${err}
			<form method="post" action="/login">
				<div class="form-row">
					<label class="form-field"><span>Email</span>
						<input name="email" type="text" autofocus></label>
				</div>
				<div class="form-row">
					<label class="form-field"><span>Password</span>
						<input name="pass" type="password"></label>
				</div>
				<p><input type="submit" value="Login"></p>
			</form>
			<p class="muted">No account yet? <a href="/adduser">Create Account</a></p>
			<p class="muted"><a href="/resetpass">Forgot your password?</a></p>
		</section>
	'
}
