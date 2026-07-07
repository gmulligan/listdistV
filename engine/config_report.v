module engine

pub fn config_report(cfg Config) string {
	mut rows := []string{}
	rows << config_row('Application', cfg.app_key)
	rows << config_row('Program name', cfg.prog_name)
	rows << config_row('Config file', cfg.config_file)
	rows << config_row('Config dir', cfg.config_dir)
	rows << config_row('User directory', cfg.user_dir)
	rows << config_row('Domain name', cfg.domain_name)
	rows << config_row('Web host:port', '${cfg.web_host}:${cfg.web_port}')
	rows << config_row('Base path', if cfg.base_path.len > 0 { cfg.base_path } else { '(none - served at root)' })
	rows << config_row('List prefix', cfg.list_prefix)
	rows << config_row('Site URL', cfg.site_url)
	rows << config_row('List admin', cfg.list_admin)
	rows << config_row('Sys From', cfg.sys_from)
	rows << config_row('Env From', cfg.env_from)
	rows << config_row('Subject', cfg.subject)
	rows << config_row('Archive', cfg.archive.str())
	rows << config_row('Pictures', cfg.pictures.str())
	rows << config_row('Picture name 1', cfg.pic_name1)
	rows << config_row('Picture name 2', cfg.pic_name2)
	rows << config_row('List users', cfg.list_users.str())
	rows << config_row('List locked', cfg.list_locked.str())
	rows << config_row('Moderated', cfg.moderated)
	rows << config_row('No login', cfg.no_login.str())
	rows << config_row('Websend', cfg.websend.str())
	rows << config_row('Sendmail', cfg.sendmail.str())
	rows << config_row('Gen list', cfg.genlist.str())
	rows << config_row('Hide from', cfg.hide_from.str())
	rows << config_row('Hash passwords', cfg.hash_pass.str())
	rows << config_row('Drop DKIM', cfg.drop_dkim.str())
	rows << config_row('Track', cfg.track.str())
	rows << config_row('Rewrite MsgID', cfg.rewrite_msgid.str())
	rows << config_row('Rewrite domains', cfg.rewrite_domains.join(', '))
	rows << config_row('Single-send domains', cfg.single_send_domains.join(', '))
	rows << config_row('Log file', cfg.log_file)
	rows << config_row('Debug file', cfg.debug_file)
	rows << config_row('Lock file', cfg.lock_file)
	rows << config_row('Spool dir', cfg.spool_dir)
	rows << config_row('Background image', cfg.background_image)
	rows << config_row('Deceased color', cfg.deceased_color)
	rows << config_row('Fields', cfg.fields.join(', '))
	rows << config_row('Field groups', cfg.field_groups.join(', '))
	rows << config_row('Groups', group_report(cfg.groups))

	return '
		<header class="page-header">
			<h1>Configuration</h1>
			<p><a href="/">Home</a></p>
		</header>
		<section class="card">
			<table class="detail-table">
				<tbody>${rows.join('\n')}</tbody>
			</table>
		</section>
	'
}

fn group_report(groups []GroupConfig) string {
	mut out := []string{}
	for g in groups {
		mut flags := []string{}
		if g.admin_only { flags << 'admin' }
		if g.list_only { flags << 'list' }
		if flags.len > 0 { out << '${g.name} (${flags.join(', ')})' } else { out << g.name }
	}
	return out.join(', ')
}

fn config_row(k string, v string) string {
	return '<tr><th>${html_escape(k)}</th><td>${html_escape(v)}</td></tr>'
}
