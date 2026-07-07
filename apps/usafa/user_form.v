module usafa

import engine
import time

struct UserForm {
	config       engine.Config
	user         engine.User
	new_user     bool
	read_only    bool
	acting_admin bool // admin status of the VIEWER, set by the route (not the record)
}

fn (f UserForm) render() string {
	return '
		${f.header()}
		<section class="card">
			${f.open_form()}
			${f.hidden_fields()}
			${f.primary_email()}
			${f.name_fields()}
			${f.bad_emails()}
			${f.nickname()}
			${f.pictures()}
			${f.tracking_info()}
			${f.birthday_deceased()}
			${f.company()}
			${f.extra_emails()}
			${f.spouse()}
			${f.squadron()}
			${f.address()}
			${f.phones()}
			${f.permission_flags()}
			${f.groups()}
			${f.password()}
			${f.captcha()}
			${f.last_update()}
			${f.submit_buttons()}
			</form>
			${f.secondary_buttons()}
		</section>
	'
}

fn (f UserForm) header() string {
	title := if f.new_user { 'Add User' } else { f.user.full_name() }
	return '
		<header class="page-header">
			<h1>${engine.html_escape(title)}</h1>
			<p class="muted">Follows the structure of the USAFA print_user_form().</p>
			<p>
				<a href="/users">List Classmates</a>
			</p>
		</header>
	'
}

fn (f UserForm) open_form() string {
	action := if f.new_user { '/adduser' } else { '/user/${engine.html_attr_escape(f.user.id())}/update' }
	enctype := if f.config.pictures > 0 { ' enctype="multipart/form-data"' } else { '' }
	return '<form method="post" action="${action}"${enctype}>'
}

fn (f UserForm) hidden_fields() string {
	mut out := []string{}
	out << '<input type="hidden" name="id" value="${engine.html_attr_escape(f.user.id())}">'
	if !f.new_user {
		out << '<input type="hidden" name="md5" value="${engine.html_attr_escape(f.user.id())}">'
	}
	return out.join('\n')
}

fn (f UserForm) primary_email() string {
	mut row := f.text_inner('Email', 'Email.Primary', f.user.email_primary(), 30, true)
	if f.is_admin() {
		row += f.checkbox_inline("Don't send", 'Email.Primary.Off', !f.user.is_on('Email.Primary'))
	}
	return f.row(row)
}

fn (f UserForm) name_fields() string {
	mut row := f.text_inner('First Name', 'FirstName', f.user.get_string('FirstName'), 24, false)
	row += f.text_inner('Last Name', 'LastName', f.user.get_string('LastName'), 24, true)
	if f.config.has_field('Nee') {
		row += f.text_inner('Name at Graduation', 'Nee', f.user.get_string('Nee'), 24, false)
	}
	return f.row(row)
}

fn (f UserForm) bad_emails() string {
	if f.new_user || !f.is_admin() || !f.config.has_field('BadEmails') {
		return ''
	}
	return '
		<div class="form-row">
			<label class="form-field wide">
				<span>Bad/Old Emails</span>
				<textarea name="BadEmails"${f.disabled_attr()}>${engine.html_escape(f.user.get_string('BadEmails'))}</textarea>
			</label>
		</div>
	'
}

fn (f UserForm) nickname() string {
	mut row := f.text_inner('Nick Name', 'NickName', f.user.get_string('NickName'), 24, false)
	row += f.text_inner('Spouse Name', 'SpouseName', f.user.get_string('SpouseName'), 24, false)
	return f.row(row)
}

fn (f UserForm) pictures() string {
	if f.config.pictures <= 0 {
		return ''
	}

	mut cells := []string{}
	cells << f.picture_cell(1, f.config.pic_name1)

	if f.config.pictures > 1 {
		cells << f.picture_cell(2, f.config.pic_name2)
	}

	return '
		<h3>Pictures</h3>
		<div class="picture-row">
			${cells.join('\n')}
		</div>
	'
}

fn (f UserForm) picture_cell(n int, configured_name string) string {
	label := if configured_name.starts_with('!') { configured_name[1..] } else { configured_name }
	can_upload := !configured_name.starts_with('!') || f.is_admin()

	// Show the current picture if the user already has one on disk.
	mut current := '<div class="picture-placeholder">pic${n}</div>'
	if !f.new_user && f.user.has_pic(f.config.user_dir, n) {
		src := '/user/${f.user.id()}/pic/${n}'
		current = '<img class="picture-current" width="100" src="${src}" alt="${engine.html_attr_escape(label)}">'
	}

	mut upload := ''
	if can_upload {
		upload = '<input type="file" accept="image/*" name="pic${n}"${f.disabled_attr()}>'
	}

	mut remove := ''
	if can_upload && !f.new_user && f.user.has_pic(f.config.user_dir, n) {
		remove = '<label class="picture-remove"><input type="checkbox" name="pic${n}rm"${f.disabled_attr()}> Remove</label>'
	}

	return '
		<div class="picture-box">
			<div class="picture-label">${engine.html_escape(label)}</div>
			${current}
			${upload}
			${remove}
		</div>
	'
}

