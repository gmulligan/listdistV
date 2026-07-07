module usafa

import engine
import x.json2
import os

fn test_picture_cell_shows_existing_pic() {
	dir := os.join_path(os.temp_dir(), 'ld_pcell_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	user := engine.User{
		file: os.join_path(dir, 'jane.json')
		data: json2.Any({
			'LastName': json2.Any('Doe')
		})
	}
	os.write_file(user.pic_path(dir, 1), 'x') or { panic(err) }

	mut cfg := engine.base_config(dir)
	cfg = engine.Config{
		...cfg
		pictures:  1
		pic_name1: 'Graduation'
	}
	form := UserForm{
		config:       cfg
		user:         user
		new_user:     false
		read_only:    false
		acting_admin: true
	}
	html := form.render()
	// the existing picture is displayed (not just the upload box)
	assert html.contains('src="/user/jane/pic/1"'), 'expected current picture img'
	assert html.contains('name="pic1"'), 'expected upload input'
}


fn admin_user() engine.User {
	return engine.User{
		file: 'boss.json'
		data: json2.Any({
			'LastName': json2.Any('Boss')
			'Admin':    json2.Any(true)
		})
	}
}

fn plain_user() engine.User {
	return engine.User{
		file: 'jane.json'
		data: json2.Any({
			'LastName': json2.Any('Doe')
		})
	}
}

fn test_admin_form_shows_permission_flags() {
	cfg := engine.base_config('/tmp/users')
	form := UserForm{
		config:       cfg
		user:         admin_user()
		new_user:     false
		read_only:    false
		acting_admin: true
	}
	html := form.render()
	assert html.contains('name="Admin"'), 'Admin checkbox missing'
	assert html.contains('name="Passlist"'), 'Passlist checkbox missing'
	assert html.contains('name="Moderated"'), 'Moderated checkbox missing'
	assert html.contains('<h3>Permissions</h3>')
}

fn test_non_admin_form_hides_permission_flags() {
	cfg := engine.base_config('/tmp/users')
	form := UserForm{
		config:       cfg
		user:         plain_user()
		new_user:     false
		read_only:    false
		acting_admin: false
	}
	html := form.render()
	assert !html.contains('name="Admin"'), 'Admin checkbox leaked to non-admin form'
	assert !html.contains('name="Passlist"')
	assert !html.contains('<h3>Permissions</h3>')
}

fn test_admin_sees_bad_old_emails_on_any_record() {
	// An admin editing an ordinary member must see the Bad/Old Emails field,
	// even though that member's own Admin flag is false.
	cfg := engine.Config{
		...engine.base_config('/tmp/users')
		fields: ['BadEmails']
	}
	form := UserForm{
		config:       cfg
		user:         plain_user() // a non-admin member record
		new_user:     false
		read_only:    false
		acting_admin: true // ...being edited by an admin
	}
	html := form.render()
	assert html.contains('name="BadEmails"'), 'Bad/Old Emails field missing for admin editing a member'
}

fn test_picture_cell_ignores_base_path() {
	dir := os.join_path(os.temp_dir(), 'ld_pcell_bp_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer {
		os.rmdir_all(dir) or {}
	}
	user := engine.User{
		file: os.join_path(dir, 'jane.json')
		data: json2.Any({
			'LastName': json2.Any('Doe')
		})
	}
	os.write_file(user.pic_path(dir, 1), 'x') or { panic(err) }

	mut cfg := engine.base_config(dir)
	cfg = engine.Config{
		...cfg
		pictures:  1
		pic_name1: 'Graduation'
		base_path: '/usafa79'
	}
	form := UserForm{
		config:       cfg
		user:         user
		new_user:     false
		read_only:    false
		acting_admin: false
	}
	// picture_cell has no idea BASEPATH exists; chrome() applies it afterward
	// to the whole finished page, so this must stay a plain, unprefixed path.
	html := form.picture_cell(1, cfg.pic_name1)
	assert html.contains('src="/user/jane/pic/1"')
	assert !html.contains('/usafa79')
}
