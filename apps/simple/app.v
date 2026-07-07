module simple

import veb
import engine

pub struct Context {
	veb.Context
}

pub struct App {
pub mut:
	ld engine.Listdist
}

pub fn defaults(user_dir string) engine.Config {
	base := engine.base_config(user_dir)
	return engine.Config{
		...base
		app_key: 'simple'
		prog_name: 'Simple Listdist'
		list_prefix: 'simple'
	}
}

pub fn new_app(config_path string, user_dir_override string) !&App {
	config := engine.load_config(defaults(user_dir_override), config_path, user_dir_override)!
	ld := engine.new_listdist(config)!
	return &App{
		ld: ld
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
	println('Listening on http://${host}:${port}')

	veb.run_at[App, Context](mut app,
		host: host
		port: port
	)!
}
