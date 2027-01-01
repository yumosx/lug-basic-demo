# httpx

A pure-Lua HTTP client package for [lug](../lug), layered on the built-in
`http` library. It is not a mirror of the built-in's API: verbs are
functions, responses are objects with methods, and a client remembers
`base_url`, default headers, auth and a timeout so call sites stay one
line. One module, no native code, no new globals.

```lua
local httpx = require("httpx")

local res = httpx.get("https://api.example.com/users", {
  params = { page = 2, tags = { "a", "b" } },
  headers = { accept = "application/json" },
})
if res.ok then
  local users = res:json()
end

local api = httpx.new{
  base_url = "https://api.example.com/v1",
  bearer = os.getenv("TOKEN"),
}
local created = api:post("/users", { json = { name = "Ada" } })
created:raise_for_status()
```

## API

### Verbs

`httpx.get(url, opts?)`, `post`, `put`, `patch`, `delete`, `head`, plus
`httpx.request(method, url, opts?)` for anything else and `httpx.sse(url,
opts?, on_event)` for streams. All take one options table:

| Field | Does |
| --- | --- |
| `params` | query parameters: numbers and booleans become strings, an array value repeats the key (`url?page=2&tags=a&tags=b`) |
| `headers` | extra headers; names are case-insensitive, per-call headers override a client's defaults |
| `json` | encode as the body (`content-type: application/json`) |
| `form` | encode as a urlencoded body, keys sorted (`content-type: application/x-www-form-urlencoded`) |
| `body` | send a raw string body |
| `timeout` | seconds for the whole request (built-in default: 60) |

Give at most one of `json` / `form` / `body`; two raise.

### Responses

A response is a value, not an error: a 404 is something you inspect, and
only a transport failure raises. Redirects follow the built-in client's
behavior (Go follows them); `res.url` is the URL that was requested.

| Field / method | Does |
| --- | --- |
| `res.status` / `res.status_text` | `404` / `"Not Found"` |
| `res.ok` | true when the status is 2xx |
| `res.url` | the requested URL, with `params` applied |
| `res.headers` | the built-in headers table, case-insensitive lookup |
| `res.text` | the body as a string |
| `res:json()` | decode the body once, then return the cached value; raises with the URL if it is not JSON |
| `res:raise_for_status()` | raise on a non-2xx status, naming the status, the URL and a snippet of the body; returns the response |

### Clients

`httpx.new(opts)` takes `base_url`, `headers`, `timeout`, and one auth
choice — `bearer = token` or `basic = { user = …, password = … }` — and
returns the verbs again with paths resolved against `base_url`
(`api:get("/users", opts?)`, …). An absolute URL passes through untouched,
so a one-off request can leave the base. Clients also carry `request` and
`sse`. Auth is a plain default header, so a per-call `headers.authorization`
still wins.

Streaming with the client stays as responsive as the built-in: `sse`
resolves the URL, auth and headers, then hands the stream to `http.sse`
(`on_event` runs per event, return `false` to stop). For byte-level
streaming (`res:read(n)`, `res:lines()`), use the built-in `http.open`
directly — httpx keeps to buffered exchanges.

## Errors

Transport failures (DNS, refused, timeout, cancellation) raise; wrap in
`pcall` when a script must survive them. Bad options raise with the field
named. HTTP statuses never raise — that is `res.ok` and
`res:raise_for_status()`'s job.

## Develop

The test suite is offline: two lug processes, a local `http.serve` test
double and the suite, talking over localhost.

```sh
(cd ../lug-lua-runner && go build -o lugrun .)  # once
sh tests/run.sh                                  # LUGRUN=path/to/lugrun overrides
```

`demo.lua` installs the package with `pkg.add` and makes a real request
(needs the network):

```sh
git tag v0.1.0   # pkg.add clones a tag
repo="$PWD"; work="$(mktemp -d)"
(cd ../lug-lua-runner && go build -o "$work/lugrun" .)
(cd "$work" && HTTPX_REPO="$repo" ./lugrun "$repo/demo.lua")
```

Layout: `src/httpx/init.lua` (the whole library), `rockspec` (package
metadata), `tests/` (harness), `demo.lua` (install + smoke).
