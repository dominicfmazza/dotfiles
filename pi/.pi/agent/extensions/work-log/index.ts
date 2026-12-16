// Write a daily Work Log of pi sessions into Obsidian daily notes.
// README.md in this directory has the design, the config, and the commands.

import { spawn } from "node:child_process";
import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import * as zlib from "node:zlib";
import { type ExtensionAPI, type ExtensionContext, getAgentDir } from "@earendil-works/pi-coding-agent";

const SECTION = "## Work Log";
const MARKER_RE = /^%% pi-work-log sources=(\w+) body=(\w+) %%[ \t]*$/m;
const SECTION_RE = /^## Work Log[ \t]*$([\s\S]*?)(?=^## |(?![\s\S]))/m;
const HOST = os.hostname().split(".")[0].toLowerCase();
const DAY_MS = 86_400_000;
const MIN_INTERVAL_MS = 60 * 60 * 1000;
// A lock or a claim older than this belongs to a run that died.
const STALE_MS = 60 * 60 * 1000;
const SUBAGENT_TIMEOUT_MS = 10 * 60 * 1000;

// The limits keep the digest for one day inside one model context.
const USER_CHARS = 1500;
const ASSISTANT_CHARS = 700;
const COMMAND_CHARS = 300;
const SESSION_CHARS = 14000;

// Bash commands that change state outside the session.
const NOTABLE_CMD = new RegExp(
	String.raw`\b(git\s+(commit|push|merge|rebase|tag|checkout\s+-b|switch\s+-c)` +
		String.raw`|glab\s+(mr|issue|ci)|gh\s+(pr|issue)|docker\s+(build|push)` +
		String.raw`|kubectl\s+(apply|delete)|helm\s+(install|upgrade)|npm\s+publish)\b`,
);
const FILE_TOOLS = new Set(["edit", "write"]);
const MCP_WRITE = /create|update|merge|comment|transition/i;

const DEFAULT_PROMPT = `You write the "Work Log" section of an Obsidian daily note.

The input is a digest of all pi coding-agent sessions on one day, from one
or more machines. Each session starts with a heading of the form
\`## host:cwd (start-end) [file]\`. The lines in a session have these tags:

- USER: a prompt from the user.
- AI: a text reply from the assistant.
- CMD: a command that changed state outside the session, for example a
  commit, a push, or a merge request action.
- FILES CHANGED: the files that the assistant edited or wrote.

Write a record of the work that the user did on that day.

Rules:

- Output only Markdown for the body of the section. Do not write the
  \`## Work Log\` heading. Do not write a preamble or a closing remark.
- Group the work by project or repository. Start each group with a
  \`### \` heading.
- When a group matches a note in the list of linkable notes, use the
  wikilink as the heading. Example: \`### [[Note Name]]\`.
- Under each heading, write 1 to 6 bullets. Each bullet states one result
  or one decision, in the past tense.
- Keep ticket IDs, merge request and pull request numbers, branch names,
  versions, and tool names exactly as written.
- Put identifiers, paths, and commands in backticks.
- Record results, not steps. Leave out file reads, searches, and retries.
  Leave out work that the user stopped or rejected, unless the decision
  itself is important.
- Merge sessions on the same project into one group.
- Leave out sessions with no real work, such as a greeting or a single
  short question.
- If no real work happened, output exactly: \`- No recorded pi work.\`
- Use plain, short sentences. Use active voice. Do not use marketing
  words. Do not use em dashes.
- Do not invent facts. Use only the facts in the digest.
`;

type Kind = "user" | "assistant" | "file" | "cmd";
type Event = [ts: string, kind: Kind, value: string];
interface SessionRecord {
	cwd: string;
	events: Event[];
	file: string;
	host?: string;
}
interface Config {
	timezone?: string;
	model?: string;
	linkFolders?: string[];
	lookBackDays?: number;
	claimWaitSeconds?: number;
}
type Status = "missing" | "manual" | "edited" | "stale" | "current";

class Vault {
	readonly dataDir: string;
	readonly activityDir: string;
	readonly claimsDir: string;
	readonly config: Config;
	private readonly dayFmt: Intl.DateTimeFormat;
	private readonly timeFmt: Intl.DateTimeFormat;

