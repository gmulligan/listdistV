module engine

import strings
import time
import os

// rewrite_message transforms an inbound post into an outgoing list message,
// porting the C rewrite_message distribution path (tSENDEROK / tFORCEALL).
//
//   group ''       -> whole list
//   group NUNTIO   -> force-all: list-wide visible headers, no group shown, no footer
//   group <name>   -> named group: [prefix-group] subject, group List-* headers
//
// Liberal in, conservative out: messy inbound is accepted; the output enforces
// singleton header fields and folds long lines. Trace fields (Received,
// Return-Path*) are preserved in order. The body is passed through verbatim
// (only line endings normalized), so HTML, MIME parts, and the tracking
// placeholder survive untouched.
pub fn rewrite_message(parsed ParsedMessage, cfg Config, group string) string {
	cfg_debug(cfg, '-- rewrite_message called')
	cfg_debug(cfg, 'rewrite_message subject group is ${group}')
	force_all := group.to_lower() == all_group.to_lower()
	vgroup := if force_all { '' } else { group } // the group is never shown for force-all

	mut out := []Header{}
	mut incoming_reply_to := ''
	mut has_incoming_reply_to := false
	mut from_reply_to := ''
	mut did_subject := false
	mut did_date := false
	mut seen := map[string]bool{}

	for h in parsed.headers {
		ln := h.name.to_lower()
		if ln == 'date' {
			did_date = true
		}

		// enforce singleton fields on output (drop a duplicate Subject/To/From/...).
		// Trace and repeatable fields are exempt.
		if is_singleton_header(ln) {
			if ln in seen {
				continue
			}
			seen[ln] = true
		}

		// dropped headers
		if ln in ['return-path', 'sender', 'disposition-notification-to', 'return-receipt-to',
			'x-original-to', 'original-to', 'delivered-to'] {
			continue
		}
		if h.name.starts_with('From ') { // mbox "From " separator masquerading as a header
			continue
		}

		match ln {
			'message-id' {
				if cfg.rewrite_msgid {
					out << Header{
						name:  'Message-ID'
						value: new_message_id(cfg)
					}
				} else {
					out << h
				}
			}
			'subject' {
				did_subject = true
				out << Header{
					name:  'Subject'
					value: rewrite_subject_value(h.value, cfg, vgroup)
				}
			}
			'to' {
				out << Header{
					name:  'To'
					value: normalize_list_address(h.value, cfg.list_prefix)
				}
			}
			'cc' {
				v := if force_all {
					normalize_list_address(h.value, cfg.list_prefix)
				} else {
					h.value
				}
				out << Header{
					name:  'Cc'
					value: v
				}
			}
			'dkim-signature' {
				// rewriting invalidates the signature: demote it (or drop it).
				if !cfg.drop_dkim {
					out << Header{
						name:  'X-DKIM-Signature'
						value: h.value
					}
				}
			}
			'reply-to' {
				incoming_reply_to = h.value
				has_incoming_reply_to = true
			}
			'from' {
				nf, rt := rewrite_from_value(h.value, cfg, vgroup)
				out << Header{
					name:  'From'
					value: nf
				}
				from_reply_to = rt
			}
			else {
				out << h
			}
		}
	}

	// Decide Reply-To (order-independent, decided by presence not header position):
	//   HIDEFROM        -> always the list address (never leak the sender)
	//   incoming present -> honor the sender's explicit Reply-To
	//   otherwise        -> the original sender (so a munged From stays repliable)
	reply_to := if cfg.hide_from {
		from_reply_to
	} else if has_incoming_reply_to {
		incoming_reply_to
	} else {
		from_reply_to
	}
	if reply_to.len > 0 {
		out << Header{
			name:  'Reply-To'
			value: reply_to
		}
	}
	if !did_subject {
		out << Header{
			name:  'Subject'
			value: '${subject_tag(cfg, vgroup)} No subject'
		}
	}
	if !did_date {
		// Rare in practice (most sending clients/MTAs stamp one), but mail with no
		// Date at all is unusual enough on its own to draw spam-filter suspicion -
		// synthesize one rather than pass it through missing.
		out << Header{
			name:  'Date'
			value: rfc5322_date_now()
		}
	}
	out << Header{
		name:  'Precedence'
		value: 'list'
	}
	out << list_headers(cfg, vgroup)
	out << Header{
		name:  'Sender'
		value: '<${cfg.list_prefix}-bounces@${cfg.domain_name}>'
	}

	// body: verbatim, truncated at MAXMESSAGE; unsubscribe footer for non-force-all.
	mut body := parsed.body
	if cfg.max_message > 0 && body.len > cfg.max_message {
		body = body[..cfg.max_message]
	}
	if !force_all {
		body += '\n' + footer_text(cfg, vgroup)
	}

	return serialize_message(out, body)
}

