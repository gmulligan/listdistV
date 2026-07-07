module engine

fn ib_cfg() Config {
	return Config{
		...base_config('/u')
		list_prefix: 'usafa79'
		domain_name: 'listdist.com'
		list_admin:  'admin@listdist.com'
	}
}

fn test_recipient_suffix() {
	c := ib_cfg()
	assert recipient_suffix(c, 'usafa79-bounces@listdist.com') == '-bounces@listdist.com'
	assert recipient_suffix(c, 'usafa79@listdist.com') == '@listdist.com'
	assert recipient_suffix(c, 'USAFA79-CS21@listdist.com') == '-cs21@listdist.com'
	assert recipient_suffix(c, '"L" <usafa79-noreply@listdist.com>') == '-noreply@listdist.com'
	assert recipient_suffix(c, 'someoneelse@other.com') == '' // not our prefix
}

fn test_inbound_action_operational_addresses() {
	c := ib_cfg()
	plain := 'From: a@b.com\r\nSubject: hi\r\n\r\nbody\r\n'
	assert inbound_action(c, plain, 'usafa79-groups@listdist.com') == .send_group_list
	assert inbound_action(c, plain, 'usafa79-bounces@listdist.com') == .notify_bounce
	assert inbound_action(c, plain, 'usafa79-noreply@listdist.com') == .drop_noreply
	assert inbound_action(c, plain, 'usafa79-unsubscribe@listdist.com') == .notify_unsubscribe
	assert inbound_action(c, plain, 'usafa79-unsubscribe-CS21@listdist.com') == .notify_unsubscribe
	assert inbound_action(c, plain, 'usafa79-CS21@listdist.com') == .post
	assert inbound_action(c, plain, 'usafa79@listdist.com') == .post
	assert inbound_action(c, plain, 'stranger@other.com') == .bad_to
}

fn test_bounce_of_our_notice_is_dropped() {
	c := ib_cfg()
	// a bounce that carries our loop-breaker marker must be dropped, not re-notified
	notice_bounce := 'From: MAILER-DAEMON@x\r\nX-Listdist-Notice: bounce\r\nSubject: failed\r\n\r\n...'
	assert inbound_action(c, notice_bounce, 'usafa79-bounces@listdist.com') == .drop_noreply
}

fn test_auto_generated_dropped_before_post() {
	c := ib_cfg()
	// addressed to a normal group, but auto-generated -> dropped (no post/backscatter)
	dsn := 'Return-Path: <>\r\nFrom: postmaster@x\r\nSubject: Undelivered\r\n\r\n...'
	assert inbound_action(c, dsn, 'usafa79-CS21@listdist.com') == .drop_auto

	auto := 'From: x@y\r\nAuto-Submitted: auto-replied\r\nSubject: Out of office\r\n\r\n...'
	assert inbound_action(c, auto, 'usafa79@listdist.com') == .drop_auto

	// Auto-Submitted: no is NOT auto-generated
	human := 'From: x@y\r\nAuto-Submitted: no\r\nSubject: real\r\n\r\nhi'
	assert inbound_action(c, human, 'usafa79@listdist.com') == .post
}

fn test_is_our_notice_and_auto_generated() {
	assert is_our_notice('X-Listdist-Notice: bounce\r\n\r\nx')
	assert !is_our_notice('Subject: hi\r\n\r\nX-Listdist-Notice: in-body-not-header')
	assert is_auto_generated('Return-Path: <>\r\n\r\nx')
	assert is_auto_generated('From: Mailer-Daemon@h\r\n\r\nx')
	assert !is_auto_generated('From: real@person.com\r\nSubject: hi\r\n\r\nx')
}
