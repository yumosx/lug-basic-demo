package = "basic"
version = "0.1.0-1"
dependencies = { "lug >= 0.1" }
build = {
  type = "builtin",
  modules = { basic = "src/basic/init.lua" },
}
