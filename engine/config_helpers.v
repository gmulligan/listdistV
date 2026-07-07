module engine

import os

// captcha_ok verifies a self-service signup captcha answer (ports the usafa
// check_captcha). Accepted answers come from CAPTCHAA (comma-separated) when set;
// otherwise the default is the original usafa set - the four words of "LCWB"
// (Last, Class, With, Balls). Matching is case-insensitive, and (like the C) any
// accepted word passes regardless of which letter was displayed.
pub fn (cfg Config) captcha_ok(answer string) bool {
	a := answer.trim_space().to_lower()
	if a.len == 0 {
		return false
	}
	mut accepted := ['last', 'class', 'with', 'balls']
	if cfg.captcha_a.trim_space().len > 0 {
		accepted = cfg.captcha_a.split(',').map(it.trim_space().to_lower()).filter(it.len > 0)
	}
	return a in accepted
}

// background_file returns the on-disk path of a background image the app should
// serve itself, or '' if BACKGROUNDIMAGE is unset or is an external URL. A value
// that isn't an http(s) URL is treated as a file (resolved relative to the config
// directory) and served locally when it exists - so a plain filename in the config
// dir works without any reverse-proxy static rule.
pub fn (cfg Config) background_file() string {
	v := cfg.background_image.trim_space()
	if v.len == 0 {
		return ''
	}
	lv := v.to_lower()
	if lv.starts_with('http://') || lv.starts_with('https://') {
		return ''
	}
	p := if os.is_abs_path(v) { v } else { os.join_path(cfg.config_dir, v) }
	if os.exists(p) && !os.is_dir(p) {
		return p
	}
	return ''
}

// background_css_url is the value to place in the page's CSS url(): the internal
// /bg route when the image is served locally, otherwise the configured value
// verbatim (an external URL or a proxy-served path).
pub fn (cfg Config) background_css_url() string {
	if cfg.background_file().len > 0 {
		return '/bg'
	}
	return cfg.background_image
}

// url_scheme is the scheme to use for links/images we build ourselves (the
// tracking beacon, and the site_base fallback below): https when SITEURL says
// so, http otherwise. Config-only (no DNS/network) so it's usable anywhere a
// Config is in scope, including the pure message-rewrite path.
pub fn (cfg Config) url_scheme() string {
	return if cfg.site_url.to_lower().starts_with('https') { 'https' } else { 'http' }
}

// site_base is the absolute URL prefix for links in emails: SITEURL if
// configured, otherwise scheme://www.<domain> (same host shape as the tracking
// beacon). This is the single source of truth for "what site URL do we put in
// outgoing mail" - every place that builds such a link (account emails, the
// list-distribution footer's unsubscribe/manage-subscription line, ...) must
// go through this rather than reading cfg.site_url directly, or an unset
// SITEURL silently produces a dangling/empty link in every message sent.
pub fn (cfg Config) site_base() string {
	s := cfg.site_url.trim_space()
	if s.len > 0 {
		return s.trim_string_right('/')
	}
	return '${cfg.url_scheme()}://www.${cfg.domain_name}'
}

pub fn (cfg Config) has_field(name string) bool {
	target := name.to_lower()
	for field in cfg.fields {
		if field.to_lower() == target {
			return true
		}
	}
	return false
}

pub fn (cfg Config) configured_group_names() []string {
	mut names := []string{}
	for g in cfg.groups {
		if g.name.len > 0 {
			names << g.name
		}
	}
	names.sort()
	return names
}

pub fn (cfg Config) has_configured_groups() bool {
	return cfg.groups.len > 0
}

// is_configured_group reports whether `name` matches a configured group
// (case-insensitive).
pub fn (cfg Config) is_configured_group(name string) bool {
	for g in cfg.groups {
		if g.name.to_lower() == name.to_lower() {
			return true
		}
	}
	return false
}

// is_list_admin reports whether `addr` is one of the LISTADMIN addresses
// (comma/space separated, case-insensitive).
pub fn (cfg Config) is_list_admin(addr string) bool {
	a := addr.trim_space().to_lower()
	if a.len == 0 {
		return false
	}
	for admin in cfg.list_admin.split_any(', ') {
		if admin.trim_space().to_lower() == a {
			return true
		}
	}
	return false
}

pub fn (cfg Config) group_by_name(name string) ?GroupConfig {
	target := name.to_lower()
	for g in cfg.groups {
		if g.name.to_lower() == target {
			return g
		}
	}
	return none
}
