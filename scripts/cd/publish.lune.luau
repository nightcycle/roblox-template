--!strict
-- builds every place of deploy.yml + publishes them with rollout (https://github.com/nightcycle/rollout), to the
-- experience rollout.yml names. all of it is built + checked before any of it goes out, so a place that doesn't build
-- leaves every other one as it was
-- Packages
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
-- Modules
local PlaceRequires = require("../modules/place-requires")
local deploy = require("../modules/deploy")
-- Types
type Env = deploy.Env
-- Constants
local BUILD_PATH = "build"
-- nobody opens a story in a place that's live, so what's built here goes without them. a place that wants them all the
-- same says so in its env
local DEFAULT_STORIES_ENABLED = "false"
-- what `rollout plan --detailed-exitcode` ends with when roblox isn't what rollout.yml says
local CHANGES_EXIT_CODE = 2
-- References
-- Global Variables
-- Private Functions
local function getSortedKeys(dict: { [string]: any }): { string }
	local keys: { string } = {}
	for key in dict do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

local function run(program: string, params: { string }, env: Env?)
	local result = process.exec(program, params, {
		env = env,
		stdio = "inherit",
	})
	assert(result.ok, `"{program} {table.concat(params, " ")}" failed with code {result.code}`)
end

-- the id of each place rollout knows, by its name in rollout.yml. it's read from rollout's state, which needs the key
local function getPlaceIds(): { [string]: string }
	local result = process.exec("rollout", { "outputs", "--env", deploy.ENVIRONMENT, "--format", "json" }, {
		stdio = { stdout = "default", stderr = "forward" },
	})
	assert(result.ok, `"rollout outputs" failed with code {result.code}, see above`)
	local outputs = serde.decode("json", result.stdout)
	return if type(outputs) == "table" and type(outputs.places) == "table" then outputs.places else {}
end
-- Class
do
	local config = deploy.readDeploy()
	local rollout = deploy.readRollout()
	local placeNames = getSortedKeys(config.places)
	-- builds everything without sending any of it anywhere
	local isDryRun = process.env.DRY_RUN == "true"

	for _, placeName in placeNames do
		assert(
			rollout.places[placeName] and rollout.places[placeName].file,
			`{deploy.ROLLOUT_PATH} names no file for the place "{placeName}"`
		)
	end
	for placeName, place in rollout.places do
		assert(
			config.places[placeName] or not place.file,
			`{deploy.ROLLOUT_PATH} publishes a file for the place "{placeName}", which deploy.yml doesn't build`
		)
	end

	local universeId = deploy.getUniverseId(rollout)
	local placeIds: { [string]: string } = {}
	-- what a publish can't do without is asked for before anything is built
	if not isDryRun then
		assert(universeId, `the universe isn't filled in in {deploy.ROLLOUT_PATH} yet, see Publishing in the README`)
		placeIds = getPlaceIds()
		for _, placeName in placeNames do
			assert(
				placeIds[placeName],
				`rollout doesn't know which place "{placeName}" is yet: run "rollout import --env {deploy.ENVIRONMENT} `
					.. `--no-files" once, see Publishing in the README`
			)
		end
	end

	fs.writeDir(BUILD_PATH)
	for _, placeName in placeNames do
		local rbxlPath = rollout.places[placeName].file :: string
		-- a project file names its sources relative to itself, so it's written next to the default one
		local projectPath = `publish-{placeName}.project.json`
		local env = deploy.getBuildEnv(config, placeName, universeId, placeIds)
		env.PROJECT = projectPath
		env.STORIES_ENABLED = env.STORIES_ENABLED or DEFAULT_STORIES_ENABLED

		print(`\nbuilding {placeName}`)
		local isBuilt, msg = pcall(function()
			run("lune", { "run", "scripts/build/config.lune.luau" }, env)
			run("lune", { "run", "scripts/build/build-config.lune.luau" }, env)
			run("rojo", { "build", projectPath, "-o", rbxlPath })
		end)
		-- whether it built or not, the project file was only there for this
		if fs.isFile(projectPath) then
			fs.removeFile(projectPath)
		end
		assert(isBuilt, msg)
		-- rojo builds a place whose code requires a module that isn't in it all the same, + the game stops on it as a
		-- player joins
		PlaceRequires.check(rbxlPath)
	end

	-- the last place built isn't what a terminal or an open studio expects to find
	run("lune", { "run", "scripts/build/build-config.lune.luau" })

	if isDryRun then
		print(`\ndry run: {#placeNames} place(s) built, none published`)
		return
	end

	-- makes the experience what rollout.yml says, + --publish puts each place file that changed live
	print(`\npublishing to universe {universeId}`)
	run("rollout", { "apply", "--env", deploy.ENVIRONMENT, "--publish", "--yes" })

	-- rollout skips what it isn't allowed to write (a key without a scope) + still ends well, so a place that never
	-- went up would pass for published. nothing is left to change after an apply that did all of it
	local check = process.exec("rollout", { "plan", "--env", deploy.ENVIRONMENT, "--detailed-exitcode" }, {
		stdio = "inherit",
	})
	assert(
		check.code ~= CHANGES_EXIT_CODE,
		"rollout still has changes to make after the apply: part of it was skipped, see the plan above"
	)
	assert(check.ok, `"rollout plan" failed with code {check.code}`)
	print(`\n{#placeNames} place(s) published`)
end
