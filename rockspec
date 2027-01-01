package = "httpx"
version = "0.1.0-1"
dependencies = { "lug >= 0.1" }
build = {
  type = "builtin",
  modules = { httpx = "src/httpx/init.lua" },
}
