--!strict
-- Services
-- Packages
-- Modules
local Type = require("@game/ReplicatedStorage/Shared/Util/Package/Type")
-- Types
local RemoteType = require("@game/ReplicatedStorage/Shared/Type/Remote")
type RateLimit = RemoteType.RateLimit
type Validator = RemoteType.Validator
-- Constants
-- Variables
-- References
-- Private Functions
-- how a Result is checked once it crossed a remote
local function isResult(check: Validator): Validator
	local isOk = Type.strictInterface({
		Type = Type.literal("Result"),
		IsOk = Type.literal(true),
		IsErr = Type.literal(false),
		Value = check,
	})
	local isErr = Type.strictInterface({
		Type = Type.literal("Result"),
		IsOk = Type.literal(false),
		IsErr = Type.literal(true),
		Value = Type.string,
	})
	-- picked by hand, a union would swallow why the value inside is bad
	return function(value: unknown): (boolean, string?)
		if type(value) == "table" and (value :: any).IsOk == true then
			return isOk(value)
		end
		return isErr(value)
	end
end
-- Class
-- each answers with any, the definition that calls it says what the remote carries
local Module = {}

-- a button a player can keep pressing
Module.INPUT_LIMIT = table.freeze({ Count = 60, Duration = 10 }) :: RateLimit
-- an answer the server has to work for
Module.REQUEST_LIMIT = table.freeze({ Count = 30, Duration = 10 }) :: RateLimit

-- fired by a client, heard by the server
Module.newClientEvent = function(name: string, argument: Validator, rateLimit: RateLimit): any
	return table.freeze({
		Name = name,
		Kind = "Event",
		Direction = "ClientToServer",
		Argument = argument,
		RateLimit = rateLimit,
	})
end

-- fired by the server, heard by a client
Module.newServerEvent = function(name: string, argument: Validator): any
	return table.freeze({
		Name = name,
		Kind = "Event",
		Direction = "ServerToClient",
		Argument = argument,
	})
end

-- invoked by a client, answered by the server with a Result: returns checks the value of one that's ok
Module.newClientFunction = function(
	name: string,
	argument: Validator,
	returns: Validator,
	rateLimit: RateLimit,
	isExclusive: boolean?
): any
	return table.freeze({
		Name = name,
		Kind = "Function",
		Direction = "ClientToServer",
		Argument = argument,
		Returns = isResult(returns),
		RateLimit = rateLimit,
		IsExclusive = isExclusive == true,
	})
end

return Module
