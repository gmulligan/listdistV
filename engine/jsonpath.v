module engine

import x.json2

pub fn json_get(root json2.Any, path string) ?json2.Any {
	mut current := root

	for part in path.split('.') {
		if current is map[string]json2.Any {
			current = map_get_ci(current, part) or { return none }
		} else {
			return none
		}
	}

	return current
}

// map_get_ci looks up a key, preferring an exact match and falling back to a
// case-insensitive match. The record data is inconsistent about case (e.g. the
// secondary-email bucket appears as both "On" and "ON", fields as "squadron" vs
// "Squadron"); the C navigated keys case-insensitively, so this matches it.
fn map_get_ci(m map[string]json2.Any, key string) ?json2.Any {
	if key in m {
		return m[key] or { return none }
	}
	for k, v in m {
		if k.to_lower() == key.to_lower() {
			return v
		}
	}
	return none
}

pub fn any_to_string(v json2.Any) string {
	match v {
		string {
			return v
		}
		bool {
			return v.str()
		}
		i64 {
			return v.str()
		}
		f64 {
			return v.str()
		}
		[]json2.Any {
			mut out := []string{}
			for x in v {
				out << any_to_string(x)
			}
			return out.join(' ')
		}
		else {
			return v.str()
		}
	}
}

pub fn any_to_bool(v json2.Any) bool {
	match v {
		bool {
			return v
		}
		string {
			return v.to_lower() in ['true', 'yes', 'on', '1']
		}
		i64 {
			return v != 0
		}
		f64 {
			return v != 0.0
		}
		else {
			return false
		}
	}
}

pub fn any_to_string_array(v json2.Any) []string {
	match v {
		[]json2.Any {
			mut out := []string{}
			for x in v {
				out << any_to_string(x)
			}
			return out
		}
		string {
			return [v]
		}
		else {
			return []string{}
		}
	}
}
