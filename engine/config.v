module engine

import os
import x.json2

pub const default_footer = 'Powered by listdist; written by Geoff'
pub const default_hypermail = '/usr/local/bin/hypermail'
pub const default_envfrom = 'BOUNCES'
pub const default_filename = 'NAME'
pub const default_tagline = 'An easy to use mailing list manager'
pub const default_userdir = 'USERS'
pub const default_web_host = '127.0.0.1'
pub const default_web_port = 8081

pub struct Config {
pub:
	app_key          string
	prog_name        string
	domain_name      string
	list_prefix      string
	user_dir         string
	site_url         string
	web_host         string
	web_port         int
	base_path        string
	list_admin       string
	sys_from         string
	env_from         string
	smtp_server      string
	smtp_user        string
	smtp_pass        string
	sendmail_path    string
	subject          string
	subj_pass        string
	admin_pass       string
	key              string
	spool_dir        string
	log_file         string
	debug_file       string
	lock_file        string
	background_color string
	background_image string
	deceased_color   string
	favicon          string
	footer           string
	filename         string
	hypermail        string
	tagline          string
	sort_field       string
	msys_name        string
	captcha_q        string
	captcha_a        string
	pic_name1        string
	pic_name2        string
	archive          int
	pictures         int
	list_users       int
	list_locked      int
	mail_port        int
	max_message      int
	moderated        string
	multi_sleep      int
	single_sleep     int
	no_login         bool
	websend          bool
	sendmail         bool
	genlist          bool
	hide_from        bool
	drop_dkim        bool
	hash_pass        bool
	track            bool
	rewrite_msgid    bool
	rewrite_domains  []string
	single_send_domains []string
	fields           []string
	field_groups     []string
	groups           []GroupConfig
	config_file      string
	config_dir       string
}

pub struct GroupConfig {
pub:
	name       string
	admin_only bool
	list_only  bool
	raw        string
}

pub fn base_config(user_dir string) Config {
	return Config{
		app_key: 'base'
		prog_name: 'Listdist'
		domain_name: ''
		list_prefix: ''
		user_dir: if user_dir.len > 0 { user_dir } else { default_userdir }
		site_url: ''
		web_host: default_web_host
		web_port: default_web_port
		base_path: ''
		list_admin: ''
		sys_from: ''
		env_from: default_envfrom
		subject: ''
		subj_pass: ''
		admin_pass: ''
		key: ''
		spool_dir: '.'
		log_file: ''
		debug_file: ''
		lock_file: ''
		background_color: ''
		background_image: ''
		deceased_color: ''
		favicon: ''
		footer: default_footer
		filename: default_filename
		hypermail: default_hypermail
		tagline: default_tagline
		sort_field: 'LastName'
		pic_name1: 'PICTURE 1'
		pic_name2: 'PICTURE 2'
		archive: 0
		pictures: 0
		list_users: 1
		list_locked: 0
		mail_port: 25
		max_message: 0
		moderated: 'LIST'
		multi_sleep: 10
		single_sleep: 15
		no_login: false
		websend: false
		sendmail: false
		genlist: false
		hide_from: false
		drop_dkim: false
		hash_pass: true
		track: false
		rewrite_msgid: false
		rewrite_domains: []string{}
		single_send_domains: []string{}
		fields: []string{}
		field_groups: []string{}
		groups: []GroupConfig{}
		config_file: ''
		config_dir: ''
	}
}

