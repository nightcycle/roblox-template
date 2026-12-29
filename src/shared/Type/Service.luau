--!strict
--!native
-- Services
-- Packages
local ServiceLocker = require("@game/ReplicatedStorage/Packages/ServiceLocker")
-- Modules
local Type = require("@game/ReplicatedStorage/Shared/Util/Package/Type")
-- Components
-- Hooks
-- Types
local Types = {}

-- one of the services a side starts
export type Entry = {
	Name: string, -- of its module
	IsFeatured: boolean?, -- false leaves it out of the build that says so, its module is never required then
	Load: () -> ServiceLocker.InitializationInterface, -- yields
}
Types.Entry = Type.strictInterface({
	Name = Type.string,
	IsFeatured = Type.optional(Type.boolean),
	Load = Type.callback,
})

return Types