// ---- header helpers ----

// is_singleton_header reports whether a field may appear at most once (RFC 5322).
// Trace fields (received, return-path) and X-/optional fields are not singletons.
fn is_singleton_header(name string) bool {
	return name in ['from', 'to', 'cc', 'subject', 'message-id', 'reply-to', 'date', 'sender',
		'in-reply-to', 'references']
}

fn subject_tag_prefix(cfg Config) string {
	if cfg.subject.trim_space().len > 0 {
		return cfg.subject.trim_space()
	}
	return cfg.list_prefix // fallback so the tag is never "[]"
}

fn subject_tag(cfg Config, group string) string {
	p := subject_tag_prefix(cfg)
	if group.len > 0 {
		return '[${p}-${group}]'
	}
	return '[${p}]'
}

// rewrite_subject_value strips a leading SUBJPASS and any existing list tag(s),
// then prepends the current tag - so replies don't accumulate tags.
fn rewrite_subject_value(raw string, cfg Config, group string) string {
	p := subject_tag_prefix(cfg)
	mut s := decode_rfc2047(raw).trim_left(' \t')

	if cfg.subj_pass.len > 0 && s.to_lower().starts_with(cfg.subj_pass.to_lower()) {
		s = s[cfg.subj_pass.len..].trim_left(' \t')
	}

	for s.starts_with('[') {
		close := s.index(']') or { break }
		inside := s[1..close].to_lower()
		pl := p.to_lower()
		if inside == pl || inside.starts_with(pl + '-') {
			s = s[close + 1..].trim_left(' \t')
		} else {
			break
		}
	}
	return encode_rfc2047_subject('${subject_tag(cfg, group)} ${s}')
}

// normalize_list_address collapses every "<prefix>-<group>@" in a header value to
// "<prefix>@", stripping the group segment (NUNTIO or otherwise) from what
// recipients see. The match only fires when the prefix begins right at a real
// address boundary (start of the value, or just after '<', '"', ' ', ',', or ':')
// and is immediately followed by '-' or '@' - so an unrelated address that merely
// contains the prefix as a substring (e.g. "notusafa79-oops@example.com", or one
// coincidentally ending in the prefix name) is left untouched instead of having
// part of its local part silently stripped.
fn normalize_list_address(value string, prefix string) string {
	if prefix.len == 0 {
		return value
	}
	lp := prefix.to_lower()
	mut result := strings.new_builder(value.len + 16)
	mut i := 0
	for i < value.len {
		at_boundary := i == 0 || is_address_boundary(value[i - 1])
		matches_prefix := i + prefix.len <= value.len && value[i..i + prefix.len].to_lower() == lp
		followed_by_dash_or_at := i + prefix.len < value.len
			&& (value[i + prefix.len] == `-` || value[i + prefix.len] == `@`)
		if at_boundary && matches_prefix && followed_by_dash_or_at {
			result.write_string(value[i..i + prefix.len])
			i += prefix.len
			if value[i] == `-` {
				for i < value.len && value[i] != `@` {
					i++
				}
			}
			continue
		}
		result.write_u8(value[i])
		i++
	}
	return result.str()
}