pub fn load_config(defaults Config, config_path string, user_dir_override string) !Config {
	mut cfg := defaults

	if config_path.len > 0 {
		// Resolve to a real absolute path at startup so every path derived from the
		// config dir (USERDIR, SPOOLDIR, logs, ...) is absolute and independent of
		// the process working directory (which the MTA sets to its own, not ours).
		resolved := os.real_path(resolve_config_path(config_path))
		text := os.read_file(resolved)!
		root := json2.decode[json2.Any](text)!
		cfg = apply_config_json(cfg, root)
		cfg = Config{ ...cfg, config_file: resolved, config_dir: os.dir(resolved) }
		cfg = normalize_config_paths(cfg)
	} else {
		cfg = Config{ ...cfg, config_dir: os.getwd() }
	}

	if user_dir_override.len > 0 {
		cfg = Config{ ...cfg, user_dir: os.abs_path(user_dir_override) }
	}

	if cfg.user_dir.len == 0 {
		return error('USERDIR is not configured')
	}

	// Match the C: when SYSFROM is not configured, derive it as
	// "<LISTPREFIX>-bounces@<DOMAINNAME>".
	if cfg.sys_from.trim_space().len == 0 && cfg.list_prefix.len > 0 && cfg.domain_name.len > 0 {
		cfg = Config{
			...cfg
			sys_from: '${cfg.list_prefix}-bounces@${cfg.domain_name}'
		}
	}

	debug_config(cfg)
	return cfg
}

// debug_config dumps the loaded configuration (ports the C's "read config" debug
// block). No-op unless DEBUGFILE is set.
fn debug_config(cfg Config) {
	if cfg.debug_file.len == 0 {
		return
	}
	cfg_debug(cfg, 'read config')
	mode := match cfg.moderated.to_upper() {
		'OPEN' { '  OPEN LIST' }
		'LIST' { '  ONLY LIST' }
		'ALL' { '  MODERATE ALL' }
		'DROP' { '  DROP UNKNOWN' }
		else { '  mode ${cfg.moderated}' }
	}
	cfg_debug(cfg, mode)
	cfg_debug(cfg, '  listprefix is ${cfg.list_prefix}')
	cfg_debug(cfg, '  domainname is ${cfg.domain_name}')
	cfg_debug(cfg, '  spooldir is ${cfg.spool_dir}')
	cfg_debug(cfg, '  theurl is ${cfg.site_url}')
	cfg_debug(cfg, '  key is ${if cfg.key.len > 0 { '[set, ${cfg.key.len} chars]' } else { '[EMPTY]' }}')
	cfg_debug(cfg, '  userdir is ${cfg.user_dir}')
	cfg_debug(cfg, '  listadmin is ${cfg.list_admin}')
	cfg_debug(cfg, '  sysfrom is ${cfg.sys_from}')
	cfg_debug(cfg, '  envfrom is ${cfg.env_from}')
	cfg_debug(cfg, '  subject is ${cfg.subject}')
	archive := if cfg.archive == 0 { 'OFF' } else if cfg.archive == 1 { 'ON' } else { 'COMBINED' }
	cfg_debug(cfg, '  archive is ${archive}')
	cfg_debug(cfg, '  websend is ${if cfg.websend { 'ON' } else { 'OFF' }}')
	cfg_debug(cfg, '  rewritedomains is ${cfg.rewrite_domains}')
}

// invoked_path returns the path this process was actually invoked as,
// preserving a symlink's own name/location - unlike os.executable(), which on
// Linux reads /proc/self/exe and always returns the fully-resolved real
// underlying file, discarding which symlink (if any) was used to invoke it.
// This is what the "one binary can serve many lists by name" pattern needs
// (see derive_config_path and resolve_dot_prefixed's caller): a binary
// deployed as several differently-named symlinks (79mail -> listdist, 82mail
// -> listdist, ...) should have each one look for its own name's .conf/.log/
// .debug, not the shared target's name.
//
// Handles the invocation shapes that matter in practice:
//   - argv[0] containing '/' (a relative or absolute path): resolved against
//     the current working directory via pure lexical path-cleanup
//     (os.abs_path - joins/cleans ./ and ../ segments, does not touch the
//     filesystem or dereference any symlink).
//   - a bare command name (invoked via $PATH, e.g. just "79mail" with no
//     slash at all): search $PATH ourselves, since the OS does not remember
//     which PATH entry was used once the process is already running.
//   - if neither yields anything (e.g. os.args is somehow empty), falls back
//     to the resolved os.executable() path - better than nothing.
pub fn invoked_path() string {
	if os.args.len == 0 || os.args[0].len == 0 {
		return os.real_path(os.executable())
	}
	return invoked_path_from_argv0(os.args[0])
}

