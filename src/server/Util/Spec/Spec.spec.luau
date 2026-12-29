--!strict
-- Services
-- Packages
local SimpleTest = require("@game/ReplicatedStorage/Packages/SimpleTest")
-- Modules
local SpecUtil = require("@game/ServerScriptService/Server/Util/Spec")
-- Types
type TestMap = SimpleTest.TestMap
-- Constants
-- Variables
-- References
-- Private Functions
-- Class
local Tests: TestMap = {
	-- what a table holds is what counts, however deep it goes
	Equal = SpecUtil.newScenario(function()
		assert(SpecUtil.getIfEqual({ A = { 1, 2 } }, { A = { 1, 2 } }), `two tables that hold the same aren't equal`)
		assert(SpecUtil.getIfEqual(Vector3.new(1, 2, 3), Vector3.new(1, 2, 3)), `the same datatype isn't equal`)
	end),

	-- + it's looked for on both sides
	Different = SpecUtil.newScenario(function()
		assert(not SpecUtil.getIfEqual({ A = { 1, 2 } }, { A = { 1, 3 } }), `a different value is equal`)
		assert(not SpecUtil.getIfEqual({ A = 1 }, { A = 1, B = 2 }), `a table that's missing a key is equal`)
		assert(not SpecUtil.getIfEqual({ A = 1, B = 2 }, { A = 1 }), `a table with a key too many is equal`)
		assert(not SpecUtil.getIfEqual(1, "1"), `a number is equal to a string`)
	end),
}

return Tests
