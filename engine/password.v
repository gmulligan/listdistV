module engine

import crypto.bcrypt

const bcrypt_cost = 10

// store_password returns what should actually be written to the Password
// field for a newly-set password: a bcrypt hash when HASHPASS is on (the
// default), or the plaintext value itself when HASHPASS is explicitly off.
//
// HASHPASS: false is a genuine security downgrade, not a neutral option - a
// plaintext Password field is fully readable by anything that can read the
// user's JSON record (a backup, a misconfigured webserver, another local
// user, ...), with none of bcrypt's protection if that ever happens. It exists
// for cases where you have a specific, deliberate reason to want plaintext
// (e.g. matching some other system that needs to read it back), not as a
// convenience default. Verifying a login already auto-detects the stored
// format (see verify_password) and compares accordingly either way, so
// HASHPASS only controls how a *newly*-set password is stored, not how an
// existing one is checked.
pub fn store_password(cfg Config, plain string) !string {
	if !cfg.hash_pass {
		return plain
	}
	return hash_password(plain)!
}

// hash_password returns a bcrypt hash of a plaintext password.
pub fn hash_password(plain string) !string {
	return bcrypt.generate_from_password(plain.bytes(), bcrypt_cost)!
}

// is_hashed reports whether a stored password value is already a bcrypt hash
// (as opposed to a legacy plaintext value carried over from the C store).
pub fn is_hashed(stored string) bool {
	return stored.starts_with('$2a$') || stored.starts_with('$2b$') || stored.starts_with('$2y$')
}

// verify_password checks a submitted plaintext against a stored value and
// returns (ok, needs_upgrade). Legacy records hold the password in plaintext;
// on a successful legacy match needs_upgrade is true so the caller can transparently
// rehash the record with bcrypt. An empty stored value never verifies (accounts
// with no password set cannot be logged into with a blank password).
pub fn verify_password(plain string, stored string) (bool, bool) {
	if stored.len == 0 {
		return false, false
	}
	if is_hashed(stored) {
		bcrypt.compare_hash_and_password(plain.bytes(), stored.bytes()) or { return false, false }
		return true, false
	}
	// legacy plaintext comparison
	if plain == stored {
		return true, true
	}
	return false, false
}
