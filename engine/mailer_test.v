module engine

import net
import io
import os

// ---------- pure unit tests ----------

fn test_compose_headers_and_body() {
	m := Mailer{
		from:           'list@example.com'
		subject_prefix: '[USAFA]'
	}
	msg := Message{
		to:      ['a@example.com', 'b@example.com']
		subject: 'Hello'
		body:    'line one\nline two'
	}
	out := m.compose(msg)
	assert out.contains('From: list@example.com\r\n')
	assert out.contains('To: a@example.com, b@example.com\r\n')
	assert out.contains('Subject: [USAFA] Hello\r\n')
	// blank line separates headers from body, body is CRLF
	assert out.contains('\r\n\r\nline one\r\nline two')
}

fn test_full_subject_prefix_rules() {
	m := Mailer{ subject_prefix: '[L]' }
	assert m.full_subject('Hi') == '[L] Hi'
	assert m.full_subject('') == '[L]'
	m2 := Mailer{}
	assert m2.full_subject('Hi') == 'Hi'
}

fn test_dot_stuffing() {
	assert dot_stuff('.') == '..'
	assert dot_stuff('.hidden') == '..hidden'
	assert dot_stuff('normal') == 'normal'
	assert dot_stuff('a\n.\nb') == 'a\r\n..\r\nb'
}

fn test_send_rejects_empty_recipients() {
	m := Mailer{ backend: .sendmail }
	if _ := m.send(Message{ to: ['', '  '], subject: 's', body: 'b' }) {
		assert false, 'should reject empty recipient list'
	}
}

// ---------- SMTP backend integration test ----------

struct MockResult {
mut:
	mail_from string
	rcpts     []string
	data      string
	ok        bool
}

// mock_smtp accepts one connection, speaks a minimal SMTP dialogue, and returns
// what it received. Runs in its own thread; the test joins on it.
fn mock_smtp(mut l net.TcpListener) MockResult {
	mut res := MockResult{}
	mut conn := l.accept() or { return res }
	defer {
		conn.close() or {}
	}
	mut r := io.new_buffered_reader(reader: conn)
	conn.write_string('220 mock ready\r\n') or { return res }
	for {
		line := r.read_line() or { break }
		up := line.to_upper()
		if up.starts_with('EHLO') || up.starts_with('HELO') {
			conn.write_string('250 ok\r\n') or { break }
		} else if up.starts_with('MAIL FROM') {
			res.mail_from = line.all_after('<').all_before('>')
			conn.write_string('250 ok\r\n') or { break }
		} else if up.starts_with('RCPT TO') {
			res.rcpts << line.all_after('<').all_before('>')
			conn.write_string('250 ok\r\n') or { break }
		} else if up.starts_with('DATA') {
			conn.write_string('354 go ahead\r\n') or { break }
			mut lines := []string{}
			for {
				dl := r.read_line() or { break }
				if dl == '.' {
					break
				}
				// undo dot-stuffing
				lines << if dl.starts_with('..') { dl[1..] } else { dl }
			}
			res.data = lines.join('\n')
			conn.write_string('250 queued\r\n') or { break }
		} else if up.starts_with('QUIT') {
			conn.write_string('221 bye\r\n') or { break }
			res.ok = true
			break
		} else {
			conn.write_string('250 ok\r\n') or { break }
		}
	}
	return res
}

fn test_smtp_backend_end_to_end() {
	mut l := net.listen_tcp(.ip, '127.0.0.1:0') or {
		assert false, 'could not listen: ${err}'
		return
	}
	addr := l.addr() or { panic(err) }
	port := addr.port() or { panic(err) }
	server := spawn mock_smtp(mut l)

	m := Mailer{
		backend:        .smtp
		smtp:           SmtpConfig{
			host: '127.0.0.1'
			port: port
		}
		from:           'list@example.com'
		subject_prefix: '[USAFA]'
	}
	m.send(Message{
		to:      ['alice@example.com', 'bob@example.com']
		subject: 'Meeting'
		body:    'See you there.\n.\nEnd.' // includes a bare-dot line to test stuffing
	}) or {
		assert false, 'smtp send failed: ${err}'
	}

	res := server.wait()
	l.close() or {}

	assert res.ok, 'dialogue did not complete with QUIT'
	assert res.mail_from == 'list@example.com'
	assert res.rcpts == ['alice@example.com', 'bob@example.com']
	assert res.data.contains('Subject: [USAFA] Meeting')
	assert res.data.contains('See you there.')
	// the bare-dot line survived stuffing/unstuffing as a literal '.'
	assert res.data.contains('\n.\n')
	assert res.data.contains('End.')
}

// ---------- sendmail backend integration test ----------

fn test_sendmail_backend_end_to_end() {
	dir := os.join_path(os.temp_dir(), 'ld_sendmail_test_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	capture := os.join_path(dir, 'captured.txt')
	fake := os.join_path(dir, 'fake_sendmail.sh')
	// Fake sendmail: record argv, then the piped message, into the capture file.
	os.write_file(fake, '#!/bin/sh\necho "ARGS: \$@" > "${capture}"\ncat >> "${capture}"\n') or {
		panic(err)
	}
	os.chmod(fake, 0o755) or { panic(err) }

	m := Mailer{
		backend:       .sendmail
		sendmail_path: fake
		from:          'list@example.com'
	}
	m.send(Message{
		to:      ['carol@example.com', 'dave@example.com']
		subject: 'Notice'
		body:    'Body text.'
	}) or {
		assert false, 'sendmail send failed: ${err}'
	}

	got := os.read_file(capture) or {
		assert false, 'capture not written: ${err}'
		return
	}
	// recipients passed as argv (after the -- separator)
	assert got.contains('carol@example.com')
	assert got.contains('dave@example.com')
	assert got.contains('--')
	// composed message piped on stdin
	assert got.contains('From: list@example.com')
	assert got.contains('Subject: Notice')
	assert got.contains('Body text.')
}
