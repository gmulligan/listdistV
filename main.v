module main

import os
import strings
import engine
import apps.usafa
import apps.simple

struct RuntimeArgs {
	config_path  string
	user_dir     string
	command      string // '', 'post', 'test', 'dispatch', or 'cleanup'
	group        string // --group override for post/test
	from         string // --from override for post/test
	recipient    string // --recipient (envelope recipient) for dispatch
	log_file     string // -l / --logfile override
	debug_file   string // -d / --debugfile override
	mailtest     bool
	mailtest_to  string
	mailtest_via string // '', 'smtp', or 'sendmail'
	fix          bool   // --fix for cleanup: apply changes instead of reporting only
	host         string // --host override for the web server
	port         int    // --port override for the web server (0 = not given)
}

fn main() {
	// Without this, a broken pipe - e.g. sendmail_transmit's p.run() failing to
	// exec (bad SENDMAILPATH, permissions, out of processes/fds, ulimit) and the
	// subsequent stdin_write hitting a pipe nobody's reading - delivers SIGPIPE,
	// whose default disposition is to terminate the process immediately. That's
	// fatal for the one-shot CLI path and, far worse, takes the entire
	// multi-threaded web server down on every connected user because one send
	// attempt failed to start its subprocess. Ignoring it here makes that same
	// failure surface as an ordinary write error, which fd_write already handles
	// by returning early, letting sendmail_transmit report a normal error instead.
	os.signal_ignore(.pipe)

	mut args := parse_args(os.args[1..]) or {
		eprintln('ERROR: ${err}')
		print_usage()
		exit(1)
	}

	// No -c: fall back to the executable's own config, so one binary can serve many
	// lists by name (79mail -> 79mail.conf), matching the C's argv[0].conf and
	// <dir>/listdist.conf fallbacks.
	if args.config_path.len == 0 {
		if derived := derive_config_path() {
			args = RuntimeArgs{
				...args
				config_path: derived
			}
		}
	}

	$if usafa ? {
		mut app := usafa.new_app(args.config_path, args.user_dir) or {
			eprintln('ERROR: ${err}')
			exit(1)
		}
		apply_path_overrides(mut app.ld, args)
		if args.command == 'dispatch' {
			run_dispatch(app.ld, args)
		} else if args.command == 'cleanup' {
			run_cleanup(app.ld, args)
		} else if args.command.len > 0 {
			run_post(app.ld, args)
		}
		if args.mailtest {
			run_mailtest(app.ld.config, args)
		}
		app.run(app.ld.config.web_host, app.ld.config.web_port) or {
			eprintln('ERROR: ${err}')
			exit(1)
		}
		return
	}

	$if simple ? {
		mut app := simple.new_app(args.config_path, args.user_dir) or {
			eprintln('ERROR: ${err}')
			exit(1)
		}
		apply_path_overrides(mut app.ld, args)
		if args.command == 'dispatch' {
			run_dispatch(app.ld, args)
		} else if args.command == 'cleanup' {
			run_cleanup(app.ld, args)
		} else if args.command.len > 0 {
			run_post(app.ld, args)
		}
		if args.mailtest {
			run_mailtest(app.ld.config, args)
		}
		app.run(app.ld.config.web_host, app.ld.config.web_port) or {
			eprintln('ERROR: ${err}')
			exit(1)
		}
		return
	}

	eprintln('ERROR: No application selected.')
	eprintln('Use one of:')
	eprintln('  v -d usafa run . [-c configfile] [/path/to/USERS]')
	eprintln('  v -d simple run . [-c configfile] [/path/to/USERS]')
	exit(1)
}

// run_post reads a message from stdin and either previews the plan (test) or
// distributes it (post), then exits.
fn run_post(ld engine.Listdist, args RuntimeArgs) {
	ld.debug('reading message from stdin')
	raw := read_all_stdin()
	ld.debug('read ${raw.len} bytes from stdin')
	if raw.trim_space().len == 0 {
		eprintln('${args.command}: empty message on stdin')
		exit(1)
	}
	// `post` with no explicit --group behaves like the C's `post`: full inbound
	// dispatch, routing by the message's envelope recipient. An explicit --group (or
	// the `test` dry run) takes the direct-distribution path below.
	if args.command == 'post' && args.group.len == 0 {
		dispatch_message(ld, raw, args.recipient)
		return
	}
	plan := ld.plan_post(raw, args.group, args.from)

	if args.command == 'test' {
		group_label := if plan.group.len > 0 { plan.group } else { '(whole list)' }
		println('from       : ${plan.from}')
		println('group      : ${group_label}')
		println('subject    : ${plan.subject}')
		println('decision   : ${plan.decision_str()}')
		if plan.reason.len > 0 {
			println('reason     : ${plan.reason}')
		}
		println('admin      : ${plan.is_admin}')
		println('recipients : ${plan.recipients.len}')
		for r in plan.recipients {
			println('  ${r}')
		}
		exit(0)
	}

	// command == 'post'
	if plan.decision != .send {
		println('post: ${plan.decision_str()} - ${plan.reason}')
		exit(0)
	}
	mailer := engine.mailer_from_config(ld.config)
	ld.deliver_post(plan, raw, mailer) or {
		eprintln('post: delivery failed: ${err}')
		exit(1)
	}
	println('post: distributed to ${plan.recipients.len} recipient(s)')
	exit(0)
}

