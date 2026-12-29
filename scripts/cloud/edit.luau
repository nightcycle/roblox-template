--!strict
-- the inside of edit.mjs: r-engine runs it as the harness of an edit datamodel, at the identity of a plugin. it asks
-- for a job, does it, answers + asks for the next. between two jobs the engine stands still
-- Services
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local LogService = game:GetService("LogService")
local ReflectionService = game:GetService("ReflectionService")
-- Types
type Context = { HostCall: ((request: string) -> string)? }
type Origin = { Parent: Instance?, Name: string, ClassName: string, Nth: number, Tags: { string } }
type Encoded = { [string]: any }
-- Constants
-- a place file holds these under another name, so the reflection of the engine says they aren't saved
local SAVED_ELSEWHERE: { [string]: boolean } = {}
for _, name in
	{
		"Color",
		"Size",
		"Shape",
		"MeshId",
		"TextureID",
		"TextureId",
		"Image",
		"SoundId",
		"Texture",
		"MaterialVariant",
		"CollisionFidelity",
		"FluidFidelity",
		"WorldPivot",
		"Health",
		"Part0",
		"Part1",
		"SkyboxBk",
		"SkyboxDn",
		"SkyboxFt",
		"SkyboxLf",
		"SkyboxRt",
		"SkyboxUp",
		"SunTextureId",
		"MoonTextureId",
	}
do
	SAVED_ELSEWHERE[name] = true
end
-- what no script can read back, so a new one of these comes out empty
local OPAQUE_CLASSES = { "PartOperation", "Terrain" }
-- a file leaves out a service with nothing in it, studio has these by name all the same
local SERVICES = {
	"Lighting",
	"MaterialService",
	"ReplicatedFirst",
	"ReplicatedStorage",
	"ServerScriptService",
	"ServerStorage",
	"SoundService",
	"StarterGui",
	"StarterPack",
	"StarterPlayer",
	"Teams",
	"TextChatService",
}
local SCRIPT_CLASSES: { [string]: boolean } = { Script = true, LocalScript = true, ModuleScript = true }
local MESSAGE_KINDS = {
	[Enum.MessageType.MessageOutput] = "print",
	[Enum.MessageType.MessageInfo] = "info",
	[Enum.MessageType.MessageWarning] = "warn",
	[Enum.MessageType.MessageError] = "error",
}
-- Variables
-- the place as it was opened, by where each instance sat: that's how the file's own instances are found again
local Origins: { [Instance]: Origin } = {}
local OriginList: { Instance } = {}
local Dirty: { [Instance]: { [string]: boolean } } = {}
local HasDirtyAttributes: { [Instance]: boolean } = {}
local Lines: { { kind: string, message: string } } = {}
local SavedProperties: { [string]: { string } } = {}
-- Private Functions
local function markDirty(instance: Instance, property: string)
	local properties = Dirty[instance]
	if not properties then
		properties = {}
		Dirty[instance] = properties
	end
	properties[property] = true
end

local function getSavedProperties(className: string): { string }
	local known = SavedProperties[className]
	if known then
		return known
	end
	local names = {}
	for _, property in (ReflectionService :: any):GetPropertiesOfClass(className) do
		if property.Name ~= "Parent" and (property.Serialized or SAVED_ELSEWHERE[property.Name]) then
			table.insert(names, property.Name)
		end
	end
	-- no script of a game may read a source, so the reflection keeps quiet about it
	if SCRIPT_CLASSES[className] and not table.find(names, "Source") then
		table.insert(names, "Source")
	end
	SavedProperties[className] = names
	return names
end

local function track(instance: Instance, parent: Instance?, nth: number)
	Origins[instance] = {
		Parent = parent,
		Name = instance.Name,
		ClassName = instance.ClassName,
		Nth = nth,
		Tags = CollectionService:GetTags(instance),
	}
	table.insert(OriginList, instance)
	-- the Changed of a value object passes its value, not the name of what changed
	if instance:IsA("ValueBase") then
		for _, name in { "Name", "Value" } do
			(instance :: any):GetPropertyChangedSignal(name):Connect(function()
				markDirty(instance, name)
			end)
		end
	else
		(instance :: any).Changed:Connect(function(property: string)
			markDirty(instance, property)
		end)
	end
	instance.AttributeChanged:Connect(function()
		HasDirtyAttributes[instance] = true
	end)
end

-- two children of one name + class are told apart by which comes first, the file has them in the same order
local function trackChildren(parent: Instance)
	local counts: { [string]: number } = {}
	for _, child in parent:GetChildren() do
		local key = `{child.ClassName}/{child.Name}`
		local nth = (counts[key] or 0) + 1
		counts[key] = nth
		if pcall(track, child, if parent == game then nil else parent, nth) then
			trackChildren(child)
		end
	end
end

-- from the service down
local function getOriginPath(instance: Instance): { { any } }
	local path = {}
	local current: Instance? = instance
	while current do
		local origin = Origins[current]
		table.insert(path, 1, { origin.Name, origin.ClassName, origin.Nth })
		current = origin.Parent
	end
	return path
