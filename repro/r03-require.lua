-- 3. README says require("hyprtoolkit") works in the runner.
print("global hyprtoolkit:", hyprtoolkit ~= nil)
print("package.loaded:", package.loaded["hyprtoolkit"] ~= nil, "package.preload:", package.preload["hyprtoolkit"] ~= nil)
local ok, err = pcall(require, "hyprtoolkit")
print("require ok:", ok, ok and "" or (err:match("^[^\n]*")))
