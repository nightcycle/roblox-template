--!strict
-- has a copy of a place read its pictures from asset/ in place of roblox, which hands them to nobody who isn't signed
-- in: every upload that has a file in the repo is named by that file. sounds + animations keep their ids, the engine
-- takes no file for those: assets.mjs hands it the ones on the list this writes. it
-- runs this too, always on a copy: a place with paths of this machine in it is of no use to anybody else
--   lune run scripts/cloud/local-assets.lune.luau <the place> <the copy> <the list to write>
-- most meshes + every union are only there as uploads, those are still downloaded. the last line it prints is json: how
-- many pictures were swapped
-- Services
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
-- Constants
local MANIFEST = "asphalt.toml"
local LOCK = "asphalt.lock.toml"
local SCRIPT_CLASSES = { Script = true, LocalScript = true, ModuleScript = true }
-- what shows a picture + the properties it's named by
local SURFACE_MAPS = { "ColorMapContent", "NormalMapContent", "RoughnessMapContent", "MetalnessMapContent" }
-- asphalt names its copies in the folder of studio by the hash of their file
local STUDIO_COPY = 'rbxasset://%.asphalt%-[^/"]+/(%x+)%.%w+'
local PICTURES: { [string]: { string } } = {
	Beam = { "TextureContent" },
	Decal = { "TextureContent" },
	FileMesh = { "TextureContent" },
	ImageButton = { "ImageContent" },
	ImageLabel = { "ImageContent" },
	MaterialVariant = SURFACE_MAPS,
	MeshPart = { "TextureContent" },
	ParticleEmitter = { "TextureContent" },
	Sky = { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "SunTextureId", "MoonTextureId" },
	SpecialMesh = { "TextureContent" },
	SurfaceAppearance = SURFACE_MAPS,
	Texture = { "TextureContent" },
	Trail = { "TextureContent" },
}
-- Variables
local BasePath, TargetPath, ListPath = process.args[1], process.args[2], process.args[3]
assert(BasePath and TargetPath and ListPath, "usage: local-assets.lune.luau <place> <target> <list>")
local Root = string.gsub(string.gsub(process.cwd, "\\", "/"), "/$", "")
local Pictures: { [string]: string } = {}
local Others: { [string]: string } = {}
local Copies: { [string]: string } = {}
local SwapCount = 0
-- Private Functions
local function add(kind: string, id: string, path: string)
	local files = if kind == "Image" then Pictures else Others
	if not files[id] and fs.isFile(path) then
		files[id] = `{Root}/{path}`
	end
end

local function toUri(path: string): string
	-- a path of windows starts at its drive, the uri has a slash before it
	return "file://"
		.. (if string.sub(path, 1, 1) == "/" then "" else "/")
		.. string.gsub(path, "[ %%]", { [" "] = "%20", ["%"] = "%25" })
end

local function swap(id: string): string?
	local path = Pictures[id]
	if not path then
		return nil
	end
	SwapCount += 1
	return toUri(path)
end

-- a sound has to go by an id, the engine takes no file for one
local function swapCopy(hash: string): string?
	local uri = Copies[hash]
	if uri then
		SwapCount += 1
	end
	return uri
end

local function addCopies(folder: string, uploads: { [string]: any })
	for _, name in fs.readDir(folder) do
		local path = `{folder}/{name}`
		if fs.isDir(path) then
			addCopies(path, uploads)
		elseif string.match(name, "%.png$") then
			Copies[serde.hash("blake3", fs.readFile(path))] = toUri(`{Root}/{path}`)
		elseif string.match(name, "%.ogg$") then
			local hash = serde.hash("blake3", fs.readFile(path))
			local upload = uploads[hash]
			if upload then
				local id = string.format("%.0f", upload.asset_id)
				Copies[hash] = `rbxassetid://{id}`
				Others[id] = `{Root}/{path}`
			end
		end
	end
end

local function swapProperty(instance: any, property: string)
	-- one the file doesn't have is an error or nothing
	local isRead, value = pcall(function()
		return instance[property]
	end)
	if not isRead or value == nil then
		return
	end
	local uri = if type(value) == "string" then value else value.Uri
	local id = uri
		and (
			string.match(uri, "^rbxassetid://(%d+)$")
			or string.match(uri, "^https?://www%.roblox%.com/asset/%?id=(%d+)$")
		)
	local file = id and swap(id)
	if file then
		instance[property] = if type(value) == "string" then file else (roblox :: any).Content.fromUri(file)
	end
end
-- Class
do
	for kind, input in (serde.decode("toml", fs.readFile(MANIFEST)) :: any).inputs do
		-- a key of the table goes on from the folder the path spells out: asset/image/{core,city}/** is asset/image/
		local folder = string.match(input.path, "^[^{*]*") :: string
		for name, upload in input.web or {} do
			add(kind, string.format("%.0f", upload.id), folder .. name)
		end
	end

	-- there's no lock until the first asset is uploaded, + no inputs in one that holds none
	local lock = if fs.isFile(LOCK) then serde.decode("toml", fs.readFile(LOCK)) :: any else {}
	local uploads = (lock.inputs or {}).Audio or {}
	for _, folder in { "asset/image", "asset/audio" } do
		if fs.isDir(folder) then
			addCopies(folder, uploads)
		end
	end

	local place: any = roblox.deserializePlace(fs.readFile(BasePath))
	for _, instance in place:GetDescendants() do
		if SCRIPT_CLASSES[instance.ClassName] then
			local source = instance.Source
			local swapped = string.gsub(string.gsub(source, "rbxassetid://(%d+)", swap), STUDIO_COPY, swapCopy)
			if swapped ~= source then
				instance.Source = swapped
			end
		end
		for _, property in PICTURES[instance.ClassName] or {} do
			swapProperty(instance, property)
		end
	end
	fs.writeFile(TargetPath, roblox.serializePlace(place))
	fs.writeFile(ListPath, serde.encode("json", Others))
	print(serde.encode("json", { swapped = SwapCount }))
end
