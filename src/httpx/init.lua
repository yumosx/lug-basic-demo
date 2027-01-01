-- httpx — a friendlier HTTP client for lug, layered on the built-in http
-- library. Pure Lua: one module, no native code, no new globals. Streaming
-- stays with the built-in http.open / http.sse; httpx covers the buffered
-- request/response cases and makes them read like a sentence:
--
--   local httpx = require("httpx")
--   local res = httpx.get("https://api.example.com/users", { params = { page = 2 } })
--   if res.ok then print(res:json()[1].name) end
--
-- Responses are values, not errors: a 404 is a response you inspect, and
-- only a transport failure raises. res:raise_for_status() turns a bad
-- status into an error when a script wants that check. httpx.new builds a
-- client that remembers base_url, default headers, auth and a timeout:
--
--   local api = httpx.new{ base_url = "https://api.example.com/v1", bearer = token }
--   local res = api:get("/users", { params = { page = 2 } })

local M = {}

-- ─── types ────────────────────────────────────────────────────────────────

-- One options table everywhere: the body is chosen by which field is given.
-- Fields are typed any: they come from call sites in other files, which lug
-- checks on its own terms.
export type Opts = {
	params: any?, -- query parameters: scalars become strings, arrays repeat the key
	headers: any?, -- extra headers; names are case-insensitive
	json: any?, -- encode as the body (content-type: application/json)
	form: any?, -- encode as a urlencoded body (content-type: application/x-www-form-urlencoded)
	body: any?, -- send a raw string body
	timeout: any?, -- seconds for the whole request (built-in default: 60)
	method: any?, -- only for httpx.request
}

-- What the verbs return. headers is the built-in headers table: names are
-- stored lowercased and looked up case-insensitively.
export type Response = {
	status: number,
	status_text: string,
	ok: boolean, -- true when the status is 2xx
	url: string, -- the requested URL, with params applied
	headers: any,
	text: string, -- the body as a string
}

-- ─── small helpers ────────────────────────────────────────────────────────

-- set_header validates one header and stores it under its lowercased name,
-- so overrides match regardless of the case a caller wrote.
local function set_header(headers: any, k: any, v: any)
	if type(v) == "table" then
		error("httpx: header '" .. tostring(k) .. "' must be a string")
	end
	headers[tostring(k):lower()] = tostring(v)
end

-- merged_headers folds a request's headers over a client's defaults.
local function merged_headers(defaults: any, extra: any): any
	local headers = {}
	if defaults ~= nil and defaults.headers ~= nil then
		for k, v in pairs(defaults.headers) do
			set_header(headers, k, v)
		end
	end
	if extra ~= nil then
		for k, v in pairs(extra) do
			set_header(headers, k, v)
		end
	end
	return headers
end