// invoked_path_from_argv0 is invoked_path's logic, taking argv[0] as a plain
// parameter so it's testable without needing to control the real process's
// argv.
fn invoked_path_from_argv0(argv0 string) string {
	if argv0.contains('/') {
		return os.abs_path(argv0)
	}
	// bare command name (invoked via $PATH): find_abs_path_of_executable does
	// the PATH search and confirms it's actually an executable file, without
	// dereferencing any symlink found along the way.
	found := os.find_abs_path_of_executable(argv0) or { return os.real_path(os.executable()) }
	return found
}

// set_base_path normalizes BASEPATH: a leading slash is added if missing, and
// a trailing slash is stripped (so cfg.url('/x') never produces a doubled or
// missing slash) - "/usafa79", "usafa79", and "/usafa79/" all normalize to the
// same "/usafa79". Empty/unset stays empty (root, today's behavior).
fn set_base_path(cfg Config, root json2.Any) Config {
	mut v := (get_string(root, 'BASEPATH') or { return cfg }).trim_space()
	v = v.trim_string_right('/')
	if v.len > 0 && !v.starts_with('/') {
		v = '/${v}'
	}
	return Config{
		...cfg
		base_path: v
	}
}

// url builds an absolute-from-root path with BASEPATH prefixed. Used only by
// callers that have no "final rendered HTML page" to run through
// rewrite_base_path below - the two emailed account-action links
// (lifecycle.v) and the tracking beacon URL (dist.v), which are standalone
// strings (an email body, an image src), not part of a page this app itself
// renders and returns via chrome(). Every other internal link/action/src in
// the app is written as a plain unprefixed path ("/login") and gets BASEPATH
// applied once, centrally, by rewrite_base_path - see that function; don't
// call .url() from web-page-rendering code, or the prefix gets applied twice.
pub fn (cfg Config) url(path string) string {
	return '${cfg.base_path}${path}'
}

// rewrite_base_path prefixes every internal absolute link/action/src/
// background-image URL in a fully-rendered page with BASEPATH, so the page
// keeps working when this app is reverse-proxied under a URL sub-path (e.g.
// "/usafa79") rather than served at its own domain root. This is the single
// place BASEPATH gets applied to web output: page-building code throughout
// the app always writes plain paths ("/login", "/users/sort/...") exactly as
// if BASEPATH were unset, and this rewrites the finished page once, right
// before it goes to the client - there is deliberately no per-link plumbing
// to remember elsewhere. A no-op when BASEPATH is unset (the default).
//
// Why this works at all: the reverse proxy is expected to strip BASEPATH
// before forwarding a request here (this app's own routes are registered and
// matched unprefixed, e.g. "/login", not "/usafa79/login" - there is no way
// to make veb's attribute-based routing itself prefix-aware, since the path
// it dispatches on is captured before any of this app's code runs). BASEPATH
// therefore only needs to affect what this app tells the *browser* to
// request next: the browser's follow-up request goes back through the proxy
// at the prefixed path, which the proxy strips again before it reaches this
// app - so this rewrite and the proxy's stripping are two halves of the same
// round trip.
pub fn (cfg Config) rewrite_base_path(html string) string {
	if cfg.base_path.len == 0 {
		return html
	}
	mut out := html
	for needle in ['href="/', ' action="/', 'formaction="/', 'src="/', "url('/"] {
		replacement := '${needle[..needle.len - 1]}${cfg.base_path}/'
		out = out.replace(needle, replacement)
	}
	return out
}

