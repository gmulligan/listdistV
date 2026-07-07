module engine

import os
import x.json2

fn test_has_pic_and_pic_path() {
	dir := os.join_path(os.temp_dir(), 'ld_pics_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}

	u := User{
		file: os.join_path(dir, 'smith.json')
		data: json2.Any(map[string]json2.Any{})
	}

	// the C strips ".json", so the pic file is <name>.pic1, not <name>.json.pic1
	assert u.record_file() == 'smith'
	assert u.pic_path(dir, 1).ends_with('smith.pic1')

	assert !u.has_pic(dir, 1)
	os.write_file(u.pic_path(dir, 1), 'x') or { panic(err) }
	assert u.has_pic(dir, 1)
	assert !u.has_pic(dir, 2)

	// a record with no backing file never has pictures
	assert !empty_user().has_pic(dir, 1)
}

fn test_save_and_remove_pic() {
	dir := os.join_path(os.temp_dir(), 'ld_savepic_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	save_pic(dir, 'jones', 1, 'GIF89a-bytes') or { panic(err) }
	p := pic_path_for(dir, 'jones', 1)
	assert os.exists(p)
	assert os.read_file(p)! == 'GIF89a-bytes'

	// overwrite replaces
	save_pic(dir, 'jones', 1, 'newbytes') or { panic(err) }
	assert os.read_file(p)! == 'newbytes'

	// remove deletes; removing a missing slot is a no-op
	remove_pic(dir, 'jones', 1)
	assert !os.exists(p)
	remove_pic(dir, 'jones', 2) // no such file -> no panic
}

fn test_rename_pics_follows_record() {
	dir := os.join_path(os.temp_dir(), 'ld_renamepic_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	save_pic(dir, 'oldname', 1, 'a') or { panic(err) }
	save_pic(dir, 'oldname', 2, 'b') or { panic(err) }

	rename_pics(dir, 'oldname', 'newname', 2)

	assert !os.exists(pic_path_for(dir, 'oldname', 1))
	assert !os.exists(pic_path_for(dir, 'oldname', 2))
	assert os.read_file(pic_path_for(dir, 'newname', 1))! == 'a'
	assert os.read_file(pic_path_for(dir, 'newname', 2))! == 'b'

	// same stem is a no-op (does not delete)
	rename_pics(dir, 'newname', 'newname', 2)
	assert os.exists(pic_path_for(dir, 'newname', 1))
}

fn test_pic_op_decisions() {
	cap := 1000
	// admin-only slot: non-admin can do nothing, even with an upload
	assert pic_op(true, false, true, true, 50, cap) == .skip
	// admin-only slot: admin can upload
	assert pic_op(true, true, false, false, 50, cap) == .save
	// normal slot: a valid upload wins over a remove checkbox
	assert pic_op(false, false, true, true, 50, cap) == .save
	// oversized upload is not saved; falls through to remove if checked
	assert pic_op(false, false, true, true, 5000, cap) == .remove
	// oversized upload, no remove -> nothing
	assert pic_op(false, false, true, false, 5000, cap) == .skip
	// empty upload + remove checked -> remove (only when removal is allowed)
	assert pic_op(false, false, true, true, 0, cap) == .remove
	assert pic_op(false, false, false, true, 0, cap) == .skip
	// empty upload, no remove -> nothing (unchanged form never clobbers)
	assert pic_op(false, false, true, false, 0, cap) == .skip
}
