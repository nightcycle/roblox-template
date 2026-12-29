// the place as it's edited: an edit datamodel r-engine keeps open, fed one job at a time by edit.luau. it can't write a
// place file, so it keeps track of what was changed + save.lune.luau writes that into a copy of the file it opened
import { execFile, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { writeFile } from "node:fs/promises";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { PLAYER, REPO, findTool, spawnProblem, stop, toolEnv } from "./tools.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));

function frame(text) {
	const body = Buffer.from(text, "utf8");
	const head = Buffer.alloc(4);
	head.writeUInt32LE(body.length);
	return Buffer.concat([head, body]);
}

export class Edit {
	lines = [];
	closed = null;
	#pending = null;
	#socket = null;
	#stderr = "";

	// base is this session's own copy of the place, nothing else writes to it
	static async open(base, folder) {
		const edit = new Edit();
		edit.base = base;
		edit.folder = folder;
		const token = randomBytes(24).toString("hex");
		const ready = new Promise((resolve, reject) => {
			edit.#pending = { resolve, reject };
		});
		edit.server = net.createServer((socket) => edit.#connect(socket, token));
		await new Promise((resolve) => edit.server.listen(0, "127.0.0.1", resolve));
		edit.child = spawn(
			findTool("r-engine"),
			[
				...["run", "--harness", path.join(HERE, "edit.luau"), "--snapshot", base],
				...["--mode", "edit", "--run-context", "edit", "--identity", "5"],
				...["--client-profile", JSON.stringify(PLAYER), "--seconds", "1000000", "--max-wall-seconds", "0"],
			],
			{
				stdio: ["ignore", "ignore", "pipe"],
				windowsHide: true,
				cwd: REPO,
				env: toolEnv({ R_ENGINE_HOST_CALL: `127.0.0.1:${edit.server.address().port}`, R_ENGINE_HOST_TOKEN: token }),
			},
		);
		edit.child.stderr.on("data", (data) => (edit.#stderr = `${edit.#stderr}${data}`.slice(-4000)));
		edit.child.on("error", (error) => edit.#end(spawnProblem("r-engine", error)));
		edit.child.on("exit", (code) => edit.#end(new Error(`r-engine ended (${code}): ${edit.#stderr.trim().slice(-600)}`)));
		await ready;
		return edit;
	}

	#end(error) {
		this.closed ??= error;
		this.server.close();
		this.#socket?.destroy();
		this.#pending?.reject(this.closed);
		this.#pending = null;
	}

	#connect(socket, token) {
		let data = Buffer.alloc(0);
		let isTrusted = false;
		socket.on("error", () => {});
		socket.on("data", (chunk) => {
			data = Buffer.concat([data, chunk]);
			while (data.length >= 4 && data.length >= 4 + data.readUInt32LE()) {
				const size = data.readUInt32LE();
				const text = data.toString("utf8", 4, 4 + size);
				data = data.subarray(4 + size);
				if (isTrusted) {
					this.#answer(JSON.parse(text));
				} else if (text === token) {
					isTrusted = true;
					this.#socket = socket;
				} else {
					socket.destroy();
					return;
				}
			}
		});
	}

	#answer(message) {
		this.lines.push(...(message.lines ?? []));
		const pending = this.#pending;
		this.#pending = null;
		if (typeof message.error === "string") pending?.reject(new Error(message.error));
		else pending?.resolve(message);
	}

	async #ask(job, timeout) {
		if (this.closed) throw this.closed;
		const answer = new Promise((resolve, reject) => {
			this.#pending = { resolve, reject };
		});
		this.#socket.write(frame(JSON.stringify(job)));
		const timer = setTimeout(() => {
			this.#end(new Error(`the code ran for ${timeout} s without an end`));
			stop(this.child);
		}, timeout * 1000);
		try {
			return await answer;
		} finally {
			clearTimeout(timer);
		}
	}

	async eval(source, timeout = 300) {
		const { values, count } = await this.#ask({ kind: "eval", source }, timeout);
		return Array.from({ length: count ?? 0 }, (_, index) => values?.[index]?.v ?? null);
	}

	// writes the place with every edit in it. isChanged is false where there's none: then nothing is written
	async save(target) {
		const { patch } = await this.#ask({ kind: "patch" }, 120);
		if (!patch.isChanged) return { isChanged: false, skipped: [] };
		const file = path.join(this.folder, "patch.json");
		await writeFile(file, JSON.stringify(patch));
		const { stdout } = await promisify(execFile)(
			findTool("lune"),
			["run", path.join(HERE, "save.lune.luau"), this.base, file, target],
			{ cwd: REPO, env: toolEnv(), windowsHide: true, maxBuffer: 1 << 26 },
		).catch((error) => {
			throw new Error(`the edits couldn't be written: ${error.stderr || spawnProblem("lune", error).message}`);
		});
		const summary = JSON.parse(stdout.trim().split("\n").at(-1));
		// a list with nothing in it comes out of luau as {}
		return { isChanged: true, skipped: [patch.skipped, summary.skipped].flatMap((list) => Object.values(list ?? {})) };
	}

	close() {
		this.closed ??= new Error("the place was closed");
		this.server.close();
		this.#socket?.destroy();
		stop(this.child);
	}
}
