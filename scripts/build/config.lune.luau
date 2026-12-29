--!strict
-- in my experience, it is better to generate the project.json dynamically
-- this way you can swap out maps, remove unnecessary bloat / features, etc
-- better to just write your stuff that way from the start
-- I prefer to use lune rather than shell as this kind of thing benefits from flexibility
-- Services
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
-- Packages
-- Modules
local rojo = require("../modules/rojo")
-- Types
-- Constants
local DEFAULT_PROJECT_PATH = "default.project.json"
local DEFAULT_PROJECT_NAME = "roblox-template"
local DEFAULT_MAP = "baseplate"
-- what a story, a storybook + a spec are named, wherever in the code they sit. what wally installs is left as it came
local STORY_GLOBS = { "src/**/*.story.luau", "src/**/*.storybook.luau" }
-- a spec that's split up is a folder of that name
local SPEC_GLOBS = { "src/**/*.spec.luau", "src/**/*.spec", "src/**/*.spec/**" }
local MODEL_EXTENSION = ".rbxm"
-- Variables
-- References
-- Private Functions
-- what a map has of a kind is a folder of files or one model file, a map may have none of it
local function findMapPath(kind: string, map: string): string?
	local path = `lib/{kind}/{map}`
	if fs.isDir(path) then
		return path
	end
	local modelPath = path .. MODEL_EXTENSION
	return if fs.isFile(modelPath) then modelPath else nil
end
-- a .env file leaves a variable unset by giving it no value, so an empty string counts as unset
local function getEnv(name: string): string?
	local value = process.env[name]
	if value == nil or value == "" then
		return nil
	end
	return value
end
local function getFlag(name: string, default: boolean): boolean
	local value = getEnv(name)
	if value == nil then
		return default
	end
	assert(value == "true" or value == "false", `{name} must be "true" or "false", received "{value}"`)
	return value == "true"
end
-- Class
do -- write in a do block now to make it easier to copy to other things later / turn into function / keep header more separate
	local projectPath = getEnv("PROJECT") or DEFAULT_PROJECT_PATH
	local map = getEnv("MAP") or DEFAULT_MAP
	local project: rojo.ProjectJSON = {
		name = getEnv("PROJECT_NAME") or DEFAULT_PROJECT_NAME,
		tree = {
			["$className"] = "DataModel",
		},
	}
	local function appendService(serviceName: string, fn: (rojo.ProjectNode) -> ()?)
		local service: rojo.ProjectNode = {
			["$className"] = serviceName,
		}
		if fn then
			fn(service)
		end
		assert(project.tree[serviceName] == nil, `duplicate service`)
		project.tree[serviceName] = service
	end
	appendService("ServerScriptService", function(node: rojo.ProjectNode)
		node["Server"] = {
			["$path"] = "src/server",
		}
	end)

	appendService("ReplicatedStorage", function(node: rojo.ProjectNode)
		node["Shared"] = {
			["$path"] = "src/shared",
		}
		node["Generated"] = {
			["$path"] = "Generated",
		}
		node["Packages"] = {
			["$path"] = "Packages",
		}
		node["DevPackages"] = {
			["$path"] = "DevPackages",
		}
	end)

	appendService("StarterPlayer", function(node: rojo.ProjectNode)
		node["StarterPlayerScripts"] = {
			["$className"] = "StarterPlayerScripts",
			["Client"] = {
				["$path"] = "src/client",
			} :: rojo.ProjectNode,
		}
	end)

	appendService("Workspace", function(node: rojo.ProjectNode)
		-- a client is only sent what's around its avatar, closest first
		node["$properties"] = {
			StreamingEnabled = true,
			-- an avatar that outruns the map is held where it is, not dropped through a floor that's on its way
			StreamingIntegrityMode = "PauseOutsideLoadedArea",
			-- what did get there stays for as long as the device has the memory
			StreamOutBehavior = "LowMemory",
		} :: rojo.NodeProperties
		node["Map"] = {
			["$path"] = assert(findMapPath("map", map), `there's no map "{map}" in lib/map`),
		}
		-- a map with ground that's sculpted, or with clouds, brings its own terrain
		local terrainPath = findMapPath("terrain", map)
		if terrainPath then
			node["Terrain"] = {
				["$path"] = terrainPath,
			}
		end
	end)

	-- the materials a map brings along are only found by its parts from here
	local materialPath = findMapPath("material", map)
	if materialPath then
		appendService("MaterialService", function(node: rojo.ProjectNode)
			node["Map"] = {
				["$path"] = materialPath,
			}
		end)
	end

	-- a place file that doesn't say which chat it runs falls back to the one the engine dropped
	appendService("TextChatService", function(node: rojo.ProjectNode)
		node["$properties"] = {
			ChatVersion = "TextChatService",
		} :: rojo.NodeProperties
	end)

	-- the sky + the look of the light are tuned for a map, so they're swapped out along with it
	project.tree["Lighting"] = {
		["$path"] = `lib/lighting/{map}`,
	}

	-- ui labs reads the stories + a server that's told to runs the specs, neither is there for a player. a build has
	-- both unless it says otherwise, which the pipeline does for what it publishes. a server that runs its specs
	-- keeps them either way
	local globs: { string } = {}
	if not getFlag("STORIES_ENABLED", true) then
		table.move(STORY_GLOBS, 1, #STORY_GLOBS, #globs + 1, globs)
		if not getFlag("TESTS_ENABLED", false) then
			table.move(SPEC_GLOBS, 1, #SPEC_GLOBS, #globs + 1, globs)
		end
	end
	if #globs > 0 then
		project.globIgnorePaths = globs
	end

	fs.writeFile(projectPath, serde.encode("json", project, true))
end
