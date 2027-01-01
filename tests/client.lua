-- The httpx test suite: real requests against tests/server.lua, which
-- tests/run.sh starts alongside this script. Everything is local; no
-- network is touched.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local httpx = require("httpx")

local dir: any = assert(os.getenv("TEST_DIR"), "set TEST_DIR")
local port_file = dir .. "/port"

local function file_exists(path: string): boolean
	local f = io.open(path, "r")
	if f == nil then
		return false
	end
	f:close()
	return true
end

-- The server writes the port file once it is listening.
local deadline = os.time() + 10
while not file_exists(port_file) do
	if os.time() > deadline then
		error("server did not write " .. port_file .. " within 10s")
	end
	time.sleep(0.05)
end

local pf: any = io.open(port_file, "r")
local base = "http://127.0.0.1:" .. pf:read("a"):gsub("%s+", "")
pf:close()

local checks = 0
local function check(cond: any, msg: string)
	checks = checks + 1
	if not cond then
		error("FAIL: " .. msg, 0)
	end
end

-- ── 1. one-shot GET: params, headers, the response shape ──────────────────

local res: any = httpx.get(base .. "/echo", {
	params = { page = 2, tags = { "a", "b" } },
	headers = { ["X-Token"] = "secret" },
})
check(res.status == 200 and res.ok, "echo: 200 counts as ok")
check(res.status_text ~= "", "echo: status text present")
check(res.url == base .. "/echo?page=2&tags=a&tags=b", "echo: url carries encoded params")
local echo: any = res:json()
check(echo.method == "GET", "echo: method")
check(echo.query.page == "2", "echo: number param becomes a string")
check(echo.query.tags == "b", "echo: array params repeat the key")
check(echo.headers["x-token"] == "secret", "echo: custom header delivered")
check(res.headers["Content-Type"] ~= nil, "echo: response header lookup is case-insensitive")
check(#res.text > 0, "echo: body text present")

-- ── 2. bodies: json, form, raw, and the one-body-only rule ────────────────

local res2: any = httpx.post(base .. "/echo", { json = { name = "Ada", ok = true } })
local echo2: any = res2:json()
check(echo2.method == "POST", "json: content implies nothing, method stays POST")
check(echo2.headers["content-type"] == "application/json", "json: content type set")
check(echo2.body == '{"name":"Ada","ok":true}', "json: body encoded")

local res3: any = httpx.post(base .. "/echo", { form = { a = "1", b = "x y" } })
local echo3: any = res3:json()
check(echo3.headers["content-type"] == "application/x-www-form-urlencoded", "form: content type set")
check(echo3.body == "a=1&b=x+y", "form: body urlencoded, keys sorted")

local res4: any = httpx.put(base .. "/echo", { body = "raw data" })
local echo4: any = res4:json()
check(echo4.method == "PUT", "raw: method follows the verb")
check(echo4.body == "raw data", "raw: body verbatim")
check(echo4.headers["content-type"] == nil, "raw: no content type invented")

local bad = pcall(httpx.post, base .. "/echo", { json = { a = 1 }, body = "x" })
check(bad == false, "bodies: two body fields raise")
check(pcall(httpx.post, base .. "/echo", { form = { a = 1 }, body = "x" }) == false, "bodies: form+body raise too")

-- ── 3. statuses, raise_for_status, json errors, json caching ──────────────

local miss: any = httpx.get(base .. "/status?code=404")
check(miss.status == 404 and not miss.ok, "status: 404 is a response, not an error")
check(miss.status_text == "Not Found", "status: status text")

local okraise, errraise = pcall(function(): any
	return miss:raise_for_status()
end)
check(okraise == false, "raise: raises on 404")
check(string.find(errraise, "HTTP 404", 1, true) ~= nil, "raise: names the status")
check(string.find(errraise, "status 404 body", 1, true) ~= nil, "raise: quotes a body snippet")

local good: any = httpx.get(base .. "/hello")
check(good:raise_for_status() == good, "raise: 2xx returns the response unchanged")
check(good:json().message == "hi", "json: decodes the body")
check(good:json() == good:json(), "json: cached, two calls return the same table")

local badres: any = httpx.get(base .. "/badjson")
local okjson, errjson = pcall(function(): any
	return badres:json()
end)
check(okjson == false, "json: invalid JSON raises")
check(string.find(errjson, "/badjson", 1, true) ~= nil, "json: error names the URL")

-- ── 4. the generic request ────────────────────────────────────────────────

local res5: any = httpx.request("delete", base .. "/echo")
check(res5:json().method == "DELETE", "request: lowercased method accepted")
local okmethod = pcall(httpx.request, "", base .. "/echo")
check(okmethod == false, "request: empty method raises")

httpx.get(base .. "/shutdown")
print("httpx: " .. checks .. " checks passed")
