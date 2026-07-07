module engine

fn test_decode_base64_utf8() {
	// =?UTF-8?B?...?= : "Schöne Grüße" (the case the C did NOT handle)
	// base64 of the UTF-8 bytes
	enc := '=?UTF-8?B?U2Now7ZuZSBHcsO8w59l?='
	assert decode_rfc2047(enc) == 'Schöne Grüße'
}

fn test_decode_q_utf8() {
	// =?UTF-8?Q?...?= with _ as space and =XX hex
	assert decode_rfc2047('=?UTF-8?Q?caf=C3=A9=20time?=') == 'café time'
	assert decode_rfc2047('=?UTF-8?Q?two_words?=') == 'two words'
}

fn test_decode_latin1() {
	// ISO-8859-1: 0xE9 = é
	assert decode_rfc2047('=?ISO-8859-1?Q?caf=E9?=') == 'café'
}

fn test_plain_text_untouched() {
	assert decode_rfc2047('Just a normal subject') == 'Just a normal subject'
	assert decode_rfc2047('') == ''
	// a malformed encoded-word is left as-is
	assert decode_rfc2047('=?broken') == '=?broken'
}

fn test_adjacent_words_whitespace_removed() {
	// two adjacent encoded words: the space between them is dropped (RFC 2047)
	got := decode_rfc2047('=?UTF-8?Q?caf=C3=A9?= =?UTF-8?Q?_bar?=')
	assert got == 'café bar' // "café" + (dropped ws) + " bar"
}

fn test_mixed_text_and_word() {
	// whitespace between plain text and a word is kept
	assert decode_rfc2047('Re: =?UTF-8?B?w6k=?= end') == 'Re: é end'
}

fn test_encode_subject_ascii_passthrough() {
	assert encode_rfc2047_subject('[USAFA] hello') == '[USAFA] hello'
}

fn test_encode_subject_nonascii_roundtrips() {
	enc := encode_rfc2047_subject('[USAFA] café')
	assert enc.starts_with('=?UTF-8?B?')
	assert enc.ends_with('?=')
	// decoding it returns the original
	assert decode_rfc2047(enc) == '[USAFA] café'
}