// resolve_config_path decides what file an explicit -c value actually refers
// to, matching how -c/-f-style flags behave in most tools: an explicit path is
// taken literally, not silently substituted, since second-guessing it risks
// loading the wrong file without any error at all.
//
//   - A path already ending in ".conf" is used exactly as given - already
//     unambiguous, so no guessing.
//   - Otherwise, the literal path is tried first: if a file by exactly that
//     name exists, that's what's meant (e.g. -c foo where "foo" is a real
//     file on disk). Only if it doesn't exist is ".conf" appended as the
//     conventional fallback, so `-c foo` also works from nothing but the bare
//     name without requiring you to type the extension.
pub fn resolve_config_path(path string) string {
	if path.ends_with('.conf') {
		return path
	}
	if os.exists(path) {
		return path
	}
	return '${path}.conf'
}

// resolve_dot_prefixed expands a LOGFILE/DEBUGFILE value that starts with "."
// (e.g. ".debug", ".log") into "<executable-name><value>" (e.g.
// "79mailV.debug"), mirroring the same "name it after me" convention used to
// find the config file itself when no -c is given (see derive_config_path in
// main.v). The exe name is passed in rather than looked up here so this stays
// a pure, testable function; the real caller passes os.file_name(os.executable()).
// Left as an ordinary relative filename afterward, so it still resolves
// against the config directory exactly like any other relative
// LOGFILE/DEBUGFILE value via make_abs_path.
fn resolve_dot_prefixed(path string, exe_name string) string {
	if !path.starts_with('.') || exe_name.len == 0 {
		return path
	}
	return '${exe_name}${path}'
}

fn normalize_config_paths(cfg Config) Config {
	base := cfg.config_dir
	exe_name := os.file_name(invoked_path())
	return Config{
		...cfg
		user_dir: make_abs_path(base, cfg.user_dir)
		log_file: make_abs_path(base, resolve_dot_prefixed(cfg.log_file, exe_name))
		debug_file: make_abs_path(base, resolve_dot_prefixed(cfg.debug_file, exe_name))
		lock_file: make_abs_path(base, cfg.lock_file)
		spool_dir: make_abs_path(base, cfg.spool_dir)
	}
}

fn make_abs_path(base string, path string) string {
	if path.len == 0 { return path }
	if os.is_abs_path(path) { return path }
	// abs_path resolves against the (absolute) base's parent via join, then against
	// cwd only as a last resort; join with base first to honor the config dir.
	return os.abs_path(os.join_path(base, path))
}