	constructor(readonly root: string) {
		this.dataDir = path.join(root, ".pi-work-log");
		this.activityDir = path.join(this.dataDir, "activity");
		this.claimsDir = path.join(this.dataDir, "claims");
		this.config = readJson<Config>(path.join(this.dataDir, "config.json")) ?? {};
		const timeZone = this.config.timezone ?? Intl.DateTimeFormat().resolvedOptions().timeZone;
		this.dayFmt = new Intl.DateTimeFormat("en-CA", {
			timeZone, year: "numeric", month: "2-digit", day: "2-digit",
		});
		this.timeFmt = new Intl.DateTimeFormat("en-GB", {
			timeZone, hour: "2-digit", minute: "2-digit", hourCycle: "h23",
		});
	}

	get lookBackDays(): number {
		return this.config.lookBackDays ?? 14;
	}

	localDate(ts: string | number): string {
		return this.dayFmt.format(new Date(ts));
	}

	localTime(ts: string): string {
		return this.timeFmt.format(new Date(ts));
	}

	today(): string {
		return this.localDate(Date.now());
	}

	private dailySettings(): { folder: string; format: string; template?: string } {
		const file = path.join(this.root, ".obsidian/daily-notes.json");
		const s = readJson<Record<string, string>>(file) ?? {};
		return { folder: s.folder ?? "", format: s.format || "YYYY-MM-DD", template: s.template };
	}

	notePath(date: string): string {
		const { folder, format } = this.dailySettings();
		return path.join(this.root, folder, `${formatDate(date, format)}.md`);
	}

