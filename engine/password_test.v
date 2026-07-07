module engine

fn test_store_password_hashes_by_default() {
	cfg := base_config('/u') // hash_pass: true by default
	stored := store_password(cfg, 'correcthorsebatterystaple') or { panic(err) }
	assert is_hashed(stored)
	assert stored != 'correcthorsebatterystaple'
	ok, needs_upgrade := verify_password('correcthorsebatterystaple', stored)
	assert ok
	assert !needs_upgrade
}

fn test_store_password_plaintext_when_hashpass_false() {
	cfg := Config{
		...base_config('/u')
		hash_pass: false
	}
	stored := store_password(cfg, 'correcthorsebatterystaple') or { panic(err) }
	assert stored == 'correcthorsebatterystaple'
	assert !is_hashed(stored)
	// verify_password auto-detects the stored format either way
	ok, needs_upgrade := verify_password('correcthorsebatterystaple', stored)
	assert ok
	assert needs_upgrade // plaintext match always reports needs_upgrade=true; the
	// caller (auth.v) is what decides whether to act on it, gated on HASHPASS
}