// is_address_boundary reports whether c can precede the start of an address's
// local part in a header value (display-name/list punctuation).
fn is_address_boundary(c u8) bool {
	return c == `<` || c == `"` || c == ` ` || c == `,` || c == `:` || c == `\t`
}

// rewrite_from_value returns (new From value, Reply-To value). With HIDEFROM the
// From becomes the list and Reply-To the list; with REWRITEDOMAINS the From is
// munged to an "on behalf of" form and Reply-To preserves the original sender;
// otherwise the From is unchanged and Reply-To is the original sender.
fn rewrite_from_value(value string, cfg Config, group string) (string, string) {
	list := list_address_for(cfg, group)
	if cfg.hide_from {
		display := from_display_name(value)
		return '${display} <${list}>', '<${list}>'
	}
	if rewrite_domains_match(value, cfg) {
		return munge_from(value, cfg, group), value
	}
	return value, value
}

fn munge_from(value string, cfg Config, group string) string {
	p := subject_tag_prefix(cfg)
	addr := extract_address(value)
	local := addr.all_before('@')
	domain := addr.all_after('@')
	return '${p} on behalf of ${local} at ${domain} <${list_address_for(cfg, group)}>'
}

fn from_display_name(value string) string {
	v := value.trim_space()
	if v.contains('<') {
		name := v.all_before('<').trim_space().trim('"').trim_space()
		if name.len > 0 {
			return name
		}
	}
	return 'list'
}

fn rewrite_domains_match(from_value string, cfg Config) bool {
	if cfg.rewrite_domains.len == 0 {
		return false
	}
	domain := extract_address(from_value).all_after('@').to_lower()
	return should_munge_domains(cfg.rewrite_domains, domain, lookup_dmarc)
}

fn list_address_for(cfg Config, group string) string {
	if group.len > 0 {
		return '${cfg.list_prefix}-${group}@${cfg.domain_name}'
	}
	return '${cfg.list_prefix}@${cfg.domain_name}'
}

fn list_headers(cfg Config, group string) []Header {
	la := list_address_for(cfg, group)
	unsub := if group.len > 0 {
		'${cfg.list_prefix}-unsubscribe-${group}@${cfg.domain_name}'
	} else {
		'${cfg.list_prefix}-unsubscribe@${cfg.domain_name}'
	}
	return [
		Header{
			name:  'List-Id'
			value: '<${la}>'
		},
		Header{
			name:  'Mailing-list'
			value: 'list ${la}'
		},
		Header{
			name:  'List-Post'
			value: '<mailto:${la}>'
		},
		Header{
			name:  'List-Unsubscribe'
			value: '<mailto:${unsub}>'
		},
	]
}

fn footer_text(cfg Config, group string) string {
	unsub := if group.len > 0 {
		'${cfg.list_prefix}-unsubscribe-${group}@${cfg.domain_name}'
	} else {
		'${cfg.list_prefix}-unsubscribe@${cfg.domain_name}'
	}
	if cfg.no_login {
		return '---\nTo unsubscribe send a message to ${unsub}\n'
	}
	foot := if cfg.footer.len > 0 { cfg.footer } else { 'Powered by listdist; written by Geoff' }
	// cfg.site_base() (not cfg.site_url directly) so an unset SITEURL falls back to
	// scheme://www.<domain> instead of leaving a dangling, empty URL in every
	// message the list sends out (see Config.site_base for why this matters).
	return '--- ${foot}\nTo manage your subscription go to ${cfg.site_base()}\nor to unsubscribe send a message to ${unsub}\n'
}

fn new_message_id(cfg Config) string {
	return '<${time.now().unix()}.${os.getpid()}@${cfg.domain_name}>'
}