fn (f UserForm) tracking_info() string {
	// Show open-tracking status to admins only, when TRACK is enabled.
	if !f.config.track || !f.acting_admin || f.new_user {
		return ''
	}
	n := f.user.open_count(f.config.user_dir)
	status := if n == 0 { 'not opened yet' } else { 'opened ${n} time${if n == 1 { '' } else { 's' }}' }
	return '<p class="muted">Tracking: ${status}</p>'
}

fn (f UserForm) birthday_deceased() string {
	mut row := f.text_inner('Birthday (YYYY-MM-DD)', 'BDate', f.user.get_string('BDate'), 11, false)
	if f.is_admin() {
		row += f.radio_bool_inline('Deceased', 'Deceased', f.user.get_bool('Deceased'))
	}
	return f.row(row)
}

fn (f UserForm) company() string {
	return f.row(f.text_inner('Company', 'Company', f.user.get_string('Company'), 32, false))
}

fn (f UserForm) extra_emails() string {
	mut out := []string{}
	out << '<p class="muted">No need to enter duplicate email addresses</p>'

	mut extra := []string{}
	for email in f.user.emails_on() {
		if email != f.user.email_primary() && email != f.user.spouse_email() {
			extra << '${email}|true'
		}
	}
	for email in f.user.emails_off() {
		extra << '${email}|false'
	}

	mut ecount := 2
	for item in extra {
		parts := item.split('|')
		email := if parts.len > 0 { parts[0] } else { '' }
		send := if parts.len > 1 { parts[1] == 'true' } else { true }
		out << f.email_extra_row(ecount, email, send)
		ecount++
	}

	for ecount <= 3 {
		out << f.email_extra_row(ecount, '', false)
		ecount++
	}

	return out.join('\n')
}

fn (f UserForm) email_extra_row(n int, email string, send bool) string {
	return f.row(
		f.text_inner('Email(${n})', 'Email${n}', email, 30, false) +
		f.radio_bool_inline('Send emails to this address?', 'Email${n}SEND', send)
	)
}

fn (f UserForm) spouse() string {
	mut row := f.text_inner('Spouse', 'Spouse', f.user.get_string('Spouse'), 24, false)
	row += f.text_inner('Spouse Email', 'Email.Spouse', f.user.spouse_email(), 30, false)
	return f.row(row)
}

fn (f UserForm) squadron() string {
	mut row := '
		<label class="form-field">
			<span>Squadron</span>
			<select name="Squadron" required${f.disabled_attr()}>
				<option value="">Choose</option>
				${f.squadron_options()}
			</select>
		</label>
	'
	row += f.radio_bool_inline('Send Squadron Email', 'Email.Squadron', f.user.is_on('Email.Squadron'))
	return f.row(row)
}

fn (f UserForm) squadron_options() string {
	current := f.user.get_string('Squadron')
	mut out := []string{}
	for sq in 1 .. 42 {
		value := 'CS${sq:02d}'
		selected := if current == value { ' selected' } else { '' }
		out << '<option value="${value}"${selected}>${value}</option>'
	}
	return out.join('\n')
}

fn (f UserForm) address() string {
	mut row := f.text_inner('City', 'Address.City', f.user.get_string('Address.City'), 28, false)
	row += f.text_inner('State', 'Address.State', f.user.get_string('Address.State'), 4, false)
	row += f.text_inner('Zip', 'Address.Zip', f.user.get_string('Address.Zip'), 7, false)
	return '<h3>Address</h3>${f.row(row)}'
}

fn (f UserForm) phones() string {
	mut out := []string{}
	out << f.row(f.text_inner('Home Phone (xxx.xxx.xxxx)', 'Phone.Home', f.user.phone('Home'), 15, false))
	out << f.row(f.text_inner('Mobile Phone', 'Phone.Mobile', f.user.phone('Mobile'), 15, false))
	out << f.row(f.text_inner('Business Phone', 'Phone.Business', f.user.phone('Business'), 15, false))
	return '<h3>Phones</h3>${out.join('\n')}'
}

// permission_flags renders the admin-only Passlist / Moderate / Admin
// checkboxes that the C print_user_form emits via print_form_groups(). They are
// stored as top-level booleans and are gated in the write allowlist's
// admin_fields, so a non-admin submit can never set them.
fn (f UserForm) permission_flags() string {
	if !f.is_admin() {
		return ''
	}
	mode := f.config.moderated.to_lower()
	mut out := []string{}
	if mode != 'open' {
		out << f.bool_checkbox('Pass List', 'Passlist', f.user.is_on('Passlist'))
	}
	if mode !in ['all', 'drop'] {
		out << f.bool_checkbox('Moderate', 'Moderated', f.user.is_on('Moderated'))
	}
	out << f.bool_checkbox('Admin', 'Admin', f.user.is_on('Admin'))
	return '
		<h3>Permissions</h3>
		<div class="checkbox-list">
			${out.join('\n')}
		</div>
	'
}

