--!strict
-- the checks of Packages/Type with types. it comes without any, + what the type check makes of its code by itself doesn't
-- hold for how it's used: a check that says true + nothing else counts there as one that lacks its message, + one that
-- takes a list of anything as one that only takes some lists. what isn't used yet isn't in Library: add it there
-- Packages
local Type = require("@game/ReplicatedStorage/Packages/Type")
-- Types
-- whether a value is what it should be, + what's wrong with it if it isn't
export type Check = (value: any) -> (boolean, string?)
export type Library = {
	any: Check,
	boolean: Check,
	buffer: Check,
	callback: Check,
	integer: Check,
	none: Check,
	number: Check,
	string: Check,
	table: Check,
	Vector3: Check,
	array: (check: Check) -> Check,
	interface: (shape: { [string]: Check }) -> Check,
	intersection: (...Check) -> Check,
	literal: (...any) -> Check,
	map: (key: Check, value: Check) -> Check,
	numberConstrained: (min: number, max: number) -> Check,
	numberMin: (min: number) -> Check,
	optional: (check: Check) -> Check,
	strictArray: (...Check) -> Check,
	strictInterface: (shape: { [string]: Check }) -> Check,
	union: (...Check) -> Check,
	valueOf: (values: { [any]: any }) -> Check,
}
-- Class
return (Type :: any) :: Library