// run_cleanup scans every user record in USERDIR and reports data-quality
// issues: duplicate JSON keys (invisible once parsed - a standard decoder
// silently keeps whichever occurrence came last), an Email.Primary that holds
// no real address (e.g. ["ON"] with nothing else - already inert at runtime,
// just misleading on disk), duplicate Groups entries, and records missing a
// LastName/FirstName. With --fix, the first three are corrected and the file
// rewritten; a missing name is reported only, since there's no safe value to
// invent.
fn run_cleanup(ld engine.Listdist, args RuntimeArgs) {
	report := ld.run_cleanup(args.fix) or {
		eprintln('cleanup: ${err}')
		exit(1)
	}

	mut flagged := 0
	for fi in report {
		if !fi.has_issues() {
			continue
		}
		flagged++
		println(fi.file)
		if fi.parse_error.len > 0 {
			println('  parse error: ${fi.parse_error}')
			continue
		}
		if fi.duplicate_keys.len > 0 {
			verb := if args.fix { 'removed' } else { 'found' }
			println('  duplicate keys ${verb}: ${fi.duplicate_keys.join(', ')}')
		}
		if fi.placeholder_primary {
			verb := if args.fix { 'removed' } else { 'found' }
			println('  ${verb} placeholder Email.Primary (no real address on file)')
		}
		if fi.duplicate_groups.len > 0 {
			verb := if args.fix { 'de-duplicated' } else { 'found duplicated' }
			println('  ${verb} group(s): ${fi.duplicate_groups.join(', ')}')
		}
		if fi.missing_name {
			println('  missing LastName or FirstName (not auto-fixable; edit by hand)')
		}
	}

	println('')
	if flagged == 0 {
		println('cleanup: ${report.len} record(s) checked, nothing to report')
	} else if args.fix {
		println('cleanup: ${flagged}/${report.len} record(s) had issues, fixes applied')
	} else {
		println('cleanup: ${flagged}/${report.len} record(s) have issues (dry run - re-run with --fix to apply)')
	}
	exit(0)
}

// run_dispatch reads an inbound message on stdin and routes it by the envelope
// recipient (--recipient, else the To header): bounces/noreply/auto-generated are
// dropped, unsubscribe/misdirected mail is forwarded to the admin, -groups@ emails
// the group list, and anything else is posted through the normal pipeline.
fn run_dispatch(ld engine.Listdist, args RuntimeArgs) {
	ld.debug('reading message from stdin')
	raw := read_all_stdin()
	ld.debug('read ${raw.len} bytes from stdin')
	if raw.trim_space().len == 0 {
		eprintln('dispatch: empty message on stdin')
		exit(1)
	}
	dispatch_message(ld, raw, args.recipient)
}

// dispatch_message resolves the envelope recipient (an explicit override, else the
// message's envelope headers) and routes the message through the inbound handler.
// Shared by the `dispatch` command and by `post` with no --group.
fn dispatch_message(ld engine.Listdist, raw string, recipient_override string) {
	mut recipient := recipient_override
	if recipient.trim_space().len == 0 {
		recipient = engine.parse_message(raw).envelope_recipient(ld.config.list_prefix)
	}
	if recipient.trim_space().len == 0 {
		eprintln('dispatch: no recipient (no envelope/To header matched the list; use --recipient)')
		exit(1)
	}
	action := engine.inbound_action(ld.config, raw, recipient)
	ld.debug('get_to returning ${recipient}')
	ld.debug('\n--DISPATCH-- config=${ld.config.config_file} recipient=${recipient} action=${action}')
	ld.debug('cwd=${os.getwd()} exe=${os.executable()}')
	ld.debug('users loaded=${ld.users.users.len} user_dir=${ld.config.user_dir}')
	for d in ld.users.diagnostics {
		ld.debug('load: ${d}')
	}
	if ld.users.users.len == 0 {
		eprintln('WARNING: 0 users loaded from ${ld.config.user_dir} - check USERDIR and that the mail user can read the record files')
		ld.debug('WARNING: 0 users loaded from ${ld.config.user_dir}')
	}
	mailer := engine.mailer_from_config(ld.config)
	ld.handle_inbound(raw, recipient, false, mailer) or {
		ld.debug('dispatch: ERROR: ${err}')
		eprintln('dispatch: ${err}')
		exit(1)
	}
	println('dispatch: ${action} (recipient ${engine.extract_address(recipient)})')
	exit(0)
}

