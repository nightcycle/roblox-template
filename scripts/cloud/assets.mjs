// the uploads a place names, read from asset/ wherever the repo has the file of one: roblox hands most of the game's
// own to nobody who isn't signed in
import { execFile } from "node:child_process";
import { copyFile, mkdir, readFile, stat } from "node:fs/promises";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { CLOUD_DIR, REPO, findTool, spawnProblem, toolEnv } from "./tools.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
// what r-interface downloads for these plays is kept here, apart from the cache it has for everything else
const STATE = path.join(CLOUD_DIR, "state");

// the engine looks for a sound or an animation in here by its id before it downloads one: that's how r-engine 0.39 lays
// out its state folder, a newer one may do it differently
async function keep(files) {
	const folders = { ".ogg": path.join(STATE, "sounds"), ".rbxm": path.join(STATE, "animations") };
	await Promise.all(Object.values(folders).map((folder) => mkdir(folder, { recursive: true })));
	for (const [id, file] of Object.entries(files)) {
		const kind = path.extname(file);
		const target = path.join(folders[kind], kind === ".rbxm" ? `${id}.rbxm` : id);
		const [from, to] = await Promise.all([stat(file), stat(target).catch(() => undefined)]);
		if (to?.size !== from.size || to.mtimeMs < from.mtimeMs) await copyFile(file, target);
	}
}

// r-interface asks roblox itself, never through the proxy a cloud session has for everything else. where it can't get
// through it's told so up front: it'd wait for every single asset otherwise. --offline would be told of more than that,
// a play has no animations at all with it
let isReachable;
function canDownload() {
	isReachable ??= new Promise((resolve) => {
		const socket = net.connect({ host: "assetdelivery.roblox.com", port: 443, timeout: 3000 });
		const answer = (value) => () => {
			socket.destroy();
			resolve(value);
		};
		socket.on("connect", answer(true)).on("timeout", answer(false)).on("error", answer(false));
	});
	return isReachable;
}

const CUT_OFF = {
	R_INTERFACE_REPLAY_STORE_ONLY: "1",
	R_ENGINE_ASSET_WORKER: process.execPath,
	R_ENGINE_ASSET_WORKER_ARGS: `'${path.join(HERE, "no-downloads.mjs")}'`,
};

// a copy of the place in the folder, with its pictures named by file, + its sounds + animations where the engine finds
// them. place itself stays as it is
export async function useLocalAssets(place, folder) {
	const file = path.join(folder, `${path.basename(place, ".rbxl")}-local.rbxl`);
	const list = path.join(folder, "local-assets.json");
	await promisify(execFile)(findTool("lune"), ["run", path.join(HERE, "local-assets.lune.luau"), path.resolve(place), file, list], {
		cwd: REPO,
		env: toolEnv(),
		windowsHide: true,
	}).catch((error) => {
		throw new Error(`the pictures couldn't be read from asset/: ${error.stderr || spawnProblem("lune", error).message}`);
	});
	await keep(JSON.parse(await readFile(list, "utf8")));
	const isCutOff = !(await canDownload());
	return { file, isCutOff, env: { R_INTERFACE_STATE_DIR: STATE, ...(isCutOff ? CUT_OFF : {}) } };
}
