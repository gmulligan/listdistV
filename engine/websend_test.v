module engine

import os

fn ws_ld() Listdist {
	cfg := Config{
		...base_config('/u')
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		sys_from:    'usafa79-bounces@listdist.com'
	}
	return Listdist{
		config: cfg
		users:  UserStore{}
	}
}

fn test_websend_to_address() {
	ld := ws_ld()
	assert ld.websend_to_address('ALL') == 'usafa79@listdist.com'
	assert ld.websend_to_address('NUNTIO') == 'usafa79-NUNTIO@listdist.com' // force-all (fixed vs C)
	assert ld.websend_to_address('CS21') == 'usafa79-CS21@listdist.com'
}

fn test_compose_plain_no_track() {
	ld := ws_ld()
	raw := ld.compose_websend(WebSendInput{
		from:    'Administrator'
		to:      'CS21'
		subject: 'Hi there'
		message: 'line one\nline two'
		track:   false
	})
	assert raw.contains('From: usafa79-bounces@listdist.com\r\n') // Administrator -> SYSFROM
	assert raw.contains('To: usafa79-CS21@listdist.com\r\n')
	assert raw.contains('Subject: Hi there\r\n')
	// plain text branch: body verbatim, no HTML wrapper, no MIME header
	assert !raw.contains('MIME-Version')
	assert !raw.contains('<html>')
	assert raw.contains('line one\nline two')
}

fn test_compose_track_inserts_placeholder() {
	ld := ws_ld()
	raw := ld.compose_websend(WebSendInput{
		from:    'commander@x.com'
		to:      'ALL'
		subject: 'Tracked'
		message: 'hello\nworld'
		track:   true
	})
	assert raw.contains('From: commander@x.com\r\n') // literal From kept
	assert raw.contains('To: usafa79@listdist.com\r\n') // ALL -> whole list
	assert raw.contains('MIME-Version: 1.0')
	assert raw.contains('Content-Type: text/html')
	assert raw.contains('<html><body>')
	// newlines became <br>, and the imageless track placeholder is present
	assert raw.contains('hello<br>world')
	assert raw.contains('<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->')
}

fn test_compose_media_token_positions_placeholder() {
	ld := ws_ld()
	raw := ld.compose_websend(WebSendInput{
		from:    'Administrator'
		to:      'CS21'
		subject: 'x'
		message: 'before {[MEDIA]} after'
		track:   true
	})
	// placeholder replaces the {[MEDIA]} token in place
	assert raw.contains('before ')
	assert raw.contains('<!-- ReplaceThis-LISTDIST-TrackLine DO_DOT -->')
	assert raw.contains(' after')
	assert !raw.contains('{[MEDIA]}')
}

// a tiny valid-looking PNG (magic bytes) for embed tests
const png_bytes = '\x89PNG\r\n\x1a\nHELLOIMAGEDATA'

fn test_compose_nontrack_image_is_base64_related() {
	ld := ws_ld()
	raw := ld.compose_websend(WebSendInput{
		from:    'Administrator'
		to:      'CS21'
		subject: 'Pic'
		message: 'see below\n{[MEDIA]}\nthanks'
		track:   false
		image:   png_bytes
	})
	assert raw.contains('Content-Type: multipart/related; boundary="----listdist-')
	// html part references the image by cid, and a base64 image part is attached
	assert raw.contains('<img src="cid:image.')
	assert raw.contains('Content-Transfer-Encoding: base64')
	assert raw.contains('Content-ID: <image.')
	assert raw.contains('Content-Type: image/png; name="image.png"')
	// not a tracking message
	assert !raw.contains('ReplaceThis-LISTDIST-TrackLine')
}

fn test_compose_track_image_uses_beacon_id_no_base64() {
	ld := ws_ld()
	raw := ld.compose_websend(WebSendInput{
		from:            'Administrator'
		to:              'ALL'
		subject:         'Tracked pic'
		message:         'hello {[MEDIA]} bye'
		track:           true
		beacon_image_id: 'abc123def456'
	})
	// placeholder carries the stored image id (served by the beacon), not DO_DOT
	assert raw.contains('<!-- ReplaceThis-LISTDIST-TrackLine abc123def456 -->')
	assert !raw.contains('DO_DOT')
	// tracking mode never attaches a base64 part
	assert !raw.contains('Content-Transfer-Encoding: base64')
	assert !raw.contains('multipart/related')
}

fn test_beacon_image_store_roundtrip_and_guard() {
	bdir := os.join_path(os.temp_dir(), 'ld_beacon_${os.getpid()}')
	os.mkdir_all(bdir) or { panic(err) }
	defer {
		os.rmdir_all(bdir) or {}
	}
	cfg := Config{
		...base_config('/u')
		config_dir: bdir
	}
	id := store_beacon_image(cfg, png_bytes) or { panic(err) }
	assert is_hex_id(id) // server-generated hex, path-safe
	got := load_beacon_image(cfg, id) or { panic('should load') }
	assert got == png_bytes

	// traversal / non-hex ids are refused
	assert load_beacon_image(cfg, '../conf.json') == none
	assert load_beacon_image(cfg, 'DO_DOT') == none
	assert load_beacon_image(cfg, 'nonexistent') == none // hex-shaped but absent -> none... 
}

fn test_image_type_and_ext() {
	assert image_content_type(png_bytes) == 'image/png'
	assert image_content_type('\xFF\xD8\xFFxx') == 'image/jpeg'
	assert image_content_type('GIF89a') == 'image/gif'
	assert image_ext('image/png') == 'png'
	assert image_ext('image/jpeg') == 'jpg'
	assert image_ext('anything') == 'gif'
}

fn test_b64_wrap_lines() {
	long := 'A'.repeat(200)
	out := b64_wrap(long)
	for line in out.split('\r\n') {
		assert line.len <= 76
	}
}
