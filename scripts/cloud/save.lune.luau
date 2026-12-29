--!strict
-- writes what was edited in a cloud session into a copy of the place it was opened from, everything else of the file
-- stays as it is. edit.mjs runs it:
--   lune run scripts/cloud/save.lune.luau <the place> <the edits, edit.luau's patch as json> <the copy>
-- the last line it prints is json: what couldn't be written
-- Services
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
-- Types
type Encoded = { t: string, v: any }
type Step = { any }
-- Variables
local BasePath, PatchPath, TargetPath = process.args[1], process.args[2], process.args[3]
assert(BasePath and PatchPath and TargetPath, "usage: save.lune.luau <place> <patch> <target>")
local Place: any = roblox.deserializePlace(fs.readFile(BasePath))
local Patch: any = serde.decode("json", fs.readFile(PatchPath))
local Skipped: { string } = {}
local Added: { any } = {}
local Resolved: { [string]: any } = {}
-- Private Functions
local function toNumber(value: any): number
	return if type(value) == "number" then value else assert(tonumber(value), `"{value}" isn't a number`)
end

local function unpackNumbers(list: { any }): ...number
	local numbers = {}
	for index, value in list do
		numbers[index] = toNumber(value)
	end
	return table.unpack(numbers)
end

local function formatPath(path: { Step }): string
	local names = {}
	for _, step in path do
		table.insert(names, step[1])
	end
	return table.concat(names, ".")
end

-- a path is made of the name, the class + which of the children of that name + class it is
local function resolve(path: { Step }): any?
	local key = serde.encode("json", path)
	if Resolved[key] then
		return Resolved[key]
	end
	local current: any = nil
	for depth, step in path do
		local name, className, nth = step[1], step[2], step[3]
		if depth == 1 then
			-- a service the file leaves out is one nothing was saved in
			local isService, service = pcall(Place.GetService, Place, className)
			current = if isService then service else nil
		else
			local count, found = 0, nil
			for _, child in current:GetChildren() do
				if child.Name == name and child.ClassName == className then
					count += 1
					if count == nth then
						found = child
						break
					end
				end
			end
			current = found
		end
		if not current then
			return nil
		end
	end
	Resolved[key] = current
	return current
end

local function decode(encoded: Encoded): any
	local kind, value = encoded.t, encoded.v
	if kind == "string" or kind == "boolean" then
		return value
	elseif kind == "number" then
		return toNumber(value[1])
	elseif kind == "nil" then
		return nil
	elseif kind == "new" then
		return Added[value]
	elseif kind == "origin" then
		return resolve(value)
	elseif kind == "EnumItem" then
		return (roblox.Enum :: any)[value[1]][value[2]]
	elseif kind == "BrickColor" then
		return roblox.BrickColor.new(value)
	elseif kind == "NumberSequence" then
		local points = {}
		for _, point in value do
			table.insert(points, roblox.NumberSequenceKeypoint.new(unpackNumbers(point)))
		end
		return roblox.NumberSequence.new(points)
	elseif kind == "ColorSequence" then
		local points = {}
		for _, point in value do
			local time, r, g, b = unpackNumbers(point)
			table.insert(points, roblox.ColorSequenceKeypoint.new(time, roblox.Color3.new(r, g, b)))
		end
		return roblox.ColorSequence.new(points)
	elseif kind == "Font" then
		return roblox.Font.new(value[1], roblox.Enum.FontWeight[value[2]], roblox.Enum.FontStyle[value[3]])
	end
	return (roblox :: any)[kind].new(unpackNumbers(value))
end

local function write(
	instance: any,
	label: string,
	properties: { [string]: Encoded }?,
	attributes: { [string]: Encoded }?
)
	for name, encoded in properties or {} do
		local success = pcall(function()
			instance[name] = decode(encoded)
		end)
		if not success then
			table.insert(Skipped, `{label}.{name}`)
		end
	end
	for name, encoded in attributes or {} do
		local success = pcall(function()
			instance:SetAttribute(name, decode(encoded))
		end)
		if not success then
			table.insert(Skipped, `{label}: the attribute {name}`)
		end
	end
end
-- Class
do
	-- everything the edits name is found before any of them moves it
	for _, path in Patch.removed do
		resolve(path)
	end
	local function resolveRef(encoded: Encoded?)
		if encoded and encoded.t == "origin" then
			resolve(encoded.v)
		end
	end
	for _, list in { Patch.added, Patch.changed } do
		for _, entry in list do
			resolveRef(entry.parent)
			for _, encoded in entry.properties or {} do
				resolveRef(encoded)
			end
			if entry.path then
				resolve(entry.path)
			end
		end
	end

	-- a new instance may name one that comes after it, so all of them are there before any is filled in
	for index, entry in Patch.added do
		Added[index] = roblox.Instance.new(entry.className)
	end
	for index, entry in Patch.added do
		local instance = Added[index]
		write(instance, `the new {entry.className} {index}`, entry.properties, entry.attributes)
		for _, tag in entry.tags do
			instance:AddTag(tag)
		end
		instance.Parent = decode(entry.parent)
	end
	for _, entry in Patch.changed do
		local instance = resolve(entry.path)
		local label = formatPath(entry.path)
		if not instance then
			table.insert(Skipped, `{label}: the place file has no such instance`)
			continue
		end
		if entry.hasAttributes then
			for name in instance:GetAttributes() do
				if not entry.attributes[name] then
					instance:SetAttribute(name, nil)
				end
			end
		end
		write(instance, label, entry.properties, entry.attributes)
		if entry.tags then
			for _, tag in entry.priorTags do
				instance:RemoveTag(tag)
			end
			for _, tag in entry.tags do
				instance:AddTag(tag)
			end
		end
		if entry.parent then
			instance.Parent = decode(entry.parent)
		end
	end
	for _, path in Patch.removed do
		local instance = resolve(path)
		if instance then
			instance:Destroy()
		end
	end
	fs.writeFile(TargetPath, roblox.serializePlace(Place))
	print(serde.encode("json", { skipped = Skipped }))
end
