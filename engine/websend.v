module engine

import os
import time
import strings
import crypto.md5
import encoding.base64

// WebSendInput is the admin/member web-compose form, decoded (ports the fields
// web_send reads). An image may be embedded two ways depending on `track`:
//   - not tracking: `image` bytes are base64-embedded as a multipart/related part
//     referenced by a cid: URL in the body.
//   - tracking: the caller stores the image first and passes `beacon_image_id`;
//     the body carries the tracking placeholder with that id, and the beacon
//     endpoint serves the stored image while recording the open.
pub struct WebSendInput {
pub:
	from            string // 'Administrator' -> SYSFROM, else a literal From value
	to              string // 'ALL', 'NUNTIO' (force-all), or a group name
	subject         string
	message         string // plain text authored by the sender (their newlines)
	track           bool   // insert the per-recipient tracking beacon placeholder
	image           string // raw image bytes to embed inline (non-tracking); '' = none
	beacon_image_id string // stored beacon-image id for the tracking+image case; '' = none
}

// compose_websend builds a raw RFC-822 message from the web-compose form, ready to
// hand to plan_post/deliver_post. Ports web_send's message construction.
pub fn (ld Listdist) compose_websend(inp WebSendInput) string {
	from_hdr := if inp.from.trim_space() == 'Administrator' {
		ld.config.sys_from
	} else {
		inp.from.trim_space()
	}
	to_hdr := ld.websend_to_address(inp.to)
	header := 'From: ${from_hdr}\r\nTo: ${to_hdr}\r\nDate: ${rfc5322_date_now()}\r\nSubject: ${inp.subject}\r\n'

	if inp.track {
		// HTML body carrying the tracking placeholder. The image (if any) is served
		// by the beacon, so there is no attached part here. Placeholder id selects
		// what the beacon serves: a stored image, or DO_DOT for the 1x1 pixel.
		id := if inp.beacon_image_id.len > 0 { inp.beacon_image_id } else { 'DO_DOT' }
		media := '<!-- ReplaceThis-LISTDIST-TrackLine ${id} -->'
		return header + 'MIME-Version: 1.0\r\nContent-Type: text/html; charset="utf-8"\r\n\r\n' +
			websend_html_body(inp.message, media)
	}

	if inp.image.len > 0 {
		return ld.compose_related(header, inp.message, inp.image)
	}

	// plain text, sent verbatim (the C's non-MIME branch)
	return header + '\r\n' + inp.message
}

// compose_related builds a multipart/related message with the HTML body and a
// base64 image part referenced by cid: (ports web_send's non-tracking image path).
fn (ld Listdist) compose_related(header string, message string, image string) string {
	tag := unique_hex()
	boundary := '----listdist-${tag}'
	cid := 'image.${tag}@${ld.config.domain_name}'
	ctype := image_content_type(image)
	ext := image_ext(ctype)
	media := '<img src="cid:${cid}" alt="Image not supported"><br>'

	mut b := strings.new_builder(image.len + 1024)
	b.write_string(header)
	b.write_string('MIME-Version: 1.0\r\n')
	b.write_string('Content-Type: multipart/related; boundary="${boundary}"\r\n\r\n')
	b.write_string('This is a multi-part message in MIME format.\r\n\r\n')
	b.write_string('--${boundary}\r\n')
	b.write_string('Content-Type: text/html; charset="utf-8"\r\n')
	b.write_string('Content-Transfer-Encoding: 7bit\r\n\r\n')
	b.write_string(websend_html_body(message, media))
	b.write_string('--${boundary}\r\n')
	b.write_string('Content-Type: ${ctype}; name="image.${ext}"\r\n')
	b.write_string('Content-Transfer-Encoding: base64\r\n')
	b.write_string('Content-ID: <${cid}>\r\n')
	b.write_string('Content-Disposition: inline; filename="image.${ext}"\r\n\r\n')
	b.write_string(b64_wrap(image))
	b.write_string('\r\n--${boundary}--\r\n')
	return b.str()
}

// websend_to_address builds the list address the compose form targets:
//   - 'ALL'    -> <prefix>@<domain>        (whole list, honours opt-outs)
//   - 'NUNTIO' -> <prefix>-NUNTIO@<domain> (force-all)
//   - group    -> <prefix>-<group>@<domain>
// NOTE divergence: the C wrote NUNTIO as the plain <prefix>@ address (identical to
// ALL), so its web-send force-all never actually forced. We route NUNTIO through
// -NUNTIO so the admin's force-all selection works, matching the inbound-mail path.
fn (ld Listdist) websend_to_address(to string) string {
	t := to.trim_space()
	prefix := ld.config.list_prefix
	domain := ld.config.domain_name
	if t == 'ALL' {
		return '${prefix}@${domain}'
	}
	return '${prefix}-${t}@${domain}'
}

