-- Test double for the httpx suite: a local server with echo, status, JSON
-- and shutdown endpoints, driven by tests/client.lua under tests/run.sh.
-- TEST_DIR carries the scratch directory the port file is written to.
local dir: any = assert(os.getenv("TEST_DIR"), "set TEST_DIR to the scratch directory")

local srv = http.serve{ host = "127.0.0.1", port = 0 }
local out: any = io.open(dir .. "/port", "w")
out:write(tostring(srv.port))
out:close()

-- reply_json answers with a JSON body under the given status.
local function reply_json(req: any, status: number, body: any)
	srv:reply(req, {
		status = status,
		headers = { ["content-type"] = "application/json" },
		body = json.encode(body),
	})
end

for _ = 1, 500 do
	local req: any = srv:next(30)
	if req == nil then
		print("server: no request within 30s, exiting")
		break
	end
	if req.path == "/shutdown" then
		srv:reply(req, "bye")
		break
	elseif req.path == "/hello" then
		reply_json(req, 200, { message = "hi" })
	elseif req.path == "/echo" then
		reply_json(req, 200, {
			method = req.method,
			path = req.path,
			query = req.query, -- decoded; a repeated key keeps its last value
			headers = {
				authorization = req.headers.authorization,
				["content-type"] = req.headers["content-type"],
				["x-token"] = req.headers["x-token"],
				["x-client"] = req.headers["x-client"],
			},
			body = req.body,
		})
	elseif req.path == "/status" then
		local code: any = tonumber(req.query.code) or 200
		srv:reply(req, {
			status = code,
			headers = { ["content-type"] = "text/plain" },
			body = "status " .. tostring(code) .. " body",
		})
	elseif req.path == "/events" then
		srv:reply(req, {
			status = 200,
			headers = { ["content-type"] = "text/event-stream" },
			body = "event: count\ndata: 1\n\nevent: done\ndata: bye\n\n",
		})
	elseif req.path == "/badjson" then
		srv:reply(req, {
			status = 200,
			headers = { ["content-type"] = "application/json" },
			body = "{oops",
		})
	else
		srv:reply(req, { status = 404, body = "no route: " .. req.path })
	end
end
srv:close()
print("server done")
