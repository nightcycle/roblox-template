// a place that's played by r-interface with no window: the game's server + one client in one process. time only passes
// in it when a frame is asked for
import { spawn } from "node:child_process";
import readline from "node:readline";
import { PLAYER, REPO, end, findTool, spawnProblem, toolEnv } from "./tools.mjs";

const REPLY = "@@R-INTERFACE ";
export const FPS = 60;
const MAX_LINES = 20000;
// a chunk of frames is short enough for an eval that ended to be answered soon after
const CHUNK_FRAMES = 6;

export class Play {
	lines = [];
	dropped = 0;
	time = 0;
	leftOut = new Set();
	closed = null;
	#waiting = [];
	#evals = new Map();
	#stderr = "";

	// env is what useLocalAssets answers, for a play whose looks matter. one that's offline loads no upload + no animation
	static async open(place, { out, viewport = "1280x720", env = {}, isOffline = false }) {
		const play = new Play();
		play.child = spawn(
			findTool("r-interface"),
			[
				...["play", place, "--headless", "--fps", String(FPS), "--viewport", viewport],
				...["--out", out, "--client-profile", JSON.stringify(PLAYER)],
				...(isOffline ? ["--offline"] : []),
			],
			{ stdio: ["pipe", "pipe", "pipe"], cwd: REPO, env: toolEnv(env), windowsHide: true },
		);
		const ready = new Promise((resolve, reject) => play.#waiting.push({ resolve, reject }));
		play.child.on("error", (error) => play.#end(spawnProblem("r-interface", error)));
		play.child.on("exit", (code) => play.#end(new Error(`r-interface ended (${code}): ${play.#stderr.trim().slice(-600)}`)));
		play.child.stdin.on("error", () => {});
		readline.createInterface({ input: play.child.stdout }).on("line", (line) => play.#read(line));
		readline.createInterface({ input: play.child.stderr }).on("line", (line) => {
			const left = /(?:asset left out of the world|image left out of the GUI): (.*)$/.exec(line);
			if (left) play.leftOut.add(left[1]);
			else play.#stderr = `${play.#stderr}${line}\n`.slice(-4000);
		});
		await ready;
		return play;
	}

	#end(error) {
		this.closed ??= error;
		for (const { reject } of this.#waiting.splice(0)) reject(this.closed);
	}

	#read(line) {
		if (!line.startsWith(REPLY)) return;
		const reply = JSON.parse(line.slice(REPLY.length));
		if (typeof reply.time === "number") this.time = reply.time;
		this.lines.push(...(reply.output?.lines ?? []));
		this.dropped += reply.output?.skipped ?? 0;
		if (this.lines.length > MAX_LINES) this.dropped += this.lines.splice(0, this.lines.length - MAX_LINES).length;
		for (const result of reply.evals ?? []) this.#evals.set(result.id, result);
		const next = this.#waiting.shift();
		if (reply.type === "error") next?.reject(new Error(reply.message));
		else next?.resolve(reply);
	}

	send(command) {
		if (this.closed) return Promise.reject(this.closed);
		return new Promise((resolve, reject) => {
			this.#waiting.push({ resolve, reject });
			this.child.stdin.write(`${JSON.stringify(command)}\n`);
		});
	}

	async step(seconds, events = []) {
		let frames = Math.max(1, Math.round(seconds * FPS));
		while (frames > 0) {
			const count = Math.min(frames, FPS);
			await this.send({ cmd: "step", frames: count, events });
			events = [];
			frames -= count;
		}
	}

	// code that yields is stepped on until it's through. timeout is in seconds of the game + of the clock on the wall
	async eval(side, source, timeout = 300) {
		let reply = await this.send({ cmd: "eval", side, source });
		if (reply.status === "yielded") {
			const { id } = reply;
			const gameDeadline = this.time + timeout;
			const wallDeadline = Date.now() + timeout * 1000;
			while (!this.#evals.has(id)) {
				if (this.time >= gameDeadline || Date.now() >= wallDeadline) {
					throw new Error(`the code was still waiting after ${timeout} s, it goes on in the background`);
				}
				await this.send({ cmd: "step", frames: CHUNK_FRAMES });
			}
			reply = this.#evals.get(id);
			this.#evals.delete(id);
		}
		if (reply.status !== "ok") throw new Error([reply.message, reply.trace].filter(Boolean).join("\n"));
		return reply.values ?? [];
	}

	close() {
		this.closed ??= new Error("the play was stopped");
		this.child.stdin.end(`${JSON.stringify({ cmd: "quit" })}\n`);
		return end(this.child);
	}
}
