module engine

import os
import x.json2

// FileIssues summarizes what's wrong with one user record, whether or not
// --fix was requested - the report is the same either way; --fix additionally
// writes the corrected file back to disk.
pub struct FileIssues {
pub:
	file             string   // record filename (stem, no .json)
	parse_error      string   // non-empty if the file isn't valid JSON at all; every other field is meaningless when this is set
	duplicate_keys   []string // distinct key names that appeared more than once at some nesting level in the raw text
	placeholder_primary bool  // Email.Primary holds no real address (e.g. ["ON"], or a bare non-address string) - already inert at runtime, just misleading on disk
	duplicate_groups []string // group names that appeared more than once in Groups (case-insensitive)
	missing_name     bool     // LastName or FirstName is empty or absent
}

pub fn (fi FileIssues) has_issues() bool {
	return fi.parse_error.len > 0 || fi.duplicate_keys.len > 0 || fi.placeholder_primary
		|| fi.duplicate_groups.len > 0 || fi.missing_name
}

// run_cleanup scans every *.json record in USERDIR and reports what's wrong.
// When apply_fixes is true, files with fixable issues (duplicate_keys,
// placeholder_primary, duplicate_groups) are rewritten via the same
// atomic-write path as a normal edit; missing_name and parse_error are
// reported only, since there's no safe value to fill in automatically. Results
// are returned in filename order regardless of apply_fixes, so `cleanup`
// (dry run) and `cleanup --fix` show the same report shape.
pub fn (ld Listdist) run_cleanup(apply_fixes bool) ![]FileIssues {
	dir := ld.config.user_dir
	if !os.exists(dir) {
		return error('directory does not exist: ${dir}')
	}
	if !os.is_dir(dir) {
		return error('not a directory: ${dir}')
	}
	mut files := os.ls(dir)!
	files.sort()

	mut out := []FileIssues{}
	for file in files {
		if !file.ends_with('.json') {
			continue
		}
		stem := file.trim_string_right('.json')
		path := os.join_path(dir, file)
		raw := os.read_file(path) or {
			out << FileIssues{
				file:        stem
				parse_error: 'could not read file: ${err}'
			}
			continue
		}
		decoded := json2.decode[json2.Any](raw) or {
			out << FileIssues{
				file:        stem
				parse_error: 'invalid JSON: ${err}'
			}
			continue
		}
		mut data := map[string]json2.Any{}
		if decoded is map[string]json2.Any {
			data = decoded.clone()
		} else {
			out << FileIssues{
				file:        stem
				parse_error: 'top level is not a JSON object'
			}
			continue
		}

		dup_keys := find_duplicate_keys(raw)
		cleaned, placeholder_primary, dup_groups := clean_user_data(data)
		missing_name := get_str_field(data, 'LastName').trim_space().len == 0
			|| get_str_field(data, 'FirstName').trim_space().len == 0

		issues := FileIssues{
			file:                stem
			duplicate_keys:      dup_keys
			placeholder_primary: placeholder_primary
			duplicate_groups:    dup_groups
			missing_name:        missing_name
		}
		out << issues

		needs_rewrite := apply_fixes
			&& (dup_keys.len > 0 || placeholder_primary || dup_groups.len > 0)
		if needs_rewrite {
			write_json(ld.config, stem, cleaned) or {
				return error('failed writing ${file}: ${err}')
			}
		}
	}
	return out
}

fn get_str_field(data map[string]json2.Any, key string) string {
	v := data[key] or { return '' }
	return any_to_string(v)
}

// clean_user_data applies the safe, well-defined fixes: dropping an Email.Primary
// that holds no real address (already inert at runtime - see
// primary_email_active, which ignores it the same way), and de-duplicating
// Groups. Returns the (possibly unchanged) data plus flags for what it found,
// so run_cleanup can report accurately even when apply_fixes is false.
fn clean_user_data(data map[string]json2.Any) (map[string]json2.Any, bool, []string) {
	mut out := data.clone()
	mut placeholder_primary := false

	if email_any := out['Email'] {
		if email_any is map[string]json2.Any {
			mut email := email_any.clone()
			if primary_any := email['Primary'] {
				if is_placeholder_primary(primary_any) {
					placeholder_primary = true
					email.delete('Primary')
					out['Email'] = json2.Any(email)
				}
			}
		}
	}

	mut dup_groups := []string{}
	if groups_any := out['Groups'] {
		if groups_any is []json2.Any {
			deduped, dups := dedup_groups(groups_any)
			dup_groups = dups.clone()
			if dups.len > 0 {
				out['Groups'] = json2.Any(deduped)
			}
		}
	}

	return out, placeholder_primary, dup_groups
}

// is_placeholder_primary reports whether an Email.Primary value holds no real
// address: a bare non-address string, or an array whose first element isn't a
// valid address (a status token like "ON" with nothing else, matching exactly
// what primary_email_active already treats as "no active primary" - so
// removing it changes nothing about how the record behaves, just makes the
// file honest about it).
fn is_placeholder_primary(v json2.Any) bool {
	match v {
		string {
			return v.trim_space().len > 0 && !valid_addr(v)
		}
		[]json2.Any {
			if v.len == 0 {
				return true
			}
			return !valid_addr(any_to_string(v[0]))
		}
		else {
			return false
		}
	}
}

// dedup_groups removes case-insensitive duplicate entries from a Groups array,
// keeping the first occurrence's casing and overall order. Returns the
// deduplicated list and the distinct names that had a duplicate.
fn dedup_groups(groups []json2.Any) ([]json2.Any, []string) {
	mut seen := map[string]bool{}
	mut dup_names := []string{}
	mut out := []json2.Any{}
	for g in groups {
		name := any_to_string(g)
		key := name.to_lower()
		if key in seen {
			if name !in dup_names {
				dup_names << name
			}
			continue
		}
		seen[key] = true
		out << g
	}
	return out, dup_names
}

// find_duplicate_keys scans raw JSON text (not the decoded value, since a
// standard decoder already silently resolves duplicate keys to whichever
// occurrence came last - see json2's behavior - making them invisible once
// parsed) and reports every key name that appears more than once within the
// same object. Nested objects (e.g. "Email", "Address") each get their own
// independent scope, matching JSON's actual scoping rules: a key repeated
// inside "Email" is a duplicate; the same key name also appearing once at the
// top level is not. Relies only on JSON's grammar guarantee that a string
// token is a key if and only if it's followed (skipping whitespace) by a
// colon - true regardless of nesting - so no separate object/array tracking is
// needed beyond matching "{" with the key-set stack.
fn find_duplicate_keys(raw string) []string {
	mut dups := []string{}
	mut obj_keys := [][]string{}
	mut i := 0
	n := raw.len
	for i < n {
		c := raw[i]
		if c == `"` {
			start := i + 1
			mut j := start
			for j < n && raw[j] != `"` {
				if raw[j] == `\\` && j + 1 < n {
					j += 2
					continue
				}
				j++
			}
			text := if j <= n { raw[start..j] } else { '' }
			i = j + 1
			mut k := i
			for k < n && raw[k].is_space() {
				k++
			}
			if k < n && raw[k] == `:` && obj_keys.len > 0 {
				depth := obj_keys.len - 1
				if text in obj_keys[depth] {
					if text !in dups {
						dups << text
					}
				} else {
					obj_keys[depth] << text
				}
			}
			continue
		} else if c == `{` {
			obj_keys << []string{}
			i++
		} else if c == `}` {
			if obj_keys.len > 0 {
				obj_keys.delete(obj_keys.len - 1)
			}
			i++
		} else {
			i++
		}
	}
	return dups
}
