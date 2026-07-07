module engine

import net
import io
import os
import time
import encoding.base64

// SmtpConfig configures the direct-SMTP backend. When user is non-empty, an
// AUTH LOGIN exchange is attempted; otherwise the conversation is unauthenticated
// (the C send_email talks plain SMTP to a local MTA).
pub struct SmtpConfig {
pub:
	host string = 'localhost'
	port int    = 25
	user string
	pass string
}

pub enum MailBackend {
	smtp
	sendmail
}

// Mailer sends mail via one of two backends, mirroring the C send_email: a direct
// SMTP conversation with a (usually local) MTA, or piping to a sendmail-compatible
// binary. It holds no global state and is constructed explicitly, so both paths
// are testable.
pub struct Mailer {
pub:
	backend        MailBackend
	smtp           SmtpConfig
	sendmail_path  string = '/usr/sbin/sendmail'
	from           string // envelope + header From (pSYSFROM)
	subject_prefix string // pSUBJECT
}

pub struct Message {
pub:
	to      []string
	subject string
	body    string
}

// mailer_from_config builds a Mailer from the loaded config. Backend is chosen
// by the SENDMAIL/USESENDMAIL flag.
pub fn mailer_from_config(cfg Config) Mailer {
	return Mailer{
		backend:        if cfg.sendmail { .sendmail } else { .smtp }
		smtp:           SmtpConfig{
			host: if cfg.smtp_server.len > 0 { cfg.smtp_server } else { 'localhost' }
			port: if cfg.mail_port > 0 { cfg.mail_port } else { 25 }
			user: cfg.smtp_user
			pass: cfg.smtp_pass
		}
		sendmail_path:  if cfg.sendmail_path.len > 0 { cfg.sendmail_path } else { '/usr/sbin/sendmail' }
		from:           cfg.sys_from
		subject_prefix: cfg.subject
	}
}

// send_test_mail builds a mailer from config (optionally forcing a backend) and
// sends a diagnostic message, for verifying the SMTP and sendmail paths against a
// real system. `via` may be '' (use the configured backend), 'smtp', or
// 'sendmail'. `to` may be empty to fall back to the configured LISTADMIN. Returns
// a human-readable summary of what was sent.
pub fn send_test_mail(cfg Config, to string, via string) !string {
	mut mailer := mailer_from_config(cfg)
	match via.to_lower() {
		'', 'auto', 'config' {}
		'smtp' { mailer = Mailer{ ...mailer, backend: .smtp } }
		'sendmail' { mailer = Mailer{ ...mailer, backend: .sendmail } }
		else { return error('unknown backend "${via}" (use "smtp" or "sendmail")') }
	}
	if mailer.from.trim_space().len == 0 {
		return error('SYSFROM is not set in the config; set it before sending')
	}
	target := if to.trim_space().len > 0 { to } else { cfg.list_admin }
	recipients := target.split_any(', ').filter(it.trim_space().len > 0)
	if recipients.len == 0 {
		return error('no recipient: pass --to <address> or set LISTADMIN in the config')
	}
	backend_desc := match mailer.backend {
		.smtp { 'SMTP ${mailer.smtp.host}:${mailer.smtp.port}' }
		.sendmail { 'sendmail (${mailer.sendmail_path})' }
	}
	body := 'This is a listdist mail-path test.\n\n' + 'Backend: ${backend_desc}\n' +
		'From:    ${mailer.from}\n' + 'To:      ${recipients.join(', ')}\n' +
		'Time:    ${time.now().format_ss()}\n'
	mailer.send(Message{
		to:      recipients
		subject: 'Mail test'
		body:    body
	})!
	return 'sent via ${backend_desc} from "${mailer.from}" to ${recipients.join(', ')}'
}
// line endings. This is exactly what is written after DATA on the SMTP path and
// to sendmail's stdin. It is backend-neutral: SMTP dot-stuffing is applied at
// transmit time, not here.
pub fn (m Mailer) compose(msg Message) string {
	mut headers := []string{}
	headers << 'From: ${m.from}'
	headers << 'To: ${msg.to.join(', ')}'
	subject := m.full_subject(msg.subject)
	if subject.len > 0 {
		headers << 'Subject: ${subject}'
	}
	return headers.join('\r\n') + '\r\n\r\n' + to_crlf(msg.body)
}

// full_subject applies the configured subject prefix (pSUBJECT), matching the C
// "Subject: <prefix> <subject>".
pub fn (m Mailer) full_subject(subject string) string {
	if m.subject_prefix.len > 0 {
		if subject.len > 0 {
			return '${m.subject_prefix} ${subject}'
		}
		return m.subject_prefix
	}
	return subject
}

// send dispatches to the configured backend. Returns an error on any failure so
// callers (and tests) can react.
pub fn (m Mailer) send(msg Message) ! {
	recipients := clean_recipients(msg.to)
	if recipients.len == 0 {
		return error('send: no recipients')
	}
	clean := Message{
		to:      recipients
		subject: msg.subject
		body:    msg.body
	}
	match m.backend {
		.smtp { m.smtp_send(clean)! }
		.sendmail { m.sendmail_send(clean)! }
	}
}