fn apply_config_json(cfg Config, root json2.Any) Config {
	mut out := cfg
	out = set_string(out, root, 'ADMINPASS')
	out = set_string(out, root, 'CAPTCHAQ')
	out = set_string(out, root, 'CAPTCHAA')
	out = set_archive(out, root)
	out = set_base_path(out, root)
	out = set_string(out, root, 'BACKGROUNDCOLOR')
	out = set_string(out, root, 'BACKGROUNDIMAGE')
	out = set_string(out, root, 'DECEASEDCOLOR')
	out = set_string(out, root, 'DOMAINNAME')
	out = set_string(out, root, 'ENVFROM')
	out = set_bool(out, root, 'DROPDKIM')
	out = set_string(out, root, 'FAVICON')
	out = set_fields(out, root)
	out = set_string(out, root, 'FILENAME')
	out = set_string(out, root, 'FOOTER')
	out = set_bool(out, root, 'GENLIST')
	out = set_groups(out, root)
	out = set_bool(out, root, 'HIDEFROM')
	out = set_bool(out, root, 'HASHPASS')
	out = set_string(out, root, 'HYPERMAIL')
	out = set_string(out, root, 'KEY')
	out = set_string(out, root, 'LISTADMIN')
	out = set_int(out, root, 'LISTLOCKED')
	out = set_locked(out, root)
	out = set_string(out, root, 'LISTPREFIX')
	out = set_list_users(out, root)
	out = set_string(out, root, 'LOCKFILE')
	out = set_string(out, root, 'LOCK_FILE')
	out = set_string(out, root, 'LOGFILE')
	out = set_string(out, root, 'DEBUGFILE')
	out = set_string(out, root, 'MSYSNAME')
	out = set_int(out, root, 'MAILPORT')
	out = set_int(out, root, 'MAXMESSAGE')
	out = set_string(out, root, 'MODERATED')
	out = set_int(out, root, 'MULTISLEEP')
	out = set_bool(out, root, 'NOLOGIN')
	out = set_int(out, root, 'PICTURES')
	out = set_string(out, root, 'PICNAME1')
	out = set_string(out, root, 'PICNAME2')
	out = set_string(out, root, 'PICTURENAME1')
	out = set_string(out, root, 'PICTURENAME2')
	out = set_pictures(out, root)
	out = set_string(out, root, 'PROGNAME')
	out = set_bool(out, root, 'REWRITEMSGID')
	out = set_domain_list(out, root, 'REWRITEDOMAINS')
	out = set_bool(out, root, 'SENDMAIL')
	out = set_bool(out, root, 'USESENDMAIL')
	out = set_domain_list(out, root, 'SINGLESENDDOMAINS')
	out = set_int(out, root, 'SINGLESLEEP')
	out = set_string(out, root, 'SITEURL')
	out = set_string(out, root, 'HOST')
	out = set_int(out, root, 'PORT')
	out = set_string(out, root, 'SORTFIELD')
	out = set_string(out, root, 'SMTPSERVER')
	out = set_string(out, root, 'SMTPUSER')
	out = set_string(out, root, 'SMTPPASS')
	out = set_string(out, root, 'SENDMAILPATH')
	out = set_string(out, root, 'SPOOLDIR')
	out = set_string(out, root, 'SUBJECT')
	out = set_string(out, root, 'SUBJPASS')
	out = set_string(out, root, 'SYSFROM')
	out = set_string(out, root, 'TAGLINE')
	out = set_bool(out, root, 'TRACK')
	out = set_string(out, root, 'USERDIR')
	out = set_bool(out, root, 'WEBSEND')
	return out
}

fn get_any(root json2.Any, key string) ?json2.Any {
	if root is map[string]json2.Any {
		if key in root { return root[key] or { return none } }
	}
	return none
}

fn get_string(root json2.Any, key string) ?string { v := get_any(root, key) or { return none }; return any_to_string(v) }
fn get_int(root json2.Any, key string) ?int {
	v := get_any(root, key) or { return none }
	match v { i64 { return int(v) } f64 { return int(v) } string { return v.int() } bool { return if v { 1 } else { 0 } } else { return 0 } }
}
fn get_bool(root json2.Any, key string) ?bool { v := get_any(root, key) or { return none }; return config_bool(v) }
fn get_string_array(root json2.Any, key string) ?[]string { v := get_any(root, key) or { return none }; return any_to_string_array(v) }

fn config_bool(v json2.Any) bool {
	match v { bool { return v } string { return v.to_lower() in ['yes','on','true','1','locked'] } i64 { return v != 0 } f64 { return v != 0.0 } else { return false } }
}

