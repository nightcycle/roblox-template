// what the engine asks for the sounds + animations of a script where roblox can't be reached: no is said at once, r-interface
// itself would wait for each of them until it gives up. assets.mjs names it, the engine writes a request a line
import readline from "node:readline";

readline.createInterface({ input: process.stdin }).on("line", () => {
	process.stdout.write(`${JSON.stringify({ error: "roblox can't be reached from here" })}\n`);
});
