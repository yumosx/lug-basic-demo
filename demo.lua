-- Installs httpx from this repo and makes a real request.
-- Set HTTPX_REPO to the package's Git path or URL; a local checkout path
-- works for the dev loop (see the README).
pkg.add { url = assert(os.getenv("HTTPX_REPO"), "set HTTPX_REPO to the package's Git path or URL"), tag = "v0.1.0" }
local httpx = require("httpx")

-- One-shot requests: verbs as functions, one options table, a response
-- that is a value rather than an error.
local res = httpx.get("https://example.com", { timeout = 10 })
assert(res.ok, "expected 2xx, got HTTP " .. res.status)
assert(res.headers["Content-Type"] ~= nil, "example.com sends a content type")
print("example.com:", res.status, res.headers["Content-Type"])

-- A client remembers base_url and defaults (bearer = … would add
-- Authorization for a real API), so call sites stay one line.
local api = httpx.new{ base_url = "https://example.com" }
local page = api:get("/", { headers = { ["x-demo"] = "lug" } })
print("client GET:", page.status, page.ok)