fn set_string(cfg Config, root json2.Any, key string) Config {
	value := get_string(root, key) or { return cfg }
	return match key {
		'ADMINPASS' { Config{ ...cfg, admin_pass: value } }
		'CAPTCHAA' { Config{ ...cfg, captcha_a: value } }
		'CAPTCHAQ' { Config{ ...cfg, captcha_q: value } }
		'BACKGROUNDCOLOR' { Config{ ...cfg, background_color: value } }
		'BACKGROUNDIMAGE' { Config{ ...cfg, background_image: value } }
		'DECEASEDCOLOR' { Config{ ...cfg, deceased_color: value } }
		'DOMAINNAME' { Config{ ...cfg, domain_name: value } }
		'ENVFROM' { Config{ ...cfg, env_from: value } }
		'FAVICON' { Config{ ...cfg, favicon: value } }
		'FILENAME' { Config{ ...cfg, filename: value } }
		'FOOTER' { Config{ ...cfg, footer: value } }
		'HYPERMAIL' { Config{ ...cfg, hypermail: value } }
		'KEY' { Config{ ...cfg, key: value } }
		'LISTADMIN' { Config{ ...cfg, list_admin: value } }
		'LISTPREFIX' { Config{ ...cfg, list_prefix: value } }
		'LOCKFILE' { Config{ ...cfg, lock_file: value } }
		'LOCK_FILE' { Config{ ...cfg, lock_file: value } }
		'LOGFILE' { Config{ ...cfg, log_file: value } } 'DEBUGFILE' { Config{ ...cfg, debug_file: value } }
		'HOST' { Config{ ...cfg, web_host: value } }
		'MODERATED' { Config{ ...cfg, moderated: value } }
		'MSYSNAME' { Config{ ...cfg, msys_name: value } }
		'PICNAME1' { Config{ ...cfg, pic_name1: value } }
		'PICNAME2' { Config{ ...cfg, pic_name2: value } }
		'PICTURENAME1' { Config{ ...cfg, pic_name1: value } }
		'PICTURENAME2' { Config{ ...cfg, pic_name2: value } }
		'PROGNAME' { Config{ ...cfg, prog_name: value } }
		'SITEURL' { Config{ ...cfg, site_url: value } }
		'SORTFIELD' { Config{ ...cfg, sort_field: value } }
		'SENDMAILPATH' { Config{ ...cfg, sendmail_path: value } }
		'SMTPSERVER' { Config{ ...cfg, smtp_server: value } }
		'SMTPUSER' { Config{ ...cfg, smtp_user: value } }
		'SMTPPASS' { Config{ ...cfg, smtp_pass: value } }
		'SPOOLDIR' { Config{ ...cfg, spool_dir: value } }
		'SUBJECT' { Config{ ...cfg, subject: value } }
		'SUBJPASS' { Config{ ...cfg, subj_pass: value } }
		'SYSFROM' { Config{ ...cfg, sys_from: value } }
		'TAGLINE' { Config{ ...cfg, tagline: value } }
		'USERDIR' { Config{ ...cfg, user_dir: value } }
		else { cfg }
	}
}

fn set_int(cfg Config, root json2.Any, key string) Config {
	value := get_int(root, key) or { return cfg }
	return match key { 'LISTLOCKED' { Config{ ...cfg, list_locked: value } } 'LOCKED' { Config{ ...cfg, list_locked: value } } 'MAILPORT' { Config{ ...cfg, mail_port: value } } 'MAXMESSAGE' { Config{ ...cfg, max_message: value } } 'MULTISLEEP' { Config{ ...cfg, multi_sleep: value } } 'PICTURES' { Config{ ...cfg, pictures: value } } 'PORT' { Config{ ...cfg, web_port: value } } 'SINGLESLEEP' { Config{ ...cfg, single_sleep: value } } else { cfg } }
}

fn set_bool(cfg Config, root json2.Any, key string) Config {
	value := get_bool(root, key) or { return cfg }
	return match key { 'DROPDKIM' { Config{ ...cfg, drop_dkim: value } } 'GENLIST' { Config{ ...cfg, genlist: value } } 'HASHPASS' { Config{ ...cfg, hash_pass: value } } 'HIDEFROM' { Config{ ...cfg, hide_from: value } } 'NOLOGIN' { Config{ ...cfg, no_login: value } } 'REWRITEMSGID' { Config{ ...cfg, rewrite_msgid: value } } 'SENDMAIL' { Config{ ...cfg, sendmail: value } } 'USESENDMAIL' { Config{ ...cfg, sendmail: value } } 'TRACK' { Config{ ...cfg, track: value } } 'WEBSEND' { Config{ ...cfg, websend: value } } else { cfg } }
}

// set_pictures derives the picture count from the number of PICTURENAME entries
// present in the config (the C increments pPICTURES for each PICTURENAME1/2),
// rather than from whether the (defaulted) label strings are non-empty. An
// explicit PICTURES value is respected as a floor.
fn set_pictures(cfg Config, root json2.Any) Config {
	mut n := 0
	if _ := get_any(root, 'PICTURENAME1') {
		n++
	} else if _ := get_any(root, 'PICNAME1') {
		n++
	}
	if _ := get_any(root, 'PICTURENAME2') {
		n++
	} else if _ := get_any(root, 'PICNAME2') {
		n++
	}
	if n > cfg.pictures {
		return Config{
			...cfg
			pictures: n
		}
	}
	return cfg
}

