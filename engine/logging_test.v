module engine

import os

fn test_debug_file_created_owner_only_not_world_writable() {
	dir := os.join_path(os.temp_dir(), 'ld_debugperm_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, '79mailV.debug')

	cfg_debug(Config{ ...base_config('/u'), debug_file: path }, 'first line')
	st := os.stat(path) or { panic(err) }
	// owner read/write only: no group or other bits set
	assert st.mode & 0o077 == 0

	// a second write to the now-existing file must not widen the permissions
	// back open (only a freshly-created file gets chmod'd)
	os.chmod(path, 0o600) or {}
	cfg_debug(Config{ ...base_config('/u'), debug_file: path }, 'second line')
	st2 := os.stat(path) or { panic(err) }
	assert st2.mode & 0o077 == 0

	content := os.read_file(path) or { panic(err) }
	assert content.contains('first line')
	assert content.contains('second line')
}

fn test_debug_log_never_writes_the_raw_key() {
	dir := os.join_path(os.temp_dir(), 'ld_debugkey_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, '79mailV.debug')
	cfg := Config{
		...base_config('/u')
		debug_file: path
		key:        'super-secret-key-value'
	}
	debug_config(cfg)
	content := os.read_file(path) or { panic(err) }
	assert !content.contains('super-secret-key-value')
	// still logs *that* a key is configured, just not its value
	assert content.contains('key is [set,')
}