end

local function flatten(...: number): { any }
	local list: { any } = { ... }
	for index, value in list do
		-- json has no word for these
		if value ~= value or math.abs(value) == math.huge then
			list[index] = tostring(value)
		end
	end
	return list
end

local function encode(value: any, getRef: (instance: Instance) -> Encoded?): Encoded?
	local kind = typeof(value)
	if kind == "string" then
		-- the source of a script is utf-8, other text needn't be
		return if utf8.len(value) then { t = "string", v = value } else nil
	elseif kind == "boolean" then
		return { t = kind, v = value }
	elseif kind == "number" then
		return { t = kind, v = flatten(value) }
	elseif kind == "EnumItem" then
		return { t = kind, v = { tostring(value.EnumType), value.Name } }
	elseif kind == "Instance" then
		return getRef(value)
	elseif kind == "Vector3" then
		return { t = kind, v = flatten(value.X, value.Y, value.Z) }
	elseif kind == "Vector2" then
		return { t = kind, v = flatten(value.X, value.Y) }
	elseif kind == "CFrame" then
		return { t = kind, v = flatten(value:GetComponents()) }
	elseif kind == "Color3" then
		return { t = kind, v = flatten(value.R, value.G, value.B) }
	elseif kind == "BrickColor" then
		return { t = kind, v = value.Number }
	elseif kind == "UDim" then
		return { t = kind, v = flatten(value.Scale, value.Offset) }
	elseif kind == "UDim2" then
		return { t = kind, v = flatten(value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset) }
	elseif kind == "Rect" then
		return { t = kind, v = flatten(value.Min.X, value.Min.Y, value.Max.X, value.Max.Y) }
	elseif kind == "NumberRange" then
		return { t = kind, v = flatten(value.Min, value.Max) }
	elseif kind == "NumberSequence" then
		local points = {}
		for _, point in value.Keypoints do
			table.insert(points, flatten(point.Time, point.Value, point.Envelope))
		end
		return { t = kind, v = points }
	elseif kind == "ColorSequence" then
		local points = {}
		for _, point in value.Keypoints do
			table.insert(points, flatten(point.Time, point.Value.R, point.Value.G, point.Value.B))
		end
		return { t = kind, v = points }
	elseif kind == "PhysicalProperties" then
		return {
			t = kind,
			v = flatten(value.Density, value.Friction, value.Elasticity, value.FrictionWeight, value.ElasticityWeight),
		}
	elseif kind == "Font" then
		return { t = kind, v = { value.Family, value.Weight.Name, value.Style.Name } }
	elseif kind == "nil" then
		return { t = "nil" }
	end
	return nil
end

local function buildPatch(): Encoded
	local skipped: { string } = {}
	local newInstances: { Instance } = {}
	local newIndices: { [Instance]: number } = {}
	for _, service in game:GetChildren() do
		-- a service the place didn't have open has nothing of its own to write, only what's in it
		for _, instance in service:GetDescendants() do
			if not Origins[instance] and not newIndices[instance] then
				table.insert(newInstances, instance)
				newIndices[instance] = #newInstances
			end
		end
	end
	local function getRef(instance: Instance): Encoded?
		if newIndices[instance] then
			return { t = "new", v = newIndices[instance] }
		elseif Origins[instance] and instance:IsDescendantOf(game) then
			return { t = "origin", v = getOriginPath(instance) }
		elseif instance.Parent == game then
			return { t = "origin", v = { { instance.Name, instance.ClassName, 1 } } }
		end
		return nil
	end
	local function encodeAttributes(instance: Instance): { [string]: Encoded }
		local attributes = {}
		for name, value in instance:GetAttributes() do
			local encoded = encode(value, getRef)
			if encoded then
				attributes[name] = encoded
			else
				table.insert(skipped, `{instance:GetFullName()}: the attribute {name}`)
			end
		end
		return attributes
	end

	local added = {}
	for _, instance in newInstances do
		local properties: { [string]: Encoded } = {}
		local isMade, default = pcall(Instance.new, instance.ClassName :: any)
		for _, name in getSavedProperties(instance.ClassName) do
			local isRead, value = pcall(function()
				return (instance :: any)[name]
			end)
			local isDefault = isMade
				and select(
						2,
						pcall(function()
							return (default :: any)[name] == value
						end)
					)
					== true
			if isRead and not isDefault then
				-- a value no place can be told of from here is one nobody set: content + security objects
				properties[name] = encode(value, getRef) :: any
			end
		end
		for _, className in OPAQUE_CLASSES do
			if instance:IsA(className) then
				table.insert(skipped, `{instance:GetFullName()}: the shape of a new {instance.ClassName}`)
			end
		end
		table.insert(added, {
			className = instance.ClassName,
			parent = getRef(instance.Parent :: Instance),
			properties = properties,
			attributes = encodeAttributes(instance),
			tags = CollectionService:GetTags(instance),
		})
	end

	local removed, changed = {}, {}
	for _, instance in OriginList do
		local origin = Origins[instance]
		if not instance:IsDescendantOf(game) then
			-- what sat in something that's gone as well goes with it
			if not origin.Parent or origin.Parent:IsDescendantOf(game) then
				table.insert(removed, getOriginPath(instance))
			end
			continue
		end
		local entry: Encoded = { path = getOriginPath(instance) }
		local isChanged = false
		if origin.Parent and instance.Parent ~= origin.Parent then
			entry.parent = getRef(instance.Parent :: Instance)
			isChanged = true
		end
		if Dirty[instance] then
			local properties: { [string]: Encoded } = {}
			for _, name in getSavedProperties(instance.ClassName) do
				if not Dirty[instance][name] then
					continue
				end
				local isRead, value = pcall(function()
					return (instance :: any)[name]
				end)
				local encoded = if isRead then encode(value, getRef) else nil
				if encoded then
					properties[name] = encoded
				else
					table.insert(skipped, `{instance:GetFullName()}.{name}`)
				end
			end
			if next(properties) then
				entry.properties = properties
				isChanged = true
			end
		end
		if HasDirtyAttributes[instance] then
			entry.attributes = encodeAttributes(instance)
			entry.hasAttributes = true
			isChanged = true
		end
		local tags = CollectionService:GetTags(instance)
		local isTagged = #tags ~= #origin.Tags
		for _, tag in tags do
			isTagged = isTagged or table.find(origin.Tags, tag) == nil
		end
		if isTagged then
			entry.tags = tags
			entry.priorTags = origin.Tags
			isChanged = true
		end
		if isChanged then
			table.insert(changed, entry)
		end
	end
	return {
		isChanged = #added + #removed + #changed > 0,
		added = added,
		removed = removed,
		changed = changed,
		skipped = skipped,
	}
