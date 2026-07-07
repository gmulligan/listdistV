module engine

import os
import strings

// archive_names lists available archives by scanning the config directory for
// hypermail output dirs (<name>.dir) and returning the base names (ports
// list_archives). Sorted for stable display.
pub fn archive_names(config_dir string) []string {
	mut out := []string{}
	entries := os.ls(config_dir) or { return out }
	for e in entries {
		if e.ends_with('.dir') {
			if os.is_dir(os.join_path(config_dir, e)) {
				out << e[..e.len - 4]
			}
		}
	}
	out.sort()
	return out
}

// archive_group returns the group embedded in a per-group archive name
// ("archive-COFFEE" -> "COFFEE"), or '' for the combined "archive".
fn archive_group(name string) string {
	if name.contains('-') {
		return name.all_after('archive-')
	}
	return ''
}

// archive_allowed ports the show_archive access check: admins see every archive;
// for a per-group archive (mode 1, name has a group), a non-admin must belong to
// that group. The combined archive and COMBINED mode are open to any member.
pub fn archive_allowed(name string, is_admin bool, mode int, user User) bool {
	if is_admin {
		return true
	}
	if mode == 1 {
		g := archive_group(name)
		if g.len > 0 {
			return user.is_in_group(g)
		}
	}
	return true
}

// archive_page_path is the hypermail HTML file for a page: index/author/date/
// subject/attachment or a message number -> <config_dir>/<name>.dir/<page>.html.
pub fn archive_page_path(config_dir string, name string, page string) string {
	return os.join_path(config_dir, '${name}.dir', '${page}.html')
}

// valid_archive_seg guards a name/page path segment against traversal: only
// letters, digits, '-' and '_' (so it can never escape the archive directory).
pub fn valid_archive_seg(s string) bool {
	if s.len == 0 || s.contains('..') {
		return false
	}
	for c in s {
		if !(c.is_letter() || c.is_digit() || c == `-` || c == `_`) {
			return false
		}
	}
	return true
}

// rewrite_archive_links rewrites relative *.html hrefs in hypermail output so they
// route back through the app (/archive/<name> for index, /archive/<name>/<page>
// otherwise), keeping the archive behind the app's auth. Absolute URLs, mailto:,
// and pure #anchors are left untouched. (Matches the intent of show_archive's link
// rewriting, targeting clean app routes.)
pub fn rewrite_archive_links(html string, name string) string {
	needle := 'href="'
	mut out := strings.new_builder(html.len + 64)
	mut rest := html
	for {
		low := rest.to_lower()
		pos := low.index(needle) or {
			out.write_string(rest)
			break
		}
		out.write_string(rest[..pos + needle.len]) // includes the original href="
		after := rest[pos + needle.len..]
		endq := after.index('"') or {
			out.write_string(after)
			break
		}
		out.write_string(rewrite_one_href(after[..endq], name))
		out.write_string('"')
		rest = after[endq + 1..]
	}
	return out.str()
}

fn rewrite_one_href(target string, name string) string {
	if target.starts_with('#') || target.starts_with('/') || target.starts_with('mailto:')
		|| target.contains('://') {
		return target
	}
	mut file := target
	mut anchor := ''
	if h := target.index('#') {
		file = target[..h]
		anchor = target[h..]
	}
	if !file.ends_with('.html') {
		return target
	}
	base := file[..file.len - 5]
	if base == 'index' {
		return '/archive/${name}${anchor}'
	}
	return '/archive/${name}/${base}${anchor}'
}