// websend_html_body converts the plain-text compose body to HTML (carriage returns
// dropped, newlines -> <br>) and inserts `media` at a {[MEDIA]} token, or at the end
// if there is no token. Body text is not escaped (trusted admin-authored HTML, as in
// the C). `media` is the cid image tag or the tracking placeholder.
fn websend_html_body(message string, media string) string {
	body := message.replace('\r', '')
	mut o := strings.new_builder(body.len + 128)
	o.write_string('<html><body>\r\n')
	if idx := body.index('{[MEDIA]}') {
		o.write_string(nl_to_br(body[..idx]))
		o.write_string('\r\n${media}\r\n')
		o.write_string(nl_to_br(body[idx + '{[MEDIA]}'.len..]))
	} else {
		o.write_string(nl_to_br(body))
		o.write_string('<br>\r\n${media}\r\n')
	}
	o.write_string('<br>\r\n</body></html>\r\n')
	return o.str()
}

fn nl_to_br(s string) string {
	return s.replace('\n', '<br>')
}

// unique_hex is a short unique tag for MIME boundaries / content-ids.
fn unique_hex() string {
	return md5.hexhash('${time.now().unix_nano()}:${time.now().unix()}')[..16]
}

// b64_wrap base64-encodes bytes with RFC 2045 line wrapping at 76 characters.
fn b64_wrap(data string) string {
	enc := base64.encode(data.bytes())
	mut o := strings.new_builder(enc.len + enc.len / 76 + 4)
	mut i := 0
	for i < enc.len {
		end := if i + 76 < enc.len { i + 76 } else { enc.len }
		o.write_string(enc[i..end])
		o.write_string('\r\n')
		i = end
	}
	return o.str()
}

// image_content_type picks a MIME type from magic bytes (PNG/JPEG/GIF), defaulting
// to image/gif (as the C's serving default).
pub fn image_content_type(data string) string {
	b := data.bytes()
	if b.len >= 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 {
		return 'image/png'
	}
	if b.len >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF {
		return 'image/jpeg'
	}
	if b.len >= 3 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 {
		return 'image/gif'
	}
	return 'image/gif'
}

// image_ext is the file extension for a content type.
pub fn image_ext(content_type string) string {
	return match content_type {
		'image/png' { 'png' }
		'image/jpeg' { 'jpg' }
		else { 'gif' }
	}
}

// ----- beacon image store (for the tracking + image web-send mode) -----

// beacon_images_dir is where tracking web-send images live, served by the beacon
// endpoint: <config-dir>/beacon-images.
pub fn beacon_images_dir(config Config) string {
	return os.join_path(config.config_dir, 'beacon-images')
}

// store_beacon_image writes image bytes under a server-generated hex id (never a
// client-supplied name) and returns the id. The beacon endpoint serves it later.
pub fn store_beacon_image(config Config, data string) !string {
	dir := beacon_images_dir(config)
	os.mkdir_all(dir) or {}
	id := md5.hexhash('${data.len}:${time.now().unix_nano()}:${data#[..int_min(64, data.len)]}')
	os.write_file(os.join_path(dir, id), data)!
	return id
}

// load_beacon_image returns the stored bytes for an id, or none. The id is required
// to be hex-only so it can never traverse out of beacon-images.
pub fn load_beacon_image(config Config, id string) ?string {
	if !is_hex_id(id) {
		return none
	}
	p := os.join_path(beacon_images_dir(config), id)
	if !os.exists(p) {
		return none
	}
	return os.read_file(p) or { return none }
}

// is_hex_id is true for a non-empty all-lowercase-hex string (the shape of a stored
// beacon-image id); it rejects '/', '.', '-', and anything else, so it is a strict
// traversal guard.
fn is_hex_id(s string) bool {
	if s.len == 0 {
		return false
	}
	for c in s {
		if !((c >= `0` && c <= `9`) || (c >= `a` && c <= `f`)) {
			return false
		}
	}
	return true
}

fn int_min(a int, b int) int {
	return if a < b { a } else { b }
}
