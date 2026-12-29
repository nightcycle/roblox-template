--!strict
-- Services
-- Packages
local ServiceLocker = require("@game/ReplicatedStorage/Packages/ServiceLocker")
local TableUtil = require("@game/ReplicatedStorage/Packages/TableUtil")
-- Modules
-- Types
local ServiceType = require("@game/ReplicatedStorage/Shared/Type/Service")
type Service = ServiceLocker.InitializationInterface
export type Entry = ServiceType.Entry
-- Constants
-- a service leans on the ones above it, so they start in this order + stop in the reverse one
local ENTRIES: { Entry } = {
	{
		Name = "Network",
		Load = function(): Service
			local service = require("@game/StarterPlayer/StarterPlayerScripts/Client/Service/Network")
			assert(not service.IsInitialized, `the network service is already initialized`)
			return service
		end,
	},
}
TableUtil.deepFreeze(ENTRIES)
-- Variables
-- References
-- Private Functions
-- Class
local Module = {}

do
	local names: { [string]: true } = {}
	for _, entry in ENTRIES do
		assert(ServiceType.Entry(entry))
		-- all of them are in before the first starts, so the second of a pair would go by without a word
		assert(not names[entry.Name], `the "{entry.Name}" service is listed twice`)
		names[entry.Name] = true
	end
end

-- the ones this place runs, in the order they start in
Module.list = function(): { Entry }
	local entries: { Entry } = {}
	for _, entry in ENTRIES do
		if entry.IsFeatured ~= false then
			table.insert(entries, entry)
		end
	end
	return entries
end

return Module
