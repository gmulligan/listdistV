module usafa

import veb
import engine

pub struct Context {
	veb.Context
}

// before_request runs first for every request (veb's hook for this). Setting
// X-Content-Type-Options: nosniff here, once, covers every route - including
// the picture/track-image responses, whose Content-Type is sniffed from
// uploaded bytes (see sniff_image_type in routes.v) - rather than relying on
// every handler that calls send_response_to_client to remember it itself.
// Cheap defense-in-depth: stops an older/quirkier browser from re-sniffing a
// non-image upload served as image/gif into something it'll execute.
pub fn (mut ctx Context) before_request() {
	ctx.set_custom_header('X-Content-Type-Options', 'nosniff') or {}
}

pub struct App {
pub mut:
	ld       engine.Listdist
	sessions engine.SessionStore
}

pub fn defaults(user_dir string) engine.Config {
	base := engine.base_config(user_dir)
	return engine.Config{
		...base
		app_key: 'usafa'
		prog_name: 'USAFA'
		list_prefix: 'usafa'
	}
}

pub fn new_app(config_path string, user_dir_override string) !&App {
	config := engine.load_config(defaults(user_dir_override), config_path, user_dir_override)!
	ld := engine.new_listdist(config)!
	return &App{
		ld:       ld
		sessions: engine.new_session_store(0)
	}
}

pub fn (mut app App) run(host string, port int) ! {
	println('Listdist V web server')
	println('Application: ${app.ld.config.prog_name}')
	println('Config file: ${app.ld.config.config_file}')
	println('User directory: ${app.ld.config.user_dir}')
	println('Users loaded: ${app.ld.users.count()}')
	println('Archive: ${app.ld.config.archive}')
	println('Pictures: ${app.ld.config.pictures}')
	println('List prefix: ${app.ld.config.list_prefix}')
	println('Domain: ${app.ld.config.domain_name}')
	admin_login := if app.ld.config.admin_pass.len > 0 {
		'enabled (email "admin" + ADMINPASS)'
	} else {
		'disabled (set ADMINPASS in config)'
	}
	println('Auth: session cookies + bcrypt; master admin login ${admin_login}')
	println('Listening on http://${host}:${port}')

	veb.run_at[App, Context](mut app,
		host: host
		port: port
	)!
}
