--!strict
-- Services
-- Packages
-- Modules
-- Types
local RemoteType = require("@game/ReplicatedStorage/Shared/Type/Remote")
type Remote = RemoteType.Remote
-- Constants
local FOLDER_NAME = "Remotes"
-- every remote of the game, by its name. the server makes them as it starts + the network service of each side is how
-- they're used. one is written with RemoteConstructor (Shared/Constructor/Remote) + the checks of Type
-- (Shared/Util/Package/Type), + cast to what it carries:
--   GetCoins = RemoteConstructor.newClientFunction("GetCoins", Type.none, Type.number, RemoteConstructor.REQUEST_LIMIT) :: RemoteType.ClientFunction<number, nil>,
--   SetReady = RemoteConstructor.newClientEvent("SetReady", Type.boolean, RemoteConstructor.INPUT_LIMIT) :: RemoteType.ClientEvent<boolean>,
--   CoinsChanged = RemoteConstructor.newServerEvent("CoinsChanged", Type.number) :: RemoteType.ServerEvent<number>,
local REMOTES = table.freeze({})
-- Variables
-- References
-- Private Functions
-- Class
local Module = {}

Module.FOLDER_NAME = FOLDER_NAME
Module.REMOTES = REMOTES

Module.list = function(): { Remote }
	local remotes: { Remote } = {}
	for name, remote in REMOTES :: { [string]: any } do
		assert(remote.Name == name, `the remote "{name}" is named "{remote.Name}"`)
		table.insert(remotes, remote)
	end
	table.sort(remotes, function(a: Remote, b: Remote): boolean
		return a.Name < b.Name
	end)
	return table.freeze(remotes)
end

return Module