	newNote(date: string): string {
		const { template, format } = this.dailySettings();
		if (!template) return "";
		const name = template.endsWith(".md") ? template : `${template}.md`;
		const text = readText(path.join(this.root, name));
		if (text === undefined) return "";
		return text
			.replace(/\{\{date:([^}]+)\}\}/g, (_, f: string) => formatDate(date, f))
			.replace(/\{\{(date|title)\}\}/g, formatDate(date, format));
	}

	linkableNotes(): string[] {
		const names = new Set<string>();
		for (const folder of this.config.linkFolders ?? []) {
			for (const f of walk(path.join(this.root, folder))) {
				if (f.endsWith(".md")) names.add(path.basename(f, ".md"));
			}
		}
		return [...names].sort();
	}

	readSection(date: string): { body: string; marker: RegExpMatchArray | null } | undefined {
		const text = readText(this.notePath(date));
		const m = text === undefined ? null : SECTION_RE.exec(text);
		if (!m) return undefined;
		return { body: m[1].replace(MARKER_RE, "").trim(), marker: m[1].match(MARKER_RE) };
	}

	status(date: string): Status {
		const sec = this.readSection(date);
		if (!sec) return "missing";
		if (!sec.marker) return "manual";
		if (sec.marker[2] !== sha(sec.body)) return "edited";
		if (sec.marker[1] !== this.signature(date)) return "stale";
		return "current";
	}

	writeSection(date: string, body: string, sources: string | undefined): string {
		const file = this.notePath(date);
		let text = readText(file) ?? this.newNote(date);
		const trimmed = body.trim();
		let section = `${SECTION}\n\n${trimmed}\n`;
		if (sources) section += `\n%% pi-work-log sources=${sources} body=${sha(trimmed)} %%\n`;
		if (SECTION_RE.test(text)) {
			text = `${text.replace(SECTION_RE, () => `${section}\n`).trimEnd()}\n`;
		} else {
			text = text.trim() ? `${text.trimEnd()}\n\n${section}` : section;
		}
		fs.mkdirSync(path.dirname(file), { recursive: true });
		fs.writeFileSync(file, text);
		return file;
	}

	hostFiles(date: string): string[] {
		return listDir(this.activityDir)
			.sort()
			.map((h) => path.join(this.activityDir, h, `${date}.json.gz`))
			.filter((f) => fs.existsSync(f));
	}

	load(date: string): SessionRecord[] {
		const out: SessionRecord[] = [];
		for (const f of this.hostFiles(date)) {
			const host = path.basename(path.dirname(f));
			const records = JSON.parse(gunzip(f).toString("utf8")) as SessionRecord[];
			for (const r of records) out.push({ ...r, host });
		}
		return out;
	}

	signature(date: string): string {
		const h = crypto.createHash("sha256");
		for (const f of this.hostFiles(date)) {
			h.update(`${path.basename(path.dirname(f))}\0`);
			h.update(gunzip(f));
			h.update("\0");
		}
		return h.digest("hex").slice(0, 16);
	}

	activityDates(days?: number): string[] {
		const dates = new Set<string>();
		for (const h of listDir(this.activityDir)) {
			for (const f of listDir(path.join(this.activityDir, h))) {
				if (f.endsWith(".json.gz")) dates.add(f.split(".")[0]);
			}
		}
		const first = days ? this.localDate(Date.now() - days * DAY_MS) : "";
		return [...dates].filter((d) => d >= first).sort();
	}

	/** Write the activity of this host per date. Return the changed dates. */
	async export(sessionsDir: string, days: number): Promise<string[]> {
		const first = days ? this.localDate(Date.now() - days * DAY_MS) : "";
		// A session file with an older mtime has no event on `first` or later.
		const since = days ? Date.now() - (days + 1) * DAY_MS : 0;
		const byDate = new Map<string, SessionRecord[]>();
		for (const rec of await scanSessions(sessionsDir, since)) {
			const perDate = new Map<string, Event[]>();
			for (const e of rec.events) {
				const d = this.localDate(e[0]);
				perDate.set(d, [...(perDate.get(d) ?? []), e]);
			}
			for (const [d, events] of perDate) {
				if (d < first || !events.some((e) => e[1] === "user")) continue;
				byDate.set(d, [...(byDate.get(d) ?? []), { cwd: rec.cwd, events, file: rec.file }]);
			}
		}
		const outDir = path.join(this.activityDir, HOST);
		fs.mkdirSync(outDir, { recursive: true });
		const changed: string[] = [];
		for (const d of [...byDate.keys()].sort()) {
			const records = byDate.get(d)!;
			records.sort((a, b) => cmp(a.events[0][0], b.events[0][0]) || cmp(a.file, b.file));
			const raw = Buffer.from(canonicalJson(records), "utf8");
			const file = path.join(outDir, `${d}.json.gz`);
			if (fs.existsSync(file) && gunzip(file).equals(raw)) continue;
			fs.writeFileSync(`${file}.tmp`, zlib.gzipSync(raw));
			fs.renameSync(`${file}.tmp`, file);
			changed.push(d);
		}
		return changed;
	}

	buildDigest(date: string): string {
		const parts = [`# pi activity on ${date}`];
		const records = this.load(date).sort((a, b) => cmp(a.events[0][0], b.events[0][0]));
		for (const r of records) {
			const ev = r.events;
			const span = `${this.localTime(ev[0][0])}-${this.localTime(ev[ev.length - 1][0])}`;
			const lines = [`\n## ${r.host}:${shortHome(r.cwd)} (${span}) [${r.file}]`];
			const files: string[] = [];
			for (const [, kind, val] of ev) {
				if (kind === "file") {
					if (!files.includes(val)) files.push(val);
					continue;
				}
				lines.push(`${TAGS[kind]}: ${val}`);
			}
			if (files.length) {
				lines.push(`FILES CHANGED: ${files.slice(0, 40).map(shortHome).join(", ")}`);
			}
			let body = lines.join("\n");
			if (body.length > SESSION_CHARS) {
				const half = SESSION_CHARS / 2;
				body = `${body.slice(0, half)}\n[middle of session cut]\n${body.slice(-half)}`;
			}
			parts.push(body);
		}
		if (parts.length === 1) parts.push("\nNo pi activity.");
		return `${parts.join("\n")}\n`;
	}

	prompt(): string {
		return readText(path.join(this.dataDir, "prompt.md")) ?? DEFAULT_PROMPT;
	}

	/** Claim the vault for this host. The oldest fresh claim wins. */
	async claim(): Promise<boolean> {
		fs.mkdirSync(this.claimsDir, { recursive: true });
		const mine = Date.now() / 1000;
		const own = path.join(this.claimsDir, `${HOST}.json`);
		fs.writeFileSync(own, JSON.stringify({ host: HOST, time: mine }));
		// The vault sync must copy each claim to the other hosts in this time.
		await sleep((this.config.claimWaitSeconds ?? 25) * 1000);
		for (const f of listDir(this.claimsDir)) {
			const p = path.join(this.claimsDir, f);
			if (p === own || !f.endsWith(".json")) continue;
			const other = readJson<{ host?: string; time?: number }>(p);
			if (!other) continue;
			const t = Number(other.time ?? 0);
			const h = String(other.host ?? path.basename(f, ".json"));
			if ((mine - t) * 1000 > STALE_MS) continue;
			if (t < mine || (t === mine && h < HOST)) {
				this.releaseClaim();
				return false;
			}
		}
		return true;
	}

	releaseClaim(): void {
		fs.rmSync(path.join(this.claimsDir, `${HOST}.json`), { force: true });
	}
}

