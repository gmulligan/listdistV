module engine

import os

fn load_from_json(json string) Config {
	dir := os.join_path(os.temp_dir(), 'ldcfg_${os.getpid()}_${rand_suffix()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	p := os.join_path(dir, 'c.json')
	os.write_file(p, json) or { panic(err) }
	return load_config(base_config(''), p, '') or { panic('load failed: ${err}') }
}

fn rand_suffix() string {
	return os.getpid().str() + time_ns()
}

fn time_ns() string {
	return '${os.args.len}${os.getpid() % 9973}'
}

fn test_locked_true_is_fully_locked() {
	// C maps LOCKED true -> 2 (fully locked). Regression: V read it as int -> 1.
	cfg := load_from_json('{"USERDIR":"U","LOCKED":true}')
	assert cfg.list_locked == 2
}

fn test_resolve_config_path_dot_conf_is_literal() {
	// already ends in .conf -> used exactly as given, no exists-check at all
	assert resolve_config_path('foo.conf') == 'foo.conf'
	assert resolve_config_path('/a/b/listdist.conf') == '/a/b/listdist.conf'
}

fn test_resolve_config_path_prefers_literal_name_if_it_exists() {
	dir := os.join_path(os.temp_dir(), 'ld_rcp_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	literal := os.join_path(dir, 'foo')
	os.write_file(literal, '{}') or { panic(err) }
	// "foo" exists on disk with no extension -> honored exactly, not "foo.conf"
	assert resolve_config_path(literal) == literal
}

fn test_resolve_config_path_falls_back_to_dot_conf_when_literal_missing() {
	dir := os.join_path(os.temp_dir(), 'ld_rcp2_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	bare := os.join_path(dir, 'foo')
	// neither "foo" nor "foo.conf" exists yet - falls back to suggesting foo.conf
	assert resolve_config_path(bare) == '${bare}.conf'
}

fn test_hashpass_defaults_true() {
	// unset HASHPASS must keep the current (bcrypt) behavior, so an existing
	// config that predates this setting doesn't silently downgrade to plaintext.
	cfg := load_from_json('{"USERDIR":"U"}')
	assert cfg.hash_pass == true
}

fn test_hashpass_explicit_false() {
	cfg := load_from_json('{"USERDIR":"U","HASHPASS":false}')
	assert cfg.hash_pass == false
}

fn test_hashpass_explicit_true() {
	cfg := load_from_json('{"USERDIR":"U","HASHPASS":true}')
	assert cfg.hash_pass == true
}

fn test_web_host_port_defaults() {
	cfg := load_from_json('{"USERDIR":"U"}')
	assert cfg.web_host == default_web_host
	assert cfg.web_port == default_web_port
}

fn test_web_host_port_explicit() {
	cfg := load_from_json('{"USERDIR":"U","HOST":"0.0.0.0","PORT":9090}')
	assert cfg.web_host == '0.0.0.0'
	assert cfg.web_port == 9090
}

fn test_base_path_default_empty() {
	cfg := load_from_json('{"USERDIR":"U"}')
	assert cfg.base_path == ''
	assert cfg.url('/login') == '/login'
}

fn test_base_path_normalizes_leading_and_trailing_slash() {
	assert load_from_json('{"USERDIR":"U","BASEPATH":"/usafa79"}').base_path == '/usafa79'
	assert load_from_json('{"USERDIR":"U","BASEPATH":"usafa79"}').base_path == '/usafa79'
	assert load_from_json('{"USERDIR":"U","BASEPATH":"/usafa79/"}').base_path == '/usafa79'
}

fn test_url_prefixes_path_with_base_path() {
	cfg := load_from_json('{"USERDIR":"U","BASEPATH":"/usafa79"}')
	assert cfg.url('/login') == '/usafa79/login'
	assert cfg.url('/users/sort/LastName/asc') == '/usafa79/users/sort/LastName/asc'
}

fn test_rewrite_base_path_noop_when_unset() {
	cfg := load_from_json('{"USERDIR":"U"}')
	html := '<a href="/login">Login</a><form action="/users">'
	assert cfg.rewrite_base_path(html) == html
}

fn test_rewrite_base_path_covers_every_attribute_kind() {
	cfg := load_from_json('{"USERDIR":"U","BASEPATH":"/usafa79"}')
	html := '<a href="/login">Login</a>' + '<form action="/users">' +
		'<button formaction="/users/export">' + '<img src="/user/jane/pic/1">' +
		"<style>body{background-image: url('/bg');}</style>"
	out := cfg.rewrite_base_path(html)
	assert out.contains('href="/usafa79/login"')
	assert out.contains('action="/usafa79/users"')
	assert out.contains('formaction="/usafa79/users/export"')
	assert out.contains('src="/usafa79/user/jane/pic/1"')
	assert out.contains("url('/usafa79/bg')")
}

fn test_rewrite_base_path_leaves_external_and_mailto_links_alone() {
	cfg := load_from_json('{"USERDIR":"U","BASEPATH":"/usafa79"}')
	html := '<a href="mailto:x@y.com">x</a><a href="https://example.com/z">z</a>'
	assert cfg.rewrite_base_path(html) == html
}

fn test_resolve_dot_prefixed_expands_leading_dot() {
	assert resolve_dot_prefixed('.debug', '79mailV') == '79mailV.debug'
	assert resolve_dot_prefixed('.log', '79mailV') == '79mailV.log'
}

fn test_resolve_dot_prefixed_leaves_other_paths_alone() {
	assert resolve_dot_prefixed('mylog.log', '79mailV') == 'mylog.log'
	assert resolve_dot_prefixed('/abs/path.log', '79mailV') == '/abs/path.log'
	assert resolve_dot_prefixed('', '79mailV') == ''
}

fn test_resolve_dot_prefixed_noop_without_exe_name() {
	// defensive: if the exe name couldn't be determined, don't mangle the path
	assert resolve_dot_prefixed('.debug', '') == '.debug'
}

fn test_logfile_debugfile_dot_prefix_end_to_end() {
	// exercises the real pipeline (normalize_config_paths), using this test
	// binary's own executable name since that's what os.executable() sees here.
	exe_name := os.file_name(os.executable())
	cfg := load_from_json('{"USERDIR":"U","LOGFILE":".log","DEBUGFILE":".debug"}')
	assert cfg.log_file.ends_with('${exe_name}.log')
	assert cfg.debug_file.ends_with('${exe_name}.debug')
}

fn test_invoked_path_with_slash_resolves_against_cwd_not_symlink_target() {
	// this is the whole point of the fix: a path containing '/' must resolve
	// via pure lexical cleanup (cwd + path), never dereferencing a symlink -
	// so if argv0 is a symlink's own path, that's exactly what comes back.
	assert invoked_path_from_argv0('/abs/path/79mail') == '/abs/path/79mail'
	assert invoked_path_from_argv0(os.join_path(os.getwd(), '79mail')) == os.join_path(os.getwd(),
		'79mail')
}

fn test_invoked_path_bare_name_searches_path_and_keeps_symlink_name() {
	dir := os.join_path(os.temp_dir(), 'ld_invoked_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	real_bin := os.join_path(dir, 'listdist')
	os.write_file(real_bin, '#!/bin/sh\n') or { panic(err) }
	os.chmod(real_bin, 0o755) or { panic(err) }
	link := os.join_path(dir, '79mail')
	os.symlink(real_bin, link) or { panic(err) }

	old_path := os.getenv('PATH')
	os.setenv('PATH', '${dir}${os.path_delimiter}${old_path}', true)
	defer {
		os.setenv('PATH', old_path, true)
	}

	// invoked by the symlink's bare name -> must resolve to the symlink's own
	// path (in `dir`, named "79mail"), not silently swapped for "listdist".
	found := invoked_path_from_argv0('79mail')
	assert found == link
	assert os.file_name(found) == '79mail'
}

fn test_locked_check_is_one() {
	cfg := load_from_json('{"USERDIR":"U","LOCKED":"CHECK"}')
	assert cfg.list_locked == 1
}

fn test_locked_nonew_is_three() {
	cfg := load_from_json('{"USERDIR":"U","LOCKED":"NONEW"}')
	assert cfg.list_locked == 3
}

fn test_locked_numeric_passthrough() {
	cfg := load_from_json('{"USERDIR":"U","LOCKED":2}')
	assert cfg.list_locked == 2
}

fn test_pictures_derived_from_names() {
	cfg := load_from_json('{"USERDIR":"U","PICTURENAME1":"!Graduation","PICTURENAME2":"Now"}')
	assert cfg.pic_name1 == '!Graduation'
	assert cfg.pic_name2 == 'Now'
	assert cfg.pictures == 2
}

fn test_single_picture_name() {
	cfg := load_from_json('{"USERDIR":"U","PICTURENAME1":"!Graduation"}')
	assert cfg.pictures == 1
}

fn test_lock_file_underscore_key() {
	cfg := load_from_json('{"USERDIR":"U","LOCK_FILE":"listdist.lock"}')
	assert cfg.lock_file.contains('listdist.lock')
}

fn test_sortfield_msysname_captcha() {
	cfg := load_from_json('{"USERDIR":"U","SORTFIELD":"Squadron","MSYSNAME":"USAFA79","CAPTCHAQ":"2+2?","CAPTCHAA":"4"}')
	assert cfg.sort_field == 'Squadron'
	assert cfg.msys_name == 'USAFA79'
	assert cfg.captcha_q == '2+2?'
	assert cfg.captcha_a == '4'
}

fn test_sortfield_defaults_to_lastname() {
	cfg := load_from_json('{"USERDIR":"U"}')
	assert cfg.sort_field == 'LastName'
}

fn test_sysfrom_derived_when_absent() {
	cfg := load_from_json('{"USERDIR":"U","LISTPREFIX":"usafa79","DOMAINNAME":"listdist.com"}')
	assert cfg.sys_from == 'usafa79-bounces@listdist.com'
}

fn test_captcha_ok_default_lcwb() {
	cfg := base_config('/u') // no CAPTCHAA -> LCWB defaults
	assert cfg.captcha_ok('last')
	assert cfg.captcha_ok('CLASS') // case-insensitive
	assert cfg.captcha_ok(' with ') // trimmed
	assert cfg.captcha_ok('balls')
	assert !cfg.captcha_ok('robot')
	assert !cfg.captcha_ok('') // empty rejected
}

fn test_captcha_ok_configured() {
	cfg := Config{
		...base_config('/u')
		captcha_a: 'blue, Green ,red'
	}
	assert cfg.captcha_ok('blue')
	assert cfg.captcha_ok('GREEN')
	assert cfg.captcha_ok('red')
	assert !cfg.captcha_ok('last') // LCWB no longer accepted when configured
	assert !cfg.captcha_ok('purple')
}
