module engine

// PageOpts carries optional chrome for a page: a config-driven background
// (color/image, ported from BACKGROUNDCOLOR/BACKGROUNDIMAGE), a favicon URL, and a
// banner block inserted at the top of <body> (e.g. the admin indicator/menu).
pub struct PageOpts {
pub:
	background_color string
	background_image string
	favicon          string
	banner           string
}

pub fn page(title string, body string) string {
	return page_opts(title, body, PageOpts{})
}

pub fn page_opts(title string, body string, opts PageOpts) string {
	favicon_tag := if opts.favicon.len > 0 {
		'\n\t<link rel="shortcut icon" href="${opts.favicon}">'
	} else {
		''
	}
	mut bg := ''
	if opts.background_color.len > 0 || opts.background_image.len > 0 {
		mut rules := ''
		if opts.background_color.len > 0 {
			rules += ' background-color: ${opts.background_color};'
		}
		if opts.background_image.len > 0 {
			rules += " background-image: url('${opts.background_image}');"
		}
		bg = '\n\t\tbody {${rules} }'
	}
	return '<!doctype html>
<html>
<head>
	<meta charset="utf-8">
	<title>${html_escape(title)}</title>${favicon_tag}
	<style>
		:root {
			--bg: #f7f7f8;
			--panel: #ffffff;
			--text: #222222;
			--muted: #666666;
			--border: #d8d8dd;
			--header: #ececf0;
			--link: #0645ad;
			--button: #243b64;
		}

		body {
			font-family: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
			margin: 0;
			padding: 2rem;
			line-height: 1.35;
			color: var(--text);
			background: var(--bg);
		}

		a {
			color: var(--link);
		}

		h1, h2 {
			margin-top: 0;
		}

		.hero, .page-header, .card {
			background: var(--panel);
			border: 1px solid var(--border);
			border-radius: 0.5rem;
			padding: 1.25rem;
			margin-bottom: 1rem;
		}

		.muted {
			color: var(--muted);
		}

		.button {
			display: inline-block;
			background: var(--button);
			color: white;
			text-decoration: none;
			padding: 0.5rem 0.8rem;
			border-radius: 0.35rem;
			margin-right: 0.4rem;
		}

		.table-wrap {
			overflow-x: auto;
			background: var(--panel);
			border: 1px solid var(--border);
			border-radius: 0.5rem;
		}

		table {
			border-collapse: collapse;
			width: 100%;
		}

		th, td {
			border-bottom: 1px solid var(--border);
			padding: 0.45rem 0.6rem;
			text-align: left;
			vertical-align: top;
		}

		th {
			background: var(--header);
			font-weight: 600;
			white-space: nowrap;
		}

		tr:nth-child(even) td {
			background: #fbfbfc;
		}

		.name-cell {
			font-weight: 600;
			white-space: nowrap;
		}

		.groups-cell {
			font-size: 0.9rem;
			color: #333;
		}

		.detail-table th {
			width: 14rem;
		}

		.detail-table tr:last-child td,
		.detail-table tr:last-child th {
			border-bottom: none;
		}

		.action-row form {
			display: inline-block;
			margin-right: 0.5rem;
		}

		.select-col {
			width: 1.6rem;
			text-align: center;
			white-space: nowrap;
		}

		#bulk-actions {
			align-items: center;
			gap: 0.6rem;
			background: var(--header);
			border: 1px solid var(--border);
			border-radius: 0.35rem;
			padding: 0.5rem 0.7rem;
			margin-bottom: 0.6rem;
		}

		#bulk-actions button {
			background: var(--button);
			color: white;
			border: none;
			padding: 0.45rem 0.7rem;
			border-radius: 0.35rem;
			cursor: pointer;
			margin-right: 0.4rem;
		}

		#bulk-actions button.danger {
			background: #b3261e;
		}

		input.danger-input {
			background: #b3261e;
			color: white;
			border: none;
			padding: 0.45rem 0.7rem;
			border-radius: 0.35rem;
			cursor: pointer;
		}

		.sort-link {
			text-decoration: none;
		}

		.sort-link.sorted {
			font-weight: 700;
		}

		.sort-arrow {
			display: inline-block;
			margin-left: 0.25rem;
			color: #444;
			font-size: 0.9em;
		}

		.form-row {
			display: flex;
			flex-wrap: wrap;
			gap: 0.75rem 1rem;
			align-items: flex-end;
			margin-bottom: 0.75rem;
		}

		.form-field {
			display: inline-flex;
			flex-direction: column;
			gap: 0.25rem;
			font-weight: 600;
		}

		.form-field input,
		.form-field select,
		.form-field textarea {
			font: inherit;
			padding: 0.35rem 0.45rem;
			border: 1px solid var(--border);
			border-radius: 0.25rem;
			background: #fdfdfd;
		}

		.checkbox-list {
			display: flex;
			flex-wrap: wrap;
			gap: 0.5rem 1rem;
			margin-bottom: 1rem;
		}

		.checkbox-inline,
		.radio-group {
			display: inline-flex;
			align-items: center;
			gap: 0.3rem;
		}

		.radio-label {
			font-weight: 600;
		}

		.picture-row {
			display: flex;
			gap: 1rem;
			flex-wrap: wrap;
			margin-bottom: 1rem;
		}

		.picture-box {
			border: 1px solid var(--border);
			border-radius: 0.35rem;
			padding: 0.75rem;
			background: #fafafa;
		}

		.picture-label {
			font-weight: 700;
			margin-bottom: 0.5rem;
		}

		.picture-placeholder {
			width: 120px;
			height: 120px;
			display: flex;
			align-items: center;
			justify-content: center;
			border: 1px dashed var(--border);
			color: var(--muted);
			background: white;
			margin-bottom: 0.5rem;
		}

		button:disabled,
		input:disabled,
		select:disabled,
		textarea:disabled {
			opacity: 0.75;
		}${bg}
	</style>
</head>
<body>
${opts.banner}${body}
</body>
</html>'
}

pub fn html_escape(s string) string {
	return s
		.replace('&', '&amp;')
		.replace('<', '&lt;')
		.replace('>', '&gt;')
		.replace('"', '&quot;')
		.replace("'", '&#39;')
}

pub fn html_attr_escape(s string) string {
	return html_escape(s)
}
