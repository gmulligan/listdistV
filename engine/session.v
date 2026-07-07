module engine

import sync
import time
import crypto.rand

// Session is a server-side login session. user_id is the user's record id
// (filename stem); it is empty for the master-password admin, which has no record.
pub struct Session {
pub:
	id       string
	user_id  string
	is_admin bool
pub mut:
	created   i64
	last_seen i64
}

// SessionStore is an in-memory, mutex-guarded session table. It is shared across
// concurrent veb requests, so every access takes the lock. Sessions are the
// server-side source of truth; the client only holds an opaque random id in an
// HttpOnly cookie.
pub struct SessionStore {
mut:
	mu       &sync.Mutex = unsafe { nil }
	sessions map[string]Session
	ttl      i64
}

// new_session_store creates a store whose sessions expire ttl_seconds after
// creation (defaulting to 24h when ttl_seconds <= 0).
pub fn new_session_store(ttl_seconds i64) SessionStore {
	return SessionStore{
		mu:       sync.new_mutex()
		sessions: map[string]Session{}
		ttl:      if ttl_seconds > 0 { ttl_seconds } else { 86400 }
	}
}

// create starts a new session for the given user and returns its opaque id.
pub fn (mut s SessionStore) create(user_id string, is_admin bool) !string {
	id := rand.bytes(32)!.hex()
	now := time.now().unix()
	s.mu.lock()
	s.sessions[id] = Session{
		id:        id
		user_id:   user_id
		is_admin:  is_admin
		created:   now
		last_seen: now
	}
	s.mu.unlock()
	return id
}

// get returns the session for id, or none if it is missing or expired. Expired
// sessions are pruned on access.
pub fn (mut s SessionStore) get(id string) ?Session {
	if id.len == 0 {
		return none
	}
	now := time.now().unix()
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	mut sess := s.sessions[id] or { return none }
	if now - sess.created > s.ttl {
		s.sessions.delete(id)
		return none
	}
	sess.last_seen = now
	s.sessions[id] = sess
	return sess
}

// destroy removes a session (logout).
pub fn (mut s SessionStore) destroy(id string) {
	s.mu.lock()
	s.sessions.delete(id)
	s.mu.unlock()
}

// count returns the number of live (unexpired) sessions, pruning expired ones.
pub fn (mut s SessionStore) count() int {
	now := time.now().unix()
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	for id, sess in s.sessions {
		if now - sess.created > s.ttl {
			s.sessions.delete(id)
		}
	}
	return s.sessions.len
}
