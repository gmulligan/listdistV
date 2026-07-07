module simple

import veb
import engine

pub fn (app &App) index(mut ctx Context) veb.Result {
	body := '
		<section class="hero">
			<h1>${engine.html_escape(app.ld.config.prog_name)}</h1>
			<p>${app.ld.users.count()} users loaded.</p>
			<p><a class="button" href="/users">Users</a></p>
		</section>
	'
	return ctx.html(engine.page(app.ld.config.prog_name, body))
}

@['/users']
pub fn (app &App) users_page(mut ctx Context) veb.Result {
	users := app.ld.users.sorted_users('LastName', false)
	mut rows := []string{}

	for user in users {
		rows << '
			<tr>
				<td><a href="/user/${engine.html_attr_escape(user.id())}">${engine.html_escape(user.full_name())}</a></td>
				<td>${engine.html_escape(user.email_primary())}</td>
			</tr>
		'
	}

	body := '
		<header class="page-header">
			<h1>Users</h1>
			<p><a href="/">Home</a></p>
		</header>
		<div class="table-wrap">
			<table>
				<thead>
					<tr><th>Name</th><th>Email</th></tr>
				</thead>
				<tbody>${rows.join('\n')}</tbody>
			</table>
		</div>
	'

	return ctx.html(engine.page('Users', body))
}

@['/user/:id']
pub fn (app &App) user_page(mut ctx Context, id string) veb.Result {
	user := app.ld.users.find_by_id(id) or {
		return ctx.not_found()
	}

	body := '
		<header class="page-header">
			<h1>${engine.html_escape(user.full_name())}</h1>
			<p><a href="/users">Back to users</a></p>
		</header>
		<section class="card">
			<table class="detail-table">
				<tbody>
					<tr><th>Email</th><td>${engine.html_escape(user.email_primary())}</td></tr>
					<tr><th>File</th><td>${engine.html_escape(user.file)}</td></tr>
				</tbody>
			</table>
		</section>
	'

	return ctx.html(engine.page(user.full_name(), body))
}


@['/config']
pub fn (app &App) config_page(mut ctx Context) veb.Result {
	body := engine.config_report(app.ld.config)
	return ctx.html(engine.page('Configuration', body))
}
