module usafa

import veb
import engine
import os
import encoding.base64

// track_pixel_b64 is a tiny transparent GIF served for every beacon hit (the C's
// dotgif / LOCALIMAGE default).
const track_pixel_b64 = 'R0lGODdhAgACAIAAAP///////ywAAAAAAgACAAACAoRRADs='

// max_pic_bytes caps an uploaded picture; larger uploads are ignored rather than
// written (the C had no cap).
const max_pic_bytes = 10 * 1024 * 1024

// track_image is the open-tracking beacon endpoint (ports track_request +
// send_track_image). It is public - mail clients load it - takes no auth, and
// records the open (when the token matches) without revealing which addresses are
// valid. For a tracking web-send with an image, the placeholder id names a stored
// beacon image (a server-generated hex id, validated on load - no arbitrary-file
// read), which is served here; otherwise a 1x1 pixel is returned.
@['/:prefix/image/:idtoken']
pub fn (mut app App) track_image(mut ctx Context, prefix string, idtoken string) veb.Result {
	mut id := ''
	if app.ld.config.track && prefix == app.ld.config.list_prefix {
		// idtoken is "<id>-<token>"; id and token are each hex (no '-'), so split
		// on the first '-'.
		if idx := idtoken.index('-') {
			id = idtoken[..idx]
			token := idtoken[idx + 1..]
			if u := app.ld.users.find_by_token(app.ld.config.key, token, engine.token_scope_track) {
				u.record_open(app.ld.config.user_dir) or {}
			}
		}
	}
	if id.len > 0 && id != 'DO_DOT' {
		if data := engine.load_beacon_image(app.ld.config, id) {
			return ctx.send_response_to_client(sniff_image_type(data.bytes()), data)
		}
	}
	return ctx.send_response_to_client('image/gif', base64.decode_str(track_pixel_b64))
}

@['/']
pub fn (mut app App) index(mut ctx Context) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	return app.redirect(mut ctx, '/users')
}

@['/users']
pub fn (mut app App) users_page(mut ctx Context) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	is_admin := app.acting_admin(ctx)
	body := user_list(app, '', app.ld.config.sort_field, false, is_admin)
	return ctx.html(app.chrome(ctx, '${app.ld.config.prog_name} email list', body))
}

@['/users/group/:group']
pub fn (mut app App) users_group_page(mut ctx Context, group string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	is_admin := app.acting_admin(ctx)
	body := user_list(app, group, app.ld.config.sort_field, false, is_admin)
	return ctx.html(app.chrome(ctx, '${app.ld.config.prog_name} group ${group}', body))
}

@['/users/sort/:field']
pub fn (mut app App) users_sort_page(mut ctx Context, field string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	is_admin := app.acting_admin(ctx)
	body := user_list(app, '', field, false, is_admin)
	return ctx.html(app.chrome(ctx, '${app.ld.config.prog_name} email list', body))
}

@['/users/sort/:field/:dir']
pub fn (mut app App) users_sort_dir_page(mut ctx Context, field string, dir string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	is_admin := app.acting_admin(ctx)
	sortdown := dir.to_lower() in ['down', 'desc', 'reverse', '1']
	body := user_list(app, '', field, sortdown, is_admin)
	return ctx.html(app.chrome(ctx, '${app.ld.config.prog_name} email list', body))
}

