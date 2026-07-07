module engine

import strings
import os
import time

// archive_message ports the C archive_message. It appends the distributed message
// to an mbox archive file (the durable record) and hands the same content to
// hypermail to update the browsable HTML archive.
//
//   ARCHIVE = 1  per-group: a named, non-NUNTIO group gets archive-<group>
//   ARCHIVE = 2  COMBINED: everything goes to the single "archive"
//   group '' or NUNTIO always uses the combined "archive".
//
// The mbox write is the durable part and always happens; hypermail is best-effort
// (an external binary that may be absent), so a missing/failing hypermail never
// loses the archived mail or fails the send.
pub fn (ld Listdist) archive_message(message string, group string) ! {
	if ld.config.archive == 0 {
		return
	}
	base := ld.archive_base(group)
	entry := mbox_entry(ld.config, message)

	mut f := os.open_append(base)!
	f.write_string(entry) or {
		f.close()
		return err
	}
	f.close()

	ld.run_hypermail('${base}.dir', group, entry) or {}
}

// archive_base is the mbox file path for a group (ports the afilename logic): the
// config directory + "archive", with "-<group>" appended only in per-group mode
// for a named non-NUNTIO group.
fn (ld Listdist) archive_base(group string) string {
	dir := if ld.config.config_dir.len > 0 { ld.config.config_dir } else { '.' }
	mut name := 'archive'
	if ld.config.archive == 1 && group.len > 0 && group.to_lower() != all_group.to_lower() {
		name += '-${group}'
	}
	return os.join_path(dir, name)
}

// mbox_entry formats one mbox entry: a "From " separator line, then the message
// body with mbox From-escaping (">From ") and message-id: capitalized to
// Message-ID: (both ported from the C write loop).
fn mbox_entry(cfg Config, message string) string {
	mut out := strings.new_builder(message.len + 256)
	out.write_string('\nFrom ${cfg.list_prefix}-bounce@${cfg.domain_name} ${time.now().format_ss()}\n')
	for line in message.split_into_lines() {
		if line.starts_with('From ') {
			out.write_string('>${line}\n')
		} else if line.to_lower().starts_with('message-id: ') {
			out.write_string('Message-ID: ${line[12..]}\n')
		} else {
			out.write_string('${line}\n')
		}
	}
	return out.str()
}

// run_hypermail updates the HTML archive via the external hypermail binary,
// feeding the mbox entry on stdin. Best-effort: returns an error (ignored by the
// caller) if the binary isn't present.
fn (ld Listdist) run_hypermail(dir string, group string, entry string) ! {
	exe := ld.config.hypermail
	if exe.len == 0 || !os.exists(exe) {
		return error('hypermail not available at "${exe}"')
	}
	p := subject_tag_prefix(ld.config)
	mut strip := 'stripsubject=[${p}]'
	mut label := 'label=${p}s'
	if group.len > 0 && group.to_lower() != all_group.to_lower() {
		strip = 'stripsubject=[${p}-${group}]'
		label = 'label=${p}s for ${group}'
	}
	mut proc := os.new_process(exe)
	proc.set_args(['-i', '-u', '-d', dir, '-o', strip, '-o', label, '-o', 'user_sender_date=on'])
	proc.set_redirect_stdio()
	proc.run()
	proc.stdin_write(entry)
	proc.close() // EOF to hypermail
	proc.wait()
}
