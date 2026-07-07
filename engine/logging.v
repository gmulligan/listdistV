module engine

import os
import time

// debug appends a trace line to DEBUGFILE when it is set (ports the C's debug():
// "[<pid>] <message>"). A message beginning with a newline is preceded by a blank
// line, as in the C. No-op when DEBUGFILE is unset. Unlike the C this is enabled at
// runtime by configuring DEBUGFILE, not by a compile-time DEBUG flag. Relies on
// O_APPEND atomicity (V has no portable flock); trace lines are short.
//
// The debug log can carry real member email addresses and moderation detail (and,
// before this fix, briefly logged KEY itself - see cfg_debug's call site for the
// key line in config.v), so a freshly-created debug file is locked to owner-only
// (0600) rather than the C's world-writable 0666. This previously chmod'd the file
// to 0666 on every single write, meaning any local user on the box could read (and
// tamper with) it. If your web server and the mail-piped CLI run as different Unix
// users and both need to append to the same DEBUGFILE, chmod it to something
// group-writable (e.g. 0660) yourself and put both users in a shared group, rather
// than relying on this to widen it for you.
pub fn (ld Listdist) debug(msg string) {
	write_debug_line(ld.config.debug_file, msg)
}

// cfg_debug is debug() for code paths that have a Config but not a Listdist (ports
// the C's debug() being callable from anywhere).
pub fn cfg_debug(cfg Config, msg string) {
	write_debug_line(cfg.debug_file, msg)
}

fn write_debug_line(path string, msg string) {
	if path.trim_space().len == 0 {
		return
	}
	is_new := !os.exists(path)
	pid := os.getpid()
	line := if msg.starts_with('\n') {
		'\n[${pid}] ${msg[1..]}\n'
	} else {
		'[${pid}] ${msg}\n'
	}
	mut f := os.open_append(path) or { return }
	f.write_string(line) or {}
	f.close()
	if is_new {
		os.chmod(path, 0o600) or {}
	}
}

// log_it appends an operational log line to LOGFILE when set (ports the C's
// log_it(): "YYYYMMDD.HHMM:<remote>:<message>", local time). remote is the client
// address when known (empty for CLI/MTA use). No-op when LOGFILE is unset.
pub fn (ld Listdist) log_it(msg string) {
	ld.log_remote(msg, '')
}

pub fn (ld Listdist) log_remote(msg string, remote string) {
	write_log_line(ld.config.log_file, msg, remote)
}

fn write_log_line(path string, msg string, remote string) {
	if path.trim_space().len == 0 {
		return
	}
	n := time.now()
	stamp := '${n.year:04}${n.month:02}${n.day:02}.${n.hour:02}${n.minute:02}'
	line := '${stamp}:${remote}:${msg}\n'
	mut f := os.open_append(path) or { return }
	f.write_string(line) or {}
	f.close()
}
