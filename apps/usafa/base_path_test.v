module usafa

import engine

// BASEPATH is applied in exactly one place: Config.rewrite_base_path (tested
// thoroughly in engine/config_test.v), called once by chrome() on the
// finished page. Everything that builds a page fragment - login_body,
// banner_html, user_list, UserForm, etc. - is written as if BASEPATH didn't
// exist at all, using plain paths like "/login" regardless of what BASEPATH
// is set to. These tests lock that in: setting BASEPATH must NOT change what
// these lower-level functions themselves produce, since if it did, chrome()
// would end up double-prefixing everything it wraps.
//
// chrome() itself isn't unit-tested here directly: it needs a real
// veb.Context, whose fields are private outside the veb module, so
// constructing a usable fake one isn't practical from this module. It's
// covered by config_test.v's rewrite_base_path tests (the actual logic) plus
// a live end-to-end HTTP check against the running app.

fn bp_app(base_path string) App {
	cfg := engine.Config{
		...engine.base_config('/u')
		base_path: base_path
		prog_name: 'USAFA'
		track:     true
		websend:   true
	}
	return App{
		ld: engine.Listdist{
			config: cfg
		}
	}
}

fn test_login_body_ignores_base_path() {
	// same output regardless of BASEPATH - login_body has no idea BASEPATH
	// exists; chrome() is solely responsible for applying it afterward.
	app_a := bp_app('')
	app_b := bp_app('/usafa79')
	plain := login_body(&app_a, '')
	prefixed := login_body(&app_b, '')
	assert plain == prefixed
	assert plain.contains('action="/login"')
	assert plain.contains('href="/adduser"')
	assert plain.contains('href="/resetpass"')
}

fn test_banner_html_ignores_base_path() {
	mut a := bp_app('')
	mut b := bp_app('/usafa79')
	assert a.banner_html(true) == b.banner_html(true)
	html := a.banner_html(true)
	assert html.contains('href="/login"')
	assert html.contains('href="/websend"')
	assert html.contains('href="/moderation"')
}

fn test_user_list_ignores_base_path() {
	app_a := bp_app('')
	app_b := bp_app('/usafa79')
	plain := user_list(&app_a, '', 'LastName', false, true)
	prefixed := user_list(&app_b, '', 'LastName', false, true)
	assert plain == prefixed
	assert plain.contains('/users/export')
	assert plain.contains('/users/bulk-delete')
	assert plain.contains('/users/sort/')
	assert plain.contains('/logout')
}