end

-- what comes back of a piece of code as plain data
local function toPlain(value: any, depth: number): any
	local kind = typeof(value)
	if kind == "table" then
		if depth > 12 then
			return "..."
		end
		local plain: { [any]: any } = {}
		local isList = #value > 0 or next(value) == nil
		for key, item in value do
			plain[if isList and type(key) == "number" then key else tostring(key)] = toPlain(item, depth + 1)
		end
		return plain
	elseif kind == "Instance" then
		return value:GetFullName()
	elseif kind == "number" then
		return if value ~= value or math.abs(value) == math.huge then tostring(value) else value
	elseif kind == "string" or kind == "boolean" or kind == "nil" then
		return value
	end
	return tostring(value)
end

local function runCode(source: string): Encoded
	-- there's no loadstring here, but a plugin may write a module + require it
	local module = Instance.new("ModuleScript")
	module.Name = "execute_luau"
	module.Source = `return function(...) {source}\nend`
	local isLoaded, chunk = pcall(require :: any, module)
	if not isLoaded then
		-- the reason is in the output, which has its lines by the end of the frame
		task.wait()
		local reasons = {}
		for _, line in Lines do
			if line.kind == "error" then
				table.insert(reasons, line.message)
			end
		end
		return { error = `the code didn't load: {if #reasons > 0 then table.concat(reasons, "\n") else chunk}` }
	end
	local problem: string? = nil
	local results = table.pack(xpcall(chunk :: any, function(err)
		problem = `{if typeof(err) == "Instance" then err:GetFullName() else tostring(err)}\n{debug.traceback(nil, 2)}`
	end))
	if not results[1] then
		return { error = problem or "it threw nothing" }
	end
	local values = {}
	for index = 2, results.n do
		-- a value of nil would end the list early
		values[index - 1] = { v = toPlain(results[index], 0) }
	end
	return { values = values, count = results.n - 1 }
end
-- Class
return function(context: Context)
	local hostCall = assert(context.HostCall, "edit.mjs starts this, there's no host to ask")
	LogService.MessageOut:Connect(function(message: string, messageType: Enum.MessageType)
		table.insert(Lines, { kind = MESSAGE_KINDS[messageType] or "print", message = message })
	end)
	for _, name in SERVICES do
		pcall(game.GetService, game, name)
	end
	trackChildren(game)
	-- what the engine itself still does to a place it just opened isn't an edit
	task.wait()
	table.clear(Dirty)
	table.clear(HasDirtyAttributes)

	local answer: Encoded = {}
	while true do
		answer.lines = Lines
		local isEncoded, text = pcall(HttpService.JSONEncode, HttpService, answer)
		if not isEncoded then
			text = HttpService:JSONEncode({ error = `the answer can't be written as json: {text}`, lines = Lines })
		end
		Lines = {}
		local job = HttpService:JSONDecode(hostCall(text))
		if job.kind == "patch" then
			local isBuilt, patch = xpcall(buildPatch, debug.traceback)
			answer = if isBuilt then { patch = patch } else { error = `the edits can't be read: {patch}` }
		else
			answer = runCode(job.source)
		end
		-- the signals of what it changed + the lines it printed come in with the end of the frame
		task.wait()
	end
end