const TAGS: Record<Exclude<Kind, "file">, string> = { user: "USER", assistant: "AI", cmd: "CMD" };

function sessionsDir(): string {
	const fromEnv = process.env.PI_CODING_AGENT_SESSION_DIR;
	if (fromEnv) return fromEnv;
	const settings = readJson<{ sessionDir?: string }>(path.join(getAgentDir(), "settings.json"));
	if (settings?.sessionDir) {
		return path.resolve(getAgentDir(), settings.sessionDir.replace(/^~(?=$|\/)/, os.homedir()));
	}
	return path.join(getAgentDir(), "sessions");
}

async function scanSessions(root: string, sinceMs: number): Promise<SessionRecord[]> {
	const files: string[] = [];
	for (const dir of listDir(root)) {
		for (const f of listDir(path.join(root, dir))) {
			if (f.endsWith(".jsonl")) files.push(path.join(root, dir, f));
		}
	}
	const out: SessionRecord[] = [];
	for (const file of files.sort()) {
		if (fs.statSync(file).mtimeMs < sinceMs) continue;
		const rec = parseSession(file, await fs.promises.readFile(file, "utf8"));
		if (rec.events.length) out.push(rec);
		// The scan yields between files, so the TUI stays responsive.
		await new Promise((r) => setImmediate(r));
	}
	return out;
}

function parseSession(file: string, text: string): SessionRecord {
	let cwd = "";
	const events: Event[] = [];
	for (const line of text.split("\n")) {
		let e: any;
		try {
			e = JSON.parse(line);
		} catch {
			continue;
		}
		if (e?.type === "session") {
			cwd = e.cwd ?? "";
			continue;
		}
		if (e?.type !== "message" || !e.timestamp) continue;
		const ts: string = e.timestamp;
		const msg = e.message ?? {};
		if (msg.role === "user") {
			const t = textOf(msg.content);
			if (t.trim()) events.push([ts, "user", clip(t, USER_CHARS)]);
		} else if (msg.role === "assistant") {
			const content = msg.content ?? [];
			const t = textOf(content);
			if (t.trim()) events.push([ts, "assistant", clip(t, ASSISTANT_CHARS)]);
			if (!Array.isArray(content)) continue;
			for (const b of content) {
				if (isObject(b) && b.type === "toolCall") events.push(...toolEvents(ts, b));
			}
		}
	}
	return { cwd, events, file: path.basename(file) };
}

function toolEvents(ts: string, block: Record<string, any>): Event[] {
	const name: string = block.name ?? "";
	const args = block.arguments ?? {};
	if (!isObject(args)) return [];
	if (FILE_TOOLS.has(name)) {
		const p = args.path || args.file_path;
		return p ? [[ts, "file", String(p)]] : [];
	}
	if (name === "bash") {
		const cmd = String(args.command ?? "");
		return NOTABLE_CMD.test(cmd) ? [[ts, "cmd", clip(cmd, COMMAND_CHARS)]] : [];
	}
	if (name === "codemode") {
		const code = String(args.code ?? "");
		const hits = [...new Set(code.match(/mcp__\w+/g) ?? [])].sort();
		if (!hits.length || !MCP_WRITE.test(code)) return [];
		return [[ts, "cmd", `codemode: ${hits.join(", ")}`]];
	}
	return name.startsWith("mcp__") ? [[ts, "cmd", name]] : [];
}

function textOf(content: unknown): string {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	return content
		.filter((b) => isObject(b) && b.type === "text")
		.map((b) => b.text ?? "")
		.join("\n");
}

/** Clip by code points. */
function clip(text: string, limit: number): string {
	const t = text.trim();
	const cps = Array.from(t);
	return cps.length <= limit ? t : `${cps.slice(0, limit).join("")} ...`;
}

