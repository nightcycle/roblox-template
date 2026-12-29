--!strict
--!native
-- Services
-- Packages
-- Modules
-- Components
-- Hooks
-- Types
local Types = {}

export type Validator = (value: unknown) -> (boolean, string?)
export type Kind = "Event" | "Function"
export type Direction = "ClientToServer" | "ServerToClient"
-- a player gets Count calls of a remote within Duration seconds, the server drops whatever is over it
export type RateLimit = {
	Count: number,
	Duration: number,
}
export type Remote = {
	Name: string,
	Kind: Kind,
	Direction: Direction,
	Argument: Validator, -- a remote carries one value, or nil when there's nothing to say
	Returns: Validator?, -- checks the Result a function answers with
	RateLimit: RateLimit?, -- every remote a client calls has one
	IsExclusive: boolean?, -- a function that turns a player down while an earlier call of theirs is being answered
}
-- _Signature is never set, it only carries the types
export type ClientEvent<T> = {
	Name: string,
	Kind: "Event",
	Direction: "ClientToServer",
	Argument: Validator,
	RateLimit: RateLimit,
	_Signature: (T) -> (),
}
export type ServerEvent<T> = {
	Name: string,
	Kind: "Event",
	Direction: "ServerToClient",
	Argument: Validator,
	_Signature: (T) -> (),
}
export type ClientFunction<V, T> = {
	Name: string,
	Kind: "Function",
	Direction: "ClientToServer",
	Argument: Validator,
	Returns: Validator,
	RateLimit: RateLimit,
	IsExclusive: boolean,
	_Signature: (V, T) -> (),
}

return Types
