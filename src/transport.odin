package main

import "core:c/libc"
import "core:strings"
import "vendor:curl"

// Performs one streaming POST with libcurl.
// Response bytes are delivered to cb as they arrive, with user_data as the
// callback's last argument. Returns the curl result code and the HTTP status.
post :: proc(
	url: string,
	body: []byte,
	cb: proc "c" (data: rawptr, size: libc.size_t, nitems: libc.size_t, user_data: rawptr) -> libc.size_t,
	user_data: rawptr,
) -> (
	code: curl.code,
	status: libc.long,
) {
	h := curl.easy_init()
	if h == nil do return .E_FAILED_INIT, 0
	defer curl.easy_cleanup(h)

	curl.easy_setopt(h, .URL, cast(rawptr)(strings.clone_to_cstring(url)))
	curl.easy_setopt(h, .POST, cast(libc.long)1)
	if len(body) > 0 {
		curl.easy_setopt(h, .POSTFIELDS, cast(rawptr)(&body[0]))
		curl.easy_setopt(h, .POSTFIELDSIZE, cast(libc.long)len(body))
	}

	headers := curl.slist_append(nil, strings.clone_to_cstring("Content-Type: application/json"))
	defer curl.slist_free_all(headers)
	curl.easy_setopt(h, .HTTPHEADER, headers)

	curl.easy_setopt(h, .NOPROGRESS, cast(libc.long)1)
	curl.easy_setopt(h, .WRITEFUNCTION, cb)
	curl.easy_setopt(h, .WRITEDATA, user_data)

	rc := curl.easy_perform(h)
	if rc != .E_OK do return rc, 0
	st: libc.long = 0
	curl.easy_getinfo(h, .RESPONSE_CODE, &st)
	return rc, st
}