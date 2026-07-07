module engine

import os
import time

// track_file is where a user's opens are logged: USERDIR/<record_file>.track.
pub fn (u User) track_file(user_dir string) string {
	return os.join_path(user_dir, '${u.record_file()}.track')
}

// record_open appends a timestamp line to the user's .track file (ports the C
// track_request: fopen(...,"a") + one ctime line per open).
pub fn (u User) record_open(user_dir string) ! {
	if u.file.len == 0 {
		return
	}
	mut f := os.open_append(u.track_file(user_dir))!
	defer {
		f.close()
	}
	f.write_string('${time.now().format_ss()}\n')!
}

// open_count returns how many opens have been logged (non-blank lines).
pub fn (u User) open_count(user_dir string) int {
	if u.file.len == 0 {
		return 0
	}
	txt := os.read_file(u.track_file(user_dir)) or { return 0 }
	mut n := 0
	for line in txt.split('\n') {
		if line.trim_space().len > 0 {
			n++
		}
	}
	return n
}

// has_opened ports the C check_track: the .track file exists and is non-empty.
pub fn (u User) has_opened(user_dir string) bool {
	return u.open_count(user_dir) > 0
}

// find_by_token finds the user whose token matches, by hashing each record's
// filename (ports find_record's md5 branch: a linear scan comparing
// gen_md5(KEY, record_file)). `scope` selects which token space to check
// (token_scope_track or token_scope_account, from token.v) - a caller must
// name the purpose it expects, so a tracking-beacon token can never be replayed
// as an account-action token or vice versa. The token is the genmd5 uppercase
// hex.
pub fn (s UserStore) find_by_token(key string, token string, scope string) ?User {
	want := token.trim_space().to_upper()
	if want.len == 0 {
		return none
	}
	for u in s.users {
		if scoped_token(key, scope, u.record_file()) == want {
			return u
		}
	}
	return none
}
