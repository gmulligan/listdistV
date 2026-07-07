module engine

import os

fn test_page_opts_injects_background_favicon_banner() {
	html := page_opts('Title', '<p>hi</p>', PageOpts{
		background_color: '#eee'
		background_image: 'https://x.test/bg.gif'
		favicon:          '/fav.ico'
		banner:           '<div class="site-banner">BANNER</div>'
	})
	// background rule emitted with both color and image (url verbatim)
	assert html.contains("background-color: #eee;")
	assert html.contains("background-image: url('https://x.test/bg.gif');")
	// favicon link in head
	assert html.contains('<link rel="shortcut icon" href="/fav.ico">')
	// banner before the body content
	bpos := html.index('BANNER') or { -1 }
	hpos := html.index('<p>hi</p>') or { -1 }
	assert bpos >= 0 && hpos >= 0 && bpos < hpos
}

fn test_page_opts_empty_opts_no_extra() {
	html := page_opts('T', '<p>b</p>', PageOpts{})
	assert !html.contains('shortcut icon')
	// no injected body{} override rule when nothing configured
	assert !html.contains("background-image: url(")
}

fn test_page_delegates() {
	// the simple wrapper still works and has no banner/favicon
	html := page('T', '<p>b</p>')
	assert html.contains('<p>b</p>')
	assert !html.contains('shortcut icon')
}

fn test_background_local_file_served_via_route() {
	dir := os.join_path(os.temp_dir(), 'ld_bg_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	os.write_file(os.join_path(dir, 'falcon.png'), '\x89PNGdata') or { panic(err) }

	// a plain filename that exists in the config dir -> served locally at /bg
	cfg_local := Config{
		...base_config('/u')
		config_dir:       dir
		background_image: 'falcon.png'
	}
	assert cfg_local.background_file() == os.join_path(dir, 'falcon.png')
	assert cfg_local.background_css_url() == '/bg'

	// a missing file -> not served locally, emitted verbatim
	cfg_missing := Config{
		...base_config('/u')
		config_dir:       dir
		background_image: 'nope.png'
	}
	assert cfg_missing.background_file() == ''
	assert cfg_missing.background_css_url() == 'nope.png'

	// an external URL -> never served locally, emitted verbatim
	cfg_url := Config{
		...base_config('/u')
		config_dir:       dir
		background_image: 'https://cdn.test/bg.png'
	}
	assert cfg_url.background_file() == ''
	assert cfg_url.background_css_url() == 'https://cdn.test/bg.png'

	// unset -> nothing
	cfg_none := Config{
		...base_config('/u')
		config_dir: dir
	}
	assert cfg_none.background_file() == ''
	assert cfg_none.background_css_url() == ''
}