// bool_checkbox renders a checkbox whose checked value is the string "true", so
// the write path stores it as a real JSON boolean (matching the C build_json).
fn (f UserForm) bool_checkbox(label string, name string, checked bool) string {
	chk := if checked { ' checked' } else { '' }
	return '
		<label class="checkbox-inline">
			<input type="checkbox" name="${engine.html_attr_escape(name)}" value="true"${chk}${f.disabled_attr()}>
			${engine.html_escape(label)}
		</label>
	'
}

fn (f UserForm) groups() string {
	groups := f.config.configured_group_names()
	if groups.len == 0 {
		return ''
	}

	mut out := []string{}
	for group in groups {
		checked := if f.user.is_in_group(group) { ' checked' } else { '' }
		// Unique name per group: veb's ctx.form is single-valued, so repeated
		// name="Groups" checkboxes would collapse to one. The route collects
		// every `grp:<name>` field and the engine writes them back as Groups[].
		out << '
			<label class="checkbox-inline">
				<input type="checkbox" name="grp:${engine.html_attr_escape(group)}" value="on"${checked}${f.disabled_attr()}>
				${engine.html_escape(group)}
			</label>
		'
	}

	return '
		<h3>Groups</h3>
		<div class="checkbox-list">
			${out.join('\n')}
		</div>
	'
}

fn (f UserForm) password() string {
	required := if !f.is_admin() && f.user.get_string('Password').len == 0 { ' required' } else { '' }
	dis := f.disabled_attr()
	return '
		<h3>Password</h3>
		<input type="password" name="ig_prevent_autofill" style="display:none">
		<div class="form-row">
			<label class="form-field">
				<span>Password</span>
				<input name="pass" type="password" autocomplete="new-password"${required}${dis}>
			</label>
			<label class="form-field">
				<span>Password again</span>
				<input name="pass1" type="password"${required}${dis}>
			</label>
		</div>
	'
}

fn (f UserForm) captcha() string {
	if !f.new_user || f.is_admin() {
		return ''
	}
	lcwb := 'LCWB'
	letter := lcwb[time.now().unix() % 4].ascii_str()
	q := 'Anti-spam: enter what the letter ${letter} stands for in LCWB'
	return f.row(f.text_inner(q, 'ig_captcha', '', 20, true))
}

fn (f UserForm) last_update() string {
	if f.new_user {
		return ''
	}
	return '<p>Last Update: ${engine.html_escape(f.user.get_string('LastUpdate'))}</p>'
}

fn (f UserForm) submit_buttons() string {
	label := if f.new_user { 'Add User' } else { 'Update User' }
	return '<p><input type="submit" value="${label}" name="submit"${f.disabled_attr()}></p>'
}

fn (f UserForm) secondary_buttons() string {
	if f.new_user {
		return ''
	}
	mut out := []string{}
	out << '<form method="post" action="/user/${engine.html_attr_escape(f.user.id())}/delete"><input type="submit" value="Delete"${f.disabled_attr()}></form>'
	out << '<form method="post" action="/logout"><input type="submit" value="Logout"${f.disabled_attr()}></form>'
	return '<div class="action-row">${out.join('\n')}</div>'
}

fn (f UserForm) row(content string) string {
	return '<div class="form-row">${content}</div>'
}

fn (f UserForm) text_inner(label string, name string, value string, size int, required bool) string {
	req := if required { ' required' } else { '' }
	return '
		<label class="form-field">
			<span>${engine.html_escape(label)}</span>
			<input size="${size}" name="${engine.html_attr_escape(name)}" value="${engine.html_attr_escape(value)}" type="text"${req}${f.disabled_attr()}>
		</label>
	'
}

fn (f UserForm) checkbox_inline(label string, name string, checked bool) string {
	chk := if checked { ' checked' } else { '' }
	return '
		<label class="checkbox-inline">
			<input type="checkbox" name="${engine.html_attr_escape(name)}"${chk}${f.disabled_attr()}>
			${engine.html_escape(label)}
		</label>
	'
}

fn (f UserForm) radio_bool_inline(label string, name string, value bool) string {
	yes := if value { ' checked' } else { '' }
	no := if !value { ' checked' } else { '' }
	dis := f.disabled_attr()
	return '
		<span class="radio-group">
			<span class="radio-label">${engine.html_escape(label)}:</span>
			<label><input type="radio" name="${engine.html_attr_escape(name)}" value="true"${yes}${dis}>Yes</label>
			<label><input type="radio" name="${engine.html_attr_escape(name)}" value="false"${no}${dis}>No</label>
		</span>
	'
}

fn (f UserForm) disabled_attr() string {
	return if f.read_only { ' disabled' } else { '' }
}

fn (f UserForm) is_admin() bool {
	// Admin status of the acting user (set by the route from the auth seam),
	// NOT the record being edited. An admin editing a member must see the
	// member's admin-only controls (Bad/Old Emails, Deceased, permissions).
	return f.acting_admin
}
