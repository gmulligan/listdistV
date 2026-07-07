module usafa

import engine

fn dashboard(app &App) string {
	mut archive_line := ''
	if app.ld.config.archive > 0 {
		archive_line = '<p><a class="button" href="/archives">Mail Archives</a></p>'
	}
	mut websend_line := ''
	if app.ld.config.websend || app.ld.config.track {
		websend_line = '<p><a class="button" href="/websend">Web Send</a></p>'
	}

	return '
		<section class="hero">
			<h1>${engine.html_escape(app.ld.config.prog_name)}</h1>
			<p class="muted">Read-only V milestone following the Listdist engine + USAFA app structure.</p>
			<p>${app.ld.users.count()} users loaded.</p>
			<p>${app.ld.config.configured_group_names().len} configured groups.</p>
			${archive_line}
			${websend_line}
			<p><a class="button" href="/users">List Classmates</a></p>
		</section>
	'
}

fn user_list(app &App, justgroup string, sortfield string, sortdown bool, is_admin bool) string {
	mut users := app.ld.users.sorted_users(sortfield, sortdown)

	if justgroup.len > 0 {
		mut filtered := []engine.User{}
		for user in users {
			if user.is_in_group(justgroup) {
				filtered << user
			}
		}
		users = filtered.clone()
	}

	mut rows := []string{}
	for user in users {
		rows << user_row(app, user, is_admin)
	}

	mut group_heading := ''
	if justgroup.len > 0 {
		list_address := '${app.ld.config.list_prefix}-${justgroup}@${app.ld.config.domain_name}'
		group_heading = '<h2>Group: ${engine.html_escape(justgroup)} (<a href="mailto:${engine.html_attr_escape(list_address)}">${engine.html_escape(list_address)}</a>)</h2>'
	}

	mut archive_button := ''
	if app.ld.config.archive > 0 {
		label := if app.ld.config.archive == 2 { 'Show Archive' } else { 'List Archives' }
		archive_button = '
			<form method="get" action="/archive">
				<input type="submit" value="${label}">
			</form>
		'
	}

	// GENLIST: admin-only bulk select/export/delete toolbar. Sits inside the same
	// form as the table so a submit (Export or Delete, chosen via formaction)
	// carries every checked "sel:<id>" box. Hidden until at least one row is
	// checked; select-all and shift-click range-select are handled by the
	// trailing <script>.
	mut select_th := ''
	mut bulk_toolbar := ''
	mut bulk_form_open := ''
	mut bulk_form_close := ''
	if is_admin {
		select_th = '<th class="select-col"><input type="checkbox" id="select-all" title="Select all"></th>'
		bulk_toolbar = '
			<div id="bulk-actions" class="action-row" style="display:none">
				<span id="bulk-count" class="muted"></span>
				<button type="submit" formaction="/users/export" formmethod="post">Export Selected</button>
				<button type="submit" formaction="/users/bulk-delete" formmethod="post" class="danger" onclick="return confirm(\'Delete the selected member(s)? This cannot be undone.\')">Delete Selected</button>
			</div>
		'
		bulk_form_open = '<form id="bulk-form" method="post" action="/users/export">'
		bulk_form_close = '</form>'
	}

	return '
		<header class="page-header">
			<h1>${engine.html_escape(app.ld.config.prog_name)} email list</h1>
			${group_heading}
			<p class="muted">${users.len} users shown.</p>
			<div class="action-row">
				<form method="get" action="/users">
					<input type="submit" value="Refresh List">
				</form>
				<form method="post" action="/logout">
					<input type="submit" value="Logout">
				</form>
				${archive_button}
			</div>
		</header>

		${bulk_form_open}
		${bulk_toolbar}
		<div class="table-wrap">
			<table id="records">
				<thead>
					<tr>
						${select_th}
						<th>${header_sort_link('Name', 'LastName', sortfield, sortdown)}</th>
						<th>Email(s)</th>
						<th>Phone(s)</th>
						<th>${header_sort_link('State', 'Address.State', sortfield, sortdown)}</th>
						<th>${header_sort_link('SQ', 'Squadron', sortfield, sortdown)}</th>
						<th>Groups</th>
						<th>${header_sort_link('Deceased', 'Deceased', sortfield, sortdown)}</th>
					</tr>
				</thead>
				<tbody>
					${rows.join('\n')}
				</tbody>
			</table>
		</div>
		${bulk_form_close}
		${if is_admin { bulk_select_script } else { '' }}
	'
}

