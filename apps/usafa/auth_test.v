module usafa

import engine

fn secure_test_app(site_url string) App {
	cfg := engine.Config{
		...engine.base_config('/u')
		site_url: site_url
	}
	return App{
		ld: engine.Listdist{
			config: cfg
		}
	}
}

fn test_secure_cookies_off_by_default_over_plain_http() {
	// SITEURL unset (your current setup, before HTTPS): the cookie must NOT be
	// Secure, or browsers silently drop it and every login breaks.
	app := secure_test_app('')
	assert app.secure_cookies() == false
}

fn test_secure_cookies_off_for_explicit_http() {
	app := secure_test_app('http://listdist.com')
	assert app.secure_cookies() == false
}

fn test_secure_cookies_on_once_site_url_is_https() {
	// The moment SITEURL is switched to an https:// address, the cookie follows
	// automatically - no code change needed at that point.
	app := secure_test_app('https://listdist.com')
	assert app.secure_cookies() == true
}
