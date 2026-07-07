module usafa

import veb
import engine

// form_field reads a form value, defaulting to '' when absent - a small
// convenience over the `ctx.form['name'] or { '' }` pattern used everywhere
// else, for the couple of call sites that want it as an expression.
fn form_field(form map[string]string, name string) string {
	return form[name] or { '' }
}

// banner_html renders the top nav bar. `logged_in` gates the admin-facing
// links (member list, web send, moderation) so a signed-out visitor only
// sees the login link. The brand link always points at /login rather than
// "/" (there's no separate dashboard route) - for a signed-in visitor that
// just bounces straight through to /users, so it still works as a "home"
// link without ever showing the word "Login" while already signed in.
pub fn (app &App) banner_html(logged_in bool) string {
	mut items := []string{}
	items << '<a href="/login">${engine.html_escape(app.ld.config.prog_name)}</a>'
	if logged_in {
		items << '<a href="/users">Members</a>'
		if app.ld.config.archive > 0 {
			items << '<a href="/archives">Archives</a>'
		}
		if app.ld.config.websend || app.ld.config.track {
			items << '<a href="/websend">Web Send</a>'
		}
		pending := app.ld.list_held_messages().len
		mod_label := if pending > 0 { 'Moderation (${pending})' } else { 'Moderation' }
		items << '<a href="/moderation">${mod_label}</a>'
		items << '<form method="post" action="/logout" class="inline"><input type="submit" value="Logout"></form>'
	} else {
		items << '<a href="/login">Login</a>'
	}
	return '<nav class="banner">${items.join(" ")}</nav>'
}

// chrome wraps a page body in the shared engine.page layout (title, CSS,
// background/favicon config, and the nav banner), then applies BASEPATH once
// to the finished page - the single place that happens; see
// Config.rewrite_base_path and base_path_test.v.
pub fn (mut app App) chrome(ctx &Context, title string, body string) string {
	cfg := app.ld.config
	page := engine.page_opts(title, body, engine.PageOpts{
		background_color: cfg.background_color
		background_image: cfg.background_css_url()
		favicon:          cfg.favicon
		banner:           app.banner_html(app.logged_in(ctx))
	})
	return cfg.rewrite_base_path(page)
}

// redirect issues a BASEPATH-aware redirect: unlike chrome() (which rewrites
// a whole rendered page), a redirect has no page body to rewrite, so it uses
// Config.url directly on the target path - the same reasoning as the emailed
// account-action links (see Config.url's doc comment).
pub fn (mut app App) redirect(mut ctx Context, path string) veb.Result {
	return ctx.redirect(app.ld.config.url(path), typ: .see_other)
}

// render_html_archive_template serves an already-rendered hypermail HTML page
// from the archive, wrapped in the app's chrome so it keeps the site's
// styling/nav rather than appearing as a bare, unstyled document.
fn (mut app App) render_html_archive_template(mut ctx Context, html string) veb.Result {
	return ctx.html(app.chrome(ctx, 'Archive', html))
}
