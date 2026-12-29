--!strict
-- prints what the pipeline builds one place of deploy.yml with, as lines a shell takes in:
--   eval "$(PLACE=start lune run scripts/build/env.lune.luau)"
-- from then on the build scripts of that terminal make the place the pipeline would, less the ids of the places: those
-- are only known to rollout. whatever another place is built with + this one isn't gets unset, so going from one to the
-- next leaves nothing of the last behind
-- Services
local process = require("@lune/process")
-- Packages
-- Modules
local deploy = require("../modules/deploy")
-- Types
-- Constants
local NAME_PATTERN = "^[%a_][%w_]*$"
-- the place players land in
local DEFAULT_PLACE = "start"
-- Variables
-- References
-- Private Functions
-- a workflow hands an input that was left empty over as an empty string, which counts as unset
local function getEnv(name: string): string?
	local value = process.env[name]
	if value == nil or value == "" then
		return nil
	end
	return value
end

local function getSortedKeys(dict: { [string]: any }): { string }
	local keys: { string } = {}
	for key in dict do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- a value is free to hold anything, the one thing single quotes can't is another of them
local function quote(value: string): string
	return `'{(string.gsub(value, "'", "'\\''"))}'`
end
-- Class
do
	local config = deploy.readDeploy()
	local universeId = deploy.getUniverseId(deploy.readRollout())
	local placeName = getEnv("PLACE") or DEFAULT_PLACE
	assert(
		config.places[placeName],
		`PLACE must be one of {table.concat(getSortedKeys(config.places), ", ")}, received "{placeName}"`
	)
	local env = deploy.getBuildEnv(config, placeName, universeId, {})

	local isLeftover: { [string]: boolean } = {}
	for otherName in config.places do
		for name in deploy.getBuildEnv(config, otherName, universeId, {}) do
			isLeftover[name] = env[name] == nil
		end
	end

	local lines: { string } = {}
	for _, name in getSortedKeys(isLeftover) do
		assert(string.match(name, NAME_PATTERN), `"{name}" isn't a name a shell can export`)
		if isLeftover[name] then
			table.insert(lines, `unset {name}`)
		end
	end
	for _, name in getSortedKeys(env) do
		table.insert(lines, `export {name}={quote(env[name])}`)
	end
	print(table.concat(lines, "\n"))
end
