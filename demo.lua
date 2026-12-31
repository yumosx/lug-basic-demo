pkg.add { url = assert(os.getenv("BASIC_REPO"), "set BASIC_REPO to the package's Git path or URL"), tag = "v0.1.0" }
local basic = require("basic")
local message = basic.greet("Phi")
assert(message == "Hello, Phi!", message)
print(message)