// bulk_select_script wires up the /users bulk-selection UI: a shift-click on a
// row checkbox selects every row between it and the last one clicked (matching
// common file-manager/email-client behavior); the header checkbox selects or
// clears every row; the toolbar shows exactly when at least one row is checked.
const bulk_select_script = '
	<script>
	(function() {
		var form = document.getElementById("bulk-form");
		if (!form) return;
		var boxes = Array.prototype.slice.call(form.querySelectorAll(".row-select"));
		var selectAll = document.getElementById("select-all");
		var toolbar = document.getElementById("bulk-actions");
		var countLabel = document.getElementById("bulk-count");
		var lastIndex = null;

		function refresh() {
			var checked = boxes.filter(function(b) { return b.checked; });
			toolbar.style.display = checked.length > 0 ? "" : "none";
			countLabel.textContent = checked.length + " selected";
			if (selectAll) {
				selectAll.checked = checked.length === boxes.length && boxes.length > 0;
				selectAll.indeterminate = checked.length > 0 && checked.length < boxes.length;
			}
		}

		boxes.forEach(function(box, i) {
			box.addEventListener("click", function(ev) {
				if (ev.shiftKey && lastIndex !== null) {
					var lo = Math.min(lastIndex, i);
					var hi = Math.max(lastIndex, i);
					for (var j = lo; j <= hi; j++) {
						boxes[j].checked = box.checked;
					}
				}
				lastIndex = i;
				refresh();
			});
		});

		if (selectAll) {
			selectAll.addEventListener("change", function() {
				boxes.forEach(function(b) { b.checked = selectAll.checked; });
				refresh();
			});
		}

		refresh();
	})();
	</script>
'

// moderation_page renders the pending moderation queue: one row per held
// message with Release/Discard buttons, so an admin can act without waiting on
// (or relying on the availability of) the admin-notice email round trip.
// Admin-only; the route itself enforces that, so this assumes it already holds.
fn moderation_page(app &App) string {
	held := app.ld.list_held_messages()

	if held.len == 0 {
		return '
			<header class="page-header">
				<h1>Moderation queue</h1>
				<p class="muted">Nothing pending. New held messages appear here as soon as they arrive.</p>
			</header>
		'
	}

	mut rows := []string{}
	for h in held {
		rows << moderation_row(h)
	}

	return '
		<header class="page-header">
			<h1>Moderation queue</h1>
			<p class="muted">${held.len} message(s) awaiting a decision, oldest first.</p>
		</header>
		<div class="table-wrap">
			<table id="moderation-queue">
				<thead>
					<tr>
						<th>Held since</th>
						<th>From</th>
						<th>Group</th>
						<th>Subject</th>
						<th>Size</th>
						<th></th>
					</tr>
				</thead>
				<tbody>
					${rows.join('\n')}
				</tbody>
			</table>
		</div>
	'
}

fn moderation_row(h engine.HeldMessage) string {
	id := engine.html_attr_escape(h.id)
	from := engine.html_escape(h.from)
	subject := engine.html_escape(if h.subject.len > 0 { h.subject } else { '(no subject)' })
	group := engine.html_escape(if h.group.len > 0 { h.group } else { 'whole list' })
	held_since := engine.html_escape(h.held_at.custom_format('YYYY-MM-DD HH:mm'))
	size_kb := '${(h.size + 1023) / 1024} KB'

	return '
		<tr>
			<td>${held_since}</td>
			<td>${from}</td>
			<td>${group}</td>
			<td class="name-cell">${subject}</td>
			<td>${size_kb}</td>
			<td class="action-row">
				<form method="post" action="/moderation/${id}/release" style="display:inline">
					<input type="submit" value="Release">
				</form>
				<form method="post" action="/moderation/${id}/discard" style="display:inline" onsubmit="return confirm(\'Discard this held message? This cannot be undone.\')">
					<input type="submit" value="Discard" class="danger-input">
				</form>
			</td>
		</tr>
	'
}

fn header_sort_link(label string, field string, current_field string, current_down bool) string {
	is_current := sort_key(field) == sort_key(current_field)
	next_down := if is_current { !current_down } else { false }
	dir := if next_down { 'down' } else { 'up' }

	mut arrow := ''
	mut class_name := 'sort-link'
	if is_current {
		class_name = 'sort-link sorted'
		arrow_symbol := if current_down { '▼' } else { '▲' }
		arrow_label := if current_down { 'descending' } else { 'ascending' }
		arrow = ' <span class="sort-arrow" aria-label="${arrow_label}">${arrow_symbol}</span>'
	}

	return '<a class="${class_name}" href="/users/sort/${engine.html_attr_escape(field)}/${dir}">${engine.html_escape(label)}${arrow}</a>'
}

fn sort_key(field string) string {
	f := field.trim_space().to_lower()
	if f == '' || f == 'name' || f == 'lastname' {
		return 'lastname'
	}
	return f
}

// camera_icon is a small inline SVG shown in the list for each picture a user has.
const camera_icon = '<svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" style="vertical-align:middle" aria-hidden="true"><path d="M9 3l-1.8 2H4a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-3.2L15 3H9zm3 5a5 5 0 1 1 0 10 5 5 0 0 1 0-10zm0 2a3 3 0 1 0 0 6 3 3 0 0 0 0-6z"/></svg>'

