# Basic lug package

A standalone Lua library with one function, `require("basic").greet(name)`.
No Phi plugin SDK or LuaRocks needed. `rockspec` maps the `basic` module and
sets the minimum lug interpreter version.

Run from the package directory with the sibling `lug-lua-runner` checkout:

```sh
repo="$PWD"
work="$(mktemp -d)"
(cd ../lug-lua-runner && go build -o "$work/lugrun" .)
(cd "$work" && BASIC_REPO="$repo" ./lugrun "$repo/demo.lua")
```

Expected output: `Hello, Phi!`. `pkg.add` clones the local Git tag `v0.1.0`,
reads `rockspec`, and installs into `.lug` in the temporary directory.
For a repository published to GitHub with the same tag, use
`BASIC_REPO=github:owner/repo` instead of the local path.