/** JSON with sorted keys and ASCII only. Equal data gives equal bytes. */
function canonicalJson(value: unknown): string {
	const sortKeys = (v: unknown): unknown => {
		if (Array.isArray(v)) return v.map(sortKeys);
		if (!isObject(v)) return v;
		return Object.fromEntries(Object.keys(v).sort().map((k) => [k, sortKeys(v[k])]));
	};
	return JSON.stringify(sortKeys(value)).replace(
		/[\u0080-\uffff]/g,
		(c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`,
	);
}

function isObject(v: unknown): v is Record<string, any> {
	return typeof v === "object" && v !== null && !Array.isArray(v);
}

function cmp(a: string, b: string): number {
	return a < b ? -1 : a > b ? 1 : 0;
}

function sha(text: string): string {
	return crypto.createHash("sha256").update(text).digest("hex").slice(0, 16);
}

function gunzip(file: string): Buffer {
	return zlib.gunzipSync(fs.readFileSync(file));
}

function readText(file: string): string | undefined {
	try {
		return fs.readFileSync(file, "utf8");
	} catch {
		return undefined;
	}
}

function readJson<T>(file: string): T | undefined {
	const text = readText(file);
	if (text === undefined) return undefined;
	try {
		return JSON.parse(text) as T;
	} catch {
		return undefined;
	}
}

function listDir(dir: string): string[] {
	try {
		return fs.readdirSync(dir);
	} catch {
		return [];
	}
}

function walk(dir: string): string[] {
	try {
		const entries = fs.readdirSync(dir, { withFileTypes: true, recursive: true });
		return entries.filter((e) => e.isFile()).map((e) => path.join(e.parentPath, e.name));
	} catch {
		return [];
	}
}

function sleep(ms: number): Promise<void> {
	return new Promise((r) => setTimeout(r, ms));
}

/** Replace the home folder of any host with ~. */
function shortHome(p: string): string {
	return p.replace(/^(\/Users|\/home)\/[^/]+/, "~").replace(/^[A-Za-z]:\\Users\\[^\\]+/, "~");
}

/** Apply the YYYY, MM, and DD tokens of a moment.js format to a date. */
function formatDate(date: string, format: string): string {
	const [y, m, d] = date.split("-");
	return format.replace(/YYYY/g, y).replace(/MM/g, m).replace(/DD/g, d);
}

function piInvocation(args: string[]): { command: string; args: string[] } {
	const script = process.argv[1];
	if (script && !script.startsWith("/$bunfs/") && fs.existsSync(script)) {
		return { command: process.execPath, args: [script, ...args] };
	}
	if (!/^(node|bun)(\.exe)?$/i.test(path.basename(process.execPath))) {
		return { command: process.execPath, args };
	}
	return { command: "pi", args };
}

const lockFile = () => path.join(getAgentDir(), "work-log.lock");
const stampFile = () => path.join(getAgentDir(), "work-log-checked");

function acquireLock(): boolean {
	const file = lockFile();
	const pid = Number(readText(file));
	if (pid) {
		let alive = true;
		try {
			process.kill(pid, 0);
		} catch {
			alive = false;
		}
		const age = Date.now() - fs.statSync(file).mtimeMs;
		if (!alive || age > STALE_MS) fs.rmSync(file, { force: true });
	}
	try {
		fs.writeFileSync(file, String(process.pid), { flag: "wx" });
		return true;
	} catch {
		return false;
	}
}

function checkedRecently(): boolean {
	const last = Number(readText(stampFile())?.trim());
	return Number.isFinite(last) && Date.now() - last < MIN_INTERVAL_MS;
}

function errorText(e: unknown): string {
	return e instanceof Error ? e.message : String(e);
}

export default function (pi: ExtensionAPI) {
	const root = process.env.OBSIDIAN_VAULT_ROOT;
	if (!root || !fs.statSync(root, { throwIfNoEntry: false })?.isDirectory()) return;

	let ctxRef: ExtensionContext | undefined;
	let busy = false;
	let child: ReturnType<typeof spawn> | undefined;
	let claimed: Vault | undefined;

	const notify = (msg: string, level: "info" | "warning" | "error") => {
		if (ctxRef?.hasUI) ctxRef.ui.notify(msg, level);
	};

	const vault = (): Vault | undefined => (fs.existsSync(root) ? new Vault(root) : undefined);

	const runSubagent = (v: Vault, date: string): Promise<string> => {
		const links = v.linkableNotes().map((n) => `- [[${n}]]`).join("\n");
		const input = path.join(os.tmpdir(), `pi-work-log-${process.pid}-${date}.md`);
		fs.writeFileSync(input, `Linkable notes:\n${links || "(none)"}\n\n${v.buildDigest(date)}`);
		const current = ctxRef?.model ? `${ctxRef.model.provider}/${ctxRef.model.id}` : undefined;
		const model = v.config.model ?? current;
		const inv = piInvocation([
			"-p", "--no-session", "--no-tools", "--no-extensions", "--no-skills",
			"--no-context-files", "--no-mcp", "--no-prompt-templates", "--offline",
			"--system-prompt", v.prompt(),
			...(model ? ["--model", model] : []),
			`@${input}`, `Write the Work Log for ${date}.`,
		]);
		return new Promise((resolve, reject) => {
			const proc = spawn(inv.command, inv.args, {
				cwd: os.tmpdir(),
				stdio: ["ignore", "pipe", "pipe"],
			});
			child = proc;
			let out = "";
			let err = "";
			const timer = setTimeout(() => proc.kill("SIGTERM"), SUBAGENT_TIMEOUT_MS);
			proc.stdout.on("data", (b) => (out += b));
			proc.stderr.on("data", (b) => (err += b));
			proc.on("error", reject);
			proc.on("close", (code) => {
				clearTimeout(timer);
				child = undefined;
				fs.rmSync(input, { force: true });
				if (code === 0 && out.trim()) resolve(out.trim());
				else reject(new Error(`subagent failed for ${date}: ${err.trim().slice(-400)}`));
			});
		});
	};

	const generate = async (v: Vault, date: string): Promise<void> => {
		const sources = v.signature(date);
		v.writeSection(date, await runSubagent(v, date), sources);
	};

	/** Run `job` under the host lock. Return false when another run holds it. */
	const exclusive = async (job: () => Promise<void>): Promise<boolean> => {
		if (busy || !acquireLock()) return false;
		busy = true;
		try {
			await job();
		} finally {
			busy = false;
			fs.rmSync(lockFile(), { force: true });
		}
		return true;
	};

	const sync = async (v: Vault): Promise<void> => {
		const written: string[] = [];
		const errors: string[] = [];
		const pending = () =>
			v.activityDates(v.lookBackDays)
				.filter((d) => d < v.today())
				.filter((d) => ["missing", "stale"].includes(v.status(d)));
		const ran = await exclusive(async () => {
			await v.export(sessionsDir(), v.lookBackDays);
			if (pending().length === 0 || !(await v.claim())) return;
			claimed = v;
			try {
				for (const d of pending()) {
					try {
						await generate(v, d);
						written.push(d);
					} catch (e) {
						errors.push(errorText(e));
					}
				}
			} finally {
				v.releaseClaim();
				claimed = undefined;
			}
		});
		if (!ran) return;
		if (errors.length === 0) fs.writeFileSync(stampFile(), `${Date.now()}\n`);
		if (written.length) notify(`Work Log written: ${written.join(", ")}`, "info");
		if (errors.length) notify(`Work Log errors:\n${errors.join("\n").slice(-400)}`, "warning");
	};

	const startSync = (v: Vault) => {
		sync(v).catch((e) => notify(`Work Log sync failed: ${errorText(e)}`, "warning"));
	};

	pi.on("session_start", async (event, ctx) => {
		ctxRef = ctx;
		if (event.reason !== "startup" || ctx.mode !== "tui") return;
		const v = vault();
		if (v && !checkedRecently()) startSync(v);
	});

	pi.on("session_shutdown", async () => {
		child?.kill("SIGTERM");
		claimed?.releaseClaim();
		ctxRef = undefined;
	});

	pi.registerCommand("work-log", {
		description: "Sync the Work Logs: /work-log [YYYY-MM-DD | adopt]",
		handler: async (arg, ctx) => {
			ctxRef = ctx;
			const v = vault();
			if (!v) {
				ctx.ui.notify(`The vault at ${root} is gone.`, "error");
				return;
			}
			const a = arg.trim();
			if (a === "") {
				ctx.ui.notify("Work Log sync started.", "info");
				startSync(v);
				return;
			}
			if (a === "adopt") {
				let n = 0;
				for (const d of v.activityDates()) {
					const sec = v.readSection(d);
					if (sec && !sec.marker) {
						v.writeSection(d, sec.body, v.signature(d));
						n++;
					}
				}
				ctx.ui.notify(`Work Log marker added to ${n} notes.`, "info");
				return;
			}
			if (!/^\d{4}-\d{2}-\d{2}$/.test(a)) {
				ctx.ui.notify("Use /work-log, /work-log YYYY-MM-DD, or /work-log adopt.", "error");
				return;
			}
			ctx.ui.notify(`Work Log for ${a} started.`, "info");
			exclusive(async () => {
				await v.export(sessionsDir(), v.lookBackDays);
				await generate(v, a);
				notify(`Work Log written: ${a}`, "info");
			})
				.then((ran) => ran || notify("A Work Log run is in progress.", "warning"))
				.catch((e) => notify(`Work Log failed: ${errorText(e)}`, "warning"));
		},
	});
}
