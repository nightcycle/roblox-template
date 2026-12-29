--!strict
-- deploy.yml says what each place is built with, rollout.yml which experience they go to + the file each is read from.
-- the pipeline that publishes them + a terminal that wants the build of one of them both read the two through here, so
-- neither can take them differently
-- Services
local fs = require("@lune/fs")
local serde = require("@lune/serde")
-- Packages
-- Modules
-- Types
export type Env = { [string]: string }
export type PlaceConfig = {
	env: { [string]: any }?,
}
export type DeployConfig = {
	env: { [string]: any }?,
	places: { [string]: PlaceConfig },
}
-- the part of rollout.yml that's read here, rollout itself checks all of it
export type RolloutConfig = {
	environments: { [string]: { universe: (number | string)? } },
	places: { [string]: { file: string? } },
}
-- Constants
local DEPLOY_PATH = "deploy.yml"
local ROLLOUT_PATH = "rollout.yml"
-- rollout wants a name for the experience it works on, there's only the one
local ENVIRONMENT = "main"
-- Variables
-- References
-- Private Functions
local function readYaml(path: string): any
	assert(fs.isFile(path), `no "{path}"`)
	return serde.decode("yaml", fs.readFile(path))
end
-- Class
local Module = {}

Module.ROLLOUT_PATH = ROLLOUT_PATH
Module.ENVIRONMENT = ENVIRONMENT

Module.readDeploy = function(): DeployConfig
	local config = readYaml(DEPLOY_PATH)
	assert(type(config.places) == "table" and next(config.places) ~= nil, `"{DEPLOY_PATH}" has no places`)
	return config
end

Module.readRollout = function(): RolloutConfig
	local config = readYaml(ROLLOUT_PATH)
	assert(
		type(config.environments) == "table" and config.environments[ENVIRONMENT],
		`"{ROLLOUT_PATH}" has no environment "{ENVIRONMENT}"`
	)
	assert(type(config.places) == "table", `"{ROLLOUT_PATH}" has no places`)
	return config
end

-- nil while the experience isn't made yet
Module.getUniverseId = function(rollout: RolloutConfig): string?
	local id = string.match(tostring(rollout.environments[ENVIRONMENT].universe), "^%d+$")
	return if id == "0" then nil else id
end

-- what the build scripts of one place are run with. its own word comes last, so it has the say over the shared one. an
-- id that isn't known is left unset, which the build scripts know how to take
Module.getBuildEnv = function(
	config: DeployConfig,
	placeName: string,
	universeId: string?,
	placeIds: { [string]: string }
): Env
	local env: Env = {}
	if universeId then
		env.UNIVERSE_ID = universeId
	end
	if placeIds[placeName] then
		env.PLACE_ID = placeIds[placeName]
	end
	for otherName in config.places do
		if placeIds[otherName] then
			local key = string.upper((string.gsub(otherName, "[^%w]", "_")))
			env[`{key}_PLACE_ID`] = placeIds[otherName]
		end
	end
	for _, extra: { [string]: any } in { config.env or {}, config.places[placeName].env or {} } do
		for key, value in extra do
			env[key] = tostring(value)
		end
	end
	return env
end

return Module