@['/config']
pub fn (mut app App) config_page(mut ctx Context) veb.Result {
	if !app.acting_admin(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	body := engine.config_report(app.ld.config)
	return ctx.html(app.chrome(ctx, 'Configuration', body))
}

// ----- moderation queue -----

@['/moderation']
pub fn (mut app App) moderation_page_route(mut ctx Context) veb.Result {
	if !app.acting_admin(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	return ctx.html(app.chrome(ctx, 'Moderation queue', moderation_page(app)))
}

@['/moderation/:id/release'; post]
pub fn (mut app App) moderation_release(mut ctx Context, id string) veb.Result {
	if !app.acting_admin(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	mailer := engine.mailer_from_config(app.ld.config)
	app.ld.release_moderated(id, mailer) or { return ctx.server_error(err.msg()) }
	return app.redirect(mut ctx, '/moderation')
}

@['/moderation/:id/discard'; post]
pub fn (mut app App) moderation_discard(mut ctx Context, id string) veb.Result {
	if !app.acting_admin(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	app.ld.discard_moderated(id) or { return ctx.server_error(err.msg()) }
	return app.redirect(mut ctx, '/moderation')
}

// ----- editable forms -----

@['/user/:id/form']
pub fn (mut app App) user_form_page(mut ctx Context, id string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	// A member may only open their own form; an admin may open anyone's.
	if !app.can_edit(ctx, id) {
		own := app.current_user_id(ctx)
		if own.len > 0 {
			return app.redirect(mut ctx, '/user/${own}/form')
		}
		return ctx.request_error('Not your record')
	}
	user := app.ld.users.find_by_id(id) or { return ctx.not_found() }
	form := UserForm{
		config:       app.ld.config
		user:         user
		new_user:     false
		read_only:    false
		acting_admin: app.acting_admin(ctx)
	}
	return ctx.html(app.chrome(ctx, '${user.full_name()} form', form.render()))
}

// user_pic serves the bytes of a user's picture N (ports the C send_pic). Any
// logged-in member may view (it is a class directory); editing/upload stays
// restricted elsewhere.
@['/user/:id/pic/:n']
pub fn (mut app App) user_pic(mut ctx Context, id string, n string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	user := app.ld.users.find_by_id(id) or { return ctx.not_found() }
	pnum := n.int()
	if pnum < 1 || pnum > 2 {
		return ctx.not_found()
	}
	data := os.read_bytes(user.pic_path(app.ld.config.user_dir, pnum)) or { return ctx.not_found() }
	return ctx.send_response_to_client(sniff_image_type(data), data.bytestr())
}

// user_pictures_page shows a user's full-size pictures (ports print_user_pictures).
@['/user/:id/pictures']
pub fn (mut app App) user_pictures_page(mut ctx Context, id string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	if app.ld.config.pictures <= 0 {
		return ctx.not_found()
	}
	user := app.ld.users.find_by_id(id) or { return ctx.not_found() }
	return ctx.html(app.chrome(ctx, '${user.full_name()} pictures', pictures_view(app, user)))
}

// sniff_image_type picks a content type from magic bytes (PNG/JPEG/GIF), defaulting
// to image/gif to match the C, which always served image/gif.
fn sniff_image_type(data []u8) string {
	if data.len >= 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 {
		return 'image/png'
	}
	if data.len >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF {
		return 'image/jpeg'
	}
	if data.len >= 3 && data[0] == 0x47 && data[1] == 0x49 && data[2] == 0x46 {
		return 'image/gif'
	}
	return 'image/gif'
}

// background_asset serves the configured background image file directly, so it does
// not need a reverse-proxy static rule. The path comes entirely from config (no
// request input), so there is no traversal surface. It is public - the browser
// loads it as a page background - and 404s when no local background is configured.
@['/bg']
pub fn (mut app App) background_asset(mut ctx Context) veb.Result {
	p := app.ld.config.background_file()
	if p.len == 0 {
		return ctx.not_found()
	}
	data := os.read_bytes(p) or { return ctx.not_found() }
	return ctx.send_response_to_client(sniff_image_type(data), data.bytestr())
}

// ----- mail archive (hypermail) web view; only when ARCHIVE is enabled -----

@['/archives']
pub fn (mut app App) archives_page(mut ctx Context) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	if app.ld.config.archive == 0 {
		return ctx.not_found()
	}
	admin := app.acting_admin(ctx)
	user := app.ld.users.find_by_id(app.current_user_id(ctx)) or { engine.empty_user() }
	mut items := []string{}
	for name in engine.archive_names(app.ld.config.config_dir) {
		if engine.archive_allowed(name, admin, app.ld.config.archive, user) {
			items << '<li><a href="/archive/${engine.html_attr_escape(name)}/index.html">${engine.html_escape(name)}</a></li>'
		}
	}
	body := if items.len > 0 {
		'<h2>Mail Archives</h2><ul>${items.join('')}</ul>'
	} else {
		'<h2>Mail Archives</h2><p>No archives available.</p>'
	}
	return ctx.html(app.chrome(ctx, 'Archives', body))
}

// Optimization C Wildcard Handler: Streams inline archive items securely
@['/archive/:archive_id/:asset_name...']
pub fn (mut app App) serve_archive_assets(mut ctx Context, archive_id string, asset_name string) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	if app.ld.config.archive == 0 {
		return ctx.not_found()
	}
	if !engine.valid_archive_seg(archive_id) {
		return ctx.not_found()
	}
	admin := app.acting_admin(ctx)
	user := app.ld.users.find_by_id(app.current_user_id(ctx)) or { engine.empty_user() }
	if !engine.archive_allowed(archive_id, admin, app.ld.config.archive, user) {
		return ctx.html(app.chrome(ctx, 'Archives', 'Mail archive is not available'))
	}

	// Guarantee target is evaluated from a verified base path boundary limit
	base_archive_root := os.real_path(app.ld.config.config_dir)
	mut target_resolved_file := os.real_path(os.join_path(base_archive_root, '${archive_id}.dir',
		asset_name))

	// Defensive check: Prevent absolute directory path traversal breakout attempts
	if !target_resolved_file.starts_with(base_archive_root) {
		return ctx.server_error('Access Denied: Requested resource resides outside active directory limits.')
	}

	// rewrite_archive_links (used below, and by anything already served from this
	// route) strips the .html suffix off internal hypermail links, so a link
	// clicked from inside an archived page arrives here without one. Try the
	// literal path first (covers real, extension-less assets and the initial
	// /index.html link from archives_page), then fall back to appending .html.
	if !os.exists(target_resolved_file) && os.file_ext(target_resolved_file).len == 0 {
		with_html := target_resolved_file + '.html'
		if os.exists(with_html) {
			target_resolved_file = with_html
		}
	}

	if !os.exists(target_resolved_file) || os.is_dir(target_resolved_file) {
		return ctx.not_found()
	}

	raw_data := os.read_bytes(target_resolved_file) or { return ctx.not_found() }

	// Render standard interface structures normally if dealing with core frames,
	// rewriting hypermail's internal links to route back through this app.
	if target_resolved_file.ends_with('.html') || target_resolved_file.ends_with('.htm') {
		rewritten := engine.rewrite_archive_links(raw_data.bytestr(), archive_id)
		return app.render_html_archive_template(mut ctx, rewritten)
	}

	// Sniff common inline assets generated during asset splitting steps
	mime_type := match true {
		target_resolved_file.ends_with('.css') { 'text/css' }
		target_resolved_file.ends_with('.png') { 'image/png' }
		target_resolved_file.ends_with('.jpg') { 'image/jpeg' }
		target_resolved_file.ends_with('.jpeg') { 'image/jpeg' }
		target_resolved_file.ends_with('.gif') { 'image/gif' }
		target_resolved_file.ends_with('.txt') { 'text/plain' }
		else { 'application/octet-stream' }
	}

	ctx.set_header(.content_type, mime_type)
	return ctx.send_response_to_client(mime_type, raw_data.bytestr())
}

// ----- web send: admin/member compose-and-send, only when WEBSEND or TRACK is on -----

fn (app &App) websend_enabled() bool {
	return app.ld.config.websend || app.ld.config.track
}

@['/websend']
pub fn (mut app App) websend_form(mut ctx Context) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	if !app.websend_enabled() {
		return ctx.not_found()
	}
	is_admin := app.acting_admin(ctx)
	user := app.ld.users.find_by_id(app.current_user_id(ctx)) or { engine.empty_user() }
	return ctx.html(app.chrome(ctx, 'Web Send', websend_form_body(app, is_admin, user)))
}

@['/websend'; post]
pub fn (mut app App) websend_send(mut ctx Context) veb.Result {
	if !app.logged_in(ctx) {
		return app.redirect(mut ctx, '/login')
	}
	if !app.websend_enabled() {
		return ctx.not_found()
	}
	is_admin := app.acting_admin(ctx)
	user := app.ld.users.find_by_id(app.current_user_id(ctx)) or { engine.empty_user() }

	// A non-admin always sends as themselves; only an admin may choose the From.
	from := if is_admin { form_field(ctx.form, 'From') } else { user.email_primary() }
	// track only when enabled and requested; non-admins can track too if TRACK is on.
	track := app.ld.config.track && form_field(ctx.form, 'track') == 'true'

	// An uploaded image is either embedded inline (non-tracking) or stored and served
	// via the beacon (tracking). Oversized uploads are ignored.
	mut image := ''
	if 'msgimage' in ctx.files && ctx.files['msgimage'].len > 0 {
		d := ctx.files['msgimage'][0].data
		if d.len > 0 && d.len <= max_pic_bytes {
			image = d
		}
	}
	mut embed_image := ''
	mut beacon_id := ''
	if image.len > 0 {
		if track {
			beacon_id = engine.store_beacon_image(app.ld.config, image) or { '' }
		} else {
			embed_image = image
		}
	}

	inp := engine.WebSendInput{
		from:            from
		to:              form_field(ctx.form, 'To')
		subject:         form_field(ctx.form, 'Subject')
		message:         ctx.form['Message'] or { '' } // keep newlines (no trim)
		track:           track
		image:           embed_image
		beacon_image_id: beacon_id
	}
	raw := app.ld.compose_websend(inp)
	plan := app.ld.plan_post_session(raw, '', from, is_admin)

	if plan.decision != .send {
		msg := 'Message not sent: ${plan.decision_str()}' +
			if plan.reason.len > 0 { ' - ${plan.reason}' } else { '' }
		return ctx.html(app.chrome(ctx, 'Web Send', error_body(msg)))
	}

	// Send in the background so the admin gets an immediate response (the C forked).
	n := plan.recipients.len
	ld := app.ld
	mailer := engine.mailer_from_config(app.ld.config)
	spawn fn (ld engine.Listdist, plan engine.PostPlan, raw string, mailer engine.Mailer) {
		ld.deliver_post(plan, raw, mailer) or { eprintln('websend delivery failed: ${err}') }
	}(ld, plan, raw, mailer)

	return ctx.html(app.chrome(ctx, 'Web Send', '<section class="card"><h2>Your message is being sent now</h2><p>Delivering to ${n} recipient(s).</p><p><a href="/websend">Send another</a></p></section>'))
}

// Self-service account creation stays public (the login page links here).
@['/adduser']
pub fn (mut app App) adduser_form(mut ctx Context) veb.Result {
	form := UserForm{
		config:       app.ld.config
		user:         engine.empty_user()
		new_user:     true
		read_only:    false
		acting_admin: app.acting_admin(ctx)
	}
	return ctx.html(app.chrome(ctx, 'Add user', form.render()))
}

// ----- write handlers -----

@['/user/:id/update'; post]
pub fn (mut app App) user_update(mut ctx Context, id string) veb.Result {
	if !app.can_edit(ctx, id) {
		return ctx.request_error('Not authorized')
	}
	is_admin := app.acting_admin(ctx)
	old := app.ld.users.find_by_id(id) or { return ctx.not_found() }

	inp := collect_input(ctx.form, is_admin, false)
	rec := engine.build_record(inp, old, app.ld.config, write_policy(app.ld.config)) or {
		return ctx.html(app.chrome(ctx, 'Update error', error_body(err.msg())))
	}

	old_stem := old.id()
	mut stem := old_stem
	if app.ld.config.filename != 'FIXED' {
		new_last := form_field(ctx.form, 'LastName')
		new_first := form_field(ctx.form, 'FirstName')
		if new_last != old.get_string('LastName') || new_first != old.get_string('FirstName') {
			stem = engine.filename_for(new_last, new_first)
		}
	}

	engine.write_record(app.ld.config, stem, rec) or { return ctx.server_error(err.msg()) }
	if stem != old_stem {
		engine.rename_pics(app.ld.config.user_dir, old_stem, stem, app.ld.config.pictures)
		engine.delete_record(app.ld.config, old_stem) or {}
	}
	app.save_pictures(mut ctx, stem, is_admin, true)
	app.ld.users.reload() or {}
	return app.redirect(mut ctx, '/user/${stem}/form')
}

@['/adduser'; post]
pub fn (mut app App) adduser_create(mut ctx Context) veb.Result {
	is_admin := app.acting_admin(ctx)

	// Anti-spam: non-admin self-service signups must answer the captcha. This is
	// enforced server-side (the form's `required` is only a client hint).
	if !is_admin && !app.ld.config.captcha_ok(form_field(ctx.form, 'ig_captcha')) {
		return ctx.html(app.chrome(ctx, 'Signup', error_body('Your answer about LCWB was incorrect. Use the back button, re-enter your passwords, and try again.')))
	}

	inp := collect_input(ctx.form, is_admin, true)

	primary := form_field(ctx.form, 'Email.Primary').to_lower()
	if primary.len > 0 && app.ld.users.primary_email_exists(primary) {
		return ctx.html(app.chrome(ctx, 'Duplicate', error_body('Duplicate Primary email: ${primary}. Please log in to update instead.')))
	}

	rec := engine.build_record(inp, none, app.ld.config, write_policy(app.ld.config)) or {
		return ctx.html(app.chrome(ctx, 'Add error', error_body(err.msg())))
	}
	stem := engine.filename_for(form_field(ctx.form, 'LastName'), form_field(ctx.form, 'FirstName'))
	engine.write_record(app.ld.config, stem, rec) or { return ctx.server_error(err.msg()) }
	app.save_pictures(mut ctx, stem, is_admin, false)
	app.ld.users.reload() or {}

	// Account emails: a self-service signup gets a validation link; an admin-added
	// account gets a set-password link (unless the admin ticked "no email").
	if new_user := app.ld.users.find_by_id(stem) {
		mailer := engine.mailer_from_config(app.ld.config)
		if is_admin {
			if form_field(ctx.form, 'ig_noemail') == '' {
				app.ld.send_setpass_email(new_user, true, mailer) or {}
			}
		} else {
			app.ld.send_validate_email(new_user, mailer) or {}
		}
	}
	return app.redirect(mut ctx, '/login')
}

@['/user/:id/delete'; post]
pub fn (mut app App) user_delete(mut ctx Context, id string) veb.Result {
	if !app.can_edit(ctx, id) {
		return ctx.request_error('Not authorized')
	}
	old := app.ld.users.find_by_id(id) or { return ctx.not_found() }
	engine.delete_record(app.ld.config, old.id()) or { return ctx.server_error(err.msg()) }
	app.ld.users.reload() or {}
	// deleting your own record ends your session
	if app.current_user_id(ctx) == id {
		if sid := ctx.get_cookie(session_cookie) {
			app.sessions.destroy(sid)
		}
		app.clear_session_cookie(mut ctx)
		return app.redirect(mut ctx, '/login')
	}
	return app.redirect(mut ctx, '/users')
}

// ----- helpers -----

// write_policy is the USAFA field allowlist for the generic write loop. Adding a
// new form field requires adding it here on purpose: the list is what a non-admin
// (owner_fields) or admin (admin_fields) may set, and anything absent is dropped.
fn write_policy(cfg engine.Config) engine.WritePolicy {
	mut owner := ['FirstName', 'NickName', 'SpouseName', 'Spouse', 'Company', 'BDate',
		'Squadron', 'Address.City', 'Address.State', 'Address.Zip', 'Phone.Home',
		'Phone.Mobile', 'Phone.Business']
	if cfg.has_field('Nee') {
		owner << 'Nee'
	}
	mut admin := ['Deceased', 'Admin', 'Passlist', 'Moderated']
	if cfg.has_field('BadEmails') {
		admin << 'BadEmails'
	}
	return engine.WritePolicy{
		owner_fields: owner
		admin_fields: admin
	}
}

fn collect_input(form map[string]string, is_admin bool, is_add bool) engine.UserInput {
	mut groups := []string{}
	for k, v in form {
		if k.starts_with('grp:') && v.to_lower() in ['on', 'true', 'yes', '1', 'checked'] {
			groups << k[4..]
		}
	}
	return engine.UserInput{
		is_admin: is_admin
		is_add:   is_add
		fields:   form.clone()
		groups:   groups
	}
}

// websend_form_body renders the compose form (ports the web_send form). Admins see
// every group plus NUNTIO (force-all) and a From choice; a member sees ALL plus the
// groups they belong to and sends as themselves.
fn websend_form_body(app &App, is_admin bool, user engine.User) string {
	mut to_opts := ['<label><input type="radio" name="To" value="ALL" checked> ALL</label>']
	if is_admin {
		to_opts << '<label><input type="radio" name="To" value="NUNTIO"> NUNTIO (everyone, incl. opted-out)</label>'
	}
	for g in app.ld.config.configured_group_names() {
		if is_admin || user.is_in_group(g) {
			gv := engine.html_attr_escape(g)
			to_opts << '<label><input type="radio" name="To" value="${gv}"> ${engine.html_escape(g)}</label>'
		}
	}

	mut from_field := ''
	if is_admin {
		mut opts := '<option value="Administrator">Administrator</option>'
		if user.email_primary().len > 0 {
			ev := engine.html_attr_escape(user.email_primary())
			opts += '<option value="${ev}">${engine.html_escape(user.full_name())} &lt;${engine.html_escape(user.email_primary())}&gt;</option>'
		}
		from_field = '<p>From: <select name="From">${opts}</select></p>'
	} else {
		from_field = '<p>From: ${engine.html_escape(user.full_name())} &lt;${engine.html_escape(user.email_primary())}&gt;</p>'
	}

	mut track_field := ''
	if is_admin && app.ld.config.track {
		track_field = '<p>Track message: <label><input type="radio" name="track" value="true"> Yes</label> <label><input type="radio" name="track" value="" checked> No</label></p>'
	}

	return '
		<section class="card">
			<h2>Web Send</h2>
			<form method="post" action="/websend" enctype="multipart/form-data">
				<p>To:</p>
				<div class="websend-groups">${to_opts.join('\n')}</div>
				${from_field}
				<p>Subject: <input name="Subject" size="50" type="text"></p>
				<p>Message: <i>(plain text; a {[MEDIA]} tag marks where an image/beacon goes)</i></p>
				<textarea name="Message" cols="80" rows="15"></textarea>
				${track_field}
				<p>Image: <input type="file" accept="image/*" name="msgimage"></p>
				<p><input type="submit" value="Send"></p>
			</form>
		</section>
	'
}

// save_pictures applies picture removals and uploads for a record stem (ports the
// save_pic block plus the pic<N>rm removals). Admin-only slots (configured name
// starting with '!') are enforced server-side, not just hidden in the form. Empty
// file parts are skipped so an unchanged form never clobbers an existing picture.
fn (mut app App) save_pictures(mut ctx Context, stem string, is_admin bool, allow_remove bool) {
	np := app.ld.config.pictures
	for n in 1 .. np + 1 {
		name := if n == 1 { app.ld.config.pic_name1 } else { app.ld.config.pic_name2 }
		key := 'pic${n}'
		mut upload_bytes := 0
		mut upload_data := ''
		if key in ctx.files && ctx.files[key].len > 0 {
			upload_data = ctx.files[key][0].data
			upload_bytes = upload_data.len
		}
		rm := form_field(ctx.form, 'pic${n}rm') != ''
		op := engine.pic_op(name.starts_with('!'), is_admin, allow_remove, rm, upload_bytes,
			max_pic_bytes)
		match op {
			.save {
				engine.save_pic(app.ld.config.user_dir, stem, n, upload_data) or {
					app.ld.debug('save_pic failed for ${stem} pic${n}: ${err}')
				}
			}
			.remove {
				engine.remove_pic(app.ld.config.user_dir, stem, n)
			}
			.skip {}
		}
	}
}

fn error_body(msg string) string {
	return '
		<section class="card">
			<h1>Could not save</h1>
			<p>${engine.html_escape(msg)}</p>
			<p>Use the back button to correct the form and try again.</p>
			<p><a href="/users">Back to list</a></p>
		</section>
	'
}