// ---- SMTP backend ----

fn (m Mailer) smtp_send(msg Message) ! {
	m.smtp_transmit(m.from, msg.to, m.compose(msg))!
}

// smtp_transmit runs one SMTP conversation: envelope sender `mail_from`, the
// recipient list, and the already-composed message text (sent dot-stuffed).
fn (m Mailer) smtp_transmit(mail_from string, to []string, message string) ! {
	mut conn := net.dial_tcp('${m.smtp.host}:${m.smtp.port}')!
	defer {
		conn.close() or {}
	}
	mut r := io.new_buffered_reader(reader: conn)

	read_reply(mut r)! // greeting banner
	host := os.hostname() or { 'localhost' }
	// Prefer EHLO, fall back to HELO.
	conn.write_string('EHLO ${host}\r\n')!
	if _ := read_reply(mut r) {
	} else {
		cmd(mut conn, mut r, 'HELO ${host}')!
	}

	if m.smtp.user.len > 0 {
		cmd(mut conn, mut r, 'AUTH LOGIN')!
		cmd(mut conn, mut r, base64.encode_str(m.smtp.user))!
		cmd(mut conn, mut r, base64.encode_str(m.smtp.pass))!
	}

	cmd(mut conn, mut r, 'MAIL FROM:<${mail_from}>')!
	for rcpt in to {
		cmd(mut conn, mut r, 'RCPT TO:<${rcpt}>')!
	}
	cmd(mut conn, mut r, 'DATA')!
	// message + <CRLF>.<CRLF> terminator, with dot-stuffing
	conn.write_string(dot_stuff(message) + '\r\n.\r\n')!
	read_reply(mut r)!
	cmd(mut conn, mut r, 'QUIT')!
}

// cmd writes one command line and verifies the reply is a success code.
fn cmd(mut conn net.TcpConn, mut r io.BufferedReader, line string) ! {
	conn.write_string(line + '\r\n')!
	read_reply(mut r)!
}

// read_reply reads a (possibly multi-line) SMTP reply and returns the numeric
// code. Following the C get_chat_response, any 2xx/3xx code is success; 4xx/5xx
// (or a non-numeric line) is an error.
fn read_reply(mut r io.BufferedReader) !int {
	for {
		line := r.read_line()!
		if line.len < 3 || !line[0].is_digit() {
			return error('bad SMTP reply: ${line}')
		}
		code := line[..3].int()
		// a 4th char of '-' indicates the reply continues on the next line
		if line.len >= 4 && line[3] == `-` {
			continue
		}
		if code >= 400 {
			return error('SMTP error: ${line}')
		}
		return code
	}
	return error('no SMTP reply')
}

// ---- sendmail backend ----

fn (m Mailer) sendmail_send(msg Message) ! {
	m.sendmail_transmit(m.from, msg.to, m.compose(msg))!
}

// sendmail_transmit pipes the message to sendmail. When mail_from is non-empty it
// is passed via -f so the envelope sender is set (bounces go there); recipients
// follow the -- separator.
fn (m Mailer) sendmail_transmit(mail_from string, to []string, message string) ! {
	mut args := []string{}
	if mail_from.len > 0 {
		args << '-f'
		args << mail_from
	}
	args << '--'
	args << to
	mut p := os.new_process(m.sendmail_path)
	p.set_args(args)
	p.set_redirect_stdio()
	p.run()
	p.stdin_write(message)
	p.close() // closes stdin -> EOF to sendmail
	p.wait()
	if p.code != 0 {
		return error('sendmail (${m.sendmail_path}) exited with code ${p.code}')
	}
}

// send_raw distributes an already-formed message (headers and body intact) to the
// given recipients with a chosen envelope sender. The list distribution path uses
// this so the original From/Subject/etc. are preserved.
pub fn (m Mailer) send_raw(envelope_from string, to []string, raw string) ! {
	recipients := clean_recipients(to)
	if recipients.len == 0 {
		return error('send_raw: no recipients')
	}
	message := to_crlf(raw)
	match m.backend {
		.smtp { m.smtp_transmit(envelope_from, recipients, message)! }
		.sendmail { m.sendmail_transmit(envelope_from, recipients, message)! }
	}
}

// ---- helpers ----

fn clean_recipients(to []string) []string {
	mut out := []string{}
	for raw in to {
		t := raw.trim_space()
		if t.len > 0 && valid_addr(t) {
			out << t
		} else if t.len > 0 {
			// never hand a non-address (e.g. a status token like "ON") to RCPT TO
			eprintln('skipping invalid recipient: "${t}"')
		}
	}
	return out
}

// to_crlf normalizes any line endings to CRLF.
fn to_crlf(text string) string {
	return text.split_into_lines().join('\r\n')
}

// dot_stuff prepends an extra '.' to any line that begins with '.', so a line
// consisting of a single '.' in the body cannot prematurely terminate the SMTP
// DATA phase.
fn dot_stuff(text string) string {
	lines := text.split_into_lines()
	mut out := []string{cap: lines.len}
	for line in lines {
		out << if line.starts_with('.') { '.${line}' } else { line }
	}
	return out.join('\r\n')
}
