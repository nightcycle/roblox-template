// where the tools are + what they're run with: the ones setup.sh fetched come first, then whatever rokit has on the PATH
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
export const CLOUD_DIR = process.env.CLOUD_TOOLS_DIR || path.join(homedir(), ".cache", "roblox-template");
const BIN = path.join(CLOUD_DIR, "bin");
const CONTENT = path.join(CLOUD_DIR, "studio", "content");

// who plays. never user 1, r-interface's own default: the specs take that id for somebody who isn't in the server.
// too large to be anybody's
export const PLAYER = { identity: { name: "Player1", userId: 999999999999 } };

// what rokit puts on the PATH only starts the program + outlives it badly: the program itself is in rokit's storage
function findInRokit(name) {
	const [, owner, version] = new RegExp(`^${name} *= *"([^/"]+)/[^@"]+@([^"]+)"`, "m").exec(readFileSync(path.join(REPO, "rokit.toml"), "utf8")) ?? [];
	if (!owner) return undefined;
	const folder = path.join(homedir(), ".rokit", "tool-storage", owner.toLowerCase(), name, version);
	return [path.join(folder, name), path.join(folder, `${name}.exe`)].find((file) => existsSync(file));
}

export function findTool(name) {
	const fetched = path.join(BIN, name);
	return existsSync(fetched) ? fetched : (findInRokit(name) ?? name);
}

export function toolEnv(extra = {}) {
	const env = { ...process.env, ...extra };
	const key = Object.keys(env).find((name) => name.toUpperCase() === "PATH") ?? "PATH";
	env[key] = `${BIN}${path.delimiter}${env[key] ?? ""}`;
	if (existsSync(CONTENT)) {
		env.R_INTERFACE_ROBLOX_CONTENT ??= CONTENT;
		env.R_OBJECT_ROBLOX_CONTENT ??= CONTENT;
	}
	return env;
}

export function stop(child) {
	if (child?.pid && child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
}

// waits for a tool that was told to quit, for as long as that should take
export async function end(child) {
	if (!child?.pid || child.exitCode !== null || child.signalCode !== null) return;
	const isGone = await new Promise((resolve) => {
		const timer = setTimeout(() => resolve(false), 5000);
		child.once("exit", () => {
			clearTimeout(timer);
			resolve(true);
		});
	});
	if (!isGone) stop(child);
}

export function spawnProblem(name, error) {
	if (error.code !== "ENOENT") return new Error(`${name}: ${error.message}`);
	return new Error(`${name} isn't installed: \`sh scripts/cloud/setup.sh\` in a cloud session, \`rokit install\` elsewhere`);
}
