module engine

import os
import x.json2

fn av_user(groups []string) User {
	mut arr := []json2.Any{}
	for g in groups {
		arr << json2.Any(g)
	}
	m := {
		'LastName': json2.Any('X')
		'Groups':   json2.Any(arr)
	}
	return User{
		file: '/u/av.json'
		data: json2.Any(m)
	}
}

fn test_archive_names_scans_dirs() {
	dir := os.join_path(os.temp_dir(), 'ld_avn_${os.getpid()}')
	os.mkdir_all(os.join_path(dir, 'archive.dir')) or { panic(err) }
	os.mkdir_all(os.join_path(dir, 'archive-COFFEE.dir')) or { panic(err) }
	os.write_file(os.join_path(dir, 'archive'), 'mbox') or { panic(err) } // not a dir
	os.write_file(os.join_path(dir, 'notes.txt'), 'x') or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	names := archive_names(dir)
	assert names == ['archive', 'archive-COFFEE'] // sorted, .dir stripped, files ignored
}

fn test_archive_allowed_rules() {
	admin := av_user([])
	member := av_user(['COFFEE'])
	outsider := av_user(['TEA'])

	// admin sees everything
	assert archive_allowed('archive-COFFEE', true, 1, admin)
	// mode 1, per-group: only members
	assert archive_allowed('archive-COFFEE', false, 1, member)
	assert !archive_allowed('archive-COFFEE', false, 1, outsider)
	// combined archive is open to any member in mode 1
	assert archive_allowed('archive', false, 1, outsider)
	// COMBINED mode (2): no per-group restriction
	assert archive_allowed('archive-COFFEE', false, 2, outsider)
}

fn test_valid_archive_seg_blocks_traversal() {
	assert valid_archive_seg('index')
	assert valid_archive_seg('archive-COFFEE')
	assert valid_archive_seg('0042')
	assert valid_archive_seg('msg00042')
	assert !valid_archive_seg('..')
	assert !valid_archive_seg('../etc/passwd')
	assert !valid_archive_seg('a/b')
	assert !valid_archive_seg('')
}

fn test_rewrite_archive_links() {
	name := 'archive-COFFEE'
	html := '<a href="index.html">Index</a> <a href="author.html">By author</a> ' +
		'<a href="0042.html">msg</a> <a href="date.html#msg00007">jump</a> ' +
		'<a href="mailto:x@y.com">mail</a> <a href="http://example.com/">ext</a> ' +
		'<a href="#top">top</a>'
	out := rewrite_archive_links(html, name)
	assert out.contains('href="/archive/archive-COFFEE"') // index -> base
	assert out.contains('href="/archive/archive-COFFEE/author"')
	assert out.contains('href="/archive/archive-COFFEE/0042"')
	assert out.contains('href="/archive/archive-COFFEE/date#msg00007"') // anchor kept
	// left untouched
	assert out.contains('href="mailto:x@y.com"')
	assert out.contains('href="http://example.com/"')
	assert out.contains('href="#top"')
	// original relative .html targets fully rewritten (none survive)
	assert !out.contains('href="index.html"')
	assert !out.contains('href="author.html"')
}

fn test_archive_page_path() {
	assert archive_page_path('/var/list', 'archive-COFFEE', 'index') == '/var/list/archive-COFFEE.dir/index.html'
	assert archive_page_path('/var/list', 'archive', '0042') == '/var/list/archive.dir/0042.html'
}