-- normalize_params flattens values to what url.query encodes: scalars
-- become strings, arrays repeat the key once per item.
local function normalize_params(params: any): any
	local out = {}
	for k, v in pairs(params) do
		if type(v) == "table" then
			local items = {}
			for _, item in ipairs(v) do
				items[#items + 1] = tostring(item)
			end
			out[tostring(k)] = items
		else
			out[tostring(k)] = tostring(v)
		end
	end
	return out
end

-- join_url joins a client's base_url with a request path. An absolute URL
-- (with a scheme) passes through untouched, so a one-off request can
-- escape a client's defaults.
local function join_url(base: any, path: any): string
	local b = tostring(base or "")
	local p = tostring(path or "")
	if b == "" then
		return p
	end
	if p == "" then
		return b
	end
	if string.find(p, "://", 1, true) ~= nil then
		return p
	end
	local sep = ""
	if string.sub(b, -1) ~= "/" and string.sub(p, 1, 1) ~= "/" then
		sep = "/"
	end
	if string.sub(b, -1) == "/" and string.sub(p, 1, 1) == "/" then
		p = string.sub(p, 2)
	end
	return b .. sep .. p
end

-- with_query appends encoded params to a URL, merging with a query the URL
-- already carries (the URL's own query comes first).
local function with_query(target: string, params: any): string
	if params == nil then
		return target
	end
	local q = url.query(normalize_params(params))
	if q == "" then
		return target
	end
	if string.find(target, "?", 1, true) ~= nil then
		if string.sub(target, -1) == "?" then
			return string.sub(target, 1, -2) .. q
		end
		return target .. "&" .. q
	end
	return target .. "?" .. q
end

-- body_fields reads the body options into the fields the built-in request
-- table takes. Exactly one of json / form / body may be given.
local function body_fields(o: any): any
	local fields = {}
	local count = 0
	if o.json ~= nil then
		count = count + 1
	end
	if o.form ~= nil then
		count = count + 1
	end
	if o.body ~= nil then
		count = count + 1
	end
	if count > 1 then
		error("httpx: give one of body, form or json, not several")
	end
	if o.json ~= nil then
		fields.json = o.json
	elseif o.form ~= nil then
		fields.body = url.query(normalize_params(o.form))
		fields.content_type = "application/x-www-form-urlencoded"
	elseif o.body ~= nil then
		fields.body = tostring(o.body)
	end
	return fields
end

-- ─── responses ────────────────────────────────────────────────────────────

-- new_response wraps the built-in response table {status, status_text,
-- headers, body} into the httpx shape: ok, the requested URL, res:json()
-- (decoded once, then reused) and res:raise_for_status().
local function new_response(raw: any, target: string): any
	local status: number = raw.status
	local good = status >= 200 and status <= 299
	local decoded: any = nil
	local decoded_ok = false
	local r = {
		status = status,
		status_text = tostring(raw.status_text),
		ok = good,
		url = target,
		headers = raw.headers,
		text = tostring(raw.body),
	}

	-- res:json() decodes the body as JSON and caches the value, so two
	-- calls return the same table. A body that does not parse raises with
	-- the URL — usually what a misrouted HTML error page needs to be traced.
	function r:json(): any
		if not decoded_ok then
			local ok, value = pcall(json.decode, self.text)
			if not ok then
				error("httpx: response from " .. self.url .. " is not valid JSON: " .. tostring(value))
			end
			decoded = value
			decoded_ok = true
		end
		return decoded
	end

	-- res:raise_for_status() raises on a non-2xx status, naming the status,
	-- the URL and a snippet of the body: a misconfigured endpoint often
	-- answers 200 with a JSON error, or 4xx with a reason. Returns the
	-- response, so it can sit in a call chain.
	function r:raise_for_status(): any
		if not good then
			local snippet = self.text:gsub("^%s+", ""):gsub("%s+$", "")
			if snippet ~= "" then
				if #snippet > 512 then
					snippet = string.sub(snippet, 1, 512) .. "…"
				end
				snippet = ": " .. snippet
			end
			error(string.format("httpx: HTTP %d %s from %s%s", status, self.status_text, self.url, snippet))
		end
		return self
	end

	return r
end

-- ─── requests ─────────────────────────────────────────────────────────────

-- send performs one buffered request. defaults carries a client's headers
-- and timeout; nil for the module-level verbs.
local function send(method: string, target: string, opts: any, defaults: any): any
	local o = opts or {}
	local d = defaults or {}

	local body = body_fields(o)
	local headers = merged_headers(d, o.headers)
	if body.content_type ~= nil and headers["content-type"] == nil then
		headers["content-type"] = body.content_type
	end

	local req = {
		url = with_query(target, o.params),
		method = method,
		headers = headers,
	}
	if body.json ~= nil then
		req.json = body.json
	end
	if body.body ~= nil then
		req.body = body.body
	end
	local timeout = o.timeout
	if timeout == nil then
		timeout = d.timeout
	end
	if timeout ~= nil then
		req.timeout = timeout
	end

	local raw = http.request(req)
	return new_response(raw, req.url)
end

-- stream_sse streams Server-Sent Events through the built-in http.sse,
-- after resolving params, headers and timeout the same way send does.
-- on_event runs once per event ({event, data, id?}); returning false
-- stops the stream. A non-2xx status or a content type other than
-- text/event-stream raises, as the built-in does. Returns the response
-- metadata {status, status_text, headers}.
local function stream_sse(target: string, opts: any, on_event: any, defaults: any): any
	local o = opts or {}
	local d = defaults or {}
	local req = {
		url = with_query(target, o.params),
		headers = merged_headers(d, o.headers),
	}
	local timeout = o.timeout
	if timeout == nil then
		timeout = d.timeout
	end
	if timeout ~= nil then
		req.timeout = timeout
	end
	return http.sse(req, on_event)
end

-- ─── verbs ────────────────────────────────────────────────────────────────
-- One-shot requests with a full URL: httpx.get("https://…", { … }).

function M.get(target: string, opts: Opts?): any
	return send("GET", target, opts, nil)
end

function M.post(target: string, opts: Opts?): any
	return send("POST", target, opts, nil)
end

function M.put(target: string, opts: Opts?): any
	return send("PUT", target, opts, nil)
end

function M.patch(target: string, opts: Opts?): any
	return send("PATCH", target, opts, nil)
end

function M.delete(target: string, opts: Opts?): any
	return send("DELETE", target, opts, nil)
end

function M.head(target: string, opts: Opts?): any
	return send("HEAD", target, opts, nil)
end

-- httpx.request covers methods the named verbs do not: pass the method as
-- a string, any case.
function M.request(method: string, target: string, opts: Opts?): any
	if type(method) ~= "string" or method == "" then
		error("httpx.request: method must be a non-empty string")
	end
	return send(method:upper(), target, opts, nil)
end

-- httpx.sse streams a full URL. Same contract as the built-in http.sse,
-- with params, headers and timeout resolved first.
function M.sse(target: string, opts: Opts?, on_event: any): any
	return stream_sse(target, opts, on_event, nil)
end

-- ─── clients ──────────────────────────────────────────────────────────────

-- What httpx.new takes. Auth: bearer adds "Authorization: Bearer <token>";
-- basic takes { user = …, password = … } and sends the standard Basic
-- header. Per-call headers override the defaults.
export type ClientOpts = {
	base_url: any?, -- prefixed onto relative paths
	headers: any?, -- sent with every request
	bearer: any?, -- token for the Authorization: Bearer header
	basic: any?, -- { user = string, password = string }
	timeout: any?, -- default seconds for the whole request
}

-- What httpx.new returns: the verbs again, with paths resolved against
-- base_url. An absolute path URL ignores base_url.
export type Client = {
	get: any,
	post: any,
	put: any,
	patch: any,
	delete: any,
	head: any,
	request: any,
	sse: any,
}

-- httpx.new(opts) builds a client that remembers base_url, default
-- headers, auth and a timeout, so call sites stay one line:
--
--   local api = httpx.new{ base_url = "https://api.example.com/v1",
--                          bearer = os.getenv("TOKEN") }
--   local res = api:get("/users", { params = { page = 2 } })
function M.new(opts: ClientOpts?): any
	local o: any = opts or {}

	local headers: any = {}
	if o.headers ~= nil then
		for k, v in pairs(o.headers) do
			set_header(headers, k, v)
		end
	end
	if o.bearer ~= nil and o.basic ~= nil then
		error("httpx: give bearer or basic, not both")
	end
	if o.bearer ~= nil then
		headers.authorization = "Bearer " .. tostring(o.bearer)
	end
	if o.basic ~= nil then
		headers.authorization = "Basic " .. base64.encode(tostring(o.basic.user) .. ":" .. tostring(o.basic.password))
	end

	local c = { headers = headers, timeout = o.timeout }
	local function req(method: string, path: any, o2: any): any
		return send(method, join_url(o.base_url, path), o2, c)
	end

	function c:get(path: string?, opts2: Opts?): any
		return req("GET", path, opts2)
	end
	function c:post(path: string?, opts2: Opts?): any
		return req("POST", path, opts2)
	end
	function c:put(path: string?, opts2: Opts?): any
		return req("PUT", path, opts2)
	end
	function c:patch(path: string?, opts2: Opts?): any
		return req("PATCH", path, opts2)
	end
	function c:delete(path: string?, opts2: Opts?): any
		return req("DELETE", path, opts2)
	end
	function c:head(path: string?, opts2: Opts?): any
		return req("HEAD", path, opts2)
	end
	function c:request(method: string, path: string?, opts2: Opts?): any
		if type(method) ~= "string" or method == "" then
			error("httpx.request: method must be a non-empty string")
		end
		return req(method:upper(), path, opts2)
	end
	function c:sse(path: string?, opts2: Opts?, on_event: any): any
		return stream_sse(join_url(o.base_url, path), opts2, on_event, c)
	end

	return c
end

return M
