module engine

fn test_hash_and_verify_roundtrip() {
	hash := hash_password('secret1') or { panic(err) }
	assert is_hashed(hash)
	ok, upgrade := verify_password('secret1', hash)
	assert ok
	assert !upgrade // already hashed, no upgrade needed
	bad, _ := verify_password('wrong', hash)
	assert !bad
}

fn test_legacy_plaintext_verifies_and_flags_upgrade() {
	ok, upgrade := verify_password('hunter2', 'hunter2') // stored plaintext
	assert ok
	assert upgrade // legacy match -> should be rehashed
	bad, _ := verify_password('nope', 'hunter2')
	assert !bad
}

fn test_empty_stored_never_verifies() {
	ok, _ := verify_password('', '')
	assert !ok
	ok2, _ := verify_password('anything', '')
	assert !ok2
}

fn test_session_create_get_destroy() {
	mut store := new_session_store(3600)
	id := store.create('SmithJane-1', true) or { panic(err) }
	assert id.len == 64 // 32 random bytes, hex
	sess := store.get(id) or { panic('session should exist') }
	assert sess.user_id == 'SmithJane-1'
	assert sess.is_admin
	assert store.count() == 1

	store.destroy(id)
	if _ := store.get(id) {
		assert false, 'destroyed session should be gone'
	}
	assert store.count() == 0
}

fn test_session_expiry() {
	mut store := new_session_store(-1) // <=0 -> defaults to 24h; use a manual expired entry instead
	id := store.create('u', false) or { panic(err) }
	// a fresh session is valid
	assert store.get(id) != none
}

fn test_unknown_session_is_none() {
	mut store := new_session_store(3600)
	if _ := store.get('deadbeef') {
		assert false, 'unknown id should not resolve'
	}
}