// pictures_view renders the full-size pictures for a user (ports the C
// print_user_pictures): each configured picture with its heading (leading '!'
// stripped), pic1 always, pic2 only when two pictures are configured.
fn pictures_view(app &App, user engine.User) string {
	cfg := app.ld.config
	id := engine.html_attr_escape(user.id())
	name := engine.html_escape(user.full_name())
	mut sections := []string{}

	heading1 := if cfg.pic_name1.starts_with('!') { cfg.pic_name1[1..] } else { cfg.pic_name1 }
	if user.has_pic(cfg.user_dir, 1) {
		sections << '<h3>${engine.html_escape(heading1)}</h3><img src="/user/${id}/pic/1" style="max-height:300px">'
	}
	if cfg.pictures > 1 {
		heading2 := if cfg.pic_name2.starts_with('!') { cfg.pic_name2[1..] } else { cfg.pic_name2 }
		if user.has_pic(cfg.user_dir, 2) {
			sections << '<h3>${engine.html_escape(heading2)}</h3><img src="/user/${id}/pic/2" style="max-height:300px">'
		}
	}

	if sections.len == 0 {
		sections << '<p class="muted">No pictures.</p>'
	}
	return '<h2>Pictures of ${name}</h2><hr>${sections.join('<br>')}'
}

fn user_row(app &App, user engine.User, is_admin bool) string {
	name := engine.html_escape(user.full_name())
	id := engine.html_attr_escape(user.id())
	emails := render_emails(user)
	phones := render_phones(user)
	state := engine.html_escape(user.get_string('Address.State'))
	squadron := engine.html_escape(user.get_string('Squadron'))
	groups := render_groups(app, user)
	deceased := if user.get_bool('Deceased') { 'Deceased' } else { '' }

	mut select_td := ''
	if is_admin {
		select_td = '<td class="select-col"><input type="checkbox" class="row-select" name="sel:${id}" value="on"></td>'
	}

	mut name_cell := '<a href="/user/${id}/form">${name}</a>'

	if app.ld.config.has_field('Nee') {
		nee := user.get_string('Nee')
		if nee.len > 0 {
			name_cell += ' [${engine.html_escape(nee)}]'
		}
	}

	nickname := user.get_string('NickName')
	if nickname.len > 0 {
		name_cell += ' <i>${engine.html_escape(nickname)}</i>'
	}
	spouse := user.get_string('SpouseName')
	if spouse.len > 0 {
		name_cell += '<br>${engine.html_escape(spouse)}'
	}

	// Camera icon per picture the user actually has (ports the C list-view logic:
	// check_pic(1)/check_pic(2), link to the pictures view).
	if app.ld.config.pictures > 0 {
		id_attr := engine.html_attr_escape(user.id())
		p1 := user.has_pic(app.ld.config.user_dir, 1)
		p2 := app.ld.config.pictures > 1 && user.has_pic(app.ld.config.user_dir, 2)
		if p1 || p2 {
			mut icons := ''
			if p1 {
				icons += camera_icon
			}
			if p2 {
				icons += camera_icon
			}
			name_cell += ' <a href="/user/${id_attr}/pictures" title="Pictures" target="_blank">${icons}</a>'
		}
	}

	return '
		<tr>
			${select_td}
			<td class="name-cell">${name_cell}</td>
			<td>${emails}</td>
			<td>${phones}</td>
			<td>${state}</td>
			<td>${squadron}</td>
			<td class="groups-cell">${groups}</td>
			<td>${deceased}</td>
		</tr>
	'
}

fn render_emails(user engine.User) string {
	mut lines := []string{}

	primary := user.email_primary()
	if primary.len > 0 {
		mut label := engine.html_escape(primary)
		if !user.is_on('Email.Primary') {
			label = '<i>${label}</i>'
		}
		lines << '<a href="mailto:${engine.html_attr_escape(primary)}">${label}</a>'
	}

	spouse := user.spouse_email()
	if spouse.len > 0 {
		lines << '<a href="mailto:${engine.html_attr_escape(spouse)}">${engine.html_escape(spouse)}</a> <span class="muted">(spouse)</span>'
	}

	for email in user.emails_on() {
		if email != primary && email != spouse {
			lines << '<a href="mailto:${engine.html_attr_escape(email)}">${engine.html_escape(email)}</a>'
		}
	}

	for email in user.emails_off() {
		lines << '<a href="mailto:${engine.html_attr_escape(email)}"><i>${engine.html_escape(email)}</i></a>'
	}

	return lines.join('<br>')
}

fn render_phones(user engine.User) string {
	mut lines := []string{}

	home := user.phone('Home')
	if home.len > 0 {
		lines << '${engine.html_escape(home)} (H)'
	}

	business := user.phone('Business')
	if business.len > 0 {
		lines << '${engine.html_escape(business)} (B)'
	}

	mobile := user.phone('Mobile')
	if mobile.len > 0 {
		lines << '${engine.html_escape(mobile)} (C)'
	}

	return lines.join('<br>')
}

fn render_groups(app &App, user engine.User) string {
	mut links := []string{}

	if app.ld.config.has_configured_groups() {
		for group in app.ld.config.configured_group_names() {
			if user.is_in_group(group) {
				links << '<a href="/users/group/${engine.html_attr_escape(group)}">${engine.html_escape(group)}</a>'
			}
		}
		return links.join(', ')
	}

	for group in user.groups() {
		links << '<a href="/users/group/${engine.html_attr_escape(group)}">${engine.html_escape(group)}</a>'
	}
	return links.join(', ')
}
