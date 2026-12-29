--!strict
-- the requires of a built place that point at nothing. a module that's required but isn't in the place stops
-- whatever requires it as the game starts, + nothing says so before a player joins: rojo builds the place all the
-- same (a Generated module that was never written, a package that wasn't installed). only a require whose target
-- is written out is judged: a path, or script / game followed by names. what's worked out as the game runs is
-- left alone, so a place that passes may still have one of those wrong
-- Packages
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
-- Modules
-- Types
-- one step from an instance to the next
type Step = { Kind: "Parent" | "Child" | "Service", Name: string }
-- where a require points, as far as its text says
export type Target = { Root: "script" | "game", Steps: { Step } }
-- a require of a source. Target is nil when its text doesn't say where it points
export type Found = { Text: string, Target: Target? }
export type Missing = {
	-- the full name of the script the require is in
	Script: string,
	-- the require as it's written
	Text: string,
	Reason: string,
}
-- Constants
local QUOTE = string.byte('"')
local APOSTROPHE = string.byte("'")
local BACKTICK = string.byte("`")
local BACKSLASH = string.byte("\\")
local DASH = string.byte("-")
local OPEN_BRACKET = string.byte("[")
local CLOSE_BRACKET = string.byte("]")
local OPEN_PAREN = string.byte("(")
local CLOSE_PAREN = string.byte(")")
local DOT = string.byte(".")
local COLON = string.byte(":")
local NEWLINE = string.byte("\n")
local LETTER_R = string.byte("r")
local KEYWORD = "require"
-- a child that's waited for forever when it isn't there is as bad as one that's indexed
local CHILD_METHOD = "WaitForChild"
local SERVICE_METHOD = "GetService"
local SCRIPT_CLASSES = table.freeze({ "ModuleScript", "Script", "LocalScript" })
-- where wally keeps what the packages are made of. some come with a bench or a story that requires what only their own
-- repo has: nothing of the game loads those, so what's in there isn't judged. a require of a package still is
local PACKAGE_INDEX = "_Index"
-- how many of them an error lists: a folder that's gone is hundreds of the same line
local MAX_LISTED = 40
-- References
-- Global Variables
-- Private Functions
local function skipSpace(source: string, at: number): number
	local _, last = string.find(source, "^%s*", at)
	return (last or at - 1) + 1
end

-- where a long bracket that opens at `at` ends ([[ ]], [==[ ]==]), nil when none opens there
local function longBracketEnd(source: string, at: number): number?
	local _, open, level = string.find(source, "^%[(=*)%[", at)
	if not open then
		return nil
	end
	local _, close = string.find(source, `]{level}]`, open + 1, true)
	return close or #source
end

-- the text of the quoted string that opens at `at` + where it ends. the text is nil for a string with an
-- escape in it, which nothing here reads
local function shortString(source: string, at: number): (string?, number)
	local quote = string.byte(source, at)
	local hasEscape = false
	local index = at + 1
	while index <= #source do
		local byte = string.byte(source, index)
		if byte == BACKSLASH then
			hasEscape = true
			index += 2
		elseif byte == quote then
			return if hasEscape then nil else string.sub(source, at + 1, index - 1), index
		elseif byte == NEWLINE and quote ~= BACKTICK then
			return nil, index
		else
			index += 1
		end
	end
	return nil, #source
end

local function name(source: string, at: number): (string?, number)
	local _, last = string.find(source, "^[%a_][%w_]*", at)
	if not last then
		return nil, at
	end
	return string.sub(source, at, last), last + 1
end

-- a quoted string at `at`, nil when there's something else or it can't be read
local function literal(source: string, at: number): (string?, number)
	local byte = string.byte(source, at)
	if byte ~= QUOTE and byte ~= APOSTROPHE then
		return nil, at
	end
	local text, last = shortString(source, at)
	return text, last + 1
end

-- where a require by path points: @game is the place, @self the script, ./ what the script is in + ../ what
-- that is in. another alias is nothing a place knows
local function pathTarget(path: string): Target?
	local root: "script" | "game" = "script"
	local steps: { Step } = {}
	local segments = string.split(path, "/")
	local first = segments[1]
	if first == "@game" then
		root = "game"
	elseif first == "." then
		table.insert(steps, { Kind = "Parent" :: "Parent", Name = "" })
	elseif first == ".." then
		table.insert(steps, { Kind = "Parent" :: "Parent", Name = "" })
		table.insert(steps, { Kind = "Parent" :: "Parent", Name = "" })
	elseif first ~= "@self" then
		return nil
	end
	for index = 2, #segments do
		local segment = segments[index]
		if segment == ".." then
			table.insert(steps, { Kind = "Parent" :: "Parent", Name = "" })
		elseif segment == "" then
			return nil
		elseif segment ~= "." then
			table.insert(steps, { Kind = "Child" :: "Child", Name = segment })
		end
	end
	return { Root = root, Steps = steps }
end

-- script.Parent.Module, game.ReplicatedStorage["Module"], game:GetService("ReplicatedStorage"):WaitForChild("Module")
-- from the name of its root up to the bracket that closes the require. nil for anything else
local function chainTarget(source: string, at: number): (Target?, number)
	local rootName, index = name(source, at)
	if rootName ~= "script" and rootName ~= "game" then
		return nil, at
	end
	local steps: { Step } = {}
	while true do
		index = skipSpace(source, index)
		local byte = string.byte(source, index)
		if byte == CLOSE_PAREN then
			return { Root = rootName :: any, Steps = steps }, index
		elseif byte == DOT then
			local child, after = name(source, skipSpace(source, index + 1))
			if not child then
				return nil, index
			end
			table.insert(
				steps,
				{ Kind = if child == "Parent" then "Parent" :: "Parent" else "Child" :: "Child", Name = child }
			)
			index = after
		elseif byte == OPEN_BRACKET then
			local child, after = literal(source, skipSpace(source, index + 1))
			after = skipSpace(source, after)
			if not child or string.byte(source, after) ~= CLOSE_BRACKET then
				return nil, index
			end
			table.insert(steps, { Kind = "Child" :: "Child", Name = child })
			index = after + 1
		elseif byte == COLON then
			local method, after = name(source, index + 1)
			after = skipSpace(source, after)
			if (method ~= CHILD_METHOD and method ~= SERVICE_METHOD) or string.byte(source, after) ~= OPEN_PAREN then
				return nil, index
			end
			local child, afterChild = literal(source, skipSpace(source, after + 1))
			afterChild = skipSpace(source, afterChild)
			if not child or string.byte(source, afterChild) ~= CLOSE_PAREN then
				return nil, index
			end
			table.insert(steps, {
				Kind = if method == SERVICE_METHOD then "Service" :: "Service" else "Child" :: "Child",
				Name = child,
			})
			index = afterChild + 1
		else
			return nil, index
		end
	end
end

-- the require whose name ends just before `at`
local function readRequire(source: string, start: number, at: number): Found
	local index = skipSpace(source, at)
	local hasParen = string.byte(source, index) == OPEN_PAREN
	if hasParen then
		index = skipSpace(source, index + 1)
	end
	local target: Target? = nil
	local last = index
	local path, afterPath = literal(source, index)
	if path then
		afterPath = skipSpace(source, afterPath)
		if not hasParen then
			target, last = pathTarget(path), afterPath - 1
		elseif string.byte(source, afterPath) == CLOSE_PAREN then
			target, last = pathTarget(path), afterPath
		end
	elseif hasParen then
		target, last = chainTarget(source, index)
	end
	return {
		Text = if target then string.sub(source, start, last) else string.sub(source, start, at - 1),
		Target = target,
	}
end

-- what a place has at the end of a target, or why it has nothing there. neither when the place can't say: a
-- service that isn't in the file is made as the game starts, + so is the player
local function resolve(place: roblox.Instance, from: roblox.Instance, target: Target): (roblox.Instance?, string?)
	local current: roblox.Instance = if target.Root == "game" then place else from
	for _, step in target.Steps do
		if step.Kind == "Parent" then
			local parent = current.Parent
			if not parent then
				return nil, `{current:GetFullName()} is in nothing`
			end
			current = parent
		elseif step.Kind == "Service" then
			local service = current:FindFirstChildOfClass(step.Name) or current:FindFirstChild(step.Name)
			if not service then
				return nil, nil
			end
			current = service
		else
			local child = current:FindFirstChild(step.Name)
			if not child then
				if current == place or current.ClassName == "Players" then
					return nil, nil
				end
				return nil, `{current:GetFullName()} has no {step.Name}`
			end
			current = child
		end
	end
	if current.ClassName ~= "ModuleScript" then
		return nil, `{current:GetFullName()} is a {current.ClassName}, not a ModuleScript`
	end
	return current, nil
end

local function isScript(instance: roblox.Instance): boolean
	return table.find(SCRIPT_CLASSES, instance.ClassName) ~= nil
end

local function isInPackageIndex(instance: roblox.Instance): boolean
	return instance:FindFirstAncestor(PACKAGE_INDEX) ~= nil
end
-- Class
local PlaceRequires = {}

-- every require of a source, in the order they're written. what's in a comment or a string isn't one
function PlaceRequires.scan(source: string): { Found }
	local found: { Found } = {}
	local index = 1
	while true do
		local at = string.find(source, "[%-\"'`%[r]", index)
		if not at then
			break
		end
		local byte = string.byte(source, at)
		if byte == DASH then
			if string.byte(source, at + 1) ~= DASH then
				index = at + 1
			else
				local long = longBracketEnd(source, at + 2)
				index = (long or string.find(source, "\n", at + 2, true) or #source) + 1
			end
		elseif byte == OPEN_BRACKET then
			index = (longBracketEnd(source, at) or at) + 1
		elseif byte == LETTER_R then
			local last = at + #KEYWORD - 1
			-- a name that only starts or ends with it, or a field of something, is another thing
			if
				string.sub(source, at, last) == KEYWORD
				and not string.find(string.sub(source, at - 1, at - 1), "[%w_%.:]")
				and not string.find(string.sub(source, last + 1, last + 1), "[%w_]")
			then
				table.insert(found, readRequire(source, at, last + 1))
				index = last + 1
			else
				local _, wordEnd = string.find(source, "^[%w_]+", at)
				index = (wordEnd or at) + 1
			end
		else
			local _, last = shortString(source, at)
			index = last + 1
		end
	end
	return found
end

-- every require of the place that points at nothing, sorted by the script it's in
function PlaceRequires.missing(place: roblox.Instance): { Missing }
	local missing: { Missing } = {}
	for _, instance in place:GetDescendants() do
		if not isScript(instance) or isInPackageIndex(instance) then
			continue
		end
		for _, found in PlaceRequires.scan((instance :: any).Source) do
			if not found.Target then
				continue
			end
			local module, reason = resolve(place, instance, found.Target)
			if not module and reason then
				table.insert(missing, { Script = instance:GetFullName(), Text = found.Text, Reason = reason })
			end
		end
	end
	table.sort(missing, function(a: Missing, b: Missing): boolean
		if a.Script ~= b.Script then
			return a.Script < b.Script
		end
		return a.Text < b.Text
	end)
	return missing
end

-- errors with every require of the place file that points at nothing
function PlaceRequires.check(path: string)
	assert(fs.isFile(path), `no place at "{path}"`)
	local missing = PlaceRequires.missing(roblox.deserializePlace(fs.readFile(path)))
	if #missing == 0 then
		return
	end
	local lines = { `"{path}" requires {#missing} module(s) that aren't in it, the game would stop on them:` }
	for index = 1, math.min(#missing, MAX_LISTED) do
		local entry = missing[index]
		table.insert(lines, `  {entry.Script}: {entry.Text}: {entry.Reason}`)
	end
	if #missing > MAX_LISTED then
		table.insert(lines, `  + {#missing - MAX_LISTED} more`)
	end
	error(table.concat(lines, "\n"), 0)
end

return table.freeze(PlaceRequires)
