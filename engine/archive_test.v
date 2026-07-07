module engine

import os

fn ar_cfg(dir string, mode int) Config {
	return Config{
		...base_config('/u')
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		subject:     'USAFA'
		config_dir:  dir
		archive:     mode
		hypermail:   '/nonexistent/hypermail' // absent -> best-effort skip
	}
}

fn ar_ld(cfg Config) Listdist {
	return Listdist{
		config: cfg
		users:  UserStore{}
	}
}

fn test_mbox_entry_escapes_and_capitalizes() {
	cfg := ar_cfg('/tmp', 2)
	msg := 'Subject: [USAFA] hi\r\nmessage-id: <abc@x>\r\n\r\nFrom the desk of Bob\r\nbody\r\n'
	e := mbox_entry(cfg, msg)
	// mbox separator
	assert e.contains('From usafa79-bounce@listdist.com ')
	// message-id: is capitalized for hypermail
	assert e.contains('Message-ID: <abc@x>')
	assert !e.contains('message-id: ')
	// a body line beginning "From " is escaped
	assert e.contains('>From the desk of Bob')
}

fn test_archive_base_modes() {
	// mode 1 (per-group): named group gets its own file
	ld1 := ar_ld(ar_cfg('/var/list', 1))
	assert ld1.archive_base('COFFEE') == '/var/list/archive-COFFEE'
	assert ld1.archive_base('') == '/var/list/archive'
	assert ld1.archive_base('NUNTIO') == '/var/list/archive' // force-all stays combined

	// mode 2 (combined): everything in one file
	ld2 := ar_ld(ar_cfg('/var/list', 2))
	assert ld2.archive_base('COFFEE') == '/var/list/archive'
	assert ld2.archive_base('') == '/var/list/archive'
}

fn test_archive_message_appends_mbox() {
	dir := os.join_path(os.temp_dir(), 'ld_arch_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	ld := ar_ld(ar_cfg(dir, 2))
	msg := 'Subject: [USAFA] hi\r\n\r\nbody\r\n'

	ld.archive_message(msg, 'COFFEE') or { panic(err) }
	ld.archive_message(msg, 'COFFEE') or { panic(err) }

	path := os.join_path(dir, 'archive') // mode 2 -> combined
	assert os.exists(path)
	txt := os.read_file(path) or { panic(err) }
	// two appends -> two mbox separators
	mut seps := 0
	for line in txt.split('\n') {
		if line.starts_with('From usafa79-bounce@listdist.com ') {
			seps++
		}
	}
	assert seps == 2
	assert txt.contains('body')
}

fn test_archive_off_writes_nothing() {
	dir := os.join_path(os.temp_dir(), 'ld_archoff_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	ld := ar_ld(ar_cfg(dir, 0)) // archive disabled
	ld.archive_message('Subject: x\r\n\r\nb\r\n', '') or { panic(err) }
	assert !os.exists(os.join_path(dir, 'archive'))
}
