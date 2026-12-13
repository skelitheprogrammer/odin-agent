package main

import c "core:c/libc"
import "core:strings"
import curl "vendor:curl"

// Performs one streaming POST with libcurl.
// Response bytes are delivered to cb as they arrive. Returns the curl result
// code and the final HTTP status. cb matches libcurl's fwrite-style callback.
post :: proc(
	url: string,
	body: []byte,
	cb: proc "c" (data: rawptr, size: c.size_t, nmemb: c.size_t) -> c.size_t,
) -> (
	code: curl.code,
	status: c.long,
) {
	h := curl.easy_init()
	if h == nil {
		return .E_FAILED_INIT, 0
	}
	defer curl.easy_cleanup(h)

	curl.easy_setopt(h, .URL, cast(rawptr)(strings.clone_to_cstring(url)))
	curl.easy_setopt(h, .POST, cast(c.long)1)
	if len(body) > 0 {
		curl.easy_setopt(h, .POSTFIELDS, cast(rawptr)(&body[0]))
		curl.easy_setopt(h, .POSTFIELDSIZE, cast(c.long)len(body))
	}

	headers := curl.slist_append(nil, strings.clone_to_cstring("Content-Type: application/json"))
	defer curl.slist_free_all(headers)
	curl.easy_setopt(h, .HTTPHEADER, headers)

	curl.easy_setopt(h, .NOPROGRESS, cast(c.long)1)
	curl.easy_setopt(h, .WRITEFUNCTION, cb)

	rc := curl.easy_perform(h)
	if rc != .E_OK {
		return rc, 0
	}
	st: c.long = 0
	curl.easy_getinfo(h, .RESPONSE_CODE, &st)
	return rc, st
}