// set_locked maps LOCKED the way the C does: CHECK/VERIFY/VALIDATE -> 1,
// YES/ON/true -> 2, NONEW -> 3, otherwise a numeric value. Accepts a JSON string,
// boolean, or number.
fn set_locked(cfg Config, root json2.Any) Config {
	s := (get_string(root, 'LOCKED') or { return cfg }).trim_space().to_lower()
	mut v := cfg.list_locked
	if s in ['check', 'verify', 'validate'] {
		v = 1
	} else if s in ['yes', 'on', 'true'] {
		v = 2
	} else if s == 'nonew' {
		v = 3
	} else {
		v = s.int()
	}
	return Config{
		...cfg
		list_locked: v
	}
}

fn set_archive(cfg Config, root json2.Any) Config {
	value := get_string(root, 'ARCHIVE') or { return cfg }
	s := value.to_lower()
	mut archive := cfg.archive
	if s in ['yes', 'split', 'on', 'true', '1'] { archive = 1 }
	if s.starts_with('comb') { archive = 2 }
	return Config{ ...cfg, archive: archive }
}

fn set_list_users(cfg Config, root json2.Any) Config {
	value := get_string(root, 'LISTUSERS') or { return cfg }
	s := value.to_lower()
	mut n := cfg.list_users
	if s in ['open','all','public','0'] { n = 0 } else if s in ['list','users','members','1'] { n = 1 } else if s in ['admin','admins','2'] { n = 2 } else { n = value.int() }
	return Config{ ...cfg, list_users: n }
}

fn set_fields(cfg Config, root json2.Any) Config {
	values := get_string_array(root, 'FIELDS') or { get_string_array(root, 'FIELD') or { return cfg } }
	mut fields := []string{}
	mut field_groups := []string{}
	for value in values {
		for raw in value.split_any(',:\n') {
			mut field := raw.trim_space()
			if field.len == 0 { continue }
			if field.to_upper().contains('(G)') {
				field = field.replace('(G)', '').replace('(g)', '').trim_space()
				if field.len > 0 { field_groups << field }
			}
			if field.len > 0 { fields << field }
		}
	}
	return Config{ ...cfg, fields: fields, field_groups: field_groups }
}

fn set_groups(cfg Config, root json2.Any) Config {
	values := get_string_array(root, 'GROUPS') or { get_string_array(root, 'GROUP') or { return cfg } }
	mut groups := []GroupConfig{}
	for raw in values { groups << parse_group_config(raw) }
	return Config{ ...cfg, groups: groups }
}

fn parse_group_config(raw string) GroupConfig {
	mut name := raw.trim_space()
	mut admin_only := false
	mut list_only := false
	if name.to_upper().contains('(A)') { admin_only = true; name = name.replace('(A)', '').replace('(a)', '').trim_space() }
	if name.to_upper().contains('(L)') { list_only = true; name = name.replace('(L)', '').replace('(l)', '').trim_space() }
	return GroupConfig{ name: name, admin_only: admin_only, list_only: list_only, raw: raw }
}

fn set_domain_list(cfg Config, root json2.Any, key string) Config {
	value := get_any(root, key) or { return cfg }
	mut domains := []string{}
	match value { []json2.Any { for x in value { domains << any_to_string(x) } } string { if value.to_upper() == 'ALL' { domains << 'ALL' } else { domains = value.split_any(' ,\n\t').filter(it.len > 0) } } else {} }
	return match key { 'REWRITEDOMAINS' { Config{ ...cfg, rewrite_domains: domains } } 'SINGLESENDDOMAINS' { Config{ ...cfg, single_send_domains: domains } } else { cfg } }
}
