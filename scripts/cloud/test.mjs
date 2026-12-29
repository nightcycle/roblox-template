// runs the specs of the game with no roblox studio: builds a place with TESTS_ENABLED + has r-interface boot it, which
// runs every spec before the server starts. exits with 0 only where each place passed all of them + came up after
//
//   node scripts/cloud/test.mjs                       every place of deploy.yml, as the working tree has them
//   node scripts/cloud/test.mjs game game/lobby       only these, a universe on its own is its root
//   node scripts/cloud/test.mjs --source HEAD game    a commit in place of the working tree
//
// nothing in the repo is written: build-place.sh builds in a copy, in the temp folder of the machine
import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { Play } from "./play.mjs";
import { REPO, toolEnv } from "./tools.mjs";

const BUILD = path.join(REPO, ".claude/skills/studio-check/scripts/build-place.sh");
const WALL_SECONDS = 540;

// "game/root" for every place of deploy.yml, by how far its lines are indented
function listPlaces() {
	const places = [];
	let universe;
	for (const line of readFileSync(path.join(REPO, "deploy.yml"), "utf8").split(/\r?\n/)) {
		universe = /^ {2}([\w-]+):/.exec(line)?.[1] ?? universe;
		const place = /^ {6}([\w-]+): *(#.*)?$/.exec(line)?.[1];
		if (universe && place) places.push(`${universe}/${place}`);
	}
	return places;
}

const PLACES = listPlaces();
const args = process.argv.slice(2);
let source = "WORK";
const names = [];
while (args.length > 0) {
	const arg = args.shift();
	if (arg === "--source") source = args.shift();
	else if (PLACES.includes(arg.includes("/") ? arg : `${arg}/root`)) names.push(arg);
	else {
		console.error(`"${arg}" isn't a place of deploy.yml, these are: ${PLACES.join(", ")}`);
		process.exit(2);
	}
}
if (names.length === 0) names.push(...PLACES);

// git bash takes a path of windows as long as its slashes lean forward
const slashes = (file) => file.replaceAll("\\", "/");

function build(universe, place, folder) {
	const file = path.join(folder, `${universe}-${place}.rbxl`);
	return new Promise((resolve, reject) => {
		const child = spawn(
			"sh",
			[slashes(BUILD), source, slashes(path.join(folder, "snap")), slashes(file), universe, place, "TESTS_ENABLED=true"],
			{ cwd: REPO, env: toolEnv(), windowsHide: true },
		);
		let output = "";
		child.stdout.on("data", (data) => (output += data));
		child.stderr.on("data", (data) => (output += data));
		child.on("error", reject);
		child.on("exit", (code) => (code === 0 ? resolve(file) : reject(new Error(`the build failed (${code}):\n${output.trim().slice(-2000)}`))));
	});
}

async function test(name) {
	const [universe, place = "root"] = name.split("/");
	const startedAt = Date.now();
	const folder = path.join(tmpdir(), "roblox-template-test", `${universe}-${place}`);
	const play = await Play.open(await build(universe, place, folder), { out: path.join(folder, "out"), isOffline: true });
	try {
		const isUp = () => play.lines.some(({ side, message }) => side === "server" && message.startsWith("[boot] server ok"));
		const isOver = () => Date.now() - startedAt > WALL_SECONDS * 1000;
		while (!isUp() && !isOver()) await play.step(2);
		const messages = play.lines.filter(({ side }) => side === "server").map(({ message }) => message);
		const [, passed, failed] = messages.map((message) => /^\[test\] (\d+) passed, (\d+) failed$/.exec(message)).find(Boolean) ?? [];
		const problems = messages.filter((message) => message.startsWith("[test]") && !/^\[test\] \d+ passed/.test(message));
		if (passed === undefined) problems.push(`the specs never came to an end, ${play.time.toFixed(0)} s into the game`);
		else if (passed === "0") problems.push("no spec was run");
		if (!isUp()) problems.push("the server never came up");
		if (problems.length > 0) problems.push(...play.lines.filter(({ kind, side }) => kind === "error" && side === "server").slice(-10).map(({ message }) => message));
		return { name, isOk: failed === "0" && problems.length === 0, passed: passed ?? "?", failed: failed ?? "?", problems, seconds: (Date.now() - startedAt) / 1000 };
	} finally {
		await play.close();
	}
}

const results = await Promise.all(names.map((name) => test(name).catch((error) => ({ name, isOk: false, passed: "?", failed: "?", problems: [error.message], seconds: 0 }))));
for (const { name, isOk, passed, failed, problems, seconds } of results) {
	console.log(`${isOk ? "ok  " : "FAIL"} ${name}: ${passed} passed, ${failed} failed (${seconds.toFixed(0)} s)`);
	for (const problem of problems) console.log(`     ${problem.replaceAll("\n", "\n     ")}`);
}
process.exit(results.every(({ isOk }) => isOk) ? 0 : 1);