// read_all_stdin reads the entire stdin stream (get_raw_stdin only returns one
// line on POSIX). get_raw_line keeps the trailing newline and returns '' at EOF.
// read_all_stdin reads the entire message from stdin. Accumulates into a builder;
// the previous version used `content += line`, which is O(n^2) and stalls for many
// seconds on large messages (big attachments).
fn read_all_stdin() string {
	mut sb := strings.new_builder(64 * 1024)
	for {
		line := os.get_raw_line()
		if line.len == 0 {
			break
		}
		sb.write_string(line)
	}
	return sb.str()
}

// run_mailtest sends one diagnostic message using the configured mailer (or a
// forced backend) and exits.
fn run_mailtest(cfg engine.Config, args RuntimeArgs) {
	summary := engine.send_test_mail(cfg, args.mailtest_to, args.mailtest_via) or {
		eprintln('mail test FAILED: ${err}')
		exit(1)
	}
	println('mail test OK: ${summary}')
	exit(0)
}

fn parse_args(args []string) !RuntimeArgs {
	mut config_path := ''
	mut user_dir := ''
	mut command := ''
	mut group := ''
	mut from := ''
	mut recipient := ''
	mut log_file := ''
	mut debug_file := ''
	mut mailtest := false
	mut mailtest_to := ''
	mut mailtest_via := ''
	mut fix := false
	mut host := ''
	mut port := 0
	mut i := 0

	for i < args.len {
		arg := args[i]
		if arg == '-h' || arg == '--help' {
			return error('help requested')
		}
		if arg == '-c' {
			if i + 1 >= args.len {
				return error('-c requires a config file')
			}
			config_path = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('-c=') {
			config_path = arg[3..]
			i++
			continue
		}
		if arg.starts_with('--config=') {
			config_path = arg['--config='.len..]
			i++
			continue
		}
		if arg == '--config' {
			if i + 1 >= args.len {
				return error('--config requires a config file')
			}
			config_path = args[i + 1]
			i += 2
			continue
		}
		if arg == '--group' {
			if i + 1 >= args.len {
				return error('--group requires a group name')
			}
			group = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--group=') {
			group = arg['--group='.len..]
			i++
			continue
		}
		if arg == '--from' {
			if i + 1 >= args.len {
				return error('--from requires an address')
			}
			from = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--from=') {
			from = arg['--from='.len..]
			i++
			continue
		}
		if arg == '--mailtest' {
			mailtest = true
			i++
			continue
		}
		if arg == '--to' {
			if i + 1 >= args.len {
				return error('--to requires an address')
			}
			mailtest_to = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--to=') {
			mailtest_to = arg['--to='.len..]
			i++
			continue
		}
		if arg == '--via' {
			if i + 1 >= args.len {
				return error('--via requires smtp or sendmail')
			}
			mailtest_via = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--via=') {
			mailtest_via = arg['--via='.len..]
			i++
			continue
		}
		if arg == '--recipient' {
			if i + 1 >= args.len {
				return error('--recipient requires an address')
			}
			recipient = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--recipient=') {
			recipient = arg['--recipient='.len..]
			i++
			continue
		}
		if arg == '-l' || arg == '--logfile' {
			if i + 1 >= args.len {
				return error('${arg} requires a file path')
			}
			log_file = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--logfile=') {
			log_file = arg['--logfile='.len..]
			i++
			continue
		}
		if arg == '-d' || arg == '--debugfile' {
			if i + 1 >= args.len {
				return error('${arg} requires a file path')
			}
			debug_file = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--debugfile=') {
			debug_file = arg['--debugfile='.len..]
			i++
			continue
		}
		if arg == '--fix' {
			fix = true
			i++
			continue
		}
		if arg == '--host' {
			if i + 1 >= args.len {
				return error('${arg} requires a value')
			}
			host = args[i + 1]
			i += 2
			continue
		}
		if arg.starts_with('--host=') {
			host = arg['--host='.len..]
			i++
			continue
		}
		if arg == '--port' {
			if i + 1 >= args.len {
				return error('${arg} requires a value')
			}
			port = args[i + 1].int()
			if port <= 0 {
				return error('--port must be a positive number, got ${args[i + 1]}')
			}
			i += 2
			continue
		}
		if arg.starts_with('--port=') {
			raw := arg['--port='.len..]
			port = raw.int()
			if port <= 0 {
				return error('--port must be a positive number, got ${raw}')
			}
			i++
			continue
		}
		if command == '' && (arg == 'post' || arg == 'test' || arg == 'dispatch' || arg == 'cleanup') {
			command = arg
			i++
			continue
		}
		if user_dir == '' {
			user_dir = arg
			i++
			continue
		}
		return error('unexpected argument: ${arg}')
	}

	return RuntimeArgs{
		config_path:  config_path
		user_dir:     user_dir
		command:      command
		group:        group
		from:         from
		recipient:    recipient
		log_file:     log_file
		debug_file:   debug_file
		mailtest:     mailtest
		mailtest_to:  mailtest_to
		mailtest_via: mailtest_via
		fix:          fix
		host:         host
		port:         port
	}
}

// derive_config_path returns the config file to use when no -c is given: the
// invoked path's own <name>.conf, else <dir>/listdist.conf (ports the C's
// argv[0].conf and <dir>/listdist.conf fallbacks). Uses invoked_path (argv[0]-
// based), not os.executable() (which always resolves to the real underlying
// file), so a binary deployed as several differently-named symlinks
// (79mail -> listdist, 82mail -> listdist, ...) has each one look for its own
// name's .conf, not the shared target's. Returns none if neither exists, so
// the normal "USERDIR not configured" error still applies.
fn derive_config_path() ?string {
	exe := engine.invoked_path()
	by_name := engine.resolve_config_path('${exe}.conf')
	if os.exists(by_name) {
		return by_name
	}
	by_dir := engine.resolve_config_path(os.join_path(os.dir(exe), 'listdist.conf'))
	if os.exists(by_dir) {
		return by_dir
	}
	return none
}

fn print_usage() {
	eprintln('Usage:')
	eprintln('  v -d usafa run . [-c configfile] [/path/to/USERS]')
	eprintln('  v -d simple run . [-c configfile] [/path/to/USERS]')
	eprintln('')
	eprintln('Post a message (read from stdin):')
	eprintln('  ... -c configfile post < message.eml')
	eprintln('    post  routes by the envelope recipient (X-Original-To / To ...): the')
	eprintln('          same full dispatch as `dispatch`. This is the MTA alias entry point.')
	eprintln('  ... -c configfile post --group NAME [--from addr] < message.eml')
	eprintln('    post --group  force direct distribution to NAME (manual/testing)')
	eprintln('  ... -c configfile test [--group NAME] [--from addr] < message.eml')
	eprintln('    test  dry run: prints the group, decision, and recipient list')
	eprintln('')
	eprintln('Handle an inbound message routed by its envelope recipient:')
	eprintln('  ... -c configfile dispatch --recipient <address> < message.eml')
	eprintln('    routes bounces/noreply/unsubscribe/groups/release/discard, or posts')
	eprintln('    (--recipient falls back to the To header if omitted)')
	eprintln('')
	eprintln('Mail test (send one diagnostic message, then exit):')
	eprintln('  ... -c configfile --mailtest [--to addr] [--via smtp|sendmail]')
	eprintln('')
	eprintln('Check/clean up user record JSON files:')
	eprintln('  ... -c configfile cleanup [--fix]')
	eprintln('    cleanup  reports duplicate JSON keys, a placeholder Email.Primary (no')
	eprintln('             real address), duplicate Groups entries, and records missing a')
	eprintln('             name. Dry run by default; --fix rewrites the affected files.')
	eprintln('')
	eprintln('Options:')
	eprintln('  -c FILE / --config FILE   config file. A name ending in .conf is used exactly')
	eprintln('                            as given; otherwise the literal name is tried first,')
	eprintln('                            then FILE.conf as a fallback (-c listdist tries')
	eprintln('                            ./listdist, then ./listdist.conf). No -c at all falls')
	eprintln('                            back to <this-executables-name>.conf.')
	eprintln('  -l FILE / --logfile FILE  override LOGFILE from the config')
	eprintln('  -d FILE / --debugfile FILE  override DEBUGFILE from the config')
	eprintln('  --host HOST               override HOST from the config (web server only)')
	eprintln('  --port PORT               override PORT from the config (web server only)')
	eprintln('')
	eprintln('Notes:')
	eprintln('  If no -c is given, the positional path is used as USERDIR for test mode.')
}

// apply_path_overrides applies the -l/--logfile, -d/--debugfile, --host, and
// --port command-line overrides on top of the loaded config (the first two
// matching the C's -l/-d flags; --host/--port have no C equivalent).
fn apply_path_overrides(mut ld engine.Listdist, args RuntimeArgs) {
	if args.log_file.len == 0 && args.debug_file.len == 0 && args.host.len == 0 && args.port == 0 {
		return
	}
	ld.config = engine.Config{
		...ld.config
		log_file: if args.log_file.len > 0 { args.log_file } else { ld.config.log_file }
		debug_file: if args.debug_file.len > 0 { args.debug_file } else { ld.config.debug_file }
		web_host: if args.host.len > 0 { args.host } else { ld.config.web_host }
		web_port: if args.port > 0 { args.port } else { ld.config.web_port }
	}
}
