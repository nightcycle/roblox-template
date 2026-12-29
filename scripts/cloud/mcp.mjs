// an mcp server that stands in for roblox studio's own where there's no studio: the same tools with the same arguments,
// over r-interface (play), r-engine (edit) + r-object (a picture of the place as it's edited). .mcp.json starts it as
// "r-interface", .claude/skills/cloud-play/SKILL.md says how it's used + where it isn't studio
import { execFile } from "node:child_process";
import { copyFile, mkdir, mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import readline from "node:readline";
import { promisify } from "node:util";
import { useLocalAssets } from "./assets.mjs";
import { Edit } from "./edit.mjs";
import { Play } from "./play.mjs";
import { REPO, findTool, spawnProblem, toolEnv } from "./tools.mjs";

const START_ID = "r-interface";
const VIEWPORT = [1280, 720];
// the game runs on while calls come in, so whoever polls the output sees it move. it never runs on for longer than this
// between two calls: nobody goes down while an agent thinks. 0 has it stand still
const CATCH_UP_SECONDS = Number(process.env.R_INTERFACE_CATCH_UP ?? 2);
// a folder for the pictures of plays that's still there once their place is closed
const CAPTURES = process.env.R_INTERFACE_CAPTURES;
const MAX_TEXT = 40000;
const MAX_CONSOLE_LINES = 400;

const places = new Map();
let nextId = 1;

// ---- luau the tools are made of

function quote(text) {
	const escaped = text.replace(/[\\"\n\r\0]/g, (char) => ({ "\\": "\\\\", '"': '\\"', "\n": "\\n", "\r": "\\r", "\0": "\\0" })[char]);
	return `"${escaped}"`;
}

// a name may hold a dot (every spec does), so a path is matched against the names that are there instead of split
const FIND = `
local function findAll(path, isLoose)
	path = string.gsub(path, "^game%.", "")
	path = string.gsub(path, "^workspace", "Workspace")
	if path == "game" or path == "" then return { game } end
	local root = game
	if string.match(path, "^LocalPlayer") then
		root = game:GetService("Players").LocalPlayer
		if path == "LocalPlayer" then return { root } end
		path = string.sub(path, #"LocalPlayer." + 1)
	end
	if isLoose then path = string.lower(path) end
	local found = {}
	local function walk(parent, rest)
		for _, child in parent:GetChildren() do
			local isRead, name = pcall(function() return child.Name end)
			if not isRead then continue end
			if isLoose then name = string.lower(name) end
			if rest == name then
				table.insert(found, child)
			elseif string.sub(rest, 1, #name + 1) == name .. "." then
				walk(child, string.sub(rest, #name + 2))
			end
		end
	end
	walk(root, path)
	return found
end
local function findOne(path)
	return findAll(path)[1] or error("there's no instance at " .. path, 0)
end
`;

const SCRIPTS = `
local scripts = {}
for _, service in game:GetChildren() do
	for _, instance in service:GetDescendants() do
		if instance:IsA("LuaSourceContainer") then table.insert(scripts, instance) end
	end
end
`;

const TREE = (args) => `${FIND}
local root = findOne(${quote(args.path ?? "game")})
local class = ${args.instance_type ? quote(args.instance_type) : "nil"}
local keywords = {}
for word in string.gmatch(string.lower(${quote(args.keywords ?? "")}), "[^,%s]+") do table.insert(keywords, word) end
local maxDepth, limit = ${Math.min(10, args.max_depth ?? 3)}, ${args.head_limit ?? 200}
local list = {}
local function getIfMatch(instance)
	if class and not instance:IsA(class) then return false end
	if #keywords == 0 then return true end
	for _, word in keywords do
		if string.find(string.lower(instance.Name), word, 1, true) then return true end
	end
	return false
end
local function walk(parent, depth)
	for _, child in parent:GetChildren() do
		if #list >= limit then return end
		local isRead, isMatch = pcall(getIfMatch, child)
		if not isRead then continue end
		if isMatch then
			local entry = { name = child.Name, className = child.ClassName, fullPath = child:GetFullName(), parentName = parent.Name }
			if depth >= maxDepth then
				local children, counts, parts = child:GetChildren(), {}, {}
				for _, grandchild in children do counts[grandchild.ClassName] = (counts[grandchild.ClassName] or 0) + 1 end
				for className, count in counts do table.insert(parts, count .. " " .. className) end
				if #children > 0 then
					entry.unexploredChildCount = #children
					entry.childSummary = #children .. " children (" .. table.concat(parts, ", ") .. ")"
				end
			end
			table.insert(list, entry)
		end
		if depth < maxDepth then walk(child, depth + 1) end
	end
end
walk(root, 1)
return list`;

const INSPECT = (args) => `${FIND}
local found = findAll(${quote(args.path)}, true)
if #found == 0 then error("there's no instance at " .. ${quote(args.path)}, 0) end
local matches = {}
for index, instance in found do
	if index > 20 then break end
	local properties = {}
	for _, property in game:GetService("ReflectionService"):GetPropertiesOfClass(instance.ClassName) do
		local isRead, value = pcall(function() return instance[property.Name] end)
		if isRead and value ~= nil and property.Name ~= "Source" then
			properties[property.Name] = if typeof(value) == "Instance" then value:GetFullName() else tostring(value)
		end
	end
	local attributes = {}
	for name, value in instance:GetAttributes() do attributes[name] = tostring(value) end
	local children = {}
	for _, child in instance:GetChildren() do
		if #children < 100 then table.insert(children, { className = child.ClassName, path = child:GetFullName() }) end
	end
	table.insert(matches, {
		name = instance.Name, className = instance.ClassName, path = instance:GetFullName(),
		properties = properties, attributes = attributes, tags = instance:GetTags(),
		children = { immediateChildren = children, childrenCount = #instance:GetChildren(), totalDescendants = #instance:GetDescendants() },
	})
end
if #found == 1 then return matches[1] end
return { matches = matches, count = #matches, totalFound = #found }`;

// ---- what an answer is made of

const text = (value) => {
	const whole = typeof value === "string" ? value : JSON.stringify(value, null, 1);
	const cut = whole.length > MAX_TEXT ? `${whole.slice(0, MAX_TEXT)}\n... ${whole.length - MAX_TEXT} more characters left out` : whole;
	return { type: "text", text: cut };
};

const formatValues = (values) =>
	values.length === 0 ? "(nothing was returned)" : values.map((value) => (typeof value === "string" ? value : JSON.stringify(value))).join("\n");

function formatConsole(lines, dropped) {
	const rows = [];
	for (const line of lines) {
		const at = line.time === undefined ? "edit" : `${line.time.toFixed(2)}s ${line.side}`;
		const label = line.kind === "missing" ? "not emulated" : line.kind;
		const body = `[${label}] ${line.message}${line.trace ? `\n    ${line.trace.trim().replaceAll("\n", "\n    ")}` : ""}`;
		const last = rows.at(-1);
		if (last?.body === body) last.count += 1;
		else rows.push({ at, body, count: 1 });
	}
	const shown = rows.slice(-MAX_CONSOLE_LINES);
	const out = shown.map((row) => `${row.at} ${row.body}${row.count > 1 ? ` (x${row.count})` : ""}`);
	const missing = rows.length - shown.length + dropped;
	if (missing > 0) out.unshift(`(${missing} earlier lines left out)`);
	return out.join("\n") || "(no output)";
}

// ---- one open place

class Place {
	play = null;
	#queue = Promise.resolve();
	#lastPlay = { lines: [], dropped: 0 };
	#seenAt = 0;
	#shots = 0;

	static async open(file) {
		const place = new Place();
		place.file = file;
		place.folder = await mkdtemp(path.join(tmpdir(), "roblox-template-place-"));
		place.current = path.join(place.folder, "base.rbxl");
		await copyFile(file, place.current);
		place.edit = await Edit.open(place.current, place.folder);
		place.id = `place-${nextId++}`;
		places.set(place.id, place);
		return place;
	}

	// one call at a time, in the order they came
	run(job) {
		const result = this.#queue.then(job);
		this.#queue = result.catch(() => {});
		return result;
	}

	get mode() {
		return this.play ? "Play" : "Edit";
	}

	describe() {
		return { id: this.id, name: path.basename(this.file), file: this.file, mode: this.mode, state: "Ready", headless: true, persistedToCloud: false };
	}

	getPlay(side) {
		if (!this.play) throw new Error(`there's no ${side} datamodel in Edit mode, start_stop_play starts a play`);
		if (this.play.closed) {
			const problem = this.play.closed;
			this.stopPlay().catch(() => {});
			throw new Error(`the play ended by itself: ${problem.message}`);
		}
		return this.play;
	}

	async catchUp() {
		const seconds = Math.min(CATCH_UP_SECONDS, (Date.now() - this.#seenAt) / 1000);
		if (this.play && !this.play.closed && seconds > 0.02) await this.play.step(seconds);
	}

	touch() {
		this.#seenAt = Date.now();
	}

	async evalIn(target, source, timeout) {
		if (target !== "Edit") return this.getPlay(target).eval(target.toLowerCase(), source, timeout);
		try {
			return await this.edit.eval(source, timeout);
		} catch (error) {
			if (!this.edit.closed) throw error;
			// the engine is gone + with it what was edited since the last play or save
			this.edit = await Edit.open(this.current, this.folder);
			throw new Error(`${error.message}\nthe edit session was opened again as of the last play, save or capture: later edits are lost`);
		}
	}

	// the place as a file with every edit in it
	async write() {
		const target = path.join(this.folder, `edited-${++this.#shots}.rbxl`);
		const { isChanged, skipped } = await this.edit.save(target);
		if (isChanged) this.current = target;
		return { file: isChanged ? target : this.edit.base, isChanged, skipped };
	}

	async startPlay() {
		if (this.play && !this.play.closed) return "it's already playing";
		const { file, isChanged, skipped } = await this.write();
		const local = await useLocalAssets(file, this.folder);
		this.play = await Play.open(local.file, { env: local.env, out: path.join(this.folder, "play"), viewport: VIEWPORT.join("x") });
		await this.play.step(1);
		const notes = [`playing${isChanged ? " with the edits in it" : ""}: the server + the client have run for ${this.play.time.toFixed(1)} s`];
		if (local.isCutOff) notes.push("roblox can't be reached from here: what the repo has no file of isn't drawn, that's most meshes + every union");
		if (skipped.length > 0) notes.push(formatSkipped(skipped));
		return notes.join("\n");
	}

	async stopPlay() {
		if (!this.play) return "it isn't playing";
		this.#lastPlay = { lines: this.play.lines, dropped: this.play.dropped };
		const { play } = this;
		this.play = null;
		await play.close();
		return "stopped, back in Edit mode";
	}

	getConsole() {
		const { lines, dropped } = this.play ?? this.#lastPlay;
		return formatConsole([...this.edit.lines.slice(-200), ...lines], dropped);
	}

	async getShotFile(name) {
		const folder = CAPTURES ? path.resolve(CAPTURES, path.basename(this.folder)) : path.join(this.folder, "shots");
		await mkdir(folder, { recursive: true });
		return path.join(folder, `${++this.#shots}-${name.replace(/[^\w-]/g, "_")}.png`);
	}

	async close() {
		places.delete(this.id);
		await Promise.all([this.stopPlay(), this.edit.close()]);
		// its own copies + pictures. a program that takes a moment to let go of one is no reason to fail
		await rm(this.folder, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }).catch(() => {});
	}
}

const formatSkipped = (skipped) =>
	`these edits aren't in the place file, r-interface can't write them:\n${skipped.slice(0, 20).join("\n")}${skipped.length > 20 ? `\n.. + ${skipped.length - 20} more` : ""}`;

// ---- the tools

const string = (description) => ({ type: "string", description });
const number = (description) => ({ type: "number", description });
const STUDIO_ID = string("The place it's for: an id list_roblox_studios or open_place answered.");
const target = (...names) => ({ type: "string", enum: names, description: "Edit is the place itself, also while it plays. Client + Server are the running play." });
const ANY = target("Edit", "Client", "Server");
const POINT = { type: "array", items: { type: "number" } };

const tools = [];
function tool(name, description, properties, required, run) {
	tools.push({
		definition: { name, description, inputSchema: { type: "object", properties: { ...properties, studio_id: STUDIO_ID }, required: [...required, "studio_id"] } },
		run,
	});
}

tool("open_place", "Opens a .rbxl file. Answers the studio_id every other tool takes. The file is only written to by save_place + close_place.", { file_path: string("The .rbxl to open, built by .claude/skills/studio-check/scripts/build-place.sh.") }, ["file_path"], null);

tool("get_studio_state", "Whether the place is edited or played + which datamodels there are.", {}, [], async (place) => {
	const isPlaying = place.play !== null && !place.play.closed;
	return [
		text({
			mode: isPlaying ? "Play" : "Edit",
			availableDatamodelTypes: isPlaying ? ["Edit", "Client", "Server"] : ["Edit"],
			gameTime: isPlaying ? place.play.time : undefined,
			viewport: VIEWPORT,
			engine: "r-interface, not Roblox Studio",
		}),
	];
});

tool("start_stop_play", "Starts a play of the place as it's edited right now, or ends it.", { is_start: { type: "boolean", description: "true starts, false stops." } }, ["is_start"], async (place, args) => [text(args.is_start ? await place.startPlay() : await place.stopPlay())]);

tool(
	"execute_luau",
	"Runs Luau + answers what it returns. In Edit it runs as a plugin's code: what it changes is kept + is in the next play. In Client + Server it runs beside the game's scripts + is gone when the play stops. Code that waits has the game run on until it's through, `task.wait(5)` is how five seconds pass.",
	{ code: string("The Luau to run."), datamodel_type: ANY, timeout: number("Seconds before it's given up on. 300 by default, 900 at most.") },
	["code", "datamodel_type"],
	async (place, args) => [text(formatValues(await place.evalIn(args.datamodel_type, args.code, Math.min(900, args.timeout ?? 300))))],
);

tool("get_console_output", "The output of the server + the client of this play (of the last one in Edit mode), with the time of the game each line came at.", {}, [], async (place) => [text(place.getConsole())]);

tool(
	"screen_capture",
	`A picture. Client is what the player sees, ${VIEWPORT.join("x")}: a pixel of it is where user_mouse_input clicks. Edit is the place as it's edited.`,
	{ capture_id: string("A name for it."), datamodel_type: target("Edit", "Client"), camera_position: { ...POINT, description: "x, y, z the camera is at for this picture." }, look_at_position: { ...POINT, description: "x, y, z it looks at." } },
	["capture_id", "datamodel_type"],
	async (place, args) => {
		const file = await place.getShotFile(args.capture_id);
		const eye = args.camera_position;
		const at = args.look_at_position;
		if (Boolean(eye) !== Boolean(at)) throw new Error("camera_position + look_at_position go together");
		if (args.datamodel_type === "Edit") return captureEdit(place, eye, at);
		const play = place.getPlay("Client");
		if (eye) {
			await play.eval(
				"client",
				`local camera = workspace.CurrentCamera
				_G.CaptureCamera = { camera.CameraType, camera.CFrame }
				camera.CameraType = Enum.CameraType.Scriptable
				camera.CFrame = CFrame.lookAt(Vector3.new(${eye.map(Number)}), Vector3.new(${at.map(Number)}))`,
			);
			await play.send({ cmd: "step", frames: 1 });
		}
		await play.send({ cmd: "screenshot", file });
		if (eye) {
			await play.eval("client", `workspace.CurrentCamera.CameraType, workspace.CurrentCamera.CFrame = table.unpack(_G.CaptureCamera) _G.CaptureCamera = nil`);
		}
		return [await image(file), text(`at ${play.time.toFixed(2)} s of the game${describeLeftOut(play)}`)];
	},
);

async function image(file) {
	return { type: "image", mimeType: "image/png", data: (await readFile(file)).toString("base64") };
}

function describeLeftOut(play) {
	if (play.leftOut.size === 0) return "";
	const some = [...play.leftOut].slice(0, 3).join("\n");
	return `\n${play.leftOut.size} assets couldn't be loaded, what they'd show isn't drawn. the first of them:\n${some}`;
}

async function captureEdit(place, eye, at) {
	const [view] = await place.evalIn(
		"Edit",
		`local camera = workspace.CurrentCamera
		local eye, at = camera.CFrame.Position, camera.CFrame.Position + camera.CFrame.LookVector * 10
		return { eye = { eye.X, eye.Y, eye.Z }, at = { at.X, at.Y, at.Z }, fov = camera.FieldOfView }`,
	);
	const { file: edited, skipped } = await place.write();
	const { file, isCutOff } = await useLocalAssets(edited, place.folder);
	const out = await mkdtemp(path.join(place.folder, "edit-shot-"));
	const camera = { mode: "lookAt", eye: eye ?? view.eye, target: at ?? view.at, fov: view.fov };
	await promisify(execFile)(
		findTool("r-object"),
		["render", file, "--no-service", "--out", out, "--size", VIEWPORT.join("x"), "--camera", JSON.stringify(camera), "--json", ...(isCutOff ? ["--offline"] : [])],
		{ cwd: REPO, env: toolEnv(), windowsHide: true, maxBuffer: 1 << 26 },
	).catch((error) => {
		throw new Error(`the picture couldn't be drawn: ${(error.stderr || spawnProblem("r-object", error).message).trim().slice(-800)}`);
	});
	const picture = await image(path.join(out, "render.png"));
	return skipped.length > 0 ? [picture, text(formatSkipped(skipped))] : [picture];
}

const KEY_ACTION = {
	type: "object",
	properties: {
		action: { type: "string", enum: ["keyDown", "keyUp", "keyPress", "textInput", "wait"] },
		key_code: string("The name of an Enum.KeyCode, for the key actions."),
		text_inputs: string("What textInput types into the TextBox that has the focus."),
		instance_path: string("The TextBox to focus first."),
		wait_time_ms: number("How long wait waits, in ms of the game."),
	},
	required: ["action"],
};

tool("user_keyboard_input", "Presses keys + types, one step after the other. The game runs on in between.", { datamodel_type: target("Client"), actions: { type: "array", items: KEY_ACTION } }, ["datamodel_type", "actions"], async (place, args) => {
	const play = place.getPlay("Client");
	const send = (event) => play.send({ cmd: "step", frames: 2, events: [event] });
	for (const step of args.actions) {
		if (step.instance_path) {
			await play.eval("client", `${FIND} findOne(${quote(step.instance_path)}):CaptureFocus()`);
			await play.send({ cmd: "step", frames: 1 });
		}
		if (step.action === "wait") await play.step((step.wait_time_ms ?? 0) / 1000);
		else if (step.action === "textInput") await send({ type: "text", text: step.text_inputs ?? "" });
		else {
			if (!step.key_code) throw new Error(`${step.action} needs a key_code`);
			if (step.action !== "keyUp") await send({ type: "key", key: step.key_code, down: true });
			if (step.action !== "keyDown") await send({ type: "key", key: step.key_code, down: false });
		}
	}
	return [text(`done, at ${play.time.toFixed(2)} s of the game`)];
});

const MOUSE_ACTION = {
	type: "object",
	properties: {
		action: { type: "string", enum: ["moveTo", "mouseButtonDown", "mouseButtonUp", "mouseButtonClick", "scrollUp", "scrollDown", "wait"] },
		mouse_button: { type: "string", enum: ["left", "right"] },
		x: number("A pixel of the Client's screen_capture, from the left."),
		y: number("From the top."),
		instance_path: string("The GUI object whose middle is meant, in place of x + y."),
		wait_time_ms: number("How long wait waits, in ms of the game."),
	},
	required: ["action"],
};

tool("user_mouse_input", "Moves the mouse, clicks + scrolls, one step after the other. A step without a position stays at the last one.", { datamodel_type: target("Client"), actions: { type: "array", items: MOUSE_ACTION } }, ["datamodel_type", "actions"], async (place, args) => {
	const play = place.getPlay("Client");
	const send = (event) => play.send({ cmd: "step", frames: 2, events: [event] });
	let at = place.mouse ?? VIEWPORT.map((size) => size / 2);
	for (const step of args.actions) {
		if (step.action === "wait") {
			await play.step((step.wait_time_ms ?? 0) / 1000);
			continue;
		}
		if (step.instance_path) {
			[at] = await play.eval(
				"client",
				`${FIND} local object = findOne(${quote(step.instance_path)})
				local middle = object.AbsolutePosition + object.AbsoluteSize / 2 + game:GetService("GuiService"):GetGuiInset()
				return { middle.X, middle.Y }`,
			);
		} else if (step.x !== undefined && step.y !== undefined) at = [step.x, step.y];
		place.mouse = at;
		const [x, y] = at;
		await send({ type: "move", x, y });
		const button = step.mouse_button === "right" ? 2 : 1;
		if (step.action === "scrollUp" || step.action === "scrollDown") await send({ type: "wheel", dx: 0, dy: step.action === "scrollUp" ? -100 : 100, x, y });
		if (step.action === "mouseButtonDown" || step.action === "mouseButtonClick") await send({ type: "down", button, x, y });
		if (step.action === "mouseButtonUp" || step.action === "mouseButtonClick") await send({ type: "up", button, x, y });
	}
	return [text(`done, the mouse is at ${at.map(Math.round).join(", ")}, at ${play.time.toFixed(2)} s of the game`)];
});

tool(
	"character_navigation",
	"Walks the player's character to a point or an instance, for up to 30 s of the game. Answers where it ended up.",
	{ datamodel_type: target("Client"), instance_path: string("Where to, in place of x, y + z."), x: number("Where to."), y: number("Where to."), z: number("Where to."), speed_multiplier: number("Of its walk speed, 1 by default.") },
	["datamodel_type"],
	async (place, args) => {
		const goal = args.instance_path
			? `(function() local instance = findOne(${quote(args.instance_path)}) return instance:GetPivot().Position end)()`
			: `Vector3.new(${[args.x, args.y, args.z].map(Number)})`;
		const [result] = await place.getPlay("Client").eval(
			"client",
			`${FIND}
			local goal = ${goal}
			local character = game:GetService("Players").LocalPlayer.Character or error("the player has no character", 0)
			local humanoid = character:FindFirstChildOfClass("Humanoid") or error("the character has no humanoid", 0)
			local speed = humanoid.WalkSpeed
			humanoid.WalkSpeed = speed * ${Math.min(10, Math.max(0.1, args.speed_multiplier ?? 1))}
			local points = { goal }
			local path = game:GetService("PathfindingService"):CreatePath()
			local isFound = pcall(function() path:ComputeAsync(character:GetPivot().Position, goal) end)
			if isFound and path.Status == Enum.PathStatus.Success then
				points = {}
				for _, waypoint in path:GetWaypoints() do table.insert(points, waypoint.Position) end
			end
			local function getDistance(point)
				return ((character:GetPivot().Position - point) * Vector3.new(1, 0, 1)).Magnitude
			end
			local deadline = os.clock() + 30
			local now = time()
			for _, point in points do
				while getDistance(point) > 3 and time() - now < 30 do
					humanoid:MoveTo(point)
					task.wait(0.1)
				end
			end
			humanoid.WalkSpeed = speed
			humanoid:Move(Vector3.zero)
			local position = character:GetPivot().Position
			return { isThere = getDistance(goal) <= 4, position = { position.X, position.Y, position.Z }, distance = getDistance(goal), hasPath = #points > 1 }`,
			120,
		);
		return [text(result)];
	},
);

const RUNNING_SOURCE = "(a running script can't be read here, this is the place it was started from)\n";

tool(
	"script_read",
	"A script of the place with its line numbers.",
	{ target_file: string("Its path, `ServerScriptService.Server.Util.Spec`."), datamodel_type: ANY, should_read_entire_file: { type: "boolean" }, start_line_one_indexed: { type: "integer" }, end_line_one_indexed_inclusive: { type: "integer" } },
	["target_file", "datamodel_type"],
	async (place, args) => {
		const [source] = await place.evalIn("Edit", `${FIND} return findOne(${quote(args.target_file)}).Source`);
		const lines = source.split("\n");
		const isWhole = args.should_read_entire_file !== false;
		const first = isWhole ? 1 : (args.start_line_one_indexed ?? 1);
		const last = isWhole ? lines.length : (args.end_line_one_indexed_inclusive ?? lines.length);
		const body = lines.slice(first - 1, last).map((line, index) => `${first + index}→${line}`).join("\n");
		return [text(`${args.datamodel_type === "Edit" ? "" : RUNNING_SOURCE}${body}`)];
	},
);

tool("script_grep", "Every line of a script of the place that holds a text or matches a Luau pattern, up to 50.", { query: string("The text or pattern."), datamodel_type: ANY }, ["query", "datamodel_type"], async (place, args) => {
	const [found] = await place.evalIn(
		"Edit",
		`${SCRIPTS}
		local query, found = ${quote(args.query)}, {}
		local isPattern = pcall(string.find, "", query)
		for _, instance in scripts do
			local source = instance.Source
			if not string.find(source, query, 1, true) and not (isPattern and string.find(source, query)) then continue end
			for number, line in string.split(source, "\\n") do
				if string.find(line, query, 1, true) or (isPattern and string.find(line, query)) then
					table.insert(found, instance:GetFullName() .. ":" .. number .. ": " .. string.sub(line, 1, 300))
					if #found >= 50 then return found end
				end
			end
		end
		return found`,
	);
	return [text(found.length > 0 ? found.join("\n") : "no matches")];
});

tool("script_search", "The scripts of the place whose name is closest to a word, up to 10.", { keywords: string("One word or more, with commas in between."), datamodel_type: ANY }, ["keywords", "datamodel_type"], async (place, args) => {
	const [found] = await place.evalIn(
		"Edit",
		`${SCRIPTS}
		local ranked = {}
		for _, instance in scripts do
			local name, best = string.lower(instance.Name), 0
			for word in string.gmatch(string.lower(${quote(args.keywords)}), "[^,%s]+") do
				if name == word then best = math.max(best, 3)
				elseif string.find(name, word, 1, true) then best = math.max(best, 2)
				elseif string.find(string.lower(instance:GetFullName()), word, 1, true) then best = math.max(best, 1) end
			end
			if best > 0 then table.insert(ranked, { best, instance:GetFullName(), instance.ClassName }) end
		end
		table.sort(ranked, function(a, b) if a[1] ~= b[1] then return a[1] > b[1] end return #a[2] < #b[2] end)
		local found = {}
		for index = 1, math.min(10, #ranked) do table.insert(found, ranked[index][2] .. " (" .. ranked[index][3] .. ")") end
		return found`,
	);
	return [text(found.length > 0 ? found.join("\n") : "no matches")];
});

tool(
	"multi_edit",
	"Edits one script of the place, or makes it: every edit in order, all of them or none. They're in the next play. They change the place, not the files of the repo: what's meant to stay goes into src/ as well.",
	{
		file_path: string("The path of the script, `ServerScriptService.Server.Util.Spec`."),
		className: string("Script, LocalScript or ModuleScript, only for one that isn't there yet."),
		datamodel_type: target("Edit"),
		edits: {
			type: "array",
			items: {
				type: "object",
				properties: { old_string: string("What's there, to the letter. Empty for the first text of a new script."), new_string: string("What takes its place."), replace_all: { type: "boolean" } },
				required: ["old_string", "new_string"],
			},
		},
	},
	["file_path", "edits", "datamodel_type"],
	async (place, args) => {
		const [prior] = await place.evalIn(
			"Edit",
			`${FIND} local found = findAll(${quote(args.file_path)})
			if #found > 1 then error(#found .. " instances are at that path", 0) end
			return if found[1] then found[1].Source else nil`,
		);
		const isNew = prior === null;
		if (isNew && !["Script", "LocalScript", "ModuleScript"].includes(args.className)) {
			throw new Error(`there's no script at ${args.file_path}. className (Script, LocalScript or ModuleScript) makes one`);
		}
		let source = prior ?? "";
		args.edits.forEach(({ old_string: from, new_string: to, replace_all: isAll }, index) => {
			const label = `edit ${index + 1}`;
			if (from === to) throw new Error(`${label}: old_string + new_string are the same, nothing was changed`);
			if (from === "") {
				if (source !== "") throw new Error(`${label}: an empty old_string is for a script with nothing in it, nothing was changed`);
				source = to;
				return;
			}
			const count = source.split(from).length - 1;
			if (count === 0) throw new Error(`${label}: old_string isn't in the script, nothing was changed`);
			if (count > 1 && !isAll) throw new Error(`${label}: old_string is in the script ${count} times, nothing was changed. replace_all takes all of them`);
			source = source.split(from).join(to);
		});
		await place.evalIn(
			"Edit",
			isNew
				? `${FIND} local path = ${quote(args.file_path)}
				-- the longest path that's there is the parent, a name may end in .spec or .story
				local parentPath, name = string.match(path, "^(.+)%.([^%.]+%.spec)$")
				if not parentPath then parentPath, name = string.match(path, "^(.+)%.([^%.]+%.story)$") end
				if not parentPath then parentPath, name = string.match(path, "^(.+)%.([^%.]+)$") end
				if not parentPath then error("a script needs a parent", 0) end
				local parent = findOne(parentPath)
				local instance = Instance.new(${quote(args.className)})
				instance.Name = name
				instance.Source = ${quote(source)}
				instance.Parent = parent`
				: `${FIND} findOne(${quote(args.file_path)}).Source = ${quote(source)}`,
		);
		const note = place.play ? ". the play that's running doesn't have it, the next one does" : "";
		return [text(`${isNew ? "made" : "edited"} ${args.file_path}, ${args.edits.length} edit(s)${note}`)];
	},
);

tool(
	"search_game_tree",
	"What's in the place, as a flat list. Without a path it starts at the top.",
	{ datamodel_type: ANY, path: string("Where to start."), instance_type: string("Only this class (IsA)."), keywords: string("Only names with one of these words in them."), max_depth: number("3 by default, 10 at most."), head_limit: number("200 by default.") },
	["datamodel_type"],
	async (place, args) => [text((await place.evalIn(args.datamodel_type, TREE(args)))[0])],
);

tool("inspect_instance", "The properties, attributes, tags + children of whatever is at a path.", { datamodel_type: ANY, path: string("Upper + lower case don't matter.") }, ["datamodel_type", "path"], async (place, args) => [text((await place.evalIn(args.datamodel_type, INSPECT(args)))[0])]);

async function save(place) {
	const { file, isChanged, skipped } = await place.write();
	if (!isChanged) return "NotNeeded: nothing was edited";
	await copyFile(file, place.file);
	return [`Saved: ${place.file}`, ...(skipped.length > 0 ? [formatSkipped(skipped)] : [])].join("\n");
}

tool("save_place", "Writes the edits into the file the place was opened from. Never publishes.", {}, [], async (place) => [text(await save(place))]);

tool("close_place", "Saves the place to its file if it was edited, then closes it.", {}, [], async (place) => {
	const saved = await save(place);
	await place.close();
	return [text(`${saved}\nclosed`)];
});

const LIST_STUDIOS = {
	name: "list_roblox_studios",
	description: "The places that are open. The first entry is the one open_place is called with.",
	inputSchema: { type: "object", properties: {}, required: [] },
};

async function open(args) {
	if (!args.file_path) throw new Error("only a file can be opened here, no place on Roblox: file_path is missing");
	const file = path.resolve(args.file_path);
	if (path.extname(file) !== ".rbxl") throw new Error(`${path.basename(file)} isn't a .rbxl`);
	await stat(file).catch(() => {
		throw new Error(`there's no file at ${file}`);
	});
	const place = await Place.open(file);
	return [text({ studio_id: place.id, name: path.basename(file) })];
}

async function call(name, args) {
	if (name === LIST_STUDIOS.name) {
		return [text({ studios: [{ id: START_ID, name: "r-interface (no place open)", mode: "Edit", state: "Ready", headless: true }, ...[...places.values()].map((place) => place.describe())] })];
	}
	if (name === "open_place") return open(args);
	const found = tools.find(({ definition }) => definition.name === name);
	if (!found) throw new Error(`there's no tool ${name} here`);
	const place = places.get(args.studio_id);
	if (!place) throw new Error(`no place is open as "${args.studio_id}": open_place opens one, list_roblox_studios lists them`);
	return place.run(async () => {
		await place.catchUp();
		try {
			return await found.run(place, args);
		} finally {
			place.touch();
		}
	});
}

// ---- json-rpc, a message a line

const send = (message) => process.stdout.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);

async function handle({ id, method, params }) {
	if (id === undefined) return;
	if (method === "initialize") {
		send({
			id,
			result: {
				protocolVersion: params?.protocolVersion ?? "2025-06-18",
				capabilities: { tools: {} },
				serverInfo: { name: "r-interface", version: "1.0.0" },
				instructions: "Plays + edits this project with no Roblox Studio, through the tools of Studio's own MCP server. Read .claude/skills/cloud-play/SKILL.md first. It's an emulated engine: what it shows isn't proof of what Studio does.",
			},
		});
	} else if (method === "ping") send({ id, result: {} });
	else if (method === "tools/list") send({ id, result: { tools: [LIST_STUDIOS, ...tools.map(({ definition }) => definition)] } });
	else if (method === "tools/call") {
		try {
			send({ id, result: { content: await call(params.name, params.arguments ?? {}) } });
		} catch (error) {
			send({ id, result: { content: [text(error.message)], isError: true } });
		}
	} else send({ id, error: { code: -32601, message: `no method ${method}` } });
}

async function shutDown() {
	await Promise.all([...places.values()].map((place) => place.close()));
	process.exit(0);
}

process.on("SIGINT", shutDown);
process.on("SIGTERM", shutDown);
readline
	.createInterface({ input: process.stdin })
	.on("line", (line) => {
		if (line.trim() === "") return;
		let message;
		try {
			message = JSON.parse(line);
		} catch {
			send({ id: null, error: { code: -32700, message: "that isn't json" } });
			return;
		}
		handle(message);
	})
	.on("close", shutDown);
