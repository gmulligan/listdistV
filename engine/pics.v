module engine

import os

// PicOp is the action to take for one picture slot on a form submit.
pub enum PicOp {
	skip
	save
	remove
}

// pic_op decides what to do with a picture slot, independent of any I/O so it can
// be reasoned about and tested directly: admin-only slots are refused to
// non-admins; a valid (non-empty, within-cap) upload wins; otherwise a checked
// remove box removes; otherwise nothing changes.
pub fn pic_op(admin_only bool, is_admin bool, allow_remove bool, rm_checked bool, upload_bytes int, max_bytes int) PicOp {
	if admin_only && !is_admin {
		return .skip
	}
	if upload_bytes > 0 && upload_bytes <= max_bytes {
		return .save
	}
	if allow_remove && rm_checked {
		return .remove
	}
	return .skip
}

// pic_path_for is the on-disk path of a picture slot for a record stem:
// <user_dir>/<stem>.picN. The stem is the record filename without .json (see
// User.record_file), so pictures line up with the C's naming.
pub fn pic_path_for(user_dir string, stem string, n int) string {
	return os.join_path(user_dir, '${stem}.pic${n}')
}

// save_pic writes uploaded image bytes to <user_dir>/<stem>.picN, replacing any
// existing picture in that slot (ports the save_pic file copy).
pub fn save_pic(user_dir string, stem string, n int, data string) ! {
	os.write_file(pic_path_for(user_dir, stem, n), data)!
}

// remove_pic deletes a picture slot if it exists (ports the pic<N>rm unlink).
pub fn remove_pic(user_dir string, stem string, n int) {
	p := pic_path_for(user_dir, stem, n)
	if os.exists(p) {
		os.rm(p) or {}
	}
}

// rename_pics moves picture files when a record is renamed, so pictures follow
// their record instead of orphaning under the old stem. (The C assumed fixed
// filenames; this keeps pictures correct when a name change renames the record.)
pub fn rename_pics(user_dir string, old_stem string, new_stem string, pictures int) {
	if old_stem == new_stem {
		return
	}
	for n in 1 .. pictures + 1 {
		src := pic_path_for(user_dir, old_stem, n)
		if os.exists(src) {
			os.mv(src, pic_path_for(user_dir, new_stem, n)) or {}
		}
	}
}
